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

    func testDiskRatesAreInBytes() {
        let cases: [(Double, String)] = [
            (0, "0 kB/s"), (340_000, "340 kB/s"), (999_499, "999 kB/s"), (999_500, "1.0 MB/s"),
            (12_340_000, "12.3 MB/s"), (99_960_000, "100 MB/s"), (999_500_000, "1.0 GB/s"), (1_240_000_000, "1.2 GB/s"),
        ]
        for (bytes, expected) in cases {
            XCTAssertEqual(RateFormatter.string(bytes, peak: 0, unit: .bytes, locale: locale), expected)
        }
        XCTAssertEqual(RateFormatter.string(340_000, peak: 5_000_000, unit: .bytes, locale: locale), "0.3 MB/s")
        // The same peak needs a larger unit in bits than in bytes.
        XCTAssertEqual(RateFormatter.string(340_000, peak: 340_000, unit: .bits, locale: locale), "2.7 Mbit/s")
    }

    func testFixedUnitsIgnoreTheTraffic() {
        // Input in bytes per second.
        let cases: [(BandwidthUnit, Double, String)] = [
            (.kilobits, 0, "0 kbit/s"), (.kilobits, 125_000_000, "1000000 kbit/s"), (.kilobytes, 12_340_000, "12340 kB/s"),
            (.megabits, 4_250, "0.03 Mbit/s"), (.megabits, 1_249_000, "9.99 Mbit/s"), (.megabits, 1_249_500, "10.0 Mbit/s"),
            (.megabits, 12_495_000, "100 Mbit/s"), (.megabits, 312_500_000, "2500 Mbit/s"),
            (.megabytes, 0, "0.00 MB/s"), (.megabytes, 1_540_000, "1.54 MB/s"), (.megabytes, 12_340_000, "12.3 MB/s"),
            (.gigabits, 12_500_000, "0.10 Gbit/s"), (.gigabytes, 1_240_000_000, "1.24 GB/s"),
        ]
        for (unit, bytes, expected) in cases {
            for peak in [0, 5e9] {
                XCTAssertEqual(RateFormatter.string(bytes, peak: peak, unit: unit.unit, step: unit.step, locale: locale), expected)
            }
            XCTAssertEqual(unit.symbols.count, 1)
        }
        XCTAssertEqual(BandwidthUnit.automatic.symbols, ["kbit/s", "Mbit/s", "Gbit/s"])
        XCTAssertEqual(BandwidthUnit.automaticBytes.symbols, ["kB/s", "MB/s", "GB/s"])
    }

    func testUsesLocaleDecimalSeparator() {
        XCTAssertEqual(RateFormatter.string(1_500_000 / 8, peak: 0, locale: Locale(identifier: "de_DE")), "1,5 Mbit/s")
        for identifier in ["de_DE", "de_CH", "en_US"] {
            XCTAssertEqual(RateFormatter.string(31_250_000, peak: 0, step: 0, locale: Locale(identifier: identifier)), "250000 kbit/s")
        }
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

    func testLoadHistorySkipsMissingValuesAndKeepsTheNewest() {
        var history = LoadHistory()
        for value in [nil, 0.25, nil, 1.5] as [Double?] { history.append(value) }
        XCTAssertEqual(history.values, [0.25, 1])
        for _ in 0..<RateHistory.capacity { history.append(0.5) }
        XCTAssertEqual(history.values, Array(repeating: 0.5, count: RateHistory.capacity))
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
        let start = Date()
        while Date().timeIntervalSince(start) < 120 {
            let before = NetworkCounters.read().values.reduce(0) { $0 + $1.received }
            let (data, _) = try await URLSession(configuration: .ephemeral).data(from: source)
            let after = NetworkCounters.read().values.reduce(0) { $0 + $1.received }
            let counted = after - before
            print("downloaded \(data.count) bytes, counted \(counted)")
            XCTAssertGreaterThan(data.count, 1_000_000)
            XCTAssertGreaterThanOrEqual(counted, UInt64(data.count))
            // macOS may load something meanwhile, so a count that is too high only means something if it stays too high.
            if counted < UInt64(data.count) * 2 { return }
        }
        XCTFail("The counters see more than was downloaded, every time")
    }
}

final class SelectionTests: XCTestCase {
    func testUncheckedAdapterIsLeftOutAndRemembered() throws {
        let suite = "NetMetTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(Selection(key: "adapters", defaults: defaults).includes("en0"))
        Selection(key: "adapters", defaults: defaults).toggle("en0")
        XCTAssertFalse(Selection(key: "adapters", defaults: defaults).includes("en0"))
        XCTAssertTrue(Selection(key: "adapters", defaults: defaults).includes("en5"))
        XCTAssertTrue(Selection(key: "disks", defaults: defaults).includes("en0"))
        Selection(key: "adapters", defaults: defaults).toggle("en0")
        XCTAssertTrue(Selection(key: "adapters", defaults: defaults).includes("en0"))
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

    func testEveryCoreHasItsOwnShare() {
        var meter = CoreMeter()
        XCTAssertEqual(meter.update([.init(busy: 0, idle: 0), .init(busy: 50, idle: 50)]), [])
        XCTAssertEqual(meter.update([.init(busy: 25, idle: 75), .init(busy: 150, idle: 50)]), [0.25, 1])
        XCTAssertEqual(meter.update([.init(busy: 50, idle: 100)]), [], "Another number of cores starts anew")
        XCTAssertEqual(meter.update([.init(busy: 60, idle: 110)]), [0.5])
        XCTAssertEqual(meter.update([.init(busy: 0, idle: 0), .init(busy: 5, idle: 5)]), [])
        XCTAssertEqual(meter.update([.init(busy: 10, idle: 0), .init(busy: 5, idle: 5)]), [1, 0], "A core without new ticks keeps its place")
        XCTAssertEqual(meter.update([]), [])
    }

    func testLiveValuesArePlausible() throws {
        var meter = CPUMeter()
        _ = meter.update()
        var coreMeter = CoreMeter()
        _ = coreMeter.update()
        Thread.sleep(forTimeInterval: 0.5)
        let cpu = try XCTUnwrap(meter.update())
        XCTAssertTrue((0...1).contains(cpu))
        let cores = coreMeter.update()
        XCTAssertEqual(cores.count, ProcessInfo.processInfo.processorCount)
        XCTAssertTrue(cores.allSatisfy { (0...1).contains($0) }, "\(cores)")
        // Both readings are not from exactly the same moment.
        XCTAssertEqual(Double(cores.reduce(0, +)) / Double(cores.count), cpu, accuracy: 0.15)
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

final class GigabyteFormatterTests: XCTestCase {
    func testRounding() {
        let locale = Locale(identifier: "de_DE")
        for (megabytes, expected) in [(0, "0,0 GB"), (512, "0,5 GB"), (3_482, "3,4 GB"), (102_348, "99,9 GB"), (102_349, "100 GB"), (131_072, "128 GB")] as [(UInt64, String)] {
            XCTAssertEqual(GigabyteFormatter.string(megabytes << 20, locale: locale), expected)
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

    func testOnlyDischargingCountsWhileMacOSDoesNotCharge() {
        var source = plugged
        source.isCharging = false
        let cases: [(Double, Double)] = [(1, 0), (12, 0), (-0.9, 0), (-1, -1)]
        for (surplus, battery) in cases {
            XCTAssertEqual(PowerReading(source: source, system: 8, input: 8 + surplus, surplus: [surplus]).battery, battery, "\(surplus)")
        }
        XCTAssertEqual(PowerReading(source: plugged, system: 8, input: 8.7, surplus: [0.5]).battery, 0.5)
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

final class BatteryReadingTests: XCTestCase {
    private func wear(_ report: String) -> BatteryWear { BatteryWear(report: Data(report.utf8)) }

    func testFindsCapacityAndCyclesInTheSystemReport() {
        let report = """
        {"SPPowerDataType": [
          {"_name": "spbattery_information", "sppower_battery_charge_info": {"sppower_battery_state_of_charge": 80},
           "sppower_battery_health_info": {"sppower_battery_cycle_count": 212, "sppower_battery_health": "Good", "sppower_battery_health_maximum_capacity": "92%"}},
          {"_name": "sppower_information", "AC Power": {"System Sleep Timer": 1}}
        ]}
        """
        XCTAssertEqual(wear(report), BatteryWear(capacity: 0.92, cycles: 212))
        XCTAssertEqual(wear(report.replacingOccurrences(of: "92%", with: "92 %")).capacity, 0.92)
    }

    func testAReportWithoutABatterySaysNothing() {
        for report in ["", "[]", #"{"SPPowerDataType": [{"_name": "sppower_information"}]}"#, #"{"sppower_battery_health_maximum_capacity": "?"}"#] {
            XCTAssertEqual(wear(report), BatteryWear(), report)
        }
    }

    func testTheTimeDependsOnTheCable() {
        var source = PowerSource(hasBattery: true, minutesLeft: 222)
        XCTAssertEqual(source.time, .left(222))
        source = PowerSource(hasBattery: true, isConnected: true, isCharging: true, minutesUntilFull: 65)
        XCTAssertEqual(source.time, .untilFull(65))
        source.isCharging = false
        XCTAssertNil(source.time)
    }

    /// A virtual machine has no battery, but the report itself has to work there, too.
    func testTheSystemReportCanBeRead() throws {
        let report = try XCTUnwrap(BatteryWearReader.report())
        print("battery of this Mac: \(BatteryWear(report: report)) from \(String(decoding: report, as: UTF8.self))")
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: report) as? [String: Any])
    }
}

final class TemperatureFormatterTests: XCTestCase {
    func testRoundsToWholeDegreesInBothUnits() {
        let cases: [(Double, String, String)] = [
            (52.2, "52 °C", "126 °F"), (99.5, "100 °C", "211 °F"), (100, "100 °C", "212 °F"),
            (0, "0 °C", "32 °F"), (-0.4, "0 °C", "31 °F"), (-17.9, "-18 °C", "0 °F"),
        ]
        for (degrees, celsius, fahrenheit) in cases {
            XCTAssertEqual(TemperatureFormatter.string(degrees, unit: .celsius), celsius)
            XCTAssertEqual(TemperatureFormatter.string(degrees, unit: .fahrenheit), fahrenheit)
        }
    }
}

final class TemperatureReaderTests: XCTestCase {
    func testAveragesOnlyPlausibleValues() {
        let temperatures = Temperatures(cpuSensors: [50, 60, 0, 3.5, 10, 151], gpuSensors: [150, 50])
        XCTAssertEqual(temperatures, Temperatures(cpu: 55, gpu: 100))
        XCTAssertEqual(Temperatures(cpuSensors: [], gpuSensors: [2]), Temperatures())
    }

    func testKnowsWhichKeysBelongToWhat() {
        let names = ["Tp01", "Te05", "Ts0S", "Ts0P", "Tg0f", "TB0T", "TW0P", "PSTR", "#KEY"]
        XCTAssertEqual(names.filter(TemperatureReader.isCPUKey), ["Tp01", "Te05", "Ts0S"])
        XCTAssertEqual(names.filter(TemperatureReader.isGPUKey), ["Tg0f"])
    }

    func testReadingNeverFailsBadly() {
        let reader = TemperatureReader()
        var first = Temperatures()
        var second = Temperatures()
        let clock = ContinuousClock()
        let search = clock.measure { first = reader.read() }
        let refresh = clock.measure { second = reader.read() }
        print("temperatures on this Mac: \(first) in \(search), then \(second) in \(refresh)")
        print("temperature keys on this Mac: \(reader.keys)")
        for value in [first.cpu, first.gpu, second.cpu, second.gpu].compactMap({ $0 }) {
            XCTAssertTrue((10...150).contains(value), "\(value)")
        }
    }
}

final class GPUReaderTests: XCTestCase {
    func testReadsTheDriverStatistics() {
        let statistics: [String: Any] = ["Device Utilization %": 34, "In use system memory": 3_000, "Alloc system memory": 9_000]
        XCTAssertEqual(GPUReading(statistics: statistics, physicalMemory: 12_000),
                       GPUReading(load: 0.34, memory: MemoryUsage(used: 3_000, total: 12_000)))
    }

    func testMissingAndImpossibleValuesAreLeftOut() {
        XCTAssertNil(GPUReading(statistics: ["recoveryCount": 0], physicalMemory: 12_000))
        XCTAssertNil(GPUReading(statistics: ["In use system memory": -1], physicalMemory: 12_000))
        XCTAssertEqual(GPUReading(statistics: ["Device Utilization %": 101], physicalMemory: 12_000), GPUReading(load: 1))
    }

    func testReadingNeverFailsBadly() {
        let reading = GPUReader().read()
        print("GPU on this Mac: \(String(describing: reading))")
        if let load = reading?.load { XCTAssertTrue((0...1).contains(load)) }
        if let memory = reading?.memory { XCTAssertEqual(memory.total, ProcessInfo.processInfo.physicalMemory) }
    }
}

final class DiskSelectionTests: XCTestCase {
    private let suite = "NetMetTests-\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private lazy var selection = DiskSelection(key: "disks", defaults: defaults)
    private let a = PhysicalDisks.key(serial: "S", path: "a")
    private let b = PhysicalDisks.key(serial: "S", path: "b")
    private let c = PhysicalDisks.key(serial: "S", path: "c")
    private let other = PhysicalDisks.key(serial: "T", path: "a")

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testAnUncheckedDiskStaysSoWhenASecondOneWithItsSerialNumberComesAndGoes() {
        selection.toggle(a, among: [a])
        XCTAssertEqual(selection.hidden(among: [a, b]), [a])
        XCTAssertEqual(selection.hidden(among: [a]), [a])
        XCTAssertEqual(selection.hidden(among: [c]), [c], "at another port")
        XCTAssertEqual(selection.hidden(among: [other]), [], "another disk at the same port")
    }

    func testADiskThatIsUncheckedNextToItsTwinStaysSoAlone() {
        selection.toggle(a, among: [a, b])
        XCTAssertEqual(selection.hidden(among: [a, b]), [a])
        XCTAssertEqual(selection.hidden(among: [a]), [a])
        XCTAssertEqual(selection.hidden(among: [b]), [])
        selection.toggle(b, among: [b])
        XCTAssertEqual(selection.hidden(among: [a, b]), [a, b])
    }

    func testCheckingADiskAgainForgetsIt() {
        selection.toggle(a, among: [a])
        selection.toggle(c, among: [c])
        XCTAssertEqual(selection.hidden(among: [a]), [])
        XCTAssertEqual(selection.hidden(among: [c]), [])
        XCTAssertEqual(selection.hidden(among: [a, b]), [])

        selection.toggle(a, among: [a])
        selection.toggle(a, among: [a, b])
        XCTAssertEqual(selection.hidden(among: [b]), [])
        XCTAssertEqual(selection.hidden(among: [a, b]), [])
    }

    func testChoicesOfOlderVersionsStayValid() {
        defaults.set(["S"], forKey: "disks")
        XCTAssertEqual(selection.hidden(among: [a, other]), [a])
        // Which one was meant is not known.
        XCTAssertEqual(selection.hidden(among: [a, b]), [a, b])
        selection.toggle(b, among: [a, b])
        XCTAssertEqual(selection.hidden(among: [a, b]), [a])

        defaults.set(["a", "d"], forKey: "disks")
        XCTAssertEqual(selection.hidden(among: [a, b, "d", "e"]), [a, "d"])
        selection.toggle(a, among: [a, b, "d"])
        selection.toggle("d", among: [a, b, "d"])
        XCTAssertEqual(selection.hidden(among: [a, b, "d", "e"]), [])
    }
}

final class DriveHealthTests: XCTestCase {
    /// The beginning of what a Kingston KC3000 answers.
    private var kingston: [UInt8] {
        var page = [UInt8](repeating: 0, count: 512)
        page.replaceSubrange(0..<6, with: [0x00, 0x43, 0x01, 0x64, 0x0A, 0x04])
        page.replaceSubrange(48..<52, with: [0x88, 0x32, 0x96, 0x06])
        return page
    }

    func testReadsTheHealthLog() {
        XCTAssertEqual(DriveHealth(id: "a", page: kingston), DriveHealth(id: "a", temperature: 50, wear: 0.04, written: 110_506_632 * 512_000))
        func warning(_ bits: UInt8) -> String? {
            var page = kingston
            page[0] = bits
            return DriveHealth(id: "a", page: page).warning
        }
        XCTAssertEqual([0b10, 0b1, 0b1101].map(warning), [nil, "Reserve fast verbraucht", "nur noch lesbar"])
        var unknown = kingston
        unknown.replaceSubrange(1..<3, with: [0, 0])
        XCTAssertNil(DriveHealth(id: "a", page: unknown).temperature)
        XCTAssertFalse(DriveHealth(id: "a", page: [UInt8](repeating: 0, count: 512)).hasValues)
        XCTAssertFalse(DriveHealth(id: "a", page: []).hasValues)
    }

    func testDrivesKeepTheirPlace() {
        let reader = DriveHealthReader()
        XCTAssertEqual(reader.list(["b": kingston, "c": []]).map(\.id), ["b", "c"])
        let later = reader.list(["a": kingston, "c": []])
        XCTAssertEqual(later.map(\.id), ["b", "c", "a"])
        XCTAssertEqual(later.map(\.hasValues), [false, false, true])
        // The stored history of an earlier run can have another order, and drives that are gone.
        XCTAssertEqual(reader.places(of: ["a", "x", "b"]), [2, 3, 0])
        XCTAssertEqual(reader.list(["a": kingston]).map(\.id), ["b", "c", "a", "x"])
    }

    func testWhatADriveHasWritten() {
        let sizes: [(gigabytes: Double, text: String)] = [(0, "0 GB"), (812.4, "812 GB"), (999.6, "1.0 TB"), (56_579.4, "56.6 TB"), (99_949, "99.9 TB"), (1_250_000, "1250 TB")]
        for (gigabytes, text) in sizes {
            XCTAssertEqual(TerabyteFormatter.string(UInt64(gigabytes * 1e9), locale: Locale(identifier: "en_US")), text)
        }
    }

    /// Only prints the result: the disk of a virtual machine reports nothing.
    func testEveryDriveCanBeAsked() {
        let start = Date()
        let drives = DriveHealthReader().read()
        // Without the IDs, which contain serial numbers.
        print("drives: \(drives.map { "\($0.temperature ?? .nan) °C, \($0.wear ?? .nan), \($0.written ?? 0), \($0.warning ?? "-")" }), read in \(Date().timeIntervalSince(start)) s")
        XCTAssertEqual(Set(drives.map(\.id)), Set(DiskCounters.read().keys))
    }
}

final class DiskTests: XCTestCase {
    func testDiskImagesAreNoPhysicalDisks() {
        let image = ["Physical Interconnect": "Virtual Interface", "Physical Interconnect Location": "File"]
        XCTAssertFalse(PhysicalDisks.isPhysical(connection: image, device: [:]))
        XCTAssertFalse(PhysicalDisks.isPhysical(connection: [:], device: ["Product Name": "Disk Image"]))
        XCTAssertTrue(PhysicalDisks.isPhysical(connection: ["Physical Interconnect": "Apple Fabric"], device: ["Product Name": "APPLE SSD AP0512Z"]))
        XCTAssertTrue(PhysicalDisks.isPhysical(connection: [:], device: [:]))
    }

    func testKeysHoldTheSerialNumberAndThePlace() {
        let key = PhysicalDisks.key(serial: "DOCK", path: "IOService:/a")
        XCTAssertEqual(PhysicalDisks.serial(ofKey: key), "DOCK")
        XCTAssertEqual(PhysicalDisks.path(ofKey: key), "IOService:/a")
        XCTAssertNil(PhysicalDisks.serial(ofKey: PhysicalDisks.key(serial: nil, path: "IOService:/a")))
        XCTAssertEqual(PhysicalDisks.path(ofKey: "IOService:/a"), "IOService:/a")
    }

    func testTitlesNameTheVolumes() {
        let device = ["Vendor Name": "Samsung ", "Product Name": "PSSD T7         "]
        XCTAssertEqual(DiskNames.name(device: device, volumes: ["Backup", "Fotos"], part: "disk4").title, "Samsung PSSD T7 (Backup, Fotos)")
        XCTAssertEqual(DiskNames.name(device: ["Product Name": "APPLE SSD AP0512Z"], volumes: [], part: "disk0").title, "APPLE SSD AP0512Z (disk0)")
        XCTAssertEqual(DiskNames.name(device: ["Vendor Name": ""], volumes: [], part: nil).title, "Festplatte")
    }

    func testEveryDiskHasANameAndTheSystemVolumeIsOnOneOfThem() {
        let start = Date()
        let names = DiskNames.read()
        print("disks: \(names), read in \(Date().timeIntervalSince(start)) s")
        XCTAssertEqual(names.keys.sorted(), DiskCounters.read().keys.sorted())
        let system = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName
        XCTAssertEqual(names.values.filter { $0.places.contains(system ?? "?") }.count, 1)
    }

    /// Only prints the result: in a virtual machine there may be no disk that counts.
    func testCountersSeeARealWrite() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("NetMetTests-\(UUID().uuidString)")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        // Past the file cache and onto the disk.
        XCTAssertNotEqual(fcntl(handle.fileDescriptor, F_NOCACHE, 1), -1)
        let data = Data(repeating: 0xa5, count: 20_000_000)

        let before = DiskCounters.read()
        try handle.write(contentsOf: data)
        try handle.synchronize()
        let after = DiskCounters.read()

        var meter = RateMeter()
        _ = meter.update(counters: before, time: 0)
        let counted = meter.update(counters: after, time: 1)
        print("wrote \(data.count) bytes, counted \(counted.upload) written and \(counted.download) read on \(after.count) disks: \(after)")
        for (id, counters) in after {
            guard let earlier = before[id] else { continue }
            XCTAssertGreaterThanOrEqual(counters.received, earlier.received)
            XCTAssertGreaterThanOrEqual(counters.sent, earlier.sent)
        }
    }
}
