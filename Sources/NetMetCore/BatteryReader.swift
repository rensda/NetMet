import Foundation

/// How worn the battery is and how long it lasts.
public struct BatteryReading: Equatable {
    /// What macOS says about the time.
    public enum Time: Equatable {
        /// Minutes until the battery is empty. Nil while macOS is still calculating.
        case left(Int?)
        /// Minutes until it is full. Nil while macOS is still calculating.
        case untilFull(Int?)
    }

    public var wear: BatteryWear
    /// Nil while plugged in without charging.
    public var time: Time?

    public init(wear: BatteryWear = BatteryWear(), time: Time? = nil) {
        self.wear = wear
        self.time = time
    }
}

public struct BatteryWear: Equatable, Sendable {
    /// What it can still hold compared to when it was new, from 0 to 1.
    public var capacity: Double?
    public var cycles: Int?

    public init(capacity: Double? = nil, cycles: Int? = nil) {
        self.capacity = capacity
        self.cycles = cycles
    }

    /// From the report of `system_profiler SPPowerDataType -json`.
    init(report: Data) {
        guard let report = try? JSONSerialization.jsonObject(with: report) else { return }
        /// The values are numbers or texts such as "92%", in groups whose place Apple does not document.
        func number(_ name: String, in value: Any) -> Int? {
            if let list = value as? [Any] { return list.lazy.compactMap { number(name, in: $0) }.first }
            guard let group = value as? [String: Any] else { return nil }
            if let found = group.first(where: { $0.key.hasSuffix(name) })?.value {
                return (found as? NSNumber)?.intValue ?? (found as? String).flatMap { Int($0.filter(\.isNumber)) }
            }
            return group.values.lazy.compactMap { number(name, in: $0) }.first
        }
        capacity = number("_maximum_capacity", in: report).flatMap { (1...100).contains($0) ? Double($0) / 100 : nil }
        cycles = number("_cycle_count", in: report)
    }
}

/// Asks the system report, the only place with the same capacity as in the system settings: macOS does not calculate it
/// from the values in the I/O Registry alone. The report takes a moment, so it is made in the background.
final class BatteryWearReader: @unchecked Sendable {
    private static let interval = Duration.seconds(3600)

    private let lock = NSLock()
    private var wear = BatteryWear()
    private var lastReport: ContinuousClock.Instant?

    /// What the last report said. Starts a new one every hour.
    func read() -> BatteryWear {
        lock.lock()
        defer { lock.unlock() }
        let now = ContinuousClock().now
        if lastReport.map({ $0.duration(to: now) >= Self.interval }) ?? true {
            lastReport = now
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let report = Self.report() else { return }
                self?.remember(BatteryWear(report: report))
            }
        }
        return wear
    }

    private func remember(_ wear: BatteryWear) {
        lock.lock()
        defer { lock.unlock() }
        self.wear = wear
    }

    static func report() -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPPowerDataType", "-json"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let report = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? report : nil
    }
}
