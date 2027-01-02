//! The curves of the chosen time: scales, points, labels and the mark that reads a value.

use super::scene::Area;
use crate::canvas::Dash;
use crate::designs::MINIMUM_DISK_SCALE;
use crate::draw::MINIMUM_SCALE;
use crate::history::{Excerpt, Sample};
use crate::language::{fill, tr};
use crate::look::TimeRange;
use crate::measure::{BandwidthUnit, Formatter};

/// The smallest scale for power, in watts.
const MINIMUM_POWER: f64 = 10.0;

/// The next one of the numbers 1, 2, 5, 10, 20, 50 and so on.
pub fn step(value: f64) -> f64 {
    let base = 10f64.powi(value.max(1e-9).log10().floor() as i32);
    // A little tolerance for numbers that are not exact, such as 0.1.
    [1.0, 2.0, 5.0, 10.0].into_iter().map(|factor| factor * base).find(|step| *step * (1.0 + 1e-9) >= value).unwrap_or(10.0 * base)
}

/// Without decimals that say nothing, for example "7,5".
pub fn number(value: f64, formatter: &Formatter) -> String {
    // Hides the errors of binary fractions.
    let text = format!("{:.6}", value);
    text.trim_end_matches('0').trim_end_matches('.').replace('.', &formatter.decimal)
}

/// The upper end of a scale and how it is written.
#[derive(Debug, PartialEq)]
pub struct Scale {
    /// In the unit the values are measured in.
    pub top: f64,
    /// The same in the unit of the scale.
    pub shown: f64,
    pub unit: &'static str,
}

/// For rates in bytes per second.
pub fn rate_scale(peak: f64, unit: BandwidthUnit) -> Scale {
    use BandwidthUnit::*;
    let fixed = |factor: f64, unit| {
        // More decimals than those of 0,0025 have no room next to the chart.
        let shown = step((peak.max(MINIMUM_SCALE) / factor).max(0.01));
        Scale { top: shown * factor, shown, unit }
    };
    let automatic = |factor: f64, minimum: f64, units: [&'static str; 3]| {
        let top = step(peak.max(minimum) / factor);
        let (divisor, unit) = match top {
            top if top < 999_999.0 => (1e3, units[0]),
            top if top < 999_999_999.0 => (1e6, units[1]),
            _ => (1e9, units[2]),
        };
        Scale { top: top * factor, shown: top / divisor, unit }
    };
    match unit {
        Automatic => automatic(0.125, MINIMUM_SCALE, ["kbit/s", "Mbit/s", "Gbit/s"]),
        AutomaticBytes => automatic(1.0, MINIMUM_SCALE, ["kB/s", "MB/s", "GB/s"]),
        Kilobits => fixed(125.0, "kbit/s"),
        Megabits => fixed(125_000.0, "Mbit/s"),
        Gigabits => fixed(125_000_000.0, "Gbit/s"),
        Kilobytes => fixed(1e3, "kB/s"),
        Megabytes => fixed(1e6, "MB/s"),
        Gigabytes => fixed(1e9, "GB/s"),
    }
}

pub fn disk_scale(peak: f64) -> Scale {
    rate_scale(peak.max(MINIMUM_DISK_SCALE), BandwidthUnit::AutomaticBytes)
}

pub fn power_scale(peak: f64) -> Scale {
    let top = step(peak.max(MINIMUM_POWER));
    Scale { top, shown: top, unit: "W" }
}

/// One value over time. The first number of a point is its age in seconds, oldest first. The second one is its share of the scale.
#[derive(Clone, Debug)]
pub struct Series {
    pub name: &'static str,
    /// An arrow in front of the name.
    pub arrow: &'static str,
    pub points: Vec<(f64, Option<f64>)>,
    pub width: f32,
    pub dash: Dash,
    /// Opacity of the area below. None for just a line.
    pub fill: Option<f32>,
    /// Hangs down from the middle.
    pub is_downwards: bool,
    /// Points further apart than this are not connected.
    pub gap: f64,
    /// None for the color of the device.
    pub color: Option<u32>,
}

impl Series {
    pub fn new(name: &'static str, history: &Excerpt, value: impl Fn(&Sample) -> Option<f64>, top: f64) -> Self {
        let now = history.now();
        let points = history.samples.iter().map(|sample| (now - sample.time, value(sample).map(|value| value / top))).collect();
        let (arrow, dash, fill) = ("", Dash::None, Some(0.28));
        Self { name, arrow, points, width: 1.75, dash, fill, is_downwards: false, gap: history.gap, color: None }
    }

    pub fn has_values(&self) -> bool {
        self.points.iter().any(|point| point.1.is_some())
    }

    /// The parts without missing values, as points in the area. Older ones than the chosen time end at its left edge.
    pub fn runs(&self, plot: &Plot) -> Vec<Vec<(f32, f32)>> {
        let span = plot.span;
        let mut runs: Vec<Vec<(f64, f64)>> = Vec::new();
        let mut previous: Option<f64> = None;
        for (age, share) in &self.points {
            let Some(share) = share else {
                previous = None;
                continue;
            };
            match runs.last_mut().filter(|_| previous.is_some_and(|previous| previous - age <= self.gap)) {
                Some(run) => run.push((*age, *share)),
                None => runs.push(vec![(*age, *share)]),
            }
            previous = Some(*age);
        }
        for run in &mut runs {
            while let [(old, before), (young, after), ..] = run[..]
                && old > span
            {
                if young >= span {
                    run.remove(0);
                } else {
                    run[0] = (span, before + (after - before) * (old - span) / (old - young));
                }
            }
        }
        runs.retain(|run| run[0].0 <= span);
        let place = |(age, share): (f64, f64)| (plot.x(age), plot.y(share, self.is_downwards));
        runs.into_iter().map(|run| run.into_iter().map(place).collect()).collect()
    }
}

/// A single point between two gaps, such as half an hour of use in a week, becomes a short line. Otherwise nothing would show.
pub fn widened(run: Vec<(f32, f32)>) -> Vec<(f32, f32)> {
    if let [(x, y)] = run[..] { vec![(x - 1.0, y), (x + 1.0, y)] } else { run }
}

/// Where the curves go.
#[derive(Clone, Copy, Debug)]
pub struct Plot {
    pub area: Area,
    /// Zero is in the middle, and both halves have the same scale.
    pub is_mirrored: bool,
    /// How long the whole width is, in seconds.
    pub span: f64,
}

impl Plot {
    pub fn x(&self, age: f64) -> f32 {
        self.area.right - (age / self.span) as f32 * self.area.width()
    }

    /// The height of zero.
    pub fn zero(&self) -> f32 {
        if self.is_mirrored { self.area.middle().1 } else { self.area.bottom }
    }

    pub fn y(&self, share: f64, is_downwards: bool) -> f32 {
        let height = self.zero() - self.area.top;
        let offset = height * share.clamp(0.0, 1.0) as f32;
        if is_downwards { self.zero() + offset } else { self.zero() - offset }
    }

    /// The heights of the five lines, from top to bottom.
    pub fn lines(&self) -> [f32; 5] {
        std::array::from_fn(|index| self.area.top + index as f32 * self.area.height() / 4.0)
    }
}

/// The numbers next to the five lines.
pub fn labels(shown: f64, is_mirrored: bool, formatter: &Formatter) -> [String; 5] {
    let shares = if is_mirrored { [1.0, 0.5, 0.0, 0.5, 1.0] } else { [1.0, 0.75, 0.5, 0.25, 0.0] };
    shares.map(|share| number(shown * share, formatter))
}

/// The texts below the chart, at equal distances from left to right.
pub fn times(range: TimeRange) -> Vec<String> {
    if range == TimeRange::Week {
        return (0..=7).rev().map(|days| if days == 0 { tr("jetzt").into() } else { days_ago(days) }).collect();
    }
    let (count, step, text) = match range {
        TimeRange::One => (6, 10, "vor {} s"),
        TimeRange::Five => (5, 1, "vor {} min"),
        TimeRange::Fifteen => (5, 3, "vor {} min"),
        TimeRange::Thirty => (6, 5, "vor {} min"),
        TimeRange::Sixty => (6, 10, "vor {} min"),
        TimeRange::Day | TimeRange::Week => (6, 4, "vor {} h"),
    };
    (0..=count).rev().map(|index| if index == 0 { tr("jetzt").into() } else { fill(text, &[&(index * step)]) }).collect()
}

fn days_ago(days: u32) -> String {
    if days == 1 { tr("vor 1 Tag").into() } else { fill("vor {} Tagen", &[&days]) }
}

/// How long ago a point of the curves was.
pub fn age_text(age: f64, range: TimeRange, formatter: &Formatter) -> String {
    if range == TimeRange::One {
        return if age < 0.25 { tr("jetzt").into() } else { fill("vor {} s", &[&number((age * 2.0).round() / 2.0, formatter)]) };
    }
    let seconds = age.round() as u32;
    let (days, hours, minutes) = (seconds / 86_400, seconds / 3600 % 24, seconds / 60 % 60);
    match (days, hours, minutes) {
        (0, 0, _) => {}
        (0, hours, 0) => return fill("vor {} h", &[&hours]),
        (0, hours, minutes) => return fill("vor {} h {} min", &[&hours, &minutes]),
        (days, 0, _) => return days_ago(days),
        (1, hours, _) => return fill("vor 1 Tag {} h", &[&hours]),
        (days, hours, _) => return fill("vor {} Tagen {} h", &[&days, &hours]),
    }
    match (seconds / 60, seconds % 60) {
        (0, 0) => tr("jetzt").into(),
        (0, seconds) => fill("vor {} s", &[&seconds]),
        (minutes, 0) => fill("vor {} min", &[&minutes]),
        (minutes, seconds) => fill("vor {} min {} s", &[&minutes, &seconds]),
    }
}

/// The sample that is closest to the mouse, by its number.
pub fn nearest(history: &Excerpt, plot: &Plot, x: f32) -> Option<usize> {
    let distance = |index: &usize| (plot.x(history.now() - history.samples[*index].time) - x).abs();
    let ages = |index: &usize| history.now() - history.samples[*index].time <= plot.span + 0.5;
    (0..history.samples.len()).filter(ages).min_by(|a, b| distance(a).total_cmp(&distance(b)))
}

/// The places of the small charts for `count` cores, line by line, and how much of their height is for a text above. Their
/// shape is close to 1.8 to 1, with few empty places. None if there is no core.
pub fn cells(count: usize, area: &Area) -> (Vec<Area>, f32) {
    const SMALLEST: f32 = 8.0;
    let (gap_x, gap_y, text) = if count <= 64 { (10.0, 8.0, 16.0) } else { (4.0, 4.0, 0.0) };
    let size = |columns: usize| {
        let (columns, rows) = (columns as f32, count.div_ceil(columns) as f32);
        ((area.width() - gap_x * (columns - 1.0)) / columns, (area.height() - gap_y * (rows - 1.0)) / rows)
    };
    let fits = |columns: &usize| size(*columns).0 >= SMALLEST && size(*columns).1 - text >= SMALLEST;
    let flaw = |columns: usize| {
        let (width, height) = size(columns);
        let empty = columns * count.div_ceil(columns) - count;
        (width / (height - text) / 1.8).ln().abs() + empty as f32 / columns as f32
    };
    let best = (1..=count).filter(fits).min_by(|a, b| flaw(*a).total_cmp(&flaw(*b)));
    let place = |index: usize, columns: usize| {
        let (width, height) = size(columns);
        let (column, row) = ((index % columns) as f32, (index / columns) as f32);
        Area::new(area.left + column * (width + gap_x), area.top + row * (height + gap_y), width, height)
    };
    (best.map_or(Vec::new(), |columns| (0..count).map(|index| place(index, columns)).collect()), text)
}

/// How high small letters reach above their baseline, and how low below it, with a little space.
const ABOVE: f32 = 11.0;
const BELOW: f32 = 4.0;
/// Between a curve and its name.
const DISTANCE: f32 = 8.0;

/// Baselines for the names of the curves at the left edge: close to the curve, on no line of the grid, no other curve and no
/// other name. `widths` are those of the names.
pub fn name_places(plot: &Plot, series: &[Series], widths: &[f32], left: f32) -> Vec<f32> {
    let heights: Vec<_> = series
        .iter()
        .zip(widths)
        .map(|(series, width)| {
            let runs = series.runs(plot);
            let points = || runs.iter().flatten();
            let near = points().filter(|(x, _)| (left - 6.0..left + width + 6.0).contains(x)).map(|point| point.1);
            let near: Vec<_> = near.collect();
            // Shortly after the start there is no curve yet at the left edge.
            let first = points().next().map_or(plot.zero(), |point| point.1);
            (near.iter().copied().fold(f32::MAX, f32::min).min(plot.area.bottom), near.iter().copied().fold(f32::MIN, f32::max), first)
        })
        .map(|(highest, lowest, first)| if lowest == f32::MIN { (first, first) } else { (highest, lowest) })
        .collect();
    let mut taken: Vec<f32> = Vec::new();
    for (index, (highest, lowest)) in heights.iter().enumerate() {
        let is_free = |baseline: &f32| {
            let (top, bottom) = (baseline - ABOVE, baseline + BELOW);
            top > plot.area.top
                && bottom < plot.area.bottom
                && plot.lines().iter().all(|line| !(top..=bottom).contains(line))
                && heights.iter().enumerate().all(|(other, (high, low))| {
                    let space = if other == index { DISTANCE - BELOW } else { 0.0 };
                    bottom + space <= *high || top - space >= *low
                })
                && taken.iter().all(|other| (other - baseline).abs() >= ABOVE + BELOW)
        };
        // In small steps away from the curve, first above, then below.
        let candidates = (0..plot.area.height() as i32 + 50)
            .flat_map(|step| [(highest - DISTANCE - step as f32).floor(), (lowest + ABOVE + DISTANCE - BELOW + step as f32).ceil()]);
        taken.push(candidates.into_iter().find(|baseline| is_free(baseline)).unwrap_or(highest - DISTANCE));
    }
    taken
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::history::History;

    fn german() -> Formatter {
        Formatter { decimal: ",".into() }
    }

    fn plot(is_mirrored: bool) -> Plot {
        Plot { area: Area { left: 52.0, top: 26.0, right: 652.0, bottom: 274.0 }, is_mirrored, span: 60.0 }
    }

    fn history(values: &[(f64, Option<f64>)]) -> Excerpt {
        let mut history = History::default();
        values.iter().for_each(|(time, cpu)| history.push(Sample { time: *time, cpu: *cpu, ..Default::default() }));
        history.excerpt(TimeRange::One)
    }

    fn cpu(history: &Excerpt) -> Series {
        Series::new("CPU", history, |sample| sample.cpu, 1.0)
    }

    #[test]
    fn scales_end_at_round_numbers() {
        let steps = [0.0, 0.1, 0.11, 0.8, 1.0, 1.01, 2.0, 3.0, 5.0, 7.0, 12.0, 50.0, 51.0, 999.0].map(step);
        assert_eq!(steps[1..], [0.1, 0.2, 1.0, 1.0, 2.0, 2.0, 5.0, 5.0, 10.0, 20.0, 50.0, 100.0, 1000.0]);
    }

    #[test]
    fn the_unit_follows_the_peak() {
        use BandwidthUnit::*;
        for (peak, unit, shown, name) in [
            (0.0, Automatic, 100.0, "kbit/s"),
            (15_000.0, Automatic, 200.0, "kbit/s"),
            (100_000.0, Automatic, 1.0, "Mbit/s"),
            (216_000.0, Automatic, 2.0, "Mbit/s"),
            (110_000_000.0, Automatic, 1.0, "Gbit/s"),
            (600_000.0, AutomaticBytes, 1.0, "MB/s"),
            (400_000.0, AutomaticBytes, 500.0, "kB/s"),
            (400_000.0, Megabytes, 0.5, "MB/s"),
            (0.0, Gigabits, 0.01, "Gbit/s"),
            (3_000_000.0, Kilobits, 50_000.0, "kbit/s"),
        ] {
            let scale = rate_scale(peak, unit);
            assert!((scale.shown - shown).abs() < 1e-9 && scale.unit == name, "{peak} {unit:?}: {scale:?}");
            assert!(scale.top >= peak);
        }
        assert_eq!((disk_scale(800_000.0).shown, disk_scale(0.0).unit), (1.0, "MB/s"));
        assert_eq!((power_scale(12.4).shown, power_scale(3.0).shown), (20.0, 10.0));
    }

    #[test]
    fn labels_have_only_the_decimals_they_need() {
        assert_eq!(labels(1.0, true, &german()), ["1", "0,5", "0", "0,5", "1"]);
        assert_eq!(labels(5.0, false, &german()), ["5", "3,75", "2,5", "1,25", "0"]);
        assert_eq!(labels(0.2, true, &german())[1], "0,1");
        assert_eq!(labels(100.0, false, &german()), ["100", "75", "50", "25", "0"]);
    }

    #[test]
    fn missing_values_and_long_gaps_break_the_curve() {
        let past = history(&[(0.0, Some(0.1)), (1.0, Some(0.2)), (2.0, None), (3.0, Some(0.3)), (30.0, Some(0.4)), (31.0, Some(0.5))]);
        let lengths: Vec<_> = cpu(&past).runs(&plot(false)).iter().map(Vec::len).collect();
        assert_eq!(lengths, [2, 1, 2]);
        assert_eq!(widened(vec![(5.0, 7.0)]), [(4.0, 7.0), (6.0, 7.0)], "a single point is visible");
        assert_eq!(widened(vec![(5.0, 7.0), (6.0, 8.0)]), [(5.0, 7.0), (6.0, 8.0)]);
        assert!(!cpu(&history(&[(0.0, None)])).has_values());
    }

    #[test]
    fn a_curve_ends_at_both_edges() {
        let past = history(&(0..=70).map(|index| (f64::from(index) * 1.01, Some(0.5))).collect::<Vec<_>>());
        let runs = cpu(&past).runs(&plot(false));
        let [run] = &runs[..] else { panic!("{runs:?}") };
        assert_eq!(run[0], (52.0, 150.0));
        assert_eq!(*run.last().unwrap(), (652.0, 150.0));
        // Shortly after the start, it grows from the right.
        assert_eq!(cpu(&history(&[(5.0, Some(1.0)), (6.0, Some(1.0))])).runs(&plot(false))[0], [(642.0, 26.0), (652.0, 26.0)]);
    }

    #[test]
    fn mirrored_halves_share_the_scale() {
        let plot = plot(true);
        assert_eq!([plot.y(0.5, false), plot.y(0.0, false), plot.y(0.5, true)], [88.0, 150.0, 212.0]);
        assert_eq!(plot.y(7.0, true), 274.0, "never outside");
    }

    #[test]
    fn the_reading_mark_snaps_to_the_nearest_sample() {
        let past = history(&(0..=60).map(|index| (f64::from(index), Some(0.5))).collect::<Vec<_>>());
        let plot = plot(false);
        assert_eq!([0.0, 52.0, 56.9, 57.1, 652.0, 900.0].map(|x| nearest(&past, &plot, x).unwrap()), [0, 0, 0, 1, 60, 60]);
        assert_eq!(nearest(&history(&[]), &plot, 100.0), None);
    }

    #[test]
    fn names_stay_clear_of_curves_and_lines() {
        let plot = plot(false);
        let past = history(&(0..=60).map(|index| (f64::from(index), Some(1.0))).collect::<Vec<_>>());
        for levels in [vec![0.43], vec![0.05, 0.83], vec![0.02, 0.24, 0.45], vec![0.5, 0.5, 0.5], vec![0.0, 1.0], vec![0.99, 0.98]] {
            let series: Vec<_> = levels.iter().map(|level| Series::new("Name", &past, |_| Some(*level), 1.0)).collect();
            let places = name_places(&plot, &series, &vec![60.0; levels.len()], 62.0);
            for (index, baseline) in places.iter().enumerate() {
                let covered = baseline - 10.0..=baseline + 3.0;
                assert!(plot.lines().iter().all(|line| !covered.contains(line)), "{levels:?}: {places:?}");
                assert!(levels.iter().all(|level| !covered.contains(&plot.y(*level, false))), "{levels:?}: {places:?}");
                assert!(places[..index].iter().all(|other| (other - baseline).abs() > 13.0), "{levels:?}: {places:?}");
                assert!((baseline - plot.y(levels[index], false)).abs() < 70.0, "{levels:?}: {places:?}");
            }
        }
    }

    #[test]
    fn long_ranges_have_curves_from_edge_to_edge() {
        let mut past = History::default();
        // At the slowest rate, and with twenty minutes of sleep.
        for index in (0..=720).filter(|index| !(400..520).contains(index)) {
            past.push(Sample { time: f64::from(index) * 10.0, cpu: Some(0.5), ..Default::default() });
        }
        for (range, count) in [(TimeRange::Five, 1), (TimeRange::Thirty, 1), (TimeRange::Sixty, 2)] {
            let plot = Plot { span: range.seconds(), ..plot(false) };
            let runs = cpu(&past.excerpt(range)).runs(&plot);
            assert_eq!(runs.len(), count, "{range:?}");
            assert_eq!((runs[0][0].0, runs[count - 1].last().unwrap().0), (52.0, 652.0), "{range:?}");
        }
    }

    #[test]
    fn cells_fill_the_area() {
        let area = Area { left: 21.0, top: 153.0, right: 619.0, bottom: 419.0 };
        let grid = |count| {
            let (cells, _) = cells(count, &area);
            let columns = cells.iter().filter(|cell| cell.top == area.top).count();
            (columns, count.div_ceil(columns))
        };
        for (count, expected) in
            [(1, (1, 1)), (8, (4, 2)), (10, (5, 2)), (12, (4, 3)), (14, (5, 3)), (16, (4, 4)), (24, (6, 4)), (32, (8, 4))]
        {
            assert_eq!(grid(count), expected, "{count}");
        }
        for count in 1..=512 {
            let (cells, text) = cells(count, &area);
            assert_eq!((cells.len(), text), (count, if count <= 64 { 16.0 } else { 0.0 }));
            assert!(cells.iter().all(|cell| cell.width() >= 8.0 && cell.height() - text >= 8.0), "{count}");
            let edge = |value: fn(&Area) -> f32| cells.iter().map(value).fold(0.0, f32::max);
            assert!(
                (edge(|cell| cell.right) - area.right).abs() < 0.01 && (edge(|cell| cell.bottom) - area.bottom).abs() < 0.01,
                "{count}"
            );
        }
        assert!(cells(0, &area).0.is_empty());
    }

    #[test]
    fn times_fit_the_range() {
        let of = |range| times(range).join(", ");
        assert_eq!(of(TimeRange::One), "vor 60 s, vor 50 s, vor 40 s, vor 30 s, vor 20 s, vor 10 s, jetzt");
        assert_eq!(of(TimeRange::Five), "vor 5 min, vor 4 min, vor 3 min, vor 2 min, vor 1 min, jetzt");
        assert_eq!(of(TimeRange::Fifteen), "vor 15 min, vor 12 min, vor 9 min, vor 6 min, vor 3 min, jetzt");
        assert_eq!(of(TimeRange::Thirty), "vor 30 min, vor 25 min, vor 20 min, vor 15 min, vor 10 min, vor 5 min, jetzt");
        assert_eq!(of(TimeRange::Sixty), "vor 60 min, vor 50 min, vor 40 min, vor 30 min, vor 20 min, vor 10 min, jetzt");
        assert_eq!(of(TimeRange::Day), "vor 24 h, vor 20 h, vor 16 h, vor 12 h, vor 8 h, vor 4 h, jetzt");
        assert_eq!(of(TimeRange::Week), "vor 7 Tagen, vor 6 Tagen, vor 5 Tagen, vor 4 Tagen, vor 3 Tagen, vor 2 Tagen, vor 1 Tag, jetzt");
        let long = [3599.0, 3600.0, 11_549.0, 86_399.0, 86_400.0, 97_200.0, 172_850.0, 183_600.0];
        assert_eq!(
            long.map(|age| age_text(age, TimeRange::Week, &german())),
            [
                "vor 59 min 59 s",
                "vor 1 h",
                "vor 3 h 12 min",
                "vor 23 h 59 min",
                "vor 1 Tag",
                "vor 1 Tag 3 h",
                "vor 2 Tagen",
                "vor 2 Tagen 3 h"
            ]
        );
        let ages = |range| [0.0, 0.4, 41.6, 60.0, 720.3, 750.0].map(|age| age_text(age, range, &german()));
        assert_eq!(ages(TimeRange::Sixty), ["jetzt", "jetzt", "vor 42 s", "vor 1 min", "vor 12 min", "vor 12 min 30 s"]);
        assert_eq!(ages(TimeRange::One)[..3], ["jetzt", "vor 0,5 s", "vor 41,5 s"]);
    }
}
