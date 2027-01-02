import AppKit
import NetMetCore

/// The scale of the big chart.
enum PanelAxis {
    /// The next one of 1, 2, 5, 10, 20, 50 and so on that is not below `value`.
    static func step(above value: Double) -> Double {
        guard value > 0, value.isFinite else { return 1 }
        let power = pow(10, floor(log10(value)))
        // A tiny bit more, because 0.3 / 0.1 is not exactly 3.
        let steps: [Double] = [power, 2 * power, 5 * power]
        return steps.first { value <= $0 * (1 + 1e-9) } ?? 10 * power
    }

    /// For a fan: the next step of 500 that is not below `peak`.
    static func speed(peak: Double) -> Double {
        max(500, (peak / 500).rounded(.up) * 500)
    }

    struct RateScale: Equatable {
        /// At the edge of the chart, in bytes per second and in the unit of the axis.
        var bytesPerSecond: Double
        var value: Double
        var symbol: String
    }

    /// `peak` is in bytes per second. Idle traffic stays flat: the scale never gets smaller than 100 kbit/s or 1 MB/s.
    static func rate(peak: Double, unit: BandwidthUnit) -> RateScale {
        let factor: Double = unit.unit == .bits ? 8 : 1
        let divisors = [1e3, 1e6, 1e9]
        let step: Int
        let value: Double
        if let fixed = unit.step {
            step = fixed
            value = Self.step(above: max(peak * factor / divisors[step], [100, 0.1, 0.01][step]))
        } else {
            let highest = max(peak * factor, unit.unit == .bits ? 1e5 : 1e6)
            // Above 500 the next step is 1000, which is 1 in the next unit.
            step = highest <= 5e5 ? 0 : highest <= 5e8 ? 1 : 2
            value = Self.step(above: highest / divisors[step])
        }
        return RateScale(bytesPerSecond: value * divisors[step] / factor, value: value, symbol: unit.unit.symbols[step])
    }

    /// As few decimals as possible.
    static func text(_ value: Double, locale: Locale) -> String {
        value.formatted(FloatingPointFormatStyle<Double>(locale: locale).precision(.fractionLength(0...4)).grouping(.never))
    }
}

/// The curves of one device over the last minutes.
struct PanelChart {
    struct Axis: Equatable {
        var unit: String
        /// Five labels from top to bottom.
        var labels: [String]
    }

    enum Side {
        case whole
        /// Two curves that grow away from the middle.
        case upper, lower
    }

    enum Stroke { case solid, dashed, dotted }

    struct Series {
        var name: String
        /// Next to the curve.
        var label: String
        var side = Side.whole
        var stroke = Stroke.solid
        var isFilled = true
        /// Shares of the axis, one for every sample.
        var shares: [Double?]
        /// The same values as text.
        var value: (Int) -> PanelValue
        /// The lowest and the highest reading as text. Nil without any reading.
        var extremes: Extremes?
    }

    struct Extremes: Equatable {
        var lowest: PanelValue
        var highest: PanelValue

        init?(_ extremes: PanelExtremes.Extremes?, _ text: (Double) -> PanelValue) {
            guard let extremes else { return nil }
            (lowest, highest) = (text(extremes.lowerBound), text(extremes.upperBound))
            // Shares of a memory whose size is unknown right now.
            if lowest.isMissing || highest.isMissing { return nil }
        }
    }

    var left: Axis
    var right: Axis?
    var series: [Series]
    var isMirrored: Bool { series.contains { $0.side != .whole } }

    /// `isSum` adds up both directions, whatever the settings say.
    init(_ device: PanelDevice, _ state: PanelState, isSum: Bool? = nil) {
        let samples = state.history.samples
        let reported = state.history.reported
        let extremes = state.history.extremes
        let percent = Axis(unit: "%", labels: ["100", "75", "50", "25", "0"])
        let isCelsius = state.settings.temperatureUnit == .celsius
        let degrees = Axis(unit: state.settings.temperatureUnit.symbol, labels: isCelsius ? percent.labels : ["212", "167", "122", "77", "32"])
        func text(_ value: Double) -> String { PanelAxis.text(value, locale: state.locale) }
        func temperature(_ values: [Double?], _ extremes: PanelExtremes.Extremes?) -> Series {
            Series(name: tr("Temperatur"), label: tr("Temperatur"), stroke: .dotted, isFilled: false, shares: values.map { $0.map { $0 / 100 } },
                   value: { state.temperature(values[$0]) }, extremes: Extremes(extremes) { state.temperature($0) })
        }
        func rates(_ rates: [Rate?], unit: BandwidthUnit, isSum: Bool, upper: (String, String), lower: (String, String), flipped: Bool,
                   extremes: (upper: PanelExtremes.Extremes?, lower: PanelExtremes.Extremes?, sum: PanelExtremes.Extremes?)) -> (Axis, [Series]) {
            // The upper half shows uploads. For disks it shows what is read, which counts as a download.
            let up = rates.map { $0.map { flipped ? $0.download : $0.upload } }
            let down = rates.map { $0.map { flipped ? $0.upload : $0.download } }
            let sums = rates.map { $0?.total }
            let scale = PanelAxis.rate(peak: (isSum ? sums : up + down).compactMap { $0 }.max() ?? 0, unit: unit)
            func series(_ names: (String, String), _ side: Side, _ values: [Double?], _ extremes: PanelExtremes.Extremes?) -> Series {
                Series(name: tr(names.0), label: tr(names.1), side: side, shares: values.map { $0.map { $0 / scale.bytesPerSecond } },
                       value: { state.rate(values[$0], unit) }, extremes: Extremes(extremes) { state.rate($0, unit) })
            }
            if isSum {
                return (Axis(unit: scale.symbol, labels: (0...4).map { text(scale.value * Double(4 - $0) / 4) }), [series(("Summe", "Summe"), .whole, sums, extremes.sum)])
            }
            let labels = [scale.value, scale.value / 2, 0, scale.value / 2, scale.value].map(text)
            return (Axis(unit: scale.symbol, labels: labels), [series(upper, .upper, up, extremes.upper), series(lower, .lower, down, extremes.lower)])
        }

        switch device {
        case .network:
            (left, series) = rates(samples.map(\.network), unit: state.settings.bandwidthUnit, isSum: isSum ?? (state.settings.layout == .combined),
                                   upper: ("Upload", "↑ Upload"), lower: ("Download", "↓ Download"), flipped: false,
                                   extremes: (extremes.upload, extremes.download, extremes.traffic))
        case .disk:
            (left, series) = rates(samples.map(\.disk), unit: .automaticBytes, isSum: isSum ?? false, upper: ("Liest", "Liest"), lower: ("Schreibt", "Schreibt"), flipped: true,
                                   extremes: (extremes.read, extremes.written, nil))
        case .cpu:
            let loads = samples.map(\.cpu)
            left = percent
            series = [Series(name: tr("Auslastung"), label: tr("Auslastung"), shares: loads, value: { state.percent(loads[$0]) }, extremes: Extremes(extremes.cpu) { state.percent($0) })]
            if reported.contains(.cpuTemperature) {
                right = degrees
                series.append(temperature(samples.map(\.cpuTemperature), extremes.cpuTemperature))
            }
        case .gpu:
            let loads = samples.map(\.gpu)
            left = percent
            series = [Series(name: tr("Auslastung"), label: tr("Auslastung"), shares: loads, value: { state.percent(loads[$0]) }, extremes: Extremes(extremes.gpu) { state.percent($0) })]
            if reported.contains(.videoMemory) {
                let shares = samples.map(\.videoMemory)
                series.append(Series(name: "VRAM", label: "VRAM", stroke: .dashed, isFilled: false, shares: shares,
                                     value: { state.videoMemory(share: shares[$0]) }, extremes: Extremes(extremes.videoMemory) { state.videoMemory(share: $0) }))
            }
            if reported.contains(.gpuTemperature) {
                right = degrees
                series.append(temperature(samples.map(\.gpuTemperature), extremes.gpuTemperature))
            }
        case .memory:
            let shares = samples.map(\.memory)
            left = percent
            series = [Series(name: tr("Belegt"), label: tr("Belegt"), shares: shares, value: { state.percent(shares[$0]) }, extremes: Extremes(extremes.memory) { state.percent($0) })]
            if let total = state.readings.memory?.total {
                let gigabytes = Double(total) / Double(1 << 30)
                right = Axis(unit: "GB", labels: (0...4).map { text((gigabytes * Double(4 - $0) / 4 * 10).rounded() / 10) })
            }
        case .cooling:
            // Every fan has a chart and a scale of its own, see `PanelCooling`.
            left = Axis(unit: RPMFormatter.unit, labels: [])
            series = (state.availableFans + state.hiddenFans).map { fan in
                let index = state.readings.fans.firstIndex { $0.id == fan.id } ?? 0
                let speeds = samples.map { index < $0.fans.count ? $0.fans[index] : nil }
                let scale = PanelAxis.speed(peak: (index < extremes.fans.count ? extremes.fans[index] : nil)?.upperBound ?? 0)
                let name = state.settings.fans.name(of: fan)
                return Series(name: name, label: name, shares: speeds.map { $0.map { $0 / scale } }, value: { state.speed(speeds[$0]) })
            }
        case .power:
            let watts = samples.map(\.power)
            let scale = PanelAxis.step(above: max(10, watts.compactMap { $0 }.max() ?? 0))
            left = Axis(unit: "W", labels: (0...4).map { text(scale * Double(4 - $0) / 4) })
            series = [Series(name: tr("Verbrauch"), label: tr("Verbrauch"), shares: watts.map { $0.map { $0 / scale } },
                             value: { state.watts(watts[$0]) }, extremes: Extremes(extremes.power) { state.watts($0) })]
        }
    }

    /// The samples of a curve without a gap between them.
    static func runs(_ shares: [Double?], isAfterGap: (Int) -> Bool) -> [[Int]] {
        var runs: [[Int]] = []
        for index in shares.indices where shares[index] != nil {
            if let last = runs.last?.last, last == index - 1, !isAfterGap(index) {
                runs[runs.count - 1].append(index)
            } else {
                runs.append([index])
            }
        }
        return runs
    }

    /// A single point between two gaps, such as half an hour of use in a week, becomes a short line. Otherwise nothing would show.
    static func widened(_ points: [NSPoint]) -> [NSPoint] {
        guard points.count == 1, let point = points.first else { return points }
        return [NSPoint(x: point.x - 1, y: point.y), NSPoint(x: point.x + 1, y: point.y)]
    }
}

/// The grid of a chart and what is where in it. The origin is at the top left.
struct PanelPlot {
    static let left: CGFloat = 52
    static let top: CGFloat = 26
    static let labelX: CGFloat = 62

    let right: CGFloat
    let bottom: CGFloat

    /// From the left edge of the grid to the right one.
    let seconds: Double

    init(hasRightAxis: Bool, range: TimeRange = .one, layout: PanelLayout = .standard) {
        right = layout.width - (hasRightAxis ? 54 : 20)
        bottom = 274 + layout.chartExtra
        seconds = range.seconds
    }

    var frame: NSRect { NSRect(x: Self.left, y: Self.top, width: right - Self.left, height: bottom - Self.top) }

    /// The horizontal lines of the grid from top to bottom, on whole points.
    var lines: [CGFloat] { (0...4).map { (Self.top + CGFloat($0) * (bottom - Self.top) / 4).rounded() } }

    func x(age: Double) -> CGFloat {
        right - CGFloat(age / seconds) * (right - Self.left)
    }

    func y(_ share: Double, _ side: PanelChart.Side) -> CGFloat {
        let share = CGFloat(min(max(share, 0), 1))
        let middle = (Self.top + bottom) / 2
        return switch side {
        case .whole: bottom - share * (bottom - Self.top)
        case .upper: middle - share * (middle - Self.top)
        case .lower: middle + share * (bottom - middle)
        }
    }

    /// The sample that is closest to the mouse. Samples to the left of the grid do not count.
    func sample(at x: CGFloat, ages: [Double]) -> Int? {
        ages.indices.filter { ages[$0] <= seconds + 1e-6 }.min { abs(self.x(age: ages[$0]) - x) < abs(self.x(age: ages[$1]) - x) }
    }

    /// The baselines of the names of the curves: close to the curve, but not on a grid line, another curve or another name.
    /// `previous` ones stay as long as they are good enough, so that the names do not jump with every sample.
    func labels(for chart: PanelChart, ages: [Double], widths: [CGFloat], previous: [CGFloat]?) -> [CGFloat] {
        // Mirrored curves leave the outer corners to their names.
        if chart.isMirrored { return chart.series.map { $0.side == .upper ? Self.top + 20 : bottom - 12 } }

        /// The height that a curve takes up behind a name.
        func span(_ series: PanelChart.Series, width: CGFloat) -> (top: CGFloat, bottom: CGFloat)? {
            let step = CGFloat((ages.dropLast().last ?? 1) / seconds) * (right - Self.left)
            let range = (Self.labelX - 4 - step)...(Self.labelX + width + 4 + step)
            let heights = ages.indices.compactMap { index in range.contains(x(age: ages[index])) ? series.shares[index].map { y($0, series.side) } : nil }
            guard let top = heights.min(), let bottom = heights.max() else { return nil }
            return (top, bottom)
        }

        let lines = lines
        var placed: [CGFloat] = []
        for (index, series) in chart.series.enumerated() {
            let width = widths[index]
            var own = (top: bottom, bottom: bottom)
            if let behind = span(series, width: width) {
                own = behind
            } else if let first = series.shares.compactMap({ $0 }).first {
                // The curve has not grown that far yet.
                own = (y(first, series.side), y(first, series.side))
            }
            let others = chart.series.indices.filter { $0 != index }.compactMap { span(chart.series[$0], width: width) }
            func cost(_ baseline: CGFloat) -> CGFloat {
                let (top, bottom) = (baseline - 9, baseline + 3)
                let above = own.top - bottom, below = top - own.bottom
                var cost = above >= 3 ? abs(above - 6) : below >= 3 ? abs(below - 6) + 4 : 1000
                if lines.contains(where: { $0 > top - 2 && $0 < bottom + 2 }) { cost += 500 }
                if others.contains(where: { $0.top < bottom + 3 && $0.bottom > top - 3 }) { cost += 300 }
                if placed.contains(where: { abs($0 - baseline) < 15 }) { cost += 800 }
                return cost
            }
            if let previous, previous.indices.contains(index), previous.count == chart.series.count, cost(previous[index]) < 30 {
                placed.append(previous[index])
            } else {
                let candidates = stride(from: Self.top + 12, through: bottom - 5, by: 1)
                placed.append(candidates.min { cost($0) < cost($1) } ?? bottom - 15)
            }
        }
        return placed
    }
}
