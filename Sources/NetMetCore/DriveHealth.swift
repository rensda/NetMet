import CNVMeSMART
import Foundation
import IOKit

/// What a drive reports about itself. Nil where it reports nothing.
public struct DriveHealth: Equatable {
    /// The same as in DiskCounters.
    public var id: String
    /// In °C.
    public var temperature: Double?
    /// How much of the life that the manufacturer expects is used up. 1 is all of it, and there can be more.
    public var wear: Double?
    /// In bytes, since the drive was made.
    public var written: UInt64?
    /// What the drive itself warns about.
    public var warning: String?

    public init(id: String, temperature: Double? = nil, wear: Double? = nil, written: UInt64? = nil, warning: String? = nil) {
        self.id = id
        self.temperature = temperature
        self.wear = wear
        self.written = written
        self.warning = warning
    }

    public var hasValues: Bool { temperature != nil || wear != nil || written != nil || warning != nil }
}

extension DriveHealth {
    /// From the health log of NVMe.
    init(id: String, page: [UInt8]) {
        self.init(id: id)
        // Drives of virtual machines may answer with nothing but zeros.
        guard page.count >= 512, page.contains(where: { $0 != 0 }) else { return }
        let celsius = Double(UInt16(page[1]) | UInt16(page[2]) << 8) - 273
        temperature = (-40..<150).contains(celsius) ? celsius : nil
        wear = Double(page[5]) / 100
        // In units of 1000 blocks of 512 bytes. The upper half of the number would take longer than any drive lives.
        let units = page[48..<56].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let bytes = units.multipliedReportingOverflow(by: 512_000)
        written = bytes.overflow ? nil : bytes.partialValue
        // From the worst to the least. Bit 1 is about the temperature, which has its own color.
        let warnings: [(bit: UInt8, text: String)] = [
            (3, "nur noch lesbar"), (2, "nicht mehr zuverlässig"), (0, "Reserve fast verbraucht"), (4, "Puffer bei Stromausfall ungesichert"),
        ]
        warning = warnings.first { page[0] & (1 << $0.bit) != 0 }?.text
    }
}

/// Asks every drive about its condition. Only those with NVMe answer, inside the Mac or through Thunderbolt.
public final class DriveHealthReader {
    /// In seconds. Temperatures change slowly, and every reading takes the drive a moment.
    public static let interval = 5.0

    /// In the order in which they came. None is ever removed, so that the history stays right.
    private var known: [String] = []

    public init() {}

    /// Always the same drives in the same order, and new ones at the end. One that was taken away has no values.
    public func read() -> [DriveHealth] {
        let pages: [String: [UInt8]] = PhysicalDisks.map { driver, _ -> [UInt8]? in Self.page(driver) ?? [] }
        return list(pages)
    }

    func list(_ pages: [String: [UInt8]]) -> [DriveHealth] {
        let new = pages.keys.filter { !known.contains($0) }.sorted()
        known += new
        return known.map { DriveHealth(id: $0, page: pages[$0] ?? []) }
    }

    /// Takes the drives of an earlier run, so that its history goes on. Returns the place of each of them.
    public func places(of ids: [String]) -> [Int] {
        ids.map { id in
            if let place = known.firstIndex(of: id) { return place }
            known.append(id)
            return known.count - 1
        }
    }

    private static func page(_ driver: io_registry_entry_t) -> [UInt8]? {
        IORegistry.withAncestor(of: driver, having: "NVMe SMART Capable") { service -> [UInt8]? in
            var page = [UInt8](repeating: 0, count: 512)
            return netmet_nvme_read_health(service, &page) ? page : nil
        }
    }
}
