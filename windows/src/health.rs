//! Temperature and condition of every drive, as the drive itself reports them. Windows hands them out without admin rights.

use crate::sources::{self, Disk, Page, Protocol};

/// In seconds between two readings of the temperature.
pub const INTERVAL: f64 = 5.0;
/// The same for a drive with the older ATA commands: its condition changes slowly, and each page takes more than ten milliseconds.
const CONDITION_INTERVAL: f64 = 3600.0;

/// None where the drive reports nothing.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Health {
    /// In °C.
    pub temperature: Option<f64>,
    /// How much of the life that the manufacturer expects is used up. 1 is all of it, and there can be more.
    pub wear: Option<f64>,
    /// In bytes, since the drive was made.
    pub written: Option<u64>,
    /// What the drive itself warns about.
    pub warning: Option<&'static str>,
}

impl Health {
    /// From the health log of NVMe.
    fn nvme(page: &Page) -> Self {
        // Drives of virtual machines may answer with nothing but zeros.
        if page.iter().all(|byte| *byte == 0) {
            return Self::default();
        }
        // From the worst to the least. Bit 1 is about the temperature, which has its own color.
        let warnings = [
            (1 << 3, "nur noch lesbar"),
            (1 << 2, "nicht mehr zuverlässig"),
            (1 << 0, "Reserve fast verbraucht"),
            (1 << 4, "Puffer bei Stromausfall ungesichert"),
        ];
        let kelvin = f64::from(u16::from_le_bytes([page[1], page[2]]));
        // In units of 1000 blocks of 512 bytes. The upper half of the number would take longer than any drive lives.
        let units = u64::from_le_bytes(page[48..56].try_into().expect("8 bytes"));
        Self {
            temperature: Some(kelvin - 273.0).filter(|celsius| is_plausible(*celsius)),
            wear: Some(f64::from(page[5]) / 100.0),
            written: units.checked_mul(512_000),
            warning: warnings.iter().find(|(bit, _)| page[0] & bit != 0).map(|(_, text)| *text),
        }
    }
}

fn is_plausible(celsius: f64) -> bool {
    (-40.0..150.0).contains(&celsius)
}

/// An entry of the device statistics of ATA. The upper byte says whether the drive knows this value and whether it is valid now.
fn statistic(page: &Page, number: u8, offset: usize) -> Option<u64> {
    let value = u64::from_le_bytes(page[offset..offset + 8].try_into().expect("8 bytes"));
    (page[2] == number && value >> 62 == 0b11).then_some(value & 0xFFFF_FFFF_FFFF)
}

const GENERAL: u8 = 1;
const TEMPERATURE: u8 = 5;
const SOLID_STATE: u8 = 7;

fn ata_written(page: &Page, sector: u64) -> Option<u64> {
    statistic(page, GENERAL, 24)?.checked_mul(sector)
}

fn ata_temperature(page: &Page) -> Option<f64> {
    statistic(page, TEMPERATURE, 8).map(|value| f64::from(value as u8 as i8)).filter(|celsius| is_plausible(*celsius))
}

fn ata_wear(page: &Page) -> Option<f64> {
    statistic(page, SOLID_STATE, 8).map(|value| f64::from(value as u8) / 100.0)
}

/// Everything that is known about one drive.
pub struct Drive {
    /// That of its `Disk`.
    pub id: String,
    pub health: Health,
    /// None until it is asked for the first time.
    protocol: Option<Protocol>,
    last_condition: f64,
}

impl Drive {
    fn new(id: &str) -> Self {
        Self { id: id.into(), health: Health::default(), protocol: None, last_condition: f64::NEG_INFINITY }
    }

    fn read(&mut self, time: f64) {
        match *self.protocol.get_or_insert_with(|| sources::protocol(&self.id)) {
            Protocol::Other => {}
            Protocol::Nvme => self.health = sources::nvme_health(&self.id).map_or(Health::default(), |page| Health::nvme(&page)),
            Protocol::Ata { rotates, sector } => {
                let statistics = |number| sources::ata_statistics(&self.id, number);
                let is_due = time - self.last_condition >= CONDITION_INTERVAL;
                if rotates {
                    // Asking more often could keep a hard disk from going to sleep, so there is no temperature.
                    if is_due && !sources::is_asleep(&self.id) {
                        self.last_condition = time;
                        self.health.written = statistics(GENERAL).and_then(|page| ata_written(&page, sector));
                    }
                    return;
                }
                let temperature = statistics(TEMPERATURE).and_then(|page| ata_temperature(&page));
                if is_due {
                    self.last_condition = time;
                    self.health.written = statistics(GENERAL).and_then(|page| ata_written(&page, sector));
                    self.health.wear = statistics(SOLID_STATE).and_then(|page| ata_wear(&page));
                }
                self.health.temperature = temperature;
            }
        }
    }
}

#[derive(Default)]
pub struct Drives {
    /// In the order in which they came. None is ever removed, so that the history stays right.
    known: Vec<Drive>,
    last: Option<f64>,
}

impl Drives {
    pub fn is_due(&self, time: f64) -> bool {
        self.last.is_none_or(|last| time - last >= INTERVAL)
    }

    pub fn read(&mut self, disks: &[Disk], time: f64) {
        self.last = Some(time);
        for disk in disks {
            let index = self.known.iter().position(|drive| drive.id == disk.id).unwrap_or_else(|| {
                self.known.push(Drive::new(&disk.id));
                self.known.len() - 1
            });
            self.known[index].read(time);
        }
    }

    /// For the history: in °C, each at the place of its drive, and NaN where there is none. `oldest` is how old it may be.
    pub fn temperatures(&self, disks: &[Disk], time: f64, oldest: f64) -> Vec<f32> {
        let is_recent = self.last.is_some_and(|last| time - last <= oldest);
        let is_present = |drive: &Drive| disks.iter().any(|disk| disk.id == drive.id);
        let current = |drive: &Drive| drive.health.temperature.filter(|_| is_recent && is_present(drive));
        self.known.iter().map(|drive| current(drive).map_or(f32::NAN, |celsius| celsius as f32)).collect()
    }

    /// The place of a drive in the history, and what it reports.
    pub fn of(&self, disk: &Disk) -> Option<(usize, &Health)> {
        let place = self.known.iter().position(|drive| drive.id == disk.id)?;
        Some((place, &self.known[place].health))
    }

    /// The drives of the history, each at its place.
    pub fn known(&self) -> Vec<String> {
        self.known.iter().map(|drive| drive.id.clone()).collect()
    }

    /// Takes the places that the stored history uses. It starts with those that are already known.
    pub fn know(&mut self, ids: &[String]) {
        for id in ids.iter().skip(self.known.len()) {
            self.known.push(Drive::new(id));
        }
    }

    /// Whether any of them reports anything.
    pub fn has_values(&self, disks: &[Disk]) -> bool {
        disks.iter().filter_map(|disk| self.of(disk)).any(|(_, health)| *health != Health::default())
    }

    #[cfg(test)]
    pub fn with(drives: &[(&str, Health)]) -> Self {
        let drive = |(id, health): &(&str, Health)| Drive {
            id: id.to_string(),
            health: health.clone(),
            protocol: Some(Protocol::Other),
            last_condition: 0.0,
        };
        Self { known: drives.iter().map(drive).collect(), last: Some(0.0) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::measure::ByteCounters;

    fn page(start: &[u8]) -> Page {
        let mut page = [0; 512];
        page[..start.len()].copy_from_slice(start);
        page
    }

    /// The beginning of what a Kingston KC3000 answers.
    fn kingston() -> Page {
        let mut page = page(&[0x00, 0x43, 0x01, 0x64, 0x0A, 0x04]);
        page[32..36].copy_from_slice(&[0x3D, 0x61, 0x37, 0x11]);
        page[48..52].copy_from_slice(&[0x88, 0x32, 0x96, 0x06]);
        page
    }

    #[test]
    fn the_health_log_of_nvme() {
        let health = Health::nvme(&kingston());
        assert_eq!(health, Health { temperature: Some(50.0), wear: Some(0.04), written: Some(110_506_632 * 512_000), warning: None });
        assert_eq!(Health::nvme(&[0; 512]), Health::default());
        let warning = |bits| {
            let mut page = kingston();
            page[0] = bits;
            Health::nvme(&page).warning
        };
        assert_eq!([0b10, 0b1, 0b1101].map(warning), [None, Some("Reserve fast verbraucht"), Some("nur noch lesbar")]);
        let mut unknown = kingston();
        unknown[1..3].copy_from_slice(&[0, 0]);
        assert_eq!(Health::nvme(&unknown).temperature, None);
    }

    #[test]
    fn the_statistics_of_ata() {
        // What a Seagate ST2000DX002 answers.
        let mut general = page(&[0x02, 0x00, 0x01]);
        general[24..32].copy_from_slice(&[0x7C, 0x71, 0x14, 0x30, 0x1C, 0x00, 0x00, 0xC0]);
        assert_eq!(ata_written(&general, 512), Some(0x1C_3014_717C * 512));
        assert_eq!(ata_written(&page(&[0x02, 0x00, 0x01]), 512), None, "not supported");
        general[31] = 0x80;
        assert_eq!(ata_written(&general, 512), None, "not valid");

        let entry = |number, value, flags| page(&[1, 0, number, 0, 0, 0, 0, 0, value, 0, 0, 0, 0, 0, 0, flags]);
        assert_eq!(ata_temperature(&entry(5, 38, 0xC0)), Some(38.0));
        assert_eq!(ata_temperature(&entry(5, 0xFB, 0xC0)), Some(-5.0));
        assert_eq!(ata_temperature(&entry(5, 0x80, 0xC0)), None, "the value for an unknown temperature");
        assert_eq!(ata_temperature(&entry(0, 38, 0xC0)), None, "another page");
        assert_eq!(ata_wear(&entry(7, 12, 0xC0)), Some(0.12));
    }

    #[test]
    fn temperatures_keep_their_place() {
        let disk = |id: &str| Disk { id: id.into(), name: String::new(), number: 0, counters: ByteCounters::default() };
        let warm = |celsius| Health { temperature: Some(celsius), ..Default::default() };
        let drives = Drives::with(&[("a", warm(40.0)), ("b", Health::default()), ("c", warm(50.0))]);
        let shown = |disks: &[Disk], time| format!("{:?}", drives.temperatures(disks, time, 6.0));
        assert_eq!(shown(&[disk("c"), disk("a")], 5.0), "[40.0, NaN, 50.0]");
        assert_eq!(shown(&[disk("c")], 5.0), "[NaN, NaN, 50.0]", "the first one was unplugged");
        assert_eq!(shown(&[disk("c")], 7.0), "[NaN, NaN, NaN]", "too old");
        assert_eq!(drives.of(&disk("c")).map(|drive| drive.0), Some(2));
        assert!(drives.of(&disk("d")).is_none());
        assert!(!drives.has_values(&[disk("b"), disk("d")]) && drives.has_values(&[disk("a")]));
        assert!(!drives.is_due(4.0) && drives.is_due(5.0) && Drives::default().is_due(0.0));
    }

    /// Prints what the drives of this PC report. None has to, those of virtual machines often do not.
    #[test]
    fn every_drive_can_be_asked() {
        let disks = sources::disks();
        let mut drives = Drives::default();
        let start = std::time::Instant::now();
        drives.read(&disks, 0.0);
        println!("read in {:?}", start.elapsed());
        for disk in &disks {
            println!("{}: {:?} {:?}", disk.name, sources::protocol(&disk.id), drives.of(disk).unwrap().1);
        }
        assert_eq!(drives.temperatures(&disks, 0.0, 1.0).len(), disks.len());
    }
}
