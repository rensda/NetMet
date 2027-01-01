import DiskArbitration
import Foundation

public struct DiskName: Equatable {
    /// Such as "Samsung PSSD T7".
    public var product: String
    /// The volumes that show up in the Finder. Without any, the BSD name, such as "disk4".
    public var places: [String]

    public init(product: String, places: [String]) {
        self.product = product
        self.places = places
    }

    /// Such as "Samsung PSSD T7 (Backup, Fotos)".
    public var title: String { product + (places.isEmpty ? "" : " (\(places.joined(separator: ", ")))") }
}

public enum DiskNames {
    /// With the same keys as DiskCounters.
    public static func read() -> [String: DiskName] {
        let session = DASessionCreate(kCFAllocatorDefault)
        return PhysicalDisks.map { driver, device in
            // The disk itself, its partitions and the volumes in them.
            var parts: [String] = []
            IORegistry.forEachDescendant(of: driver) { part in
                if let part = IORegistry.property("BSD Name", of: part) as? String { parts.append(part) }
            }
            let volumes = session.map { session in parts.compactMap { volume($0, session: session) } } ?? []
            return name(device: device, volumes: volumes, part: parts.first)
        }
    }

    static func name(device: [String: Any], volumes: [String], part: String?) -> DiskName {
        let product = ["Vendor Name", "Product Name"].compactMap { PhysicalDisks.text($0, in: device) }.joined(separator: " ")
        return DiskName(product: product.isEmpty ? tr("Festplatte") : product, places: volumes.isEmpty ? part.map { [$0] } ?? [] : volumes)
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
