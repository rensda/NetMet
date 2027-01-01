//! What the designs with icons consist of. canvas.rs measures and draws it.

use crate::draw::{MINIMUM_SCALE, Readings};
use crate::fans::{Fan, Kind};
use crate::icons::Icon;
use crate::look::{Colors, Design, Graph, Layout, Look, Section, VideoMemoryUnit};
use crate::measure::{BandwidthUnit, Formatter, LoadHistory, Power, Rate, RateHistory, TemperatureUnit, frame_rate, percent};
use crate::segments::Segment;

/// Below this peak (1 MB/s) the curve of the disks stops scaling up.
pub const MINIMUM_DISK_SCALE: f64 = 1_000_000.0;
/// From these temperatures on, in degrees Celsius, the number changes its color.
const WARM: f64 = 80.0;
const HOT: f64 = 90.0;
/// From this share on, a bar changes its color.
const FULL: f64 = 0.9;
// Between the parts of a group, in units of 1/96 inch.
const ICON_GAP: f32 = 5.0;
const CELL_GAP: f32 = 4.0;
// Sizes of icons and the graph, relative to the size of the text.
const LARGE_ICON: f32 = 1.45;
const DEVICE_ICON: f32 = 1.55;
/// Fits into a line. canvas.rs shrinks icons up to this size in a low line.
pub const SMALL_ICON: f32 = 1.2;
const GRAPH_HEIGHT: f32 = 1.85;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Device {
    Network,
    Disk,
    Cpu,
    Gpu,
    Memory,
    Board,
    Cooling,
    Power,
    FrameRate,
}

impl Device {
    pub fn segment(self) -> Segment {
        match self {
            Self::Network => Segment::Network,
            Self::Disk => Segment::Disk,
            Self::Cpu => Segment::Cpu,
            Self::Gpu => Segment::Gpu,
            Self::Memory => Segment::Memory,
            Self::Board => Segment::Board,
            Self::Cooling => Segment::Fans,
            Self::Power => Segment::Power,
            Self::FrameRate => Segment::FrameRate,
        }
    }

    /// None for mainboard, power and frame rate, which have no color of their own.
    pub fn color(self, colors: Colors, dark: bool) -> Option<u32> {
        let pick = |on_light, on_dark| if dark { on_dark } else { on_light };
        let own = match self {
            Self::Network => pick(0x007D8A, 0x3FD9E0),
            Self::Disk => pick(0xB85300, 0xFFA94D),
            Self::Cpu => pick(0x0067C0, 0x4CC2FF),
            Self::Gpu => pick(0x0F7B0F, 0x5FD97A),
            Self::Memory => pick(0x8A2BC2, 0xC896FF),
            Self::Cooling => pick(0xC2255C, 0xFF8FB8),
            Self::Board | Self::Power | Self::FrameRate => return None,
        };
        let (primary, secondary) = colors.pair(dark);
        Some(match (colors, self) {
            (Colors::Automatic, _) => own,
            (_, Self::Disk | Self::Gpu) => secondary,
            _ => primary,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Heat {
    Normal,
    Warm,
    Hot,
}

impl Heat {
    pub fn new(celsius: f64) -> Self {
        match celsius.round() {
            degrees if degrees >= HOT => Self::Hot,
            degrees if degrees >= WARM => Self::Warm,
            _ => Self::Normal,
        }
    }

    pub fn color(self, dark: bool) -> u32 {
        match (self, dark) {
            (Self::Normal, dark) => text_color(dark),
            (Self::Warm, true) => 0xFFB43D,
            (Self::Warm, false) => 0xB45300,
            (Self::Hot, true) => 0xFF6B60,
            (Self::Hot, false) => 0xC42B1C,
        }
    }
}

pub fn text_color(dark: bool) -> u32 {
    if dark { 0xFFFFFF } else { 0x1A1A1A }
}

/// The longest texts that can appear, so that the width never changes.
#[derive(Clone, Copy, Debug)]
pub struct Samples {
    pub numbers: &'static [&'static str],
    pub units: &'static [&'static str],
}

impl Samples {
    /// For rates in `unit`, written as `units`.
    fn rate(unit: BandwidthUnit, units: Units) -> Self {
        let numbers: &[&str] = match unit {
            BandwidthUnit::Automatic | BandwidthUnit::AutomaticBytes => &["99,9", "999"],
            BandwidthUnit::Kilobits => &["999999"],
            BandwidthUnit::Kilobytes => &["99999"],
            BandwidthUnit::Megabits | BandwidthUnit::Megabytes => &["99,9", "9999"],
            BandwidthUnit::Gigabits | BandwidthUnit::Gigabytes => &["99,9"],
        };
        let [full, short, shortest]: [&[&str]; 3] = match unit {
            BandwidthUnit::Automatic => [&["kbit/s", "Mbit/s", "Gbit/s"], &["kbit", "Mbit", "Gbit"], &["k", "M", "G"]],
            BandwidthUnit::AutomaticBytes => [&["kB/s", "MB/s", "GB/s"], &["kB", "MB", "GB"], &["k", "M", "G"]],
            BandwidthUnit::Kilobits => [&["kbit/s"], &["kbit"], &["k"]],
            BandwidthUnit::Megabits => [&["Mbit/s"], &["Mbit"], &["M"]],
            BandwidthUnit::Gigabits => [&["Gbit/s"], &["Gbit"], &["G"]],
            BandwidthUnit::Kilobytes => [&["kB/s"], &["kB"], &["k"]],
            BandwidthUnit::Megabytes => [&["MB/s"], &["MB"], &["M"]],
            BandwidthUnit::Gigabytes => [&["GB/s"], &["GB"], &["G"]],
        };
        let units = match units {
            Units::Full => full,
            Units::Short => short,
            Units::Shortest => shortest,
        };
        Self { numbers, units }
    }
}

const PERCENT: Samples = Samples { numbers: &["100"], units: &["%"] };
const GIGABYTES: Samples = Samples { numbers: &["99,9", "999"], units: &["GB"] };
/// Not every font has digits of equal width. Up to 199 °C or 299 °F, no temperature is wider than all of these.
const CELSIUS: Samples = Samples { numbers: &["100", "111", "122", "133", "144", "155", "166", "177", "188", "199"], units: &["°"] };
const FAHRENHEIT: Samples = Samples { numbers: &["200", "211", "222", "233", "244", "255", "266", "277", "288", "299"], units: &["°"] };
/// Negative while the battery helps out a power supply that is too weak.
const WATTS: Samples =
    Samples { numbers: &["-11,1", "-22,2", "-33,3", "-44,4", "-55,5", "-66,6", "-77,7", "-88,8", "-99,9"], units: &["W"] };

/// As wide as any rate below 1,000.
const FRAMES: Samples = Samples { numbers: &["111", "222", "333", "444", "555", "666", "777", "888", "999"], units: &["FPS"] };

/// As wide as any speed below 10,000.
const SPEED: Samples =
    Samples { numbers: &["1.111", "2.222", "3.333", "4.444", "5.555", "6.666", "7.777", "8.888", "9.999", "steht"], units: &["U/min"] };

#[derive(Clone, Debug)]
pub struct Value {
    /// An arrow in front of it, or what a fan is.
    pub arrow: Option<Icon>,
    pub number: String,
    pub unit: String,
    pub samples: Samples,
    pub heat: Heat,
}

impl Value {
    /// Splits a text such as "34 kbit/s".
    fn new(text: String, samples: Samples) -> Self {
        let (number, unit) = text.rsplit_once(' ').unwrap_or((&text, ""));
        Self { arrow: None, number: number.into(), unit: unit.into(), samples, heat: Heat::Normal }
    }
}

/// How the units of rates are written.
#[derive(Clone, Copy, PartialEq)]
enum Units {
    /// kbit/s
    Full,
    /// kbit
    Short,
    /// k
    Shortest,
}

#[derive(Clone, Debug)]
pub enum Inside {
    Icon(Icon, u32),
    /// The text and its size relative to the other texts.
    Number(String, f32),
}

/// Sizes are relative to the size of the text, gaps in units of 1/96 inch.
#[derive(Clone, Debug)]
pub enum Element {
    Icon(Icon, f32, u32),
    Value(Value),
    /// The network graph with its colors for download and upload. Without a width it is as wide as the group.
    Graph {
        width: Option<f32>,
        height: f32,
        colors: (u32, u32),
    },
    /// A share as an arc, with the width of its line.
    Ring {
        share: f64,
        color: u32,
        line: f32,
        inside: Inside,
    },
    /// A share as a stack of segments.
    Meter(f64),
    Row(Vec<Element>, f32),
    /// Lines on top of each other. Centered, or aligned to the left.
    Column(Vec<Element>, bool),
}

/// One device, or two that share a place.
pub struct Group {
    pub device: Device,
    pub segments: Vec<Segment>,
    pub content: Element,
    /// The color of the background. None for none.
    pub tint: Option<u32>,
    /// Behind the content, from 0 to 1, oldest first.
    pub curve: Vec<f64>,
    /// Beneath the content, side by side: share and color.
    pub bars: Vec<(f64, u32)>,
    pub padding: f32,
    /// How many lines the text has to fit in.
    pub lines: usize,
}

impl Group {
    fn new(device: Device, content: Element) -> Self {
        let lines = content.lines();
        Self { device, segments: vec![device.segment()], content, tint: None, curve: Vec::new(), bars: Vec::new(), padding: 0.0, lines }
    }
}

impl Element {
    fn lines(&self) -> usize {
        match self {
            Self::Column(lines, _) => lines.len(),
            Self::Row(parts, _) => parts.iter().map(Self::lines).max().unwrap_or(1),
            _ => 1,
        }
    }

    /// Leaves out the units and the space for other numbers.
    pub fn shorten(&mut self) {
        match self {
            Self::Value(value) => {
                value.unit.clear();
                value.samples = Samples { numbers: &[], units: &[] };
            }
            Self::Row(parts, _) | Self::Column(parts, _) => parts.iter_mut().for_each(Self::shorten),
            _ => {}
        }
    }
}

fn row(parts: impl IntoIterator<Item = Element>) -> Element {
    Element::Row(parts.into_iter().collect(), ICON_GAP)
}

/// Lines of values. Empty lines are left out.
fn lines(lines: impl IntoIterator<Item = Vec<Value>>) -> Option<Element> {
    let line = |values: Vec<Value>| Element::Row(values.into_iter().map(Element::Value).collect(), CELL_GAP);
    let lines: Vec<_> = lines.into_iter().filter(|line| !line.is_empty()).map(line).collect();
    (!lines.is_empty()).then_some(Element::Column(lines, false))
}

/// Everything the designs show. What is switched off or missing on this device is None.
struct Values {
    /// One for each direction, or the sum.
    network: Option<Vec<Value>>,
    disk: Option<Vec<Value>>,
    cpu: Option<Value>,
    cpu_temperature: Option<Value>,
    gpu: Option<Value>,
    gpu_temperature: Option<Value>,
    video_memory: Option<Value>,
    memory: Option<Value>,
    /// One for each module.
    memory_temperatures: Vec<Value>,
    board: Option<Value>,
    /// One for each fan that is switched on.
    fans: Vec<Value>,
    power: Option<(Icon, Value)>,
    frame_rate: Option<Value>,
}

impl Values {
    fn new(readings: &Readings, look: &Look, formatter: &Formatter, units: Units) -> Self {
        let shows = |section| look.shows(section) && readings.has(section);
        let rate = |arrow, text: String, unit: BandwidthUnit| {
            let value = Value::new(text, Samples::rate(unit, units));
            let unit = match units {
                Units::Full => value.unit.clone(),
                Units::Short => value.unit.trim_end_matches("/s").into(),
                Units::Shortest => value.unit.chars().take(1).collect(),
            };
            Value { arrow: Some(arrow), unit, ..value }
        };
        let network = |arrow, value: fn(&Rate) -> f64| {
            let peak = readings.history.recent_peak(value);
            rate(arrow, formatter.rate(value(&readings.history.last()), peak, look.bandwidth), look.bandwidth)
        };
        let disk = |arrow, value: fn(&Rate) -> f64| {
            let text = formatter.disk_rate(value(&readings.disk.last()), readings.disk.recent_peak(value));
            rate(arrow, text, BandwidthUnit::AutomaticBytes)
        };
        let share = |section, share: Option<f64>| shows(section).then(|| Value::new(share.map_or("– %".into(), percent), PERCENT));
        let degrees = |section, celsius: Option<f64>| {
            let samples = if look.temperature == TemperatureUnit::Celsius { CELSIUS } else { FAHRENHEIT };
            let heat = celsius.map_or(Heat::Normal, Heat::new);
            let text = celsius.map_or("– °".into(), |celsius| formatter.temperature(celsius, look.temperature));
            // The panel says whether it is Celsius or Fahrenheit.
            shows(section).then(|| Value { unit: "°".into(), heat, ..Value::new(text, samples) })
        };
        let sensors = readings.sensors.as_ref();
        let gpu = readings.gpus.first();
        let video_memory = gpu.and_then(|gpu| gpu.memory);
        // Without any section there would be nothing left to click, for example after the only one shown went away with its service.
        let shows_network = shows(Section::Network) || !Section::ALL.iter().any(|section| shows(section.0));
        Self {
            network: shows_network.then(|| match look.layout {
                Layout::Separate => vec![network(Icon::Up, |rate| rate.upload), network(Icon::Down, |rate| rate.download)],
                Layout::Combined => vec![network(Icon::Both, Rate::total)],
            }),
            // What is read comes out of the disk, what is written goes into it.
            disk: shows(Section::Disk).then(|| vec![disk(Icon::Up, |rate| rate.download), disk(Icon::Down, |rate| rate.upload)]),
            cpu: share(Section::Cpu, readings.cpu),
            cpu_temperature: degrees(Section::CpuTemperature, sensors.and_then(|sensors| sensors.cpu)),
            gpu: share(Section::Gpu, gpu.and_then(|gpu| gpu.load)),
            gpu_temperature: degrees(Section::GpuTemperature, gpu.and_then(|gpu| gpu.temperature)),
            video_memory: match look.video_memory {
                VideoMemoryUnit::Percent => share(Section::VideoMemory, video_memory.map(|memory| memory.share())),
                VideoMemoryUnit::Gigabytes => shows(Section::VideoMemory)
                    .then(|| Value::new(video_memory.map_or("– GB".into(), |memory| formatter.gigabytes(memory.used)), GIGABYTES)),
            },
            memory: share(Section::Memory, readings.memory.map(|memory| memory.share())),
            memory_temperatures: sensors
                .iter()
                .flat_map(|sensors| &sensors.memory)
                .filter_map(|celsius| degrees(Section::MemoryTemperature, *celsius))
                .collect(),
            board: degrees(Section::BoardTemperature, sensors.and_then(|sensors| sensors.board)),
            fans: if shows(Section::Fans) {
                let value = |fan: &Fan| {
                    let value = Value::new(fan.speed.map_or("– U/min".into(), |speed| formatter.speed(speed)), SPEED);
                    let short = Value { unit: String::new(), samples: Samples { units: &[], ..SPEED }, ..value.clone() };
                    Value { arrow: Some(fan.icon()), ..if units == Units::Shortest { short } else { value } }
                };
                readings.shown_fans(look).into_iter().map(value).collect()
            } else {
                Vec::new()
            },
            power: readings.power.filter(|_| shows(Section::Power)).map(|power| {
                let (icon, watts) = match power {
                    Power::OnBattery(watts) => (Icon::Bolt, watts),
                    Power::PluggedIn(watts) => (Icon::Plug, watts),
                };
                (icon, Value::new(watts.map_or("– W".into(), |watts| formatter.watts(watts)), WATTS))
            }),
            frame_rate: shows(Section::FrameRate).then(|| Value::new(readings.frame_rate.map_or("– FPS".into(), frame_rate), FRAMES)),
        }
    }

    fn cpu_lines(&self) -> Option<Element> {
        lines([&self.cpu, &self.cpu_temperature].map(|value| value.iter().cloned().collect()))
    }

    fn memory_lines(&self) -> Option<Element> {
        let temperatures = &self.memory_temperatures;
        match &self.memory {
            Some(memory) => lines([vec![memory.clone()], temperatures.clone()]),
            None => lines(temperatures.chunks(temperatures.len().div_ceil(2).max(1)).map(<[Value]>::to_vec)),
        }
    }

    /// Alone it gets a large icon. Otherwise every value has its own small one, in two lines.
    fn fan_lines(&self, icon: impl Fn(Icon) -> Element) -> Option<Element> {
        match &self.fans[..] {
            [] => None,
            [fan] => Some(row([icon(fan.arrow.unwrap_or(Icon::Fan)), Element::Value(Value { arrow: None, ..fan.clone() })])),
            fans => {
                let columns: Vec<_> = fans.chunks(2).filter_map(|pair| lines(pair.iter().map(|fan| vec![fan.clone()]))).collect();
                Some(Element::Row(columns, 2.0 * CELL_GAP))
            }
        }
    }

    fn gpu_lines(&self) -> Option<Element> {
        let line = |values: &[&Option<Value>]| values.iter().copied().flatten().cloned().collect::<Vec<_>>();
        if self.video_memory.is_some() {
            lines([line(&[&self.gpu, &self.gpu_temperature]), line(&[&self.video_memory])])
        } else {
            lines([line(&[&self.gpu]), line(&[&self.gpu_temperature])])
        }
    }
}

/// The colors of one display.
struct Paint {
    design: Design,
    colors: Colors,
    dark: bool,
}

impl Paint {
    fn device(&self, device: Device) -> u32 {
        match self.design {
            // One accent for everything.
            Design::Glass => Device::Cpu.color(self.colors, self.dark),
            // Mainboard and memory share a tile.
            Design::ColorTiles if device == Device::Board => Device::Memory.color(self.colors, self.dark),
            _ => device.color(self.colors, self.dark),
        }
        .unwrap_or(self.colors.pair(self.dark).0)
    }

    fn icon(&self, device: Device) -> u32 {
        match (self.design, self.colors) {
            (Design::Tiles, _) => text_color(self.dark),
            (Design::Glass | Design::ColorTiles, _) => self.device(device),
            (_, Colors::Automatic) => text_color(self.dark),
            _ => self.device(device),
        }
    }

    fn graph(&self) -> (u32, u32) {
        if self.design == Design::Glass || self.design == Design::ColorTiles && self.colors == Colors::Automatic {
            let color = self.device(Device::Network);
            return (color, color);
        }
        self.colors.pair(self.dark)
    }
}

/// How the groups stand side by side.
#[derive(Clone, Copy)]
pub struct Arrangement {
    pub margin: f32,
    pub gap: f32,
    /// Kept free above and below the content.
    pub above: f32,
    pub below: f32,
    /// How far lines between the groups stay away from the edges. None for no lines.
    pub divider: Option<f32>,
    /// One background behind everything.
    pub capsule: bool,
    /// Transparency and corners of the tints.
    pub tint: (f32, f32),
}

impl Arrangement {
    pub fn new(design: Design) -> Self {
        let plain = Self { margin: 8.0, gap: 14.0, above: 0.0, below: 0.0, divider: None, capsule: false, tint: (0.1, 5.0) };
        match design {
            Design::Tiles | Design::Text => Self { margin: 4.0, gap: 4.0, ..plain },
            Design::Icons | Design::Rings => plain,
            Design::Underline => Self { gap: 13.0, below: 5.0, ..plain },
            Design::Segments => Self { gap: 11.0, ..plain },
            Design::IconRings => Self { gap: 10.0, ..plain },
            Design::IconsAbove => Self { margin: 0.0, gap: 0.0, divider: Some(4.0), ..plain },
            Design::Glass => Self { margin: 2.0, gap: 0.0, above: 1.0, below: 3.0, divider: Some(8.0), capsule: true, ..plain },
            Design::ColorTiles => Self { margin: 4.0, gap: 5.0, tint: (0.13, 7.0), ..plain },
        }
    }
}

pub fn groups(readings: &Readings, look: &Look, formatter: &Formatter, dark: bool) -> Vec<Group> {
    let design = look.design;
    let units = match design {
        Design::IconRings | Design::Glass => Units::Short,
        Design::IconsAbove => Units::Shortest,
        _ => Units::Full,
    };
    let values = Values::new(readings, look, formatter, units);
    let paint = Paint { design, colors: look.colors, dark };
    let mut groups = match design {
        Design::IconsAbove => icons_above(&values, look, &paint),
        _ => icons_beside(&values, readings, look, &paint),
    };
    for group in &mut groups {
        let tinted = matches!(design, Design::Tiles | Design::ColorTiles).then(|| group.device.color(look.colors, dark)).flatten();
        // Memory and mainboard share a tile, also if only one of them is there.
        let shared = design == Design::ColorTiles && group.device == Device::Board;
        group.tint = if shared { Some(paint.device(Device::Board)) } else { tinted };
        group.padding = match design {
            Design::Tiles if group.tint.is_some() => 7.0,
            Design::Tiles => 4.0,
            Design::ColorTiles | Design::Glass => 9.0,
            Design::IconsAbove => 8.0,
            _ => 0.0,
        };
        match design {
            Design::Tiles => group.curve = curve(group.device, readings, look),
            Design::Underline | Design::Glass => group.bars = bars(group.device, &values, readings, &paint),
            _ => {}
        }
    }
    look.order.sort(&mut groups, |group| &group.segments);
    groups
}

/// The upper end for a curve with this peak, in revolutions per minute.
pub fn speed_scale(peak: f64) -> f64 {
    (peak / 500.0).ceil().max(1.0) * 500.0
}

fn curve(device: Device, readings: &Readings, look: &Look) -> Vec<f64> {
    let shows = |section| look.shows(section) && readings.has(section);
    let rates = |history: &RateHistory, minimum: f64| {
        let peak = history.rates.iter().map(Rate::total).fold(minimum, f64::max);
        history.rates.iter().map(|rate| rate.total() / peak).collect()
    };
    match device {
        Device::Network => rates(&readings.history, MINIMUM_SCALE),
        Device::Disk => rates(&readings.disk, MINIMUM_DISK_SCALE),
        Device::Cpu if shows(Section::Cpu) => readings.loads.cpu.values(),
        Device::Gpu if shows(Section::Gpu) => readings.loads.gpu.values(),
        Device::Gpu if shows(Section::VideoMemory) => readings.loads.video_memory.values(),
        Device::Memory if shows(Section::Memory) => readings.loads.memory.values(),
        // A pump hardly ever changes its speed.
        Device::Cooling => {
            let shown = readings.shown_fans(look);
            let fan = shown.iter().find(|fan| fan.kind != Kind::Pump).or(shown.first());
            let speeds = fan.and_then(|fan| readings.loads.fans.get(fan.place)).map_or(Vec::new(), LoadHistory::values);
            let top = speed_scale(speeds.iter().copied().fold(0.0, f64::max));
            speeds.into_iter().map(|speed| speed / top).collect()
        }
        _ => Vec::new(),
    }
}

/// The shares of a device that are switched on, from 0 to 1.
struct Shares {
    load: Option<f64>,
    video_memory: Option<f64>,
}

impl Shares {
    fn new(device: Device, values: &Values, readings: &Readings) -> Self {
        let gpu = readings.gpus.first();
        let shown = |value: &Option<Value>, share: Option<f64>| value.as_ref().map(|_| share.unwrap_or(0.0).clamp(0.0, 1.0));
        match device {
            Device::Cpu => Self { load: shown(&values.cpu, readings.cpu), video_memory: None },
            Device::Gpu => Self {
                load: shown(&values.gpu, gpu.and_then(|gpu| gpu.load)),
                video_memory: shown(&values.video_memory, gpu.and_then(|gpu| gpu.memory).map(|memory| memory.share())),
            },
            Device::Memory => Self { load: shown(&values.memory, readings.memory.map(|memory| memory.share())), video_memory: None },
            _ => Self { load: None, video_memory: None },
        }
    }
}

fn bars(device: Device, values: &Values, readings: &Readings, paint: &Paint) -> Vec<(f64, u32)> {
    let shares = Shares::new(device, values, readings);
    let color = paint.device(device);
    if paint.design == Design::Glass {
        // Memory may share its place with the mainboard.
        return shares.load.filter(|_| device != Device::Memory).map(|load| (load, color)).into_iter().collect();
    }
    let is_load = device != Device::Memory;
    let load = shares.load.map(|load| (load, if is_load && load >= FULL { Heat::Hot.color(paint.dark) } else { color }));
    load.into_iter().chain(shares.video_memory.map(|share| (share, color))).collect()
}

/// Two lines everywhere: an icon and below it all values.
fn icons_above(values: &Values, look: &Look, paint: &Paint) -> Vec<Group> {
    let icon = |icon, device| Element::Icon(icon, SMALL_ICON, paint.icon(device));
    let below = |shown: &[&Option<Value>]| -> Option<Element> {
        let shown: Vec<_> = shown.iter().copied().flatten().cloned().map(Element::Value).collect();
        (!shown.is_empty()).then_some(Element::Row(shown, CELL_GAP))
    };
    let rates = |rates: &Vec<Value>| Element::Row(rates.iter().cloned().map(Element::Value).collect(), 6.0);
    let mut groups = Vec::new();
    let mut add = |device, top: Element, bottom| groups.push(Group::new(device, Element::Column(vec![top, bottom], true)));

    if let Some(network) = &values.network {
        let top = match look.graph {
            Graph::Off => icon(Icon::Net, Device::Network),
            _ => Element::Graph { width: None, height: SMALL_ICON, colors: paint.graph() },
        };
        add(Device::Network, top, rates(network));
    }
    if let Some(disk) = &values.disk {
        add(Device::Disk, icon(Icon::Disk, Device::Disk), rates(disk));
    }
    if let Some(below) = below(&[&values.cpu, &values.cpu_temperature]) {
        add(Device::Cpu, icon(Icon::Cpu, Device::Cpu), below);
    }
    let gpu = icon(Icon::Gpu, Device::Gpu);
    match (below(&[&values.gpu, &values.gpu_temperature]), &values.video_memory) {
        (Some(below), Some(memory)) => add(Device::Gpu, row([gpu, Element::Value(memory.clone())]), below),
        (Some(below), None) => add(Device::Gpu, gpu, below),
        (None, Some(memory)) => add(Device::Gpu, gpu, Element::Value(memory.clone())),
        (None, None) => {}
    }
    let memory: Vec<_> = values.memory.iter().chain(&values.memory_temperatures).cloned().map(Element::Value).collect();
    if !memory.is_empty() {
        add(Device::Memory, icon(Icon::Memory, Device::Memory), Element::Row(memory, CELL_GAP));
    }
    if let Some(board) = &values.board {
        add(Device::Board, icon(Icon::Board, Device::Board), Element::Value(board.clone()));
    }
    match &values.fans[..] {
        [] => {}
        [fan] => {
            let symbol = icon(fan.arrow.unwrap_or(Icon::Fan), Device::Cooling);
            add(Device::Cooling, symbol, Element::Value(Value { arrow: None, ..fan.clone() }));
        }
        fans => {
            add(Device::Cooling, icon(Icon::Fan, Device::Cooling), Element::Row(fans.iter().cloned().map(Element::Value).collect(), 6.0))
        }
    }
    if let Some((symbol, value)) = &values.power {
        add(Device::Power, icon(*symbol, Device::Power), Element::Value(value.clone()));
    }
    if let Some(value) = &values.frame_rate {
        add(Device::FrameRate, icon(Icon::FrameRate, Device::FrameRate), Element::Value(value.clone()));
    }
    groups
}

/// An icon, or something that shows the load, and next to it up to two lines of values.
fn icons_beside(values: &Values, readings: &Readings, look: &Look, paint: &Paint) -> Vec<Group> {
    let design = paint.design;
    let icon = |icon, size, device| Element::Icon(icon, size, paint.icon(device));
    let above = |symbol, value: Element, device| Element::Column(vec![icon(symbol, SMALL_ICON, device), value], true);
    let mut groups = Vec::new();

    if let Some(network) = &values.network {
        let width = match design {
            Design::Segments | Design::IconRings => 1.8,
            Design::Underline | Design::Glass | Design::ColorTiles => 2.1,
            _ => 2.4,
        };
        let symbol = match look.graph {
            _ if design == Design::Tiles => None,
            Graph::Off => Some(icon(Icon::Net, LARGE_ICON, Device::Network)),
            _ => Some(Element::Graph { width: Some(width), height: GRAPH_HEIGHT, colors: paint.graph() }),
        };
        let rates = lines(network.iter().map(|value| vec![value.clone()]));
        groups.push(Group::new(Device::Network, row(symbol.into_iter().chain(rates))));
    }
    if let Some(disk) = &values.disk {
        let rates = lines(disk.iter().map(|value| vec![value.clone()]));
        groups.push(Group::new(Device::Disk, row([icon(Icon::Disk, LARGE_ICON, Device::Disk)].into_iter().chain(rates))));
    }

    let ring = |share, device, line, inside| Element::Ring { share, color: paint.device(device), line, inside };
    let ring_with_number = |share: Option<f64>, value: &Option<Value>, size, device| {
        value.as_ref().map(|value| ring(share.unwrap_or(0.0), device, 0.21, Inside::Number(value.number.clone(), size)))
    };
    // In some designs, memory and mainboard are two lines of one group. Otherwise memory with temperatures looks like the processors.
    let shares_group = matches!(design, Design::Icons | Design::Glass | Design::ColorTiles);
    let has_lines = !values.memory_temperatures.is_empty() && !(shares_group && values.board.is_some());
    let memory_lines = if has_lines { values.memory_lines() } else { None };
    for (device, symbol, temperatures, text, load, video_memory) in [
        (Device::Cpu, Icon::Cpu, values.cpu_temperature.as_slice(), values.cpu_lines(), &values.cpu, &None),
        (Device::Gpu, Icon::Gpu, values.gpu_temperature.as_slice(), values.gpu_lines(), &values.gpu, &values.video_memory),
        (Device::Memory, Icon::Memory, &values.memory_temperatures, memory_lines, &values.memory, &None),
    ] {
        let Some(text) = text else { continue };
        let shares = Shares::new(device, values, readings);
        let content = match design {
            Design::Segments => {
                let meters: Vec<_> = [shares.load, shares.video_memory].into_iter().flatten().map(Element::Meter).collect();
                let meters = (!meters.is_empty()).then_some(Element::Row(meters, 2.0));
                row([icon(symbol, DEVICE_ICON, device)].into_iter().chain(meters).chain([text]))
            }
            Design::IconRings if shares.load.is_some() => {
                let inside = Inside::Icon(symbol, paint.icon(device));
                row([ring(shares.load.unwrap_or(0.0), device, 0.19, inside), text])
            }
            Design::Rings => {
                let rings =
                    [ring_with_number(shares.load, load, 0.86, device), ring_with_number(shares.video_memory, video_memory, 0.8, device)];
                let last = if temperatures.is_empty() {
                    icon(symbol, LARGE_ICON, device)
                } else {
                    above(symbol, Element::Row(temperatures.iter().cloned().map(Element::Value).collect(), CELL_GAP), device)
                };
                row(rings.into_iter().flatten().chain([last]))
            }
            Design::Tiles => row([icon(symbol, LARGE_ICON, device), text]),
            _ => row([icon(symbol, DEVICE_ICON, device), text]),
        };
        groups.push(Group::new(device, content));
    }

    let memory = values.memory.iter().chain(&values.memory_temperatures).filter(|_| !has_lines).collect();
    let small = [(Device::Memory, Icon::Memory, memory), (Device::Board, Icon::Board, values.board.iter().collect::<Vec<_>>())];
    let small = small.into_iter().filter(|(_, _, shown)| !shown.is_empty());
    let power = values.power.iter().map(|(icon, value)| (Device::Power, *icon, value));
    let last: Vec<_> = power.chain(values.frame_rate.iter().map(|value| (Device::FrameRate, Icon::FrameRate, value))).collect();
    let fans = values.fan_lines(|symbol| icon(symbol, LARGE_ICON, Device::Cooling)).map(|lines| Group::new(Device::Cooling, lines));
    if shares_group {
        let small: Vec<_> = small.collect();
        let size = if small.len() == 1 { LARGE_ICON } else { SMALL_ICON };
        let line = |(device, symbol, shown): &(Device, Icon, Vec<&Value>)| {
            let shown = shown.iter().map(|value| Element::Value((*value).clone())).collect();
            row([icon(*symbol, size, *device), Element::Row(shown, CELL_GAP)])
        };
        if let Some(first) = small.first() {
            let segments = small.iter().map(|small| small.0.segment()).collect();
            groups.push(Group { segments, ..Group::new(first.0, Element::Column(small.iter().map(line).collect(), false)) });
        }
        groups.extend(fans);
        for (device, symbol, value) in last {
            groups.push(Group::new(device, row([icon(symbol, LARGE_ICON, device), Element::Value(value.clone())])));
        }
        return groups;
    }
    // Here, each of them is one value.
    let small = small.flat_map(|(device, icon, shown)| shown.into_iter().map(move |value| (device, icon, value)));
    let last_count = last.len();
    for (device, symbol, value) in small.chain(last) {
        let share = Shares::new(device, values, readings).load;
        let content = match (design, share) {
            (Design::Segments, Some(share)) => row([Element::Meter(share), above(symbol, Element::Value(value.clone()), device)]),
            (Design::IconRings, Some(share)) => {
                row([ring(share, device, 0.19, Inside::Icon(symbol, paint.icon(device))), Element::Value(value.clone())])
            }
            (Design::Rings, Some(share)) => {
                row(ring_with_number(Some(share), &Some(value.clone()), 0.86, device).into_iter().chain([icon(symbol, 1.3, device)]))
            }
            _ => above(symbol, Element::Value(value.clone()), device),
        };
        // Next to a ring the text is as large as in the other groups.
        groups.push(Group { lines: 2, ..Group::new(device, content) });
    }
    let place = groups.len() - last_count;
    fans.into_iter().for_each(|fans| groups.insert(place, fans));
    groups
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::draw::tests::{look, readings};
    use crate::gpu::Gpu;
    use crate::look::{Choice, List};
    use crate::sensors::Sensors;

    fn all(readings: &Readings, look: &Look) -> Vec<Group> {
        groups(readings, look, &Formatter { decimal: ",".into() }, true)
    }

    fn everything(design: Design) -> Look {
        Look { design, ..look(Section::ALL.iter().map(|section| section.0).collect()) }
    }

    /// Numbers with their units, line by line. Numbers in rings have no unit.
    fn texts(element: &Element) -> String {
        match element {
            Element::Value(value) => format!("{}{}", value.number, value.unit),
            Element::Ring { inside: Inside::Number(number, _), .. } => format!("({number})"),
            Element::Row(parts, _) => parts.iter().map(texts).filter(|text| !text.is_empty()).collect::<Vec<_>>().join(" "),
            Element::Column(lines, _) => lines.iter().map(texts).filter(|text| !text.is_empty()).collect::<Vec<_>>().join("|"),
            _ => String::new(),
        }
    }

    fn shown(readings: &Readings, look: &Look) -> Vec<(Device, String)> {
        all(readings, look).iter().map(|group| (group.device, texts(&group.content))).collect()
    }

    fn icons(element: &Element) -> Vec<Icon> {
        match element {
            Element::Icon(icon, ..) | Element::Ring { inside: Inside::Icon(icon, _), .. } => vec![*icon],
            Element::Row(parts, _) | Element::Column(parts, _) => parts.iter().flat_map(icons).collect(),
            _ => Vec::new(),
        }
    }

    #[test]
    fn every_design_shows_every_value_once() {
        use Icon::*;
        let readings = readings(Some(crate::measure::Power::OnBattery(Some(8.4))));
        for (design, _, title) in Design::ALL.iter().filter(|design| design.0 != Design::Text) {
            for graph in [Graph::Off, Graph::Area] {
                let groups = all(&readings, &Look { graph, ..everything(*design) });
                let text = groups.iter().map(|group| texts(&group.content)).collect::<Vec<_>>().join(" ");
                for value in ["62°", "48°", "41°", "43°", "34°", "2.850", "1.180", "8,4W", "144FPS"] {
                    assert_eq!(text.matches(value).count(), 1, "{title}: {value} in {text}");
                }
                for (value, in_ring) in [("12%", "(12)"), ("34%", "(34)"), ("3,0GB", "(3,0)"), ("63%", "(63)")] {
                    let value = if *design == Design::Rings { in_ring } else { value };
                    assert_eq!(text.matches(value).count(), 1, "{title}: {value} in {text}");
                }
                // One icon each. The globe stands in for the graph, except where there are curves.
                let mut expected = vec![Disk, Cpu, Gpu, Memory, Board, Bolt, FrameRate];
                // The fans have small ones in front of their values.
                if *design == Design::IconsAbove {
                    expected.insert(5, Fan);
                }
                if graph == Graph::Off && *design != Design::Tiles {
                    expected.insert(0, Net);
                }
                assert_eq!(groups.iter().flat_map(|group| icons(&group.content)).collect::<Vec<_>>(), expected, "{title}");
            }
        }
    }

    #[test]
    fn a_group_shows_only_what_is_switched_on_and_measured() {
        let mut readings = readings(None);
        let tiles = |sections| Look { design: Design::Tiles, ..look(sections) };
        assert_eq!(shown(&readings, &tiles(vec![Section::CpuTemperature])), [(Device::Cpu, "62°".into())]);
        let gpu = tiles(vec![Section::Gpu, Section::GpuTemperature]);
        assert_eq!(shown(&readings, &gpu), [(Device::Gpu, "34%|48°".into())]);
        assert_eq!(shown(&readings, &everything(Design::Tiles))[3], (Device::Gpu, "34% 48°|3,0GB".into()));
        assert_eq!(shown(&readings, &tiles(vec![Section::VideoMemory])), [(Device::Gpu, "3,0GB".into())]);
        readings.gpus = vec![Gpu::default()];
        assert_eq!(shown(&readings, &gpu), [(Device::Gpu, "–%|–°".into())]);
        readings.sensors = None;
        for (design, _, title) in Design::ALL.iter().filter(|design| design.0 != Design::Text) {
            // Never an empty display.
            let look = Look { design: *design, ..look(vec![Section::CpuTemperature]) };
            assert_eq!(shown(&readings, &look)[0].0, Device::Network, "{title}");
        }
    }

    #[test]
    fn the_chosen_fans_fill_two_lines() {
        let mut readings = readings(None);
        let shown = |readings: &Readings, chosen: &[usize]| {
            let fans = List(chosen.iter().map(|index| format!("/fan/{index}")).collect());
            shown(readings, &Look { design: Design::Tiles, fans, ..look(vec![Section::Fans]) })
        };
        let of = |text: &str| vec![(Device::Cooling, text.to_string())];
        // Without a choice, those of the CPU. One that is not there does not count.
        assert_eq!(shown(&readings, &[]), of("2.850U/min|1.180U/min"));
        assert_eq!(shown(&readings, &[9]), of("2.850U/min|1.180U/min"));
        assert_eq!(shown(&readings, &[2]), of("steht"));
        assert_eq!(shown(&readings, &[5, 3, 0]), of("2.850U/min|820U/min 640U/min"));
        readings.fans.truncate(1);
        readings.fans[0].speed = None;
        assert_eq!(shown(&readings, &[]), of("–U/min"));
        readings.fans.clear();
        assert_eq!(shown(&readings, &[0])[0].0, Device::Network, "never an empty display");
    }

    #[test]
    fn the_frame_rate_has_a_place_of_its_own() {
        let mut readings = readings(None);
        for (rate, expected) in [(Some(143.7), "144FPS"), (None, "–FPS")] {
            readings.frame_rate = rate;
            for (design, _, title) in Design::ALL.iter().filter(|design| design.0 != Design::Text) {
                let look = Look { design: *design, ..look(vec![Section::BoardTemperature, Section::FrameRate]) };
                assert_eq!(shown(&readings, &look), [(Device::Board, "34°".into()), (Device::FrameRate, expected.into())], "{title}");
            }
        }
    }

    #[test]
    fn memory_and_mainboard_can_share_a_place() {
        let readings = readings(None);
        let sections = vec![Section::Memory, Section::BoardTemperature];
        let shared = Look { design: Design::ColorTiles, ..look(sections.clone()) };
        assert_eq!(shown(&readings, &shared), [(Device::Memory, "63%|34°".into())]);
        let alone = Look { design: Design::ColorTiles, ..look(vec![Section::BoardTemperature]) };
        assert_eq!(all(&readings, &alone)[0].tint, all(&readings, &shared)[0].tint);
        let apart = Look { design: Design::Underline, ..look(sections) };
        assert_eq!(shown(&readings, &apart), [(Device::Memory, "63%".into()), (Device::Board, "34°".into())]);
    }

    #[test]
    fn every_memory_module_has_its_temperature() {
        let mut readings = readings(None);
        let both = [Section::Memory, Section::MemoryTemperature];
        for (modules, with_load, alone) in [
            (&[Some(41.0)][..], "63%|41°", "41°"),
            (&[Some(41.0), Some(42.0)], "63%|41° 42°", "41°|42°"),
            (&[Some(41.0), None, Some(43.0), Some(44.0)], "63%|41° –° 43° 44°", "41° –°|43° 44°"),
        ] {
            readings.sensors = Some(Sensors { memory: modules.to_vec(), ..Default::default() });
            for (design, _, title) in Design::ALL.iter().filter(|design| design.0 != Design::Text) {
                let shown = |sections: &[Section]| shown(&readings, &Look { design: *design, ..look(sections.to_vec()) });
                let one_line = |text: &str| text.replace('|', " ");
                let (with_load, alone) = match design {
                    Design::IconsAbove => (one_line(with_load), one_line(alone)),
                    Design::Rings => (one_line(with_load).replace("63%", "(63)"), one_line(alone)),
                    _ => (with_load.into(), alone.into()),
                };
                assert_eq!(shown(&both), [(Device::Memory, with_load)], "{title}");
                assert_eq!(shown(&both[1..]), [(Device::Memory, alone)], "{title}");
            }
        }
        // Without modules there is nothing to show.
        readings.sensors = Some(Sensors::default());
        let tiles = Look { design: Design::Tiles, ..look(both.to_vec()) };
        assert_eq!(shown(&readings, &tiles), [(Device::Memory, "63%".into())]);
    }

    #[test]
    fn some_designs_shorten_the_units_of_rates() {
        let readings = readings(None);
        let units = |design| {
            let look = Look { design, layout: Layout::Combined, ..look(vec![Section::Network]) };
            shown(&readings, &look)[0].1.trim_start_matches(|c: char| !c.is_alphabetic()).to_string()
        };
        assert_eq!(units(Design::Tiles), "Mbit/s");
        assert_eq!(units(Design::IconRings), "Mbit");
        assert_eq!(units(Design::IconsAbove), "M");
    }

    #[test]
    fn every_design_follows_the_bandwidth_unit_and_disks_stay_in_bytes() {
        let mut readings = readings(None);
        readings.history = RateHistory::new(1.0);
        readings.history.push(Rate { download: 1_250_000.0, upload: 4_250.0 });
        for (design, _, title) in Design::ALL.iter().filter(|design| design.0 != Design::Text) {
            let shown = |bandwidth| {
                let look = Look { design: *design, bandwidth, ..look(vec![Section::Network, Section::Disk]) };
                shown(&readings, &look).into_iter().map(|group| group.1.replace('|', " ")).collect::<Vec<_>>()
            };
            let automatic = shown(BandwidthUnit::Automatic);
            for (unit, upload, download, symbol) in [
                (BandwidthUnit::AutomaticBytes, "4", "1,2", ["kB/s", "MB/s"]),
                (BandwidthUnit::Kilobits, "34", "10000", ["kbit/s"; 2]),
                (BandwidthUnit::Megabits, "0,03", "10,0", ["Mbit/s"; 2]),
                (BandwidthUnit::Gigabits, "0,00", "0,01", ["Gbit/s"; 2]),
                (BandwidthUnit::Kilobytes, "4", "1250", ["kB/s"; 2]),
                (BandwidthUnit::Megabytes, "0,00", "1,25", ["MB/s"; 2]),
                (BandwidthUnit::Gigabytes, "0,00", "0,00", ["GB/s"; 2]),
            ] {
                let [up, down] = symbol.map(|symbol| match design {
                    Design::IconsAbove => &symbol[..1],
                    Design::IconRings | Design::Glass => symbol.trim_end_matches("/s"),
                    _ => symbol,
                });
                let texts = shown(unit);
                assert_eq!(texts[0], format!("{upload}{up} {download}{down}"), "{title}, {unit:?}");
                assert_eq!(texts[1], automatic[1], "{title}, {unit:?}");
            }
        }
    }

    #[test]
    fn high_temperatures_stand_out_in_both_units() {
        for temperature in [TemperatureUnit::Celsius, TemperatureUnit::Fahrenheit] {
            for (celsius, heat) in [(79.4, Heat::Normal), (79.5, Heat::Warm), (89.4, Heat::Warm), (89.5, Heat::Hot)] {
                let mut readings = readings(None);
                readings.sensors = Some(Sensors { cpu: Some(celsius), ..Default::default() });
                let look = Look { temperature, ..look(vec![Section::CpuTemperature]) };
                let values = Values::new(&readings, &look, &Formatter { decimal: ",".into() }, Units::Full);
                assert_eq!(values.cpu_temperature.unwrap().heat, heat, "{celsius}");
            }
        }
    }

    #[test]
    fn curves_stay_flat_while_idle_and_never_leave_the_tile() {
        let look = Look { design: Design::Tiles, ..look(vec![Section::Network]) };
        let curve = |readings: &Readings| all(readings, &look).remove(0).curve;
        assert_eq!(curve(&readings(None)).iter().copied().fold(0.0, f64::max), 1.0);
        let mut idle = readings(None);
        idle.history = RateHistory::new(1.0);
        idle.history.push(Rate { download: 125.0, upload: 0.0 });
        assert_eq!(curve(&idle), [0.01]);
    }

    #[test]
    fn only_a_busy_processor_turns_its_bar_red() {
        let mut readings = readings(None);
        let colors = |readings: &Readings| -> Vec<_> {
            all(readings, &everything(Design::Underline)).iter().flat_map(|group| group.bars.clone()).map(|bar| bar.1).collect()
        };
        let normal = colors(&readings);
        assert_eq!(normal.len(), 4);
        readings.cpu = Some(0.9);
        readings.memory = Some(crate::measure::Memory { used: 99, total: 100 });
        let busy = colors(&readings);
        assert_eq!((busy[0], &busy[1..]), (Heat::Hot.color(true), &normal[1..]));
    }
}
