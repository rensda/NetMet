/// The most recent rates, oldest first, one per second.
public struct RateHistory {
    public static let capacity = 60
    /// How far back the choice of unit looks.
    static let unitWindow = 10

    public private(set) var rates: [Rate] = []

    public init() {}

    public mutating func append(_ rate: Rate) {
        rates.append(rate)
        if rates.count > Self.capacity { rates.removeFirst() }
    }

    /// Highest recent value of each direction. Picking the unit from it keeps
    /// the unit steady, and drops back to a smaller one once traffic calms down.
    public var recentPeak: Rate {
        let recent = rates.suffix(Self.unitWindow)
        return Rate(download: recent.map(\.download).max() ?? 0, upload: recent.map(\.upload).max() ?? 0)
    }
}
