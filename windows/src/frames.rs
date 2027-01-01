//! The frame rate of the program in front. Windows only tells administrators, so the service for the temperatures counts the
//! frames, windows/sensors. That costs a little, so it only does while NetMet holds an event.

use crate::sensors;
use windows::Win32::Foundation::{HANDLE, HWND};
use windows::Win32::System::SystemInformation::GetTickCount64;
use windows::Win32::System::Threading::CreateEventW;
use windows::Win32::UI::WindowsAndMessaging::{FindWindowExW, GetForegroundWindow, GetWindowThreadProcessId};
use windows::core::{Owned, PCWSTR, w};
use windows_registry::LOCAL_MACHINE;

/// The service looks for this name.
const EVENT: PCWSTR = w!(r"Global\NetMetFrameRate");
/// In milliseconds. The service writes every second.
const MAXIMUM_AGE: u64 = 3_000;

#[derive(Default)]
pub struct FrameMeter {
    /// While it exists, the service counts.
    event: Option<Owned<HANDLE>>,
    /// Those that the window in front belongs to.
    processes: Vec<u32>,
}

impl FrameMeter {
    /// Frames per second of the program in front. None if it draws nothing, or while nobody wants to know.
    pub fn read(&mut self, wanted: bool) -> Option<f64> {
        if !wanted {
            *self = Self::default();
            return None;
        }
        if self.event.is_none() {
            // It fails while the NetMet of another user has one. The service counts for both then.
            // SAFETY: The name is valid, and nothing else closes the event.
            self.event = unsafe { CreateEventW(None, true, false, EVENT).ok().map(|event| Owned::new(event)) };
        }
        self.processes = noted(std::mem::take(&mut self.processes), in_front(), std::process::id());
        fastest(&rates()?, &self.processes)
    }
}

/// None without a recent reading.
fn rates() -> Option<Vec<String>> {
    let key = LOCAL_MACHINE.open(sensors::VALUES).ok()?;
    let updated = key.get_u64("FrameRatesUpdated").ok()?;
    // SAFETY: Plain call without arguments.
    let age = unsafe { GetTickCount64() }.checked_sub(updated)?;
    if age > MAXIMUM_AGE { None } else { key.get_multi_string("FrameRates").ok() }
}

/// The processes of the window in front. Empty while Windows changes from one to another.
fn in_front() -> Vec<u32> {
    // SAFETY: Plain calls that accept windows that are gone.
    unsafe {
        let window = GetForegroundWindow();
        // The frame around an app from the store belongs to Windows, only what is inside to the app.
        let inside = FindWindowExW(Some(window), None, w!("Windows.UI.Core.CoreWindow"), None).ok().filter(|_| !window.is_invalid());
        [Some(window), inside].into_iter().flatten().map(process).filter(|process| *process != 0).collect()
    }
}

/// The process that a window belongs to. 0 if there is no such window.
fn process(window: HWND) -> u32 {
    let mut process = 0;
    // SAFETY: `process` is valid, and the call accepts windows that are gone.
    unsafe { GetWindowThreadProcessId(window, Some(&mut process)) };
    process
}

/// Those now in front, or those before while it is NetMet itself.
fn noted(before: Vec<u32>, now: Vec<u32>, own: u32) -> Vec<u32> {
    if now.is_empty() || now.contains(&own) { before } else { now }
}

/// The highest rate of these processes. A line has the number of a process and its frames per second in tenths.
fn fastest(lines: &[String], processes: &[u32]) -> Option<f64> {
    let parse = |line: &String| {
        let (process, tenths) = line.split_once('\t')?;
        Some((process.parse().ok()?, tenths.parse().ok()?))
    };
    let rates = lines.iter().filter_map(parse).filter(|(process, _): &(u32, u32)| processes.contains(process));
    rates.map(|(_, tenths)| f64::from(tenths) / 10.0).reduce(f64::max)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_program_in_front_counts() {
        let lines = ["4242\t1437", "7\t600", "8\t599", "9", "ten\t300", "10\tfast", "11\t-5"].map(String::from);
        assert_eq!(fastest(&lines, &[4242]), Some(143.7));
        assert_eq!(fastest(&lines, &[8, 7]), Some(60.0), "the app inside its frame");
        for process in [1, 9, 10, 11] {
            assert_eq!(fastest(&lines, &[process]), None, "{process}");
        }
        assert_eq!(fastest(&lines, &[]), None);
        assert_eq!(fastest(&[], &[7]), None);
    }

    #[test]
    fn the_own_windows_leave_the_program_before_in_front() {
        assert_eq!(noted(vec![7], vec![8, 9], 1), [8, 9]);
        assert_eq!(noted(vec![7], vec![1], 1), [7]);
        assert_eq!(noted(vec![7], Vec::new(), 1), [7]);
    }
}
