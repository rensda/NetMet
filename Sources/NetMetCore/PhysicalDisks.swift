import Foundation
import IOKit

enum PhysicalDisks {
    /// Calls `read` with the driver and the description of every physical disk. The key of a
    /// disk stays the same across restarts, see `DiskSelection` for how it is remembered.
    static func map<Value>(_ read: (_ driver: io_registry_entry_t, _ device: [String: Any]) -> Value?) -> [String: Value] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }

        var disks: [(serial: String?, path: String)] = []
        var values: [Value?] = []
        while case let driver = IOIteratorNext(iterator), driver != 0 {
            defer { IOObjectRelease(driver) }
            var parent: io_registry_entry_t = 0
            let hasParent = IORegistryEntryGetParentEntry(driver, kIOServicePlane, &parent) == KERN_SUCCESS
            defer { if hasParent { IOObjectRelease(parent) } }
            let connection = IORegistry.dictionary("Protocol Characteristics", of: parent) ?? [:]
            let device = IORegistry.dictionary("Device Characteristics", of: parent) ?? [:]
            guard isPhysical(connection: connection, device: device),
                  let path = IORegistryEntryCopyPath(driver, kIOServicePlane)?.takeRetainedValue() as String? else { continue }
            // Not from further up: a hub or dock can have a serial number as well.
            let usbSerial = IORegistry.property("USB Serial Number", ofClosest: "IOUSBHostDevice", above: driver) as? String
            disks.append((text("Serial Number", in: device) ?? usbSerial, path))
            values.append(read(driver, device))
        }
        let pairs = zip(disks, values).compactMap { disk, value in value.map { (key(serial: disk.serial, path: disk.path), $0) } }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    /// Disk images are left out because their traffic also reaches the disk that they are stored on.
    static func isPhysical(connection: [String: Any], device: [String: Any]) -> Bool {
        connection["Physical Interconnect"] as? String != "Virtual Interface" && text("Product Name", in: device) != "Disk Image"
    }

    /// The serial number, if there is one, and in the next line the place where the disk is connected.
    /// It needs both because several disks can have the same serial number, as in some docks.
    static func key(serial: String?, path: String) -> String {
        guard let serial else { return path }
        return serial + "\n" + path
    }

    static func serial(ofKey key: String) -> String? {
        key.lastIndex(of: "\n").map { String(key[..<$0]) }
    }

    static func path(ofKey key: String) -> String {
        key.lastIndex(of: "\n").map { String(key[key.index(after: $0)...]) } ?? key
    }

    static func text(_ key: String, in device: [String: Any]) -> String? {
        let text = (device[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return text?.isEmpty == false ? text : nil
    }
}
