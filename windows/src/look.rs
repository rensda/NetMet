//! What the display looks like. Every choice is stored in the registry and shown as a submenu.

use crate::icons::IconSet;
use crate::measure::{BandwidthUnit, TemperatureUnit};
use crate::segments::Order;
use windows_registry::CURRENT_USER;

pub const SETTINGS: &str = r"Software\NetMet";
const HIDDEN_SECTIONS: &str = "hiddenSections";
const SHOWN_SECTIONS: &str = "shownSections";
const SHOWN_FANS: &str = "shownFans";

/// One of a fixed set of choices. The first one is the default.
pub trait Choice: Copy + PartialEq + 'static {
    const KEY: &'static str;
    /// Every choice with the name it is stored under and its title.
    const ALL: &'static [(Self, &'static str, &'static str)];

    fn load() -> Self {
        let stored = CURRENT_USER.open(SETTINGS).and_then(|key| key.get_string(Self::KEY)).unwrap_or_default();
        Self::ALL.iter().find(|choice| choice.1 == stored).unwrap_or(&Self::ALL[0]).0
    }

    fn save(self) {
        if let Some(choice) = Self::ALL.iter().find(|choice| choice.0 == self) {
            // If the registry refuses, the choice still holds until NetMet quits.
            let _ = CURRENT_USER.create(SETTINGS).and_then(|key| key.set_string(Self::KEY, choice.1));
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Design {
    Tiles,
    Icons,
    Underline,
    Segments,
    IconRings,
    IconsAbove,
    Glass,
    ColorTiles,
    Rings,
    /// Columns of text, with an optional graph.
    Text,
}

impl Choice for Design {
    const KEY: &'static str = "design";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[
        (Self::Tiles, "tiles", "Verlaufskurven"),
        (Self::Icons, "icons", "Ein Icon pro Gerät"),
        (Self::Underline, "underline", "Unterlinie"),
        (Self::Segments, "segments", "Segmentanzeige"),
        (Self::IconRings, "iconRings", "Icon im Ring"),
        (Self::IconsAbove, "iconsAbove", "Icon oben"),
        (Self::Glass, "glass", "Glasleiste"),
        (Self::ColorTiles, "colorTiles", "Farbige Felder"),
        (Self::Rings, "rings", "Ringe mit Zahl"),
        (Self::Text, "text", "Nur Text"),
    ];
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Layout {
    Separate,
    Combined,
}

impl Choice for Layout {
    const KEY: &'static str = "layout";
    const ALL: &'static [(Self, &'static str, &'static str)] =
        &[(Self::Separate, "separate", "Upload und Download getrennt"), (Self::Combined, "combined", "Zusammen als Summe")];
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Graph {
    Off,
    Area,
    Line,
    Bars,
    Mirrored,
}

impl Choice for Graph {
    const KEY: &'static str = "graphStyle";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[
        (Self::Off, "off", "Aus (nur Zahlen)"),
        (Self::Area, "area", "Fläche"),
        (Self::Line, "line", "Linien"),
        (Self::Bars, "bars", "Balken"),
        (Self::Mirrored, "mirrored", "Gespiegelt"),
    ];
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Colors {
    Automatic,
    Blue,
    Green,
    Orange,
    Pink,
    Purple,
    BlueOrange,
    GreenPurple,
    TealPink,
    RedBlue,
    IndigoGreen,
    OrangePurple,
}

impl Choice for Colors {
    const KEY: &'static str = "colorScheme";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[
        (Self::Automatic, "automatic", "Automatisch (wie die Taskleiste)"),
        (Self::Blue, "blue", "Blau"),
        (Self::Green, "green", "Grün"),
        (Self::Orange, "orange", "Orange"),
        (Self::Pink, "pink", "Pink"),
        (Self::Purple, "purple", "Lila"),
        (Self::BlueOrange, "blueOrange", "Blau und Orange"),
        (Self::GreenPurple, "greenPurple", "Grün und Lila"),
        (Self::TealPink, "tealPink", "Türkis und Pink"),
        (Self::RedBlue, "redBlue", "Rot und Blau"),
        (Self::IndigoGreen, "indigoGreen", "Indigo und Grün"),
        (Self::OrangePurple, "orangePurple", "Orange und Lila"),
    ];
}

impl Colors {
    /// As 0xRRGGBB: first for downloads and every lower line, then for uploads and every upper line.
    pub fn pair(self, dark: bool) -> (u32, u32) {
        let pick = |on_light, on_dark| if dark { on_dark } else { on_light };
        let blue = pick(0x0067C0, 0x4CC2FF);
        let green = pick(0x0F7B0F, 0x4CD964);
        let orange = pick(0xC74E00, 0xFF9F2E);
        let pink = pick(0xD0005F, 0xFF5C93);
        let purple = pick(0x8A2BC2, 0xCF7DFF);
        let teal = pick(0x007D8A, 0x3FD9E0);
        let red = pick(0xC42B1C, 0xFF6B60);
        let indigo = pick(0x4F4BD9, 0x9A97FF);
        match self {
            Self::Automatic => (pick(0x1A1A1A, 0xFFFFFF), pick(0x1A1A1A, 0xFFFFFF)),
            Self::Blue => (blue, blue),
            Self::Green => (green, green),
            Self::Orange => (orange, orange),
            Self::Pink => (pink, pink),
            Self::Purple => (purple, purple),
            Self::BlueOrange => (blue, orange),
            Self::GreenPurple => (green, purple),
            Self::TealPink => (teal, pink),
            Self::RedBlue => (red, blue),
            Self::IndigoGreen => (indigo, green),
            Self::OrangePurple => (orange, purple),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Font {
    System,
    Din,
    Monospaced,
    Serif,
    Calibri,
    Verdana,
    Trebuchet,
    Typewriter,
}

impl Choice for Font {
    const KEY: &'static str = "fontStyle";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[
        (Self::System, "system", "Standard"),
        (Self::Din, "din", "Bahnschrift (DIN)"),
        (Self::Monospaced, "monospaced", "Feste Breite"),
        (Self::Serif, "serif", "Serifen"),
        (Self::Calibri, "calibri", "Calibri"),
        (Self::Verdana, "verdana", "Verdana"),
        (Self::Trebuchet, "trebuchet", "Trebuchet MS"),
        (Self::Typewriter, "typewriter", "Schreibmaschine"),
    ];
}

impl Font {
    /// Fonts that come with Windows 11.
    pub fn family(self) -> &'static str {
        match self {
            Self::System => "Segoe UI Variable Text",
            Self::Din => "Bahnschrift",
            Self::Monospaced => "Consolas",
            Self::Serif => "Cambria",
            Self::Calibri => "Calibri",
            Self::Verdana => "Verdana",
            Self::Trebuchet => "Trebuchet MS",
            Self::Typewriter => "Courier New",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Size {
    Standard,
    Small,
    Large,
    Largest,
}

impl Choice for Size {
    const KEY: &'static str = "fontSize";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[
        (Self::Standard, "standard", "Standard"),
        (Self::Small, "small", "Klein"),
        (Self::Large, "large", "Groß"),
        (Self::Largest, "largest", "Sehr groß"),
    ];
}

impl Size {
    /// In units of 1/96 inch: first for two lines on top of each other, then for a single line.
    pub fn units(self) -> (f32, f32) {
        match self {
            Self::Small => (10.5, 13.0),
            Self::Standard => (12.0, 15.0),
            Self::Large => (14.0, 18.0),
            Self::Largest => (16.0, 21.0),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Weight {
    Standard,
    Light,
    Semibold,
    Bold,
}

impl Choice for Weight {
    const KEY: &'static str = "fontWeight";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[
        (Self::Standard, "standard", "Standard"),
        (Self::Light, "light", "Leicht"),
        (Self::Semibold, "semibold", "Halbfett"),
        (Self::Bold, "bold", "Fett"),
    ];
}

impl Weight {
    /// On the scale from 1 to 999 that fonts use.
    pub fn value(self) -> i32 {
        match self {
            Self::Light => 300,
            Self::Standard => 400,
            Self::Semibold => 600,
            Self::Bold => 700,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Refresh {
    One,
    Half,
    Two,
    Five,
    Ten,
}

impl Choice for Refresh {
    const KEY: &'static str = "refreshInterval";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[
        (Self::One, "1", "Jede Sekunde"),
        (Self::Half, "0.5", "Zweimal pro Sekunde"),
        (Self::Two, "2", "Alle 2 Sekunden"),
        (Self::Five, "5", "Alle 5 Sekunden"),
        (Self::Ten, "10", "Alle 10 Sekunden"),
    ];
}

impl Refresh {
    pub fn seconds(self) -> f64 {
        match self {
            Self::Half => 0.5,
            Self::One => 1.0,
            Self::Two => 2.0,
            Self::Five => 5.0,
            Self::Ten => 10.0,
        }
    }
}

/// How far the curves of the panel look back.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum TimeRange {
    One,
    Five,
    Fifteen,
    Thirty,
    Sixty,
    Day,
    Week,
}

impl Choice for TimeRange {
    const KEY: &'static str = "timeRange";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[
        (Self::One, "1", "1 Minute"),
        (Self::Five, "5", "5 Minuten"),
        (Self::Fifteen, "15", "15 Minuten"),
        (Self::Thirty, "30", "30 Minuten"),
        (Self::Sixty, "60", "60 Minuten"),
        (Self::Day, "1440", "24 Stunden"),
        (Self::Week, "10080", "7 Tage"),
    ];
}

impl TimeRange {
    pub fn minutes(self) -> u32 {
        match self {
            Self::One => 1,
            Self::Five => 5,
            Self::Fifteen => 15,
            Self::Thirty => 30,
            Self::Sixty => 60,
            Self::Day => 24 * 60,
            Self::Week => 7 * 24 * 60,
        }
    }

    pub fn seconds(self) -> f64 {
        f64::from(self.minutes()) * 60.0
    }
}

/// What the chart of the CPU shows.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum CpuView {
    Total,
    Cores,
}

impl Choice for CpuView {
    const KEY: &'static str = "cpuView";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[(Self::Total, "total", "Gesamt"), (Self::Cores, "cores", "Kerne")];
}

/// Which temperature the chart of the CPU shows, if the processor has two.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum CpuHeat {
    Cpu,
    Package,
}

impl Choice for CpuHeat {
    const KEY: &'static str = "cpuHeat";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[(Self::Cpu, "cpu", "CPU"), (Self::Package, "package", "CPU Package")];
}

/// What the chart of the network shows.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum NetworkView {
    Bandwidth,
    Quality,
}

impl Choice for NetworkView {
    const KEY: &'static str = "networkView";
    const ALL: &'static [(Self, &'static str, &'static str)] =
        &[(Self::Bandwidth, "bandwidth", "Bandbreite"), (Self::Quality, "quality", "Qualität")];
}

/// What the chart of the drives shows.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum DiskView {
    Traffic,
    Health,
}

impl Choice for DiskView {
    const KEY: &'static str = "diskView";
    const ALL: &'static [(Self, &'static str, &'static str)] =
        &[(Self::Traffic, "traffic", "Durchsatz"), (Self::Health, "health", "Zustand")];
}

impl Choice for BandwidthUnit {
    const KEY: &'static str = "bandwidthUnit";
    const ALL: &'static [(Self, &'static str, &'static str)] = &[
        (Self::Automatic, "automatic", "Automatisch in Bit (kbit/s bis Gbit/s)"),
        (Self::AutomaticBytes, "automaticBytes", "Automatisch in Byte (kB/s bis GB/s)"),
        (Self::Kilobits, "kilobits", "Kilobit pro Sekunde (kbit/s)"),
        (Self::Megabits, "megabits", "Megabit pro Sekunde (Mbit/s)"),
        (Self::Gigabits, "gigabits", "Gigabit pro Sekunde (Gbit/s)"),
        (Self::Kilobytes, "kilobytes", "Kilobyte pro Sekunde (kB/s)"),
        (Self::Megabytes, "megabytes", "Megabyte pro Sekunde (MB/s)"),
        (Self::Gigabytes, "gigabytes", "Gigabyte pro Sekunde (GB/s)"),
    ];
}

impl Choice for TemperatureUnit {
    const KEY: &'static str = "temperatureUnit";
    const ALL: &'static [(Self, &'static str, &'static str)] =
        &[(Self::Celsius, "celsius", "Celsius (°C)"), (Self::Fahrenheit, "fahrenheit", "Fahrenheit (°F)")];
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum VideoMemoryUnit {
    Gigabytes,
    Percent,
}

impl Choice for VideoMemoryUnit {
    const KEY: &'static str = "videoMemoryUnit";
    const ALL: &'static [(Self, &'static str, &'static str)] =
        &[(Self::Gigabytes, "gigabytes", "GB"), (Self::Percent, "percent", "Prozent")];
}

/// What the taskbar and the overlay show.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Section {
    Network,
    Disk,
    Cpu,
    Memory,
    Gpu,
    VideoMemory,
    CpuTemperature,
    PackageTemperature,
    GpuTemperature,
    MemoryTemperature,
    Fans,
    Power,
    FrameRate,
}

impl Section {
    pub const ALL: [(Self, &'static str, &'static str); 13] = [
        (Self::Network, "network", "Bandbreite"),
        (Self::Disk, "disk", "Festplatte"),
        (Self::Cpu, "cpu", "CPU"),
        (Self::Memory, "memory", "RAM"),
        (Self::Gpu, "gpu", "GPU"),
        (Self::VideoMemory, "videoMemory", "VRAM"),
        (Self::CpuTemperature, "cpuTemperature", "CPU-Temperatur"),
        (Self::PackageTemperature, "packageTemperature", "CPU-Package-Temperatur"),
        (Self::GpuTemperature, "gpuTemperature", "GPU-Temperatur"),
        (Self::MemoryTemperature, "memoryTemperature", "RAM-Temperatur"),
        (Self::Fans, "fans", "Lüfter"),
        (Self::Power, "power", "Strom in Watt"),
        (Self::FrameRate, "frameRate", "FPS"),
    ];

    /// The others came later. They start switched off, so that an update does not suddenly fill the taskbar.
    fn is_on_by_default(self) -> bool {
        matches!(self, Self::Network | Self::Cpu | Self::Memory | Self::Power)
    }

    /// Whether the taskbar leaves it out. A program that fills the screen covers it, and only there the frame rate matters.
    pub fn is_for_overlay_only(self) -> bool {
        self == Self::FrameRate
    }
}

#[derive(Clone, Debug)]
pub struct Look {
    pub design: Design,
    pub icon_set: IconSet,
    pub layout: Layout,
    pub bandwidth: BandwidthUnit,
    pub graph: Graph,
    pub colors: Colors,
    pub font: Font,
    pub size: Size,
    /// As chosen. Not every font has every weight, see `Artist::weight`.
    pub weight: Weight,
    pub temperature: TemperatureUnit,
    pub video_memory: VideoMemoryUnit,
    pub sections: Vec<Section>,
    /// The chosen fans, see `Readings::shown_fans`.
    pub fans: List,
    pub order: Order,
}

impl Look {
    pub fn load() -> Self {
        // Only what differs from the default is stored.
        let (hidden, shown) = (List::load(HIDDEN_SECTIONS), List::load(SHOWN_SECTIONS));
        let is_on = |section: Section, name| if section.is_on_by_default() { !hidden.contains(name) } else { shown.contains(name) };
        let in_taskbar = Section::ALL.iter().filter(|section| !section.0.is_for_overlay_only());
        let mut sections: Vec<_> = in_taskbar.filter(|section| is_on(section.0, section.1)).map(|section| section.0).collect();
        if sections.is_empty() {
            sections.push(Section::Network);
        }
        Self {
            design: Design::load(),
            icon_set: IconSet::load(),
            layout: Layout::load(),
            bandwidth: BandwidthUnit::load(),
            graph: Graph::load(),
            colors: Colors::load(),
            font: Font::load(),
            size: Size::load(),
            weight: Weight::load(),
            temperature: TemperatureUnit::load(),
            video_memory: VideoMemoryUnit::load(),
            sections,
            fans: List::load(SHOWN_FANS),
            order: Order::load(),
        }
    }

    pub fn shows(&self, section: Section) -> bool {
        self.sections.contains(&section)
    }

    /// What is visible after this section was switched, None if nothing is left. `present` are the sections this device can show.
    pub fn sections_with(&self, section: Section, present: &[Section]) -> Option<Vec<Section>> {
        let mut sections: Vec<_> = Section::ALL.iter().map(|section| section.0).collect();
        sections.retain(|other| self.shows(*other) != (*other == section));
        sections.iter().any(|section| present.contains(section)).then_some(sections)
    }

    /// Hides or shows a section. At least one stays on, or there would be nothing left to click.
    pub fn toggle(&mut self, section: Section, present: &[Section]) {
        let Some(sections) = self.sections_with(section, present) else { return };
        self.sections = sections;
        for (name, by_default) in [(HIDDEN_SECTIONS, true), (SHOWN_SECTIONS, false)] {
            let changed =
                Section::ALL.iter().filter(|section| section.0.is_on_by_default() == by_default && self.shows(section.0) != by_default);
            List(changed.map(|section| section.1.to_string()).collect()).save(name);
        }
    }
}

impl Look {
    /// Hides or shows a fan. `shown` are those that the taskbar shows now, `all` those of this device. With the last one, the
    /// section goes as well.
    pub fn toggle_fan(&mut self, id: &str, shown: &[String], all: &[String], present: &[Section]) {
        let fans = self.fans_with(id, shown, all);
        if let Some(fans) = &fans {
            self.fans = fans.clone();
            self.fans.save(SHOWN_FANS);
        }
        if self.shows(Section::Fans) != fans.is_some() {
            self.toggle(Section::Fans, present);
        }
    }

    /// The chosen fans after this one was switched, None if none of this device is left.
    fn fans_with(&self, id: &str, shown: &[String], all: &[String]) -> Option<List> {
        let mut chosen = shown.to_vec();
        if chosen.iter().any(|other| other == id) {
            chosen.retain(|other| other != id);
        } else {
            chosen.push(id.into());
        }
        // Those that are not there at the moment come back as they were.
        let absent = self.fans.0.iter().filter(|other| !all.contains(other)).cloned();
        (!chosen.is_empty()).then(|| List(chosen.into_iter().chain(absent).collect()))
    }
}

/// A stored list. For adapters and disks it holds what the user unchecked, so that a newly connected one counts by default.
#[derive(Clone, Debug, Default)]
pub struct List(pub Vec<String>);

impl List {
    pub fn load(name: &str) -> Self {
        Self(CURRENT_USER.open(SETTINGS).and_then(|key| key.get_multi_string(name)).unwrap_or_default())
    }

    pub fn save(&self, name: &str) {
        let _ = CURRENT_USER.create(SETTINGS).and_then(|key| {
            if self.0.is_empty() {
                // An empty list cannot be stored.
                key.remove_value(name)
            } else {
                key.set_multi_string(name, &self.0.iter().map(String::as_str).collect::<Vec<_>>())
            }
        });
    }

    pub fn contains(&self, id: &str) -> bool {
        self.0.iter().any(|other| other == id)
    }

    pub fn toggle(&mut self, id: &str, name: &str) {
        if self.contains(id) {
            self.0.retain(|other| other != id);
        } else {
            self.0.push(id.to_string());
        }
        self.save(name);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fans_are_chosen_one_by_one() {
        let ids = |ids: &[&str]| ids.iter().map(|id| id.to_string()).collect::<Vec<_>>();
        let all = ids(&["pump", "cpu", "case"]);
        let mut look = crate::draw::tests::look(vec![Section::Fans]);
        look.fans = List(ids(&["case", "gone"]));
        // This must not store anything, or NetMet on this device would change.
        let after = |id: &str, shown: &[&str]| look.fans_with(id, &ids(shown), &all).map(|fans| fans.0);
        assert_eq!(after("case", &[]), Some(ids(&["case", "gone"])));
        assert_eq!(after("cpu", &["case"]), Some(ids(&["case", "cpu", "gone"])));
        assert_eq!(after("case", &["case", "cpu"]), Some(ids(&["cpu", "gone"])));
        assert_eq!(after("case", &["case"]), None, "the last one takes the section with it");
    }

    #[test]
    fn the_last_visible_section_stays_on() {
        let mut look = Look {
            design: Design::Tiles,
            icon_set: IconSet::Ssd,
            layout: Layout::Separate,
            bandwidth: BandwidthUnit::Automatic,
            graph: Graph::Off,
            colors: Colors::Automatic,
            font: Font::System,
            size: Size::Standard,
            weight: Weight::Standard,
            temperature: TemperatureUnit::Celsius,
            video_memory: VideoMemoryUnit::Gigabytes,
            sections: vec![Section::Network, Section::Power],
            fans: List::default(),
            order: Order::default(),
        };
        // Without a battery, power is on but not shown.
        look.toggle(Section::Network, &[Section::Network, Section::Cpu, Section::Memory]);
        assert!(look.shows(Section::Network));
        let present = [Section::Network, Section::Cpu];
        assert_eq!(look.sections_with(Section::Network, &present), None);
        assert_eq!(look.sections_with(Section::Cpu, &present), Some(vec![Section::Network, Section::Cpu, Section::Power]));
    }
}
