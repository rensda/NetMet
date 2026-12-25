import Foundation

public enum RateFormatter {
    /// Formats bytes per second with decimal units, for example "12.3 MB/s".
    public static func string(_ bytesPerSecond: Double, locale: Locale = .current) -> String {
        let (value, unit): (Double, String)
        // The limits sit just below 1000 so that rounding never shows "1000 KB/s".
        if bytesPerSecond < 999_500 {
            (value, unit) = (bytesPerSecond / 1e3, "KB/s")
        } else if bytesPerSecond < 999_500_000 {
            (value, unit) = (bytesPerSecond / 1e6, "MB/s")
        } else {
            (value, unit) = (bytesPerSecond / 1e9, "GB/s")
        }
        let decimals = unit == "KB/s" || value >= 99.95 ? 0 : 1
        return String(format: "%.\(decimals)f", locale: locale, value) + " " + unit
    }
}
