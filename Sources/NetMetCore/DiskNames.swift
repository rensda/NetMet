import DiskArbitration
import Foundation

public enum DiskNames {
    /// Product and volumes, such as "Samsung PSSD T7 (Backup, Fotos)", with the same keys as DiskCounters.
    public static func read() -> [String: String] {
        let session = DASessionCreate(kCFAllocatorDefault)
        return PhysicalDisks.map { driver, device in
            // The disk itself, its partitions and the volumes in them.
            var parts: [String] = []
            IORegistry.forEachDescendant(of: driver) { part in
                if let part = IORegistry.property("BSD Name", of: part) as? String { parts.append(part) }
            }
            let volumes = session.map { session in parts.compactMap { volume($0, session: session) } } ?? []
            return title(device: device, volumes: volumes, part: parts.first)
        }
    }

    static func title(device: [String: Any], volumes: [String], part: String?) -> String {
        let name = ["Vendor Name", "Product Name"].compactMap { PhysicalDisks.text($0, in: device) }.joined(separator: " ")
        let place = volumes.isEmpty ? part.map { [$0] } ?? [] : volumes
        return (name.isEmpty ? "Festplatte" : name) + (place.isEmpty ? "" : " (\(place.joined(separator: ", ")))")
    }

    /// The name of a volume that shows up in the Finder. Asks the system instead of the volume, because
    /// macOS wants the user's consent before an app looks at an external one.
    private static func volume(_ part: String, session: DASession) -> String? {
        guard let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, part),
              let description = DADiskCopyDescription(disk) as? [String: Any],
              let path = (description[kDADiskDescriptionVolumePathKey as String] as? URL)?.path,
              path == "/" || path.hasPrefix("/Volumes/") else { return nil }
        return description[kDADiskDescriptionVolumeNameKey as String] as? String
    }
}
