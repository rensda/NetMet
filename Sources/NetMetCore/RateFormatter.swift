import Foundation

public enum RateFormatter {
    /// Formats a rate given in bytes per second as bits, for example "12.3 Mbit/s".
    /// The unit fits `peak`, the highest recent rate, rather than the momentary value.
    public static func string(_ bytesPerSecond: Double, peak: Double, locale: Locale = .current) -> String {
        let bits = bytesPerSecond * 8
        let peakBits = max(peak, bytesPerSecond) * 8
        let (value, unit): (Double, String)
        // The limits sit just below 1000 so that rounding never shows "1000 kbit/s".
        if peakBits < 999_500 {
            (value, unit) = (bits / 1e3, "kbit/s")
        } else if peakBits < 999_500_000 {
            (value, unit) = (bits / 1e6, "Mbit/s")
        } else {
            (value, unit) = (bits / 1e9, "Gbit/s")
        }
        let decimals = unit == "kbit/s" || value >= 99.95 ? 0 : 1
        return String(format: "%.\(decimals)f", locale: locale, value) + " " + unit
    }
}
