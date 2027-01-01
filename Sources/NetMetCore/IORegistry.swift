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

    /// The property of the closest device of this class that `entry` is connected through.
    static func property(_ key: String, ofClosest className: String, above entry: io_registry_entry_t) -> Any? {
        var iterator: io_iterator_t = 0
        let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        guard IORegistryEntryCreateIterator(entry, kIOServicePlane, options, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let ancestor = IOIteratorNext(iterator), ancestor != 0 {
            defer { IOObjectRelease(ancestor) }
            if IOObjectConformsTo(ancestor, className) != 0 { return property(key, of: ancestor) }
        }
        return nil
    }

    /// Calls `body` with the closest device that `entry` is connected through and that says yes to `key`.
    static func withAncestor<Value>(of entry: io_registry_entry_t, having key: String, _ body: (io_registry_entry_t) -> Value?) -> Value? {
        var iterator: io_iterator_t = 0
        let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        guard IORegistryEntryCreateIterator(entry, kIOServicePlane, options, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let ancestor = IOIteratorNext(iterator), ancestor != 0 {
            defer { IOObjectRelease(ancestor) }
            if property(key, of: ancestor) as? Bool == true { return body(ancestor) }
        }
        return nil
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
