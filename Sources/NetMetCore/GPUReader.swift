import Foundation
import IOKit

public struct GPUReading: Equatable {
    /// Share of the GPU in use, from 0 to 1.
    public var load: Double?
    /// What the GPU uses of the memory that it shares with the CPU. Apple Silicon has no separate video memory.
    public var memory: MemoryUsage?

    public init(load: Double? = nil, memory: MemoryUsage? = nil) {
        self.load = load
        self.memory = memory
    }
}

extension GPUReading {
    /// `statistics` is what the GPU's driver publishes. Nil if neither value is in there.
    init?(statistics: [String: Any], physicalMemory: UInt64) {
        let percent = (statistics["Device Utilization %"] as? NSNumber)?.doubleValue
        let bytes = (statistics["In use system memory"] as? NSNumber)?.int64Value
        self.init(load: percent.map { min(max($0 / 100, 0), 1) })
        if let bytes, bytes >= 0 {
            memory = MemoryUsage(used: UInt64(bytes), total: physicalMemory)
        }
        if load == nil, memory == nil { return nil }
    }
}

public final class GPUReader {
    // Apple Silicon has exactly one GPU, and it never goes away.
    private let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))

    public init() {}

    deinit {
        if service != 0 { IOObjectRelease(service) }
    }

    /// Nil if this Mac reports no values, as in a virtual machine.
    public func read() -> GPUReading? {
        guard service != 0, let statistics = IORegistry.dictionary("PerformanceStatistics", of: service) else { return nil }
        return GPUReading(statistics: statistics, physicalMemory: ProcessInfo.processInfo.physicalMemory)
    }
}
