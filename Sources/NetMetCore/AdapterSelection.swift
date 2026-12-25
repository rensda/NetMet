import Foundation

/// Remembers which adapters the user unchecked. Storing the unchecked ones
/// means a newly connected adapter counts by default.
public struct AdapterSelection {
    private static let key = "hiddenAdapters"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var hidden: Set<String> {
        Set(defaults.stringArray(forKey: Self.key) ?? [])
    }

    public func includes(_ name: String) -> Bool {
        !hidden.contains(name)
    }

    public func toggle(_ name: String) {
        defaults.set(hidden.symmetricDifference([name]).sorted(), forKey: Self.key)
    }

    public func filter(_ counters: [String: ByteCounters]) -> [String: ByteCounters] {
        let hidden = hidden
        return counters.filter { !hidden.contains($0.key) }
    }
}
