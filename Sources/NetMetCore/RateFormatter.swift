import Foundation

/// Networks are measured in bits, disks in bytes.
public enum RateUnit {
    case bits, bytes

    /// From kilo to giga.
    public var symbols: [String] {
        switch self {
        case .bits: ["kbit/s", "Mbit/s", "Gbit/s"]
        case .bytes: ["kB/s", "MB/s", "GB/s"]
        }
    }
}

/// The unit of the network rates: one that follows the traffic, or always the same.
public enum BandwidthUnit: String, CaseIterable {
    case automatic, automaticBytes, kilobits, megabits, gigabits, kilobytes, megabytes, gigabytes

    public var unit: RateUnit {
        switch self {
        case .automatic, .kilobits, .megabits, .gigabits: .bits
        case .automaticBytes, .kilobytes, .megabytes, .gigabytes: .bytes
        }
    }

    /// Position in `RateUnit.symbols`. Nil if it follows the traffic.
    public var step: Int? {
        switch self {
        case .automatic, .automaticBytes: nil
        case .kilobits, .kilobytes: 0
        case .megabits, .megabytes: 1
        case .gigabits, .gigabytes: 2
        }
    }

    /// All units that can appear.
    public var symbols: [String] {
        step.map { [unit.symbols[$0]] } ?? unit.symbols
    }

    /// How many digits to keep space for. Higher rates than these make the display wider.
    public var digits: Int {
        switch self {
        case .kilobits: 6
        case .kilobytes: 5
        case .megabits, .megabytes: 4
        case .automatic, .automaticBytes, .gigabits, .gigabytes: 3
        }
    }
}

public enum RateFormatter {
    /// Formats a rate given in bytes per second, for example "12.3 Mbit/s" or "1.5 MB/s".
    /// The prefix fits `peak`, the highest recent rate, rather than the momentary value.
    /// A fixed `step`, a position in `RateUnit.symbols`, overrides that.
    public static func string(_ bytesPerSecond: Double, peak: Double, unit: RateUnit = .bits, step fixedStep: Int? = nil, locale: Locale = .current) -> String {
        let factor: Double = unit == .bits ? 8 : 1
        let highest = max(peak, bytesPerSecond) * factor
        // The limits sit just below 1000 so that rounding never shows "1000 kbit/s".
        let step = fixedStep ?? (highest < 999_500 ? 0 : highest < 999_500_000 ? 1 : 2)
        let divisor = [1e3, 1e6, 1e9][step]
        let value = bytesPerSecond * factor / divisor
        // In a fixed unit, a second decimal keeps low rates visible.
        let decimals = step == 0 || value >= 99.95 ? 0 : fixedStep != nil && value < 9.995 ? 2 : 1
        // Without separators between thousands, which only fixed units could have.
        let style = FloatingPointFormatStyle<Double>(locale: locale).precision(.fractionLength(decimals)).grouping(.never)
        return value.formatted(style) + " " + unit.symbols[step]
    }
}
