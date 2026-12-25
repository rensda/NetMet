public struct Rate: Equatable {
    /// Bytes per second.
    public var download: Double
    public var upload: Double

    public init(download: Double, upload: Double) {
        self.download = download
        self.upload = upload
    }

    public var total: Double { download + upload }

    public static let zero = Rate(download: 0, upload: 0)
}

/// Turns successive counter readings into a rate.
public struct RateMeter {
    private var previous: (counters: [String: ByteCounters], time: Double)?

    public init() {}

    /// `time` is in seconds and must come from a clock that never runs backwards.
    /// Only the interfaces that `isIncluded` accepts add to the rate. The others are
    /// remembered too, so that they count from the first moment they get included.
    public mutating func update(counters: [String: ByteCounters], time: Double, isIncluded: (String) -> Bool = { _ in true }) -> Rate {
        defer { previous = (counters, time) }
        guard let previous, time > previous.time else { return .zero }

        var received: UInt64 = 0
        var sent: UInt64 = 0
        for (name, now) in counters where isIncluded(name) {
            // An interface that just appeared has no baseline yet.
            guard let before = previous.counters[name] else { continue }
            // A smaller value means the counter was reset.
            if now.received >= before.received { received += now.received - before.received }
            if now.sent >= before.sent { sent += now.sent - before.sent }
        }
        let elapsed = time - previous.time
        return Rate(download: Double(received) / elapsed, upload: Double(sent) / elapsed)
    }
}
