//! Reads load, memory, temperature and fan of the graphics cards. Same source as the Task Manager; needs no admin rights.

use crate::measure::{Memory, busiest};
use std::collections::{HashMap, HashSet};
use windows::Wdk::Graphics::Direct3D::*;
use windows::Win32::Foundation::LUID;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Gpu {
    pub id: Id,
    pub name: String,
    /// Share of the busiest engine in use, from 0 to 1. None until there are two readings.
    pub load: Option<f64>,
    pub memory: Option<Memory>,
    /// In °C. Only there if asked for.
    pub temperature: Option<f64>,
    /// Revolutions per minute. Only there if asked for. 0 can also mean that the card has no fan or does not report it.
    pub fan: Option<f64>,
}

/// Windows gives each adapter a number until the next restart.
pub type Id = (i32, u32);

/// The name of a card, with a number if there are several of the same kind. Unlike its `Id`, it stays the same after a restart.
pub fn label(gpus: &[Gpu], index: usize) -> String {
    let name = &gpus[index].name;
    let number = gpus[..index].iter().filter(|other| other.name == *name).count();
    if number == 0 { name.clone() } else { format!("{name}#{}", number + 1) }
}

#[derive(Default)]
pub struct GpuReader {
    /// How long each engine has been running, in seconds, and when that was read. By adapter.
    previous: HashMap<Id, (Vec<f64>, f64)>,
    /// The cards that have reported a temperature so far.
    thermometers: HashSet<Id>,
}

impl GpuReader {
    /// The card with the most memory of its own comes first. `time` is in seconds.
    pub fn read(&mut self, time: f64) -> Vec<Gpu> {
        let mut previous = std::mem::take(&mut self.previous);
        let mut gpus = Vec::new();
        for adapter in Adapter::all() {
            let Some(statistics) = adapter.statistics() else { continue };
            let engines: Vec<_> = (0..statistics.NodeCount).map(|engine| adapter.running_time(engine)).collect();
            let id = adapter.id();
            let load = previous.remove(&id).and_then(|(before, then)| busiest(&before, &engines, time - then));
            self.previous.insert(id, (engines, time));

            let size = adapter.memory_size();
            let gpu =
                Gpu { id, name: adapter.name(), load, memory: adapter.memory(statistics.NbSegments, &size), temperature: None, fan: None };
            gpus.push((size.DedicatedVideoMemorySize, gpu));
        }
        gpus.sort_by_key(|(size, _)| std::cmp::Reverse(*size));
        gpus.into_iter().map(|(_, gpu)| gpu).collect()
    }

    /// Windows keeps the other values itself, but asks the driver for these. That might wake a card that sleeps to save
    /// the battery, so it is for when someone looks at them.
    pub fn read_sensors(&mut self, gpus: &mut [Gpu]) {
        for adapter in Adapter::all() {
            let id = adapter.id();
            if let Some(gpu) = gpus.iter_mut().find(|gpu| gpu.id == id) {
                (gpu.temperature, gpu.fan) = adapter.sensors();
                self.thermometers.extend(gpu.temperature.map(|_| id));
            }
        }
    }

    pub fn has_thermometer(&self, gpu: &Gpu) -> bool {
        self.thermometers.contains(&gpu.id)
    }
}

/// Closed again after each reading, so that NetMet never keeps an external card from being unplugged.
struct Adapter {
    handle: u32,
    luid: LUID,
}

impl Drop for Adapter {
    fn drop(&mut self) {
        // SAFETY: The handle comes from D3DKMTEnumAdapters2.
        let _ = unsafe { D3DKMTCloseAdapter(&D3DKMT_CLOSEADAPTER { hAdapter: self.handle }) };
    }
}

impl Adapter {
    /// Every adapter that draws in hardware.
    fn all() -> Vec<Self> {
        let mut list = vec![D3DKMT_ADAPTERINFO::default(); 32];
        let mut request = D3DKMT_ENUMADAPTERS2 { NumAdapters: list.len() as u32, pAdapters: list.as_mut_ptr() };
        // SAFETY: The list is as long as `NumAdapters` says.
        if unsafe { D3DKMTEnumAdapters2(&mut request) }.is_err() {
            return Vec::new();
        }
        list.truncate(request.NumAdapters as usize);
        let adapters = list.into_iter().map(|info| Self { handle: info.hAdapter, luid: info.AdapterLuid });
        adapters.filter(Self::is_hardware).collect()
    }

    fn is_hardware(&self) -> bool {
        const RENDERS: u32 = 1 << 0;
        const SOFTWARE: u32 = 1 << 2;
        // SAFETY: Every bit pattern is a valid number.
        self.query::<D3DKMT_ADAPTERTYPE>(KMTQAITYPE_ADAPTERTYPE)
            .is_some_and(|kind| unsafe { kind.Anonymous.Value } & (RENDERS | SOFTWARE) == RENDERS)
    }

    fn id(&self) -> Id {
        (self.luid.HighPart, self.luid.LowPart)
    }

    /// `T` must be the structure that belongs to `kind`.
    fn query<T: Default>(&self, kind: KMTQUERYADAPTERINFOTYPE) -> Option<T> {
        let mut data = T::default();
        let mut request = D3DKMT_QUERYADAPTERINFO {
            hAdapter: self.handle,
            Type: kind,
            pPrivateDriverData: (&raw mut data).cast(),
            PrivateDriverDataSize: size_of::<T>() as u32,
        };
        // SAFETY: The buffer is valid and its size is passed along. All these structures consist of plain numbers.
        unsafe { D3DKMTQueryAdapterInfo(&mut request) }.is_ok().then_some(data)
    }

    fn name(&self) -> String {
        let text = self.query::<D3DKMT_ADAPTERREGISTRYINFO>(KMTQAITYPE_ADAPTERREGISTRYINFO).unwrap_or_default().AdapterString;
        String::from_utf16_lossy(text.split(|unit| *unit == 0).next().unwrap_or_default())
    }

    /// Temperature and speed of the fan.
    fn sensors(&self) -> (Option<f64>, Option<f64>) {
        const FASTEST: u32 = 30_000;
        let Some(data) = self.query::<D3DKMT_ADAPTER_PERFDATA>(KMTQAITYPE_ADAPTERPERFDATA) else { return (None, None) };
        // In tenths of a degree. Zero means that the driver does not report it.
        let temperature = (data.Temperature > 0).then(|| f64::from(data.Temperature) / 10.0);
        (temperature, (data.FanRPM < FASTEST).then(|| data.FanRPM.into()))
    }

    fn memory_size(&self) -> D3DKMT_SEGMENTSIZEINFO {
        self.query(KMTQAITYPE_GETSEGMENTSIZE).unwrap_or_default()
    }

    fn ask(&self, kind: D3DKMT_QUERYSTATISTICS_TYPE, about: D3DKMT_QUERYSTATISTICS_0) -> Option<D3DKMT_QUERYSTATISTICS_RESULT> {
        let mut request = D3DKMT_QUERYSTATISTICS { Type: kind, AdapterLuid: self.luid, Anonymous: about, ..Default::default() };
        // SAFETY: Windows writes the result into the same structure, although the binding calls it constant.
        unsafe { D3DKMTQueryStatistics(&raw mut request) }.is_ok().then_some(request.QueryResult)
    }

    fn statistics(&self) -> Option<D3DKMT_QUERYSTATISTICS_ADAPTER_INFORMATION> {
        let result = self.ask(D3DKMT_QUERYSTATISTICS_ADAPTER, Default::default())?;
        // SAFETY: This is the part that belongs to the question.
        Some(unsafe { result.AdapterInformation })
    }

    fn running_time(&self, engine: u32) -> f64 {
        let about = D3DKMT_QUERYSTATISTICS_0 { QueryNode: D3DKMT_QUERYSTATISTICS_QUERY_NODE { NodeId: engine } };
        // SAFETY: This is the part that belongs to the question. The time is in units of 100 ns.
        self.ask(D3DKMT_QUERYSTATISTICS_NODE, about)
            .map_or(0.0, |result| unsafe { result.NodeInformation.GlobalInformation.RunningTime } as f64 / 1e7)
    }

    /// Processors with built-in graphics set aside little or no memory for it and use the RAM instead. Then both count.
    fn memory(&self, segments: u32, size: &D3DKMT_SEGMENTSIZEINFO) -> Option<Memory> {
        const LITTLE: u64 = 1 << 30;
        let (mut own, mut shared) = (0, 0);
        for segment in 0..segments {
            let about = D3DKMT_QUERYSTATISTICS_0 { QuerySegment: D3DKMT_QUERYSTATISTICS_QUERY_SEGMENT { SegmentId: segment } };
            // SAFETY: This is the part that belongs to the question.
            let segment = unsafe { self.ask(D3DKMT_QUERYSTATISTICS_SEGMENT, about)?.SegmentInformation };
            *if segment.Aperture == 0 { &mut own } else { &mut shared } += segment.BytesResident;
        }
        let memory = if size.DedicatedVideoMemorySize >= LITTLE {
            Memory { used: own, total: size.DedicatedVideoMemorySize }
        } else {
            Memory { used: own + shared, total: size.DedicatedVideoMemorySize + size.SharedSystemMemorySize }
        };
        (memory.total > 0).then_some(memory)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Virtual machines usually have no graphics card. Then this only shows that nothing breaks.
    #[test]
    fn live_values_are_plausible() {
        let mut reader = GpuReader::default();
        let start = std::time::Instant::now();
        assert!(reader.read(0.0).iter().all(|gpu| gpu.load.is_none()));
        std::thread::sleep(std::time::Duration::from_secs(1));
        let mut gpus = reader.read(start.elapsed().as_secs_f64());
        reader.read_sensors(&mut gpus);
        for gpu in gpus {
            println!("{gpu:?}");
            assert_eq!(reader.has_thermometer(&gpu), gpu.temperature.is_some());
            assert!(gpu.load.is_some_and(|load| (0.0..=1.0).contains(&load)));
            assert!(gpu.temperature.is_none_or(|degrees| (0.0..150.0).contains(&degrees)));
        }
    }
}
