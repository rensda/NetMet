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

    /// Highest recent value. Picking the unit from it keeps the unit steady,
    /// and drops back to a smaller one once traffic calms down.
    public func recentPeak(_ value: (Rate) -> Double) -> Double {
        rates.suffix(Self.unitWindow).map(value).max() ?? 0
    }
}
