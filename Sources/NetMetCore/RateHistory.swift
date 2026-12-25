/// The most recent rates, oldest first, one per refresh.
public struct RateHistory {
    public static let capacity = 60
    /// How many seconds the choice of unit looks back.
    static let unitSeconds = 10.0

    public private(set) var rates: [Rate] = []
    private let unitWindow: Int

    /// `interval` is the time between two rates in seconds.
    public init(interval: Double = 1) {
        unitWindow = max(1, Int((Self.unitSeconds / interval).rounded()))
    }

    public mutating func append(_ rate: Rate) {
        rates.append(rate)
        if rates.count > Self.capacity { rates.removeFirst() }
    }

    /// Highest recent value. Picking the unit from it keeps the unit steady,
    /// and drops back to a smaller one once traffic calms down.
    public func recentPeak(_ value: (Rate) -> Double) -> Double {
        rates.suffix(unitWindow).map(value).max() ?? 0
    }
}
