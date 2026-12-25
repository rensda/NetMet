import XCTest
@testable import NetMetCore

final class RateMeterTests: XCTestCase {
    func testFirstReadingIsZero() {
        var meter = RateMeter()
        XCTAssertEqual(meter.update(counters: ["en0": .init(received: 500, sent: 500)], time: 0), .zero)
    }

    func testSumsInterfacesAndDividesByElapsedTime() {
        var meter = RateMeter()
        _ = meter.update(counters: ["en0": .init(received: 100, sent: 10), "en1": .init(received: 0, sent: 0)], time: 10)
        let rate = meter.update(counters: ["en0": .init(received: 300, sent: 30), "en1": .init(received: 200, sent: 0)], time: 12)
        XCTAssertEqual(rate, Rate(download: 200, upload: 10))
    }

    func testNewInterfaceAndResetCounterCauseNoSpike() {
        var meter = RateMeter()
        _ = meter.update(counters: ["en0": .init(received: 9_000, sent: 9_000)], time: 0)
        let rate = meter.update(counters: ["en0": .init(received: 5, sent: 5), "en7": .init(received: 1_000_000, sent: 1_000_000)], time: 1)
        XCTAssertEqual(rate, .zero)
    }
}

final class RateFormatterTests: XCTestCase {
    private let locale = Locale(identifier: "en_US_POSIX")

    func testUnitsAndRounding() {
        // Input in bits per second.
        let cases: [(Double, String)] = [
            (0, "0 kbit/s"), (340_000, "340 kbit/s"), (999_499, "999 kbit/s"), (999_500, "1.0 Mbit/s"),
            (12_340_000, "12.3 Mbit/s"), (99_960_000, "100 Mbit/s"), (999_500_000, "1.0 Gbit/s"),
        ]
        for (bits, expected) in cases {
            XCTAssertEqual(RateFormatter.string(bits / 8, peak: 0, locale: locale), expected)
        }
    }

    func testUsesLocaleDecimalSeparator() {
        XCTAssertEqual(RateFormatter.string(1_500_000 / 8, peak: 0, locale: Locale(identifier: "de_DE")), "1,5 Mbit/s")
    }

    func testUnitFollowsRecentPeakAndDropsBackOnceTrafficCalmsDown() {
        var history = RateHistory()
        func shown(afterDownloading bytes: Double) -> String {
            history.append(Rate(download: bytes, upload: 0))
            return RateFormatter.string(bytes, peak: history.recentPeak(\.download), locale: locale)
        }
        XCTAssertEqual(shown(afterDownloading: 10_000), "80 kbit/s")
        XCTAssertEqual(shown(afterDownloading: 5_000_000), "40.0 Mbit/s")
        for _ in 1..<Int(RateHistory.unitSeconds) {
            XCTAssertEqual(shown(afterDownloading: 25_000), "0.2 Mbit/s")
        }
        XCTAssertEqual(shown(afterDownloading: 25_000), "200 kbit/s")
    }

    func testHistoryKeepsOnlyTheNewestRates() {
        var history = RateHistory()
        for second in 0...RateHistory.capacity {
            history.append(Rate(download: Double(second), upload: 0))
        }
        XCTAssertEqual(history.rates.count, RateHistory.capacity)
        XCTAssertEqual(history.rates.first?.download, 1)
    }
}

final class NetworkCountersTests: XCTestCase {
    func testOnlyPhysicalInterfacesCount() {
        XCTAssertTrue(NetworkCounters.isPhysical("en0"))
        XCTAssertTrue(NetworkCounters.isPhysical("en12"))
        for name in ["lo0", "utun3", "awdl0", "bridge0", "en"] {
            XCTAssertFalse(NetworkCounters.isPhysical(name), name)
        }
    }

    /// Needs internet access, so it only runs when NETMET_LIVE_TEST is set (as in CI).
    func testCountersSeeARealDownload() async throws {
        guard let address = ProcessInfo.processInfo.environment["NETMET_LIVE_TEST"], let source = URL(string: address) else {
            throw XCTSkip("Set NETMET_LIVE_TEST to a download URL to run this test.")
        }
        let before = NetworkCounters.read().values.reduce(0) { $0 + $1.received }
        let (data, _) = try await URLSession(configuration: .ephemeral).data(from: source)
        let after = NetworkCounters.read().values.reduce(0) { $0 + $1.received }
        let counted = after - before
        print("downloaded \(data.count) bytes, counted \(counted)")
        XCTAssertGreaterThan(data.count, 1_000_000)
        XCTAssertGreaterThanOrEqual(counted, UInt64(data.count))
        XCTAssertLessThan(counted, UInt64(data.count) * 2)
    }
}

final class AdapterSelectionTests: XCTestCase {
    func testUncheckedAdapterIsLeftOutAndRemembered() throws {
        let suite = "NetMetTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(AdapterSelection(defaults: defaults).includes("en0"))
        AdapterSelection(defaults: defaults).toggle("en0")
        XCTAssertFalse(AdapterSelection(defaults: defaults).includes("en0"))
        XCTAssertTrue(AdapterSelection(defaults: defaults).includes("en5"))
        AdapterSelection(defaults: defaults).toggle("en0")
        XCTAssertTrue(AdapterSelection(defaults: defaults).includes("en0"))
    }

    func testAdapterCountsFromTheMomentItIsChecked() {
        var meter = RateMeter()
        _ = meter.update(counters: ["en0": .init(received: 0, sent: 0)], time: 0) { _ in false }
        XCTAssertEqual(meter.update(counters: ["en0": .init(received: 5_000, sent: 0)], time: 1) { _ in false }, .zero)
        XCTAssertEqual(meter.update(counters: ["en0": .init(received: 5_200, sent: 0)], time: 2), Rate(download: 200, upload: 0))
    }
}

final class SystemLoadTests: XCTestCase {
    func testCPUShareComesFromTheTicksInBetween() {
        var meter = CPUMeter()
        XCTAssertNil(meter.update(.init(busy: 100, idle: 100)))
        XCTAssertEqual(meter.update(.init(busy: 125, idle: 175)), 0.25)
        XCTAssertEqual(meter.update(.init(busy: 125, idle: 175)), 0.25, "No new ticks keep the last value")
    }

    func testCPUCountersMayWrapAround() {
        var meter = CPUMeter()
        _ = meter.update(.init(busy: .max - 9, idle: .max - 29))
        XCTAssertEqual(meter.update(.init(busy: 0, idle: 0)), 0.25)
    }

    func testLiveValuesArePlausible() throws {
        var meter = CPUMeter()
        _ = meter.update()
        Thread.sleep(forTimeInterval: 0.5)
        let cpu = try XCTUnwrap(meter.update())
        XCTAssertTrue((0...1).contains(cpu))
        let memory = try XCTUnwrap(MemoryReader().read())
        XCTAssertEqual(memory.total, ProcessInfo.processInfo.physicalMemory)
        XCTAssertTrue((0.05...1).contains(memory.share), "\(memory)")
    }
}

final class WattFormatterTests: XCTestCase {
    func testRounding() {
        let locale = Locale(identifier: "de_DE")
        for (watts, expected) in [(8.44, "8,4 W"), (0, "0,0 W"), (-0.01, "0,0 W"), (99.94, "99,9 W"), (99.96, "100 W"), (140, "140 W")] {
            XCTAssertEqual(WattFormatter.string(watts, locale: locale), expected)
        }
    }
}

final class RefreshIntervalTests: XCTestCase {
    func testUnitLooksBackTheSameTimeAtEveryRate() {
        for (interval, readings) in [(0.5, 20), (1, 10), (5, 2), (10, 1)] {
            var history = RateHistory(interval: interval)
            history.append(Rate(download: 100, upload: 0))
            for _ in 1..<readings { history.append(.zero) }
            XCTAssertEqual(history.recentPeak(\.download), 100)
            history.append(.zero)
            XCTAssertEqual(history.recentPeak(\.download), 0)
        }
    }
}

final class PowerReadingTests: XCTestCase {
    private let plugged = PowerSource(hasBattery: true, isConnected: true, isCharging: true, adapterRating: 67)

    func testChargingPowerIsTheAverageSurplus() {
        let reading = PowerReading(source: plugged, system: 8, input: 45, surplus: [36, 38, 37])
        XCTAssertEqual(reading, PowerReading(system: 8, input: 45, battery: 37, adapterRating: 67, isConnected: true))
    }

    func testFullBatteryDoesNotCharge() {
        var source = plugged
        source.isCharging = false
        XCTAssertEqual(PowerReading(source: source, system: 8, input: 8.7, surplus: [0.7]).battery, 0)
    }

    func testWeakAdapterLetsTheBatteryHelp() {
        var source = plugged
        XCTAssertEqual(PowerReading(source: source, system: 30, input: 15, surplus: [-15]).battery, -15)
        source.isCharging = false
        XCTAssertEqual(PowerReading(source: source, system: 30, input: 15, surplus: [-15]).battery, -15)
    }

    func testOnBatteryTheUseComesFromTheBattery() {
        let reading = PowerReading(source: PowerSource(hasBattery: true), system: 6, input: 0, surplus: [])
        XCTAssertEqual(reading, PowerReading(system: 6, battery: -6))
    }

    func testDesktopMacOnlyShowsItsUse() {
        let reading = PowerReading(source: PowerSource(), system: 20, input: 20, surplus: [])
        XCTAssertEqual(reading, PowerReading(system: 20))
    }

    func testReadingNeverFailsBadly() {
        let reading = PowerReader().read()
        print("power on this Mac: \(String(describing: reading)), \(PowerSource.read())")
        if let system = reading?.system { XCTAssertGreaterThan(system, 0) }
    }
}
