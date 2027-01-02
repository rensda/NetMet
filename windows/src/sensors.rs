//! Temperature of CPU and memory, and the speed of fans. Windows only hands them to a driver, so they come from a service with admin rights,
//! windows/sensors, which the user sets up from the menu. The service writes to the registry, where NetMet reads.

use crate::fans::Reported;
use crate::language::tr;
use std::os::windows::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use windows::Win32::Foundation::HWND;
use windows::Win32::System::SystemInformation::{GetTickCount64, IMAGE_FILE_MACHINE_AMD64, IMAGE_FILE_MACHINE_UNKNOWN};
use windows::Win32::System::Threading::{GetCurrentProcess, IsWow64Process2};
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::{IDOK, MB_ICONINFORMATION, MB_OKCANCEL, MB_SETFOREGROUND, MessageBoxW, SW_SHOWNORMAL};
use windows::core::{HSTRING, PCWSTR, w};
use windows_registry::LOCAL_MACHINE;

/// The version of the service that comes with this NetMet. It only changes when the service does, because replacing it needs admin rights.
const VERSION: &str = include_str!("../sensors/version.txt");
/// The first version of the service that counts frames, see frames.rs.
const COUNTS_FRAMES: &str = "1.0.8";
const PROGRAM: &str = "NetMetSensors.exe";
pub const VALUES: &str = r"SOFTWARE\NetMet\Sensors";
const INSTALLED: &str = r"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\NetMetSensors";
/// In milliseconds. The service writes every two seconds.
const MAXIMUM_AGE: u64 = 10_000;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Sensors {
    /// In °C. The average of the cores, or the only temperature that the processor has.
    pub cpu: Option<f64>,
    /// The whole processor, which is as hot as its hottest spot.
    pub package: Option<f64>,
    /// Whether the processor tells the two apart.
    pub has_package: bool,
    /// One for each memory module. None for a module without a sensor.
    pub memory: Vec<Option<f64>>,
    /// Only fans that have turned since the service started.
    pub fans: Vec<Reported>,
    /// Whether the service is new enough to count frames. It is, also while it says nothing.
    pub counts_frames: bool,
}

/// None if the service is not set up. Without a recent reading, the values are missing.
pub fn read(before: Option<&Sensors>) -> Option<Sensors> {
    let installed = LOCAL_MACHINE.open(INSTALLED).ok()?;
    let sensors = match values() {
        Some(sensors) => sensors.with_package_of(before).with_modules_of(before),
        None => Sensors::default().with_package_of(before).with_modules_of(before).with_fans_of(before),
    };
    Some(Sensors { counts_frames: installed.get_string("DisplayVersion").is_ok_and(|version| counts_frames(&version)), ..sensors })
}

fn counts_frames(version: &str) -> bool {
    numbers(version) >= numbers(COUNTS_FRAMES)
}

impl Sensors {
    /// From what the service calls the temperature of the CPU, and that of the cores.
    fn with_cpu(mut self, package: Option<f64>, cores: Option<f64>) -> Self {
        self.has_package = cores.is_some();
        (self.cpu, self.package) = if self.has_package { (cores, package) } else { (package, None) };
        self
    }

    /// While the cores say nothing, the value of the package must not pass for theirs.
    fn with_package_of(mut self, before: Option<&Self>) -> Self {
        if !self.has_package && before.is_some_and(|before| before.has_package) {
            self.has_package = true;
            self.package = self.cpu.take();
        }
        self
    }

    /// Nobody swaps memory while the PC runs, so the modules keep their place while the service starts again.
    fn with_modules_of(mut self, before: Option<&Self>) -> Self {
        let modules = before.map_or(0, |before| before.memory.len());
        if self.memory.len() < modules {
            self.memory.resize(modules, None);
        }
        self
    }

    /// While the service says nothing, its fans stay without a speed. Otherwise the tab would close.
    fn with_fans_of(mut self, before: Option<&Self>) -> Self {
        self.fans = before.iter().flat_map(|before| &before.fans).map(|fan| Reported { speed: None, ..fan.clone() }).collect();
        self
    }
}

/// From tenths of a degree, or a dash.
fn modules(texts: &[String]) -> Vec<Option<f64>> {
    texts.iter().map(|text| text.parse().ok().map(|value: i32| f64::from(value) / 10.0)).collect()
}

fn values() -> Option<Sensors> {
    let key = LOCAL_MACHINE.open(VALUES).ok()?;
    // SAFETY: Plain call without arguments.
    let age = unsafe { GetTickCount64() }.checked_sub(key.get_u64("Updated").ok()?)?;
    if age > MAXIMUM_AGE {
        return None;
    }
    // In tenths of a degree.
    let degrees = |name| key.get_u32(name).ok().map(|value| f64::from(value) / 10.0);
    let sensors = Sensors {
        // An older service does not write it.
        memory: key.get_multi_string("Memory").map(|texts| modules(&texts)).unwrap_or_default(),
        fans: key.get_multi_string("Fans").unwrap_or_default().iter().filter_map(|text| Reported::parse(text)).collect(),
        ..Default::default()
    };
    Some(sensors.with_cpu(degrees("Cpu"), degrees("CpuCores")))
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Service {
    /// This copy of NetMet cannot set it up.
    Unavailable,
    Missing,
    Outdated,
    Current,
}

pub fn service() -> Service {
    let installed = LOCAL_MACHINE.open(INSTALLED).and_then(|key| key.get_string("DisplayVersion"));
    match installed {
        // Another user of this PC may have a newer NetMet and with it a newer service.
        Ok(version) if numbers(&version) >= numbers(VERSION) => Service::Current,
        _ if !is_x64() || !setup().exists() => Service::Unavailable,
        Ok(_) => Service::Outdated,
        Err(_) => Service::Missing,
    }
}

fn numbers(version: &str) -> Vec<u32> {
    version.trim().split('.').map(|part| part.parse().unwrap_or(0)).collect()
}

/// The driver has to match the processor. On Arm, NetMet itself runs emulated.
fn is_x64() -> bool {
    let (mut process, mut machine) = (IMAGE_FILE_MACHINE_UNKNOWN, IMAGE_FILE_MACHINE_UNKNOWN);
    // SAFETY: Both pointers are valid.
    unsafe { IsWow64Process2(GetCurrentProcess(), &mut process, Some(&mut machine)) }.is_ok() && machine == IMAGE_FILE_MACHINE_AMD64
}

fn setup() -> PathBuf {
    std::env::current_exe().unwrap_or_default().with_file_name(PROGRAM)
}

/// Asks first, then hands over to NetMetSensors.exe, for which Windows asks for admin rights.
pub fn set_up(window: HWND) {
    let text = [
        "Die Temperatur von CPU und RAM und die Drehzahl der Lüfter gibt Windows nur an einen Treiber heraus. NetMet richtet dafür einmalig ein:",
        "",
        "• den Treiber PawnIO (Open Source)",
        "• den Dienst „NetMet Sensoren“, der mit Systemrechten läuft",
        "",
        "Der Dienst zählt auch die FPS für das Overlay.",
        "",
        "Windows fragt gleich nach Administratorrechten. Entfernen lässt sich beides jederzeit wieder.",
    ];
    let text = HSTRING::from(text.map(tr).join("\n"));
    // SAFETY: Plain call with valid texts.
    if unsafe { MessageBoxW(Some(window), &text, w!("NetMet"), MB_OKCANCEL | MB_ICONINFORMATION | MB_SETFOREGROUND) } == IDOK {
        run(window, &setup(), w!("install"));
    }
}

/// Runs what the service names for its removal, which only an administrator can have changed. It asks before it removes anything.
pub fn remove(window: HWND) {
    if let Ok(program) = LOCAL_MACHINE.open(INSTALLED).and_then(|key| key.get_string("DisplayIcon")) {
        run(window, Path::new(&program), w!("uninstall"));
    }
}

fn run(window: HWND, program: &Path, argument: PCWSTR) {
    let file: Vec<u16> = program.as_os_str().encode_wide().collect();
    // SAFETY: Plain call with valid texts. If the user says no to Windows, nothing happens.
    unsafe { ShellExecuteW(Some(window), w!("runas"), &HSTRING::from_wide(&file), argument, None, SW_SHOWNORMAL) };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_memory_module_keeps_its_place() {
        let sensors = Sensors { memory: modules(&["413", "-", "380"].map(String::from)), ..Default::default() };
        assert_eq!(sensors.memory, [Some(41.3), None, Some(38.0)]);
        assert_eq!(Sensors::default().with_modules_of(Some(&sensors)).memory, [None; 3]);
        assert_eq!(sensors.clone().with_modules_of(Some(&Sensors::default())), sensors);
        assert!(Sensors::default().with_modules_of(None).memory.is_empty());
    }

    #[test]
    fn the_package_never_passes_for_the_cores() {
        let values = |sensors: &Sensors| (sensors.cpu, sensors.package, sensors.has_package);
        let both = Sensors::default().with_cpu(Some(61.0), Some(52.0));
        assert_eq!(values(&both), (Some(52.0), Some(61.0), true));
        // An older service, or a processor with a single temperature.
        let single = Sensors::default().with_cpu(Some(61.0), None);
        assert_eq!(values(&single), (Some(61.0), None, false));
        assert_eq!(values(&single.clone().with_package_of(Some(&Sensors::default()))), values(&single));
        assert_eq!(values(&single.with_package_of(Some(&both))), (None, Some(61.0), true));
        assert_eq!(values(&Sensors::default().with_package_of(Some(&both))), (None, None, true));
    }

    #[test]
    fn fans_stay_without_a_speed_while_the_service_says_nothing() {
        let fans: Vec<_> = Reported::parse("/fan/1\tCPU Fan\t1180").into_iter().collect();
        let before = Sensors { fans: fans.clone(), ..Default::default() };
        assert_eq!(Sensors::default().with_fans_of(Some(&before)).fans, [Reported { speed: None, ..fans[0].clone() }]);
    }

    #[test]
    fn only_a_new_service_counts_frames() {
        assert_eq!(["1.0.7", "", "1.0.8", "1.0.10", "1.1.0"].map(counts_frames), [false, false, true, true, true]);
    }

    #[test]
    fn versions_are_compared_as_numbers() {
        assert!(numbers("1.10.0") > numbers("1.9.0"));
        assert!(numbers(VERSION) >= numbers("1.0.0"));
        assert_eq!(numbers(VERSION).len(), 3);
    }
}
