import Foundation

/// Networks are measured in bits, disks in bytes.
public enum RateUnit {
    case bits, bytes
}

public enum RateFormatter {
    /// Formats a rate given in bytes per second, for example "12.3 Mbit/s" or "1.5 MB/s".
    /// The prefix fits `peak`, the highest recent rate, rather than the momentary value.
    public static func string(_ bytesPerSecond: Double, peak: Double, unit: RateUnit = .bits, locale: Locale = .current) -> String {
        let factor: Double
        let symbols: [String]
        switch unit {
        case .bits: (factor, symbols) = (8, ["kbit/s", "Mbit/s", "Gbit/s"])
        case .bytes: (factor, symbols) = (1, ["kB/s", "MB/s", "GB/s"])
        }
        let highest = max(peak, bytesPerSecond) * factor
        // The limits sit just below 1000 so that rounding never shows "1000 kbit/s".
        let step = highest < 999_500 ? 0 : highest < 999_500_000 ? 1 : 2
        let divisor = [1e3, 1e6, 1e9][step]
        let value = bytesPerSecond * factor / divisor
        let decimals = step == 0 || value >= 99.95 ? 0 : 1
        return String(format: "%.\(decimals)f", locale: locale, value) + " " + symbols[step]
    }
}
