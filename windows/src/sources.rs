//! Reads the raw values from Windows.

use crate::links::{Packets, Wifi};
use crate::measure::{Battery, ByteCounters, Memory, Pack, Power, Ticks};
use std::ffi::c_void;
use windows::Win32::Devices::DeviceAndDriverInstallation::{
    CM_GET_DEVICE_INTERFACE_LIST_PRESENT, CM_Get_Device_Interface_List_SizeW, CM_Get_Device_Interface_ListW, CR_SUCCESS,
};
use windows::Win32::Foundation::{FILETIME, GENERIC_READ, HANDLE, NTSTATUS, WIN32_ERROR};
use windows::Win32::NetworkManagement::IpHelper::{FreeMibTable, GetIfTable2, IF_TYPE_IEEE80211, MIB_IF_ROW2, MIB_IF_TABLE2};
use windows::Win32::NetworkManagement::Ndis::IfOperStatusUp;
use windows::Win32::Storage::FileSystem::{
    BusTypeAta, BusTypeFileBackedVirtual, BusTypeNvme, BusTypeRAID, BusTypeSata, BusTypeVirtual, CreateFileW, FILE_FLAGS_AND_ATTRIBUTES,
    FILE_SHARE_READ, FILE_SHARE_WRITE, GetDriveTypeW, GetLogicalDrives, OPEN_EXISTING,
};
use windows::Win32::System::IO::DeviceIoControl;
use windows::Win32::System::Ioctl::{
    AtaDataTypeLogPage, DEVICE_SEEK_PENALTY_DESCRIPTOR, DISK_EXTENT, DISK_PERFORMANCE, GUID_DEVINTERFACE_DISK, IOCTL_DISK_PERFORMANCE,
    IOCTL_STORAGE_GET_DEVICE_NUMBER, IOCTL_STORAGE_QUERY_PROPERTY, NVMeDataTypeLogPage, PropertyStandardQuery, ProtocolTypeAta,
    ProtocolTypeNvme, STORAGE_ACCESS_ALIGNMENT_DESCRIPTOR, STORAGE_DEVICE_DESCRIPTOR, STORAGE_DEVICE_NUMBER, STORAGE_PROPERTY_ID,
    STORAGE_PROPERTY_QUERY, STORAGE_PROTOCOL_SPECIFIC_DATA, STORAGE_PROTOCOL_TYPE, StorageAccessAlignmentProperty, StorageDeviceProperty,
    StorageDeviceProtocolSpecificProperty, StorageDeviceSeekPenaltyProperty,
};
use windows::Win32::System::Power::{
    BATTERY_INFORMATION, BATTERY_IS_SHORT_TERM, BATTERY_QUERY_INFORMATION, BATTERY_SYSTEM_BATTERY, BatteryInformation,
    CallNtPowerInformation, GUID_DEVICE_BATTERY, GetDevicePowerState, IOCTL_BATTERY_QUERY_INFORMATION, IOCTL_BATTERY_QUERY_TAG,
    SYSTEM_BATTERY_STATE, SystemBatteryState,
};
use windows::Win32::System::SystemInformation::{
    GetLogicalProcessorInformationEx, GlobalMemoryStatusEx, MEMORYSTATUSEX, RelationProcessorCore,
};
use windows::Win32::System::SystemServices::LTP_PC_SMT;
use windows::Win32::System::Threading::{GetActiveProcessorGroupCount, GetSystemTimes};
use windows::Win32::System::WindowsProgramming::{DRIVE_FIXED, DRIVE_REMOVABLE, SYSTEM_PROCESSOR_PERFORMANCE_INFORMATION};
use windows::core::{BOOL, GUID, HSTRING, Owned};

/// From winioctl.h, missing in the `windows` crate.
const IOCTL_VOLUME_GET_VOLUME_DISK_EXTENTS: u32 = 0x56_0000;

#[derive(Default)]
pub struct Adapter {
    /// Stays the same across restarts.
    pub id: String,
    /// As in the Windows settings, such as "WLAN".
    pub name: String,
    pub description: String,
    pub is_connected: bool,
    pub counters: ByteCounters,
    pub packets: Packets,
    /// What was negotiated, in bits per second. None without a connection.
    pub receive_speed: Option<u64>,
    pub send_speed: Option<u64>,
    /// None for an adapter with a cable. Windows has to be asked separately for its values.
    pub wifi: Option<Wifi>,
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
    let is_connected = row.OperStatus == IfOperStatusUp;
    // Windows writes the highest number if it does not know the speed.
    let speed = |bits: u64| Some(bits).filter(|bits| is_connected && ![0, u64::MAX].contains(bits));
    Adapter {
        id: format!("{:?}", row.InterfaceGuid),
        name: text(&row.Alias),
        description: text(&row.Description),
        is_connected,
        counters: ByteCounters { received: row.InOctets, sent: row.OutOctets },
        packets: Packets {
            received: row.InUcastPkts.saturating_add(row.InNUcastPkts),
            sent: row.OutUcastPkts.saturating_add(row.OutNUcastPkts),
            received_lost: row.InDiscards,
            sent_lost: row.OutDiscards,
            received_errors: row.InErrors,
            sent_errors: row.OutErrors,
        },
        receive_speed: speed(row.ReceiveLinkSpeed),
        send_speed: speed(row.TransmitLinkSpeed),
        wifi: (row.Type == IF_TYPE_IEEE80211).then(|| Wifi { id: row.InterfaceGuid, ..Default::default() }),
    }
}

pub struct Disk {
    /// Stays the same across restarts.
    pub id: String,
    pub name: String,
    /// As in the disk management of Windows. Can be another one after a restart.
    pub number: u32,
    pub counters: ByteCounters,
}

/// Every physical disk.
pub fn disks() -> Vec<Disk> {
    interface_paths(&GUID_DEVINTERFACE_DISK).into_iter().filter_map(disk).collect()
}

/// The names under which the devices of a kind can be opened. Windows makes them from the ID of the device.
fn interface_paths(guid: &GUID) -> Vec<String> {
    let mut length = 0;
    // SAFETY: Both pointers are valid, and the buffer is passed along with its size.
    let paths = unsafe {
        if CM_Get_Device_Interface_List_SizeW(&mut length, guid, None, CM_GET_DEVICE_INTERFACE_LIST_PRESENT) != CR_SUCCESS {
            return Vec::new();
        }
        // Another device can appear in between.
        let mut paths = vec![0; length as usize + 1024];
        if CM_Get_Device_Interface_ListW(guid, None, &mut paths, CM_GET_DEVICE_INTERFACE_LIST_PRESENT) != CR_SUCCESS {
            return Vec::new();
        }
        paths
    };
    paths.split(|unit| *unit == 0).filter(|path| !path.is_empty()).map(String::from_utf16_lossy).collect()
}

fn disk(id: String) -> Option<Disk> {
    let device = open(&id, 0)?;
    // The defaults ask for the description of the device. The texts follow after the structure.
    let query = STORAGE_PROPERTY_QUERY::default();
    let mut answer = [0u8; 1024];
    ask(*device, IOCTL_STORAGE_QUERY_PROPERTY, Some(&query), &mut answer)?;
    // SAFETY: The buffer is longer than the structure, which consists of plain numbers.
    let description: STORAGE_DEVICE_DESCRIPTOR = unsafe { answer.as_ptr().cast::<STORAGE_DEVICE_DESCRIPTOR>().read_unaligned() };
    // A mounted image lies on another disk, where the same bytes count already. A storage space does count, because
    // Windows hides the disks below it.
    if [BusTypeVirtual, BusTypeFileBackedVirtual].contains(&description.BusType) {
        return None;
    }
    let mut counters = DISK_PERFORMANCE::default();
    ask(*device, IOCTL_DISK_PERFORMANCE, NOTHING, &mut counters)?;
    let mut number = STORAGE_DEVICE_NUMBER::default();
    ask(*device, IOCTL_STORAGE_GET_DEVICE_NUMBER, NOTHING, &mut number)?;
    let name = [description.VendorIdOffset, description.ProductIdOffset].map(|offset| text(&answer, offset)).join(" ");
    Some(Disk {
        id,
        name: name.trim().into(),
        number: number.DeviceNumber,
        counters: ByteCounters { received: counters.BytesRead as u64, sent: counters.BytesWritten as u64 },
    })
}

/// The text that starts at `offset`. 0 means that there is none.
fn text(answer: &[u8], offset: u32) -> String {
    let text = answer.get(offset as usize..).filter(|_| offset > 0).unwrap_or_default();
    String::from_utf8_lossy(text.split(|byte| *byte == 0).next().unwrap_or_default()).trim().into()
}

/// One bit for each drive letter in use.
pub fn present_letters() -> u32 {
    // SAFETY: Plain call.
    unsafe { GetLogicalDrives() }
}

/// The drive letters of each disk, by its number.
pub fn drive_letters() -> Vec<(u32, char)> {
    /// VOLUME_DISK_EXTENTS with room for more than one disk.
    #[repr(C)]
    #[derive(Default)]
    struct Extents {
        count: u32,
        list: [DISK_EXTENT; 32],
    }
    let present = present_letters();
    let mut letters = Vec::new();
    for letter in ('A'..='Z').enumerate().filter(|(bit, _)| present >> bit & 1 == 1).map(|(_, letter)| letter) {
        // SAFETY: The name is valid. A network drive is left alone because it can take long to answer.
        if ![DRIVE_FIXED, DRIVE_REMOVABLE].contains(&unsafe { GetDriveTypeW(&HSTRING::from(format!(r"{letter}:\"))) }) {
            continue;
        }
        let mut extents = Extents::default();
        if let Some(volume) = open(&format!(r"\\.\{letter}:"), 0)
            && ask(*volume, IOCTL_VOLUME_GET_VOLUME_DISK_EXTENTS, NOTHING, &mut extents).is_some()
        {
            letters.extend(extents.list.iter().take(extents.count as usize).map(|extent| (extent.DiskNumber, letter)));
        }
    }
    letters.sort();
    letters.dedup();
    letters
}

/// How a drive is asked about its condition.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Protocol {
    Nvme,
    /// A hard disk or an SSD at a SATA port. `sector` is the size of its blocks in bytes.
    Ata {
        rotates: bool,
        sector: u64,
    },
    /// Cannot be asked, for example through USB.
    Other,
}

pub fn protocol(id: &str) -> Protocol {
    let Some(device) = open(id, 0) else { return Protocol::Other };
    fn property<T: Default>(device: HANDLE, id: STORAGE_PROPERTY_ID) -> Option<T> {
        let query = STORAGE_PROPERTY_QUERY { PropertyId: id, ..Default::default() };
        let mut answer = T::default();
        ask(device, IOCTL_STORAGE_QUERY_PROPERTY, Some(&query), &mut answer)?;
        Some(answer)
    }
    let Some(description) = property::<STORAGE_DEVICE_DESCRIPTOR>(*device, StorageDeviceProperty) else { return Protocol::Other };
    match description.BusType {
        // Drivers for RAID also pass it on for a single drive.
        bus if bus == BusTypeNvme || bus == BusTypeRAID => Protocol::Nvme,
        bus if bus == BusTypeSata || bus == BusTypeAta => {
            let penalty = property::<DEVICE_SEEK_PENALTY_DESCRIPTOR>(*device, StorageDeviceSeekPenaltyProperty);
            let alignment = property::<STORAGE_ACCESS_ALIGNMENT_DESCRIPTOR>(*device, StorageAccessAlignmentProperty);
            Protocol::Ata {
                rotates: penalty.is_none_or(|penalty| penalty.IncursSeekPenalty != 0),
                sector: alignment.map(|alignment| alignment.BytesPerLogicalSector.into()).filter(|size| *size > 0).unwrap_or(512),
            }
        }
        _ => Protocol::Other,
    }
}

/// What a drive tells about itself at once.
pub type Page = [u8; 512];

pub fn nvme_health(id: &str) -> Option<Page> {
    const HEALTH: u32 = 2;
    log_page(id, ProtocolTypeNvme, NVMeDataTypeLogPage.0 as u32, HEALTH, 0)
}

pub fn ata_statistics(id: &str, page: u8) -> Option<Page> {
    const DEVICE_STATISTICS: u32 = 4;
    log_page(id, ProtocolTypeAta, AtaDataTypeLogPage.0 as u32, DEVICE_STATISTICS, page.into())
}

fn log_page(id: &str, protocol: STORAGE_PROTOCOL_TYPE, kind: u32, log: u32, page: u32) -> Option<Page> {
    /// STORAGE_PROPERTY_QUERY with what it has to contain for this. The answer has the same form.
    #[repr(C)]
    struct Exchange {
        header: [u32; 2],
        protocol: STORAGE_PROTOCOL_SPECIFIC_DATA,
        page: Page,
    }
    let exchange = |header| Exchange {
        header,
        protocol: STORAGE_PROTOCOL_SPECIFIC_DATA {
            ProtocolType: protocol,
            DataType: kind,
            ProtocolDataRequestValue: log,
            ProtocolDataRequestSubValue: page,
            ProtocolDataOffset: size_of::<STORAGE_PROTOCOL_SPECIFIC_DATA>() as u32,
            ProtocolDataLength: size_of::<Page>() as u32,
            ..Default::default()
        },
        page: [0; 512],
    };
    let query = exchange([StorageDeviceProtocolSpecificProperty.0 as u32, PropertyStandardQuery.0 as u32]);
    let mut answer = exchange([0, 0]);
    ask(*open(id, 0)?, IOCTL_STORAGE_QUERY_PROPERTY, Some(&query), &mut answer)?;
    Some(answer.page)
}

/// Whether a hard disk stands still.
pub fn is_asleep(id: &str) -> bool {
    let mut is_on = BOOL::from(true);
    // SAFETY: The handle and the pointer are valid.
    open(id, 0).is_some_and(|device| unsafe { GetDevicePowerState(*device, &mut is_on) }.as_bool() && !is_on.as_bool())
}

/// Opens a device. No `access` at all is enough to ask a disk or volume about itself, and needs no admin rights.
fn open(name: &str, access: u32) -> Option<Owned<HANDLE>> {
    let share = FILE_SHARE_READ | FILE_SHARE_WRITE;
    // SAFETY: The name is valid.
    unsafe {
        Some(Owned::new(CreateFileW(&HSTRING::from(name), access, share, None, OPEN_EXISTING, FILE_FLAGS_AND_ATTRIBUTES(0), None).ok()?))
    }
}

/// For `ask`, if the code alone says everything.
const NOTHING: Option<&()> = None;

/// `Q` and `T` must be plain numbers in the order that belongs to `code`.
fn ask<Q, T>(device: HANDLE, code: u32, query: Option<&Q>, answer: &mut T) -> Option<()> {
    let query_size = query.map_or(0, |query| size_of_val(query) as u32);
    let query = query.map(|query| (&raw const *query).cast::<c_void>());
    let mut length = 0;
    // SAFETY: Both buffers are valid and their sizes are passed along.
    unsafe {
        DeviceIoControl(device, code, query, query_size, Some((&raw mut *answer).cast()), size_of::<T>() as u32, Some(&mut length), None)
    }
    .ok()
}

/// Of all processors together.
pub fn cpu_ticks() -> Option<Ticks> {
    // With more than 64 processors, Windows splits them into groups, and GetSystemTimes only sees one of these.
    // SAFETY: Plain call.
    if unsafe { GetActiveProcessorGroupCount() } > 1
        && let Some(ticks) = core_ticks()
    {
        return Some(sum(&ticks));
    }
    let [mut idle, mut kernel, mut user] = [FILETIME::default(); 3];
    // SAFETY: All three pointers are valid.
    unsafe { GetSystemTimes(Some(&mut idle), Some(&mut kernel), Some(&mut user)) }.ok()?;
    let value = |time: FILETIME| u64::from(time.dwHighDateTime) << 32 | u64::from(time.dwLowDateTime);
    // The kernel time includes the idle time.
    Some(Ticks { busy: (value(kernel) + value(user)).saturating_sub(value(idle)), idle: value(idle) })
}

fn sum(ticks: &[Ticks]) -> Ticks {
    Ticks { busy: ticks.iter().map(|ticks| ticks.busy).sum(), idle: ticks.iter().map(|ticks| ticks.idle).sum() }
}

/// Of every logical processor.
pub fn core_ticks() -> Option<Vec<Ticks>> {
    // SAFETY: Plain call.
    let groups = unsafe { GetActiveProcessorGroupCount() };
    Some((0..groups).map(group_ticks).collect::<Option<Vec<_>>>()?.concat())
}

/// Whether a core runs more than one thread, so that Windows counts it several times.
pub fn has_threads() -> bool {
    let mut size = 0;
    // SAFETY: Without a buffer, it only returns the size.
    let _ = unsafe { GetLogicalProcessorInformationEx(RelationProcessorCore, None, &mut size) };
    let mut entries = vec![0u64; size.div_ceil(8) as usize];
    // SAFETY: The buffer is valid, aligned and as long as `size` says.
    if unsafe { GetLogicalProcessorInformationEx(RelationProcessorCore, Some(entries.as_mut_ptr().cast()), &mut size) }.is_err() {
        return false;
    }
    // One entry for every core. Its size is in the upper half of the first number, and the second one starts with the flags.
    let mut rest = &entries[..];
    while let [head, flags, ..] = rest {
        if flags & u64::from(LTP_PC_SMT) != 0 {
            return true;
        }
        rest = rest.get((head >> 32) as usize / 8..).filter(|_| head >> 32 >= 8).unwrap_or_default();
    }
    false
}

fn group_ticks(group: u16) -> Option<Vec<Ticks>> {
    // Missing in the `windows` crate. The first buffer holds the number of the group.
    windows::core::link!("ntdll.dll" "system" fn NtQuerySystemInformationEx(class: i32, input: *const c_void, input_size: u32, output: *mut c_void, output_size: u32, length: *mut u32) -> NTSTATUS);
    const PROCESSOR_PERFORMANCE: i32 = 8;
    // A group has at most 64 processors.
    let mut processors = [SYSTEM_PROCESSOR_PERFORMANCE_INFORMATION::default(); 64];
    let mut length = 0;
    // SAFETY: Both buffers are valid and their sizes are passed along.
    let status = unsafe {
        NtQuerySystemInformationEx(
            PROCESSOR_PERFORMANCE,
            (&raw const group).cast(),
            size_of_val(&group) as u32,
            (&raw mut processors).cast(),
            size_of_val(&processors) as u32,
            &mut length,
        )
    };
    let count = length as usize / size_of::<SYSTEM_PROCESSOR_PERFORMANCE_INFORMATION>();
    let processors = processors.get(..count).filter(|processors| status == NTSTATUS(0) && !processors.is_empty())?;
    // The kernel time includes the idle time.
    let ticks = processors.iter().map(|SYSTEM_PROCESSOR_PERFORMANCE_INFORMATION { IdleTime, KernelTime, UserTime, .. }| Ticks {
        busy: (KernelTime + UserTime - IdleTime).max(0) as u64,
        idle: *IdleTime as u64,
    });
    Some(ticks.collect())
}

/// "Used" as in the Task Manager.
pub fn memory() -> Option<Memory> {
    let mut status = MEMORYSTATUSEX { dwLength: size_of::<MEMORYSTATUSEX>() as u32, ..Default::default() };
    // SAFETY: `status` is valid and carries its size.
    unsafe { GlobalMemoryStatusEx(&mut status) }.ok()?;
    Some(Memory { used: status.ullTotalPhys.saturating_sub(status.ullAvailPhys), total: status.ullTotalPhys })
}

/// None on a device without a battery. `packs` are from `battery_packs`.
pub fn power(packs: &[Pack]) -> Option<(Power, Battery)> {
    let mut state = SYSTEM_BATTERY_STATE::default();
    // SAFETY: The output buffer is valid and its size is passed along.
    let status = unsafe {
        CallNtPowerInformation(SystemBatteryState, None, 0, Some((&raw mut state).cast()), size_of::<SYSTEM_BATTERY_STATE>() as u32)
    };
    let plugged_in = state.AcOnLine != 0;
    // The rate is a signed number in an unsigned field.
    (status == NTSTATUS(0) && state.BatteryPresent != 0)
        .then(|| (Power::new(plugged_in, state.Rate as i32), Battery::new(packs, plugged_in, state.EstimatedTime)))
}

/// The batteries of the device itself, without an uninterruptible power supply next to it.
pub fn battery_packs() -> Vec<Pack> {
    interface_paths(&GUID_DEVICE_BATTERY).iter().filter_map(|path| battery_pack(path)).collect()
}

fn battery_pack(path: &str) -> Option<Pack> {
    // Batteries only answer to someone who may read. Every user may.
    let device = open(path, GENERIC_READ.0)?;
    // How long to wait for a battery, in milliseconds.
    let wait = 0u32;
    let mut tag = 0u32;
    ask(*device, IOCTL_BATTERY_QUERY_TAG, Some(&wait), &mut tag)?;
    let query = BATTERY_QUERY_INFORMATION { BatteryTag: tag, InformationLevel: BatteryInformation, ..Default::default() };
    let mut answer = BATTERY_INFORMATION::default();
    ask(*device, IOCTL_BATTERY_QUERY_INFORMATION, Some(&query), &mut answer)?;
    let BATTERY_INFORMATION { Capabilities: kind, DesignedCapacity: designed, FullChargedCapacity: full, CycleCount: cycles, .. } = answer;
    (kind & BATTERY_SYSTEM_BATTERY != 0 && kind & BATTERY_IS_SHORT_TERM == 0).then_some(Pack { designed, full, cycles })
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
        let packs = battery_packs();
        println!("power: {:?}, {packs:?}", power(&packs));

        for adapter in adapters() {
            println!("{} {} ({}): {:?}", adapter.id, adapter.name, adapter.description, adapter.counters);
        }
    }

    /// Only PCs with more than one group use their sum, but it has to be right with a single one, too.
    #[test]
    fn processor_groups_add_up() {
        // SAFETY: Plain call.
        if unsafe { GetActiveProcessorGroupCount() } != 1 {
            return;
        }
        let (all, group) = (cpu_ticks().unwrap(), sum(&core_ticks().unwrap()));
        let share = (group.busy + group.idle) as f64 / (all.busy + all.idle) as f64;
        assert!((0.99..1.01).contains(&share), "{share}");
    }

    #[test]
    fn every_logical_processor_counts() {
        println!("threads: {}", has_threads());
        let cores = core_ticks().unwrap();
        assert_eq!(cores.len(), std::thread::available_parallelism().unwrap().get());
    }

    #[test]
    fn counters_see_what_is_written() {
        let written = || disks().iter().map(|disk| disk.counters.sent).sum::<u64>();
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

    #[test]
    fn disks_can_be_told_apart() {
        let start = std::time::Instant::now();
        let disks = disks();
        println!("disks read in {:?}", start.elapsed());
        let letters = drive_letters();
        for disk in &disks {
            println!("{}: {:?} {} {:?}", disk.number, disk.name, disk.id, disk.counters);
        }
        println!("letters: {letters:?}");
        assert!(disks.iter().all(|disk| !disk.name.is_empty()));
        assert!(disks.iter().any(|disk| letters.contains(&(disk.number, 'C'))));
        let mut ids: Vec<_> = disks.iter().map(|disk| &disk.id).collect();
        ids.sort();
        ids.dedup();
        assert_eq!(ids.len(), disks.len());
    }

    /// Needs a storage space on mounted images, so it only runs when NETMET_SPACE is its drive letter (as in CI).
    #[test]
    fn a_storage_space_counts_instead_of_the_disks_below() {
        let Some(letter) = std::env::var("NETMET_SPACE").ok().and_then(|letter| letter.chars().next()) else { return };
        let space = || {
            let letters = drive_letters();
            disks().into_iter().find(|disk| letters.contains(&(disk.number, letter))).unwrap()
        };
        let before = space().counters.sent;
        let mut file = std::fs::File::create(format!(r"{letter}:\NetMetTest")).unwrap();
        std::io::Write::write_all(&mut file, &vec![0xa5; 20_000_000]).unwrap();
        file.sync_all().unwrap();
        let after = space();
        println!("wrote 20000000 bytes, counted {} on {:?}", after.counters.sent - before, after.name);
        assert!(after.counters.sent - before >= 20_000_000);
        for path in interface_paths(&GUID_DEVINTERFACE_DISK) {
            let mut description = STORAGE_DEVICE_DESCRIPTOR::default();
            let query = STORAGE_PROPERTY_QUERY::default();
            ask(*open(&path, 0).unwrap(), IOCTL_STORAGE_QUERY_PROPERTY, Some(&query), &mut description).unwrap();
            println!("{path}: {:?}", description.BusType);
            assert_ne!(description.BusType, BusTypeFileBackedVirtual);
        }
    }

    #[test]
    fn texts_after_the_description_of_a_device() {
        let answer = b"....Msft    \0Virtual Disk    \0";
        assert_eq!([4, 13, 0, 99].map(|offset| text(answer, offset)), ["Msft", "Virtual Disk", "", ""]);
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
