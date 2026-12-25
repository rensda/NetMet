import SystemConfiguration

public enum AdapterNames {
    /// Names as shown in System Settings, keyed by interface name, such as "en0": "Wi-Fi".
    public static func read() -> [String: String] {
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        var names: [String: String] = [:]
        for interface in interfaces {
            if let id = SCNetworkInterfaceGetBSDName(interface), let name = SCNetworkInterfaceGetLocalizedDisplayName(interface) {
                names[id as String] = name as String
            }
        }
        return names
    }
}
