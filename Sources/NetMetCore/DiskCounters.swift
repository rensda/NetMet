import Foundation

public enum DiskCounters {
    /// What was read from (`received`) and written to (`sent`) every physical disk, so that
    /// RateMeter works for disks too.
    public static func read() -> [String: ByteCounters] {
        PhysicalDisks.map { driver, _ in
            guard let statistics = IORegistry.dictionary("Statistics", of: driver),
                  let read = statistics["Bytes (Read)"] as? NSNumber,
                  let written = statistics["Bytes (Write)"] as? NSNumber else { return nil }
            return ByteCounters(received: read.uint64Value, sent: written.uint64Value)
        }
    }
}
