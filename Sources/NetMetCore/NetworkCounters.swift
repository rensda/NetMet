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
        guard let list = if_nameindex() else { return [:] }
        defer { if_freenameindex(list) }

        var result: [String: ByteCounters] = [:]
        var entry = list
        while entry.pointee.if_index != 0, let namePointer = entry.pointee.if_name {
            let name = String(cString: namePointer)
            var received: UInt64 = 0
            var sent: UInt64 = 0
            if isPhysical(name), netmet_read_counters(entry.pointee.if_index, &received, &sent) {
                result[name] = ByteCounters(received: received, sent: sent)
            }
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
