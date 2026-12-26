import Foundation

/// Remembers which adapters the user unchecked. Storing the unchecked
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

/// The same for disks. A disk that is unchecked while no other has its serial number is
/// remembered by that number, so that it stays unchecked at another port, and by its
/// place, which tells it apart if a second disk with the same number appears. Up to
/// version 1.4.0 it was only one of the two: the number, or the place if there were two.
public struct DiskSelection {
    private let key: String
    private let defaults: UserDefaults

    public init(key: String, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
    }

    private var stored: Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    /// The unchecked ones of the connected disks. `ids` are the keys from DiskCounters or DiskNames.
    public func hidden(among ids: Set<String>) -> Set<String> {
        let stored = self.stored
        return ids.filter { id in
            guard let serial = PhysicalDisks.serial(ofKey: id) else { return stored.contains(id) }
            if stored.contains(id) { return true }
            let twins = Self.disks(in: ids, withSerial: serial)
            guard twins.count > 1 else { return stored.contains(serial) }
            if stored.contains(PhysicalDisks.path(ofKey: id)) { return true }
            // Only if the place tells of none of them which one was meant, all of them stay unchecked.
            let isAnyKnown = twins.contains { stored.contains($0) || stored.contains(PhysicalDisks.path(ofKey: $0)) }
            return stored.contains(serial) && !isAnyKnown
        }
    }

    public func toggle(_ id: String, among connected: Set<String>) {
        let ids = connected.union([id])
        var stored = self.stored
        if let serial = PhysicalDisks.serial(ofKey: id) {
            let twins = Self.disks(in: ids, withSerial: serial)
            let hidden = self.hidden(among: ids).intersection(twins).symmetricDifference([id])
            if twins.count > 1 {
                // From now on only the place counts, or the number would keep hiding the wrong one.
                stored.remove(serial)
                stored.subtract(twins)
                stored.subtract(twins.map { PhysicalDisks.path(ofKey: $0) })
            } else if hidden.isEmpty {
                // Also forgets the ports where it was before.
                stored = stored.filter { $0 != serial && PhysicalDisks.serial(ofKey: $0) != serial }
            } else {
                stored.insert(serial)
            }
            stored.formUnion(hidden)
        } else {
            stored.formSymmetricDifference([id])
        }
        defaults.set(stored.sorted(), forKey: key)
    }

    private static func disks(in ids: Set<String>, withSerial serial: String) -> Set<String> {
        ids.filter { PhysicalDisks.serial(ofKey: $0) == serial }
    }
}
