import Foundation
import NetMetCore

/// The last seven days as means of whole minutes. They keep the lowest and the highest single reading of every minute.
struct LongHistory {
    /// A finished minute and when it was, in seconds since 1970.
    struct Minute: Equatable {
        var sample: PanelSample
        var date: Double
    }

    private(set) var minutes = PanelHistory(range: .week)
    /// The single samples of the minute that is not over yet.
    private var current: [PanelSample] = []
    /// What turns the time of a sample into seconds since 1970. Changes when the clock of the Mac is set.
    private(set) var offset = 0.0

    private static func minute(_ time: Double, _ offset: Double) -> Double { ((time + offset) / 60).rounded(.down) }

    private static func mean(_ samples: [PanelSample]) -> PanelSample {
        var mean = PanelSample(meanOf: samples, interval: 60)
        mean.extremes = PanelExtremes(of: samples)
        return mean
    }

    /// Returns the minute before if this sample starts a new one.
    mutating func append(_ sample: PanelSample, offset: Double) -> Minute? {
        let isNew = current.last.map { Self.minute($0.time, self.offset) != Self.minute(sample.time, offset) } ?? false
        let finished = isNew ? finish() : nil
        self.offset = offset
        current.append(sample)
        return finished
    }

    /// Ends the current minute early, for example because NetMet quits.
    mutating func finish() -> Minute? {
        guard !current.isEmpty else { return nil }
        let mean = Self.mean(current)
        current = []
        minutes.append(mean)
        return Minute(sample: mean, date: mean.time + offset)
    }

    /// The finished minutes and what there is of the current one.
    private var all: PanelHistory {
        var all = minutes
        if current.count > 1 { all.append(Self.mean(current.dropLast())) }
        if let newest = current.last { all.append(newest) }
        return all
    }

    func shown(in range: TimeRange) -> PanelHistory { all.shown(in: range) }

    /// What an earlier run of NetMet has stored, oldest first.
    mutating func insert(older: [PanelSample]) {
        if minutes.samples.isEmpty {
            // Without a newer one, all of them fit.
            older.filter { $0.time < current.first?.time ?? .infinity }.forEach { minutes.append($0) }
        } else {
            minutes.insert(older: older)
        }
    }

    /// Only the current minute. The finished ones were measured with the adapters of that time.
    mutating func forgetNetwork() {
        for index in current.indices { current[index].network = nil }
    }

    mutating func forgetDisks() {
        for index in current.indices { current[index].disk = nil }
    }

    /// For a spreadsheet: a line for every minute, oldest first. `fans` are their names.
    func csv(fans: [String], locale: Locale, timeZone: TimeZone) -> String {
        let samples = all.samples
        let decimal = locale.decimalSeparator ?? "."
        // Spreadsheets expect a semicolon where the comma belongs to the numbers.
        let separator = decimal == "," ? ";" : ","
        /// Quotes what would break the columns. A name that starts like a formula must not become one.
        func cell(_ text: String) -> String {
            let text = text.first.map { "=+-@\t\r".contains($0) } == true ? "'" + text : text
            guard text.contains(where: { $0 == "\"" || $0.isNewline || separator.contains($0) }) else { return text }
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var columns: [(title: String, factor: Double, decimals: Int, value: (PanelSample) -> Double?)] = []
        for value in StoredValue.all(for: samples) where samples.contains(where: { value.read($0) != nil }) {
            guard let export = value.export else { continue }
            let title = value.fan.flatMap { $0 < fans.count ? fans[$0] : nil } ?? export.title
            func add(_ name: String, _ read: @escaping (PanelSample) -> Double?) {
                columns.append((cell("\(title)\(name) (\(export.unit))"), export.factor, export.decimals, read))
            }
            add("", value.read)
            guard let extremes = value.readExtremes else { continue }
            add(" Min") { sample in sample.extremes.map { extremes($0)?.lowerBound } ?? value.read(sample) }
            add(" Max") { sample in sample.extremes.map { extremes($0)?.upperBound } ?? value.read(sample) }
        }
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.timeZone = timeZone
        dates.dateFormat = "yyyy-MM-dd HH:mm"
        var lines = [(["Zeit"] + columns.map(\.title)).joined(separator: separator)]
        for sample in samples {
            let numbers = columns.map { column -> String in
                guard let value = column.value(sample), value.isFinite else { return "" }
                return String(format: "%.\(column.decimals)f", value * column.factor).replacingOccurrences(of: ".", with: decimal)
            }
            lines.append(([dates.string(from: Date(timeIntervalSince1970: sample.time + offset))] + numbers).joined(separator: separator))
        }
        // Without the mark at the start, Excel would not read the umlauts.
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}

/// One value of a sample with its name in the file. A new value of `PanelSample` only needs a new entry here to be stored and exported.
struct StoredValue {
    /// Must never change, or older files lose the value.
    var key: String
    var read: (PanelSample) -> Double?
    var write: (inout PanelSample, Double) -> Void
    var readExtremes: ((PanelExtremes) -> PanelExtremes.Extremes?)?
    var writeExtremes: (inout PanelExtremes, PanelExtremes.Extremes) -> Void = { _, _ in }
    /// How a spreadsheet gets it. Nil leaves it out.
    var export: (title: String, unit: String, factor: Double, decimals: Int)?
    /// The number of the fan, if it is one.
    var fan: Int?

    private init(_ key: String, _ read: @escaping (PanelSample) -> Double?, _ write: @escaping (inout PanelSample, Double) -> Void) {
        self.key = key
        self.read = read
        self.write = write
    }

    private init(_ key: String, _ value: WritableKeyPath<PanelSample, Double?>, _ extremes: WritableKeyPath<PanelExtremes, PanelExtremes.Extremes?>,
                 _ export: (title: String, unit: String, factor: Double, decimals: Int)?) {
        self.init(key, { $0[keyPath: value] }, { $0[keyPath: value] = $1 })
        readExtremes = { $0[keyPath: extremes] }
        writeExtremes = { $0[keyPath: extremes] = $1 }
        self.export = export
    }

    private static let single = [
        StoredValue("network.down", \.download, \.download, ("Download", "Mbit/s", 8e-6, 3)),
        StoredValue("network.up", \.upload, \.upload, ("Upload", "Mbit/s", 8e-6, 3)),
        // Only for its extremes.
        StoredValue("network.total", \.traffic, \.traffic, nil),
        StoredValue("disk.read", \.read, \.read, ("Festplatte liest", "MB/s", 1e-6, 3)),
        StoredValue("disk.write", \.written, \.written, ("Festplatte schreibt", "MB/s", 1e-6, 3)),
        StoredValue("cpu", \.cpu, \.cpu, ("CPU", "%", 100, 1)),
        StoredValue("cpu.temperature", \.cpuTemperature, \.cpuTemperature, ("CPU-Temperatur", "°C", 1, 1)),
        StoredValue("memory", \.memory, \.memory, ("RAM", "%", 100, 1)),
        StoredValue("gpu", \.gpu, \.gpu, ("GPU", "%", 100, 1)),
        StoredValue("gpu.memory", \.videoMemory, \.videoMemory, ("VRAM", "%", 100, 1)),
        StoredValue("gpu.temperature", \.gpuTemperature, \.gpuTemperature, ("GPU-Temperatur", "°C", 1, 1)),
        StoredValue("power", \.power, \.power, ("Strom", "W", 1, 1)),
    ]

    private static func core(_ index: Int) -> StoredValue {
        var value = StoredValue("core.\(index)", { index < $0.cores.count ? Double($0.cores[index]) : nil }, { sample, load in
            // They are in order, so a missing one leaves no gap.
            if index == sample.cores.count { sample.cores.append(Float(load)) }
        })
        value.export = ("Kern \(index + 1)", "%", 100, 1)
        return value
    }

    private static func fan(_ index: Int) -> StoredValue {
        var value = StoredValue("fan.\(index)", { index < $0.fans.count ? $0.fans[index] : nil }, { sample, speed in
            while sample.fans.count <= index { sample.fans.append(nil) }
            sample.fans[index] = speed
        })
        value.readExtremes = { index < $0.fans.count ? $0.fans[index] : nil }
        value.writeExtremes = { extremes, speeds in
            while extremes.fans.count <= index { extremes.fans.append(nil) }
            extremes.fans[index] = speeds
        }
        value.export = ("Lüfter \(index + 1)", "U/min", 1, 0)
        value.fan = index
        return value
    }

    static func all(for samples: [PanelSample]) -> [StoredValue] {
        let cores = samples.map(\.cores.count).max() ?? 0, fans = samples.map(\.fans.count).max() ?? 0
        return single + (0..<cores).map(core) + (0..<fans).map(fan)
    }

    /// Nil for a key of another version of NetMet.
    static func named(_ key: String) -> StoredValue? {
        if let value = single.first(where: { $0.key == key }) { return value }
        let parts = key.split(separator: ".")
        guard parts.count == 2, let index = Int(parts[1]), (0..<1024).contains(index) else { return nil }
        switch parts[0] {
        case "core": return core(index)
        case "fan": return fan(index)
        default: return nil
        }
    }
}

/// Both directions of a rate as single values.
private extension PanelSample {
    private static func rate(_ rate: Rate?, download: Double? = nil, upload: Double? = nil) -> Rate {
        Rate(download: download ?? rate?.download ?? 0, upload: upload ?? rate?.upload ?? 0)
    }

    var download: Double? {
        get { network?.download }
        set { network = Self.rate(network, download: newValue) }
    }
    var upload: Double? {
        get { network?.upload }
        set { network = Self.rate(network, upload: newValue) }
    }
    var traffic: Double? {
        get { network?.total }
        set {}
    }
    var read: Double? {
        get { disk?.download }
        set { disk = Self.rate(disk, download: newValue) }
    }
    var written: Double? {
        get { disk?.upload }
        set { disk = Self.rate(disk, upload: newValue) }
    }
}
