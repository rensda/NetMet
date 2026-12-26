import Darwin

public enum ConnectedAdapters {
    /// Interface names, such as "en0", that are up and have an address. The ports of a Mac show up as adapters
    /// even if nothing is plugged in, but then they have no address.
    public static func read() -> Set<String> {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }

        var result: Set<String> = []
        var next = list
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard let address = entry.ifa_addr, entry.ifa_flags & UInt32(IFF_RUNNING) != 0,
                  [sa_family_t(AF_INET), sa_family_t(AF_INET6)].contains(address.pointee.sa_family) else { continue }
            result.insert(String(cString: entry.ifa_name))
        }
        return result
    }
}
