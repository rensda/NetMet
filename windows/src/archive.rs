//! Keeps the history of the last seven days on this PC, and writes it as a table for other programs.
//!
//! Each day (UTC) has a file of its own. Its first line names the values, and every other line has one minute:
//! the time in Unix seconds, then for each value nothing, its average, or average/lowest/highest. All parts are separated by tabs.
//! Lines only get added. A start, or a value that is new, adds another line with names.

use crate::gpu::{self, Gpu, Id};
use crate::history::{Bounds, Extremes, GpuExtremes, GpuSample, KEPT_MINUTES, MINUTE, Sample};
use crate::language::{fill, tr};
use crate::links::LinkSample;
use crate::measure::Rate;
use std::collections::BTreeMap;
use std::fmt::Write as _;
use std::io::{self, Write as _};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::time::{SystemTime, UNIX_EPOCH};
use windows::Win32::Foundation::{ERROR_CANCELLED, HWND};
use windows::Win32::System::Com::{CLSCTX_INPROC_SERVER, CoCreateInstance, CoTaskMemFree};
use windows::Win32::System::Time::{FileTimeToSystemTime, SystemTimeToTzSpecificLocalTime};
use windows::Win32::UI::Shell::Common::COMDLG_FILTERSPEC;
use windows::Win32::UI::Shell::{FileSaveDialog, IFileSaveDialog, SIGDN_FILESYSPATH};
use windows::Win32::UI::WindowsAndMessaging::{MB_ICONERROR, MB_OK, MB_SETFOREGROUND, MessageBoxW};
use windows::core::{HSTRING, PCWSTR, w};

const DAY: f64 = 86_400.0;
/// Files that are older than this many days go away.
const DAYS: i64 = 8;
/// No day gets near this, even with hundreds of cores.
const LARGEST_FILE: u64 = 32 << 20;
const HEADER: &str = "#1\ttime";

// MARK: Values

/// How a value appears in the table for other programs.
struct Column {
    title: &'static str,
    unit: &'static str,
    /// From the unit of the sample to this one.
    factor: f64,
}

const fn column(title: &'static str, unit: &'static str, factor: f64) -> Option<Column> {
    Some(Column { title, unit, factor })
}

const MEGABITS: f64 = 8e-6;
const MEGABYTES: f64 = 1e-6;
const PERCENT: f64 = 100.0;

/// A value of `T`, which is a whole sample or that of a graphics card. `E` has the extremes that belong to it.
struct Value<T, E> {
    /// Its name in the files. It must never change.
    key: &'static str,
    /// None if the table does not need it.
    column: Option<Column>,
    get: fn(&T) -> Option<f64>,
    set: fn(&mut T, f64),
    extremes: fn(&mut E) -> &mut Bounds,
}

/// Everything that exists once. A new value only needs a line here.
#[rustfmt::skip]
const VALUES: [Value<Sample, Extremes>; 10] = [
    Value { key: "network.down", column: column("Download", "Mbit/s", MEGABITS), get: |s| s.network.map(|rate| rate.download), set: |s, v| rate(&mut s.network).download = v, extremes: |e| &mut e.download },
    Value { key: "network.up", column: column("Upload", "Mbit/s", MEGABITS), get: |s| s.network.map(|rate| rate.upload), set: |s, v| rate(&mut s.network).upload = v, extremes: |e| &mut e.upload },
    // Both directions can have their extremes at different times, so those of the sum have to be stored as well.
    Value { key: "network.total", column: None, get: |s| s.network.map(|rate| rate.total()), set: |_, _| {}, extremes: |e| &mut e.traffic },
    Value { key: "disk.read", column: column("Festplatte liest", "MB/s", MEGABYTES), get: |s| s.disk.map(|rate| rate.download), set: |s, v| rate(&mut s.disk).download = v, extremes: |e| &mut e.read },
    Value { key: "disk.write", column: column("Festplatte schreibt", "MB/s", MEGABYTES), get: |s| s.disk.map(|rate| rate.upload), set: |s, v| rate(&mut s.disk).upload = v, extremes: |e| &mut e.written },
    Value { key: "cpu", column: column("CPU", "%", PERCENT), get: |s| s.cpu, set: |s, v| s.cpu = Some(v), extremes: |e| &mut e.cpu },
    Value { key: "cpu.temperature", column: column("CPU-Temperatur", "°C", 1.0), get: |s| s.cpu_temperature, set: |s, v| s.cpu_temperature = Some(v), extremes: |e| &mut e.cpu_temperature },
    Value { key: "cpu.package.temperature", column: column("CPU-Package-Temperatur", "°C", 1.0), get: |s| s.package_temperature, set: |s, v| s.package_temperature = Some(v), extremes: |e| &mut e.package_temperature },
    Value { key: "memory", column: column("RAM", "%", PERCENT), get: |s| s.memory, set: |s, v| s.memory = Some(v), extremes: |e| &mut e.memory },
    Value { key: "power", column: column("Strom", "W", 1.0), get: |s| s.power, set: |s, v| s.power = Some(v), extremes: |e| &mut e.power },
];

/// Everything that each graphics card has.
#[rustfmt::skip]
const GPU_VALUES: [Value<GpuSample, GpuExtremes>; 3] = [
    Value { key: "gpu.load", column: column("GPU", "%", PERCENT), get: |g| g.load, set: |g, v| g.load = Some(v), extremes: |e| &mut e.load },
    Value { key: "gpu.memory", column: column("VRAM", "%", PERCENT), get: |g| g.memory, set: |g, v| g.memory = Some(v), extremes: |e| &mut e.memory },
    Value { key: "gpu.temperature", column: column("GPU-Temperatur", "°C", 1.0), get: |g| g.temperature, set: |g, v| g.temperature = Some(v), extremes: |e| &mut e.temperature },
];

/// Everything that happened on each network adapter. The counts are those of the whole minute and have no extremes.
#[rustfmt::skip]
const LINK_VALUES: [Value<LinkSample, Bounds>; 6] = [
    Value { key: "link.packets", column: column("Pakete", "pro Minute", 1.0), get: |l| Some(l.packets as f64), set: |l, v| l.packets = v as u64, extremes: |e| e },
    Value { key: "link.lost", column: column("Verlorene Pakete", "pro Minute", 1.0), get: |l| Some(l.lost.into()), set: |l, v| l.lost = v as u32, extremes: |e| e },
    Value { key: "link.errors", column: column("Fehler", "pro Minute", 1.0), get: |l| Some(l.errors.into()), set: |l, v| l.errors = v as u32, extremes: |e| e },
    // Without Wi-Fi there are none.
    Value { key: "link.frames", column: column("Gesendete Frames", "pro Minute", 1.0), get: |l| l.repeated.map(|_| l.frames as f64), set: |l, v| l.frames = v as u64, extremes: |e| e },
    Value { key: "link.repeated", column: column("Wiederholte Frames", "pro Minute", 1.0), get: |l| l.repeated.map(f64::from), set: |l, v| l.repeated = Some(v as u32), extremes: |e| e },
    Value { key: "link.signal", column: column("Signal", "dBm", 1.0), get: |l| l.signal.map(f64::from), set: |l, v| l.signal = Some(v as f32), extremes: |e| e },
];

fn rate(rate: &mut Option<Rate>) -> &mut Rate {
    rate.get_or_insert_default()
}

/// What a value belongs to. The order is that of the columns. Numbers are places in the lists of the sample or in `Names`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Key {
    Value(usize),
    Module(usize),
    Gpu(usize, usize),
    Drive(usize),
    Link(usize, usize),
    Fan(usize),
    Core(usize),
}

/// What stays the same after a restart, unlike the numbers in the samples.
#[derive(Debug, Default)]
pub struct Names {
    pub gpus: Vec<(Id, String)>,
    /// Identifiers, each at the place of its fan.
    pub fans: Vec<String>,
    /// The same for the drives.
    pub drives: Vec<String>,
    /// Identifiers of the network adapters.
    links: Vec<Rc<str>>,
}

impl Names {
    /// Takes the cards that are there now. Returns the numbers that changed, each with the new one.
    fn update_gpus(&mut self, gpus: &[Gpu]) -> Vec<(Id, Id)> {
        let mut changed = Vec::new();
        for (index, gpu) in gpus.iter().enumerate() {
            if self.gpus.iter().any(|(id, _)| *id == gpu.id) {
                continue;
            }
            let label = clean(&gpu::label(gpus, index));
            match self.gpus.iter_mut().find(|(_, other)| *other == label) {
                Some((id, _)) => changed.push((std::mem::replace(id, gpu.id), gpu.id)),
                None => self.gpus.push((gpu.id, label)),
            }
        }
        changed
    }

    fn gpu(&mut self, label: &str) -> usize {
        self.gpus.iter().position(|(_, other)| other == label).unwrap_or_else(|| {
            // Until the card itself is there. Windows never gives negative numbers.
            self.gpus.push(((i32::MIN, self.gpus.len() as u32), label.into()));
            self.gpus.len() - 1
        })
    }

    /// Takes the adapters of a sample that are new.
    fn update_links(&mut self, sample: &Sample) {
        for link in &sample.links {
            if !self.links.contains(&link.id) {
                self.links.push(link.id.clone());
            }
        }
    }

    fn write(&self, key: Key) -> String {
        match key {
            Key::Value(index) => VALUES[index].key.into(),
            Key::Module(index) => format!("memory.temperature.{index}"),
            Key::Gpu(card, index) => format!("{}/{}", GPU_VALUES[index].key, self.gpus[card].1),
            Key::Drive(place) => format!("drive.temperature/{}", clean(&self.drives[place])),
            Key::Link(adapter, index) => format!("{}/{}", LINK_VALUES[index].key, clean(&self.links[adapter])),
            Key::Fan(place) => format!("fan/{}", clean(&self.fans[place])),
            Key::Core(index) => format!("core.{index}"),
        }
    }

    fn read(&mut self, text: &str) -> Option<Key> {
        // No device has more cores or modules. A damaged file must not ask for more memory.
        let number = |text: &str| text.parse().ok().filter(|number| *number < 4096);
        if let Some(index) = VALUES.iter().position(|value| value.key == text) {
            Some(Key::Value(index))
        } else if let Some((key, name)) = text.split_once('/') {
            match key {
                "fan" => return Some(Key::Fan(find(&mut self.fans, name))),
                "drive.temperature" => return Some(Key::Drive(find(&mut self.drives, name))),
                _ => {}
            }
            if let Some(index) = LINK_VALUES.iter().position(|value| value.key == key) {
                return Some(Key::Link(find(&mut self.links, name), index));
            }
            let index = GPU_VALUES.iter().position(|value| value.key == key)?;
            Some(Key::Gpu(self.gpu(name), index))
        } else if let Some(index) = text.strip_prefix("memory.temperature.") {
            number(index).map(Key::Module)
        } else {
            text.strip_prefix("core.").and_then(number).map(Key::Core)
        }
    }
}

/// The place of an identifier, which is added if it is new.
fn find<T: AsRef<str> + for<'a> From<&'a str>>(ids: &mut Vec<T>, id: &str) -> usize {
    ids.iter().position(|other| clean(other.as_ref()) == id).unwrap_or_else(|| {
        ids.push(id.into());
        ids.len() - 1
    })
}

/// Without signs that separate parts and lines.
fn clean(name: &str) -> String {
    name.replace(char::is_control, " ")
}

/// All values of a sample, with their extremes if they have any.
fn values(sample: &Sample, names: &Names) -> Vec<(Key, f64, Bounds)> {
    let mut extremes = sample.extremes.as_deref().cloned().unwrap_or_default();
    let mut values = Vec::new();
    let mut add = |key: Key, value: Option<f64>, bounds: Bounds| {
        if let Some(value) = value.filter(|value| value.is_finite()) {
            values.push((key, value, bounds));
        }
    };
    for (index, value) in VALUES.iter().enumerate() {
        add(Key::Value(index), (value.get)(sample), *(value.extremes)(&mut extremes));
    }
    for index in 0..sample.modules.len() {
        add(Key::Module(index), sample.module(index), extremes.modules.get(index).copied().flatten());
    }
    for gpu in &sample.gpus {
        let Some(card) = names.gpus.iter().position(|(id, _)| *id == gpu.id) else { continue };
        let mut extremes = extremes.gpus.iter().find(|extremes| extremes.id == gpu.id).cloned().unwrap_or_default();
        for (index, value) in GPU_VALUES.iter().enumerate() {
            add(Key::Gpu(card, index), (value.get)(gpu), *(value.extremes)(&mut extremes));
        }
    }
    for place in 0..sample.drives.len().min(names.drives.len()) {
        add(Key::Drive(place), sample.drive(place), None);
    }
    for link in &sample.links {
        let Some(adapter) = names.links.iter().position(|id| *id == link.id) else { continue };
        for (index, value) in LINK_VALUES.iter().enumerate() {
            add(Key::Link(adapter, index), (value.get)(link), None);
        }
    }
    for place in 0..sample.fans.len().min(names.fans.len()) {
        add(Key::Fan(place), sample.fan(place), None);
    }
    for (index, load) in sample.cores.iter().enumerate() {
        add(Key::Core(index), Some(f64::from(*load)), None);
    }
    values
}

/// The place with this number in a list that grows if needed.
fn place<T: Clone>(list: &mut Vec<T>, index: usize, empty: T) -> &mut T {
    if list.len() <= index {
        list.resize(index + 1, empty);
    }
    &mut list[index]
}

fn set(sample: &mut Sample, names: &Names, key: Key, value: f64, bounds: Bounds) {
    let extremes = sample.extremes.get_or_insert_default();
    match key {
        Key::Value(index) => {
            *(VALUES[index].extremes)(extremes) = bounds;
            (VALUES[index].set)(sample, value);
        }
        Key::Module(index) => {
            *place(&mut extremes.modules, index, None) = bounds;
            *place(&mut sample.modules, index, None) = Some(value as f32);
        }
        Key::Gpu(card, index) => {
            let id = names.gpus[card].0;
            if !sample.gpus.iter().any(|gpu| gpu.id == id) {
                sample.gpus.push(GpuSample { id, ..Default::default() });
                extremes.gpus.push(GpuExtremes { id, ..Default::default() });
            }
            // Both got the card at the same time.
            let card = sample.gpus.iter().position(|gpu| gpu.id == id).unwrap_or_default();
            *(GPU_VALUES[index].extremes)(&mut extremes.gpus[card]) = bounds;
            (GPU_VALUES[index].set)(&mut sample.gpus[card], value);
        }
        Key::Drive(index) => *place(&mut sample.drives, index, f32::NAN) = value as f32,
        Key::Link(adapter, index) => {
            let id = &names.links[adapter];
            let known = sample.links.iter().position(|link| link.id == *id).unwrap_or_else(|| {
                sample.links.push(LinkSample { id: id.clone(), ..Default::default() });
                sample.links.len() - 1
            });
            (LINK_VALUES[index].set)(&mut sample.links[known], value);
        }
        Key::Fan(index) => *place(&mut sample.fans, index, f32::NAN) = value as f32,
        Key::Core(index) => *place(&mut sample.cores, index, 0.0) = value as f32,
    }
}

// MARK: Files

/// With four digits that count, and never with an exponent.
fn short(value: f64) -> f64 {
    format!("{value:.3e}").parse().unwrap_or(value)
}

/// Counts stay exact.
fn rounded(key: Key, value: f64) -> f64 {
    if matches!(key, Key::Link(..)) && value.fract() == 0.0 { value } else { short(value) }
}

/// `keys` are the names of the last line that had some. If they lack a value, another such line comes first.
fn encode(time: i64, sample: &Sample, names: &Names, keys: &mut Vec<Key>) -> String {
    let values = values(sample, names);
    let mut text = String::new();
    let is_new = |key: &Key| !keys.contains(key);
    let new: Vec<_> = values.iter().map(|value| value.0).filter(is_new).collect();
    if !new.is_empty() {
        keys.extend(new);
        keys.sort();
        text += HEADER;
        keys.iter().for_each(|key| text += &format!("\t{}", names.write(*key)));
        text.push('\n');
    }
    text += &time.to_string();
    for key in keys {
        text.push('\t');
        // Writing to a text cannot fail.
        let _ = match values.iter().find(|value| value.0 == *key) {
            Some((_, value, Some((lowest, highest)))) => write!(text, "{}/{}/{}", short(*value), short(*lowest), short(*highest)),
            Some((_, value, None)) => write!(text, "{}", rounded(*key, *value)),
            None => Ok(()),
        };
    }
    text.push('\n');
    text
}

/// What is between two tabs. The outer None means that it is damaged.
fn decode_cell(text: &str) -> Option<Option<(f64, Bounds)>> {
    if text.is_empty() {
        return Some(None);
    }
    let numbers: Vec<f64> =
        text.split('/').map(|number| number.parse().ok().filter(|number: &f64| number.is_finite())).collect::<Option<_>>()?;
    match numbers[..] {
        [value] => Some(Some((value, None))),
        [value, lowest, highest] if lowest <= highest => Some(Some((value, Some((lowest, highest))))),
        _ => None,
    }
}

/// The minutes of a file, with Unix seconds as their time. Leaves out lines that are damaged, and values that it does not know.
fn decode(text: &str, names: &mut Names) -> Vec<Sample> {
    let mut keys: Option<Vec<Option<Key>>> = None;
    let mut samples = Vec::new();
    for line in text.lines() {
        if line.starts_with('#') {
            let rest = line.strip_prefix(HEADER).and_then(|rest| rest.strip_prefix('\t'));
            keys = rest.map(|rest| rest.split('\t').map(|key| names.read(key)).collect());
            continue;
        }
        let Some(keys) = &keys else { continue };
        let Some((time, rest)) = line.split_once('\t') else { continue };
        let Ok(time) = time.parse::<i64>() else { continue };
        let Some(cells) = rest.split('\t').map(decode_cell).collect::<Option<Vec<_>>>() else { continue };
        if cells.len() != keys.len() {
            continue;
        }
        let mut sample = Sample { time: time as f64, span: MINUTE, extremes: Some(Box::default()), ..Default::default() };
        for (key, cell) in keys.iter().zip(cells) {
            if let (Some(key), Some((value, bounds))) = (key, cell) {
                set(&mut sample, names, *key, value, bounds);
            }
        }
        samples.push(sample);
    }
    samples
}

/// Year, month and day of a number of days since 1970. After Howard Hinnant's `civil_from_days`.
fn date(days: i64) -> (i64, i64, i64) {
    let days = days + 719_468;
    let era = days.div_euclid(146_097);
    let day_of_era = days.rem_euclid(146_097);
    let year = (day_of_era - day_of_era / 1460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year + year / 4 - year / 100);
    // From March on, so that the leap day comes last.
    let month = (5 * day_of_year + 2) / 153;
    let day = day_of_year - (153 * month + 2) / 5 + 1;
    let month = if month < 10 { month + 3 } else { month - 9 };
    (year + era * 400 + i64::from(month <= 2), month, day)
}

fn file_name(day: i64) -> String {
    let (year, month, day) = date(day);
    format!("history-{year:04}-{month:02}-{day:02}.tsv")
}

/// Only a name that NetMet gives.
fn is_file_name(name: &str) -> bool {
    let pattern = "history-0000-00-00.tsv";
    name.len() == pattern.len()
        && name.bytes().zip(pattern.bytes()).all(|(sign, wanted)| if wanted == b'0' { sign.is_ascii_digit() } else { sign == wanted })
}

fn day_of(unix: f64) -> i64 {
    (unix / DAY).floor() as i64
}

/// Seconds since 1970.
pub fn clock() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |time| time.as_secs_f64())
}

#[derive(Default)]
pub struct Archive {
    /// None if Windows does not say where it belongs. Then the history ends with NetMet.
    folder: Option<PathBuf>,
    pub names: Names,
    /// The day of the file that got the last line.
    day: Option<i64>,
    keys: Vec<Key>,
}

impl Archive {
    pub fn new(folder: Option<PathBuf>) -> Self {
        Self { folder, ..Default::default() }
    }

    /// Where the installer's helper.c removes it.
    pub fn standard() -> Self {
        Self::new(std::env::var_os("LOCALAPPDATA").map(|folder| Path::new(&folder).join(r"NetMet\History")))
    }

    /// The names of the files, oldest first.
    fn files(&self) -> Vec<(String, PathBuf)> {
        let entries = self.folder.as_ref().and_then(|folder| std::fs::read_dir(folder).ok());
        let mut files: Vec<_> = entries
            .into_iter()
            .flatten()
            .flatten()
            .filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_file()))
            .filter_map(|entry| Some((entry.file_name().into_string().ok().filter(|name| is_file_name(name))?, entry.path())))
            .collect();
        files.sort();
        files
    }

    fn remove_old(&self, today: i64) {
        // The names have the order of the days.
        let oldest = file_name(today - DAYS);
        for (_, path) in self.files().into_iter().filter(|(name, _)| *name < oldest) {
            let _ = std::fs::remove_file(path);
        }
    }

    /// The stored minutes, oldest first, with times that fit `time`, which is now.
    pub fn load(&mut self, time: f64, clock: f64) -> Vec<Sample> {
        self.remove_old(day_of(clock));
        let mut samples: Vec<Sample> = Vec::new();
        for (_, path) in self.files() {
            if std::fs::metadata(&path).is_ok_and(|data| data.len() > LARGEST_FILE) {
                continue;
            }
            let Ok(data) = std::fs::read(path) else { continue };
            for sample in decode(&String::from_utf8_lossy(&data), &mut self.names) {
                // The clock can have been wrong.
                let is_next = samples.last().is_none_or(|last| last.time < sample.time);
                if is_next && sample.time <= clock && sample.time > clock - KEPT_MINUTES {
                    samples.push(sample);
                }
            }
        }
        samples.iter_mut().for_each(|sample| sample.time += time - clock);
        samples
    }

    /// Adds a minute. `unix` is its time. If that fails, for example because the disk is full, only this minute is missing later.
    pub fn save(&mut self, sample: &Sample, unix: f64) {
        let day = day_of(unix);
        if self.day != Some(day) {
            self.keys.clear();
            self.remove_old(day);
        }
        self.names.update_links(sample);
        let is_first = self.keys.is_empty();
        let text = encode(unix.round() as i64, sample, &self.names, &mut self.keys);
        // The line before can have been cut off when the PC lost its power.
        let text = if is_first { format!("\n{text}") } else { text };
        self.day = self.append(day, &text).is_ok().then_some(day);
    }

    fn append(&self, day: i64, text: &str) -> io::Result<()> {
        let Some(folder) = &self.folder else { return Ok(()) };
        std::fs::create_dir_all(folder)?;
        std::fs::File::options().create(true).append(true).open(folder.join(file_name(day)))?.write_all(text.as_bytes())
    }
}

// MARK: Table

/// How names and times appear in the table.
pub struct Style<'a> {
    pub decimal: &'a str,
    /// Of a core.
    pub core: &'a str,
    /// Identifier and name of every fan.
    pub fans: Vec<(&'a str, &'a str)>,
    /// The same for the drives and the network adapters that are there.
    pub drives: Vec<(&'a str, &'a str)>,
    pub adapters: Vec<(&'a str, &'a str)>,
}

/// A spreadsheet would take a text that starts with these signs for a formula.
fn quoted(text: &str) -> String {
    let text = if text.starts_with(['=', '+', '-', '@', '\t', '\r']) { format!("'{text}") } else { text.into() };
    if text.contains(['"', ';', ',', '\n', '\r']) { format!("\"{}\"", text.replace('"', "\"\"")) } else { text }
}

/// All minutes as CSV. `local` writes a time of the samples.
fn table(samples: &[Sample], names: &Names, style: &Style, local: impl Fn(f64) -> String) -> String {
    let rows: Vec<BTreeMap<Key, (f64, Bounds)>> = samples
        .iter()
        .map(|sample| values(sample, names).into_iter().map(|(key, value, bounds)| (key, (value, bounds))).collect())
        .collect();
    // Whether any minute has extremes of it.
    let mut keys: BTreeMap<Key, bool> = BTreeMap::new();
    rows.iter().flatten().for_each(|(key, (_, bounds))| *keys.entry(*key).or_default() |= bounds.is_some());
    let cards = keys.keys().filter_map(|key| if let Key::Gpu(card, _) = key { Some(*card) } else { None });
    let has_one_card = cards.collect::<std::collections::BTreeSet<_>>().len() < 2;

    let describe = |key: Key| -> Option<(String, &str, f64)> {
        let of = |column: &Column| (tr(column.title).to_string(), tr(column.unit), column.factor);
        Some(match key {
            Key::Value(index) => of(VALUES[index].column.as_ref()?),
            Key::Module(index) => (format!("{} {}", tr("RAM-Temperatur"), fill("Riegel {}", &[&(index + 1)])), "°C", 1.0),
            Key::Gpu(card, index) => {
                let (title, unit, factor) = of(GPU_VALUES[index].column.as_ref()?);
                (if has_one_card { title } else { format!("{title} {}", names.gpus[card].1) }, unit, factor)
            }
            Key::Drive(place) => {
                let name = style.drives.iter().find(|drive| drive.0 == names.drives[place]);
                // Its identifier would be long and have the serial number.
                let name = name.map_or_else(|| fill("Laufwerk {}", &[&(place + 1)]), |drive| drive.1.into());
                (format!("{} {name}", tr("Temperatur")), "°C", 1.0)
            }
            Key::Link(adapter, index) => {
                let (title, unit, factor) = of(LINK_VALUES[index].column.as_ref()?);
                let name = style.adapters.iter().find(|known| *known.0 == *names.links[adapter]);
                (format!("{title} {}", name.map_or(format!("Adapter {}", adapter + 1), |known| known.1.into())), unit, factor)
            }
            Key::Fan(place) => {
                let id = names.fans[place].as_str();
                (style.fans.iter().find(|fan| fan.0 == id).map_or(id, |fan| fan.1).to_string(), tr("U/min"), 1.0)
            }
            Key::Core(index) => (format!("{} {}", tr(style.core), index + 1), "%", PERCENT),
        })
    };
    let columns: Vec<_> =
        keys.into_iter().filter_map(|(key, has_extremes)| describe(key).map(|description| (key, has_extremes, description))).collect();
    let separator = if style.decimal == "," { ";" } else { "," };
    let text = |value: f64| value.to_string().replace('.', style.decimal);
    let number = |value: f64| text(short(value));

    let mut heads = vec![tr("Zeit").to_string()];
    for (_, has_extremes, (title, unit, _)) in &columns {
        let parts: &[_] = if *has_extremes { &["", " Min", " Max"] } else { &[""] };
        heads.extend(parts.iter().map(|part| quoted(&format!("{title}{part} ({unit})"))));
    }
    let lines = samples.iter().zip(&rows).map(|(sample, row)| {
        let mut cells = vec![local(sample.time)];
        for (key, has_extremes, (_, _, factor)) in &columns {
            let value = row.get(key);
            cells.push(value.map_or(String::new(), |value| text(rounded(*key, value.0 * factor))));
            if *has_extremes {
                let bounds = value.and_then(|value| value.1);
                cells
                    .extend(bounds.map_or([String::new(), String::new()], |bounds| [number(bounds.0 * factor), number(bounds.1 * factor)]));
            }
        }
        cells.join(separator)
    });
    // The first sign tells Excel that this is UTF-8.
    std::iter::once(format!("\u{FEFF}{}", heads.join(separator))).chain(lines).map(|line| line + "\r\n").collect()
}

/// For example "2027-01-31 17:05", in the time zone of this PC.
fn local_minute(unix: f64) -> String {
    // Windows counts in steps of 100 ns since 1601.
    let ticks = ((unix.max(0.0) + 11_644_473_600.0) * 1e7) as u64;
    let time = windows::Win32::Foundation::FILETIME { dwLowDateTime: ticks as u32, dwHighDateTime: (ticks >> 32) as u32 };
    let mut universal = Default::default();
    let mut local = Default::default();
    // SAFETY: Plain calls with valid places for the results.
    let is_known = unsafe {
        FileTimeToSystemTime(&time, &mut universal).is_ok() && SystemTimeToTzSpecificLocalTime(None, &universal, &mut local).is_ok()
    };
    let time = if is_known { local } else { universal };
    format!("{:04}-{:02}-{:02} {:02}:{:02}", time.wYear, time.wMonth, time.wDay, time.wHour, time.wMinute)
}

impl Archive {
    /// `time` is now in the samples, and `clock` the same in Unix seconds.
    pub fn table(&self, samples: &[Sample], style: &Style, time: f64, clock: f64) -> String {
        table(samples, &self.names, style, |sample| local_minute(clock - (time - sample)))
    }

    /// Learns which fans and drives the numbers in the samples belong to.
    pub fn know(&mut self, fans: &[String], drives: Vec<String>) {
        self.names.fans = fans.to_vec();
        self.names.drives = drives;
    }

    /// Learns which graphics cards are there. Returns the numbers that changed since the last start.
    pub fn update_gpus(&mut self, gpus: &[Gpu]) -> Vec<(Id, Id)> {
        self.names.update_gpus(gpus)
    }
}

/// Asks where the table should go. None if the user changed their mind.
fn ask_for_file(window: HWND) -> windows::core::Result<Option<PathBuf>> {
    // SAFETY: Plain calls with valid arguments on the main thread, which uses COM. The text belongs to us and is freed after use.
    unsafe {
        let dialog: IFileSaveDialog = CoCreateInstance(&FileSaveDialog, None, CLSCTX_INPROC_SERVER)?;
        dialog.SetTitle(&HSTRING::from(tr("Verlauf speichern")))?;
        let kind = HSTRING::from(tr("CSV-Tabelle"));
        dialog.SetFileTypes(&[COMDLG_FILTERSPEC { pszName: PCWSTR(kind.as_ptr()), pszSpec: w!("*.csv") }])?;
        dialog.SetDefaultExtension(w!("csv"))?;
        dialog.SetFileName(&HSTRING::from(tr("NetMet-Verlauf.csv")))?;
        match dialog.Show(Some(window)) {
            Err(error) if error.code() == ERROR_CANCELLED.to_hresult() => return Ok(None),
            result => result?,
        }
        let path = dialog.GetResult()?.GetDisplayName(SIGDN_FILESYSPATH)?;
        let file = PathBuf::from(HSTRING::from_wide(path.as_wide()).to_os_string());
        CoTaskMemFree(Some(path.0.cast()));
        Ok(Some(file))
    }
}

/// Writes the last seven days to a file that the user chooses.
pub fn export(window: HWND) {
    let result = ask_for_file(window).map_err(|error| error.message()).and_then(|file| {
        let Some(file) = file else { return Ok(()) };
        let text = crate::with_app(|app| app.table()).ok_or(tr("NetMet ist gerade beschäftigt."))?;
        std::fs::write(file, text).map_err(|error| error.to_string())
    });
    if let Err(error) = result {
        let text = HSTRING::from(format!("{}\n\n{error}", tr("Der Verlauf ließ sich nicht speichern.")));
        // SAFETY: Plain call with valid texts.
        unsafe { MessageBoxW(Some(window), &text, w!("NetMet"), MB_OK | MB_ICONERROR | MB_SETFOREGROUND) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::history::History;
    use crate::language::Language;
    use crate::look::TimeRange;

    const CARD: Id = (0, 7);
    /// 2027-01-01 at 12:00.
    const NOON: f64 = 1_798_804_800.0;

    /// A folder of its own that goes away with the test.
    struct Folder(PathBuf);

    impl Folder {
        fn new(name: &str) -> Self {
            let folder = std::env::temp_dir().join(format!("netmet-archive-{}-{name}", std::process::id()));
            let _ = std::fs::remove_dir_all(&folder);
            Self(folder)
        }

        fn archive(&self) -> Archive {
            let mut archive = Archive::new(Some(self.0.clone()));
            archive.names = names();
            archive
        }

        fn write(&self, name: &str, text: &str) {
            std::fs::create_dir_all(&self.0).unwrap();
            std::fs::write(self.0.join(name), text).unwrap();
        }

        fn names(&self) -> Vec<String> {
            let mut names: Vec<_> =
                std::fs::read_dir(&self.0).unwrap().map(|file| file.unwrap().file_name().into_string().unwrap()).collect();
            names.sort();
            names
        }
    }

    impl Drop for Folder {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn names() -> Names {
        Names { gpus: vec![(CARD, "RTX 4070".into())], fans: vec!["/lpc/fan/1".into(), "gpu:RTX 4070".into()], ..Default::default() }
    }

    fn reading(time: f64, share: f64) -> Sample {
        let rate = Some(Rate { download: 1e6 * share, upload: 2e6 * (1.0 - share) });
        Sample {
            time,
            network: rate,
            disk: rate,
            cpu: Some(share),
            cores: vec![share as f32, 0.5],
            cpu_temperature: Some(60.0 + share),
            package_temperature: Some(38.0),
            fans: vec![900.0, f32::NAN],
            memory: Some(0.5),
            modules: vec![Some(41.5), None],
            gpus: vec![GpuSample { id: CARD, load: Some(share), memory: Some(0.25), temperature: None }],
            power: Some(12.5),
            ..Default::default()
        }
    }

    /// The average of a minute with a low and a high reading.
    fn minute() -> Sample {
        let mut history = History::default();
        history.record(reading(0.0, 0.25), 0);
        history.record(reading(30.0, 0.75), 0);
        history.finish_minute().unwrap().clone()
    }

    #[test]
    fn a_minute_survives_writing_and_reading() {
        let minute = minute();
        let text = encode(1000, &minute, &names(), &mut Vec::new());
        let (head, row) = text.split_once('\n').unwrap();
        assert!(head.starts_with("#1\ttime\tnetwork.down\tnetwork.up\tnetwork.total\tdisk.read"), "{head}");
        assert!(head.ends_with("\tmemory.temperature.0\tgpu.load/RTX 4070\tgpu.memory/RTX 4070\tfan//lpc/fan/1\tcore.0\tcore.1"), "{head}");
        assert!(row.starts_with("1000\t500000/250000/750000\t1000000/500000/1500000\t1500000/1250000/1750000\t"), "{row}");

        let mut names = names();
        let [read] = &decode(&text, &mut names)[..] else { panic!("{text}") };
        assert_eq!((read.time, read.span), (1000.0, 60.0));
        assert_eq!((read.network, read.disk, read.cpu, read.memory), (minute.network, minute.disk, minute.cpu, minute.memory));
        assert_eq!((read.cpu_temperature, read.package_temperature, read.power), (Some(60.5), Some(38.0), Some(12.5)));
        assert_eq!((&read.cores, &read.fans, &read.modules), (&vec![0.5, 0.5], &vec![900.0], &vec![Some(41.5)]));
        let (mut known, read) = (minute.extremes.clone().unwrap(), read.extremes.clone().unwrap());
        // The module without a sensor leaves no trace.
        known.modules.pop();
        assert_eq!(known.cpu_temperature, Some((60.25, 60.75)));
        known.cpu_temperature = read.cpu_temperature;
        assert_eq!(read.cpu_temperature, Some((60.25, 60.75)));
        assert_eq!(known, read);
        assert_eq!((names.gpus.len(), names.fans.len()), (1, 2), "nothing new");
    }

    #[test]
    fn drives_and_network_adapters_survive_as_well() {
        let wifi = |lost, signal| LinkSample {
            id: "{wlan}".into(),
            packets: 4_000_000_001,
            lost,
            errors: 1,
            frames: 100,
            repeated: Some(25),
            signal: Some(signal),
        };
        let ethernet = LinkSample { id: "{ethernet}".into(), packets: 12_345, ..Default::default() };
        let mut history = History::default();
        history.record(Sample { links: vec![wifi(2, -50.0)], drives: vec![f32::NAN, 40.0], ..Default::default() }, 0);
        history.record(Sample { time: 1.0, links: vec![wifi(3, -60.0), ethernet], drives: vec![f32::NAN, 42.0], ..Default::default() }, 0);
        let minute = history.finish_minute().unwrap().clone();

        let mut names = Names { drives: vec!["old".into(), r"\\?\scsi#disk/1".into()], ..Default::default() };
        names.update_links(&minute);
        let text = encode(1000, &minute, &names, &mut Vec::new());
        // The next start finds the drives in another order.
        let mut later = Names { drives: vec!["new".into()], ..Default::default() };
        let [read] = &decode(&text, &mut later)[..] else { panic!("{text}") };
        assert_eq!(read.links, minute.links, "{text}");
        assert_eq!(read.links[0].packets, 8_000_000_002, "exact");
        assert_eq!(later.drives, ["new", r"\\?\scsi#disk/1"]);
        assert_eq!([0, 1].map(|place| read.drive(place)), [None, Some(41.0)]);

        let style = Style {
            decimal: ",",
            core: "Kern",
            fans: Vec::new(),
            drives: vec![(r"\\?\scsi#disk/1", "KC3000")],
            adapters: vec![("{wlan}", "WLAN")],
        };
        let text = table(std::slice::from_ref(&minute), &names, &style, |_| "t".into());
        assert_eq!(
            text,
            "\u{FEFF}Zeit;Temperatur KC3000 (°C);Pakete WLAN (pro Minute);Verlorene Pakete WLAN (pro Minute);Fehler WLAN (pro Minute);\
             Gesendete Frames WLAN (pro Minute);Wiederholte Frames WLAN (pro Minute);Signal WLAN (dBm);\
             Pakete Adapter 2 (pro Minute);Verlorene Pakete Adapter 2 (pro Minute);Fehler Adapter 2 (pro Minute)\r\n\
             t;41;8000000002;5;2;200;50;-55;12345;0;0\r\n"
        );
        Language::English.apply();
        let text = table(std::slice::from_ref(&minute), &names, &style, |_| "t".into());
        let heads =
            "\u{FEFF}Time;Temperature KC3000 (°C);Packets WLAN (per minute);Lost packets WLAN (per minute);Errors WLAN (per minute);";
        assert!(text.starts_with(heads), "{text}");
    }

    #[test]
    fn numbers_are_short_and_have_no_exponent() {
        let texts = [0.0, 0.123456, 12.3456, 123_456_789.0, 0.000012345, 1.0].map(|value| short(value).to_string());
        assert_eq!(texts, ["0", "0.1235", "12.35", "123500000", "0.00001234", "1"]);
    }

    #[test]
    fn another_line_with_names_comes_only_for_new_values() {
        let names = names();
        let mut keys = Vec::new();
        let only = |cpu, power| Sample { cpu, power, ..Default::default() };
        let text = [only(Some(0.5), None), only(None, None), only(None, Some(3.0)), only(Some(0.25), None)]
            .iter()
            .enumerate()
            .map(|(time, sample)| encode(time as i64, sample, &names, &mut keys))
            .collect::<String>();
        assert_eq!(text, "#1\ttime\tcpu\n0\t0.5\n1\t\n#1\ttime\tcpu\tpower\n2\t\t3\n3\t0.25\t\n");
        let samples = decode(&text, &mut Names::default());
        assert_eq!(
            samples.iter().map(|sample| (sample.cpu, sample.power)).collect::<Vec<_>>(),
            [(Some(0.5), None), (None, None), (None, Some(3.0)), (Some(0.25), None)]
        );
    }

    #[test]
    fn damaged_lines_are_left_out() {
        let text = "1\t0.1\n#1\ttime\tcpu\tfuture.value\tpower\n2\t0.2\t7/6/8\t1\n3\t0.3\t\n4\tNaN\t\t\n5\tinf\t\t\n6\t0.1/0.3/0.2\t\t\n7\t0.1/0.2\t\t\nx\t0.1\t\t\n\
                    8\t0.8\t\t#1\ttime\tcpu\n\n9\t0.9/0.8/1\t\t9\r\n#2\ttime\tcpu\n10\t0.5\n#1\ttime\n11\t\n#1\ttime\tcore.99999999\n12\t1\n13\t0.";
        let samples = decode(text, &mut Names::default());
        let found: Vec<_> = samples.iter().map(|sample| (sample.time, sample.cpu, sample.power)).collect();
        assert_eq!(found, [(2.0, Some(0.2), Some(1.0)), (9.0, Some(0.9), Some(9.0)), (12.0, None, None), (13.0, None, None)]);
        assert!(samples.iter().all(|sample| sample.cores.is_empty()));
        assert_eq!(decode("\u{0}\u{1}\t\t\n#\n#1\n#1\ttime", &mut Names::default()).len(), 0);
    }

    #[test]
    fn a_graphics_card_gets_its_history_back_under_its_new_number() {
        let text = encode(1000, &minute(), &names(), &mut Vec::new());
        let mut archive = Archive::new(None);
        let stored = decode(&text, &mut archive.names);
        let mut history = History::default();
        history.push(reading(2000.0, 0.5));
        history.restore(stored);
        let card = |id: Id, name: &str| Gpu { id, name: name.into(), ..Default::default() };
        let changed = archive.update_gpus(&[card((0, 9), "RTX 4070"), card((0, 10), "RTX 4070")]);
        assert_eq!(changed.len(), 1);
        changed.into_iter().for_each(|(old, new)| history.renumber_gpu(old, new));
        assert_eq!(archive.names.gpus, [((0, 9), "RTX 4070".into()), ((0, 10), "RTX 4070#2".into())]);
        assert!(archive.update_gpus(&[card((0, 10), "RTX 4070")]).is_empty(), "the other card is gone");
        let minute = &history.minutes()[0];
        assert_eq!((minute.gpus[0].id, minute.gpus[0].load), ((0, 9), Some(0.5)));
        assert_eq!(minute.extremes.as_ref().unwrap().gpus[0].load, Some((0.25, 0.75)));
    }

    #[test]
    fn days_have_the_right_dates() {
        let dates = [0, 59, 789, 11_016, 19_782, 20_819].map(file_name);
        assert_eq!(
            dates.each_ref().map(|name| &name[8..18]),
            ["1970-01-01", "1970-03-01", "1972-02-29", "2000-02-29", "2024-02-29", "2027-01-01"]
        );
        assert!(dates.iter().all(|name| is_file_name(name)));
        for name in
            ["history-2027-01-01.tsv.bak", "history-2027-1-01.tsv", "History-2027-01-01.tsv", "history-2027-01-0x.tsv", "notes.txt", ""]
        {
            assert!(!is_file_name(name), "{name}");
        }
    }

    #[test]
    fn a_restart_keeps_the_history() {
        let folder = Folder::new("restart");
        let mut archive = folder.archive();
        let sample = minute();
        // Around midnight (UTC).
        let midnight = NOON + DAY / 2.0;
        for minute in -2..3 {
            archive.save(&sample, midnight + 60.0 * f64::from(minute));
        }
        assert_eq!(folder.names(), ["history-2027-01-01.tsv", "history-2027-01-02.tsv"]);
        let lines = std::fs::read_to_string(folder.0.join("history-2027-01-01.tsv")).unwrap();
        assert_eq!((lines.lines().count(), lines.lines().next()), (4, Some("")));
        // Cut off in the middle of a line, then the next start.
        let path = folder.0.join("history-2027-01-02.tsv");
        let text = std::fs::read_to_string(&path).unwrap();
        std::fs::write(&path, &text[..text.len() - 20]).unwrap();
        folder.archive().save(&sample, midnight + 300.0);

        let samples = folder.archive().load(10.0, midnight + 310.0);
        assert_eq!(samples.iter().map(|sample| sample.time).collect::<Vec<_>>(), [-420.0, -360.0, -300.0, -240.0, 0.0]);

        let mut history = History::default();
        history.push(reading(10.0, 0.5));
        history.restore(samples);
        for range in [TimeRange::Fifteen, TimeRange::Sixty, TimeRange::Day, TimeRange::Week] {
            let excerpt = history.excerpt(range);
            assert_eq!(excerpt.extremes.cpu, Some((0.25, 0.75)), "{range:?}");
            assert_eq!(excerpt.now(), 10.0);
            assert!(excerpt.gap >= 180.0);
        }
    }

    #[test]
    fn files_that_are_old_or_wrong_are_left_out() {
        let folder = Folder::new("files");
        let row = |time: f64| format!("#1\ttime\tcpu\n{time}\t0.5\n");
        folder.write("history-2026-12-23.tsv", &row(NOON - 9.0 * DAY));
        folder.write("history-2026-12-24.tsv", &row(NOON - 8.0 * DAY));
        // Minutes from a time when the clock was wrong.
        folder.write("history-2026-12-31.tsv", &format!("{}{NOON}\t1\n{}\t1\n", row(NOON - DAY), NOON - 2.0 * DAY));
        folder.write("history-2027-01-01.tsv", &row(NOON + 500.0));
        folder.write("history-2020-01-01.txt", "someone else's");
        folder.write("history-2026-12-30.tsv", &"x".repeat(LARGEST_FILE as usize + 1));
        std::fs::create_dir(folder.0.join("history-2020-01-01.tsv")).unwrap();
        let samples = folder.archive().load(0.0, NOON - 1.0);
        assert_eq!(samples.iter().map(|sample| sample.time).collect::<Vec<_>>(), [1.0 - DAY]);
        assert_eq!(
            folder.names(),
            [
                "history-2020-01-01.tsv",
                "history-2020-01-01.txt",
                "history-2026-12-24.tsv",
                "history-2026-12-30.tsv",
                "history-2026-12-31.tsv",
                "history-2027-01-01.tsv"
            ]
        );
    }

    #[test]
    fn a_failure_costs_only_the_minutes_that_it_hits() {
        let folder = Folder::new("failure");
        // A file where the folder should be.
        std::fs::write(&folder.0, "").unwrap();
        let mut archive = folder.archive();
        archive.save(&minute(), NOON);
        std::fs::remove_file(&folder.0).unwrap();
        archive.save(&minute(), NOON + 60.0);
        archive.save(&minute(), NOON + 120.0);
        assert_eq!(folder.archive().load(0.0, NOON + 120.0).len(), 2);
        assert!(Archive::new(None).load(0.0, NOON).is_empty());
    }

    #[test]
    fn the_table_opens_in_a_spreadsheet() {
        let style = |decimal| Style {
            decimal,
            core: "Kern",
            fans: vec![("/lpc/fan/1", "=Vorn; \"links\"")],
            drives: Vec::new(),
            adapters: Vec::new(),
        };
        let mut samples = vec![minute(), Sample { time: 60.0, cpu: Some(0.1), fans: vec![f32::NAN, 1500.0], ..Default::default() }];
        let local = |time: f64| format!("t{time}");
        let text = table(&samples, &names(), &style(","), local);
        let lines: Vec<_> = text.strip_prefix('\u{FEFF}').unwrap().split("\r\n").collect();
        assert_eq!(
            lines[0],
            "Zeit;Download (Mbit/s);Download Min (Mbit/s);Download Max (Mbit/s);Upload (Mbit/s);Upload Min (Mbit/s);Upload Max (Mbit/s);\
             Festplatte liest (MB/s);Festplatte liest Min (MB/s);Festplatte liest Max (MB/s);\
             Festplatte schreibt (MB/s);Festplatte schreibt Min (MB/s);Festplatte schreibt Max (MB/s);CPU (%);CPU Min (%);CPU Max (%);\
             CPU-Temperatur (°C);CPU-Temperatur Min (°C);CPU-Temperatur Max (°C);\
             CPU-Package-Temperatur (°C);CPU-Package-Temperatur Min (°C);CPU-Package-Temperatur Max (°C);RAM (%);RAM Min (%);RAM Max (%);\
             Strom (W);Strom Min (W);Strom Max (W);\
             RAM-Temperatur Riegel 1 (°C);RAM-Temperatur Riegel 1 Min (°C);RAM-Temperatur Riegel 1 Max (°C);\
             GPU (%);GPU Min (%);GPU Max (%);VRAM (%);VRAM Min (%);VRAM Max (%);\
             \"'=Vorn; \"\"links\"\" (U/min)\";gpu:RTX 4070 (U/min);Kern 1 (%);Kern 2 (%)"
        );
        assert!(lines[1].starts_with("t15;4;2;6;8;4;12;0,5;0,25;0,75;1;0,5;1,5;50;25;75;60,5;60,25;60,75;38;38;38;"), "{}", lines[1]);
        assert!(lines[1].ends_with(";900;;50;50"), "{}", lines[1]);
        assert!(lines[2].starts_with("t60;;;;;;;;;;;;;10;;;") && lines[2].ends_with(";1500;;"), "{}", lines[2]);
        assert_eq!((lines.len(), lines[3]), (4, ""));
        let count = |line: &str| line.matches(';').count();
        assert_eq!((count(lines[1]), count(lines[2])), (count(lines[0]) - 1, count(lines[1])), "one of the first line is in quotes");

        // Two cards need their names.
        samples[1].gpus = vec![GpuSample { id: (0, 8), load: Some(0.5), ..Default::default() }];
        let names = Names { gpus: [names().gpus, vec![((0, 8), "UHD 770".into())]].concat(), ..names() };
        let text = table(&samples, &names, &style("."), local);
        assert!(text.contains(",GPU RTX 4070 (%),") && text.contains(",GPU UHD 770 (%),") && text.contains(",60.5,60.25,"), "{text}");
        assert_eq!(table(&[], &names, &style(","), local), "\u{FEFF}Zeit\r\n");
    }

    #[test]
    fn local_times_have_the_expected_form() {
        let text = local_minute(NOON);
        assert!(text.starts_with("2027-01-0") || text.starts_with("2026-12-31"), "{text}");
        assert_eq!((text.len(), &text[10..11], &text[13..14]), (16, " ", ":"));
    }
}
