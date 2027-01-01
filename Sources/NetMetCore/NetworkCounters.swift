import CNetCounters
import Darwin

public struct ByteCounters: Equatable {
    public var received: UInt64
    public var sent: UInt64

    public init(received: UInt64, sent: UInt64) {
        self.received = received
        self.sent = sent
    }
}

public enum NetworkCounters {
    /// Current counters of every physical interface, keyed by name.
    public static func read() -> [String: ByteCounters] {
        physical { index in
            var received: UInt64 = 0
            var sent: UInt64 = 0
            return netmet_read_counters(index, &received, &sent) ? ByteCounters(received: received, sent: sent) : nil
        }
    }

    /// Calls `value` with the index of every physical interface and keys the results by name.
    static func physical<Value>(_ value: (UInt32) -> Value?) -> [String: Value] {
        guard let list = if_nameindex() else { return [:] }
        defer { if_freenameindex(list) }

        var result: [String: Value] = [:]
        var entry = list
        while entry.pointee.if_index != 0, let namePointer = entry.pointee.if_name {
            let name = String(cString: namePointer)
            if isPhysical(name), let value = value(entry.pointee.if_index) { result[name] = value }
            entry += 1
        }
        return result
    }

    /// Wi-Fi, Ethernet and USB tethering are all "en<number>". VPN tunnels
    /// (utun) are left out because their traffic also passes through an en interface.
    static func isPhysical(_ name: String) -> Bool {
        let number = name.dropFirst(2)
        return name.hasPrefix("en") && !number.isEmpty && number.allSatisfy(\.isNumber)
    }
}
