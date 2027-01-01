//! The last seven days of every device for the panel: every sample of the last hour, and before that one average for each minute.
//! archive.rs keeps those of the minutes for the next start. The display in the taskbar has its own, shorter memory in measure.rs.

use crate::gpu::Id;
use crate::links::LinkSample;
use crate::look::TimeRange;
use crate::measure::Rate;
use std::collections::VecDeque;
use std::rc::Rc;

/// How much is kept of the samples, in seconds: an hour, and a little more so that the average at its start does not change.
const KEPT: f64 = 3630.0;
/// The same for the minutes: seven days.
pub const KEPT_MINUTES: f64 = 7.0 * 86_400.0 + 4100.0;
pub const MINUTE: f64 = 60.0;
/// Enough for that at the fastest rate. Only a limit, normally the time decides.
const CAPACITY: usize = 7300;
/// Points further apart belong to different curves, for example after sleep. The slowest rate has 10 seconds.
const GAP: f64 = 15.0;
/// How many averages a long range has.
const POINTS: f64 = 300.0;

/// Shares are from 0 to 1, temperatures in °C. None where nothing could be measured.
#[derive(Clone, Debug, Default)]
pub struct Sample {
    /// In seconds, as in `App::start`.
    pub time: f64,
    /// How many seconds it stands for if it is an average that was stored. 0 for a single reading.
    pub span: f64,
    /// The lowest and highest single readings of such an average.
    pub extremes: Option<Box<Extremes>>,
    pub network: Option<Rate>,
    /// One for every connected network adapter.
    pub links: Vec<LinkSample>,
    pub disk: Option<Rate>,
    pub cpu: Option<f64>,
    /// Loads in the order of Windows, empty if unknown. An hour has thousands of them, so they are small.
    pub cores: Vec<f32>,
    pub cpu_temperature: Option<f64>,
    pub package_temperature: Option<f64>,
    /// Revolutions per minute, each at the `place` of its fan. NaN where nothing could be measured.
    pub fans: Vec<f32>,
    /// In °C, each at the place of its drive in `Drives`. NaN where nothing could be measured.
    pub drives: Vec<f32>,
    pub memory: Option<f64>,
    /// One temperature per memory module, None for one without a sensor. Small for the same reason as the cores.
    pub modules: Vec<Option<f32>>,
    pub gpus: Vec<GpuSample>,
    /// Watts out of or into the battery, never negative.
    pub power: Option<f64>,
}

#[derive(Clone, Debug, Default)]
pub struct GpuSample {
    pub id: Id,
    pub load: Option<f64>,
    pub memory: Option<f64>,
    pub temperature: Option<f64>,
}

/// The average of the values that are there.
fn mean(values: impl Iterator<Item = Option<f64>>) -> Option<f64> {
    let (count, sum) = values.flatten().fold((0.0, 0.0), |(count, sum), value| (count + 1.0, sum + value));
    (count > 0.0).then(|| sum / count)
}

fn mean_rate(rates: impl Iterator<Item = Option<Rate>> + Clone) -> Option<Rate> {
    let part = |value: fn(Rate) -> f64| mean(rates.clone().map(|rate| rate.map(value)));
    Some(Rate { download: part(|rate| rate.download)?, upload: part(|rate| rate.upload)? })
}

impl Sample {
    pub fn fan(&self, place: usize) -> Option<f64> {
        self.fans.get(place).filter(|speed| !speed.is_nan()).map(|speed| f64::from(*speed))
    }

    pub fn drive(&self, place: usize) -> Option<f64> {
        self.drives.get(place).filter(|celsius| !celsius.is_nan()).map(|celsius| f64::from(*celsius))
    }

    /// `samples` must not be empty.
    fn average(samples: &[&Sample]) -> Sample {
        if let [only] = samples {
            return (*only).clone();
        }
        let of = |value: fn(&Sample) -> Option<f64>| mean(samples.iter().map(|sample| value(sample)));
        let gpus = gpu_ids(samples).into_iter().map(|id| {
            let of = |value: fn(&GpuSample) -> Option<f64>| {
                mean(samples.iter().flat_map(|sample| &sample.gpus).filter(|gpu| gpu.id == id).map(value))
            };
            GpuSample { id, load: of(|gpu| gpu.load), memory: of(|gpu| gpu.memory), temperature: of(|gpu| gpu.temperature) }
        });
        let core = |index: usize| mean(samples.iter().map(|sample| sample.cores.get(index).map(|load| f64::from(*load))));
        let count = samples.iter().map(|sample| sample.cores.len()).max().unwrap_or(0);
        let module = |index: usize| mean(samples.iter().map(|sample| sample.module(index))).map(|celsius| celsius as f32);
        let fans = (0..samples.iter().map(|sample| sample.fans.len()).max().unwrap_or(0))
            .map(|place| mean(samples.iter().map(|sample| sample.fan(place))).map_or(f32::NAN, |speed| speed as f32));
        let drives = (0..samples.iter().map(|sample| sample.drives.len()).max().unwrap_or(0))
            .map(|place| mean(samples.iter().map(|sample| sample.drive(place))).map_or(f32::NAN, |celsius| celsius as f32));
        Sample {
            time: of(|sample| Some(sample.time)).unwrap_or_default(),
            span: samples.iter().map(|sample| sample.span).fold(0.0, f64::max),
            extremes: None,
            network: mean_rate(samples.iter().map(|sample| sample.network)),
            links: link_ids(samples).iter().filter_map(|id| LinkSample::sum(samples.iter().filter_map(|sample| sample.link(id)))).collect(),
            disk: mean_rate(samples.iter().map(|sample| sample.disk)),
            cpu: of(|sample| sample.cpu),
            cores: (0..count).filter_map(core).map(|load| load as f32).collect(),
            cpu_temperature: of(|sample| sample.cpu_temperature),
            package_temperature: of(|sample| sample.package_temperature),
            fans: fans.collect(),
            drives: drives.collect(),
            memory: of(|sample| sample.memory),
            modules: (0..module_count(samples)).map(module).collect(),
            gpus: gpus.collect(),
            power: of(|sample| sample.power),
        }
    }

    /// What happened on this network adapter.
    pub fn link(&self, id: &str) -> Option<&LinkSample> {
        self.links.iter().find(|link| *link.id == *id)
    }

    /// The temperature of this memory module.
    pub fn module(&self, index: usize) -> Option<f64> {
        self.modules.get(index).copied().flatten().map(f64::from)
    }
}

/// Every network adapter in the samples, once.
fn link_ids(samples: &[&Sample]) -> Vec<Rc<str>> {
    let mut ids: Vec<Rc<str>> = Vec::new();
    for link in samples.iter().flat_map(|sample| &sample.links) {
        if !ids.contains(&link.id) {
            ids.push(link.id.clone());
        }
    }
    ids
}

fn module_count(samples: &[&Sample]) -> usize {
    samples.iter().map(|sample| sample.modules.len()).max().unwrap_or(0)
}

/// The lowest and the highest one of some values.
pub type Bounds = Option<(f64, f64)>;

fn bounds(all: impl Iterator<Item = Bounds>) -> Bounds {
    all.flatten().reduce(|(lowest, highest), (low, high)| (lowest.min(low), highest.max(high)))
}

/// Those of a single reading.
fn single(value: Option<f64>) -> Bounds {
    value.filter(|value| value.is_finite()).map(|value| (value, value))
}

/// The lowest and highest single readings of a range. Averages would hide short peaks.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Extremes {
    pub upload: Bounds,
    pub download: Bounds,
    /// Both directions together. Their extremes can be at different times, so it is not the sum of those.
    pub traffic: Bounds,
    pub read: Bounds,
    pub written: Bounds,
    pub cpu: Bounds,
    pub cpu_temperature: Bounds,
    pub package_temperature: Bounds,
    pub memory: Bounds,
    /// Of the temperature of every memory module.
    pub modules: Vec<Bounds>,
    pub gpus: Vec<GpuExtremes>,
    pub power: Bounds,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct GpuExtremes {
    pub id: Id,
    pub load: Bounds,
    pub memory: Bounds,
    pub temperature: Bounds,
}

/// Every graphics card in the samples, once.
fn gpu_ids(samples: &[&Sample]) -> Vec<Id> {
    let mut ids: Vec<Id> = Vec::new();
    for gpu in samples.iter().flat_map(|sample| &sample.gpus) {
        if !ids.contains(&gpu.id) {
            ids.push(gpu.id);
        }
    }
    ids
}

impl Extremes {
    fn new(samples: &[&Sample]) -> Self {
        // An average knows the extremes of its readings.
        let of = |value: fn(&Sample) -> Option<f64>, known: fn(&Extremes) -> Bounds| {
            bounds(samples.iter().map(|sample| sample.extremes.as_deref().map_or_else(|| single(value(sample)), known)))
        };
        let gpus = gpu_ids(samples).into_iter().map(|id| {
            let of = |value: fn(&GpuSample) -> Option<f64>, known: fn(&GpuExtremes) -> Bounds| {
                bounds(samples.iter().map(|sample| match &sample.extremes {
                    Some(extremes) => extremes.gpus.iter().find(|gpu| gpu.id == id).and_then(known),
                    None => single(sample.gpus.iter().find(|gpu| gpu.id == id).and_then(value)),
                }))
            };
            GpuExtremes {
                id,
                load: of(|gpu| gpu.load, |gpu| gpu.load),
                memory: of(|gpu| gpu.memory, |gpu| gpu.memory),
                temperature: of(|gpu| gpu.temperature, |gpu| gpu.temperature),
            }
        });
        let module = |index: usize| {
            bounds(samples.iter().map(|sample| match &sample.extremes {
                Some(extremes) => extremes.modules.get(index).copied().flatten(),
                None => single(sample.module(index)),
            }))
        };
        Self {
            upload: of(|sample| sample.network.map(|rate| rate.upload), |known| known.upload),
            download: of(|sample| sample.network.map(|rate| rate.download), |known| known.download),
            traffic: of(|sample| sample.network.map(|rate| rate.total()), |known| known.traffic),
            read: of(|sample| sample.disk.map(|rate| rate.download), |known| known.read),
            written: of(|sample| sample.disk.map(|rate| rate.upload), |known| known.written),
            cpu: of(|sample| sample.cpu, |known| known.cpu),
            cpu_temperature: of(|sample| sample.cpu_temperature, |known| known.cpu_temperature),
            package_temperature: of(|sample| sample.package_temperature, |known| known.package_temperature),
            memory: of(|sample| sample.memory, |known| known.memory),
            modules: (0..module_count(samples)).map(module).collect(),
            gpus: gpus.collect(),
            power: of(|sample| sample.power, |known| known.power),
        }
    }
}

/// What the panel shows of the history.
pub struct Excerpt {
    /// Oldest first.
    pub samples: Vec<Sample>,
    pub range: TimeRange,
    /// Points further apart than this, in seconds, are not connected.
    pub gap: f64,
    /// Of the single readings, also where the samples are averages.
    pub extremes: Extremes,
}

impl Excerpt {
    /// Everything that happened on a network adapter in this range.
    pub fn link(&self, id: &str) -> Option<LinkSample> {
        let start = self.now() - self.range.seconds();
        LinkSample::sum(self.samples.iter().filter(|sample| sample.time >= start).filter_map(|sample| sample.link(id)))
    }

    /// Time of the newest sample.
    pub fn now(&self) -> f64 {
        self.samples.last().map_or(0.0, |sample| sample.time)
    }
}

#[derive(Default)]
pub struct History {
    /// Oldest first.
    samples: VecDeque<Sample>,
    /// One average for each minute, oldest first.
    minutes: VecDeque<Sample>,
    /// The samples of the minute that has not ended yet, and which one it is.
    unfinished: (i64, Vec<Sample>),
}

/// Removes what is older than `start`, except for the last one, so that the curves reach the left edge.
fn trim(samples: &mut VecDeque<Sample>, start: f64) {
    while samples.get(1).is_some_and(|second| second.time <= start) {
        samples.pop_front();
    }
}

/// The average of a minute, with the extremes of its readings.
fn minute(samples: &[Sample]) -> Option<Sample> {
    let samples: Vec<_> = samples.iter().collect();
    (!samples.is_empty()).then(|| Sample { span: MINUTE, extremes: Some(Box::new(Extremes::new(&samples))), ..Sample::average(&samples) })
}

impl History {
    /// Adds a sample to those of the last hour only.
    pub fn push(&mut self, sample: Sample) {
        let start = sample.time - KEPT;
        self.samples.push_back(sample);
        trim(&mut self.samples, start);
        while self.samples.len() > CAPACITY {
            self.samples.pop_front();
        }
    }

    /// Adds a sample that was taken in this minute of the clock. Returns the average of the one before when that has ended.
    pub fn record(&mut self, sample: Sample, minute: i64) -> Option<&Sample> {
        let has_ended = self.unfinished.0 != minute && self.finish_minute().is_some();
        self.unfinished.0 = minute;
        self.unfinished.1.push(sample.clone());
        self.push(sample);
        self.minutes.back().filter(|_| has_ended)
    }

    /// Ends the minute now, for example because NetMet quits.
    pub fn finish_minute(&mut self) -> Option<&Sample> {
        let finished = minute(&std::mem::take(&mut self.unfinished.1))?;
        let start = finished.time - KEPT_MINUTES;
        self.minutes.push_back(finished);
        trim(&mut self.minutes, start);
        self.minutes.back()
    }

    /// Puts stored minutes, oldest first, before everything else. Those of the last hour also continue the curves of the
    /// shorter ranges.
    pub fn restore(&mut self, mut stored: Vec<Sample>) {
        let now = self.samples.back().map_or(0.0, |sample| sample.time);
        let first = self.samples.front().map_or(0.0, |sample| sample.time);
        stored.retain(|sample| sample.time < first && sample.time > now - KEPT_MINUTES);
        for sample in stored.into_iter().rev() {
            if sample.time > now - KEPT {
                self.samples.push_front(sample.clone());
            }
            self.minutes.push_front(sample);
        }
    }

    /// The minutes including the one that has not ended yet, oldest first.
    pub fn minutes(&self) -> Vec<Sample> {
        self.minutes.iter().cloned().chain(minute(&self.unfinished.1)).collect()
    }

    /// Windows gives a graphics card a new number at every restart.
    pub fn renumber_gpu(&mut self, old: Id, new: Id) {
        for sample in self.samples.iter_mut().chain(&mut self.minutes).chain(&mut self.unfinished.1) {
            sample.gpus.iter_mut().filter(|gpu| gpu.id == old).for_each(|gpu| gpu.id = new);
            let extremes = sample.extremes.iter_mut().flat_map(|extremes| &mut extremes.gpus);
            extremes.filter(|gpu| gpu.id == old).for_each(|gpu| gpu.id = new);
        }
    }

    pub fn is_empty(&self) -> bool {
        self.samples.is_empty()
    }

    /// What the curves show of this range. A minute has every sample. Longer ranges have averages over equal parts of the
    /// time. The parts are the same from one sample to the next, so that the curves move without flickering.
    pub fn excerpt(&self, range: TimeRange) -> Excerpt {
        let part = range.seconds() / POINTS;
        let is_exact = range == TimeRange::One;
        let mut excerpt =
            Excerpt { samples: Vec::new(), range, gap: if is_exact { GAP } else { GAP.max(3.0 * part) }, extremes: Extremes::default() };
        let is_long = range.seconds() > TimeRange::Sixty.seconds();
        let unfinished = self.unfinished.1.split_last().filter(|_| is_long).and_then(|(_, others)| minute(others));
        let samples: Vec<&Sample> = if is_long {
            self.minutes.iter().chain(&unfinished).chain(self.samples.back()).collect()
        } else {
            self.samples.iter().collect()
        };
        // The newest one always stands for itself, so that the curves end at the current values.
        let Some((newest, others)) = samples.split_last() else { return excerpt };
        let start = newest.time - range.seconds();
        excerpt.extremes = Extremes::new(&samples[samples.partition_point(|sample| sample.time < start)..]);
        excerpt.samples.push((*newest).clone());
        for group in others.chunk_by(|a, b| !is_exact && (a.time / part).floor() == (b.time / part).floor()).rev() {
            let sample = Sample::average(group);
            let is_older = sample.time <= start;
            excerpt.samples.push(sample);
            // The last one before the start is needed, so that the curves reach the left edge.
            if is_older {
                break;
            }
        }
        excerpt.samples.reverse();
        // Stored minutes are further apart than samples.
        excerpt.gap = excerpt.samples.iter().map(|sample| 3.0 * sample.span).fold(excerpt.gap, f64::max);
        excerpt
    }

    /// The old rates include or lack an adapter that was just switched. The minutes keep theirs, as a switch should not cost
    /// the traffic of seven days.
    pub fn forget_network(&mut self) {
        for sample in self.samples.iter_mut().chain(&mut self.unfinished.1) {
            sample.network = None;
            if let Some(known) = &mut sample.extremes {
                (known.download, known.upload, known.traffic) = (None, None, None);
            }
        }
    }

    pub fn forget_disk(&mut self) {
        for sample in self.samples.iter_mut().chain(&mut self.unfinished.1) {
            sample.disk = None;
            if let Some(known) = &mut sample.extremes {
                (known.read, known.written) = (None, None);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::look::Choice;

    #[test]
    fn a_longer_range_loses_no_packet() {
        let mut history = History::default();
        for second in 0..=300 {
            let link = LinkSample { id: "a".into(), packets: 9, lost: 1, signal: Some(-50.0), ..Default::default() };
            history.push(Sample { time: f64::from(second), links: vec![link], ..Default::default() });
        }
        for range in [TimeRange::One, TimeRange::Five, TimeRange::Sixty] {
            let excerpt = history.excerpt(range);
            let sum = excerpt.link("a").unwrap();
            let seconds = range.seconds().min(300.0) as u32;
            assert!((seconds..=seconds + 1).contains(&sum.lost), "{range:?}: {}", sum.lost);
            assert_eq!((sum.loss(), sum.signal), (0.1, Some(-50.0)));
        }
        assert_eq!(history.excerpt(TimeRange::One).link("b"), None);
    }

    #[test]
    fn a_fan_without_a_reading_does_not_count_for_the_average() {
        let samples = [vec![1000.0, f32::NAN], vec![2000.0], vec![f32::NAN, f32::NAN]].map(|fans| Sample { fans, ..Default::default() });
        let average = Sample::average(&samples.iter().collect::<Vec<_>>());
        assert_eq!([0, 1, 2].map(|place| average.fan(place)), [Some(1500.0), None, None]);
    }

    #[test]
    fn a_drive_that_was_unplugged_does_not_count_for_the_average() {
        let samples = [vec![40.0], vec![42.0, 50.0], vec![f32::NAN, 52.0]].map(|drives| Sample { drives, ..Default::default() });
        let average = Sample::average(&samples.iter().collect::<Vec<_>>());
        assert_eq!([0, 1, 2].map(|place| average.drive(place)), [Some(41.0), Some(51.0), None]);
    }

    fn history(interval: f64, count: u32) -> History {
        let mut history = History::default();
        (0..count).for_each(|index| {
            let time = f64::from(index) * interval;
            history.push(Sample { time, cpu: Some(time), ..Default::default() });
        });
        history
    }

    #[test]
    fn a_minute_is_exact_at_every_rate() {
        for (interval, expected) in [(0.5, 121), (1.0, 61), (2.0, 31), (5.0, 13), (10.0, 7)] {
            let excerpt = history(interval, 1000).excerpt(TimeRange::One);
            assert_eq!(excerpt.samples.len(), expected, "{interval}");
            assert_eq!(excerpt.now() - excerpt.samples[0].time, 60.0);
            assert!(excerpt.samples.iter().all(|sample| sample.cpu == Some(sample.time)));
            assert_eq!(excerpt.gap, GAP);
        }
    }

    #[test]
    fn every_range_is_full_at_every_rate() {
        for interval in [0.5, 1.0, 2.0, 5.0, 10.0] {
            let history = history(interval, 9000);
            for (range, ..) in TimeRange::ALL.iter().filter(|range| range.0.minutes() <= 60) {
                let excerpt = history.excerpt(*range);
                let ages: Vec<_> = excerpt.samples.iter().map(|sample| excerpt.now() - sample.time).collect();
                assert!(ages[0] >= range.seconds() && ages[1] < range.seconds(), "{range:?} {interval}: {} {}", ages[0], ages[1]);
                assert!(ages.len() <= 304, "{range:?} {interval}: {}", ages.len());
                assert!(ages.windows(2).all(|pair| pair[0] > pair[1] && pair[0] - pair[1] <= excerpt.gap), "{range:?} {interval}");
                let newest = excerpt.samples.last().unwrap();
                assert_eq!((newest.time, newest.cpu), (8999.0 * interval, Some(8999.0 * interval)));
            }
        }
    }

    #[test]
    fn every_memory_module_has_its_own_average() {
        let sample = |time, modules: &[Option<f32>]| Sample { time, modules: modules.to_vec(), ..Default::default() };
        let samples = [sample(0.0, &[Some(40.0), None]), sample(1.0, &[Some(42.0), None, Some(50.0)]), sample(2.0, &[])];
        let samples: Vec<_> = samples.iter().collect();
        assert_eq!(Sample::average(&samples).modules, [Some(41.0), None, Some(50.0)]);
        assert_eq!(Extremes::new(&samples).modules, [Some((40.0, 42.0)), None, Some((50.0, 50.0))]);
    }

    #[test]
    fn averages_stay_the_same_while_time_goes_on() {
        let mut history = history(1.0, 5000);
        let before = history.excerpt(TimeRange::Sixty);
        history.push(Sample { time: 5000.0, cpu: Some(1e6), ..Default::default() });
        let after = history.excerpt(TimeRange::Sixty);
        let times = |excerpt: &Excerpt| excerpt.samples.iter().map(|sample| sample.time).collect::<Vec<_>>();
        let (before, after) = (times(&before), times(&after));
        // The part that is still growing and the newest one change.
        let old: Vec<_> = after[1..after.len() - 2].iter().filter(|time| !before.contains(time)).collect();
        assert!(old.is_empty(), "{old:?}");
    }

    #[test]
    fn averages_leave_out_what_is_missing() {
        let gpu = |id, load| GpuSample { id: (0, id), load, ..Default::default() };
        let rate = |download| Some(Rate { download, upload: 1.0 });
        let mut history = History::default();
        // Three seconds belong together, and the last sample stands for itself.
        history.push(Sample { time: 0.0, network: rate(2.0), cpu: Some(0.25), gpus: vec![gpu(1, Some(0.5))], ..Default::default() });
        history.push(Sample { time: 1.0, network: None, cpu: None, gpus: vec![gpu(1, None), gpu(2, Some(1.0))], ..Default::default() });
        history.push(Sample { time: 2.0, network: rate(4.0), cpu: Some(0.75), gpus: vec![gpu(1, Some(1.0))], ..Default::default() });
        history.push(Sample { time: 3.0, memory: Some(0.3), ..Default::default() });
        history.push(Sample { time: 4.0, cpu: Some(1.0), ..Default::default() });
        let excerpt = history.excerpt(TimeRange::Fifteen);
        assert_eq!(excerpt.samples.iter().map(|sample| sample.time).collect::<Vec<_>>(), [1.0, 3.0, 4.0]);
        let first = &excerpt.samples[0];
        assert_eq!((first.network, first.disk, first.cpu, first.memory), (rate(3.0), None, Some(0.5), None));
        assert_eq!(first.gpus.iter().map(|gpu| (gpu.id, gpu.load)).collect::<Vec<_>>(), [((0, 1), Some(0.75)), ((0, 2), Some(1.0))]);
        assert_eq!((excerpt.samples[1].cpu, excerpt.samples[1].memory), (None, Some(0.3)));
        assert_eq!(excerpt.samples[2].cpu, Some(1.0));
    }

    #[test]
    fn averages_of_cores_count_only_those_that_were_there() {
        let mut history = History::default();
        let samples: [&[f32]; 5] = [&[0.25, 1.0], &[], &[0.75, 0.5, 0.125], &[], &[0.5]];
        samples.into_iter().enumerate().for_each(|(time, cores)| {
            history.push(Sample { time: time as f64, cores: cores.into(), ..Default::default() });
        });
        let cores = |range| history.excerpt(range).samples.into_iter().map(|sample| sample.cores).collect::<Vec<_>>();
        assert_eq!(cores(TimeRange::Fifteen), [vec![0.5, 0.75, 0.125], vec![], vec![0.5]]);
        assert_eq!(cores(TimeRange::One), samples);
    }

    #[test]
    fn extremes_are_single_readings_of_the_range() {
        let mut history = History::default();
        for second in 0..=3600 {
            // One second above and one below all others, both long averaged away, and one before the shorter ranges.
            let cpu = match second {
                100 => 0.9,
                3000 => 0.8,
                3100 => 0.1,
                _ => 0.5,
            };
            history.push(Sample { time: f64::from(second), cpu: Some(cpu), ..Default::default() });
        }
        let of = |range| history.excerpt(range).extremes.cpu;
        assert_eq!(of(TimeRange::Sixty), Some((0.1, 0.9)));
        assert_eq!(of(TimeRange::Fifteen), Some((0.1, 0.8)));
        assert_eq!(of(TimeRange::Five), Some((0.5, 0.5)));
        let averages = history.excerpt(TimeRange::Sixty).samples;
        assert!(averages.iter().all(|sample| sample.cpu.is_some_and(|cpu| cpu > 0.4 && cpu < 0.6)));
    }

    #[test]
    fn extremes_leave_out_what_is_older_than_the_range() {
        let mut history = History::default();
        for (time, cpu) in [(0.0, 1.0), (10.0, 0.4), (70.0, 0.2)] {
            history.push(Sample { time, cpu: Some(cpu), ..Default::default() });
        }
        assert_eq!(history.excerpt(TimeRange::One).extremes.cpu, Some((0.2, 0.4)));
        history.push(Sample { time: 70.5, cpu: Some(0.3), ..Default::default() });
        // The sample at 10 seconds is still there for the left edge of the curve.
        let excerpt = history.excerpt(TimeRange::One);
        assert_eq!((excerpt.samples[0].cpu, excerpt.extremes.cpu), (Some(0.4), Some((0.2, 0.3))));
    }

    #[test]
    fn extremes_leave_out_what_is_missing() {
        let gpu = |id, load| GpuSample { id: (0, id), load, ..Default::default() };
        let mut history = History::default();
        assert_eq!(history.excerpt(TimeRange::One).extremes, Extremes::default());
        let rate = |download, upload| Some(Rate { download, upload });
        history.push(Sample {
            time: 0.0,
            network: rate(9.0, 1.0),
            cpu: Some(f64::NAN),
            gpus: vec![gpu(1, Some(0.5))],
            ..Default::default()
        });
        history.push(Sample { time: 1.0, cpu: Some(0.0), gpus: vec![gpu(1, None), gpu(2, Some(1.0))], ..Default::default() });
        history.push(Sample { time: 2.0, network: rate(2.0, 5.0), gpus: vec![gpu(1, Some(0.1))], ..Default::default() });
        let extremes = history.excerpt(TimeRange::One).extremes;
        assert_eq!((extremes.download, extremes.upload), (Some((2.0, 9.0)), Some((1.0, 5.0))));
        // Neither 3 nor 14.
        assert_eq!(extremes.traffic, Some((7.0, 10.0)));
        assert_eq!((extremes.cpu, extremes.memory, extremes.read), (Some((0.0, 0.0)), None, None));
        assert_eq!(
            extremes.gpus.iter().map(|gpu| (gpu.id, gpu.load)).collect::<Vec<_>>(),
            [((0, 1), Some((0.1, 0.5))), ((0, 2), Some((1.0, 1.0)))]
        );
    }

    #[test]
    fn what_was_switched_is_forgotten_in_every_range() {
        let mut history = History::default();
        (0..100).for_each(|index| {
            let rate = Some(Rate::default());
            history.push(Sample { time: f64::from(index), network: rate, disk: rate, ..Default::default() });
        });
        history.forget_network();
        assert!(history.excerpt(TimeRange::Five).samples.iter().all(|sample| sample.network.is_none() && sample.disk.is_some()));
        history.forget_disk();
        assert!(history.excerpt(TimeRange::One).samples.iter().all(|sample| sample.disk.is_none()));
    }

    /// Recorded every ten seconds, as at the slowest rate.
    fn recorded(seconds: u32, cpu: impl Fn(u32) -> f64) -> (History, Vec<Sample>) {
        let mut history = History::default();
        let mut finished = Vec::new();
        for time in (0..=seconds).step_by(10) {
            let sample = Sample { time: f64::from(time), cpu: Some(cpu(time)), ..Default::default() };
            finished.extend(history.record(sample, i64::from(time / 60)).cloned());
        }
        (history, finished)
    }

    #[test]
    fn long_ranges_are_full_and_end_at_the_newest_value() {
        let days = 8 * 86_400;
        let (history, finished) = recorded(days, |time| if time % 86_400 == 0 { 0.9 } else { 0.5 });
        assert_eq!(finished.len(), 8 * 24 * 60);
        assert!(history.minutes.len() < 7 * 24 * 60 + 72 && history.samples.len() < 370);
        for (range, oldest) in [(TimeRange::Day, 86_400.0), (TimeRange::Week, 7.0 * 86_400.0)] {
            let excerpt = history.excerpt(range);
            let ages: Vec<_> = excerpt.samples.iter().map(|sample| excerpt.now() - sample.time).collect();
            assert!(ages[0] >= oldest && ages[1] < oldest && ages.len() <= 304, "{range:?}: {} {} {}", ages[0], ages[1], ages.len());
            assert!(ages.windows(2).all(|pair| pair[0] > pair[1] && pair[0] - pair[1] <= excerpt.gap), "{range:?}");
            assert_eq!(excerpt.samples.last().unwrap().cpu, Some(0.9));
            // A single reading in a day, long averaged away.
            assert_eq!(excerpt.extremes.cpu, Some((0.5, 0.9)));
            assert!(excerpt.samples[1..excerpt.samples.len() - 1].iter().all(|sample| sample.cpu.unwrap() < 0.6));
        }
    }

    #[test]
    fn a_minute_knows_its_lowest_and_highest_reading() {
        let (mut history, finished) = recorded(90, |time| if time == 20 { 0.8 } else { 0.2 });
        let [minute] = &finished[..] else { panic!("{finished:?}") };
        assert_eq!((minute.time, minute.span), (25.0, MINUTE));
        assert!((minute.cpu.unwrap() - 0.3).abs() < 1e-9);
        assert_eq!(minute.extremes.as_ref().unwrap().cpu, Some((0.2, 0.8)));
        // The minute that has not ended yet counts as well, but its newest sample stands for itself.
        let times = |history: &History| history.excerpt(TimeRange::Day).samples.iter().map(|sample| sample.time).collect::<Vec<_>>();
        assert_eq!(times(&history), [60.0 * 95.0 / 120.0, 90.0]);
        assert_eq!(history.minutes().iter().map(|sample| sample.time).collect::<Vec<_>>(), [25.0, 75.0]);
        assert_eq!(history.finish_minute().unwrap().time, 75.0);
        assert!(history.finish_minute().is_none());
        assert_eq!(history.minutes().len(), 2);
    }

    #[test]
    fn stored_minutes_come_before_the_first_sample() {
        let stored = |time| Sample { time, span: MINUTE, cpu: Some(0.3), extremes: Some(Box::default()), ..Default::default() };
        let mut history = History::default();
        history.record(Sample { time: 1.0, cpu: Some(0.5), ..Default::default() }, 0);
        history.restore((1..=7300).rev().map(|minute| stored(-60.0 * f64::from(minute))).chain([stored(1.0), stored(50.0)]).collect());
        assert_eq!((history.samples.len(), history.minutes.len()), (61, 7300));
        for range in [TimeRange::Five, TimeRange::Sixty, TimeRange::Day] {
            let excerpt = history.excerpt(range);
            assert!(excerpt.samples.windows(2).all(|pair| pair[1].time - pair[0].time <= excerpt.gap), "{range:?}");
            assert!(excerpt.now() - excerpt.samples[0].time >= range.seconds(), "{range:?}");
        }
        history.forget_network();
        // Once they have left the range, the usual gap is back.
        (2..200).for_each(|second| history.push(Sample { time: f64::from(second), ..Default::default() }));
        assert_eq!(history.excerpt(TimeRange::One).gap, GAP);
    }

    #[test]
    fn a_switch_does_not_cost_the_finished_minutes() {
        let mut history = History::default();
        for time in 0..90 {
            let rate = Some(Rate { download: 1.0, upload: 1.0 });
            history.record(Sample { time: f64::from(time), network: rate, disk: rate, ..Default::default() }, i64::from(time / 60));
        }
        history.forget_network();
        history.forget_disk();
        let minutes = history.minutes();
        assert!(minutes[0].network.is_some() && minutes[0].disk.is_some());
        assert!(minutes[1].network.is_none() && minutes[1].disk.is_none() && minutes[1].extremes.as_ref().unwrap().download.is_none());
    }

    #[test]
    fn a_switch_also_forgets_the_extremes_of_stored_minutes() {
        let known = Extremes { download: Some((1.0, 2.0)), read: Some((1.0, 2.0)), cpu: Some((0.1, 0.2)), ..Default::default() };
        let mut history = History::default();
        history.push(Sample { time: 100.0, ..Default::default() });
        history.restore(vec![Sample { time: 50.0, span: MINUTE, extremes: Some(Box::new(known)), ..Default::default() }]);
        history.forget_network();
        history.forget_disk();
        let extremes = history.excerpt(TimeRange::Five).extremes;
        assert_eq!((extremes.download, extremes.read, extremes.cpu), (None, None, Some((0.1, 0.2))));
        assert!(history.excerpt(TimeRange::Day).extremes.download.is_some());
    }

    #[test]
    fn the_memory_is_limited() {
        let mut history = History::default();
        assert!(history.excerpt(TimeRange::Sixty).samples.is_empty());
        (0..CAPACITY + 100).for_each(|_| history.push(Sample::default()));
        assert_eq!(history.samples.len(), CAPACITY);
        history.push(Sample { time: 5000.0, ..Default::default() });
        // Only the last one before the gap is left. It does not get connected.
        assert_eq!(history.samples.len(), 2);
    }
}
