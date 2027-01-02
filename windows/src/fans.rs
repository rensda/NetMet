//! Every fan and pump that reports its speed: those at the mainboard come from the sensor service, those of the graphics cards
//! from their drivers. Here they get names that say where they are, and the user can give them others.

use crate::gpu::{self, Gpu};
use crate::icons::Icon;
use crate::language::{fill, is_english, tr};
use crate::look::List;
use crate::sensors::Sensors;
use windows_registry::LOCAL_MACHINE;

const NAMES: &str = "fanNames";
const HIDDEN: &str = "hiddenFans";
const GPU_FANS: &str = "gpuFans";
pub const LONGEST_NAME: usize = 24;

/// What it cools, in the order in which they are shown.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Kind {
    Pump,
    Cpu,
    Gpu,
    Case,
}

/// A fan as the service reports it.
#[derive(Clone, Debug, PartialEq)]
pub struct Reported {
    /// Stays the same after a restart.
    pub id: String,
    /// As LibreHardwareMonitor calls it, for example "CPU Fan #2".
    pub name: String,
    /// Revolutions per minute.
    pub speed: Option<f64>,
}

impl Reported {
    /// From a text of the service: identifier, name and speed, separated by tabs.
    pub fn parse(text: &str) -> Option<Self> {
        let mut parts = text.split('\t');
        let (id, name, speed) = (parts.next()?, parts.next()?, parts.next()?);
        Some(Self { id: id.into(), name: name.into(), speed: speed.parse().ok() })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Fan {
    pub id: String,
    pub kind: Kind,
    pub name: String,
    /// The name without the choice of the user.
    pub standard: String,
    /// Revolutions per minute. None while there is no reading.
    pub speed: Option<f64>,
    /// Where its speed stands in every `history::Sample`.
    pub place: usize,
}

impl Fan {
    pub fn icon(&self) -> Icon {
        if self.kind == Kind::Pump { Icon::Pump } else { Icon::Fan }
    }
}

/// Mainboards whose connectors LibreHardwareMonitor 0.9.6 only numbers, with the names that its next version, 0.9.7, has for
/// them. They are in the order of the numbers.
const BOARDS: [(&str, [&str; 7]); 9] = {
    const STRIX: [&str; 7] =
        ["Chassis Fan #1", "CPU Fan", "Chassis Fan #2", "Chassis Fan #3", "Chassis Fan #4", "Chassis Fan #5", "AIO Pump"];
    const HERO: [&str; 7] = ["Chassis Fan #1", "CPU Fan", "Chassis Fan #2", "Chassis Fan #3", "Chassis Fan #4", "Water Pump", "AIO Pump"];
    [
        ("ROG STRIX X670E-A GAMING WIFI", STRIX),
        ("ROG STRIX X670E-E GAMING WIFI", STRIX),
        ("ROG STRIX X670E-F GAMING WIFI", STRIX),
        ("ProArt X670E-CREATOR WIFI", STRIX),
        ("ProArt X870E-CREATOR WIFI", STRIX),
        ("ROG CROSSHAIR X670E HERO", HERO),
        ("ROG CROSSHAIR X670E GENE", HERO),
        ("ROG MAXIMUS Z790 HERO", HERO),
        (
            "ROG STRIX B550-F GAMING (WI-FI)",
            ["Chassis Fan #1", "CPU Fan", "Chassis Fan #2", "Chassis Fan #3", "Fan #5", "AIO Pump", "CPU Optional Fan"],
        ),
    ]
};

/// The names of the connectors of this mainboard, if they are known.
fn connectors(board: &str) -> &'static [&'static str] {
    BOARDS.iter().find(|(name, _)| name.eq_ignore_ascii_case(board.trim())).map_or(&[], |(_, names)| names)
}

/// Windows notes the name of the mainboard at every start.
fn board() -> String {
    let key = LOCAL_MACHINE.open(r"HARDWARE\DESCRIPTION\System\BIOS");
    key.and_then(|key| key.get_string("BaseBoardProduct")).unwrap_or_default()
}

/// The one that stands for all of them where there is room for only one: that of the CPU.
pub fn main(fans: &[Fan]) -> Option<&Fan> {
    let of = |kind| fans.iter().find(|fan| fan.kind == kind);
    of(Kind::Cpu).or_else(|| of(Kind::Pump)).or(fans.first())
}

/// What a name says about its fan.
fn kind(name: &str) -> Option<Kind> {
    let name = name.to_lowercase();
    if name.contains("pump") {
        Some(Kind::Pump)
    } else if name.contains("cpu") {
        Some(Kind::Cpu)
    } else {
        None
    }
}

/// Kind and name of a fan at the mainboard. Many connectors are for both, such as "System Fan #5 / Pump". Nobody knows what is
/// connected to them, so they count as fans until the user gives them another name.
fn describe(name: &str) -> (Kind, String) {
    if let Some((first, _)) = name.split_once(" / ") {
        let (kind, first) = describe(first);
        return (kind, fill("{} / Pumpe", &[&first]));
    }
    let text = name.to_lowercase();
    let number: String = text.chars().rev().take_while(char::is_ascii_digit).collect::<Vec<_>>().into_iter().rev().collect();
    let numbered = |title: &str| if number.is_empty() { tr(title).to_string() } else { format!("{} {number}", tr(title)) };
    let is_one_of = |words: &[&str]| words.iter().any(|word| text.contains(word));
    if text.contains("pump") {
        let title = if text.contains("aio") { "AIO-Pumpe" } else { "Pumpe" };
        (Kind::Pump, if number == "1" { tr(title).into() } else { numbered(title) })
    } else if text.contains("cpu") {
        let is_second = text.contains("opt");
        (
            Kind::Cpu,
            if is_second {
                format!("{} 2", tr("CPU-Lüfter"))
            } else if number == "1" {
                tr("CPU-Lüfter").into()
            } else {
                numbered("CPU-Lüfter")
            },
        )
    } else if is_one_of(&["chassis", "system", "case"]) {
        (Kind::Case, numbered("Gehäuse"))
    } else if is_one_of(&["chipset", "pch"]) {
        (Kind::Case, tr("Chipsatz").into())
    } else if is_one_of(&["vrm", "mos"]) {
        (Kind::Case, numbered("VRM-Lüfter"))
    } else if text.starts_with("fan") {
        (Kind::Case, if number.is_empty() { one_fan().into() } else { fill("Lüfter {}", &[&number]) })
    } else {
        (Kind::Case, name.into())
    }
}

/// The German word is the same for all of them, so the table has only that one.
pub fn one_fan() -> &'static str {
    if is_english() { "Fan" } else { "Lüfter" }
}

/// This name, or with another number if it is taken.
fn unique(name: String, taken: &[Fan]) -> String {
    let is_free = |name: &str| taken.iter().all(|fan| fan.standard != name);
    if is_free(&name) {
        return name;
    }
    let plain = name.trim_end_matches(|sign: char| sign.is_ascii_digit()).trim_end();
    (2..).map(|number| format!("{plain} {number}")).find(|name| is_free(name)).unwrap_or_default()
}

/// Remembers the fans and their names.
#[derive(Default)]
pub struct Fans {
    /// Identifiers in the order in which they came. None is ever removed, so that the history stays right.
    known: Vec<String>,
    /// Identifier and name, separated by a tab.
    names: List,
    /// Identifiers of those that the user does not want to see anywhere.
    hidden: List,
    /// Graphics cards whose fan has turned at some time. One without a fan reports 0, like a fan that stands still.
    gpus: List,
    /// What the connectors of the mainboard are called, if the service only numbers them.
    connectors: &'static [&'static str],
}

impl Fans {
    pub fn load() -> Self {
        Self {
            known: Vec::new(),
            names: List::load(NAMES),
            hidden: List::load(HIDDEN),
            gpus: List::load(GPU_FANS),
            connectors: connectors(&board()),
        }
    }

    pub fn hides(&self, id: &str) -> bool {
        self.hidden.contains(id)
    }

    /// Their identifiers, each at its `place`.
    pub fn known(&self) -> &[String] {
        &self.known
    }

    /// Takes the identifiers of a stored history. They must begin with those that are known already.
    pub fn know(&mut self, ids: Vec<String>) {
        self.known = ids;
    }

    /// Hides a fan or brings it back.
    pub fn toggle_hidden(&mut self, id: &str) {
        self.hidden.toggle(id, HIDDEN);
    }

    /// All of them, also those that are hidden.
    pub fn read(&mut self, sensors: Option<&Sensors>, gpus: &[Gpu]) -> Vec<Fan> {
        let mut fans: Vec<Fan> = Vec::new();
        let mut reported: Vec<_> = sensors.map_or(&[][..], |sensors| &sensors.fans).iter().collect();
        // 10 comes after 9.
        reported.sort_by_key(|fan| (fan.id.len(), &fan.id));
        for Reported { id, name, speed } in reported {
            // Other chips number their connectors as well, but only the one at the LPC bus has these.
            let number = name.strip_prefix("Fan #").filter(|_| id.starts_with("/lpc/nct")).and_then(|number| number.parse().ok());
            let known = number.and_then(|number: usize| self.connectors.get(number.checked_sub(1)?));
            let (kind, name) = describe(known.unwrap_or(&name.as_str()));
            self.add(&mut fans, id, kind, name, *speed);
        }
        for (index, gpu) in gpus.iter().enumerate() {
            let id = format!("gpu:{}", gpu::label(gpus, index));
            if gpu.fan.is_some_and(|speed| speed > 0.0) && !self.gpus.contains(&id) {
                self.gpus.toggle(&id, GPU_FANS);
            }
            if self.gpus.contains(&id) {
                self.add(&mut fans, &id, Kind::Gpu, tr("Grafikkarte").into(), gpu.fan);
            }
        }
        fans.sort_by_key(|fan| fan.kind);
        fans
    }

    fn add(&mut self, fans: &mut Vec<Fan>, id: &str, kind_of_fan: Kind, name: String, speed: Option<f64>) {
        let place = self.known.iter().position(|other| other == id).unwrap_or_else(|| {
            self.known.push(id.into());
            self.known.len() - 1
        });
        let standard = unique(name, fans);
        let chosen = self.names.0.iter().filter_map(|text| text.split_once('\t')).find(|(other, _)| *other == id).map(|(_, name)| name);
        let fan = Fan {
            id: id.into(),
            // A fan that the user calls a pump is one.
            kind: chosen.and_then(kind).unwrap_or(kind_of_fan),
            name: chosen.unwrap_or(&standard).into(),
            standard,
            speed,
            place,
        };
        fans.push(fan);
    }

    /// Without a name it gets its old one back.
    pub fn rename(&mut self, id: &str, name: &str) {
        let name: String = name.trim().chars().filter(|sign| !sign.is_control()).take(LONGEST_NAME).collect();
        self.names.0.retain(|text| text.split_once('\t').is_none_or(|(other, _)| other != id));
        if !name.is_empty() {
            self.names.0.push(format!("{id}\t{name}"));
        }
        self.names.save(NAMES);
    }

    /// The speeds in the order of their places.
    pub fn speeds<'a>(&self, fans: impl IntoIterator<Item = &'a Fan>) -> Vec<Option<f64>> {
        let mut speeds = vec![None; self.known.len()];
        fans.into_iter().for_each(|fan| speeds[fan.place] = fan.speed);
        speeds
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// A PC with a pump at the mainboard.
    pub fn example() -> Vec<Fan> {
        let fan = |(place, (name, kind, speed)): (usize, (&str, Kind, f64))| Fan {
            id: format!("/fan/{place}"),
            kind,
            name: name.into(),
            standard: name.into(),
            speed: Some(speed),
            place,
        };
        let fans = [
            ("AIO-Pumpe", Kind::Pump, 2850.0),
            ("CPU-Lüfter", Kind::Cpu, 1180.0),
            ("Grafikkarte", Kind::Gpu, 0.0),
            ("Gehäuse 1", Kind::Case, 820.0),
            ("Gehäuse 2", Kind::Case, 790.0),
            ("Gehäuse 3", Kind::Case, 640.0),
        ];
        fans.into_iter().enumerate().map(fan).collect()
    }

    fn sensors(fans: &[(&str, &str)]) -> Sensors {
        let fans = fans.iter().map(|(id, name)| Reported { id: id.to_string(), name: name.to_string(), speed: Some(900.0) });
        Sensors { fans: fans.collect(), ..Default::default() }
    }

    fn names(fans: &[Fan]) -> Vec<(&str, Kind)> {
        fans.iter().map(|fan| (fan.name.as_str(), fan.kind)).collect()
    }

    #[test]
    fn names_say_where_a_fan_is() {
        for (name, kind, title) in [
            ("CPU Fan", Kind::Cpu, "CPU-Lüfter"),
            ("CPU Fan #1", Kind::Cpu, "CPU-Lüfter"),
            ("CPU Optional Fan", Kind::Cpu, "CPU-Lüfter 2"),
            ("CPU", Kind::Cpu, "CPU-Lüfter"),
            ("AIO Pump", Kind::Pump, "AIO-Pumpe"),
            ("Water Pump", Kind::Pump, "Pumpe"),
            ("Pump Fan #1", Kind::Pump, "Pumpe"),
            ("CPU Pump", Kind::Pump, "Pumpe"),
            ("Chassis Fan #2", Kind::Case, "Gehäuse 2"),
            ("System Fan #5 / Pump", Kind::Case, "Gehäuse 5 / Pumpe"),
            ("CPU Fan #2 / Pump", Kind::Cpu, "CPU-Lüfter 2 / Pumpe"),
            ("Fan #12", Kind::Case, "Lüfter 12"),
            ("PCH Fan", Kind::Case, "Chipsatz"),
            ("High Amp Fan", Kind::Case, "High Amp Fan"),
        ] {
            assert_eq!(describe(name), (kind, title.into()), "{name}");
        }
    }

    #[test]
    fn fans_are_sorted_by_what_they_cool_and_keep_their_place() {
        let mut fans = Fans::default();
        let first = fans.read(Some(&sensors(&[("/fan/10", "Chassis Fan #2"), ("/fan/9", "Chassis Fan #1"), ("/fan/1", "CPU Fan")])), &[]);
        assert_eq!(names(&first), [("CPU-Lüfter", Kind::Cpu), ("Gehäuse 1", Kind::Case), ("Gehäuse 2", Kind::Case)]);
        // One more later, and one with a name that is taken.
        let second = fans.read(Some(&sensors(&[("/fan/0", "AIO Pump"), ("/fan/1", "CPU Fan"), ("/fan/2", "CPU")])), &[]);
        assert_eq!(names(&second), [("AIO-Pumpe", Kind::Pump), ("CPU-Lüfter", Kind::Cpu), ("CPU-Lüfter 2", Kind::Cpu)]);
        assert_eq!(second[1].place, first[0].place);
        assert_eq!(fans.speeds(&second).iter().flatten().count(), 3);
        assert_eq!(fans.speeds(&second).len(), 5);
        assert!(fans.read(None, &[]).is_empty());
    }

    #[test]
    fn a_known_mainboard_names_what_the_service_only_numbers() {
        let id = |number: usize| format!("/lpc/nct6799d/0/fan/{}", number - 1);
        let reported: Vec<_> = (1..=7).map(|number| (id(number), format!("Fan #{number}"))).collect();
        let mut reported: Vec<_> = reported.iter().map(|(id, name)| (id.as_str(), name.as_str())).collect();
        reported.push(("/lpc/ec/fan/0", "CPU Optional Fan"));
        let mut fans = Fans { connectors: connectors("rog strix x670e-e gaming wifi "), ..Default::default() };
        let named = fans.read(Some(&sensors(&reported)), &[]);
        let pump = ("AIO-Pumpe", Kind::Pump);
        let cases = ["Gehäuse 1", "Gehäuse 2", "Gehäuse 3", "Gehäuse 4", "Gehäuse 5"].map(|name| (name, Kind::Case));
        assert_eq!(names(&named)[0], pump);
        assert_eq!(named[0].id, id(7));
        let mut cpu = names(&named)[1..3].to_vec();
        cpu.sort();
        assert_eq!(cpu, [("CPU-Lüfter", Kind::Cpu), ("CPU-Lüfter 2", Kind::Cpu)]);
        assert_eq!(names(&named)[3..], cases);

        // Names of the service win, and nobody guesses for another mainboard.
        let named = fans.read(Some(&sensors(&[(&id(1), "CPU Fan"), ("/lpc/it8689e/0/fan/6", "Fan #7")])), &[]);
        assert_eq!(names(&named), [("CPU-Lüfter", Kind::Cpu), ("Lüfter 7", Kind::Case)]);
        assert!(connectors("PRIME X670E-PRO WIFI").is_empty());
    }

    #[test]
    fn a_new_name_can_make_a_fan_a_pump() {
        let mut fans = Fans { names: List(vec!["/fan/5\tAIO-Pumpe".into()]), ..Default::default() };
        let named = fans.read(Some(&sensors(&[("/fan/1", "CPU Fan"), ("/fan/5", "System Fan #5 / Pump")])), &[]);
        assert_eq!(names(&named), [("AIO-Pumpe", Kind::Pump), ("CPU-Lüfter", Kind::Cpu)]);
        assert_eq!(named[0].standard, "Gehäuse 5 / Pumpe");
        assert_eq!(main(&named).unwrap().name, "CPU-Lüfter");
    }

    #[test]
    fn the_fan_of_a_graphics_card_may_stand_still_once_it_has_turned() {
        let mut fans = Fans { gpus: List(vec!["gpu:B".into()]), ..Default::default() };
        let gpu = |name: &str, fan| Gpu { name: name.into(), fan, ..Default::default() };
        let shown = fans.read(None, &[gpu("A", Some(0.0)), gpu("B", Some(0.0)), gpu("B", None)]);
        assert_eq!((names(&shown), shown[0].speed), (vec![("Grafikkarte", Kind::Gpu)], Some(0.0)));
    }

    #[test]
    fn texts_of_the_service_may_lack_the_speed() {
        let parse = |text| Reported::parse(text).map(|fan| fan.speed);
        assert_eq!(parse("/fan/1\tCPU Fan\t1180"), Some(Some(1180.0)));
        assert_eq!(parse("/fan/1\tCPU Fan\t-"), Some(None));
        assert_eq!(parse("/fan/1"), None);
    }
}
