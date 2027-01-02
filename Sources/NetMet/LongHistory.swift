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
        // The mean already has the sums itself.
        mean.extremes?.links = [:]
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

    /// For a spreadsheet: a line for every minute, oldest first. `fans` and `drives` are their names in the order of the samples,
    /// `adapters` those by ID.
    func csv(fans: [String], drives: [String] = [], adapters: [String: String] = [:], locale: Locale, timeZone: TimeZone) -> String {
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
        // Only the places of the drives count here.
        let places = (0..<(samples.map(\.drives.count).max() ?? 0)).map { String($0) }
        for value in StoredValue.all(for: samples, drives: places) where samples.contains(where: { value.read($0) != nil }) {
            guard let export = value.export else { continue }
            let title = switch value.device {
            case nil: tr(export.title)
            case .core(let index): tr("Kern {}", index + 1)
            case .fan(let index): index < fans.count ? fans[index] : tr("Lüfter {}", index + 1)
            case .drive(let index): "\(tr(export.title)) \(index < drives.count ? drives[index] : tr("Laufwerk {}", index + 1))"
            case .adapter(let id): "\(tr(export.title)) \(adapters[id] ?? id)"
            }
            func add(_ name: String, _ read: @escaping (PanelSample) -> Double?) {
                columns.append((cell("\(title)\(name) (\(tr(export.unit)))"), export.factor, export.decimals, read))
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
        var lines = [([tr("Zeit")] + columns.map(\.title)).joined(separator: separator)]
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
    /// What it belongs to, if there can be several.
    var device: Device?
    /// Counts stay exact.
    var isCount = false

    enum Device { case core(Int), fan(Int), drive(Int), adapter(String) }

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
        value.export = ("Kern", "%", 100, 1)
        value.device = .core(index)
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
        value.export = ("Lüfter", "U/min", 1, 0)
        value.device = .fan(index)
        return value
    }

    private static let driveKey = "drive.temperature/"

    /// Their order can be another one after a restart, so the file has the ID.
    private static func drive(_ index: Int, id: String) -> StoredValue {
        var value = StoredValue(driveKey + encoded(id), { index < $0.drives.count ? $0.drives[index] : nil }, { sample, temperature in
            while sample.drives.count <= index { sample.drives.append(nil) }
            sample.drives[index] = temperature
        })
        value.export = ("Temperatur", "°C", 1, 1)
        value.device = .drive(index)
        return value
    }

    /// What happened on an adapter. The counts are those of the whole minute.
    private static func link(_ id: String) -> [StoredValue] {
        func level(_ key: String, _ export: (title: String, unit: String, factor: Double, decimals: Int), _ read: @escaping (LinkSample) -> Double?,
                   _ write: @escaping (inout LinkSample, Double) -> Void) -> StoredValue {
            var value = StoredValue("\(key)/\(encoded(id))", { sample in sample.links.first { $0.id == id }.flatMap(read) }, { sample, number in
                let index = sample.links.firstIndex { $0.id == id } ?? sample.links.count
                if index == sample.links.count { sample.links.append(LinkSample(id: id, change: LinkChange())) }
                write(&sample.links[index], number)
            })
            value.export = export
            value.device = .adapter(id)
            return value
        }
        func count(_ key: String, _ title: String, _ path: WritableKeyPath<LinkChange, UInt64>) -> StoredValue {
            var value = level(key, (title, "pro Minute", 1, 0), { Double($0.change[keyPath: path]) }, { $0.change[keyPath: path] = UInt64(min(max($1, 0), 1e18)) })
            value.isCount = true
            return value
        }
        return [
            count("link.packets", "Pakete", \.packets), count("link.lost", "Verlorene Pakete", \.lost), count("link.errors", "Fehler", \.errors),
            // Only Wi-Fi has these.
            level("link.signal", ("Signal", "dBm", 1, 1), \.signal) { link, decibels in
                link.signal = decibels
                link.isWireless = true
            },
            level("link.noise", ("Rauschen", "dBm", 1, 1), \.noise) { link, decibels in
                link.noise = decibels
                link.isWireless = true
            },
        ]
    }

    /// Without the signs that separate the parts of a file. Some IDs of drives have two lines.
    private static func encoded(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }

    /// `drives` are the IDs in the order of the samples.
    static func all(for samples: [PanelSample], drives: [String] = []) -> [StoredValue] {
        let reported = drives.indices.filter { index in samples.contains { index < $0.drives.count && $0.drives[index] != nil } }
        let adapters = Set(samples.flatMap { $0.links.map(\.id) }).sorted()
        let cores = samples.map(\.cores.count).max() ?? 0, fans = samples.map(\.fans.count).max() ?? 0
        return single + (0..<cores).map(core) + (0..<fans).map(fan) + reported.map { drive($0, id: drives[$0]) } + adapters.flatMap(link)
    }

    /// Nil for a key of another version of NetMet. A drive that is not in `drives` yet comes to its end.
    static func named(_ key: String, drives: inout [String]) -> StoredValue? {
        if let value = single.first(where: { $0.key == key }) { return value }
        if let slash = key.firstIndex(of: "/") {
            guard let id = key[key.index(after: slash)...].removingPercentEncoding else { return nil }
            guard key.hasPrefix(driveKey) else { return link(id).first { $0.key == key } }
            let index = drives.firstIndex(of: id) ?? drives.count
            if index == drives.count { drives.append(id) }
            return drive(index, id: id)
        }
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
