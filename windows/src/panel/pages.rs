//! What stands where on the panel: tabs, charts, settings and the pages behind the buttons at the bottom.

use super::builder::{Builder, Field};
use super::chart::{self, Plot, Series};
use super::scene::{List, *};
use super::{Page, Rename, State, quality};
use crate::canvas::Dash;
use crate::designs::{Device, Heat, speed_scale};
use crate::draw::{Loads, Readings};
use crate::fans::{self, Fan};
use crate::gpu::{Gpu, Id};
use crate::health::Drives;
use crate::history::{Bounds, Excerpt, GpuSample, Sample};
use crate::icons::{Icon, IconSet};
use crate::language::{Language, fill, tr};
use crate::look::{
    Choice, Colors, CpuHeat, CpuView, Design, DiskView, Graph, Layout, Look, NetworkView, Refresh, Section, Size, TimeRange,
    VideoMemoryUnit, Weight,
};
use crate::measure::{BandwidthUnit, Formatter, Memory, Power, Rate, RateHistory, TemperatureUnit, duration, percent};
use crate::overlay::MAX_TRANSPARENCY;
use crate::sensors::{self, Service};
use crate::sources::{Adapter, Disk};
use crate::{Action, archive, look};

pub const WIDTH: f32 = 640.0;
pub const HEIGHT: f32 = 647.0;
/// Lower than this, scrolling is no fun any more.
pub const LOWEST: f32 = 400.0;
const BORDER: f32 = 1.0;
const TABS: f32 = 100.0;
/// Between tabs and buttons.
const PAGE: f32 = 497.0;
const TOOLS: f32 = 48.0;
pub const PAGE_TOP: f32 = BORDER + TABS;
const LEFT: f32 = BORDER + 20.0;
/// The settings behind the buttons do not get wider than this.
const WIDEST_PAGE: f32 = 800.0;
const ROW: f32 = 32.0;
/// With a control at the right. Four of them and all switches for the taskbar fit on a page.
const SETTING: f32 = 52.0;
const COLUMN_GAP: f32 = 32.0;
const CHART: f32 = 351.0;
/// For the times below the curves.
const BELOW_CHART: f32 = 33.0;
/// Space for the rows of a column. One that scrolls is higher and cuts the fourth row, which hints at more of them.
const COLUMN: f32 = 96.0;
const SCROLLING_COLUMN: f32 = 104.0;
const SLIDER: f32 = 240.0;
const THUMB: f32 = 20.0;
/// The key of the field for the new name of a fan.
pub const NEW_NAME: &str = "new-name";
pub const MISSING: &str = "–";
/// The miniatures of the designs are a little smaller than in the taskbar.
pub const MINIATURE_SCALE: f32 = 0.9;

/// The size of the panel. `WIDTH` and `HEIGHT` are the standard, and it is never narrower.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame {
    pub width: f32,
    pub height: f32,
    /// The corner that shows that it can be dragged. None while the panel is maximized.
    pub grip: Option<Corner>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Corner {
    pub is_right: bool,
    pub is_bottom: bool,
}

impl Frame {
    /// The height that the chart has in addition.
    fn extra(&self) -> f32 {
        (self.height - HEIGHT).max(0.0)
    }

    /// Whether the mouse can drag the left or right (-1 or 1) and the upper or lower (-1 or 1) edge there.
    pub fn edges_at(&self, (x, y): (f32, f32)) -> (i32, i32) {
        const EDGE: f32 = 5.0;
        const CORNER: f32 = 12.0;
        if self.grip.is_none() {
            return (0, 0);
        }
        let side = |place: f32, length: f32, reach: f32| i32::from(place >= length - reach) - i32::from(place < reach);
        let corner = (side(x, self.width, CORNER), side(y, self.height, CORNER));
        if corner.0 != 0 && corner.1 != 0 { corner } else { (side(x, self.width, EDGE), side(y, self.height, EDGE)) }
    }
}

/// Everything the panel shows.
pub struct Facts<'a> {
    pub readings: &'a Readings,
    pub history: &'a Excerpt,
    pub look: &'a Look,
    pub formatter: &'a Formatter,
    pub refresh: Refresh,
    pub cpu_view: CpuView,
    pub cpu_heat: CpuHeat,
    pub network_view: NetworkView,
    pub disk_view: DiskView,
    /// Whether the cores in Windows are threads.
    pub has_threads: bool,
    pub adapters: &'a [Adapter],
    pub hidden_adapters: &'a look::List,
    pub disks: &'a [Disk],
    pub hidden_disks: &'a look::List,
    /// What the drives report about themselves.
    pub drives: &'a Drives,
    /// The letters of the drives with the number of their disk.
    pub letters: &'a [(u32, char)],
    pub overlay_is_on: bool,
    /// Like `look`, but with the sections of the overlay.
    pub overlay_look: &'a Look,
    /// Whether these were chosen for the overlay. Otherwise they are those of the taskbar.
    pub overlay_has_choice: bool,
    pub transparency: u32,
    /// The keys that switch the overlay, as the text of a button, and what is below the name of that setting.
    pub shortcut: (String, String),
    pub service: Service,
    pub starts_at_login: bool,
    pub can_update: bool,
    pub version: &'a str,
    pub language: Language,
    pub dark: bool,
}

/// For example "1.180 U/min", "steht" or a dash.
fn speed_text(formatter: &Formatter, speed: Option<f64>) -> String {
    speed.map_or(MISSING.into(), |speed| formatter.speed(speed))
}

/// The devices with a tab, in the chosen order.
pub fn devices(readings: &Readings, look: &Look) -> Vec<Device> {
    let all = [
        (Device::Network, Section::Network),
        (Device::Disk, Section::Disk),
        (Device::Cpu, Section::Cpu),
        (Device::Gpu, Section::Gpu),
        (Device::Memory, Section::Memory),
        (Device::Cooling, Section::Fans),
        (Device::Power, Section::Power),
    ];
    // With all fans hidden, the tab is the way to bring them back.
    let has_tab = |section| readings.has(section) || section == Section::Fans && !readings.hidden_fans.is_empty();
    let present = all.iter().filter(|(_, section)| has_tab(*section));
    let mut devices: Vec<_> = present.map(|(device, _)| (*device, [device.segment()])).collect();
    look.order.sort(&mut devices, |device| &device.1);
    devices.into_iter().map(|device| device.0).collect()
}

impl Facts<'_> {
    fn gpu(&self, state: &State) -> Option<&Gpu> {
        let gpus = &self.readings.gpus;
        gpus.iter().find(|gpu| Some(gpu.id) == state.gpu).or(gpus.first())
    }

    fn has_package(&self) -> bool {
        self.readings.has(Section::PackageTemperature)
    }

    /// Without the letter of the unit, for example "61°".
    /// Nothing but dashes would be no use, for example on a virtual machine.
    fn shows_health(&self) -> bool {
        self.disk_view == DiskView::Health && self.drives.has_values(self.disks)
    }

    /// Without the letter of the unit, for example "61°".
    fn short_degrees(&self, celsius: f64) -> String {
        format!("{}°", split(&self.formatter.temperature(celsius, self.look.temperature)).0)
    }
}

// MARK: Texts

/// Splits a text such as "34 kbit/s".
fn split(text: &str) -> (&str, &str) {
    text.rsplit_once(' ').unwrap_or((text, ""))
}

/// The title of a choice without the explanation in brackets, and that explanation.
fn title_of<C: Choice>(choice: C) -> (&'static str, &'static str) {
    without_brackets(C::ALL.iter().find(|other| other.0 == choice).map_or("", |other| other.2))
}

fn without_brackets(title: &'static str) -> (&'static str, &'static str) {
    let title = tr(title);
    title.split_once(" (").map_or((title, ""), |(title, detail)| (title, detail.trim_end_matches(')')))
}

fn field<C: Choice>(prefix: &str, choice: C, current: C, title: &str, action: fn(C) -> Action) -> Field {
    let name = C::ALL.iter().find(|other| other.0 == choice).map_or("", |other| other.1);
    Field { key: format!("{prefix}:{name}"), title: tr(title).into(), on: choice == current, enabled: true, action: action(choice) }
}

fn fields<C: Choice>(prefix: &str, current: C, titles: &[(C, &str)], action: fn(C) -> Action) -> Vec<Field> {
    titles.iter().map(|(choice, title)| field(prefix, *choice, current, title, action)).collect()
}

/// Every choice with its full title.
fn titles<C: Choice>() -> Vec<(C, &'static str)> {
    C::ALL.iter().map(|choice| (choice.0, choice.2)).collect()
}

/// From fast to slow. In the list of all choices, the standard comes first.
fn refresh_titles() -> Vec<(Refresh, &'static str)> {
    let mut titles = titles::<Refresh>();
    titles.sort_by(|a, b| a.0.seconds().total_cmp(&b.0.seconds()));
    titles
}

/// The description of a network adapter without the words that say nothing, for example "Intel I226-V".
pub fn short_name(description: &str, name: &str) -> String {
    const NOISE: [&str; 14] = [
        "ethernet",
        "controller",
        "adapter",
        "network",
        "connection",
        "wireless",
        "family",
        "gigabit",
        "pcie",
        "device",
        "interface",
        "160mhz",
        "320mhz",
        "gbe",
    ];
    let plain = ["(R)", "(TM)", "(C)"].iter().fold(description.to_string(), |text, sign| text.replace(sign, " "));
    let words: Vec<_> = plain.split_whitespace().filter(|word| !NOISE.contains(&word.to_lowercase().as_str())).collect();
    let words = words.join(" ");
    if words == name { String::new() } else { words }
}

/// "Ethernet und WLAN". From three on only their number, followed by `kind`.
fn list_names(names: &[String], kind: &str) -> String {
    match names {
        [] => String::new(),
        [name] => name.clone(),
        [first, second] => fill("{} und {}", &[first, second]),
        _ => fill(&format!("{{}} {kind}"), &[&names.len()]),
    }
}

/// Product and drive letters. Without a product, the letters are the name.
pub fn disk_title(disk: &Disk, letters: &[(u32, char)]) -> (String, String) {
    let letters: Vec<_> = letters.iter().filter(|(number, _)| *number == disk.number).map(|(_, letter)| format!("{letter}:")).collect();
    let place = if letters.is_empty() { fill("Datenträger {}", &[&disk.number]) } else { letters.join(", ") };
    if disk.name.is_empty() { (place, String::new()) } else { (disk.name.clone(), place) }
}

pub fn device_color(device: Device, colors: &Palette) -> u32 {
    device.color(Colors::Automatic, colors.dark).unwrap_or(colors.dim)
}

/// The curves of memory modules in the order of Windows. More than these are not drawn.
const MODULES: [&str; 8] = ["Riegel 1", "Riegel 2", "Riegel 3", "Riegel 4", "Riegel 5", "Riegel 6", "Riegel 7", "Riegel 8"];
/// The names of more curves than this would cover each other.
const MOST_NAMED_MODULES: usize = 4;

/// Modules are often about as warm as each other, so each curve has a color of its own.
fn module_color(index: usize, dark: bool) -> Option<u32> {
    const COLORS: [Device; 4] = [Device::Cpu, Device::Disk, Device::Gpu, Device::Network];
    COLORS[index % COLORS.len()].color(Colors::Automatic, dark)
}

/// The name of the curve. Only the one of the cores is called like those of the other devices.
const PACKAGE: &str = "Package";

fn is_temperature(name: &str) -> bool {
    name == PACKAGE || module_of(name).is_some()
}

/// The number of the module that a curve belongs to. A single one is just called "Temperatur".
fn module_of(name: &str) -> Option<usize> {
    if name == "Temperatur" { Some(0) } else { MODULES.iter().position(|module| *module == name) }
}

/// Icon, title and key.
fn describe(device: Device) -> (Icon, &'static str, &'static str) {
    let (icon, title, key) = match device {
        Device::Network => (Icon::Net, "Netzwerk", "tab:network"),
        Device::Disk => (Icon::Disk, "Festplatte", "tab:disk"),
        Device::Cpu => (Icon::Cpu, "CPU", "tab:cpu"),
        Device::Gpu => (Icon::Gpu, "GPU", "tab:gpu"),
        Device::Memory => (Icon::Memory, "RAM", "tab:memory"),
        Device::Cooling => (Icon::Fan, "Kühlung", "tab:cooling"),
        Device::Power => (Icon::Bolt, "Strom", "tab:power"),
        Device::FrameRate => (Icon::FrameRate, "FPS", "tab:frameRate"),
    };
    (icon, tr(title), key)
}

/// The name of a curve. The code knows it by the German one.
fn curve_name(name: &str) -> String {
    match MODULES.iter().position(|module| *module == name) {
        Some(index) => fill("Riegel {}", &[&(index + 1)]),
        None => tr(name).into(),
    }
}

/// What the wattage means, in German, and the number, if there is one.
fn power(power: Option<Power>) -> (&'static str, Option<f64>) {
    match power {
        Some(Power::OnBattery(watts)) => ("Verbrauch", watts),
        Some(Power::PluggedIn(Some(watts))) if watts < -0.05 => ("Akku gibt ab", Some(-watts)),
        Some(Power::PluggedIn(Some(watts))) if watts <= 0.05 => ("Akku lädt nicht", Some(0.0)),
        Some(Power::PluggedIn(watts)) => ("Akku lädt mit", watts),
        None => ("Verbrauch", None),
    }
}

// MARK: Places

/// The edges of `count` tabs on whole units, on a panel of this width.
pub fn tab_edges(count: usize, width: f32) -> Vec<f32> {
    let width = width - 2.0 * BORDER;
    (0..=count).map(|index| BORDER + (width * index as f32 / count.max(1) as f32).round()).collect()
}

/// Where a dragged tab goes whose left edge is at `left`.
pub fn tab_target(count: usize, width: f32, left: f32) -> usize {
    let edges = tab_edges(count, width);
    (0..count).min_by(|a, b| (edges[*a] - left).abs().total_cmp(&(edges[*b] - left).abs())).unwrap_or(0)
}

/// The transparency for a position of the mouse on the slider.
pub fn slider_value(area: &Area, x: f32) -> u32 {
    let share = (x - area.left - THUMB / 2.0) / (area.width() - THUMB);
    (share.clamp(0.0, 1.0) * MAX_TRANSPARENCY as f32).round() as u32
}

fn row(column: Area, index: usize) -> Area {
    Area::new(column.left, column.top + 24.0 + ROW * index as f32, column.width(), ROW)
}

/// The whole panel. Lower than `HEIGHT`, its middle scrolls.
pub fn scene(facts: &Facts, state: &State, frame: Frame, measure: Measure) -> Scene {
    let Frame { width, height, .. } = frame;
    let colors = if facts.dark { &DARK } else { &LIGHT };
    let mut builder = Builder::new(measure, colors, state, (LEFT, width - LEFT));
    builder.scene.width = width;
    let b = &mut builder;
    let devices = devices(facts.readings, facts.look);
    let page = match state.page {
        Page::Device(device) if !devices.contains(&device) => Page::Device(devices[0]),
        page => page,
    };
    b.block(Area::new(0.0, 0.0, width, height), 0.0, colors.panel);
    tabs(b, facts, &devices, page);

    if !matches!(page, Page::Device(_)) {
        let content = (width - 2.0 * LEFT).min(WIDEST_PAGE);
        b.left = ((width - content) / 2.0).round();
        b.right = b.left + content;
    }
    let area = Area { left: BORDER, top: PAGE_TOP, right: width - BORDER, bottom: height - BORDER - TOOLS };
    b.scene.page = area;
    b.scene.page_overflow = (PAGE - area.height()).max(0.0);
    let scroll = state.page_scroll.clamp(0.0, b.scene.page_overflow);
    let first = (b.scene.marks.len(), b.scene.elements.len());
    b.clipped(Scroller::Page, area, |b| match page {
        Page::Device(device) => device_page(b, facts, device, scroll, frame.extra()),
        Page::Looks => looks_page(b, facts),
        Page::Units => units_page(b, facts),
        Page::Overlay => overlay_page(b, facts, frame.extra()),
        Page::System => system_page(b, facts),
    });
    if b.scene.page_overflow > 0.0 {
        move_up(&mut b.scene, first, scroll, &area);
        let track = Area { left: area.right - 11.0, ..area };
        scroll_bar(b, "scroll:page", Scroller::Page, track, scroll, b.scene.page_overflow);
    }

    tools(b, page, state.is_pinned, &frame);
    grip(b, &frame);
    lifted_tab(b, facts, &devices);
    list(b, facts, height);
    hint(b, height);
    focus(b);
    builder.scene
}

/// Moves what was added after `first`, but not the clip that cuts it.
fn move_up(scene: &mut Scene, first: (usize, usize), by: f32, page: &Area) {
    let shift = |area: &mut Area| {
        area.top -= by;
        area.bottom -= by;
    };
    for mark in &mut scene.marks[first.0 + 1..] {
        match mark {
            Mark::Block { area, .. }
            | Mark::Frame { area, .. }
            | Mark::Shadow { area, .. }
            | Mark::Picture { area, .. }
            | Mark::Clip(area) => shift(area),
            Mark::Text { place, .. } | Mark::Icon { place, .. } => place.1 -= by,
            Mark::Dot { middle, .. } | Mark::Halves { middle, .. } => middle.1 -= by,
            Mark::Curve { points, .. } | Mark::Shape { points, .. } => points.iter_mut().for_each(|point| point.1 -= by),
            Mark::Unclip => {}
        }
    }
    for element in &mut scene.elements[first.1..] {
        shift(&mut element.area);
        shift(&mut element.frame.0);
        if let Some((Scroller::Column, clip)) = &mut element.clip {
            shift(clip);
            *clip = clip.cut(page);
        }
    }
    scene.plot.iter_mut().for_each(shift);
    shift(&mut scene.column);
}

fn scroll_bar(b: &mut Builder, key: &str, scroller: Scroller, track: Area, scroll: f32, overflow: f32) {
    let length = (track.height() * track.height() / (track.height() + overflow)).max(24.0);
    let speed = overflow / (track.height() - length);
    let width = if b.is_hovered(key) || b.is_pressed(key) { 6.0 } else { 3.0 };
    let bar = Area::new(track.middle().0 - width / 2.0, track.top + scroll / speed, width, length);
    b.block(bar, width / 2.0, b.colors.switch_border);
    b.element(key, tr("Bildlauf"), Role::Text, track, Act::Scroll(scroller, speed));
}

// MARK: Tabs

/// A number, its unit and its color.
type Value = (String, String, Heat);

fn value(text: &str) -> Value {
    let (number, unit) = split(text);
    (number.into(), unit.into(), Heat::Normal)
}

fn tab_values(facts: &Facts, device: Device) -> Vec<Value> {
    let Facts { readings, look, formatter, .. } = facts;
    let share = |share: Option<f64>| value(&share.map_or(MISSING.into(), percent));
    let degrees = |celsius: Option<f64>| celsius.map(|celsius| (facts.short_degrees(celsius), String::new(), Heat::new(celsius)));
    let gpu = readings.gpus.first();
    match device {
        Device::Network => {
            let combined = look.layout == Layout::Combined;
            let (arrow, rate): (_, fn(&Rate) -> f64) = if combined { ("↕", Rate::total) } else { ("↓", |rate| rate.download) };
            let text = formatter.rate(rate(&readings.history.last()), readings.history.recent_peak(rate), look.bandwidth);
            let (number, unit, heat) = value(&text);
            vec![(format!("{arrow} {number}"), unit, heat)]
        }
        Device::Disk => vec![value(&formatter.disk_rate(readings.disk.last().total(), readings.disk.recent_peak(Rate::total)))],
        Device::Cpu => {
            let temperature = degrees(readings.sensors.as_ref().and_then(|sensors| sensors.cpu));
            [share(readings.cpu)].into_iter().chain(temperature).collect()
        }
        Device::Gpu => {
            let temperature = degrees(gpu.and_then(|gpu| gpu.temperature));
            [share(gpu.and_then(|gpu| gpu.load))].into_iter().chain(temperature).collect()
        }
        Device::Memory => vec![share(readings.memory.map(|memory| memory.share()))],
        Device::Cooling => {
            let temperature = degrees(readings.sensors.as_ref().and_then(|sensors| sensors.cpu));
            let (number, mut unit, heat) = value(&speed_text(formatter, fans::main(&readings.fans).and_then(|fan| fan.speed)));
            // There is no room for it next to the temperature.
            if temperature.is_some() {
                unit.clear();
            }
            temperature.into_iter().chain([(number, unit, heat)]).collect()
        }
        Device::Power | Device::FrameRate => {
            vec![value(&power(readings.power).1.map_or(MISSING.into(), |watts| formatter.watts(watts)))]
        }
    }
}

fn tabs(b: &mut Builder, facts: &Facts, devices: &[Device], page: Page) {
    let colors = b.colors;
    let width = b.scene.width;
    let edges = tab_edges(devices.len(), width);
    let chosen = devices.iter().position(|device| page == Page::Device(*device));
    let lifted = b.state.lifted.and_then(|(lifted, _)| devices.iter().position(|device| *device == lifted));
    let line = if chosen.is_some() { colors.border } else { colors.divider };
    b.block(Area { left: BORDER, top: PAGE_TOP - 1.0, right: width - BORDER, bottom: PAGE_TOP }, 0.0, line);
    for (index, device) in devices.iter().enumerate() {
        let slot = Area { left: edges[index], top: BORDER, right: edges[index + 1], bottom: PAGE_TOP };
        let (_, title, key) = describe(*device);
        let spoken: Vec<_> =
            tab_values(facts, *device).iter().map(|(number, unit, _)| format!("{number} {unit}").trim().to_string()).collect();
        let element = b.element(key, format!("{title}: {}", spoken.join(", ")), Role::Tab, slot, Act::Show(Page::Device(*device)));
        (element.on, element.group, element.frame) = (chosen == Some(index), Some("tabs"), (slot.grown(-4.0), 4.0));
        if lifted == Some(index) {
            // The gap it leaves behind.
            b.block(slot, 0.0, colors.well);
            b.frame(slot, 0.0, 1.0, colors.border);
            continue;
        }
        let shift = b.state.shifts.iter().find(|shift| shift.0 == *device).map_or(0.0, |shift| shift.1);
        let area = Area { left: slot.left + shift, right: slot.right + shift, ..slot };
        if chosen == Some(index) {
            b.block(area, 0.0, colors.well);
            if area.left > BORDER {
                b.block(Area { right: area.left + 1.0, ..area }, 0.0, colors.border);
            }
            if area.right < width - BORDER {
                b.block(Area { left: area.right - 1.0, ..area }, 0.0, colors.border);
            }
            b.block(Area { bottom: area.top + 2.0, ..area }, 0.0, colors.accent);
        } else {
            let above_line = Area { bottom: PAGE_TOP - 1.0, ..area };
            if b.is_pressed(key) && lifted.is_none() {
                b.block(above_line, 0.0, colors.pressed);
            } else if b.is_hovered(key) && lifted.is_none() {
                b.block(above_line, 0.0, colors.hover);
            }
            let is_beside = |other: Option<usize>| other.is_some_and(|other| index == other || index == other + 1);
            if index > 0 && !is_beside(chosen) && !is_beside(lifted) {
                b.block(Area::new(area.left, BORDER + 20.0, 1.0, 64.0), 0.0, colors.divider);
            }
        }
        tab(b, facts, *device, area, devices.len(), chosen == Some(index));
    }
}

fn tab(b: &mut Builder, facts: &Facts, device: Device, area: Area, count: usize, is_chosen: bool) {
    let colors = b.colors;
    let padding = if count > 5 { 8.0 } else { 12.0 };
    let inner = Area { left: area.left + padding, right: area.right - padding, ..area };
    let (icon, title, key) = describe(device);
    let grip = (area.middle().0.round() - 7.0, area.top + 10.0);
    let alpha = if b.is_hovered(key) { 1.0 } else { 0.75 };
    b.scene.marks.push(Mark::Icon { icon: Icon::Grip, set: IconSet::Ssd, size: 14.0, place: grip, color: colors.dim, alpha });

    // With all seven, the longest texts would not fit into the narrowest panel.
    let shrink = |needed: f32| if count > 6 { (inner.width() / needed).min(1.0) } else { 1.0 };
    let titles = [Device::Network, Device::Disk, Device::Cooling].map(|device| b.width(describe(device).1, NORMAL, true));
    let widest = titles.into_iter().fold(0.0, f32::max);
    let share = shrink(22.0 + widest);
    b.icon(icon, 16.0 * share, (inner.left, area.top + 26.0), device_color(device, colors));
    let line = baseline(area.top + 16.0, 20.0, NORMAL);
    let color = if is_chosen { colors.text } else { colors.dim };
    let right = b.text(title, NORMAL * share, is_chosen, (inner.left + 22.0 * share, line), color);
    if device == Device::Cpu && facts.service == Service::Outdated {
        b.dot((right + 8.0, area.top + 27.0), 3.0, colors.warm, None);
    }

    let line = baseline(area.top + 38.0, 20.0, NORMAL);
    let values = tab_values(facts, device);
    let width =
        |(number, unit, _): &Value| b.width(number, NORMAL, true) + if unit.is_empty() { 0.0 } else { 3.0 + b.width(unit, SMALL, false) };
    let share = shrink(values.iter().map(width).sum::<f32>() + 12.0 * (values.len() - 1) as f32);
    let mut left = inner.left;
    for (number, unit, heat) in values {
        let color = if number == MISSING { colors.dim } else { colors.heat(heat) };
        left = b.text(&number, NORMAL * share, true, (left, line), color);
        if !unit.is_empty() {
            left = b.text(&unit, SMALL * share, false, (left + 3.0 * share, line), colors.dim);
        }
        left += 12.0 * share;
    }

    let space = Area::new(inner.left, area.top + 64.0, inner.width(), 26.0);
    let first = facts.readings.gpus.first().map(|gpu| gpu.id);
    let chart = if device == Device::Disk { disk_total(facts) } else { Chart::new(facts, device, first) };
    let span = facts.history.range.seconds();
    // The line is thick and must not be cut at the edges.
    let plot = Plot { area: Area { top: space.top + 1.0, bottom: space.bottom - 1.0, ..space }, is_mirrored: chart.is_mirrored, span };
    let zero = if chart.is_mirrored { plot.zero() } else { space.bottom };
    // Only the loads. Those are filled.
    for series in chart.series.into_iter().filter(|series| series.fill.is_some()) {
        curve(b, &plot, &Series { fill: Some(0.2), width: 1.25, ..series }, device_color(device, colors), zero);
    }
}

/// The tab that hangs at the mouse.
fn lifted_tab(b: &mut Builder, facts: &Facts, devices: &[Device]) {
    let Some((device, left)) = b.state.lifted else { return };
    let width = tab_edges(devices.len(), b.scene.width)[1] - BORDER;
    let area = Area::new(left, BORDER + 6.0, width, TABS);
    b.shadow(area, 6.0, 0.5);
    b.block(area, 6.0, b.colors.lifted);
    b.frame(area, 6.0, 1.0, b.colors.accent);
    tab(b, facts, device, area, devices.len(), b.state.page == Page::Device(device));
}

// MARK: Chart

/// The curves of a device with the numbers and units beside them.
struct Chart {
    series: Vec<Series>,
    is_mirrored: bool,
    left: ([String; 5], &'static str),
    right: Option<([String; 5], &'static str)>,
}

pub fn peak(history: &Excerpt, value: impl Fn(&Sample) -> Option<f64>) -> f64 {
    history
        .samples
        .iter()
        .filter(|sample| history.now() - sample.time <= history.range.seconds() + 0.5)
        .filter_map(value)
        .fold(0.0, f64::max)
}

fn gpu_sample(sample: &Sample, id: Option<Id>) -> Option<&GpuSample> {
    sample.gpus.iter().find(|gpu| Some(gpu.id) == id)
}

/// Reading and writing together for the small curve.
fn disk_total(facts: &Facts) -> Chart {
    let value = |sample: &Sample| sample.disk.map(|rate| rate.total());
    let top = chart::disk_scale(peak(facts.history, value)).top;
    Chart { series: vec![Series::new("", facts.history, value, top)], is_mirrored: false, left: Default::default(), right: None }
}

/// The curve of a fan. It starts at 0.
fn speeds(history: &Excerpt, fan: &Fan) -> Series {
    let value = |sample: &Sample| sample.fan(fan.place);
    Series::new("", history, value, speed_scale(peak(history, value)))
}

impl Chart {
    fn new(facts: &Facts, device: Device, gpu: Option<Id>) -> Self {
        let Facts { history, formatter, look, readings, .. } = facts;
        let share = |value: fn(&Sample) -> Option<f64>, name| Series::new(name, history, value, 1.0);
        let plain = |series, right| Self { series, is_mirrored: false, left: (chart::labels(100.0, false, formatter), "%"), right };
        // From 0 to 100 °C in both units.
        let degrees = || match look.temperature {
            TemperatureUnit::Celsius => (chart::labels(100.0, false, formatter), "°C"),
            TemperatureUnit::Fahrenheit => ([212.0, 167.0, 122.0, 77.0, 32.0].map(|degrees| chart::number(degrees, formatter)), "°F"),
        };
        let temperature = |series: Series| Series { dash: Dash::Dots(2.0, 4.0), fill: None, ..series };
        match device {
            Device::Network if look.layout == Layout::Combined => {
                let value = |sample: &Sample| sample.network.map(|rate| rate.total());
                let scale = chart::rate_scale(peak(history, value), look.bandwidth);
                let series = Series { arrow: "↕ ", ..Series::new("Summe", history, value, scale.top) };
                Self { left: (chart::labels(scale.shown, false, formatter), scale.unit), ..plain(vec![series], None) }
            }
            Device::Network | Device::Disk => {
                type Part = fn(&Sample) -> Option<f64>;
                let parts: [(&str, &str, Part); 2] = if device == Device::Network {
                    [
                        ("↑ ", "Upload", |sample| sample.network.map(|rate| rate.upload)),
                        ("↓ ", "Download", |sample| sample.network.map(|rate| rate.download)),
                    ]
                } else {
                    [
                        ("", "Liest", |sample| sample.disk.map(|rate| rate.download)),
                        ("", "Schreibt", |sample| sample.disk.map(|rate| rate.upload)),
                    ]
                };
                let peak = parts.iter().map(|part| peak(history, part.2)).fold(0.0, f64::max);
                let scale = if device == Device::Disk { chart::disk_scale(peak) } else { chart::rate_scale(peak, look.bandwidth) };
                let series = parts.into_iter().zip([false, true]).map(|((arrow, name, value), is_downwards)| Series {
                    arrow,
                    is_downwards,
                    width: 1.5,
                    fill: Some(0.2),
                    ..Series::new(name, history, value, scale.top)
                });
                let left = (chart::labels(scale.shown, true, formatter), scale.unit);
                Self { series: series.collect(), is_mirrored: true, left, right: None }
            }
            Device::Cpu => {
                let mut series = vec![share(|sample| sample.cpu, "Auslastung")];
                if readings.sensors.is_some() {
                    series.push(temperature(if facts.has_package() && facts.cpu_heat == CpuHeat::Package {
                        Series::new(PACKAGE, history, |sample| sample.package_temperature, 100.0)
                    } else {
                        Series::new("Temperatur", history, |sample| sample.cpu_temperature, 100.0)
                    }));
                }
                plain(series, readings.sensors.is_some().then(degrees))
            }
            Device::Gpu => {
                let of_gpu = |name, value: fn(&GpuSample) -> Option<f64>, top| {
                    Series::new(name, history, |sample| gpu_sample(sample, gpu).and_then(value), top)
                };
                let mut series = vec![of_gpu("Auslastung", |gpu| gpu.load, 1.0)];
                let memory = of_gpu("VRAM", |gpu| gpu.memory, 1.0);
                series.extend(memory.has_values().then_some(Series { width: 1.5, dash: Dash::Lines(7.0, 4.0), fill: None, ..memory }));
                let heat = temperature(of_gpu("Temperatur", |gpu| gpu.temperature, 100.0));
                let has_temperature = heat.has_values();
                series.extend(has_temperature.then_some(heat));
                plain(series, has_temperature.then(degrees))
            }
            Device::Memory => {
                let right = readings.memory.map(|memory| {
                    let total = memory.total as f64 / (1u64 << 30) as f64;
                    let label = |share: f64| chart::number((total * share * 10.0).round() / 10.0, formatter);
                    ([1.0, 0.75, 0.5, 0.25, 0.0].map(label), "GB")
                });
                let count = readings.sensors.as_ref().map_or(0, |sensors| sensors.memory.len());
                let names = if count == 1 { &["Temperatur"][..] } else { &MODULES[..count.min(MODULES.len())] };
                let modules = names.iter().enumerate().map(|(index, name)| Series {
                    color: module_color(index, facts.dark),
                    ..temperature(Series::new(name, history, |sample| sample.module(index), 100.0))
                });
                // Not every module has a sensor.
                let modules: Vec<_> = modules.filter(Series::has_values).collect();
                let right = if modules.is_empty() { right } else { Some(degrees()) };
                plain([vec![share(|sample| sample.memory, "Belegt")], modules].concat(), right)
            }
            Device::Cooling => {
                let fan = fans::main(&readings.fans);
                plain(fan.map(|fan| speeds(history, fan)).into_iter().collect(), None)
            }
            Device::Power | Device::FrameRate => {
                let scale = chart::power_scale(peak(history, |sample| sample.power));
                // Earlier values may have had another meaning than the present one.
                let series = Series::new("Leistung", history, |sample| sample.power, scale.top);
                Self { left: (chart::labels(scale.shown, false, formatter), scale.unit), ..plain(vec![series], None) }
            }
        }
    }
}

/// One curve with the area between it and `zero`.
fn curve(b: &mut Builder, plot: &Plot, series: &Series, color: u32, zero: f32) {
    for run in series.runs(plot).into_iter().map(chart::widened) {
        if let ([(first, _), .., (last, _)], Some(alpha)) = (&run[..], series.fill) {
            let mut points = run.clone();
            points.extend([(*last, zero), (*first, zero)]);
            b.shape(points, color, alpha);
        }
        b.curve(run, series.width, series.dash, color);
    }
}

/// `extra` is the height in addition to the standard. The chart gets it, except for what a long list needs.
fn device_page(b: &mut Builder, facts: &Facts, device: Device, scroll: f32, extra: f32) {
    let colors = b.colors;
    let color = device_color(device, colors);
    let rows = match device {
        Device::Network => facts.adapters.len(),
        Device::Disk => facts.disks.len(),
        _ => 0,
    };
    let list = COLUMN + (ROW * rows as f32 - COLUMN).clamp(0.0, extra / 2.0);
    let well = Area::new(BORDER, PAGE_TOP, b.scene.width - 2.0 * BORDER, CHART + extra - (list - COLUMN));
    let well = if device == Device::Cooling { Area { bottom: PAGE_TOP + PAGE + extra, ..well } } else { well };
    b.block(well, 0.0, colors.well);
    b.block(Area { top: well.bottom - 1.0, ..well }, 0.0, colors.border);
    chart_head(b, facts, device);
    let mouse = b.state.mouse.filter(|_| b.state.list.is_none() && b.state.lifted.is_none() && b.state.pressed.is_none());
    // A scrolled chart reaches below the tabs.
    let mouse = mouse.filter(|mouse| b.scene.page.contains(*mouse)).map(|(x, y)| (x, y + scroll));
    if device == Device::Cpu && facts.cpu_view == CpuView::Cores {
        core_charts(b, facts, mouse, well.bottom - BELOW_CHART);
        columns(b, facts, device, well.bottom + 14.0, list);
        return;
    }
    if device == Device::Network && facts.network_view == NetworkView::Quality {
        quality::charts(b, facts, mouse, well.bottom - BELOW_CHART);
        columns(b, facts, device, well.bottom + 14.0, list);
        return;
    }
    if device == Device::Disk && facts.shows_health() {
        drive_rows(b, facts, mouse, well.bottom - BELOW_CHART);
        columns(b, facts, device, well.bottom + 14.0, list);
        return;
    }
    if device == Device::Cooling {
        cooling_page(b, facts, mouse, well.bottom);
        return;
    }

    let gpu = facts.gpu(b.state).map(|gpu| gpu.id);
    let chart = Chart::new(facts, device, gpu);
    let raster = Area {
        left: BORDER + 52.0,
        top: PAGE_TOP + 70.0,
        right: b.right - if chart.right.is_some() { 34.0 } else { 0.0 },
        bottom: well.bottom - BELOW_CHART,
    };
    let plot = Plot { area: raster, is_mirrored: chart.is_mirrored, span: facts.history.range.seconds() };
    b.scene.plot = Some(raster);
    grid(b, &plot, &chart, facts.history.range);
    extremes(b, facts, device, &plot, &chart, gpu);

    for series in &chart.series {
        curve(b, &plot, series, series.color.unwrap_or(color), plot.zero());
    }
    let names: Vec<_> = chart.series.iter().map(|series| format!("{}{}", series.arrow, curve_name(series.name))).collect();
    let left = raster.left + 10.0;
    let places = if chart.is_mirrored {
        vec![raster.top + 20.0, raster.bottom - 12.0]
    } else {
        let widths: Vec<_> = names.iter().map(|name| b.width(name, SMALL, false)).collect();
        chart::name_places(&plot, &chart.series, &widths, left)
    };
    let is_crowded = device == Device::Memory && chart.series.len() > 1 + MOST_NAMED_MODULES;
    for ((name, series), place) in names.iter().zip(&chart.series).zip(places) {
        if series.has_values() && !(is_crowded && series.color.is_some()) {
            b.halo_text(name, SMALL, false, (left, place), series.color.unwrap_or(colors.text), Some(colors.well));
        }
    }
    for series in &chart.series {
        if let Some((_, Some(share))) = series.points.last() {
            let place = (raster.right, plot.y(*share, series.is_downwards));
            b.dot(place, 3.0, series.color.unwrap_or(color), Some((2.0, colors.well)));
        }
    }
    if let Some(mouse) = mouse {
        reading_mark(b, facts, device, &plot, &chart, mouse, gpu);
    }
    columns(b, facts, device, well.bottom + 14.0, list);
}

/// A small chart for every core.
fn core_charts(b: &mut Builder, facts: &Facts, mouse: Option<(f32, f32)>, bottom: f32) {
    let colors = b.colors;
    let history = facts.history;
    let area = Area { left: b.left, top: PAGE_TOP + 52.0, right: b.right, bottom };
    let (cells, text) = chart::cells(history.samples.last().map_or(0, |sample| sample.cores.len()), &area);
    if cells.is_empty() {
        let nothing = tr("gerade kein Messwert");
        b.centered(nothing, NORMAL, false, area, colors.dim);
        b.info("cores", nothing, area);
        return;
    }
    b.scene.plot = Some(area);
    let plot = |cell: &Area| Plot { area: Area { top: cell.top + text, ..*cell }, is_mirrored: false, span: history.range.seconds() };
    let kind = if facts.has_threads { "Thread" } else { tr("Kern") };
    let load = |sample: &Sample, index: usize| sample.cores.get(index).map(|load| f64::from(*load));
    let shown = |sample: &Sample, index| load(sample, index).map_or(MISSING.into(), percent);
    // The core below the mouse and the measurement next to it.
    let marked = mouse.and_then(|mouse| {
        let index = cells.iter().position(|cell| plot(cell).area.contains(mouse))?;
        Some((index, &history.samples[chart::nearest(history, &plot(&cells[index]), mouse.0)?]))
    });

    // The longest texts decide for all cells, so that nothing changes with the values.
    let space = cells[0].width() - b.width("100 %", SMALL, true) - 6.0;
    let fits_name = b.width(&format!("{kind} {}", cells.len()), SMALL, false) <= space;
    let fits_number = b.width(&cells.len().to_string(), SMALL, false) <= space;
    for (index, cell) in cells.iter().enumerate() {
        let number = (index + 1).to_string();
        let name = format!("{kind} {number}");
        let value = shown(marked.map_or(&history.samples[history.samples.len() - 1], |marked| marked.1), index);
        if text > 0.0 {
            let line = baseline(cell.top, text, SMALL);
            b.text_to(&value, SMALL, true, (cell.right, line), colors.text);
            if fits_name || fits_number {
                b.text(if fits_name { &name } else { &number }, SMALL, false, (cell.left, line), colors.dim);
            }
        }
        let plot = plot(cell);
        b.frame(plot.area, 0.0, 1.0, colors.grid);
        b.block(Area::new(plot.area.left, plot.lines()[2], plot.area.width(), 1.0), 0.0, colors.grid);
        b.scene.marks.push(Mark::Clip(plot.area));
        let series = Series { width: 1.25, ..Series::new("", history, |sample| load(sample, index), 1.0) };
        curve(b, &plot, &series, device_color(Device::Cpu, colors), plot.zero());
        if let Some((_, sample)) = marked {
            let x = plot.x(history.now() - sample.time).clamp(plot.area.left, plot.area.right - 1.0);
            let line = Area { left: x, right: x + 1.0, ..plot.area };
            b.scene.marks.push(Mark::Block { area: line, radius: 0.0, color: colors.text, alpha: 0.7 });
        }
        b.scene.marks.push(Mark::Unclip);
        b.info(&format!("core:{number}"), &format!("{name}: {value}"), *cell);
    }

    let times = chart::times(history.range);
    let line = area.bottom + 20.0;
    b.text(&times[0], SMALL, false, (area.left, line), colors.dim);
    b.text_to(&times[times.len() - 1], SMALL, false, (area.right, line), colors.dim);
    let middle = marked.map_or(tr("jeweils 0 bis 100 %").into(), |(index, sample)| {
        let when = chart::age_text(history.now() - sample.time, history.range, facts.formatter);
        format!("{kind} {}, {when}: {}", index + 1, shown(sample, index))
    });
    b.text(&middle, SMALL, false, (area.middle().0 - b.width(&middle, SMALL, false) / 2.0, line), colors.dim);
}

/// A line of the page for the fans.
const LOWEST_FAN: f32 = 36.0;
const HIGHEST_FAN: f32 = 96.0;
const TILE: f32 = 52.0;
/// The temperature of a memory module, in a single line. It leaves room for eight fans without scrolling.
const MODULE: f32 = 28.0;

/// Shows how something went, in a small area without numbers. `marked` is the sample at the mouse.
pub fn small_curve(b: &mut Builder, history: &Excerpt, plot: &Plot, series: &Series, color: u32, marked: Option<&Sample>) {
    b.scene.marks.push(Mark::Clip(plot.area));
    curve(b, plot, series, color, plot.zero());
    if let Some(sample) = marked {
        let x = plot.x(history.now() - sample.time).clamp(plot.area.left, plot.area.right - 1.0);
        let line = Area { left: x, right: x + 1.0, ..plot.area };
        b.scene.marks.push(Mark::Block { area: line, radius: 0.0, color: b.colors.text, alpha: 0.7 });
    }
    b.scene.marks.push(Mark::Unclip);
}

/// The temperatures of the memory modules, at most four next to each other. Gives back where each one has its curve.
fn module_tiles(strip: Area, count: usize, span: f64) -> Vec<(Area, Plot)> {
    const GAP: f32 = 6.0;
    let columns = count.clamp(1, 4);
    let width = ((strip.width() + GAP) / columns as f32 - GAP).floor();
    (0..count)
        .map(|index| {
            let (row, column) = ((index / columns) as f32, (index % columns) as f32);
            let tile = Area::new(strip.left + (width + GAP) * column, strip.top + (MODULE + GAP) * row, width, MODULE);
            let curve = Area { left: tile.left + 78.0, top: tile.top + 4.0, right: tile.right - 50.0, bottom: tile.bottom - 4.0 };
            (tile, Plot { area: curve, is_mirrored: false, span })
        })
        .collect()
}

/// A line for every drive: name, temperature with its curve, wear and how much was written.
fn drive_rows(b: &mut Builder, facts: &Facts, mouse: Option<(f32, f32)>, bottom: f32) {
    const LOWEST: f32 = 24.0;
    const TWO_LINES: f32 = 40.0;
    const HIGHEST: f32 = 72.0;
    const NUMBER: f32 = 84.0;
    const GAP: f32 = 12.0;
    let colors = b.colors;
    let Facts { history, formatter, look, .. } = facts;
    if history.samples.is_empty() {
        return;
    }
    let color = device_color(Device::Disk, colors);
    let mut disks: Vec<_> = facts.disks.iter().collect();
    disks.sort_by_key(|disk| disk.number);

    let head = PAGE_TOP + 48.0;
    let lines = Area { left: b.left, top: head + 20.0, right: b.right, bottom };
    let most = ((lines.height() / LOWEST) as usize).max(1);
    let rest = if disks.len() > most { disks.split_off(most - 1).len() } else { 0 };
    let count = disks.len() + usize::from(rest > 0);
    let height = (lines.height() / count as f32).clamp(LOWEST, HIGHEST);
    let lines = Area { bottom: lines.bottom.min(lines.top + height * count as f32), ..lines };
    let line = |index: usize| Area::new(lines.left, lines.top + height * index as f32, lines.width(), height);
    let names = Area { left: b.left + 24.0, right: b.left + if lines.width() > 700.0 { 284.0 } else { 196.0 }, ..lines };
    let rights = [2.0, 1.0, 0.0].map(|index| b.right - index * NUMBER);
    let curves = Area { left: names.right + GAP, right: (rights[0] - 52.0 - GAP).round(), ..lines };
    let plot = |index: usize| {
        let area = Area { top: line(index).top + 5.0, bottom: line(index).bottom - 5.0, ..curves };
        Plot { area, is_mirrored: false, span: history.range.seconds() }
    };
    b.scene.plot = Some(curves);
    let marked = mouse.and_then(|mouse| {
        let plot = (0..disks.len()).map(plot).find(|plot| plot.area.contains(mouse))?;
        Some(&history.samples[chart::nearest(history, &plot, mouse.0)?])
    });

    let at = baseline(head, 20.0, SMALL);
    let scale = if look.temperature == TemperatureUnit::Celsius { "0 bis 100 °C" } else { "32 bis 212 °F" };
    b.text(tr(scale), SMALL, false, (curves.left, at), colors.dim);
    for (title, right) in ["Temperatur", "Verschleiß", "Geschrieben"].into_iter().zip(rights) {
        b.text_to(tr(title), SMALL, false, (right, at), colors.dim);
    }
    for (index, disk) in disks.iter().enumerate() {
        let (line, plot) = (line(index), plot(index));
        let (place, health) = facts.drives.of(disk).unzip();
        let health = health.cloned().unwrap_or_default();
        let celsius = match marked {
            Some(sample) => place.and_then(|place| sample.drive(place)),
            None => health.temperature,
        };
        let values = [
            celsius.map(|celsius| formatter.temperature(celsius, look.temperature)),
            health.wear.map(percent),
            health.written.map(|bytes| formatter.terabytes(bytes)),
        ]
        .map(|value| value.unwrap_or(MISSING.into()));
        let (name, letters) = disk_title(disk, facts.letters);
        let title = if letters.is_empty() { name.clone() } else { format!("{name} ({letters})") };
        let alert = health.warning.map(tr);
        let warning = alert.map_or(String::new(), |alert| fill(", Warnung: {}", &[&alert]));
        let [temperature, wear, written] = &values;
        let spoken = fill("{}: {}, Verschleiß {}, geschrieben {}", &[&title, temperature, wear, written]) + &warning;
        b.info(&format!("drive:{}", disk.id), &spoken, line).hint = Some(format!("{title}{warning}"));

        b.block(Area { bottom: line.top + 1.0, ..line }, 0.0, colors.divider);
        b.icon(Icon::Disk, 16.0, (line.left, line.middle().1), color);
        // The warning is more important than the letters.
        let alarm = colors.heat(Heat::Warm);
        let (detail, color_of_detail) = alert.map_or((letters.as_str(), colors.dim), |alert| (alert, alarm));
        let color_of_name = if alert.is_some() { alarm } else { colors.text };
        let shown = fit(&name, NORMAL, false, names.width(), b.measure);
        if height >= TWO_LINES && !detail.is_empty() {
            let top = line.middle().1 - 19.0;
            b.text(&shown, NORMAL, false, (names.left, baseline(top, 20.0, NORMAL)), colors.text);
            let detail = fit(detail, SMALL, false, names.width(), b.measure);
            b.text(&detail, SMALL, false, (names.left, baseline(top + 20.0, 18.0, SMALL)), color_of_detail);
        } else {
            b.text(&shown, NORMAL, false, (names.left, baseline(line.top, height, NORMAL)), color_of_name);
        }

        let temperature = |sample: &Sample| place.and_then(|place| sample.drive(place));
        let series = Series { dash: Dash::Dots(2.0, 4.0), fill: None, ..Series::new("", history, temperature, 100.0) };
        if series.has_values() {
            b.block(plot.area, 3.0, colors.panel);
            small_curve(b, history, &plot, &series, color, marked);
        }
        let heat = celsius.map_or(Heat::Normal, Heat::new);
        for ((text, right), heat) in values.iter().zip(rights).zip([heat, Heat::Normal, Heat::Normal]) {
            let (number, unit) = split(text);
            let at = baseline(line.top, height, NORMAL);
            let right = if unit.is_empty() { right } else { b.text_to(unit, SMALL, false, (right, at), colors.dim) - 3.0 };
            b.text_to(number, NORMAL, true, (right, at), if number == MISSING { colors.dim } else { colors.heat(heat) });
        }
    }
    if rest > 0 {
        let line = line(disks.len());
        let text = fill("{} weitere Laufwerke", &[&rest]);
        b.block(Area { bottom: line.top + 1.0, ..line }, 0.0, colors.divider);
        b.text(&text, SMALL, false, (names.left, baseline(line.top, height, SMALL)), colors.dim);
        b.info("more-drives", &text, line);
    }

    let at = lines.bottom + 20.0;
    let times = chart::times(history.range);
    match marked {
        Some(sample) => {
            let text = chart::age_text(history.now() - sample.time, history.range, formatter);
            b.text(&text, SMALL, false, (curves.middle().0 - b.width(&text, SMALL, false) / 2.0, at), colors.dim);
        }
        None => {
            b.text(&times[0], SMALL, false, (curves.left, at), colors.dim);
            b.text_to(&times[times.len() - 1], SMALL, false, (curves.right, at), colors.dim);
        }
    }
}

/// The drive that is the warmest now: its place in the history, and the temperatures of all if there are several.
fn warmest_drive(facts: &Facts) -> Option<(usize, Option<String>)> {
    let mut disks: Vec<_> = facts.disks.iter().collect();
    disks.sort_by_key(|disk| disk.number);
    let drives = disks.iter().filter_map(|disk| {
        let (place, health) = facts.drives.of(disk)?;
        Some((disk, place, health.temperature?))
    });
    let drives: Vec<_> = drives.collect();
    let warmest = drives.iter().max_by(|one, other| one.2.total_cmp(&other.2))?;
    let texts = drives.iter().map(|(disk, _, celsius)| {
        format!("{}: {}", disk_title(disk, facts.letters).0, facts.formatter.temperature(*celsius, facts.look.temperature))
    });
    Some((
        warmest.1,
        (drives.len() > 1).then(|| fill("Die wärmste von {} SSDs. {}", &[&drives.len(), &texts.collect::<Vec<_>>().join(", ")])),
    ))
}

/// The temperatures at the top, and below them a line for every fan: name, curve, speed and the switch for the taskbar.
fn cooling_page(b: &mut Builder, facts: &Facts, mouse: Option<(f32, f32)>, bottom: f32) {
    const SWITCH: f32 = 48.0;
    const EYE: f32 = 28.0;
    const GAP: f32 = 12.0;
    let colors = b.colors;
    let Facts { history, readings, .. } = facts;
    let Some(newest) = history.samples.last() else { return };
    let hidden = if b.state.shows_hidden_fans { &readings.hidden_fans[..] } else { &[] };
    let fans: Vec<_> = readings.fans.iter().chain(hidden).collect();

    type Temperature = fn(&Sample) -> Option<f64>;
    let cpu = device_color(Device::Cpu, colors);
    let temperatures: [(Section, Icon, u32, &str, Temperature); 3] = [
        (Section::CpuTemperature, Icon::Cpu, cpu, "CPU", |sample| sample.cpu_temperature),
        (Section::PackageTemperature, Icon::Cpu, cpu, "CPU Package", |sample| sample.package_temperature),
        (Section::GpuTemperature, Icon::Gpu, device_color(Device::Gpu, colors), "GPU", |sample| {
            sample.gpus.first().and_then(|gpu| gpu.temperature)
        }),
    ];
    struct Thermometer<'a> {
        icon: Icon,
        color: u32,
        name: &'a str,
        value: Box<dyn Fn(&Sample) -> Option<f64>>,
        hint: Option<String>,
    }
    let temperatures = temperatures.into_iter().filter(|(section, ..)| readings.has(*section));
    let mut temperatures: Vec<_> =
        temperatures.map(|(_, icon, color, name, value)| Thermometer { icon, color, name, value: Box::new(value), hint: None }).collect();
    temperatures.extend(warmest_drive(facts).map(|(place, hint)| Thermometer {
        icon: Icon::Disk,
        color: device_color(Device::Disk, colors),
        name: "SSD",
        value: Box::new(move |sample| sample.drive(place)),
        hint,
    }));
    let needs_service = matches!(facts.service, Service::Missing | Service::Outdated);
    let strip = Area { left: b.left, top: PAGE_TOP + 50.0, right: b.right, bottom: PAGE_TOP + 50.0 + TILE };
    let has_strip = needs_service || !temperatures.is_empty();
    let modules = readings.sensors.as_ref().map_or(0, |sensors| sensors.memory.len());
    // Whoever knows the modules also has a tile for the CPU above them.
    let below = Area { top: strip.bottom + 6.0, ..strip };
    let module_tiles = module_tiles(below, modules, history.range.seconds());
    let head = match module_tiles.last() {
        Some((tile, _)) => tile.bottom + 4.0,
        None if has_strip => strip.bottom + 8.0,
        None => strip.top - 6.0,
    };

    // All lines are the same height. If there are too many, they scroll.
    let lines = Area { left: b.left, top: head + 20.0, right: b.right, bottom: bottom - 28.0 };
    let height = (lines.height() / fans.len().max(1) as f32).clamp(LOWEST_FAN, HIGHEST_FAN);
    let overflow = (height * fans.len() as f32 - lines.height()).max(0.0);
    let lines = Area { bottom: lines.bottom.min(lines.top + height * fans.len() as f32), ..lines };
    let scroll = b.state.column_scroll.clamp(0.0, overflow);
    let names = fans.iter().map(|fan| b.width(&fan.name, NORMAL, false)).fold(0.0, f32::max);
    let names = Area {
        left: b.left + 24.0,
        right: b.left + 24.0 + names.clamp(100.0, if b.right - b.left > 800.0 { 260.0 } else { 150.0 }) + 20.0,
        ..lines
    };
    let speed = b.width("9.999", NORMAL, true) + 3.0 + b.width(tr("U/min"), SMALL, false);
    let switches_right = b.right - EYE - 2.0;
    let speeds_right = switches_right - SWITCH - GAP;
    let curves = Area { left: (names.right + 2.0 * GAP).round(), right: (speeds_right - speed - GAP).round(), ..lines };
    b.scene.plot = Some(Area { top: if has_strip { strip.top } else { lines.top }, ..lines });

    let space = if needs_service { strip.width() - 196.0 } else { strip.width() };
    let width = ((space + GAP) / temperatures.len().max(1) as f32 - GAP).round();
    let tiles: Vec<_> = (0..temperatures.len())
        .map(|index| {
            let tile = Area::new(strip.left + (width + GAP) * index as f32, strip.top, width, TILE);
            // Below a long name instead of through it.
            let is_long = 32.0 + b.width(temperatures[index].name, SMALL, false) > 92.0;
            let top = tile.top + if is_long { 25.0 } else { 6.0 };
            let curve = Area { left: tile.left + 96.0, top, right: tile.right - 8.0, bottom: tile.bottom - 6.0 };
            (tile, Plot { area: curve, is_mirrored: false, span: history.range.seconds() })
        })
        .collect();
    let line = |index: usize| Area::new(lines.left, lines.top + height * index as f32 - scroll, lines.width(), height);
    let plot = |index: usize| {
        let area = Area { top: line(index).top + 5.0, bottom: line(index).bottom - 5.0, ..curves };
        Plot { area, is_mirrored: false, span: history.range.seconds() }
    };
    let marked = mouse.and_then(|mouse| {
        let in_line = |plot: &Plot| lines.contains(mouse) && plot.area.contains(mouse);
        let plot = (0..fans.len()).map(plot).find(in_line).or_else(|| {
            let tiles = tiles.iter().chain(&module_tiles).map(|(_, plot)| Plot { area: plot.area, ..*plot });
            tiles.into_iter().find(|plot| plot.area.contains(mouse))
        })?;
        Some(&history.samples[chart::nearest(history, &plot, mouse.0)?])
    });
    let shown = marked.unwrap_or(newest);

    for ((tile, plot), Thermometer { icon, color, name, value: temperature, hint }) in tiles.iter().zip(&temperatures) {
        b.block(*tile, 4.0, colors.panel);
        b.frame(*tile, 4.0, 1.0, colors.border);
        b.icon(*icon, 16.0, (tile.left + 10.0, tile.top + 16.0), *color);
        b.text(name, SMALL, false, (tile.left + 32.0, baseline(tile.top + 6.0, 20.0, SMALL)), colors.dim);
        let celsius = temperature(shown);
        let text = celsius.map_or(MISSING.into(), |celsius| facts.formatter.temperature(celsius, facts.look.temperature));
        let (number, unit) = split(&text);
        let at = baseline(tile.top + 25.0, 22.0, NORMAL);
        let color_of_number = celsius.map_or(colors.dim, |celsius| colors.heat(Heat::new(celsius)));
        let right = b.text(number, NORMAL, true, (tile.left + 32.0, at), color_of_number);
        b.text(unit, SMALL, false, (right + 3.0, at), colors.dim);
        if plot.area.width() >= 24.0 {
            let series = Series { dash: Dash::Dots(2.0, 4.0), fill: None, ..Series::new("", history, temperature, 100.0) };
            small_curve(b, history, plot, &series, *color, marked);
        }
        b.info(&format!("chart:{name}"), &format!("{name}: {text}"), *tile).hint = hint.clone();
    }
    for (index, (tile, plot)) in module_tiles.iter().enumerate() {
        let name = if modules == 1 { "RAM".into() } else { format!("RAM {}", index + 1) };
        // The colors are those of the curves on the page of the memory.
        let color = module_color(index, facts.dark).unwrap_or(colors.dim);
        b.block(*tile, 4.0, colors.panel);
        b.frame(*tile, 4.0, 1.0, colors.border);
        b.icon(Icon::Memory, 16.0, (tile.left + 10.0, tile.middle().1), color);
        let at = baseline(tile.top, tile.height(), NORMAL);
        b.text(&name, SMALL, false, (tile.left + 32.0, at), colors.dim);
        let celsius = shown.module(index);
        let text = celsius.map_or(MISSING.into(), |celsius| facts.formatter.temperature(celsius, facts.look.temperature));
        let (number, unit) = split(&text);
        let right =
            if unit.is_empty() { tile.right - 10.0 } else { b.text_to(unit, SMALL, false, (tile.right - 10.0, at), colors.dim) - 3.0 };
        b.text_to(number, NORMAL, true, (right, at), celsius.map_or(colors.dim, |celsius| colors.heat(Heat::new(celsius))));
        if plot.area.width() >= 24.0 {
            let temperature = |sample: &Sample| sample.module(index);
            let series = Series { dash: Dash::Dots(2.0, 4.0), fill: None, ..Series::new("", history, temperature, 100.0) };
            small_curve(b, history, plot, &series, color, marked);
        }
        b.info(&format!("chart:{name}"), &format!("{name}: {text}"), *tile);
    }
    if needs_service {
        // In the middle of the strip, whether it needs one line or two.
        let top = strip.top - 24.0 - if facts.service == Service::Outdated { 6.0 } else { -10.0 };
        let left = if temperatures.is_empty() { b.left + 8.0 } else { strip.right - 180.0 };
        service_link(b, facts, Area::new(left, top, 172.0, 0.0), 0);
    }

    let at = baseline(head, 20.0, SMALL);
    b.text(tr("Lüfter"), SMALL, false, (b.left, at), colors.dim);
    b.text_to(tr("In der Taskleiste"), SMALL, false, (switches_right, at), colors.dim);
    if !readings.hidden_fans.is_empty() {
        const KEY: &str = "hidden-fans";
        let text = if b.state.shows_hidden_fans {
            tr("Ausgeblendete verbergen").into()
        } else {
            fill("{} ausgeblendete anzeigen", &[&readings.hidden_fans.len()])
        };
        let left = b.left + b.width(tr("Lüfter"), SMALL, false) + 14.0;
        let area = Area::new(left - 6.0, head, b.width(&text, SMALL, false) + 12.0, 20.0);
        b.hover(KEY, area);
        b.text(&text, SMALL, false, (left, at), colors.accent);
        b.element(KEY, text, Role::Button, area, Act::HiddenFans);
    }
    if fans.is_empty() {
        let nothing = tr("Alle Lüfter sind ausgeblendet");
        let area = Area { bottom: lines.top + 120.0, ..lines };
        b.centered(nothing, NORMAL, false, area, colors.dim);
        b.info("no-fans", nothing, area);
        return;
    }

    let in_taskbar = if facts.look.shows(Section::Fans) { readings.shown_fans(facts.look) } else { Vec::new() };
    let is_only = is_last(facts, facts.look, Section::Fans);
    b.scene.column_overflow = overflow;
    b.scene.column = lines;
    let content = |b: &mut Builder| {
        for (index, fan) in fans.iter().enumerate() {
            let (line, plot) = (line(index), plot(index));
            b.block(Area { bottom: line.top + 1.0, ..line }, 0.0, colors.divider);
            let text = speed_text(facts.formatter, shown.fan(fan.place));
            b.info(&format!("chart:{}", fan.id), &format!("{}: {text}", fan.name), line);
            let is_hidden = index >= readings.fans.len();
            let on = in_taskbar.contains(fan);
            let is_needed = on && in_taskbar.len() == 1 && is_only;
            b.enabled(!is_hidden, |b| {
                b.icon(fan.icon(), 16.0, (line.left, line.middle().1), device_color(Device::Cooling, colors));
                fan_name(b, fan, Area { left: names.left, right: names.right, ..line });

                b.block(plot.area, 3.0, colors.panel);
                let series = Series { width: 1.5, ..speeds(history, fan) };
                small_curve(b, history, &plot, &series, device_color(Device::Cooling, colors), marked);

                let (number, unit) = split(&text);
                let at = baseline(line.top, line.height(), NORMAL);
                let right =
                    if unit.is_empty() { speeds_right } else { b.text_to(unit, SMALL, false, (speeds_right, at), colors.dim) - 3.0 };
                b.text_to(number, NORMAL, true, (right, at), if number == MISSING { colors.dim } else { colors.text });
            });
            if !is_hidden {
                let area = Area { left: switches_right - SWITCH, right: switches_right, ..line };
                b.switch(area, &format!("fan:{}", fan.id), ("", ""), on, !is_needed, Action::Fan(fan.id.clone())).name =
                    fill("{} in der Taskleiste", &[&fan.name]);
            }
            hide_button(b, fan, is_hidden, !is_needed, Area::new(line.right - EYE + 6.0, line.middle().1 - 14.0, EYE, 28.0));
        }
    };
    if overflow > 0.0 {
        // The circles of the switches grow a little under the mouse.
        b.clipped(Scroller::Column, Area { left: lines.left - 6.0, right: lines.right + 6.0, ..lines }, content);
        let track = Area::new(b.right + 6.0, lines.top, 11.0, lines.height());
        scroll_bar(b, "scroll:column", Scroller::Column, track, scroll, overflow);
    } else {
        content(b);
    }

    let at = lines.bottom + 18.0;
    let times = chart::times(history.range);
    let middle = marked.map_or(tr("jeweils ab 0").into(), |sample| {
        let when = chart::age_text(history.now() - sample.time, history.range, facts.formatter);
        if when == times[times.len() - 1] { String::new() } else { fill("Werte {}", &[&when]) }
    });
    let width = b.width(&middle, SMALL, false);
    b.text(&middle, SMALL, false, (curves.middle().0 - width / 2.0, at), colors.dim);
    // Next to long names and for a long time, there is only room for what the mouse points at.
    let side = (curves.width() - width) / 2.0 - 8.0;
    if b.width(&times[0], SMALL, false) <= side {
        b.text(&times[0], SMALL, false, (curves.left, at), colors.dim);
        b.text_to(&times[times.len() - 1], SMALL, false, (curves.right, at), colors.dim);
    }
}

/// An eye that hides a fan everywhere, or brings it back.
fn hide_button(b: &mut Builder, fan: &Fan, is_hidden: bool, enabled: bool, area: Area) {
    let key = format!("hide:{}", fan.id);
    if enabled {
        b.hover(&key, area);
    }
    let color = if b.is_hovered(&key) { b.colors.text } else { b.colors.dim };
    let icon = if is_hidden { Icon::EyeOff } else { Icon::Eye };
    b.enabled(enabled, |b| b.icon(icon, 16.0, (area.left + 6.0, area.middle().1), color));
    let (name, hint) = match (is_hidden, enabled) {
        (true, _) => ("{} einblenden", "Wieder einblenden"),
        (false, true) => ("{} ausblenden", "Komplett ausblenden"),
        (false, false) => ("{} ausblenden", "Bleibt, weil sonst nichts in der Taskleiste steht"),
    };
    let action = Act::Perform(Action::HideFan(fan.id.clone()));
    let element = b.element(key, fill(name, &[&fan.name]), Role::Button, area, action);
    (element.enabled, element.hint) = (enabled, Some(tr(hint).into()));
}

/// A click on the name of a fan makes it the field for a new one.
fn fan_name(b: &mut Builder, fan: &Fan, area: Area) {
    const PENCIL: f32 = 14.0;
    let colors = b.colors;
    let button = Area { left: area.left - 6.0, top: area.middle().1 - 14.0, right: area.right + 8.0, bottom: area.middle().1 + 14.0 };
    let line = baseline(button.top, button.height(), NORMAL);
    if let Some(Rename { name, is_old, .. }) = b.state.rename.clone().filter(|rename| rename.id == fan.id) {
        b.block(button, 4.0, colors.panel);
        b.frame(button, 4.0, 2.0, colors.accent);
        // The end of a long name, where it is being written.
        let mut shown = name.as_str();
        while b.width(shown, NORMAL, false) > area.width() {
            let mut signs = shown.chars();
            signs.next();
            shown = signs.as_str();
        }
        let width = b.width(shown, NORMAL, false);
        if is_old {
            b.block(Area::new(area.left - 1.0, button.top + 5.0, width + 2.0, button.height() - 10.0), 0.0, colors.accent);
        }
        b.text(shown, NORMAL, false, (area.left, line), if is_old { colors.on_accent } else { colors.text });
        if !is_old {
            b.block(Area::new(area.left + width + 1.0, button.top + 6.0, 1.0, button.height() - 12.0), 0.0, colors.text);
        }
        b.info(NEW_NAME, &fill("Neuer Name: {}", &[&name]), button);
        return;
    }
    let key = format!("rename:{}", fan.id);
    b.hover(&key, button);
    let shown = fit(&fan.name, NORMAL, false, area.width() - PENCIL - 6.0, b.measure);
    let right = b.text(&shown, NORMAL, false, (area.left, line), colors.text);
    let color = if b.is_hovered(&key) { colors.accent } else { colors.dim };
    b.icon(Icon::Pencil, PENCIL, (right + 6.0, button.middle().1), color);
    let act = Act::Rename(fan.id.clone(), fan.name.clone());
    b.element(key, fill("{} umbenennen", &[&fan.name]), Role::Button, button, act).hint = (shown != fan.name).then(|| fan.name.clone());
}

fn chart_head(b: &mut Builder, facts: &Facts, device: Device) {
    let colors = b.colors;
    let top = PAGE_TOP + 14.0;
    let line = baseline(top, 24.0, LARGE);
    let title = describe(device).1;
    let right = b.text(title, LARGE, true, (b.left, line), colors.text);
    b.info("title", title, Area::new(b.left, top, right - b.left, 24.0));
    let views = match device {
        Device::Cpu => Some(("view", fields("view", facts.cpu_view, &titles::<CpuView>(), Action::CpuView))),
        Device::Network => Some(("view", fields("view", facts.network_view, &titles::<NetworkView>(), Action::NetworkView))),
        Device::Disk if facts.drives.has_values(facts.disks) => {
            Some(("disk-view", fields("disk-view", facts.disk_view, &titles::<DiskView>(), Action::DiskView)))
        }
        _ => None,
    };
    let mut left = right + 8.0;
    if let Some((key, fields)) = views {
        let widths = b.group_widths(&fields);
        let area = Area::new(right + 16.0, top, widths.iter().sum(), 26.0);
        b.group(area, key, fields, &widths, true);
        left = area.right + 12.0;
    }
    // The charts of the cores have no temperature.
    if device == Device::Cpu && facts.has_package() && facts.cpu_view == CpuView::Total {
        let heats = fields("heat", facts.cpu_heat, &titles::<CpuHeat>(), Action::CpuHeat);
        let widths = b.group_widths(&heats);
        let area = Area::new(left, top, widths.iter().sum(), 26.0);
        let keys: Vec<_> = heats.iter().map(|field| (field.key.clone(), fill("{}: {}", &[&tr("Temperatur"), &field.title]))).collect();
        b.group(area, "heat", heats, &widths, true);
        left = area.right + 12.0;
        for element in &mut b.scene.elements {
            if let Some((_, name)) = keys.iter().find(|(key, _)| *key == element.key) {
                element.name = name.clone();
                element.hint = Some(name.clone());
            }
        }
    }

    let refresh = title_of(facts.refresh).0;
    let width = b.choice_width(refresh, true);
    let refresh_area = Area::new(b.right + 8.0 - width, top - 1.0, width, 28.0);
    let range = title_of(facts.history.range).0;
    let width = b.choice_width(range, true);
    let range_area = Area::new(refresh_area.left - 12.0 - width, top - 1.0, width, 28.0);
    let space = range_area.left - left - 16.0;
    if device == Device::Gpu && facts.readings.gpus.len() > 1 {
        let name = facts.gpu(b.state).map_or("", |gpu| gpu.name.as_str());
        let shown = fit(name, NORMAL, false, space - 28.0, b.measure);
        // The text keeps the baseline of the title.
        let area = Area::new(left - 8.0, line - baseline(0.0, 28.0, NORMAL), b.choice_width(&shown, false), 28.0);
        b.choice("gpu", &fill("Grafikkarte: {}", &[&name]), &shown, None, area, List::Gpu, colors.dim);
    } else {
        let detail = chart_detail(facts, device);
        if !detail.is_empty() {
            // Next to the views there is rarely room for more than one name.
            let connected =
                facts.adapters.iter().filter(|adapter| adapter.is_connected && !facts.hidden_adapters.contains(&adapter.id)).count();
            let is_long = device == Device::Network && connected > 1 && b.width(&detail, NORMAL, false) > space;
            let short = if is_long { fill("{} Adapter", &[&connected]) } else { detail.clone() };
            let shown = fit(&short, NORMAL, false, space, b.measure);
            let right = b.text(&shown, NORMAL, false, (left, line), colors.dim);
            let element = b.info("detail", &detail, Area::new(left, top + 2.0, right - left, 20.0));
            element.hint = (shown != detail).then_some(detail);
        }
    }
    b.choice("range", &fill("Zeitraum: {}", &[&range]), range, Some(Icon::History), range_area, List::Range, colors.text);
    b.choice("refresh", &fill("Aktualisierung: {}", &[&refresh]), refresh, Some(Icon::Timer), refresh_area, List::Refresh, colors.text);
}

fn chart_detail(facts: &Facts, device: Device) -> String {
    match device {
        Device::Network => {
            let on: Vec<_> = facts.adapters.iter().filter(|adapter| !facts.hidden_adapters.contains(&adapter.id)).collect();
            let mut names: Vec<_> = on.iter().filter(|adapter| adapter.is_connected).map(|adapter| adapter.name.clone()).collect();
            names.sort_by_key(|name| name.to_lowercase());
            match (on.len(), names.len()) {
                (0, _) => tr("Kein Netzwerkadapter eingeschaltet").into(),
                (_, 0) => tr("Kein Netzwerkadapter verbunden").into(),
                _ => list_names(&names, "Netzwerkadapter"),
            }
        }
        // Here, it is not about those that are switched on.
        Device::Disk if facts.shows_health() => String::new(),
        Device::Disk => {
            let mut on: Vec<_> = facts.disks.iter().filter(|disk| !facts.hidden_disks.contains(&disk.id)).collect();
            on.sort_by_key(|disk| disk.number);
            let names = on.iter().map(|disk| match disk_title(disk, facts.letters) {
                (name, letters) if letters.is_empty() => name,
                (_, letters) => letters,
            });
            let names: Vec<_> = names.collect();
            if names.is_empty() { tr("Keine Festplatte eingeschaltet").into() } else { list_names(&names, "Festplatten") }
        }
        Device::Gpu => facts.readings.gpus.first().map_or(String::new(), |gpu| gpu.name.clone()),
        Device::Memory => facts.readings.memory.map_or(String::new(), |memory| facts.formatter.gigabytes(memory.total)),
        Device::Power => match power(facts.readings.power) {
            (_, None) => tr("gerade kein Messwert").into(),
            (name, _) => tr(name).into(),
        },
        Device::Cooling => tr("Temperatur und Drehzahl").into(),
        Device::Cpu | Device::FrameRate => String::new(),
    }
}

/// How wide the numbers on the left of a chart may be.
const LABEL_WIDTH: f32 = 38.0;

fn grid(b: &mut Builder, plot: &Plot, chart: &Chart, range: TimeRange) {
    let colors = b.colors;
    let area = plot.area;
    let times = chart::times(range);
    let last = times.len() - 1;
    for (index, text) in times.iter().enumerate() {
        let x = (area.left + index as f32 * area.width() / last as f32).round();
        b.block(Area { left: x, right: x + 1.0, ..area }, 0.0, colors.grid);
        b.block(Area::new(x, area.bottom + 1.0, 1.0, 4.0), 0.0, colors.axis);
        let line = area.bottom + 20.0;
        if index == last {
            b.text_to(text, SMALL, false, (area.right, line), colors.dim);
        } else {
            let left = x + 0.5 - b.width(text, SMALL, false) / 2.0;
            b.text(text, SMALL, false, (left, line), colors.dim);
        }
    }
    for (index, y) in plot.lines().into_iter().enumerate() {
        let color = if y == plot.zero() { colors.axis } else { colors.grid };
        b.block(Area { top: y, bottom: y + 1.0, ..area }, 0.0, color);
        // Kilobits of a fast line have up to seven digits.
        let label = &chart.left.0[index];
        let size = SMALL * (LABEL_WIDTH / b.width(label, SMALL, false)).min(1.0);
        b.text_to(label, size, false, (area.left - 10.0, y + 4.5), colors.dim);
        if let Some((labels, _)) = &chart.right {
            b.text(&labels[index], SMALL, false, (area.right + 10.0, y + 4.5), colors.dim);
        }
    }
    let unit = chart.left.1;
    // Longer ones than "%" have no room at the right edge of the numbers.
    if unit.len() > 2 {
        b.text(unit, SMALL, false, (b.left, area.top - 12.0), colors.dim);
    } else {
        b.text_to(unit, SMALL, false, (area.left - 10.0, area.top - 14.0), colors.dim);
    }
    if let Some((_, unit)) = &chart.right {
        b.text(unit, SMALL, false, (area.right + 10.0, area.top - 14.0), colors.dim);
    }
}

/// A value of a curve as text.
fn text_of(facts: &Facts, device: Device, name: &str, value: f64, gpu: Option<Id>) -> Option<String> {
    let Facts { formatter, look, readings, .. } = facts;
    Some(match (device, name) {
        (Device::Network, _) => formatter.rate(value, value, look.bandwidth),
        (Device::Disk, _) => formatter.disk_rate(value, value),
        (Device::Cpu | Device::Gpu | Device::Memory, name) if is_temperature(name) => formatter.temperature(value, look.temperature),
        (Device::Gpu, "VRAM") if look.video_memory == VideoMemoryUnit::Gigabytes => {
            let total = readings.gpus.iter().find(|other| Some(other.id) == gpu)?.memory?.total;
            formatter.gigabytes((value * total as f64) as u64)
        }
        (Device::Cpu | Device::Gpu | Device::Memory, _) => percent(value),
        (Device::Cooling, _) => formatter.speed(value),
        (Device::Power | Device::FrameRate, _) => formatter.watts(value),
    })
}

/// What a curve says at one moment.
fn reading(facts: &Facts, device: Device, name: &str, sample: &Sample, gpu: Option<Id>) -> Option<String> {
    let gpu_sample = gpu_sample(sample, gpu);
    let value = match (device, name) {
        (Device::Network, "Upload") => sample.network?.upload,
        (Device::Network, "Download") => sample.network?.download,
        (Device::Network, _) => sample.network?.total(),
        (Device::Disk, "Liest") => sample.disk?.download,
        (Device::Disk, _) => sample.disk?.upload,
        // The box has little space.
        (Device::Cpu, "Temperatur") => return sample.cpu_temperature.map(|celsius| facts.short_degrees(celsius)),
        (Device::Cpu, PACKAGE) => return sample.package_temperature.map(|celsius| facts.short_degrees(celsius)),
        (Device::Gpu, "Temperatur") => return gpu_sample?.temperature.map(|celsius| facts.short_degrees(celsius)),
        (Device::Cpu, _) => sample.cpu?,
        (Device::Gpu, "VRAM") => gpu_sample?.memory?,
        (Device::Gpu, _) => gpu_sample?.load?,
        (Device::Memory, name) => match module_of(name) {
            Some(index) => return sample.module(index).map(|celsius| facts.short_degrees(celsius)),
            None => sample.memory?,
        },
        // It has charts of its own.
        (Device::Cooling, _) => return None,
        (Device::Power | Device::FrameRate, _) => sample.power?,
    };
    text_of(facts, device, name, value, gpu)
}

/// The lowest and highest reading of a curve in the chosen time.
fn bounds_of(facts: &Facts, device: Device, name: &str, gpu: Option<Id>) -> Bounds {
    let extremes = &facts.history.extremes;
    let card = extremes.gpus.iter().find(|card| Some(card.id) == gpu);
    match (device, name) {
        (Device::Network, "Upload") => extremes.upload,
        (Device::Network, "Download") => extremes.download,
        (Device::Network, _) => extremes.traffic,
        (Device::Disk, "Liest") => extremes.read,
        (Device::Disk, _) => extremes.written,
        (Device::Cpu, "Temperatur") => extremes.cpu_temperature,
        (Device::Cpu, PACKAGE) => extremes.package_temperature,
        (Device::Cpu, _) => extremes.cpu,
        (Device::Gpu, "Temperatur") => card?.temperature,
        (Device::Gpu, "VRAM") => card?.memory,
        (Device::Gpu, _) => card?.load,
        (Device::Memory, name) => match module_of(name) {
            Some(index) => *extremes.modules.get(index)?,
            None => extremes.memory,
        },
        (Device::Cooling, _) => None,
        (Device::Power | Device::FrameRate, _) => extremes.power,
    }
}

/// The lowest and highest readings of every curve, in one line above the chart.
fn extremes(b: &mut Builder, facts: &Facts, device: Device, plot: &Plot, chart: &Chart, gpu: Option<Id>) {
    const BETWEEN_CURVES: f32 = 20.0;
    let colors = b.colors;
    // The space in front of a text, the text, whether it is bold, and its color.
    let mut texts: Vec<(f32, String, bool, u32)> = Vec::new();
    let mut spoken = Vec::new();
    let mut lines: Vec<_> = chart.series.iter().map(|series| (series.name, bounds_of(facts, device, series.name, gpu))).collect();
    // The line has no room for more than two modules, so they share one entry.
    if device == Device::Memory && lines.len() > 3 {
        let all = lines.split_off(1).into_iter().filter_map(|line| line.1);
        lines.push(("Temperatur", all.reduce(|one, other| (one.0.min(other.0), one.1.max(other.1)))));
    }
    for (name, bounds) in lines {
        let Some((lowest, highest)) = bounds else { continue };
        let text = |value| text_of(facts, device, name, value, gpu);
        let (Some(low), Some(high)) = (text(lowest), text(highest)) else { continue };
        let color = |value| colors.heat(if is_temperature(name) { Heat::new(value) } else { Heat::Normal });
        let name = curve_name(name);
        spoken.push(format!("{name}: Minimum {low}, Maximum {high}"));
        texts.push((if texts.is_empty() { 0.0 } else { BETWEEN_CURVES }, name, false, colors.dim));
        texts.push((8.0, "Min".into(), false, colors.dim));
        texts.push((4.0, low, true, color(lowest)));
        texts.push((8.0, "Max".into(), false, colors.dim));
        texts.push((4.0, high, true, color(highest)));
    }
    if texts.is_empty() {
        return;
    }
    let left = plot.area.left + 10.0;
    let space = plot.area.right - left;
    let width =
        |b: &Builder, size: f32| texts.iter().map(|(gap, text, bold, _)| gap * size / SMALL + b.width(text, size, *bold)).sum::<f32>();
    // Rates in a fixed unit can be very long. Then everything gets smaller.
    let mut size = SMALL;
    while size > 1.0 && width(b, size) > space {
        size -= 0.25;
    }
    let line = plot.area.top - 14.0;
    let mut right = left;
    for (gap, text, bold, color) in &texts {
        right = b.text(text, size, *bold, (right + gap * size / SMALL, line), *color);
    }
    b.info("extremes", &spoken.join("; "), Area { left, top: line - 11.0, right, bottom: line + 4.0 });
}

/// The line that snaps to the measurement next to the mouse, with a box that tells its values.
fn reading_mark(b: &mut Builder, facts: &Facts, device: Device, plot: &Plot, chart: &Chart, mouse: (f32, f32), gpu: Option<Id>) {
    const WIDTH: f32 = 168.0;
    const MARGIN: f32 = 13.0;
    /// Where the names start, behind the samples of the lines.
    const NAMES: f32 = 24.0;
    if !(Area { right: plot.area.right + 1.0, bottom: plot.area.bottom + 1.0, ..plot.area }).contains(mouse) {
        return;
    }
    let Some(sample) = chart::nearest(facts.history, plot, mouse.0).map(|index| &facts.history.samples[index]) else { return };
    let colors = b.colors;
    let color = device_color(device, colors);
    let age = facts.history.now() - sample.time;
    let x = plot.x(age).max(plot.area.left);
    let line = Area { left: x.round(), right: x.round() + 1.0, ..plot.area };
    b.scene.marks.push(Mark::Block { area: line, radius: 0.0, color: colors.text, alpha: 0.7 });
    for series in &chart.series {
        if let Some((_, Some(share))) = series.points.iter().find(|point| point.0 == age) {
            let place = (x.round() + 0.5, plot.y(*share, series.is_downwards));
            b.dot(place, 3.5, series.color.unwrap_or(color), Some((2.0, 0xFFFFFF)));
        }
    }

    let height = 1.0 + 8.0 + 16.0 + 2.0 + 20.0 * chart.series.len() as f32 + 8.0 + 1.0;
    // The load is the lowest curve in the chart, so it comes last.
    let mut series: Vec<_> = chart.series.iter().collect();
    if !chart.is_mirrored {
        series.reverse();
    }
    let value = |name: &str| reading(facts, device, name, sample, gpu).unwrap_or(MISSING.into());
    let rows: Vec<_> = series.into_iter().map(|series| (series, value(series.name))).collect();
    let needed = |(series, value): &(&Series, String)| {
        let (number, unit) = split(value);
        let unit = if unit.is_empty() { 0.0 } else { b.width(unit, SMALL, false) + 3.0 };
        2.0 * MARGIN + NAMES + b.width(&curve_name(series.name), NORMAL, false) + 8.0 + b.width(number, NORMAL, true) + unit
    };
    let width = rows.iter().map(needed).fold(WIDTH, f32::max).ceil();
    let left = if x.round() + 14.0 + width > plot.area.right { x.round() - 14.0 - width } else { x.round() + 14.0 };
    let area = Area::new(left, PAGE_TOP + 80.0, width, height);
    b.block(area, 6.0, colors.panel);
    b.frame(area, 6.0, 1.0, colors.tip_border);
    let (left, right) = (area.left + MARGIN, area.right - MARGIN);
    let when = chart::age_text(age, facts.history.range, facts.formatter);
    b.text(&when, SMALL, false, (left, baseline(area.top + 9.0, 16.0, SMALL)), colors.dim);
    for (index, (series, value)) in rows.into_iter().enumerate() {
        let top = area.top + 27.0 + 20.0 * index as f32;
        let line = baseline(top, 20.0, NORMAL);
        // Shorter dashes, so that the short sample still shows what they mean.
        let dash = match series.dash {
            Dash::None => Dash::None,
            Dash::Lines(..) => Dash::Lines(5.0, 3.0),
            Dash::Dots(..) => Dash::Dots(1.5, 3.5),
        };
        b.curve(vec![(left + 1.0, top + 10.0), (left + 15.0, top + 10.0)], 2.0, dash, series.color.unwrap_or(color));
        b.text(&curve_name(series.name), NORMAL, false, (left + NAMES, line), colors.text);
        let (number, unit) = split(&value);
        let end = if unit.is_empty() { right } else { b.text_to(unit, SMALL, false, (right, line), colors.dim) - 3.0 };
        b.text_to(number, NORMAL, true, (end, line), if number == MISSING { colors.dim } else { colors.text });
    }
}

// MARK: Values and settings

fn column_widths(device: Device) -> [f32; 3] {
    match device {
        Device::Network => [116.0, 208.0, 210.0],
        Device::Disk => [96.0, 264.0, 174.0],
        Device::Cpu => [140.0, 214.0, 180.0],
        _ => [184.0, 176.0, 174.0],
    }
}

/// Three columns, spread over the whole width. `list` is the space for the rows of the longest one.
fn columns(b: &mut Builder, facts: &Facts, device: Device, top: f32, list: f32) {
    let Facts { readings, look, formatter, .. } = facts;
    let widths = column_widths(device);
    let stretch = (b.right - b.left + COLUMN_GAP) / (widths.iter().sum::<f32>() + 3.0 * COLUMN_GAP);
    let mut left = b.left;
    let [now, middle, last] = widths.map(|width| {
        let slot = (width + COLUMN_GAP) * stretch;
        // Any wider, and a switch would be too far from its name.
        let column = Area::new(left.round(), top, (slot - COLUMN_GAP).min(1.5 * width).round(), 24.0 + list);
        left += slot;
        column
    });
    b.title("Aktuell", now.left, now.top);
    const DISPLAY: &str = "Anzeige";
    let degrees = |celsius: Option<f64>| {
        celsius.map(|celsius| {
            let (number, unit, _) = value(&formatter.temperature(celsius, look.temperature));
            (number, unit, Heat::new(celsius))
        })
    };
    let share = |share: Option<f64>| share.map(|share| value(&percent(share)));
    let used_of = |memory: Memory| {
        let (used, _, heat) = value(&formatter.gigabytes(memory.used));
        (used, fill("von {}", &[&formatter.gigabytes(memory.total)]), heat)
    };
    let units = [(TemperatureUnit::Celsius, "°C"), (TemperatureUnit::Fahrenheit, "°F")];
    let temperature = fields("temperature", look.temperature, &units, Action::TemperatureUnit);
    match device {
        Device::Network => {
            let parts: [(&str, fn(&Rate) -> f64); 2] = [("Upload", |rate| rate.upload), ("Download", |rate| rate.download)];
            for (index, (name, rate)) in parts.into_iter().enumerate() {
                let text = formatter.rate(rate(&readings.history.last()), readings.history.recent_peak(rate), look.bandwidth);
                large_value(b, now, index, name, &text);
            }
            let mut adapters: Vec<_> = facts.adapters.iter().collect();
            adapters.sort_by_key(|adapter| adapter.name.to_lowercase());
            b.title("Netzwerkadapter", middle.left, middle.top);
            rows(b, middle, adapters.len(), |b, index, row| {
                let Adapter { id, name, description, .. } = adapters[index];
                let action = Action::Adapter(id.clone());
                let on = !facts.hidden_adapters.contains(id);
                let element = b.switch(row, &format!("adapter:{id}"), (name, &short_name(description, name)), on, true, action);
                element.name = format!("{name} ({description})");
                element.hint = Some(element.name.clone());
            });
            b.title(DISPLAY, last.left, last.top);
            section_switch(b, facts, row(last, 0), Section::Network, "In der Taskleiste");
            let unit_row = row(last, 1);
            let end = b.text(tr("Einheit"), NORMAL, false, (last.left, baseline(unit_row.top, ROW, NORMAL)), b.colors.text);
            let (unit, short) = title_of(look.bandwidth);
            // The longest names would touch the label.
            let fits = end + 4.0 + b.choice_width(unit, false) <= last.right + 8.0;
            let text = if fits { unit } else { short };
            let width = b.choice_width(text, false);
            let area = Area::new(last.right + 8.0 - width, unit_row.top + 2.0, width, 28.0);
            b.choice("unit", &fill("Einheit: {}", &[&unit]), text, None, area, List::Unit, b.colors.text);
            let layouts = [(Layout::Separate, "Getrennt"), (Layout::Combined, "Summe")];
            b.group_row(row(last, 2), "Werte", "layout", fields("layout", look.layout, &layouts, Action::Layout));
        }
        Device::Disk => {
            let parts: [(&str, fn(&Rate) -> f64); 2] = [("Liest", |rate| rate.download), ("Schreibt", |rate| rate.upload)];
            for (index, (name, rate)) in parts.into_iter().enumerate() {
                large_value(b, now, index, name, &formatter.disk_rate(rate(&readings.disk.last()), readings.disk.recent_peak(rate)));
            }
            let mut disks: Vec<_> = facts.disks.iter().collect();
            disks.sort_by_key(|disk| disk.number);
            b.title("Festplatten", middle.left, middle.top);
            rows(b, middle, disks.len(), |b, index, row| {
                let disk = disks[index];
                let (name, letters) = disk_title(disk, facts.letters);
                let on = !facts.hidden_disks.contains(&disk.id);
                let element = b.switch(row, &format!("disk:{}", disk.id), (&name, &letters), on, true, Action::Disk(disk.id.clone()));
                element.name = if letters.is_empty() { name } else { format!("{name} ({letters})") };
                element.hint = Some(element.name.clone());
            });
            b.title(DISPLAY, last.left, last.top);
            section_switch(b, facts, row(last, 0), Section::Disk, "In der Taskleiste");
        }
        Device::Cpu => {
            // Three digits need more room next to the longest name.
            let is_wide =
                |celsius: Option<f64>| look.temperature == TemperatureUnit::Fahrenheit || celsius.is_some_and(|celsius| celsius >= 99.5);
            let extra =
                if readings.sensors.as_ref().is_some_and(|sensors| is_wide(sensors.cpu) || is_wide(sensors.package)) { 14.0 } else { 0.0 };
            let now = Area { right: now.right + extra, ..now };
            small_value(b, now, 0, 18.0, "Auslastung", share(readings.cpu));
            let mut sections = vec![Section::Cpu];
            if let Some(sensors) = &readings.sensors {
                let name = if facts.has_package() { "CPU" } else { "Temperatur" };
                small_value(b, now, 1, 18.0, name, degrees(sensors.cpu));
                if facts.has_package() {
                    small_value(b, now, 2, 18.0, "CPU Package", degrees(sensors.package));
                }
                let all = [Section::CpuTemperature, Section::PackageTemperature];
                sections.extend(all.into_iter().filter(|section| readings.has(*section)));
            }
            section_switches(b, facts, middle, &sections);
            let has_temperature = readings.sensors.is_some();
            if has_temperature || facts.service != Service::Unavailable {
                b.title(DISPLAY, last.left, last.top);
            }
            if has_temperature {
                b.group_row(row(last, 0), "Temperatur", "temperature", temperature);
            }
            service_link(b, facts, last, has_temperature.into());
        }
        Device::Gpu => {
            let gpu = facts.gpu(b.state);
            let memory = gpu.and_then(|gpu| gpu.memory);
            let celsius = gpu.and_then(|gpu| gpu.temperature);
            let has_temperature = readings.has_gpu_temperature || celsius.is_some();
            small_value(b, now, 0, 64.0, "Auslastung", share(gpu.and_then(|gpu| gpu.load)));
            if has_temperature {
                small_value(b, now, 1, 64.0, "Temperatur", degrees(celsius));
            }
            if let Some(memory) = memory {
                let value = match look.video_memory {
                    VideoMemoryUnit::Gigabytes => Some(used_of(memory)),
                    VideoMemoryUnit::Percent => share(Some(memory.share())),
                };
                small_value(b, now, 1 + usize::from(has_temperature), 64.0, "VRAM", value);
            }
            let sections = [Section::Gpu, Section::VideoMemory, Section::GpuTemperature];
            let present: Vec<_> = sections.into_iter().filter(|section| readings.has(*section)).collect();
            section_switches(b, facts, middle, &present);
            if has_temperature || memory.is_some() {
                b.title(DISPLAY, last.left, last.top);
            }
            if memory.is_some() {
                let units = [(VideoMemoryUnit::Gigabytes, "GB"), (VideoMemoryUnit::Percent, "%")];
                b.group_row(row(last, 0), "VRAM", "vram", fields("vram", look.video_memory, &units, Action::VideoMemoryUnit));
            }
            if has_temperature {
                b.group_row(row(last, memory.is_some().into()), "Temperatur", "temperature", temperature);
            }
        }
        Device::Memory => {
            let memory = readings.memory;
            small_value(b, now, 0, 64.0, "Auslastung", share(memory.map(|memory| memory.share())));
            small_value(b, now, 1, 64.0, "Belegt", memory.map(used_of));
            let free = memory.map(|memory| value(&formatter.gigabytes(memory.total - memory.used)));
            small_value(b, now, 2, 64.0, "Frei", free);
            let modules = readings.sensors.as_ref().map_or(&[][..], |sensors| &sensors.memory);
            if !modules.is_empty() {
                b.title("Temperatur", middle.left, middle.top);
                let has_curve =
                    |index: usize| index < MODULES.len() && facts.history.samples.iter().any(|sample| sample.module(index).is_some());
                let curves = (0..modules.len()).map(|index| module_color(index, facts.dark).filter(|_| has_curve(index))).collect();
                memory_modules(b, middle, modules.iter().map(|celsius| degrees(*celsius)).collect(), curves);
            } else if facts.service == Service::Current {
                b.title("Temperatur", middle.left, middle.top);
                let (text, row) = (tr("Kein Riegel erkannt"), row(middle, 0));
                b.text(text, NORMAL, false, (row.left, baseline(row.top, ROW, NORMAL)), b.colors.dim);
                b.info("no-modules", text, row);
            } else if facts.service != Service::Unavailable {
                b.title("Temperatur", middle.left, middle.top);
                service_link(b, facts, middle, 0);
            }
            let sections = [Section::Memory, Section::MemoryTemperature];
            let present: Vec<_> = sections.into_iter().filter(|section| readings.has(*section)).collect();
            section_switches(b, facts, last, &present);
            if !modules.is_empty() {
                b.group_row(row(last, present.len()), "Temperatur", "temperature", temperature);
            }
        }
        // It has a page of its own.
        Device::Cooling => {}
        Device::Power | Device::FrameRate => {
            let (name, watts) = power(readings.power);
            small_value(b, now, 0, 18.0, name, watts.map(|watts| value(&formatter.watts(watts))));
            let display = if let Some(battery) = readings.battery {
                const UNIT: f32 = 26.0;
                b.title("Akku", middle.left, middle.top);
                let on_battery = matches!(readings.power, Some(Power::OnBattery(_)));
                if on_battery {
                    small_value(b, middle, 0, UNIT, "Restlaufzeit", battery.minutes_left.map(|minutes| value(&duration(minutes))));
                }
                let first = usize::from(on_battery);
                small_value(b, middle, first, UNIT, "Zustand", share(battery.health));
                let cycles = battery.cycles.map(|cycles| value(&cycles.to_string()));
                small_value(b, middle, first + 1, UNIT, "Ladezyklen", cycles);
                last
            } else {
                middle
            };
            b.title(DISPLAY, display.left, display.top);
            section_switch(b, facts, row(display, 0), Section::Power, "In der Taskleiste");
        }
    }
}

/// The name above, the number below. Two of them fill a column.
fn large_value(b: &mut Builder, column: Area, index: usize, name: &str, text: &str) {
    let top = column.top + 24.0 + 48.0 * index as f32;
    let (number, unit) = split(text);
    let title = tr(name);
    b.text(title, SMALL, false, (column.left, baseline(top + 2.0, 16.0, SMALL)), b.colors.dim);
    let line = baseline(top + 18.0, 26.0, LARGE);
    let right = b.text(number, LARGE, true, (column.left, line), b.colors.text);
    b.text(unit, SMALL, false, (right + 4.0, line), b.colors.dim);
    b.info(&format!("value:{name}"), &format!("{title}: {text}"), Area::new(column.left, top, column.width(), 48.0));
}

/// The temperature of every memory module. Four move closer together, so that all of them can be seen at once.
/// A dot in the color of its curve stands in front of each, if it has one.
fn memory_modules(b: &mut Builder, column: Area, values: Vec<Option<Value>>, curves: Vec<Option<u32>>) {
    const UNIT: f32 = 18.0;
    let count = values.len();
    let names = |index: usize| match count {
        1 => ("Riegel".into(), tr("Riegel").into()),
        _ => (format!("Riegel {}", index + 1), fill("Riegel {}", &[&(index + 1)])),
    };
    let show = |b: &mut Builder, index: usize, row: Area| {
        const DOT: f32 = 14.0;
        if let Some(color) = curves[index] {
            b.dot((row.left + 4.0, row.middle().1), 4.0, color, None);
        }
        // All names start at the same place, also without a curve.
        let indent = if curves.iter().any(Option::is_some) { DOT } else { 0.0 };
        let (name, title) = names(index);
        value_row(b, Area { left: row.left + indent, ..row }, UNIT, (&name, &title), values[index].clone());
    };
    if count == 4 {
        let height = COLUMN / 4.0;
        for index in 0..count {
            show(b, index, Area::new(column.left, column.top + 24.0 + height * index as f32, column.width(), height));
        }
    } else {
        rows(b, column, count, show);
    }
}

fn small_value<'b>(b: &'b mut Builder, column: Area, index: usize, unit_width: f32, name: &str, value: Option<Value>) -> &'b mut Element {
    value_row(b, row(column, index), unit_width, (name, tr(name)), value)
}

/// The title on the left. The numbers end where the units start, which are `unit_width` wide. `name` is for the key.
fn value_row<'b>(b: &'b mut Builder, row: Area, unit_width: f32, (name, title): (&str, &str), value: Option<Value>) -> &'b mut Element {
    let line = baseline(row.top, row.height(), NORMAL);
    let end = row.right - unit_width;
    b.text(title, NORMAL, false, (row.left, line), b.colors.dim);
    let spoken = match value {
        Some((number, unit, heat)) => {
            b.text_to(&number, LARGE, true, (end - 4.0, line), b.colors.heat(heat));
            b.text(&unit, SMALL, false, (end, line), b.colors.dim);
            format!("{title}: {number} {unit}").trim_end().into()
        }
        None => {
            b.text_to(MISSING, LARGE, true, (end - 4.0, line), b.colors.dim);
            fill("{}: gerade kein Messwert", &[&title])
        }
    };
    b.info(&format!("value:{name}"), &spoken, row)
}

/// Whether it is the only visible part of the display. It stays on, or there would be nothing left to click.
fn is_last(facts: &Facts, look: &Look, section: Section) -> bool {
    !Section::ALL.iter().any(|(other, ..)| *other != section && look.shows(*other) && facts.readings.has(*other))
}

fn section_switch(b: &mut Builder, facts: &Facts, row: Area, section: Section, title: &str) {
    let on = facts.look.shows(section);
    let is_last = on && is_last(facts, facts.look, section);
    b.switch(row, &format!("section:{}", section_name(section)), (tr(title), ""), on, !is_last, Action::Section(section));
}

fn section_name(section: Section) -> &'static str {
    Section::ALL.iter().find(|other| other.0 == section).map_or("", |other| other.1)
}

fn section_title(section: Section) -> &'static str {
    Section::ALL.iter().find(|other| other.0 == section).map_or("", |other| other.2)
}

fn section_switches(b: &mut Builder, facts: &Facts, column: Area, sections: &[Section]) {
    b.title("In der Taskleiste", column.left, column.top);
    for (index, section) in sections.iter().enumerate() {
        section_switch(b, facts, row(column, index), *section, section_title(*section));
    }
}

/// Rows that move with the mouse wheel if there are too many of them.
fn rows(b: &mut Builder, column: Area, count: usize, mut content: impl FnMut(&mut Builder, usize, Area)) {
    let needed = ROW * count as f32;
    let space = column.height() - 24.0;
    if needed <= space {
        (0..count).for_each(|index| content(b, index, row(column, index)));
        return;
    }
    let area = Area::new(column.left, column.top + 24.0, column.width(), space + SCROLLING_COLUMN - COLUMN);
    let overflow = needed - area.height();
    let scroll = b.state.column_scroll.clamp(0.0, overflow);
    b.scene.column_overflow = overflow;
    b.scene.column = area;
    // The circles of the switches grow a little under the mouse.
    b.clipped(Scroller::Column, area, |b| {
        for index in 0..count {
            let row = row(column, index);
            content(b, index, Area { top: row.top - scroll, bottom: row.bottom - scroll, ..row });
        }
    });
    let track = Area::new(area.right + 8.0 - 4.0, area.top, 11.0, area.height());
    scroll_bar(b, "scroll:column", Scroller::Column, track, scroll, overflow);
}

/// Sets up, updates or removes the service that measures CPU, memory and fans.
fn service_link(b: &mut Builder, facts: &Facts, column: Area, index: usize) {
    let measure = tr("Temperaturen messen …");
    let colors = b.colors;
    let first = row(column, index);
    let area = Area { left: column.left - 8.0, right: column.right + 8.0, ..first };
    match facts.service {
        Service::Unavailable => {}
        Service::Missing | Service::Current => {
            let is_set_up = facts.service == Service::Current;
            b.hover("sensors", area);
            let mut left = column.left;
            if is_set_up {
                b.icon(Icon::Check, 16.0, (left, area.middle().1), colors.accent);
                left += 22.0;
            }
            b.text(measure, NORMAL, false, (left, baseline(area.top, ROW, NORMAL)), colors.text);
            let action = Action::Ask(if is_set_up { sensors::remove } else { sensors::set_up });
            b.element("sensors", measure, Role::Switch, area, Act::Perform(action)).on = is_set_up;
        }
        Service::Outdated => {
            // Too long for one line.
            let area = Area { top: area.top + 6.0, bottom: area.top + 2.0 * ROW - 6.0, ..area };
            b.hover("sensors-update", area);
            b.dot((column.left + 3.0, area.top + 16.0), 3.0, colors.warm, None);
            for (text, top) in [("Dienst für Temperaturen", 6.0), ("aktualisieren …", 26.0)] {
                b.text(tr(text), NORMAL, false, (column.left + 12.0, baseline(area.top + top, 20.0, NORMAL)), colors.text);
            }
            let name = tr("Dienst für Temperaturen aktualisieren …");
            b.element("sensors-update", name, Role::Button, area, Act::Perform(Action::Ask(sensors::set_up)));
        }
    }
}

// MARK: Pages behind the buttons

/// The title of a page. Returns where its content starts.
fn page_head(b: &mut Builder, title: &str, detail: &str) -> f32 {
    let title = tr(title);
    let top = PAGE_TOP + 14.0;
    let line = baseline(top, 24.0, LARGE);
    let right = b.text(title, LARGE, true, (b.left, line), b.colors.text);
    b.text(detail, NORMAL, false, (right + 8.0, line), b.colors.dim);
    b.info("title", format!("{title} {detail}").trim(), Area::new(b.left, top, right - b.left, 24.0));
    PAGE_TOP + 48.0
}

/// A name with the height of a group, faded if its setting has no effect. Returns the space for the setting.
fn label(b: &mut Builder, name: &str, top: f32, enabled: bool) -> Area {
    b.enabled(enabled, |b| {
        b.text(tr(name), NORMAL, false, (b.left, baseline(top, 28.0, NORMAL)), b.colors.text);
    });
    Area { left: b.left + 104.0, top, right: b.right, bottom: top + 28.0 }
}

fn looks_page(b: &mut Builder, facts: &Facts) {
    let look = facts.look;
    let mut top = page_head(b, "Aussehen", "");
    let width = (b.right - b.left - 4.0 * 12.0) / 5.0;
    for (index, (design, name, title)) in Design::ALL.iter().enumerate() {
        let area = Area::new(b.left + (width + 12.0) * (index % 5) as f32, top + 72.0 * (index / 5) as f32, width, 44.0);
        design_choice(b, area, *design, format!("design:{name}"), tr(title), *design == look.design);
    }
    top += 2.0 * 72.0 - 8.0 + 12.0;

    let has_icons = look.design != Design::Text;
    let area = label(b, "Icons", top, has_icons);
    for (index, (set, name, title)) in IconSet::ALL.iter().enumerate() {
        let width = (area.width() - 16.0) / 3.0;
        let left = area.left + (width + 8.0) * (index % 3) as f32;
        let cell = Area { left: left.round(), top: area.top + 32.0 * (index / 3) as f32, right: (left + width).round(), bottom: 0.0 };
        let cell = Area { bottom: cell.top + 28.0, ..cell };
        icon_set_choice(b, cell, *set, format!("icons:{name}"), tr(title), *set == look.icon_set, has_icons);
    }
    top += 60.0 + 10.0;

    let area = label(b, "Farbe", top, true);
    color_choices(b, area, look.colors, facts.dark);
    top += 38.0;

    // Those curves are always there.
    let has_graph = look.design != Design::Tiles;
    let area = label(b, "Graph", top, has_graph);
    b.group(area, "graph", fields("graph", look.graph, &titles(), Action::Graph), &[1.0; 5], has_graph);
    top += 38.0;

    let area = label(b, "Schrift", top, true);
    b.group(Area { bottom: area.bottom + 28.0, ..area }, "font", fields("font", look.font, &titles(), Action::Font), &[1.0; 4], true);
    top += 66.0;

    let area = label(b, "Schriftgröße", top, true);
    let sizes = [(Size::Small, "Klein"), (Size::Standard, "Standard"), (Size::Large, "Groß"), (Size::Largest, "Sehr groß")];
    b.group(area, "size", fields("size", look.size, &sizes, Action::Size), &[1.0; 4], true);
    top += 38.0;

    let area = label(b, "Schriftdicke", top, true);
    let weights = [(Weight::Light, "Leicht"), (Weight::Standard, "Standard"), (Weight::Semibold, "Halbfett"), (Weight::Bold, "Fett")];
    let has_weight = |weight| weight == Weight::Standard || b.state.weights.contains(&weight);
    let weight = if has_weight(look.weight) { look.weight } else { Weight::Standard };
    let mut choices = fields("weight", weight, &weights, Action::Weight);
    choices.iter_mut().zip(weights).for_each(|(field, (weight, _))| field.enabled = has_weight(weight));
    b.group(area, "weight", choices, &[1.0; 4], true);
}

fn design_choice(b: &mut Builder, area: Area, design: Design, key: String, title: &str, on: bool) {
    let colors = b.colors;
    b.block(area, 5.0, colors.miniature);
    b.picture(Picture::Design(design), area, 1.0);
    if on {
        b.frame(area.grown(2.0), 7.0, 2.0, colors.accent);
    } else {
        let color = if b.is_hovered(&key) { colors.switch_border } else { colors.border };
        b.frame(area.grown(1.0), 6.0, 1.0, color);
    }
    let below = Area { left: area.left - 6.0, top: area.bottom + 4.0, right: area.right + 6.0, bottom: area.bottom + 20.0 };
    b.centered(title, SMALL, on, below, if on { colors.text } else { colors.dim });
    let whole = Area { bottom: below.bottom, ..area };
    let element = b.element(key, title, Role::Radio, whole, Act::Perform(Action::Design(design)));
    (element.on, element.group, element.frame) = (on, Some("design"), (area.grown(2.0), 7.0));
}

fn icon_set_choice(b: &mut Builder, cell: Area, set: IconSet, key: String, title: &str, is_chosen: bool, enabled: bool) {
    let colors = b.colors;
    let on = is_chosen && enabled;
    let is_hovered = enabled && b.is_hovered(&key);
    b.enabled(enabled, |b| {
        b.block(cell, 5.0, if is_hovered { colors.active } else { colors.group });
        let (width, color) = if on { (2.0, colors.accent) } else { (1.0, colors.group_border) };
        b.frame(cell, 5.0, width, color);
        for (icon, left) in [(Icon::Disk, 8.0), (Icon::Cpu, 30.0)] {
            b.icon_of(set, icon, 16.0, (cell.left + left, cell.middle().1), colors.text);
        }
        b.text(title, SMALL, on, (cell.left + 54.0, baseline(cell.top, 28.0, SMALL)), colors.text);
    });
    let element = b.element(key, title, Role::Radio, cell, Act::Perform(Action::IconSet(set)));
    (element.on, element.enabled, element.group, element.frame) = (on, enabled, Some("icons"), (cell, 5.0));
}

fn color_choices(b: &mut Builder, area: Area, current: Colors, dark: bool) {
    let colors = b.colors;
    let mut shown = title_of(current).0;
    for (index, (choice, name, title)) in Colors::ALL.iter().enumerate() {
        let middle = (area.left + 14.0 + 29.0 * index as f32, area.middle().1);
        let key = format!("color:{name}");
        let title = without_brackets(title).0;
        let ring = |radius: f32| Area::new(middle.0 - radius, middle.1 - radius, 2.0 * radius, 2.0 * radius);
        b.halves(middle, 10.0, choice.pair(dark));
        if *choice == current {
            b.frame(ring(14.0), 14.0, 2.0, colors.accent);
        } else if b.is_hovered(&key) {
            b.frame(ring(13.0), 13.0, 1.0, colors.switch_border);
        }
        if b.is_hovered(&key) {
            shown = title;
        }
        let cell = Area::new(middle.0 - 14.5, area.top, 29.0, 28.0);
        let element = b.element(key, title, Role::Radio, cell, Act::Perform(Action::Colors(*choice)));
        (element.on, element.group, element.frame) = (*choice == current, Some("color"), (ring(14.0), 14.0));
    }
    b.text_to(shown, NORMAL, false, (b.right, baseline(area.top, 28.0, NORMAL)), colors.text);
}

fn units_page(b: &mut Builder, facts: &Facts) {
    use BandwidthUnit::*;
    const GAP: f32 = 28.0;
    let look = facts.look;
    let width = (b.right - b.left - COLUMN_GAP) / 2.0;
    let [left, right] = [b.left, b.left + width + COLUMN_GAP];
    let mut top = page_head(b, "Einheiten", "");

    b.title("Bandbreite", left, top);
    top += 24.0;
    for (column, units) in [(left, [Automatic, Kilobits, Megabits, Gigabits]), (right, [AutomaticBytes, Kilobytes, Megabytes, Gigabytes])] {
        for (index, unit) in units.into_iter().enumerate() {
            let (title, detail) = title_of(unit);
            let row = Area::new(column, top + ROW * index as f32, width, ROW);
            b.radio(row, "unit", field("unit", unit, look.bandwidth, title, Action::BandwidthUnit), detail);
        }
    }
    top += 4.0 * ROW + GAP;

    b.title("Upload und Download", left, top);
    top += 24.0;
    for (column, (layout, title)) in [left, right].into_iter().zip(titles::<Layout>()) {
        b.radio(Area::new(column, top, width, ROW), "layout", field("layout", layout, look.layout, title, Action::Layout), "");
    }
    top += ROW + GAP;

    b.title("Temperatur", left, top);
    let units = fields("temperature", look.temperature, &titles(), Action::TemperatureUnit);
    b.group(Area::new(left, top + 24.0, width, 28.0), "temperature", units, &[1.0; 2], true);
    if facts.readings.has(Section::VideoMemory) {
        b.title("VRAM", right, top);
        let units = fields("vram", look.video_memory, &titles(), Action::VideoMemoryUnit);
        b.group(Area::new(right, top + 24.0, width, 28.0), "vram", units, &[1.0; 2], true);
    }
    top += 52.0 + GAP;

    b.title("Aktualisierung", left, top);
    let choices = fields("refresh", facts.refresh, &refresh_titles(), Action::Refresh);
    b.group(Area::new(left, top + 24.0, b.right - b.left, 28.0), "refresh", choices, &[1.25, 1.0, 1.0, 1.0, 1.0], true);
}

/// A setting with a line below, `SETTING` high. `width` is that of its control. Returns the right end of its middle.
fn setting(b: &mut Builder, top: f32, name: &str, detail: &str, width: f32) -> (f32, f32) {
    let (colors, title) = (b.colors, tr(name));
    b.block(Area { left: b.left, top: top + SETTING - 1.0, right: b.right, bottom: top + SETTING }, 0.0, colors.divider);
    let middle = top + (SETTING - 1.0) / 2.0;
    if detail.is_empty() {
        b.text(title, NORMAL, false, (b.left, baseline(middle - 10.0, 20.0, NORMAL)), colors.text);
    } else {
        b.text(title, NORMAL, false, (b.left, baseline(middle - 18.0, 20.0, NORMAL)), colors.text);
        let shown = fit(detail, SMALL, false, b.right - b.left - width - 16.0, b.measure);
        let right = b.text(&shown, SMALL, false, (b.left, baseline(middle + 2.0, 16.0, SMALL)), colors.dim);
        let area = Area::new(b.left, middle - 18.0, right - b.left, 36.0);
        let element = b.info(&format!("setting:{name}"), &format!("{title}: {detail}"), area);
        element.hint = (shown != detail).then(|| detail.into());
    }
    (b.right, middle)
}

/// Such a setting with a button.
fn button_setting(b: &mut Builder, top: f32, (name, detail): (&str, &str), key: &str, text: &str, enabled: bool, act: Act) -> Area {
    let (detail, text) = (tr(detail), tr(text));
    let width = b.width(text, NORMAL, false) + 24.0;
    let end = setting(b, top, name, detail, width);
    b.button(key, text, end, enabled, act)
}

fn switch_setting(b: &mut Builder, top: f32, name: &str, key: &str, on: bool, action: Action) {
    let row = Area { left: b.left, top, right: b.right, bottom: top + SETTING - 1.0 };
    b.block(Area { top: row.bottom, bottom: row.bottom + 1.0, ..row }, 0.0, b.colors.divider);
    b.switch(row, key, (tr(name), ""), on, true, action);
}

fn overlay_page(b: &mut Builder, facts: &Facts, extra: f32) {
    let colors = b.colors;
    let mut top = page_head(b, "Overlay", "");
    switch_setting(b, top, "Immer im Vordergrund anzeigen", "overlay", facts.overlay_is_on, Action::Overlay);
    top += SETTING;
    b.enabled(facts.overlay_is_on, |b| transparency(b, facts, top));
    top += SETTING;

    let (keys, detail) = &facts.shortcut;
    let button = button_setting(b, top, ("Tastenkombination", detail), "shortcut", keys, true, Act::Record);
    if b.state.records {
        // Waits for the keys.
        b.frame(button, 4.0, 2.0, colors.accent);
    }
    top += SETTING + 20.0;

    top = overlay_sections(b, facts, top) + 12.0;
    let area = Area { left: b.left, top, right: b.right, bottom: (PAGE_TOP + PAGE - 10.0 + extra).min(top + 168.0) };
    let stretch = area.width() / (WIDTH - 2.0 * LEFT);
    // A document with the overlay on top of it.
    b.block(area, 5.0, 0xE9EDF1);
    for (index, width) in [210.0, 520.0, 488.0, 540.0, 300.0, 512.0, 534.0, 440.0, 498.0, 526.0, 320.0].into_iter().enumerate() {
        let (height, color) = if index == 0 { (7.0, 0x5E6A76) } else { (4.0, 0xAAB4BE) };
        let line = Area::new(area.left + 24.0, area.top + 16.0 + 13.0 * index as f32, width * stretch, height);
        if line.bottom <= area.bottom - 8.0 {
            b.block(line, 2.0, color);
        }
    }
    b.picture(Picture::Overlay, area, crate::overlay::opacity(facts.transparency));
    b.frame(area.grown(1.0), 6.0, 1.0, colors.border);
}

/// What the overlay shows. Returns where the switches end.
fn overlay_sections(b: &mut Builder, facts: &Facts, top: f32) -> f32 {
    const HEIGHT: f32 = 28.0;
    /// The switch with the space before it, see `Builder::switch`.
    const SWITCH: f32 = 50.0;
    const GAP: f32 = 24.0;
    use Section::*;
    b.title("Werte im Overlay", b.left, top);
    if facts.overlay_has_choice {
        let text = tr("Wie in der Taskleiste");
        let width = b.width(text, SMALL, false) + 12.0;
        let area = Area::new(b.right + 6.0 - width, top, width, 20.0);
        b.hover("follow-taskbar", area);
        b.centered(text, SMALL, false, area, b.colors.accent);
        b.element("follow-taskbar", tr("Werte wie in der Taskleiste"), Role::Button, area, Act::Perform(Action::FollowTaskbar));
    } else {
        b.text_to(tr("wie in der Taskleiste"), SMALL, false, (b.right, baseline(top, 20.0, SMALL)), b.colors.dim);
    }

    let columns = [
        &[Network, Disk, Memory, MemoryTemperature][..],
        &[Cpu, CpuTemperature, PackageTemperature, Fans],
        &[Gpu, GpuTemperature, VideoMemory, FrameRate, Power],
    ];
    // Long names get more space than short ones.
    let widths = columns
        .map(|sections| sections.iter().map(|section| b.width(tr(section_title(*section)), NORMAL, false)).fold(0.0, f32::max) + SWITCH);
    let rest = (b.right - b.left - 2.0 * GAP - widths.iter().sum::<f32>()) / 3.0;
    let (mut left, mut count) = (b.left, 0);
    for (sections, width) in columns.iter().zip(widths) {
        let present = sections.iter().filter(|section| facts.readings.has(**section));
        for (index, section) in present.enumerate() {
            let row = Area::new(left, top + 24.0 + HEIGHT * index as f32, width + rest, HEIGHT);
            let (title, on) = (tr(section_title(*section)), facts.overlay_look.shows(*section));
            let enabled = !(on && is_last(facts, facts.overlay_look, *section));
            let key = format!("overlay-section:{}", section_name(*section));
            b.switch(row, &key, (title, ""), on, enabled, Action::OverlaySection(*section)).name = fill("{} im Overlay", &[&title]);
            count = count.max(index + 1);
        }
        left += width + rest + GAP;
    }
    top + 24.0 + HEIGHT * count as f32
}

fn transparency(b: &mut Builder, facts: &Facts, top: f32) {
    const KEY: &str = "transparency";
    let colors = b.colors;
    let (right, middle) = setting(b, top, "Transparenz", "", 0.0);
    b.text_to(&format!("{} %", facts.transparency), NORMAL, false, (right, baseline(middle - 10.0, 20.0, NORMAL)), colors.text);
    let slider = Area::new(right - 54.0 - SLIDER, middle - THUMB / 2.0, SLIDER, THUMB);
    let share = facts.transparency as f32 / MAX_TRANSPARENCY as f32;
    let thumb = (slider.left + THUMB / 2.0 + (SLIDER - THUMB) * share, middle);
    b.block(Area::new(slider.left, middle - 2.0, SLIDER, 4.0), 2.0, colors.track);
    b.block(Area { left: slider.left, top: middle - 2.0, right: thumb.0, bottom: middle + 2.0 }, 2.0, colors.accent);
    b.dot(thumb, 10.0, colors.thumb_border, (!colors.dark).then_some((1.0, colors.tip_border)));
    let is_active = facts.overlay_is_on && (b.is_hovered(KEY) || b.is_pressed(KEY));
    b.dot(thumb, if is_active { 7.0 } else { 6.0 }, colors.accent, None);
    let element = b.element(KEY, tr("Transparenz in Prozent"), Role::Slider(MAX_TRANSPARENCY), slider, Act::Slide);
    (element.enabled, element.value) = (facts.overlay_is_on, facts.transparency);
}

/// At the right end of the title, where it takes no room from the settings.
fn language_choice(b: &mut Builder, current: Language) {
    let fields = fields("language", current, &titles(), Action::Language);
    let widths = b.group_widths(&fields);
    let left = b.right - widths.iter().sum::<f32>();
    let top = PAGE_TOP + 14.0;
    b.text_to(tr("Sprache"), NORMAL, false, (left - 12.0, baseline(top, 26.0, NORMAL)), b.colors.text);
    b.group(Area { left, top, right: b.right, bottom: top + 26.0 }, "language", fields, &widths, true);
}

fn system_page(b: &mut Builder, facts: &Facts) {
    let mut top = page_head(b, "System", &format!("Version {}", facts.version));
    language_choice(b, facts.language);
    switch_setting(b, top, "Bei Anmeldung starten", "startup", facts.starts_at_login, Action::Startup);
    top += SETTING;
    if facts.can_update {
        let detail = fill("Installiert ist Version {}", &[&facts.version]);
        button_setting(b, top, ("Updates", &detail), "update", "Nach Updates suchen …", true, Act::Perform(Action::Update));
        top += SETTING;
    }
    let texts = ("Reihenfolge", "Reiter oder Segmente in der Taskleiste mit der Maus ziehen");
    let can_reset = facts.look.order.is_chosen();
    button_setting(b, top, texts, "reset-order", "Reihenfolge zurücksetzen", can_reset, Act::Perform(Action::ResetOrder));
    top += SETTING;
    let texts = ("Verlauf", "Die letzten 7 Tage, nur auf diesem Gerät gespeichert");
    button_setting(b, top, texts, "export", "Als CSV speichern …", true, Act::Perform(Action::Ask(archive::export)));
    top += SETTING + 20.0;

    b.title("In der Taskleiste", b.left, top);
    top += 24.0;
    let width = (b.right - b.left - COLUMN_GAP) / 2.0;
    use Section::*;
    for (left, sections) in [
        (b.left, &[Network, Disk, Cpu, CpuTemperature, PackageTemperature, Fans][..]),
        (b.left + width + COLUMN_GAP, &[Gpu, GpuTemperature, VideoMemory, Memory, MemoryTemperature, Power]),
    ] {
        for (index, section) in sections.iter().filter(|section| facts.readings.has(**section)).enumerate() {
            section_switch(b, facts, Area::new(left, top + ROW * index as f32, width, ROW), *section, section_title(*section));
        }
    }
}

// MARK: Buttons at the bottom

fn tools(b: &mut Builder, page: Page, is_pinned: bool, frame: &Frame) {
    let top = frame.height - BORDER - TOOLS;
    b.block(Area { left: BORDER, top, right: frame.width - BORDER, bottom: top + 1.0 }, 0.0, b.colors.divider);
    let mut left = BORDER + 12.0;
    for (key, title, icon, target) in [
        ("page:looks", "Aussehen", Icon::Palette, Page::Looks),
        ("page:units", "Einheiten", Icon::Ruler, Page::Units),
        ("page:overlay", "Overlay", Icon::Pictures, Page::Overlay),
        ("page:system", "System", Icon::Gear, Page::System),
    ] {
        let area = Area::new(left, top + 9.0, tool_width(b, title), 32.0);
        tool(b, key, title, icon, area, Act::Show(target), page == target);
        left = area.right + 8.0;
    }
    const QUIT: &str = "NetMet beenden";
    let width = tool_width(b, QUIT);
    let area = Area::new(frame.width - BORDER - 12.0 - width, top + 9.0, width, 32.0);
    let (title, icon) = if frame.grip.is_some() { ("Maximieren", Icon::Maximize) } else { ("Wiederherstellen", Icon::Restore) };
    // Close together, because there is little room at the smallest width.
    let beside = Area { left: area.left - 4.0 - 32.0, right: area.left - 4.0, ..area };
    small_tool(b, "maximize", title, icon, beside, Act::Maximize, false);
    let beside = Area { left: beside.left - 2.0 - 32.0, right: beside.left - 2.0, ..beside };
    small_tool(b, "pin", "Immer geöffnet lassen", Icon::Pin, beside, Act::Pin, is_pinned).role = Role::Switch;
    tool(b, "quit", QUIT, Icon::Power, area, Act::Perform(Action::Quit), false);
}

/// Two lines across the corner that has the most room to grow. All edges can be dragged, but nothing else would tell.
fn grip(b: &mut Builder, frame: &Frame) {
    let Some(Corner { is_right, is_bottom }) = frame.grip else { return };
    let place = |x: f32, y: f32| (if is_right { frame.width - x } else { x }, if is_bottom { frame.height - y } else { y });
    for (near, far) in [(4.0, 7.0), (4.0, 11.0)] {
        b.curve(vec![place(near, far), place(far, near)], 1.25, Dash::None, b.colors.dim);
    }
}

fn tool_width(b: &Builder, title: &str) -> f32 {
    b.width(tr(title), NORMAL, false).ceil() + 40.0
}

fn tool(b: &mut Builder, key: &str, title: &str, icon: Icon, area: Area, act: Act, on: bool) {
    small_tool(b, key, title, icon, area, act, on).hint = None;
    b.text(tr(title), NORMAL, false, (area.left + 32.0, baseline(area.top, 32.0, NORMAL)), b.colors.text);
}

/// Without its title, which shows when the mouse rests on it.
fn small_tool<'a>(b: &'a mut Builder, key: &str, title: &str, icon: Icon, area: Area, act: Act, on: bool) -> &'a mut Element {
    let (colors, title) = (b.colors, tr(title));
    if on {
        b.block(area, 4.0, colors.active);
        b.block(Area::new(area.middle().0 - 8.0, area.bottom - 5.0, 16.0, 3.0), 1.5, colors.accent);
    } else {
        b.hover(key, area);
    }
    b.icon(icon, 16.0, (area.left + 8.0, area.middle().1), if on { colors.text } else { colors.dim });
    let element = b.element(key, title, Role::Button, area, act);
    (element.on, element.hint) = (on, Some(title.into()));
    element
}

// MARK: On top

fn list(b: &mut Builder, facts: &Facts, height: f32) {
    let Some(list) = b.state.list else { return };
    let width = if list == List::Range { 160.0 } else { 304.0 };
    let colors = b.colors;
    // Key, title, detail, whether it is chosen and what it does.
    type Line = (String, String, String, bool, Act);
    let line = |field: Field, detail: &str| -> Line { (field.key, field.title, detail.into(), field.on, Act::Perform(field.action)) };
    let (opener, lines): (_, Vec<Line>) = match list {
        List::Unit => {
            let units = titles::<BandwidthUnit>().into_iter().map(|(unit, title)| {
                let (title, detail) = without_brackets(title);
                line(field("unit", unit, facts.look.bandwidth, title, Action::BandwidthUnit), detail)
            });
            ("unit", units.collect())
        }
        List::Range => {
            let choices = fields("range", facts.history.range, &titles::<TimeRange>(), Action::TimeRange);
            ("range", choices.into_iter().map(|field| line(field, "")).collect())
        }
        List::Refresh => {
            let choices = fields("refresh", facts.refresh, &refresh_titles(), Action::Refresh);
            ("refresh", choices.into_iter().map(|field| line(field, "")).collect())
        }
        List::Gpu => {
            let chosen = facts.gpu(b.state).map(|gpu| gpu.id);
            let gpus = facts.readings.gpus.iter().map(|Gpu { id, name, memory, .. }| {
                let memory = memory.map_or(String::new(), |memory| facts.formatter.gigabytes(memory.total));
                (format!("gpu:{}-{}", id.0, id.1), name.clone(), memory, Some(*id) == chosen, Act::Gpu(*id))
            });
            ("gpu", gpus.collect())
        }
    };
    let Some(opener) = b.scene.find(opener).map(Element::visible) else { return };
    let size = 2.0 * BORDER + 8.0 + ROW * lines.len() as f32;
    let furthest = b.scene.width - BORDER - 16.0 - width;
    let left = match list {
        List::Gpu => opener.left.min(furthest),
        List::Range => opener.right - width,
        List::Unit | List::Refresh => furthest,
    };
    let below = opener.bottom + 4.0;
    let top = if below + size <= height - 12.0 { below } else { (opener.top - 4.0 - size).max(4.0) };
    let area = Area::new(left, top, width, size);
    b.shadow(area, 8.0, 0.45);
    b.block(area, 8.0, colors.list);
    b.frame(area, 8.0, 1.0, colors.list_border);
    b.scene.list = Some(area);
    for (index, (key, title, detail, on, act)) in lines.into_iter().enumerate() {
        let row = Area::new(area.left + 5.0, area.top + 5.0 + ROW * index as f32, width - 10.0, ROW);
        if b.is_hovered(&key) || b.is_pressed(&key) {
            b.block(row, 4.0, colors.list_hover);
        }
        if on {
            b.icon(Icon::Check, 16.0, (row.left + 8.0, row.middle().1), colors.accent);
        }
        let line = baseline(row.top, ROW, NORMAL);
        let end = b.text_to(&detail, SMALL, false, (row.right - 10.0, line), colors.dim);
        let shown = fit(&title, NORMAL, false, end - row.left - 40.0, b.measure);
        b.text(&shown, NORMAL, false, (row.left + 32.0, line), colors.text);
        let name = if detail.is_empty() { title } else { format!("{title} ({detail})") };
        let element = b.element(key, name, Role::Item, row, act);
        (element.on, element.group) = (on, Some("list"));
    }
}

/// The full name of something that was too long.
fn hint(b: &mut Builder, height: f32) {
    let Some(mouse) = b.state.mouse.filter(|_| b.state.shows_hint) else { return };
    let hovered = b.state.hover.as_deref().and_then(|key| b.scene.find(key));
    let Some(text) = hovered.and_then(|element| element.hint.clone()) else { return };
    let colors = b.colors;
    let text = fit(&text, SMALL, false, b.scene.width - 60.0, b.measure);
    let width = b.width(&text, SMALL, false).ceil() + 18.0;
    let left = (mouse.0 - 12.0).min(b.scene.width - 8.0 - width).max(8.0);
    // The mouse pointer covers what is below it.
    let top = (mouse.1 - 36.0).clamp(8.0, height - 34.0);
    let area = Area::new(left.round(), top.round(), width, 26.0);
    b.shadow(area, 4.0, 0.2);
    b.block(area, 4.0, colors.list);
    b.frame(area, 4.0, 1.0, colors.list_border);
    b.text(&text, SMALL, false, (area.left + 9.0, baseline(area.top, 26.0, SMALL)), colors.text);
}

/// Only for those who use the keyboard.
fn focus(b: &mut Builder) {
    let Some(key) = b.state.focus.as_deref().filter(|_| b.state.shows_focus) else { return };
    let Some(element) = b.scene.find(key).filter(|element| element.can_focus()) else { return };
    let ((area, radius), clip) = (element.frame, element.clip);
    // The frame may reach a little out of the part that scrolls.
    clip.iter().for_each(|(_, clip)| b.scene.marks.push(Mark::Clip(clip.grown(3.0))));
    b.frame(area.grown(3.0), radius + 3.0, 2.0, b.colors.text);
    clip.iter().for_each(|_| b.scene.marks.push(Mark::Unclip));
}

/// Made up for the miniatures, so that every design has something to show, even right after the start.
pub fn example(look: &Look) -> (Readings, Look) {
    let mut loads = Loads::default();
    for index in 0..RateHistory::CAPACITY {
        let x = index as f64;
        let bump = 0.35 * (-((x - 24.0) / 3.0).powi(2)).exp();
        loads.cpu.push(Some(0.12 + 0.04 * (x * 1.7).sin() + bump));
        loads.gpu.push(Some(0.43 + 0.04 * (x / 7.0).sin()));
    }
    let readings = Readings {
        history: RateHistory::new(1.0),
        disk: RateHistory::new(1.0),
        has_disk: false,
        cpu: Some(0.08),
        memory: None,
        gpus: vec![Gpu { load: Some(0.43), ..Default::default() }],
        has_gpu_temperature: false,
        sensors: None,
        power: None,
        battery: None,
        frame_rate: None,
        hidden_fans: Vec::new(),
        fans: Vec::new(),
        loads,
    };
    let look = Look {
        size: Size::Standard,
        weight: Weight::Standard,
        graph: Graph::Off,
        sections: vec![Section::Cpu, Section::Gpu],
        order: Default::default(),
        ..look.clone()
    };
    (readings, look)
}
