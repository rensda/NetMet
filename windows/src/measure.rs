//! Turns raw counters into the numbers on display. Same rules as NetMetCore in the macOS app.

use crate::language::tr;
use std::collections::{HashMap, VecDeque};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct ByteCounters {
    pub received: u64,
    pub sent: u64,
}

/// Bytes per second.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rate {
    pub download: f64,
    pub upload: f64,
}

impl Rate {
    pub fn total(&self) -> f64 {
        self.download + self.upload
    }
}

/// Turns successive counter readings into a rate.
#[derive(Default)]
pub struct RateMeter {
    previous: Option<(HashMap<String, ByteCounters>, f64)>,
}

impl RateMeter {
    /// `time` is in seconds and must come from a clock that never runs backwards.
    /// Only the adapters that `is_included` accepts add to the rate. The others are
    /// remembered too, so that they count from the first moment they get included.
    pub fn update(&mut self, counters: HashMap<String, ByteCounters>, time: f64, is_included: impl Fn(&str) -> bool) -> Rate {
        let mut rate = Rate::default();
        if let Some((before, then)) = &self.previous
            && time > *then
        {
            let (mut received, mut sent) = (0, 0);
            for (id, now) in counters.iter().filter(|(id, _)| is_included(id)) {
                // An adapter that just appeared has no baseline yet. A smaller value means the counter was reset.
                let Some(before) = before.get(id) else { continue };
                received += now.received.saturating_sub(before.received);
                sent += now.sent.saturating_sub(before.sent);
            }
            rate = Rate { download: received as f64 / (time - then), upload: sent as f64 / (time - then) };
        }
        self.previous = Some((counters, time));
        rate
    }
}

/// The most recent rates, oldest first, one per refresh.
#[derive(Clone)]
pub struct RateHistory {
    pub rates: VecDeque<Rate>,
    unit_window: usize,
}

impl RateHistory {
    pub const CAPACITY: usize = 60;
    /// How many seconds the choice of unit looks back.
    const UNIT_SECONDS: f64 = 10.0;

    /// `interval` is the time between two rates in seconds.
    pub fn new(interval: f64) -> Self {
        let unit_window = (Self::UNIT_SECONDS / interval).round().max(1.0) as usize;
        Self { rates: VecDeque::new(), unit_window }
    }

    pub fn push(&mut self, rate: Rate) {
        self.rates.push_back(rate);
        if self.rates.len() > Self::CAPACITY {
            self.rates.pop_front();
        }
    }

    pub fn last(&self) -> Rate {
        self.rates.back().copied().unwrap_or_default()
    }

    /// Highest recent value. Picking the unit from it keeps the unit steady,
    /// and drops back to a smaller one once traffic calms down.
    pub fn recent_peak(&self, value: impl Fn(&Rate) -> f64) -> f64 {
        self.rates.iter().rev().take(self.unit_window).map(value).fold(0.0, f64::max)
    }
}

/// The most recent shares from 0 to 1, oldest first, one per refresh.
#[derive(Clone, Default)]
pub struct LoadHistory(VecDeque<f64>);

impl LoadHistory {
    /// Nothing gets added while there is no value.
    pub fn push(&mut self, load: Option<f64>) {
        self.0.extend(load);
        if self.0.len() > RateHistory::CAPACITY {
            self.0.pop_front();
        }
    }

    pub fn values(&self) -> Vec<f64> {
        self.0.iter().copied().collect()
    }
}

/// Processor time since start, in any unit.
#[derive(Clone, Copy, Debug)]
pub struct Ticks {
    pub busy: u64,
    pub idle: u64,
}

/// The processor load between two readings.
#[derive(Default)]
pub struct CpuMeter {
    previous: Option<Ticks>,
    load: Option<f64>,
}

impl CpuMeter {
    /// Share of all cores in use, from 0 to 1. None until there are two readings.
    pub fn update(&mut self, now: Ticks) -> Option<f64> {
        if let Some(before) = self.previous {
            let busy = now.busy.saturating_sub(before.busy) as f64;
            let idle = now.idle.saturating_sub(before.idle) as f64;
            // No new ticks yet: keep the last value.
            if busy + idle > 0.0 {
                self.load = Some(busy / (busy + idle));
            }
        }
        self.previous = Some(now);
        self.load
    }
}

/// The load of every core between two readings.
#[derive(Default)]
pub struct CoreMeter(Vec<CpuMeter>);

impl CoreMeter {
    /// Shares from 0 to 1. Empty until there are two readings of the same cores.
    pub fn update(&mut self, now: &[Ticks]) -> Vec<f32> {
        if self.0.len() != now.len() {
            self.0 = now.iter().map(|_| CpuMeter::default()).collect();
        }
        let loads: Vec<_> = self.0.iter_mut().zip(now).map(|(meter, now)| meter.update(*now)).collect();
        if loads.iter().all(Option::is_none) {
            return Vec::new();
        }
        // One without any ticks yet has done nothing.
        loads.into_iter().map(|load| load.unwrap_or_default() as f32).collect()
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Memory {
    /// In bytes.
    pub used: u64,
    pub total: u64,
}

impl Memory {
    pub fn share(&self) -> f64 {
        self.used as f64 / self.total as f64
    }
}

/// How much of the time the busiest engine of a graphics card was running, from 0 to 1. The Task Manager counts the same way.
/// `before` and `now` are running times in seconds, `elapsed` the time in between.
pub fn busiest(before: &[f64], now: &[f64], elapsed: f64) -> Option<f64> {
    (elapsed > 0.0).then(|| before.iter().zip(now).map(|(before, now)| (now - before) / elapsed).fold(0.0, f64::max).min(1.0))
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum TemperatureUnit {
    Celsius,
    Fahrenheit,
}

/// How network rates are shown. Disks are always measured in bytes.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum BandwidthUnit {
    /// Bits. The prefix fits the traffic.
    Automatic,
    /// Bytes. The prefix fits the traffic.
    AutomaticBytes,
    Kilobits,
    Megabits,
    Gigabits,
    Kilobytes,
    Megabytes,
    Gigabytes,
}

/// Windows only measures the flow into and out of the battery, not what the device
/// takes from the cable. On battery, though, the outflow is the use of the whole device.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Power {
    /// Watts the whole device is using.
    OnBattery(Option<f64>),
    /// Watts that flow into the battery. Negative if the power supply is too weak.
    PluggedIn(Option<f64>),
}

impl Power {
    /// `rate` in milliwatts as Windows reports it: negative while the battery is being drained.
    pub fn new(plugged_in: bool, rate: i32) -> Self {
        // BATTERY_UNKNOWN_RATE is 0x80000000.
        let watts = (rate != i32::MIN).then(|| f64::from(rate) / 1000.0);
        if plugged_in {
            Self::PluggedIn(watts)
        } else {
            // Right after unplugging, Windows still reports the old value or zero.
            Self::OnBattery(watts.filter(|watts| *watts < 0.0).map(|watts| -watts))
        }
    }
}

/// How worn the battery is and how long it lasts.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Battery {
    /// What it can still hold compared to when it was new, from 0 to 1.
    pub health: Option<f64>,
    pub cycles: Option<u32>,
    /// None while plugged in, and while Windows does not know it yet.
    pub minutes_left: Option<u32>,
}

/// What a battery says about itself. Some devices have two of them.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pack {
    /// Usually in milliwatt-hours.
    pub designed: u32,
    pub full: u32,
    pub cycles: u32,
}

impl Battery {
    /// `seconds_left` as Windows estimates it.
    pub fn new(packs: &[Pack], plugged_in: bool, seconds_left: u32) -> Self {
        // BATTERY_UNKNOWN_CAPACITY and BATTERY_UNKNOWN_TIME.
        const UNKNOWN: u32 = u32::MAX;
        let is_known = |capacity: u32| capacity != 0 && capacity != UNKNOWN;
        let known = packs.iter().filter(|pack| is_known(pack.designed) && is_known(pack.full));
        let (full, designed) =
            known.fold((0.0, 0.0), |(full, designed), pack| (full + f64::from(pack.full), designed + f64::from(pack.designed)));
        Self {
            // A new battery often holds a little more than promised.
            health: (designed > 0.0).then(|| (full / designed).min(1.0)),
            // 0 means that the battery does not count.
            cycles: packs.iter().map(|pack| pack.cycles).filter(|cycles| ![0, UNKNOWN].contains(cycles)).max(),
            minutes_left: (!plugged_in && ![0, UNKNOWN].contains(&seconds_left)).then_some(seconds_left / 60),
        }
    }
}

/// Writes numbers with the decimal separator set in Windows.
#[derive(Clone)]
pub struct Formatter {
    pub decimal: String,
}

impl Formatter {
    fn number(&self, value: f64, decimals: usize) -> String {
        format!("{value:.decimals$}").replace('.', &self.decimal)
    }

    /// Formats a rate given in bytes per second, for example "12.3 Mbit/s".
    /// Automatic units fit `peak`, the highest recent rate, rather than the momentary value.
    pub fn rate(&self, bytes_per_second: f64, peak: f64, unit: BandwidthUnit) -> String {
        let (value, unit) = match unit {
            BandwidthUnit::Automatic => return self.scaled(bytes_per_second * 8.0, peak * 8.0, ["kbit/s", "Mbit/s", "Gbit/s"]),
            BandwidthUnit::AutomaticBytes => return self.disk_rate(bytes_per_second, peak),
            BandwidthUnit::Kilobits => return format!("{} kbit/s", self.number(bytes_per_second * 8.0 / 1e3, 0)),
            BandwidthUnit::Kilobytes => return format!("{} kB/s", self.number(bytes_per_second / 1e3, 0)),
            BandwidthUnit::Megabits => (bytes_per_second * 8.0 / 1e6, "Mbit/s"),
            BandwidthUnit::Gigabits => (bytes_per_second * 8.0 / 1e9, "Gbit/s"),
            BandwidthUnit::Megabytes => (bytes_per_second / 1e6, "MB/s"),
            BandwidthUnit::Gigabytes => (bytes_per_second / 1e9, "GB/s"),
        };
        // Little traffic in a large unit needs more decimals, or it would look like none.
        let decimals = if value < 9.995 { 2 } else { usize::from(value < 99.95) };
        format!("{} {unit}", self.number(value, decimals))
    }

    /// For disks, which are always measured in bytes, for example "12.3 MB/s".
    pub fn disk_rate(&self, bytes_per_second: f64, peak: f64) -> String {
        self.scaled(bytes_per_second, peak, ["kB/s", "MB/s", "GB/s"])
    }

    fn scaled(&self, value: f64, peak: f64, [kilo, mega, giga]: [&str; 3]) -> String {
        // The limits sit just below 1000 so that rounding never shows "1000 kbit/s".
        let (value, unit) = match peak.max(value) {
            peak if peak < 999_500.0 => (value / 1e3, kilo),
            peak if peak < 999_500_000.0 => (value / 1e6, mega),
            _ => (value / 1e9, giga),
        };
        let decimals = if unit == kilo || value >= 99.95 { 0 } else { 1 };
        format!("{} {unit}", self.number(value, decimals))
    }

    /// In whole degrees, for example "52 °C".
    pub fn temperature(&self, celsius: f64, unit: TemperatureUnit) -> String {
        let (value, unit) = match unit {
            TemperatureUnit::Celsius => (celsius, "°C"),
            TemperatureUnit::Fahrenheit => (celsius * 1.8 + 32.0, "°F"),
        };
        // Adding zero turns "-0" into "0".
        format!("{} {unit}", value.round() + 0.0)
    }

    /// For example "1,180 U/min". A fan that stands still says so.
    pub fn speed(&self, revolutions: f64) -> String {
        let value = revolutions.round() as u32;
        let separator = if self.decimal == "," { "." } else { "," };
        match (value / 1000, value % 1000) {
            (0, 0) => tr("steht").into(),
            (0, rest) => format!("{rest} {}", tr("U/min")),
            (thousands, rest) => format!("{thousands}{separator}{rest:03} {}", tr("U/min")),
        }
    }

    /// One decimal below 100 watts, for example "8.4 W".
    pub fn watts(&self, watts: f64) -> String {
        // Avoids "-0.0 W" for tiny negative values.
        let value = if watts.abs() < 0.05 { 0.0 } else { watts };
        format!("{} W", self.number(value, if value.abs() >= 99.95 { 0 } else { 1 }))
    }

    /// One decimal below 100 GB, for example "3.4 GB". Counts 1024 MB per GB, like Windows.
    pub fn gigabytes(&self, bytes: u64) -> String {
        let value = bytes as f64 / (1u64 << 30) as f64;
        format!("{} GB", self.number(value, if value >= 99.95 { 0 } else { 1 }))
    }

    /// What a drive has written in its life, for example "56.6 TB". Counts 1000 GB per TB, like its manufacturer.
    pub fn terabytes(&self, bytes: u64) -> String {
        match bytes as f64 / 1e9 {
            gigabytes if gigabytes < 999.5 => format!("{} GB", self.number(gigabytes, 0)),
            gigabytes => format!("{} TB", self.number(gigabytes / 1e3, if gigabytes >= 99_950.0 { 0 } else { 1 })),
        }
    }
}

/// Hours and minutes, for example "3:42 Std.".
pub fn duration(minutes: u32) -> String {
    format!("{}:{:02} {}", minutes / 60, minutes % 60, tr("Std."))
}

pub fn percent(share: f64) -> String {
    format!("{} %", (share * 100.0).round())
}

/// In whole frames per second, for example "144 FPS".
pub fn frame_rate(rate: f64) -> String {
    format!("{} FPS", rate.round())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn counters(list: &[(&str, u64, u64)]) -> HashMap<String, ByteCounters> {
        list.iter().map(|&(id, received, sent)| (id.to_string(), ByteCounters { received, sent })).collect()
    }

    fn english() -> Formatter {
        Formatter { decimal: ".".into() }
    }

    #[test]
    fn a_fan_that_stands_still_has_no_number() {
        assert_eq!(
            [0.0, 0.4, 820.0, 1180.0, 2049.6, 12_005.0].map(|speed| english().speed(speed)),
            ["steht", "steht", "820 U/min", "1,180 U/min", "2,050 U/min", "12,005 U/min"]
        );
        assert_eq!(Formatter { decimal: ",".into() }.speed(1180.0), "1.180 U/min");
    }

    #[test]
    fn frame_rates_are_whole_numbers() {
        assert_eq!([0.0, 59.5, 143.7].map(frame_rate), ["0 FPS", "60 FPS", "144 FPS"]);
    }

    #[test]
    fn what_a_drive_has_written() {
        for (gigabytes, expected) in
            [(0.0, "0 GB"), (812.4, "812 GB"), (999.6, "1.0 TB"), (56_579.4, "56.6 TB"), (99_949.0, "99.9 TB"), (1_250_000.0, "1250 TB")]
        {
            assert_eq!(english().terabytes((gigabytes * 1e9) as u64), expected);
        }
    }

    #[test]
    fn first_reading_is_zero() {
        assert_eq!(RateMeter::default().update(counters(&[("a", 500, 500)]), 0.0, |_| true), Rate::default());
    }

    #[test]
    fn sums_adapters_and_divides_by_elapsed_time() {
        let mut meter = RateMeter::default();
        meter.update(counters(&[("a", 100, 10), ("b", 0, 0)]), 10.0, |_| true);
        let rate = meter.update(counters(&[("a", 300, 30), ("b", 200, 0)]), 12.0, |_| true);
        assert_eq!(rate, Rate { download: 200.0, upload: 10.0 });
    }

    #[test]
    fn new_adapter_and_reset_counter_cause_no_spike() {
        let mut meter = RateMeter::default();
        meter.update(counters(&[("a", 9_000, 9_000)]), 0.0, |_| true);
        let rate = meter.update(counters(&[("a", 5, 5), ("b", 1_000_000, 1_000_000)]), 1.0, |_| true);
        assert_eq!(rate, Rate::default());
    }

    #[test]
    fn adapter_counts_from_the_moment_it_is_checked() {
        let mut meter = RateMeter::default();
        meter.update(counters(&[("a", 0, 0)]), 0.0, |_| false);
        assert_eq!(meter.update(counters(&[("a", 5_000, 0)]), 1.0, |_| false), Rate::default());
        assert_eq!(meter.update(counters(&[("a", 5_200, 0)]), 2.0, |_| true).download, 200.0);
    }

    #[test]
    fn units_and_rounding() {
        for (bits, expected) in [
            (0.0, "0 kbit/s"),
            (340_000.0, "340 kbit/s"),
            (999_499.0, "999 kbit/s"),
            (999_500.0, "1.0 Mbit/s"),
            (12_340_000.0, "12.3 Mbit/s"),
            (99_960_000.0, "100 Mbit/s"),
            (999_500_000.0, "1.0 Gbit/s"),
        ] {
            assert_eq!(english().rate(bits / 8.0, 0.0, BandwidthUnit::Automatic), expected);
        }
        assert_eq!(Formatter { decimal: ",".into() }.rate(1_500_000.0 / 8.0, 0.0, BandwidthUnit::Automatic), "1,5 Mbit/s");
    }

    #[test]
    fn fixed_units_ignore_the_peak() {
        use BandwidthUnit::*;
        for (rate, unit, expected) in [
            (0.0, Kilobits, "0 kbit/s"),
            (31_250_000.0, Kilobits, "250000 kbit/s"),
            (0.0, Megabits, "0.00 Mbit/s"),
            (4_250.0, Megabits, "0.03 Mbit/s"),
            (1_249_250.0, Megabits, "9.99 Mbit/s"),
            (1_249_500.0, Megabits, "10.0 Mbit/s"),
            (12_492_500.0, Megabits, "99.9 Mbit/s"),
            (12_495_000.0, Megabits, "100 Mbit/s"),
            (156_250_000.0, Megabits, "1250 Mbit/s"),
            (31_250_000.0, Gigabits, "0.25 Gbit/s"),
            (12_340_000.0, Kilobytes, "12340 kB/s"),
            (340_000.0, Megabytes, "0.34 MB/s"),
            (12_340_000.0, Megabytes, "12.3 MB/s"),
            (1_250_000_000.0, Gigabytes, "1.25 GB/s"),
        ] {
            assert_eq!(english().rate(rate, 0.0, unit), expected);
            assert_eq!(english().rate(rate, 1e10, unit), expected);
        }
        assert_eq!(english().rate(340_000.0, 0.0, AutomaticBytes), "340 kB/s");
        assert_eq!(english().rate(340_000.0, 5e6, AutomaticBytes), "0.3 MB/s");
    }

    #[test]
    fn disk_rates_are_in_bytes() {
        for (rate, peak, expected) in [
            (0.0, 0.0, "0 kB/s"),
            (340_000.0, 0.0, "340 kB/s"),
            (999_500.0, 0.0, "1.0 MB/s"),
            (12_340_000.0, 0.0, "12.3 MB/s"),
            (200_000.0, 5e6, "0.2 MB/s"),
            (7_200_000_000.0, 0.0, "7.2 GB/s"),
        ] {
            assert_eq!(english().disk_rate(rate, peak), expected);
        }
    }

    #[test]
    fn temperatures_in_both_units() {
        for (celsius, in_celsius, in_fahrenheit) in
            [(52.4, "52 °C", "126 °F"), (100.0, "100 °C", "212 °F"), (-0.3, "0 °C", "31 °F"), (-17.8, "-18 °C", "0 °F")]
        {
            assert_eq!(english().temperature(celsius, TemperatureUnit::Celsius), in_celsius);
            assert_eq!(english().temperature(celsius, TemperatureUnit::Fahrenheit), in_fahrenheit);
        }
    }

    #[test]
    fn the_busiest_engine_counts() {
        assert_eq!(busiest(&[10.0, 5.0], &[10.5, 6.5], 2.0), Some(0.75));
        assert_eq!(busiest(&[10.0], &[13.0], 2.0), Some(1.0), "never more than everything");
        assert_eq!(busiest(&[10.0], &[0.0], 2.0), Some(0.0), "the driver was restarted");
        assert_eq!(busiest(&[], &[], 2.0), Some(0.0));
        assert_eq!(busiest(&[1.0], &[1.0], 0.0), None);
    }

    #[test]
    fn load_history_keeps_the_latest_values_and_skips_missing_ones() {
        let mut history = LoadHistory::default();
        (0..=RateHistory::CAPACITY).for_each(|index| history.push(Some(index as f64)));
        history.push(None);
        assert_eq!(history.values().len(), RateHistory::CAPACITY);
        assert_eq!((history.values()[0], history.values().last().copied()), (1.0, Some(RateHistory::CAPACITY as f64)));
    }

    #[test]
    fn unit_follows_recent_peak_and_drops_back_once_traffic_calms_down() {
        let mut history = RateHistory::new(1.0);
        let mut shown = |download: f64| {
            history.push(Rate { download, upload: 0.0 });
            english().rate(download, history.recent_peak(|rate| rate.download), BandwidthUnit::Automatic)
        };
        assert_eq!(shown(10_000.0), "80 kbit/s");
        assert_eq!(shown(5_000_000.0), "40.0 Mbit/s");
        for _ in 1..10 {
            assert_eq!(shown(25_000.0), "0.2 Mbit/s");
        }
        assert_eq!(shown(25_000.0), "200 kbit/s");
    }

    #[test]
    fn unit_looks_back_the_same_time_at_every_rate() {
        for (interval, readings) in [(0.5, 20), (1.0, 10), (5.0, 2), (10.0, 1)] {
            let mut history = RateHistory::new(interval);
            history.push(Rate { download: 100.0, upload: 0.0 });
            (1..readings).for_each(|_| history.push(Rate::default()));
            assert_eq!(history.recent_peak(|rate| rate.download), 100.0);
            history.push(Rate::default());
            assert_eq!(history.recent_peak(|rate| rate.download), 0.0);
        }
    }

    #[test]
    fn history_keeps_only_the_newest_rates() {
        let mut history = RateHistory::new(1.0);
        (0..=RateHistory::CAPACITY).for_each(|second| history.push(Rate { download: second as f64, upload: 0.0 }));
        assert_eq!(history.rates.len(), RateHistory::CAPACITY);
        assert_eq!(history.rates[0].download, 1.0);
    }

    #[test]
    fn cpu_share_comes_from_the_ticks_in_between() {
        let mut meter = CpuMeter::default();
        assert_eq!(meter.update(Ticks { busy: 100, idle: 100 }), None);
        assert_eq!(meter.update(Ticks { busy: 125, idle: 175 }), Some(0.25));
        assert_eq!(meter.update(Ticks { busy: 125, idle: 175 }), Some(0.25), "no new ticks keep the last value");
    }

    #[test]
    fn every_core_has_its_own_share() {
        let mut meter = CoreMeter::default();
        let mut update = |ticks: &[(u64, u64)]| meter.update(&ticks.iter().map(|&(busy, idle)| Ticks { busy, idle }).collect::<Vec<_>>());
        assert!(update(&[(100, 100), (0, 0), (5, 5)]).is_empty());
        assert_eq!(update(&[(125, 175), (100, 0), (5, 5)]), [0.25, 1.0, 0.0]);
        assert_eq!(update(&[(125, 175), (100, 100), (10, 5)]), [0.25, 0.0, 1.0], "no new ticks keep the last value");
        assert!(update(&[(200, 200), (200, 200)]).is_empty(), "other cores start anew");
        assert_eq!(update(&[(300, 200), (200, 300)]), [1.0, 0.0]);
        assert!(update(&[]).is_empty());
    }

    #[test]
    fn power_depends_on_the_cable() {
        assert_eq!(Power::new(false, -8_400), Power::OnBattery(Some(8.4)));
        assert_eq!(Power::new(false, 36_000), Power::OnBattery(None));
        assert_eq!(Power::new(true, 36_000), Power::PluggedIn(Some(36.0)));
        assert_eq!(Power::new(true, -5_000), Power::PluggedIn(Some(-5.0)));
        assert_eq!(Power::new(true, i32::MIN), Power::PluggedIn(None));
    }

    #[test]
    fn a_battery_wears_out() {
        let pack = |designed, full, cycles| Pack { designed, full, cycles };
        let battery = |packs: &[Pack]| Battery::new(packs, true, u32::MAX);
        let worn = |health, cycles| Battery { health, cycles, minutes_left: None };
        assert_eq!(battery(&[pack(50_000, 46_000, 212)]), worn(Some(0.92), Some(212)));
        assert_eq!(battery(&[pack(50_000, 51_500, 3)]), worn(Some(1.0), Some(3)));
        // Two batteries count by their size.
        assert_eq!(battery(&[pack(20_000, 10_000, 400), pack(60_000, 50_000, 90)]), worn(Some(0.75), Some(400)));
        // What a battery does not know.
        assert_eq!(battery(&[pack(0, 46_000, 0)]), worn(None, None));
        assert_eq!(battery(&[pack(50_000, u32::MAX, 7)]), worn(None, Some(7)));
        assert_eq!(battery(&[]), worn(None, None));
    }

    #[test]
    fn the_time_left_only_counts_on_battery() {
        let minutes = |plugged_in, seconds| Battery::new(&[], plugged_in, seconds).minutes_left;
        assert_eq!(minutes(false, 13_350), Some(222));
        assert_eq!([minutes(true, 13_350), minutes(false, u32::MAX), minutes(false, 0)], [None; 3]);
        assert_eq!([0, 59, 60, 222, 1_205].map(duration), ["0:00 Std.", "0:59 Std.", "1:00 Std.", "3:42 Std.", "20:05 Std."]);
    }

    #[test]
    fn watts_are_rounded() {
        for (watts, expected) in [(8.44, "8.4 W"), (0.0, "0.0 W"), (-0.01, "0.0 W"), (99.94, "99.9 W"), (99.96, "100 W")] {
            assert_eq!(english().watts(watts), expected);
        }
        for (megabytes, expected) in [(0, "0.0 GB"), (512, "0.5 GB"), (3_482, "3.4 GB"), (102_348, "99.9 GB"), (102_349, "100 GB")] {
            assert_eq!(english().gigabytes(megabytes << 20), expected);
        }
    }
}
