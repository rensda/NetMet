import Foundation

/// Keeps the finished minutes in text files, one for each day in UTC. New lines only get added at the end, so a crash can damage
/// no more than the last one. A line with the names of the values comes first, and again whenever they change.
final class HistoryFile: @unchecked Sendable {
    static let standardFolder = URL.applicationSupportDirectory.appending(path: "NetMet/History", directoryHint: .isDirectory)
    /// In days. One more than the charts need, because a day rarely starts right now.
    static let kept = 8
    /// A day has less than 2 MB. Whatever is that large is not from NetMet.
    private static let maximumSize = 50_000_000
    private static let mark = "#1"

    private let folder: URL
    /// Where the last line went, and the names that are valid there. Only `append` uses them, always on the main thread.
    private var name = ""
    private var header = ""

    init(folder: URL) { self.folder = folder }

    private static func day(_ date: Double) -> Int { Int((date / 86_400).rounded(.down)) }

    private static let days: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    static func name(date: Double) -> String { "history-\(days.string(from: Date(timeIntervalSince1970: date))).tsv" }

    /// The day of a file, counted from 1970. Nil if the file is not from NetMet.
    static func day(ofFile name: String) -> Int? {
        guard name.hasPrefix("history-"), name.hasSuffix(".tsv"), name.count == 22 else { return nil }
        return days.date(from: String(name.dropFirst(8).dropLast(4))).map { day($0.timeIntervalSince1970) }
    }

    /// All files of NetMet, oldest first.
    private func files() -> [(url: URL, day: Int)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])) ?? []
        return urls.compactMap { url in Self.day(ofFile: url.lastPathComponent).map { (url, $0) } }.sorted { $0.day < $1.day }
    }

    // MARK: Write

    static func header(_ values: [StoredValue]) -> String { ([mark, "time"] + values.map(\.key)).joined(separator: "\t") }

    static func line(_ minute: LongHistory.Minute, _ values: [StoredValue]) -> String {
        func number(_ value: Double) -> String { String(format: "%.5g", value) }
        let cells = values.map { value -> String in
            guard let mean = value.read(minute.sample), mean.isFinite else { return "" }
            if value.isCount { return String(format: "%.0f", mean) }
            guard let extremes = minute.sample.extremes.flatMap({ value.readExtremes?($0) }) else { return number(mean) }
            return [mean, extremes.lowerBound, extremes.upperBound].map(number).joined(separator: "/")
        }
        return ([String(Int(minute.date.rounded()))] + cells).joined(separator: "\t")
    }

    /// Without a file, for example because the disk is full, NetMet only loses the minute after a restart.
    /// `drives` are the IDs in the order of the sample.
    func append(_ minute: LongHistory.Minute, drives: [String] = []) {
        let values = StoredValue.all(for: [minute.sample], drives: drives)
        let name = Self.name(date: minute.date), header = Self.header(values)
        var text = Self.line(minute, values) + "\n"
        // The empty line ends one that was cut off.
        if name != self.name || header != self.header { text = "\n\(header)\n\(text)" }
        do {
            if name != self.name {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                removeOldFiles(now: minute.date)
            }
            let url = folder.appending(path: name)
            if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url, options: .withoutOverwriting) }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: Data(text.utf8))
            (self.name, self.header) = (name, header)
        } catch {
            // The next line starts with the names again.
            self.name = ""
        }
    }

    private func removeOldFiles(now: Double) {
        for file in files() where file.day < Self.day(now) - Self.kept { try? FileManager.default.removeItem(at: file.url) }
    }

    // MARK: Read

    /// The samples, and the IDs of their drives.
    struct Stored: Equatable {
        var samples: [PanelSample] = []
        var drives: [String] = []
    }

    /// Everything up to now, oldest first. `offset` turns the time of a sample into seconds since 1970.
    func load(offset: Double, now: Double = Date().timeIntervalSince1970) -> Stored {
        var minutes: [LongHistory.Minute] = []
        var drives: [String] = []
        for file in files() where file.day >= Self.day(now) - Self.kept {
            guard let values = try? file.url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
                  values.fileSize ?? .max <= Self.maximumSize, let data = try? Data(contentsOf: file.url) else { continue }
            Self.read(String(decoding: data, as: UTF8.self), now: now, into: &minutes, drives: &drives)
        }
        let samples = minutes.map { minute in
            var sample = minute.sample
            sample.time = minute.date - offset
            return sample
        }
        return Stored(samples: samples, drives: drives)
    }

    /// Skips every line that makes no sense. After the clock was set back, some are older than those before.
    static func read(_ text: String, now: Double, into minutes: inout [LongHistory.Minute], drives: inout [String]) {
        var values: [StoredValue?] = []
        // The bytes are much faster to search than the characters.
        for line in text.utf8.split(separator: UInt8(ascii: "\n")) {
            let cells = line.split(separator: UInt8(ascii: "\t"), omittingEmptySubsequences: false)
            if line.first == UInt8(ascii: "#") {
                values = Substring(cells[0]) == mark ? cells.dropFirst(2).map { StoredValue.named(String(Substring($0)), drives: &drives) } : []
                continue
            }
            guard !values.isEmpty, cells.count == values.count + 1, let date = Double(Substring(cells[0])), date.isFinite, date <= now,
                  date > minutes.last?.date ?? 0 else { continue }
            var sample = PanelSample(time: date, interval: 60)
            var extremes = PanelExtremes()
            for (value, cell) in zip(values, cells.dropFirst()) {
                guard let value, !cell.isEmpty else { continue }
                let numbers = cell.split(separator: UInt8(ascii: "/")).map { Double(Substring($0)) ?? .nan }
                guard numbers.allSatisfy(\.isFinite), let mean = numbers.first else { continue }
                value.write(&sample, mean)
                if numbers.count == 3, numbers[1] <= numbers[2] { value.writeExtremes(&extremes, numbers[1]...numbers[2]) }
            }
            sample.extremes = extremes
            minutes.append(LongHistory.Minute(sample: sample, date: date))
        }
    }
}
