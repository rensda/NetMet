import Foundation
import IOKit

enum IORegistry {
    /// Copies this one property. Copying all properties of a driver can take milliseconds.
    static func property(_ key: String, of entry: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func dictionary(_ key: String, of entry: io_registry_entry_t) -> [String: Any]? {
        property(key, of: entry) as? [String: Any]
    }

    /// Looks for the property in everything that `entry` is connected through.
    static func inheritedProperty(_ key: String, of entry: io_registry_entry_t) -> Any? {
        let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        return IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key as CFString, kCFAllocatorDefault, options)
    }

    /// Calls `body` with everything that is connected through `entry`.
    static func forEachDescendant(of entry: io_registry_entry_t, _ body: (io_registry_entry_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(entry, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let descendant = IOIteratorNext(iterator), descendant != 0 {
            defer { IOObjectRelease(descendant) }
            body(descendant)
        }
    }
}
