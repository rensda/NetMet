import CSMC
import Foundation
import IOKit
import IOKit.ps

/// Reads live power values. They come from the SMC because the battery's own
/// values in the I/O Registry only change every 20 to 60 seconds.
public final class PowerReader {
    private let smc = netmet_smc_open()
    private let wearReader = BatteryWearReader()
    /// Differences between input and use in the last few seconds, see PowerReading.init(source:...).
    private var surplus: [(watts: Double, time: ContinuousClock.Instant)] = []

    public init() {}

    deinit {
        if smc != 0 { IOServiceClose(smc) }
    }

    /// Nil if this Mac reports no power values, as in a virtual machine.
    public func read() -> PowerReading? {
        let source = PowerSource.read()
        var system = smcValue("PSTR") // The whole Mac.
        var input = smcValue("PDTR") // What the cable delivers.
        if system == 0 { system = nil } // A running Mac always uses power.
        if system == nil || input == nil, let telemetry = batteryTelemetry() {
            system = system ?? telemetry.system
            input = input ?? telemetry.input
        }
        guard system != nil || source.hasBattery else { return nil }

        // This clock also runs during sleep, so that no value from before it is left.
        let now = ContinuousClock().now
        surplus.removeAll { !source.isConnected || $0.time.duration(to: now) > .seconds(3) }
        if source.isConnected, let system, let input {
            surplus.append((input - system, now))
        }
        var reading = PowerReading(source: source, system: system, input: input, surplus: surplus.map(\.watts))
        if source.hasBattery { reading.condition = BatteryReading(wear: wearReader.read(), time: source.time) }
        return reading
    }

    private func smcValue(_ key: String) -> Double? {
        var value: Float = 0
        guard netmet_smc_read_float(smc, key, &value), (0...1000).contains(value) else { return nil }
        return Double(value)
    }

    private func batteryTelemetry() -> (system: Double?, input: Double?)? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let values = IORegistry.dictionary("PowerTelemetryData", of: service) else { return nil }
        func watts(_ key: String) -> Double? {
            (values[key] as? NSNumber).map { Double($0.int64Value) / 1000 }.flatMap { (0...1000).contains($0) ? $0 : nil }
        }
        return (watts("SystemLoad").flatMap { $0 == 0 ? nil : $0 }, watts("SystemPowerIn"))
    }
}

/// What macOS says about the battery and the power adapter. Changes at once when a cable is plugged in.
struct PowerSource: Equatable {
    var hasBattery = false
    var isConnected = false
    var isCharging = false
    var adapterRating: Int?
    /// In minutes. Nil while macOS is still calculating.
    var minutesLeft: Int?
    var minutesUntilFull: Int?

    var time: BatteryReading.Time? {
        if !isConnected { return .left(minutesLeft) }
        return isCharging ? .untilFull(minutesUntilFull) : nil
    }

    static func read() -> PowerSource {
        var result = PowerSource()
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return result }
        for source in list {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            result.hasBattery = true
            result.isConnected = values[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            result.isCharging = values[kIOPSIsChargingKey] as? Bool ?? false
            /// -1 while macOS is still calculating, and 0 for the one that does not apply.
            func minutes(_ key: String) -> Int? { (values[key] as? Int).flatMap { $0 > 0 ? $0 : nil } }
            result.minutesLeft = minutes(kIOPSTimeToEmptyKey)
            result.minutesUntilFull = minutes(kIOPSTimeToFullChargeKey)
        }
        if result.isConnected, let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
            result.adapterRating = (adapter[kIOPSPowerAdapterWattsKey] as? NSNumber)?.intValue
        }
        return result
    }
}

extension PowerReading {
    /// The battery gets what the cable delivers beyond the Mac's own use. The two
    /// are measured up to a second apart, so `surplus` holds several differences
    /// to average. The SMC's battery value (PPBR) is not reliable while charging.
    init(source: PowerSource, system: Double?, input: Double?, surplus: [Double]) {
        self.init(system: system, adapterRating: source.adapterRating, isConnected: source.hasBattery && source.isConnected)
        guard source.hasBattery else { return } // On desktop Macs the input is just the use again.
        if !source.isConnected {
            battery = system.map { -$0 }
            return
        }
        self.input = input
        guard !surplus.isEmpty else { return }
        // Negative if the adapter is too weak and the battery has to help.
        let average = surplus.reduce(0, +) / Double(surplus.count)
        // The two measurements never match exactly, so a small rest is not a flow. If macOS
        // says that the battery is not charging, a surplus of any size is not one either.
        battery = !source.isCharging && average > -1 ? 0 : average
    }
}
