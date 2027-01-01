//! How well the network adapters work: packets that were lost or broken, and for Wi-Fi the signal and what had to be sent again.

use crate::sources::Adapter;
use std::collections::HashMap;
use std::ffi::c_void;
use std::rc::Rc;
use windows::Win32::Foundation::HANDLE;
use windows::Win32::NetworkManagement::WiFi::{
    WLAN_INTF_OPCODE, WLAN_PHY_FRAME_STATISTICS, WLAN_STATISTICS, wlan_intf_opcode_rssi, wlan_intf_opcode_statistics,
};
use windows::Win32::System::LibraryLoader::{GetProcAddress, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW};
use windows::core::{GUID, s, w};

/// Packets since the adapter has started, as Windows counts them.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Packets {
    pub received: u64,
    pub sent: u64,
    /// Thrown away although nothing was wrong with them, for example because there was no memory left.
    pub received_lost: u64,
    pub sent_lost: u64,
    pub received_errors: u64,
    pub sent_errors: u64,
}

/// Frames that a Wi-Fi adapter has sent since it has started.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Frames {
    pub sent: u64,
    /// How many of them needed more than one attempt.
    pub repeated: u64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Wifi {
    pub id: GUID,
    /// In dBm.
    pub signal: Option<f64>,
    /// None if the driver does not count them.
    pub frames: Option<Frames>,
}

/// What happened on one adapter since the sample before. Small, because there are thousands.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct LinkSample {
    /// The `id` of the adapter.
    pub id: Rc<str>,
    /// Seven days can have more of them than 32 bits hold.
    pub packets: u64,
    pub lost: u32,
    pub errors: u32,
    pub frames: u64,
    pub repeated: Option<u32>,
    pub signal: Option<f32>,
}

impl LinkSample {
    /// The share of the packets that were lost. Without any packets, none were.
    pub fn loss(&self) -> f64 {
        f64::from(self.lost) / (self.packets as f64 + f64::from(self.lost)).max(1.0)
    }

    pub fn repetition(&self) -> Option<f64> {
        self.repeated.map(|repeated| (f64::from(repeated) / (self.frames as f64).max(1.0)).min(1.0))
    }

    /// Several samples of the same adapter as one: everything that happened, and the average signal.
    pub fn sum<'a>(samples: impl Iterator<Item = &'a LinkSample>) -> Option<LinkSample> {
        let (mut sum, mut signals): (Option<LinkSample>, (f32, f32)) = (None, (0.0, 0.0));
        for sample in samples {
            let sum = sum.get_or_insert_with(|| LinkSample { id: sample.id.clone(), ..Default::default() });
            sum.packets = sum.packets.saturating_add(sample.packets);
            sum.lost = sum.lost.saturating_add(sample.lost);
            sum.errors = sum.errors.saturating_add(sample.errors);
            sum.frames = sum.frames.saturating_add(sample.frames);
            if let Some(repeated) = sample.repeated {
                sum.repeated = Some(sum.repeated.unwrap_or(0).saturating_add(repeated));
            }
            if let Some(signal) = sample.signal {
                signals = (signals.0 + signal, signals.1 + 1.0);
            }
        }
        if let Some(sum) = &mut sum {
            sum.signal = (signals.1 > 0.0).then(|| signals.0 / signals.1);
        }
        sum
    }
}

/// Turns successive counter readings into what happened in between.
#[derive(Default)]
pub struct LinkMeter(HashMap<String, (Rc<str>, Packets, Option<Frames>)>);

impl LinkMeter {
    /// One sample for every connected adapter.
    pub fn update(&mut self, adapters: &[Adapter]) -> Vec<LinkSample> {
        adapters.iter().filter(|adapter| adapter.is_connected).map(|adapter| self.sample(adapter)).collect()
    }

    fn sample(&mut self, Adapter { id, packets: now, wifi, .. }: &Adapter) -> LinkSample {
        let frames = wifi.and_then(|wifi| wifi.frames);
        let signal = wifi.and_then(|wifi| wifi.signal).map(|signal| signal as f32);
        // An adapter that just appeared has no baseline yet.
        let known = self.0.entry(id.clone()).or_insert_with(|| (id.as_str().into(), *now, frames));
        let (id, before, frames_before) = known.clone();
        (known.1, known.2) = (*now, frames.or(frames_before));
        // A smaller value means the counter was reset.
        let gain = |value: fn(&Packets) -> u64| small(value(now).saturating_sub(value(&before)));
        let sent = frames.map(|now| {
            let before = frames_before.unwrap_or(now);
            (small(now.sent.saturating_sub(before.sent)), small(now.repeated.saturating_sub(before.repeated)))
        });
        LinkSample {
            id,
            packets: u64::from(gain(|packets| packets.received)) + u64::from(gain(|packets| packets.sent)),
            lost: gain(|packets| packets.received_lost).saturating_add(gain(|packets| packets.sent_lost)),
            errors: gain(|packets| packets.received_errors).saturating_add(gain(|packets| packets.sent_errors)),
            frames: sent.map_or(0, |sent| sent.0.into()),
            repeated: sent.map(|sent| sent.1),
            signal,
        }
    }
}

fn small(count: u64) -> u32 {
    count.try_into().unwrap_or(u32::MAX)
}

type OpenHandle = unsafe extern "system" fn(u32, *const c_void, *mut u32, *mut HANDLE) -> u32;
type CloseHandle = unsafe extern "system" fn(HANDLE, *const c_void) -> u32;
type QueryInterface =
    unsafe extern "system" fn(HANDLE, *const GUID, WLAN_INTF_OPCODE, *const c_void, *mut u32, *mut *mut c_void, *mut i32) -> u32;
type FreeMemory = unsafe extern "system" fn(*const c_void);

/// The functions of Windows for Wi-Fi. Windows Server can lack their library, and then NetMet would not even start if it was
/// linked to it.
#[derive(Clone, Copy)]
struct Library {
    open: OpenHandle,
    close: CloseHandle,
    query: QueryInterface,
    free: FreeMemory,
}

impl Library {
    fn load() -> Option<Self> {
        // SAFETY: The library comes from the folder of Windows and stays loaded. The signatures are those in wlanapi.h.
        unsafe {
            let library = LoadLibraryExW(w!("wlanapi.dll"), None, LOAD_LIBRARY_SEARCH_SYSTEM32).ok()?;
            type Plain = unsafe extern "system" fn() -> isize;
            Some(Self {
                open: std::mem::transmute::<Plain, OpenHandle>(GetProcAddress(library, s!("WlanOpenHandle"))?),
                close: std::mem::transmute::<Plain, CloseHandle>(GetProcAddress(library, s!("WlanCloseHandle"))?),
                query: std::mem::transmute::<Plain, QueryInterface>(GetProcAddress(library, s!("WlanQueryInterface"))?),
                free: std::mem::transmute::<Plain, FreeMemory>(GetProcAddress(library, s!("WlanFreeMemory"))?),
            })
        }
    }
}

/// Asks Windows about its Wi-Fi adapters. Only for values that say nothing about the networks nearby, because for those
/// Windows asks the user for access to the location.
#[derive(Default)]
pub struct WifiReader {
    /// None inside if there is no such library.
    library: Option<Option<Library>>,
    connection: Option<Connection>,
}

struct Connection {
    library: Library,
    handle: HANDLE,
}

impl Drop for Connection {
    fn drop(&mut self) {
        // SAFETY: The handle comes from WlanOpenHandle.
        unsafe { (self.library.close)(self.handle, std::ptr::null()) };
    }
}

impl WifiReader {
    pub fn read(&mut self, id: GUID) -> Wifi {
        let nothing = Wifi { id, signal: None, frames: None };
        if self.connection.is_none() {
            let Some(library) = *self.library.get_or_insert_with(Library::load) else { return nothing };
            self.connection = Connection::new(library);
        }
        let Some(connection) = &self.connection else { return nothing };
        let wifi = Wifi { id, signal: connection.signal(&id), frames: connection.frames(&id) };
        if wifi == nothing {
            // The service may have been restarted. The next time starts anew.
            self.connection = None;
        }
        wifi
    }
}

impl Connection {
    fn new(library: Library) -> Option<Self> {
        let (mut version, mut handle) = (0, HANDLE::default());
        // SAFETY: Both pointers are valid. 2 is the version since Windows Vista.
        let result = unsafe { (library.open)(2, std::ptr::null(), &mut version, &mut handle) };
        (result == 0).then_some(Self { library, handle })
    }

    /// Calls `read` with the answer and its length.
    fn query<T>(&self, id: &GUID, what: WLAN_INTF_OPCODE, read: impl FnOnce(*const c_void, usize) -> Option<T>) -> Option<T> {
        let (mut length, mut data, mut kind) = (0, std::ptr::null_mut(), 0);
        // SAFETY: All pointers are valid. On success, `data` has `length` bytes, which are freed after they have been read.
        unsafe {
            if (self.library.query)(self.handle, id, what, std::ptr::null(), &mut length, &mut data, &mut kind) != 0 || data.is_null() {
                return None;
            }
            let value = read(data, length as usize);
            (self.library.free)(data);
            value
        }
    }

    fn signal(&self, id: &GUID) -> Option<f64> {
        let signal = self.query(id, wlan_intf_opcode_rssi, |data, length| {
            // SAFETY: The answer is a LONG.
            (length >= size_of::<i32>()).then(|| unsafe { data.cast::<i32>().read_unaligned() })
        });
        // Anything else is not a signal.
        signal.filter(|signal| (-120..0).contains(signal)).map(f64::from)
    }

    fn frames(&self, id: &GUID) -> Option<Frames> {
        self.query(id, wlan_intf_opcode_statistics, |data, length| {
            let start = std::mem::offset_of!(WLAN_STATISTICS, PhyCounters);
            if length < start {
                return None;
            }
            // SAFETY: The answer reaches at least up to the list, and only whole entries within it are read.
            let list: Vec<WLAN_PHY_FRAME_STATISTICS> = unsafe {
                let count = data.byte_add(std::mem::offset_of!(WLAN_STATISTICS, dwNumberOfPhys)).cast::<u32>().read_unaligned();
                let count = (count as usize).min((length - start) / size_of::<WLAN_PHY_FRAME_STATISTICS>());
                let first = data.byte_add(start).cast::<WLAN_PHY_FRAME_STATISTICS>();
                (0..count).map(|index| first.add(index).read_unaligned()).collect()
            };
            total(list.iter().map(|radio| (radio.ullTransmittedFrameCount, radio.ullRetryCount)))
        })
    }
}

/// Sent and repeated frames of all radio modes together. None if the driver counts nothing.
fn total(radios: impl Iterator<Item = (u64, u64)>) -> Option<Frames> {
    /// DOT11_STAT_UNKNOWN from windot11.h.
    const UNKNOWN: u64 = u64::MAX;
    let known = radios.filter(|(sent, repeated)| *sent != UNKNOWN && *repeated != UNKNOWN);
    let frames = known.fold(Frames::default(), |sum, (sent, repeated)| Frames {
        sent: sum.sent.saturating_add(sent),
        repeated: sum.repeated.saturating_add(repeated),
    });
    (frames != Frames::default()).then_some(frames)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn adapter(packets: Packets, wifi: Option<Wifi>) -> Adapter {
        Adapter { id: "a".into(), is_connected: true, packets, wifi, ..Default::default() }
    }

    #[test]
    fn only_what_happened_in_between_counts() {
        let mut meter = LinkMeter::default();
        let before = Packets { received: 1000, sent: 500, received_lost: 7, sent_lost: 1, received_errors: 3, sent_errors: 0 };
        let first = &meter.update(&[adapter(before, None)])[0];
        assert_eq!((first.packets, first.lost, first.errors, first.repeated, first.loss()), (0, 0, 0, None, 0.0));
        let now = Packets { received: 1060, sent: 535, received_lost: 10, sent_lost: 3, received_errors: 3, sent_errors: 2 };
        let second = &meter.update(&[adapter(now, None)])[0];
        assert_eq!((second.packets, second.lost, second.errors, second.loss()), (95, 5, 2, 0.05));
        let reset = &meter.update(&[adapter(Packets::default(), None)])[0];
        assert_eq!((reset.packets, reset.lost, reset.errors), (0, 0, 0));
        assert!(meter.update(&[Adapter { is_connected: false, ..adapter(now, None) }]).is_empty());
    }

    #[test]
    fn repeated_frames_are_a_share_of_those_sent() {
        let mut meter = LinkMeter::default();
        let wifi = |sent, repeated| Some(Wifi { signal: Some(-58.0), frames: Some(Frames { sent, repeated }), ..Default::default() });
        let mut update = |wifi| meter.update(&[adapter(Packets::default(), wifi)]).remove(0);
        assert_eq!(update(wifi(1000, 100)).repetition(), Some(0.0));
        let sample = update(wifi(1200, 150));
        assert_eq!((sample.repetition(), sample.signal), (Some(0.25), Some(-58.0)));
        assert_eq!(update(Some(Wifi::default())).repetition(), None);
        assert_eq!(update(wifi(1300, 150)).frames, 100, "what was missed in between still counts");
    }

    #[test]
    fn a_sum_has_all_counts_and_the_average_signal() {
        let sample = |lost, repeated, signal| LinkSample {
            id: "a".into(),
            packets: u64::from(100 - lost),
            lost,
            frames: 10,
            repeated,
            signal,
            errors: 1,
        };
        let samples = [sample(1, Some(2), Some(-50.0)), sample(3, None, None), sample(0, Some(1), Some(-60.0))];
        let sum = LinkSample::sum(samples.iter()).unwrap();
        assert_eq!((sum.packets, sum.lost, sum.errors, sum.repeated, sum.signal), (296, 4, 3, Some(3), Some(-55.0)));
        assert_eq!(LinkSample::sum([].iter()), None);
    }

    #[test]
    fn a_driver_that_counts_nothing_reports_nothing() {
        assert_eq!(total([(0, 0), (0, 0)].into_iter()), None);
        assert_eq!(total([(u64::MAX, u64::MAX)].into_iter()), None);
        assert_eq!(total([(100, 5), (u64::MAX, 3), (20, 0)].into_iter()), Some(Frames { sent: 120, repeated: 5 }));
    }

    #[test]
    fn windows_can_be_asked_without_wifi() {
        assert_eq!(WifiReader::default().read(GUID::from_u128(1)), Wifi { id: GUID::from_u128(1), ..Default::default() });
    }
}
