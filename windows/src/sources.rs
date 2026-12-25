//! Reads the raw values from Windows.

use crate::measure::{ByteCounters, Memory, Power, Ticks};
use std::collections::HashMap;
use std::ffi::c_void;
use windows::Win32::Foundation::{FILETIME, HANDLE, NTSTATUS, WIN32_ERROR};
use windows::Win32::NetworkManagement::IpHelper::{FreeMibTable, GetIfTable2, MIB_IF_ROW2, MIB_IF_TABLE2};
use windows::Win32::Storage::FileSystem::{
    BusTypeFileBackedVirtual, BusTypeSpaces, BusTypeVirtual, CreateFileW, FILE_FLAGS_AND_ATTRIBUTES, FILE_SHARE_READ, FILE_SHARE_WRITE,
    OPEN_EXISTING,
};
use windows::Win32::System::IO::DeviceIoControl;
use windows::Win32::System::Ioctl::{
    DISK_PERFORMANCE, IOCTL_DISK_PERFORMANCE, IOCTL_STORAGE_QUERY_PROPERTY, STORAGE_DEVICE_DESCRIPTOR, STORAGE_PROPERTY_QUERY,
};
use windows::Win32::System::Power::{CallNtPowerInformation, SYSTEM_BATTERY_STATE, SystemBatteryState};
use windows::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
use windows::Win32::System::Threading::GetSystemTimes;
use windows::core::{HSTRING, Owned};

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

/// What was read from and written to each drive, by its number.
pub fn disks() -> HashMap<String, ByteCounters> {
    // Windows numbers the drives from 0. Numbers can be missing, for example after one was unplugged.
    (0..32).filter_map(|number| Some((number.to_string(), disk(number)?))).collect()
}

fn disk(number: u32) -> Option<ByteCounters> {
    // SAFETY: The name is valid. Asking for no access is enough to read the counters and needs no admin rights.
    let drive = unsafe {
        let name = HSTRING::from(format!(r"\\.\PhysicalDrive{number}"));
        let share = FILE_SHARE_READ | FILE_SHARE_WRITE;
        Owned::new(CreateFileW(&name, 0, share, None, OPEN_EXISTING, FILE_FLAGS_AND_ATTRIBUTES(0), None).ok()?)
    };
    // The defaults ask for the description of the device.
    let query = STORAGE_PROPERTY_QUERY::default();
    let device: STORAGE_DEVICE_DESCRIPTOR = ask(*drive, IOCTL_STORAGE_QUERY_PROPERTY, Some(&query))?;
    // A mounted image or a storage space lies on other drives, where the same bytes count already.
    if [BusTypeVirtual, BusTypeFileBackedVirtual, BusTypeSpaces].contains(&device.BusType) {
        return None;
    }
    let counters: DISK_PERFORMANCE = ask(*drive, IOCTL_DISK_PERFORMANCE, None)?;
    Some(ByteCounters { received: counters.BytesRead as u64, sent: counters.BytesWritten as u64 })
}

/// `T` must be the structure that belongs to `code`.
fn ask<T: Default>(drive: HANDLE, code: u32, query: Option<&STORAGE_PROPERTY_QUERY>) -> Option<T> {
    let mut answer = T::default();
    let query_size = query.map_or(0, |query| size_of_val(query) as u32);
    let query = query.map(|query| (&raw const *query).cast::<c_void>());
    let mut length = 0;
    // SAFETY: Both buffers are valid and their sizes are passed along. The structures consist of plain numbers.
    unsafe {
        DeviceIoControl(drive, code, query, query_size, Some((&raw mut answer).cast()), size_of::<T>() as u32, Some(&mut length), None)
    }
    .ok()?;
    Some(answer)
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

    #[test]
    fn counters_see_what_is_written() {
        let written = || disks().values().map(|disk| disk.sent).sum::<u64>();
        println!("{:?}", disks());
        let before = written();
        let path = std::env::temp_dir().join("netmet-disk-test");
        let file = std::fs::File::create(&path).unwrap();
        std::io::Write::write_all(&mut &file, &vec![7; 50_000_000]).unwrap();
        file.sync_all().unwrap();
        drop(file);
        std::fs::remove_file(path).unwrap();
        let counted = written() - before;
        println!("wrote 50000000 bytes, counted {counted}");
        assert!((50_000_000..500_000_000).contains(&counted));
    }

    /// Needs internet access, so it only runs when NETMET_LIVE_TEST is set (as in CI).
    #[test]
    fn counters_see_a_real_download() {
        let Ok(url) = std::env::var("NETMET_LIVE_TEST") else { return };
        let received = || adapters().iter().map(|adapter| adapter.counters.received).sum::<u64>();
        let start = std::time::Instant::now();
        while start.elapsed().as_secs() < 120 {
            let before = received();
            let output = std::process::Command::new("curl.exe").args(["-sL", &url]).output().unwrap();
            // Windows can take a moment to update the counters.
            std::thread::sleep(std::time::Duration::from_secs(2));
            let counted = received() - before;
            let size = output.stdout.len() as u64;
            println!("downloaded {size} bytes, counted {counted}");
            assert!(size > 1_000_000 && counted >= size);
            // GitHub's virtual machines can have two adapters for the same traffic. Windows may load updates
            // meanwhile, so a count that is too high only means something if it stays too high.
            if counted < size * 3 {
                return;
            }
        }
        panic!("The counters see more than was downloaded, every time");
    }
}
