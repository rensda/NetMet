import CNetCounters
import CoreWLAN
import Foundation

/// What macOS has counted on an interface, normally since the start of the Mac.
public struct LinkCounters: Equatable {
    public var receivedPackets, sentPackets: UInt64
    /// Dropped without an error, for example because a queue was full.
    public var receivedLost, sentLost: UInt64
    public var receivedErrors, sentErrors: UInt64
    /// The speed of the connection, 0 if unknown.
    public var bitsPerSecond: UInt64

    public init(receivedPackets: UInt64 = 0, sentPackets: UInt64 = 0, receivedLost: UInt64 = 0, sentLost: UInt64 = 0, receivedErrors: UInt64 = 0, sentErrors: UInt64 = 0,
                bitsPerSecond: UInt64 = 0) {
        self.receivedPackets = receivedPackets
        self.sentPackets = sentPackets
        self.receivedLost = receivedLost
        self.sentLost = sentLost
        self.receivedErrors = receivedErrors
        self.sentErrors = sentErrors
        self.bitsPerSecond = bitsPerSecond
    }
}

/// What both ends of a connection have agreed on, in bits per second. Nil if unknown.
public struct LinkSpeed: Equatable {
    public var download: Double?
    public var upload: Double?

    public init(download: Double? = nil, upload: Double? = nil) {
        self.download = download
        self.upload = upload
    }

    /// The same in both directions. 0 means unknown.
    public init(both speed: Double) {
        let speed = speed > 0 ? speed : nil
        self.init(download: speed, upload: speed)
    }
}

/// What happened on an interface in some time, in both directions together.
public struct LinkChange: Equatable {
    /// Those that got through.
    public var packets: UInt64
    public var lost: UInt64
    public var errors: UInt64

    public init(packets: UInt64 = 0, lost: UInt64 = 0, errors: UInt64 = 0) {
        self.packets = packets
        self.lost = lost
        self.errors = errors
    }

    public mutating func add(_ other: LinkChange) {
        packets += other.packets
        lost += other.lost
        errors += other.errors
    }

    /// From 0 to 1. Without any traffic nothing was lost.
    public var lossShare: Double { lost == 0 ? 0 : Double(lost) / (Double(packets) + Double(lost)) }
}

/// Turns successive counter readings into what happened in between.
public struct LinkMeter {
    private var previous: [String: LinkCounters] = [:]

    public init() {}

    /// Leaves out an interface that just appeared, because it has no baseline yet.
    public mutating func update(counters: [String: LinkCounters]) -> [String: LinkChange] {
        var changes: [String: LinkChange] = [:]
        for (name, now) in counters {
            guard let before = previous[name] else { continue }
            /// A smaller value means the counter was reset.
            func change(_ counter: KeyPath<LinkCounters, UInt64>) -> UInt64 {
                now[keyPath: counter] >= before[keyPath: counter] ? now[keyPath: counter] - before[keyPath: counter] : 0
            }
            changes[name] = LinkChange(packets: change(\.receivedPackets) + change(\.sentPackets), lost: change(\.receivedLost) + change(\.sentLost),
                                       errors: change(\.receivedErrors) + change(\.sentErrors))
        }
        previous = counters
        return changes
    }
}

extension NetworkCounters {
    /// Packets, drops, errors and the speed of every physical interface, keyed by name.
    public static func readLinks() -> [String: LinkCounters] {
        physical { index -> LinkCounters? in
            var counters = netmet_link_counters()
            guard netmet_read_link_counters(index, &counters) else { return nil }
            return LinkCounters(receivedPackets: counters.received_packets, sentPackets: counters.sent_packets,
                                receivedLost: counters.received_drops, sentLost: UInt64(counters.sent_drops),
                                receivedErrors: counters.received_errors, sentErrors: counters.sent_errors, bitsPerSecond: counters.bits_per_second)
        }
    }
}

/// Nil while there is no connection.
public struct WiFiReading: Equatable {
    /// In dBm.
    public var signal: Double?
    public var noise: Double?
    public var speed = LinkSpeed()
}

/// Reads how good the Wi-Fi connection is. Unlike the name of the network, that needs no access to the location.
/// macOS has no documented way to read how often frames were sent again, or the speed of what it receives.
public final class WiFiReader {
    private let client = CWWiFiClient.shared()

    public init() {}

    /// Every Wi-Fi interface, keyed by name.
    public func read() -> [String: WiFiReading] {
        var readings: [String: WiFiReading] = [:]
        for interface in client.interfaces() ?? [] {
            guard let name = interface.interfaceName else { continue }
            /// CoreWLAN returns 0 if there is no value.
            func value(_ level: Int) -> Double? { level < 0 ? Double(level) : nil }
            let rate = interface.transmitRate()
            readings[name] = WiFiReading(signal: value(interface.rssiValue()), noise: value(interface.noiseMeasurement()),
                                         speed: LinkSpeed(upload: rate > 0 ? rate * 1e6 : nil))
        }
        return readings
    }
}

public enum LinkFormatter {
    /// Small losses matter too, for example "0.03 %" or "< 0.01 %".
    public static func loss(_ share: Double, locale: Locale = .current) -> String {
        let percent = share * 100
        func number(_ value: Double, _ decimals: Int) -> String { String(format: "%.\(decimals)f", locale: locale, value) + " %" }
        if percent <= 0 { return "0 %" }
        if percent < 0.01 { return "< " + number(0.01, 2) }
        return number(percent, percent < 9.995 ? 2 : 1)
    }

    /// For example "1,234".
    public static func count(_ count: UInt64, locale: Locale = .current) -> String {
        count.formatted(IntegerFormatStyle<UInt64>(locale: locale))
    }

    /// For example "−58 dBm", with a real minus sign.
    public static func level(_ level: Double) -> String {
        let value = Int(level.rounded())
        return (value < 0 ? "\u{2212}" : "") + "\(abs(value)) dBm"
    }

    /// For example "Link 2.5 Gbit/s" or, where it is only known or different in one direction, "Link ↑ 866 Mbit/s". Nil if unknown.
    public static func speed(_ speed: LinkSpeed, locale: Locale = .current) -> String? {
        func text(_ bitsPerSecond: Double) -> String {
            // Rounded first, so that it never says "1000 Mbit/s".
            let megabits = (bitsPerSecond / 1e5).rounded() / 10
            let value = megabits < 1000 ? megabits : (megabits / 100).rounded() / 10
            return String(format: value == value.rounded() ? "%.0f" : "%.1f", locale: locale, value) + (megabits < 1000 ? " Mbit/s" : " Gbit/s")
        }
        let download = speed.download.map(text), upload = speed.upload.map(text)
        if let download, download == upload { return "Link \(download)" }
        let parts = [download.map { "↓ \($0)" }, upload.map { "↑ \($0)" }].compactMap { $0 }
        return parts.isEmpty ? nil : "Link " + parts.joined(separator: "  ")
    }
}
