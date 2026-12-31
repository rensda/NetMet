import AppKit
import NetMetCore
import XCTest
@testable import NetMet

final class PanelHistoryTests: XCTestCase {
    private func history(interval: Double, count: Int) -> PanelHistory {
        var history = PanelHistory()
        for index in 0..<count { history.append(PanelSample(time: Double(index) * interval, interval: interval, cpu: 0.5)) }
        return history
    }

    func testCoversSixtySecondsAtEveryRate() {
        for (interval, count) in [(0.5, 121), (1, 61), (2, 31), (5, 13), (10, 7)] {
            let history = history(interval: interval, count: 500)
            XCTAssertEqual(history.samples.count, count)
            XCTAssertEqual(history.ages.first, 60)
            XCTAssertEqual(history.ages.last, 0)
        }
    }

    func testReachesTheLeftEdgeWithUnevenSamples() {
        var history = PanelHistory()
        for index in 0..<200 { history.append(PanelSample(time: Double(index) * 1.03)) }
        XCTAssertGreaterThanOrEqual(history.ages[0], 60)
        XCTAssertLessThan(history.ages[1], 60)
    }

    func testMemoryIsLimited() {
        XCTAssertEqual(history(interval: 0.01, count: 5000).samples.count, PanelHistory().capacity)
    }

    func testIgnoresASampleOfTheSameMoment() {
        var history = history(interval: 1, count: 3)
        history.append(PanelSample(time: 2))
        XCTAssertEqual(history.samples.count, 3)
    }

    func testFindsGapsButNotSlowerRates() {
        var history = history(interval: 1, count: 3)
        history.append(PanelSample(time: 20))
        history.append(PanelSample(time: 21, interval: 10))
        history.append(PanelSample(time: 31, interval: 10))
        history.append(PanelSample(time: 32, interval: 0.5))
        XCTAssertEqual(history.samples.indices.map(history.isAfterGap), [false, false, false, true, false, false, false])
    }

    func testRemembersWhatTheMacReports() {
        var history = history(interval: 1, count: 1)
        XCTAssertEqual(history.reported, [])
        history.append(PanelSample(time: 1, cpuTemperature: 50, power: 8))
        history.append(PanelSample(time: 2))
        XCTAssertEqual(history.reported, [.cpuTemperature, .power])
    }

    private func longHistory(interval: Double, count: Int) -> PanelHistory {
        var history = PanelHistory(range: .sixty)
        for index in 0..<count { history.append(PanelSample(time: Double(index) * interval, interval: interval, cpu: Double(index % 2))) }
        return history
    }

    func testEveryRangeReachesTheLeftEdgeAtEveryRate() {
        for interval in [0.5, 1, 2, 5, 10] {
            // More than an hour.
            let history = longHistory(interval: interval, count: Int(4000 / interval))
            for range in TimeRange.allCases {
                let shown = history.shown(in: range)
                XCTAssertGreaterThanOrEqual(shown.ages[0], range.seconds, "\(interval) \(range)")
                XCTAssertEqual(shown.ages.last, 0)
                XCTAssertEqual(shown.samples.last, history.samples.last)
                XCTAssertLessThanOrEqual(shown.samples.count, 304, "\(interval) \(range)")
                XCTAssertFalse(shown.samples.indices.contains(where: shown.isAfterGap), "\(interval) \(range)")
                XCTAssertEqual(shown.ages, shown.ages.sorted(by: >))
            }
        }
    }

    func testTheShortestRangeShowsEverySample() {
        let history = longHistory(interval: 1, count: 500)
        XCTAssertEqual(history.shown(in: .one).samples, Array(history.samples.suffix(61)))
    }

    func testLongRangesShowMeans() {
        var history = PanelHistory(range: .sixty)
        for index in 0..<6 {
            history.append(PanelSample(time: Double(index), network: index < 3 ? nil : Rate(download: Double(index), upload: 0), cpu: index == 1 ? nil : Double(index)))
        }
        XCTAssertEqual(history.shown(in: .fifteen).samples, [
            PanelSample(time: 1, interval: 3, cpu: 1),
            PanelSample(time: 3.5, interval: 3, network: Rate(download: 3.5, upload: 0), cpu: 3.5),
            PanelSample(time: 5, network: Rate(download: 5, upload: 0), cpu: 5),
        ])
    }

    func testEveryCoreHasItsOwnMean() {
        var history = PanelHistory(range: .sixty)
        let samples: [[Float]] = [[], [0.5, 1], [1], [0.25]]
        for (index, cores) in samples.enumerated() { history.append(PanelSample(time: Double(index), cores: cores)) }
        XCTAssertEqual(history.shown(in: .fifteen).samples.map(\.cores), [[0.75, 1], [0.25]])
    }

    func testCoresFillTheirPlace() {
        for (count, columns) in [(1, 1), (8, 4), (10, 5), (12, 4), (14, 5), (16, 4), (24, 6), (32, 8)] { XCTAssertEqual(PanelCores(count: count).columns, columns, "\(count)") }
        for count in 1...256 {
            let layout = PanelCores(count: count)
            for core in 0..<count {
                XCTAssertTrue(PanelCores.frame.insetBy(dx: -0.01, dy: -0.01).contains(layout.cell(core)), "\(core) of \(count)")
                XCTAssertGreaterThanOrEqual(min(layout.chart(core).width, layout.chart(core).height), 8, "\(core) of \(count)")
            }
        }
    }

    func testFinishedMeansDoNotChange() {
        var history = longHistory(interval: 1, count: 2000)
        let before = history.shown(in: .thirty).samples
        history.append(PanelSample(time: 2000, cpu: 1))
        let after = history.shown(in: .thirty).samples
        XCTAssertEqual(Array(before.dropLast(2).suffix(290)), Array(after.filter { $0.time <= before[before.count - 3].time }.suffix(290)))
    }

    func testExtremesAreSingleReadings() {
        for range in TimeRange.allCases {
            var history = PanelHistory(range: .sixty)
            // The first spike is a second too old, the second one is short.
            let newest = Int(range.seconds) + 10
            for second in 0...newest { history.append(PanelSample(time: Double(second), cpu: second == 9 ? 1 : second == 11 ? 0.9 : second == 30 ? 0.1 : 0.5)) }
            let shown = history.shown(in: range)
            XCTAssertEqual(shown.extremes.cpu, 0.1...0.9, "\(range)")
            XCTAssertNil(shown.extremes.memory)
            if range == .sixty { XCTAssertLessThan(shown.samples.dropFirst(2).compactMap(\.cpu).max() ?? 1, 0.6) }
        }
    }

    func testTheSumHasItsOwnExtremes() {
        var history = PanelHistory()
        history.append(PanelSample(time: 1, network: Rate(download: 10, upload: 1), disk: Rate(download: 3, upload: 4)))
        history.append(PanelSample(time: 2, cpu: .nan))
        history.append(PanelSample(time: 3, network: Rate(download: 2, upload: 7)))
        let extremes = history.extremes
        XCTAssertEqual([extremes.upload, extremes.download, extremes.traffic], [1...7, 2...10, 9...11])
        XCTAssertEqual([extremes.read, extremes.written, extremes.cpu], [3...3, 4...4, nil])
        history.forgetNetwork()
        XCTAssertNil(history.extremes.traffic)
    }

    func testLongRangesStillShowSleep() {
        var history = longHistory(interval: 1, count: 100)
        for second in 400..<500 { history.append(PanelSample(time: Double(second), cpu: 0)) }
        let shown = history.shown(in: .fifteen)
        XCTAssertEqual(shown.samples.indices.filter(shown.isAfterGap).count, 1)
    }

    func testOnlyOneOldSampleIsLeftAfterALongSleep() {
        var history = longHistory(interval: 0.5, count: 8000)
        history.append(PanelSample(time: 100_000, cpu: 1))
        XCTAssertEqual(history.samples.map(\.time), [3999.5, 100_000])
    }

    func testAnEmptyHistoryStaysEmpty() {
        for range in TimeRange.allCases { XCTAssertEqual(PanelHistory(range: .sixty).shown(in: range).samples, []) }
    }

    func testMarksDivideTheRangeEvenly() {
        XCTAssertEqual(TimeRange.one.marks, ["vor 60 s", "vor 50 s", "vor 40 s", "vor 30 s", "vor 20 s", "vor 10 s", "jetzt"])
        XCTAssertEqual(TimeRange.five.marks, ["vor 5 min", "vor 4 min", "vor 3 min", "vor 2 min", "vor 1 min", "jetzt"])
        XCTAssertEqual(TimeRange.fifteen.marks, ["vor 15 min", "vor 12 min", "vor 9 min", "vor 6 min", "vor 3 min", "jetzt"])
        XCTAssertEqual(TimeRange.thirty.marks, ["vor 30 min", "vor 25 min", "vor 20 min", "vor 15 min", "vor 10 min", "vor 5 min", "jetzt"])
        XCTAssertEqual(TimeRange.sixty.marks, ["vor 60 min", "vor 50 min", "vor 40 min", "vor 30 min", "vor 20 min", "vor 10 min", "jetzt"])
        XCTAssertEqual([0, 42, 60, 750].map(TimeRange.text), ["jetzt", "vor 42 s", "vor 1 min", "vor 12 min 30 s"])
    }

    func testForgetsOneKindOfRates() {
        var history = PanelHistory()
        history.append(PanelSample(time: 1, network: .zero, disk: .zero, cpu: 0.2))
        history.forgetNetwork()
        XCTAssertEqual(history.samples, [PanelSample(time: 1, disk: .zero, cpu: 0.2)])
        history.forgetDisks()
        XCTAssertEqual(history.samples, [PanelSample(time: 1, cpu: 0.2)])
    }
}

final class PanelAxisTests: XCTestCase {
    func testStepsAreOneTwoFive() {
        let values = [0, 0.3, 0.5, 1, 1.01, 2, 3, 5.1, 10, 11, 499, 501, 1000]
        XCTAssertEqual(values.map(PanelAxis.step), [1, 0.5, 0.5, 1, 2, 2, 5, 10, 10, 20, 500, 1000, 1000])
    }

    func testTheUnitFollowsTheHighestValue() {
        func scale(_ peak: Double, _ unit: BandwidthUnit) -> String {
            let scale = PanelAxis.rate(peak: peak, unit: unit)
            XCTAssertGreaterThanOrEqual(scale.bytesPerSecond, peak * 0.999999)
            return "\(PanelAxis.text(scale.value, locale: Locale(identifier: "de_DE"))) \(scale.symbol)"
        }
        XCTAssertEqual(scale(0, .automatic), "100 kbit/s")
        XCTAssertEqual(scale(150_000, .automatic), "2 Mbit/s")
        XCTAssertEqual(scale(70_000, .automatic), "1 Mbit/s")
        XCTAssertEqual(scale(100_000_000, .automatic), "1 Gbit/s")
        XCTAssertEqual(scale(0, .automaticBytes), "1 MB/s")
        XCTAssertEqual(scale(800_000_000, .automaticBytes), "1 GB/s")
        XCTAssertEqual(scale(0, .gigabits), "0,01 Gbit/s")
        XCTAssertEqual(scale(125_000_000, .kilobits), "1000000 kbit/s")
        XCTAssertEqual(scale(12_500, .megabytes), "0,1 MB/s")
    }
}

final class PanelChartTests: XCTestCase {
    private func state(_ samples: [PanelSample]) -> PanelState {
        var state = PanelState(locale: Locale(identifier: "de_DE"))
        state.settings.layout = .separate
        state.settings.bandwidthUnit = .automatic
        state.settings.temperatureUnit = .celsius
        for sample in samples { state.history.append(sample) }
        return state
    }

    func testBothHalvesHaveTheSameScale() {
        var state = state([PanelSample(time: 1, network: Rate(download: 150_000, upload: 25_000))])
        let chart = PanelChart(.network, state)
        XCTAssertEqual(chart.left, PanelChart.Axis(unit: "Mbit/s", labels: ["2", "1", "0", "1", "2"]))
        XCTAssertEqual(chart.series.map(\.shares), [[0.1], [0.6]])
        XCTAssertEqual(chart.series.map { $0.value(0).text }, ["200 kbit/s", "1,2 Mbit/s"])

        state.settings.layout = .combined
        let sum = PanelChart(.network, state)
        XCTAssertEqual(sum.left.labels, ["2", "1,5", "1", "0,5", "0"])
        XCTAssertEqual(sum.series.map(\.shares), [[0.7]])
        XCTAssertFalse(sum.isMirrored)
    }

    func testReadsAreAboveWrites() {
        let chart = PanelChart(.disk, state([PanelSample(time: 1, disk: Rate(download: 500_000, upload: 800_000))]))
        XCTAssertEqual(chart.series.map(\.name), ["Liest", "Schreibt"])
        XCTAssertEqual(chart.series.map(\.shares), [[0.5], [0.8]])
    }

    func testExtremesHaveTheUnitsOfTheirCurves() {
        var state = state([PanelSample(time: 1, network: Rate(download: 150_000, upload: 25_000), cpu: 0.08, videoMemory: 0.5, cpuTemperature: 50),
                           PanelSample(time: 2, network: Rate(download: 25_000, upload: 50_000), cpu: 0.6, cpuTemperature: 92)])
        func texts(_ device: PanelDevice) -> [String] {
            PanelChart(device, state).series.map { series in series.extremes.map { "\(series.name) \($0.lowest.text) \($0.highest.text)" } ?? series.name }
        }
        XCTAssertEqual(texts(.network), ["Upload 200 kbit/s 400 kbit/s", "Download 200 kbit/s 1,2 Mbit/s"])
        XCTAssertEqual(texts(.cpu), ["Auslastung 8 % 60 %", "Temperatur 50 °C 92 °C"])
        XCTAssertEqual(PanelChart(.cpu, state).series[1].extremes?.highest.heat, .hot)
        // Nothing was measured, and the size of the memory is unknown.
        state.settings.videoMemoryUnit = .gigabytes
        XCTAssertEqual(texts(.gpu), ["Auslastung", "VRAM"])
        state.settings.videoMemoryUnit = .percent
        XCTAssertEqual(texts(.gpu), ["Auslastung", "VRAM 50 % 50 %"])
        state.settings.layout = .combined
        XCTAssertEqual(texts(.network), ["Summe 600 kbit/s 1,4 Mbit/s"])
    }

    func testTheTemperatureHasAnAxisOfItsOwn() {
        var state = state([PanelSample(time: 1, cpu: 0.08)])
        XCTAssertNil(PanelChart(.cpu, state).right)
        state.history.append(PanelSample(time: 2, cpu: 0.08, cpuTemperature: 50))
        XCTAssertEqual(PanelChart(.cpu, state).right?.labels, ["100", "75", "50", "25", "0"])
        state.settings.temperatureUnit = .fahrenheit
        let chart = PanelChart(.cpu, state)
        XCTAssertEqual(chart.right, PanelChart.Axis(unit: "°F", labels: ["212", "167", "122", "77", "32"]))
        // The curve is the same in both units: 122 °F is in the middle as well.
        XCTAssertEqual(chart.series[1].shares, [nil, 0.5])
    }

    func testCurvesEndWhereValuesAreMissing() {
        XCTAssertEqual(PanelChart.runs([nil, 1, 1, nil, 1, 1, 1], isAfterGap: { $0 == 6 }), [[1, 2], [4, 5], [6]])
        XCTAssertEqual(PanelChart.runs([], isAfterGap: { _ in false }), [])
    }

    func testTheMarkSnapsToASample() {
        let plot = PanelPlot(hasRightAxis: false)
        let ages = stride(from: 61.0, through: 0, by: -1).map { $0 }
        XCTAssertEqual(plot.sample(at: plot.x(age: 21.4), ages: ages).map { ages[$0] }, 21)
        XCTAssertEqual(plot.sample(at: 0, ages: ages).map { ages[$0] }, 60)
        XCTAssertEqual(plot.sample(at: 638, ages: ages).map { ages[$0] }, 0)
        XCTAssertNil(plot.sample(at: 100, ages: []))
    }

    /// Names of curves never stand on a grid line, on another curve or on each other.
    func testNamesFindAFreePlace() throws {
        for (load, memory, celsius) in [(0.05, 0.24, 44.0), (0.5, 0.5, 50), (0.99, 0.3, 25), (0, 0, 98), (0.7, 0.72, 71)] {
            let samples = (0...60).map { index in
                PanelSample(time: Double(index), gpu: load + 0.01 * sin(Double(index)), videoMemory: memory, gpuTemperature: celsius)
            }
            let state = state(samples)
            let labels = {
                var state = state
                state.device = .gpu
                return PanelScene.labels(state)
            }()
            XCTAssertEqual(labels.count, 3)
            for (index, baseline) in labels.enumerated() {
                for line in stride(from: PanelPlot.top, through: PanelPlot.bottom, by: 62) {
                    XCTAssertFalse(line > baseline - 10 && line < baseline + 4, "\(load) \(memory) \(celsius): \(labels)")
                }
                for other in labels[..<index] { XCTAssertGreaterThanOrEqual(abs(other - baseline), 15) }
            }
        }
    }

    func testNamesStayWhileTheCurveHardlyMoves() {
        let samples = (0...60).map { PanelSample(time: Double($0), cpu: 0.1) }
        var state = state(samples)
        state.device = .cpu
        state.labels[.cpu] = PanelScene.labels(state)
        for index in 61..<120 { state.history.append(PanelSample(time: Double(index), cpu: 0.11)) }
        XCTAssertEqual(PanelScene.labels(state), state.labels[.cpu])
        for index in 120..<200 { state.history.append(PanelSample(time: Double(index), cpu: 0.8)) }
        XCTAssertNotEqual(PanelScene.labels(state), state.labels[.cpu])
    }
}

final class PanelOrderTests: XCTestCase {
    func testATabGoesToTheClosestPlace() {
        func target(_ left: CGFloat, count: Int = 5) -> Int { PanelDrag.target(left: left, count: count, width: 638) }
        XCTAssertEqual([0, 60, 70, 255, 510, 900].map { target($0) }, [0, 0, 1, 2, 4, 4])
        XCTAssertEqual(target(-50), 0)
        XCTAssertEqual(target(300, count: 1), 0)
    }

    func testTabsAndDisplayShareTheirOrder() {
        var state = PanelState()
        state.history.append(PanelSample(time: 1, power: 8))
        XCTAssertEqual(state.devices, PanelDevice.allCases)
        state.order = state.order(moving: .cpu, to: 0)
        XCTAssertEqual(state.devices, [.cpu, .network, .disk, .gpu, .memory, .power])
        // The temperatures of the text design stay where they were.
        XCTAssertEqual(state.order.segments, [.cpu, .network, .disk, .gpu, .memory, .temperature, .power])
        XCTAssertEqual(state.order(moving: .cpu, to: 0), state.order)
    }

    func testTabsFillTheWholeWidth() {
        for count in 1...6 {
            let frames = (0..<count).map { PanelScene.tabFrame($0, of: count) }
            XCTAssertEqual(frames.first?.minX, 0)
            XCTAssertEqual(frames.last?.maxX, PanelScene.width)
            for (left, right) in zip(frames, frames.dropFirst()) { XCTAssertEqual(left.maxX, right.minX) }
        }
    }
}

final class PanelPlacementTests: XCTestCase {
    private let visible = NSRect(x: 0, y: 70, width: 1440, height: 805)
    private let size = PanelScene.size

    @MainActor
    func testOpensBelowTheDisplay() {
        let item = NSRect(x: 500, y: 875, width: 300, height: 25)
        XCTAssertEqual(PanelWindow.frame(anchor: item, visible: visible), NSRect(x: 500, y: 875 - 6 - size.height, width: size.width, height: size.height))
    }

    @MainActor
    func testStaysOnTheScreen() {
        let right = PanelWindow.frame(anchor: NSRect(x: 1200, y: 875, width: 200, height: 25), visible: visible)
        XCTAssertEqual(right.maxX, 1428)
        XCTAssertEqual(PanelWindow.frame(anchor: nil, visible: visible), right)
        // On a second screen to the left of the first one.
        let left = PanelWindow.frame(anchor: NSRect(x: -1930, y: 1055, width: 200, height: 25), visible: NSRect(x: -1920, y: 0, width: 1920, height: 1055))
        XCTAssertEqual(left.minX, -1908)
    }

    @MainActor
    func testOpensAboveAnOverlayAtTheBottom() {
        XCTAssertEqual(PanelWindow.frame(anchor: NSRect(x: 100, y: 100, width: 300, height: 30), visible: visible).minY, 136)
        // Without space on either side it covers the overlay.
        let middle = PanelWindow.frame(anchor: NSRect(x: 100, y: 450, width: 300, height: 30), visible: visible)
        XCTAssertEqual(middle.size, size)
        XCTAssertTrue(visible.contains(middle))
    }

    @MainActor
    func testGetsLowerOnASmallScreen() {
        let small = NSRect(x: 0, y: 60, width: 1024, height: 555)
        let frame = PanelWindow.frame(anchor: NSRect(x: 100, y: 615, width: 300, height: 25), visible: small)
        XCTAssertEqual(frame.maxY, 609)
        XCTAssertEqual(frame.minY, 72)
    }
}
