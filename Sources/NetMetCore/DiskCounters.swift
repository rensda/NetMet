import Foundation
import IOKit

public enum DiskCounters {
    /// What was read from (`received`) and written to (`sent`) every physical disk, so that
    /// RateMeter works for disks too. Keyed by the driver's ID, which is never used twice.
    public static func read() -> [String: ByteCounters] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }

        var result: [String: ByteCounters] = [:]
        while case let driver = IOIteratorNext(iterator), driver != 0 {
            defer { IOObjectRelease(driver) }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(driver, &id) == KERN_SUCCESS, isPhysical(driver),
                  let statistics = IORegistry.dictionary("Statistics", of: driver),
                  let read = statistics["Bytes (Read)"] as? NSNumber,
                  let written = statistics["Bytes (Write)"] as? NSNumber else { continue }
            result[String(id)] = ByteCounters(received: read.uint64Value, sent: written.uint64Value)
        }
        return result
    }

    private static func isPhysical(_ driver: io_registry_entry_t) -> Bool {
        var device: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(driver, kIOServicePlane, &device) == KERN_SUCCESS else { return true }
        defer { IOObjectRelease(device) }
        return isPhysical(
            connection: IORegistry.dictionary("Protocol Characteristics", of: device) ?? [:],
            device: IORegistry.dictionary("Device Characteristics", of: device) ?? [:]
        )
    }

    /// Disk images are left out because their traffic also reaches the disk that they are stored on.
    static func isPhysical(connection: [String: Any], device: [String: Any]) -> Bool {
        let interconnect = connection["Physical Interconnect"] as? String
        let product = device["Product Name"] as? String
        return interconnect != "Virtual Interface" && product != "Disk Image"
    }
}
