//! Every fan and pump that reports its speed: those at the mainboard come from the sensor service, those of the graphics cards
//! from their drivers. Here they get names that say where they are, and the user can give them others.

use crate::gpu::Gpu;
use crate::icons::Icon;
use crate::look::List;
use crate::sensors::Sensors;

const NAMES: &str = "fanNames";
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
        return (kind, format!("{first} / Pumpe"));
    }
    let text = name.to_lowercase();
    let number: String = text.chars().rev().take_while(char::is_ascii_digit).collect::<Vec<_>>().into_iter().rev().collect();
    let numbered = |title: &str| if number.is_empty() { title.to_string() } else { format!("{title} {number}") };
    let is_one_of = |words: &[&str]| words.iter().any(|word| text.contains(word));
    if text.contains("pump") {
        let title = if text.contains("aio") { "AIO-Pumpe" } else { "Pumpe" };
        (Kind::Pump, if number == "1" { title.into() } else { numbered(title) })
    } else if text.contains("cpu") {
        let is_second = text.contains("opt");
        (
            Kind::Cpu,
            if is_second {
                "CPU-Lüfter 2".into()
            } else if number == "1" {
                "CPU-Lüfter".into()
            } else {
                numbered("CPU-Lüfter")
            },
        )
    } else if is_one_of(&["chassis", "system", "case"]) {
        (Kind::Case, numbered("Gehäuse"))
    } else if is_one_of(&["chipset", "pch"]) {
        (Kind::Case, "Chipsatz".into())
    } else if is_one_of(&["vrm", "mos"]) {
        (Kind::Case, numbered("VRM-Lüfter"))
    } else if text.starts_with("fan") {
        (Kind::Case, numbered("Lüfter"))
    } else {
        (Kind::Case, name.into())
    }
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
    /// Graphics cards whose fan has turned at some time. One without a fan reports 0, like a fan that stands still.
    gpus: List,
}

impl Fans {
    pub fn load() -> Self {
        Self { known: Vec::new(), names: List::load(NAMES), gpus: List::load(GPU_FANS) }
    }

    pub fn read(&mut self, sensors: Option<&Sensors>, gpus: &[Gpu]) -> Vec<Fan> {
        let mut fans: Vec<Fan> = Vec::new();
        let mut reported: Vec<_> = sensors.map_or(&[][..], |sensors| &sensors.fans).iter().collect();
        // 10 comes after 9.
        reported.sort_by_key(|fan| (fan.id.len(), &fan.id));
        for Reported { id, name, speed } in reported {
            let (kind, name) = describe(name);
            self.add(&mut fans, id, kind, name, *speed);
        }
        for (index, gpu) in gpus.iter().enumerate() {
            let number = gpus[..index].iter().filter(|other| other.name == gpu.name).count();
            let id = if number == 0 { format!("gpu:{}", gpu.name) } else { format!("gpu:{}#{}", gpu.name, number + 1) };
            if gpu.fan.is_some_and(|speed| speed > 0.0) && !self.gpus.contains(&id) {
                self.gpus.toggle(&id, GPU_FANS);
            }
            if self.gpus.contains(&id) {
                self.add(&mut fans, &id, Kind::Gpu, "Grafikkarte".into(), gpu.fan);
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
    pub fn speeds(&self, fans: &[Fan]) -> Vec<Option<f64>> {
        let mut speeds = vec![None; self.known.len()];
        fans.iter().for_each(|fan| speeds[fan.place] = fan.speed);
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
