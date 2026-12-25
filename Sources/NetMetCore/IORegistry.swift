import Foundation
import IOKit

enum IORegistry {
    /// Copies this one property. Copying all properties of a driver can take milliseconds.
    static func dictionary(_ key: String, of entry: io_registry_entry_t) -> [String: Any]? {
        let property = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)
        return property?.takeRetainedValue() as? [String: Any]
    }
}
