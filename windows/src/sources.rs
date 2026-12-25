//! Reads the raw values from Windows.

use crate::measure::{ByteCounters, Memory, Power, Ticks};
use windows::Win32::Foundation::{FILETIME, NTSTATUS, WIN32_ERROR};
use windows::Win32::NetworkManagement::IpHelper::{FreeMibTable, GetIfTable2, MIB_IF_ROW2, MIB_IF_TABLE2};
use windows::Win32::System::Power::{CallNtPowerInformation, SYSTEM_BATTERY_STATE, SystemBatteryState};
use windows::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
use windows::Win32::System::Threading::GetSystemTimes;

pub struct Adapter {
    /// Stays the same across restarts.
    pub id: String,
    /// As in the Windows settings, such as "WLAN".
    pub name: String,
    pub description: String,
    pub counters: ByteCounters,
}

/// Every physical network adapter. VPN tunnels and virtual switches are left out
/// because their traffic also passes through a physical one.
pub fn adapters() -> Vec<Adapter> {
    let mut table: *mut MIB_IF_TABLE2 = std::ptr::null_mut();
    // SAFETY: On success, `table` points to a table with `NumEntries` rows, which is freed below.
    unsafe {
        if GetIfTable2(&mut table) != WIN32_ERROR(0) || table.is_null() {
            return Vec::new();
        }
        let rows = std::slice::from_raw_parts((*table).Table.as_ptr(), (*table).NumEntries as usize);
        let adapters = rows.iter().filter(|row| is_physical(row)).map(adapter).collect();
        FreeMibTable(table.cast());
        adapters
    }
}

fn is_physical(row: &MIB_IF_ROW2) -> bool {
    const HARDWARE_INTERFACE: u8 = 1 << 0;
    // The same adapter shows up again once per filter driver.
    const FILTER_INTERFACE: u8 = 1 << 1;
    row.InterfaceAndOperStatusFlags._bitfield & (HARDWARE_INTERFACE | FILTER_INTERFACE) == HARDWARE_INTERFACE
}

fn adapter(row: &MIB_IF_ROW2) -> Adapter {
    let text = |text: &[u16]| String::from_utf16_lossy(text.split(|unit| *unit == 0).next().unwrap_or_default());
    Adapter {
        id: format!("{:?}", row.InterfaceGuid),
        name: text(&row.Alias),
        description: text(&row.Description),
        counters: ByteCounters { received: row.InOctets, sent: row.OutOctets },
    }
}

pub fn cpu_ticks() -> Option<Ticks> {
    let [mut idle, mut kernel, mut user] = [FILETIME::default(); 3];
    // SAFETY: All three pointers are valid.
    unsafe { GetSystemTimes(Some(&mut idle), Some(&mut kernel), Some(&mut user)) }.ok()?;
    let value = |time: FILETIME| u64::from(time.dwHighDateTime) << 32 | u64::from(time.dwLowDateTime);
    // The kernel time includes the idle time.
    Some(Ticks { busy: (value(kernel) + value(user)).saturating_sub(value(idle)), idle: value(idle) })
}

/// "Used" as in the Task Manager.
pub fn memory() -> Option<Memory> {
    let mut status = MEMORYSTATUSEX { dwLength: size_of::<MEMORYSTATUSEX>() as u32, ..Default::default() };
    // SAFETY: `status` is valid and carries its size.
    unsafe { GlobalMemoryStatusEx(&mut status) }.ok()?;
    Some(Memory { used: status.ullTotalPhys.saturating_sub(status.ullAvailPhys), total: status.ullTotalPhys })
}

/// None on a device without a battery.
pub fn power() -> Option<Power> {
    let mut state = SYSTEM_BATTERY_STATE::default();
    // SAFETY: The output buffer is valid and its size is passed along.
    let status = unsafe {
        CallNtPowerInformation(SystemBatteryState, None, 0, Some((&raw mut state).cast()), size_of::<SYSTEM_BATTERY_STATE>() as u32)
    };
    // The rate is a signed number in an unsigned field.
    (status == NTSTATUS(0) && state.BatteryPresent != 0).then(|| Power::new(state.AcOnLine != 0, state.Rate as i32))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn live_values_are_plausible() {
        let before = cpu_ticks().unwrap();
        std::thread::sleep(std::time::Duration::from_millis(500));
        let after = cpu_ticks().unwrap();
        assert!(after.idle >= before.idle && after.busy + after.idle > before.busy + before.idle);

        let memory = memory().unwrap();
        let share = memory.used as f64 / memory.total as f64;
        assert!((0.03..1.0).contains(&share), "{memory:?}");
        println!("power: {:?}", power());

        for adapter in adapters() {
            println!("{} {} ({}): {:?}", adapter.id, adapter.name, adapter.description, adapter.counters);
        }
    }

    /// Needs internet access, so it only runs when NETMET_LIVE_TEST is set (as in CI).
    #[test]
    fn counters_see_a_real_download() {
        let Ok(url) = std::env::var("NETMET_LIVE_TEST") else { return };
        let received = || adapters().iter().map(|adapter| adapter.counters.received).sum::<u64>();
        let before = received();
        let output = std::process::Command::new("curl.exe").args(["-sL", &url]).output().unwrap();
        // Windows can take a moment to update the counters.
        std::thread::sleep(std::time::Duration::from_secs(2));
        let counted = received() - before;
        let size = output.stdout.len() as u64;
        println!("downloaded {size} bytes, counted {counted}");
        assert!(size > 1_000_000);
        // GitHub's virtual machines can have two adapters for the same traffic.
        assert!(counted >= size && counted < size * 3);
    }
}
