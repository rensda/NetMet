import Darwin
import Foundation

/// Reads the processor load of the whole Mac between two calls.
public struct CPUMeter {
    public struct Ticks: Equatable {
        public var busy: UInt32
        public var idle: UInt32

        public init(busy: UInt32, idle: UInt32) {
            self.busy = busy
            self.idle = idle
        }
    }

    // mach_host_self() hands out a new reference on every call, so keep one.
    static let host = mach_host_self()
    private var previous: Ticks?
    private var load: Double?

    public init() {}

    /// Share of all cores in use, from 0 to 1. Nil until there are two readings.
    public mutating func update() -> Double? {
        guard let ticks = readTicks() else { return nil }
        return update(ticks)
    }

    mutating func update(_ now: Ticks) -> Double? {
        defer { previous = now }
        guard let previous else { return nil }
        // The counters are 32 bits wide and wrap around.
        let busy = Double(now.busy &- previous.busy)
        let idle = Double(now.idle &- previous.idle)
        // No new ticks yet: keep the last value.
        if busy + idle > 0 { load = busy / (busy + idle) }
        return load
    }

    private func readTicks() -> Ticks? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(Self.host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        return Ticks(busy: user &+ system &+ nice, idle: idle)
    }
}

/// Reads the load of every single core between two calls.
public struct CoreMeter {
    private var meters: [CPUMeter] = []

    public init() {}

    /// From 0 to 1, in the order of macOS. Empty until there are two readings.
    public mutating func update() -> [Float] { update(Self.readTicks()) }

    mutating func update(_ ticks: [CPUMeter.Ticks]) -> [Float] {
        if meters.count != ticks.count { meters = ticks.map { _ in CPUMeter() } }
        let loads = ticks.indices.map { meters[$0].update(ticks[$0]) }
        // One without any ticks yet has done nothing.
        return loads.contains { $0 != nil } ? loads.map { Float($0 ?? 0) } : []
    }

    private static func readTicks() -> [CPUMeter.Ticks] {
        var cores: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(CPUMeter.host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count) == KERN_SUCCESS, let info else { return [] }
        // The memory belongs to the caller.
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        return (0..<Int(cores)).map { core in
            func ticks(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(state)]) }
            return CPUMeter.Ticks(busy: ticks(CPU_STATE_USER) &+ ticks(CPU_STATE_SYSTEM) &+ ticks(CPU_STATE_NICE), idle: ticks(CPU_STATE_IDLE))
        }
    }
}

public struct MemoryUsage: Equatable {
    /// In bytes.
    public var used: UInt64
    public var total: UInt64

    public init(used: UInt64, total: UInt64) {
        self.used = used
        self.total = total
    }

    public var share: Double { total == 0 ? 0 : Double(used) / Double(total) }
}

public struct MemoryReader {
    private let host = mach_host_self()

    public init() {}

    /// "Used" as in Activity Monitor: app memory, wired memory and compressed memory.
    /// File caches are left out because macOS frees them when needed.
    public func read() -> MemoryUsage? {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        let internalPages = UInt64(info.internal_page_count)
        let app = internalPages - min(internalPages, UInt64(info.purgeable_count))
        let pages = app + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        return MemoryUsage(used: pages * UInt64(pageSize), total: ProcessInfo.processInfo.physicalMemory)
    }
}
