/// The most recent loads from 0 to 1, oldest first, one per refresh.
public struct LoadHistory {
    public private(set) var values: [Double] = []

    public init() {}

    /// Refreshes without a value are skipped.
    public mutating func append(_ value: Double?) {
        guard let value else { return }
        values.append(min(max(value, 0), 1))
        if values.count > RateHistory.capacity { values.removeFirst() }
    }
}
