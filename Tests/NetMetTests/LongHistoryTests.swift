import NetMetCore
import XCTest
@testable import NetMet

final class LongHistoryTests: XCTestCase {
    /// 2027-01-01, 12:00 in UTC.
    private static let noon = 1_798_804_800.0
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "NetMet-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// Starts at noon.
    private func history(seconds: Int, interval: Int = 1, _ sample: (Int) -> PanelSample = { PanelSample(time: Double($0), cpu: 0.5) }) -> (LongHistory, [LongHistory.Minute]) {
        var history = LongHistory()
        let minutes = stride(from: 0, to: seconds, by: interval).compactMap { history.append(sample($0), offset: Self.noon) }
        return (history, minutes)
    }

    func testEveryMinuteOfTheClockBecomesOneSample() {
        let (history, minutes) = history(seconds: 180) { PanelSample(time: Double($0), cpu: $0 == 70 ? 1 : $0 == 80 ? 0 : 0.5, cores: [0.25, 1]) }
        XCTAssertEqual(minutes.map(\.date), [Self.noon + 29.5, Self.noon + 89.5])
        XCTAssertEqual(minutes.map(\.sample.cpu), [0.5, 0.5])
        XCTAssertEqual(minutes.map(\.sample.extremes?.cpu), [0.5...0.5, 0...1])
        XCTAssertEqual(minutes[0].sample.cores, [0.25, 1])
        XCTAssertEqual(minutes[0].sample.interval, 60)
        XCTAssertEqual(history.minutes.samples, minutes.map(\.sample))
    }

    func testTheLongRangesReachUpToNow() {
        let (history, _) = history(seconds: 8 * 86_400, interval: 10) { PanelSample(time: Double($0), interval: 10, cpu: $0 == 8 * 86_400 - 5000 ? 1 : 0.5) }
        for range in [TimeRange.day, .week] {
            let shown = history.shown(in: range)
            XCTAssertGreaterThanOrEqual(shown.ages[0], range.seconds)
            XCTAssertLessThanOrEqual(shown.samples.count, 304)
            XCTAssertEqual(shown.samples.last?.time, 8 * 86_400 - 10)
            XCTAssertFalse(shown.samples.indices.contains(where: shown.isAfterGap))
            // A single reading, although the curve only has means of means.
            XCTAssertEqual(shown.extremes.cpu, 0.5...1)
            XCTAssertLessThan(shown.samples.compactMap(\.cpu).max() ?? 1, 0.6)
        }
    }

    func testSwitchingAnAdapterKeepsFinishedMinutes() {
        var (history, _) = history(seconds: 90) { PanelSample(time: Double($0), network: Rate(download: 1, upload: 2), disk: .zero) }
        history.forgetNetwork()
        XCTAssertNotNil(history.minutes.samples[0].network)
        let last = history.finish()
        XCTAssertNil(last?.sample.network)
        XCTAssertNotNil(last?.sample.disk)
        XCTAssertNil(history.finish())
    }

    // MARK: File

    private static func full(_ time: Double) -> PanelSample {
        PanelSample(time: time, network: Rate(download: 1_250_000, upload: 12_500), disk: Rate(download: 0, upload: 5e8), cpu: 0.125, cores: [0.5, 0.25, 0], memory: 0.5, gpu: 0.75,
                    videoMemory: 0.0625, cpuTemperature: 54.5, gpuTemperature: 45, power: 8.5, fans: [1200, nil, 0],
                    links: [LinkSample(id: "en0", change: LinkChange(packets: 1_234_567, lost: 2, errors: 1), isWireless: true, signal: -55, noise: -90), LinkSample(id: "en5", change: LinkChange(packets: 9))],
                    drives: [nil, 41])
    }

    func testEverythingSurvivesARestart() {
        let file = HistoryFile(folder: folder)
        let (_, minutes) = history(seconds: 130) { Self.full(Double($0)) }
        minutes.forEach { file.append($0, drives: ["old", "S/N 1\n/IOService:x%\t"]) }
        // The new run started 1000 seconds after the old one.
        let stored = HistoryFile(folder: folder).load(offset: Self.noon + 1000, now: Self.noon + 1000)
        // Only the drive with values has a place now.
        XCTAssertEqual(stored.drives, ["S/N 1\n/IOService:x%\t"])
        XCTAssertEqual(stored.samples.map(\.drives), [[41], [41]])
        let loaded = stored.samples.map { $0.movingDrives(to: [1]) }
        XCTAssertEqual(loaded.first?.links.first?.change, LinkChange(packets: 60 * 1_234_567, lost: 120, errors: 60), "exact counts")
        XCTAssertEqual(loaded.map(\.time), [-970, -910], "whole seconds")
        for (loaded, minute) in zip(loaded, minutes) {
            var expected = minute.sample
            expected.time = loaded.time
            XCTAssertEqual(loaded, expected)
        }

        var long = LongHistory()
        _ = long.append(PanelSample(time: 0, cpu: 0.5), offset: Self.noon + 1000)
        long.insert(older: loaded)
        XCTAssertEqual(long.minutes.samples, loaded)
        // Both minutes share a point of the curve.
        XCTAssertEqual(long.shown(in: .day).samples.map(\.time), [-940, 0])
        XCTAssertEqual(long.shown(in: .day).reported, [.cpuTemperature, .gpu, .gpuTemperature, .videoMemory, .power, .driveTemperature])
        XCTAssertEqual(long.shown(in: .week).extremes.links["en0"]?.lost, 240)
        var hour = PanelHistory(range: .sixty)
        hour.append(PanelSample(time: 0, cpu: 0.5))
        hour.insert(older: loaded)
        XCTAssertEqual(hour.samples.map(\.time), [-970, -910, 0])
        XCTAssertEqual(hour.extremes.fans, [1200...1200, nil, 0...0])
        hour.forgetNetwork()
        hour.forgetDisks()
        XCTAssertEqual([hour.extremes.download, hour.extremes.traffic, hour.extremes.read, hour.extremes.cpu], [nil, nil, nil, 0.125...0.5])
    }

    func testAMinuteFitsOnALine() {
        let (_, minutes) = history(seconds: 61) { PanelSample(time: Double($0), cpu: $0 < 30 ? 0.25 : 0.75, cores: [0.5]) }
        let values = StoredValue.all(for: minutes.map(\.sample))
        XCTAssertEqual(HistoryFile.header(values),
                       "#1\ttime\tnetwork.down\tnetwork.up\tnetwork.total\tdisk.read\tdisk.write\tcpu\tcpu.temperature\tmemory\tgpu\tgpu.memory\tgpu.temperature\tpower\tcore.0")
        XCTAssertEqual(HistoryFile.line(minutes[0], values), "1798804830\t\t\t\t\t\t0.5/0.25/0.75\t\t\t\t\t\t\t0.5")
    }

    func testDamagedLinesAreSkipped() {
        var minutes: [LongHistory.Minute] = []
        var drives: [String] = []
        HistoryFile.read("""
        100\t0.1
        #1\ttime\tcpu\tunknown.value\tcore.0
        200\t0.2/0.1/0.3\t7\t0.5
        210\t0.2
        220\tnan\t\t
        230\tinf/0/1\t\t
        150\t0.9\t\t
        99999\t0.9\t\t
        x\t0.9\t\t

        #1\ttime\tcpu
        300\t0.3/0.9/0.1
        #2\ttime\tcpu
        400\t0.4
        """, now: 1000, into: &minutes, drives: &drives)
        XCTAssertEqual(minutes.map(\.date), [200, 220, 230, 300])
        XCTAssertEqual(minutes.map(\.sample.cpu), [0.2, nil, nil, 0.3])
        XCTAssertEqual(minutes.map(\.sample.extremes?.cpu), [0.1...0.3, nil, nil, nil])
        XCTAssertEqual(minutes[0].sample.cores, [0.5])
    }

    func testALineThatWasCutOffDoesNotHarmTheNextOnes() throws {
        let (_, minutes) = history(seconds: 200)
        HistoryFile(folder: folder).append(minutes[0])
        let url = folder.appending(path: "history-2027-01-01.tsv")
        try (String(contentsOf: url, encoding: .utf8) + "17988").write(to: url, atomically: true, encoding: .utf8)
        let next = HistoryFile(folder: folder)
        next.append(minutes[1])
        next.append(minutes[2])
        XCTAssertEqual(next.load(offset: 0, now: Self.noon + 300).samples.count, 3)
    }

    func testOnlyOldFilesOfNetMetGo() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = ["history-2026-12-23.tsv", "history-2026-12-24.tsv", "history-2026-12-31.tsv", "history-2020-13-41.tsv", "history-old.tsv", "notes.txt"]
        for name in names { try Data().write(to: folder.appending(path: name)) }
        history(seconds: 61).1.forEach { HistoryFile(folder: folder).append($0) }
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(Set(left), Set(names.dropFirst() + ["history-2027-01-01.tsv"]))
    }

    func testAFolderThatCannotBeWrittenDoesNoHarm() {
        let file = HistoryFile(folder: URL(fileURLWithPath: "/dev/null/NetMet"))
        history(seconds: 130).1.forEach { file.append($0) }
        XCTAssertEqual(file.load(offset: 0), HistoryFile.Stored())
    }

    // MARK: Spreadsheet

    func testTheSpreadsheetFollowsTheLanguage() {
        let (history, _) = history(seconds: 61) { PanelSample(time: Double($0), network: Rate(download: $0 == 0 ? 2_500_000 : 1_250_000, upload: 0), cores: [0.5], fans: [1200, 900]) }
        let zone = TimeZone(secondsFromGMT: 3600)!
        let german = history.csv(fans: ["=1+1;\"x\""], locale: Locale(identifier: "de_DE"), timeZone: zone).components(separatedBy: "\r\n")
        XCTAssertEqual(german[0], "\u{FEFF}Zeit;Download (Mbit/s);Download Min (Mbit/s);Download Max (Mbit/s);Upload (Mbit/s);Upload Min (Mbit/s);Upload Max (Mbit/s);Kern 1 (%);"
            + "\"'=1+1;\"\"x\"\" (U/min)\";\"'=1+1;\"\"x\"\" Min (U/min)\";\"'=1+1;\"\"x\"\" Max (U/min)\";Lüfter 2 (U/min);Lüfter 2 Min (U/min);Lüfter 2 Max (U/min)")
        XCTAssertEqual(german[1], "2027-01-01 13:00;10,167;10,000;20,000;0,000;0,000;0,000;50,0;1200;1200;1200;900;900;900")
        XCTAssertEqual(german[2], "2027-01-01 13:01;10,000;10,000;10,000;0,000;0,000;0,000;50,0;1200;1200;1200;900;900;900")
        XCTAssertEqual(german.count, 4)
        let english = history.csv(fans: [], locale: Locale(identifier: "en_US"), timeZone: zone).components(separatedBy: "\r\n")
        XCTAssertTrue(english[1].hasPrefix("2027-01-01 13:00,10.167,"))
        XCTAssertEqual(LongHistory().csv(fans: [], locale: Locale(identifier: "de_DE"), timeZone: zone), "\u{FEFF}Zeit\r\n")
    }

    func testTheSpreadsheetNamesDrivesAndAdapters() {
        var history = LongHistory()
        let link = LinkSample(id: "en0", change: LinkChange(packets: 123_456, lost: 2), isWireless: true, signal: -55.5)
        _ = history.append(PanelSample(time: 0, links: [link], drives: [40, nil, 50]), offset: Self.noon)
        let lines = history.csv(fans: [], drives: ["APPLE SSD"], adapters: ["en0": "WLAN"], locale: Locale(identifier: "de_DE"), timeZone: TimeZone(secondsFromGMT: 0)!).components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], "\u{FEFF}Zeit;Temperatur APPLE SSD (°C);Temperatur Laufwerk 3 (°C);Pakete WLAN (pro Minute);Verlorene Pakete WLAN (pro Minute);Fehler WLAN (pro Minute);Signal WLAN (dBm)")
        XCTAssertEqual(lines[1], "2027-01-01 12:00;40,0;50,0;123456;2;0;-55,5")
        Language.shown = .english
        defer { Language.shown = .german }
        let english = history.csv(fans: [], drives: ["APPLE SSD"], adapters: ["en0": "Wi-Fi"], locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!).components(separatedBy: "\r\n")
        XCTAssertEqual(english[0], "\u{FEFF}Time,Temperature APPLE SSD (°C),Temperature Drive 3 (°C),Packets Wi-Fi (per minute),Lost packets Wi-Fi (per minute),Errors Wi-Fi (per minute),Signal Wi-Fi (dBm)")
    }
}
