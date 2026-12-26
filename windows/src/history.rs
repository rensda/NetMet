//! The last minute of every device for the panel. The display in the taskbar has its own, shorter memory in measure.rs.

use crate::gpu::Id;
use crate::measure::Rate;
use std::collections::VecDeque;

/// What the panel shows, in seconds.
pub const SPAN: f64 = 60.0;
/// Enough for a minute at the fastest rate. Only a limit, normally the time decides.
const CAPACITY: usize = 130;
/// Points further apart belong to different curves, for example after sleep. The slowest rate has 10 seconds.
pub const GAP: f64 = 15.0;

/// Shares are from 0 to 1, temperatures in °C. None where nothing could be measured.
#[derive(Clone, Debug, Default)]
pub struct Sample {
    /// In seconds, as in `App::start`.
    pub time: f64,
    pub network: Option<Rate>,
    pub disk: Option<Rate>,
    pub cpu: Option<f64>,
    pub cpu_temperature: Option<f64>,
    pub memory: Option<f64>,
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

#[derive(Default)]
pub struct History {
    /// Oldest first.
    pub samples: VecDeque<Sample>,
}

impl History {
    pub fn push(&mut self, sample: Sample) {
        let start = sample.time - SPAN;
        self.samples.push_back(sample);
        // The last one before the start stays, so that the curves reach the left edge.
        while self.samples.len() > CAPACITY || self.samples.get(1).is_some_and(|second| second.time <= start) {
            self.samples.pop_front();
        }
    }

    /// Time of the newest sample.
    pub fn now(&self) -> f64 {
        self.samples.back().map_or(0.0, |sample| sample.time)
    }

    /// The old rates include or lack an adapter that was just switched.
    pub fn forget_network(&mut self) {
        self.samples.iter_mut().for_each(|sample| sample.network = None);
    }

    pub fn forget_disk(&mut self) {
        self.samples.iter_mut().for_each(|sample| sample.disk = None);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_minute_is_kept_at_every_rate() {
        for (interval, expected) in [(0.5, 121), (1.0, 61), (2.0, 31), (5.0, 13), (10.0, 7)] {
            let mut history = History::default();
            (0..1000).for_each(|index| history.push(Sample { time: f64::from(index) * interval, ..Default::default() }));
            assert_eq!(history.samples.len(), expected, "{interval}");
            assert_eq!(history.now() - history.samples[0].time, SPAN);
        }
    }

    #[test]
    fn the_memory_is_limited() {
        let mut history = History::default();
        (0..1000).for_each(|_| history.push(Sample::default()));
        assert_eq!(history.samples.len(), CAPACITY);
        history.push(Sample { time: 1000.0, ..Default::default() });
        // Only the last one before the gap is left. It does not get connected.
        assert_eq!(history.samples.len(), 2);
    }
}
