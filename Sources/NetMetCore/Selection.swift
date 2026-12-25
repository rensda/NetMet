import Foundation

/// Remembers which adapters or disks the user unchecked. Storing the unchecked
/// ones means a newly connected one counts by default.
public struct Selection {
    private let key: String
    private let defaults: UserDefaults

    public init(key: String, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
    }

    private var hidden: Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    public func includes(_ id: String) -> Bool {
        !hidden.contains(id)
    }

    public func toggle(_ id: String) {
        defaults.set(hidden.symmetricDifference([id]).sorted(), forKey: key)
    }
}
