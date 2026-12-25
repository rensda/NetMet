import Foundation

public enum WattFormatter {
    /// One decimal below 100 watts, for example "8.4 W".
    public static func string(_ watts: Double, locale: Locale = .current) -> String {
        // Avoids "-0.0 W" for tiny negative values.
        let value = abs(watts) < 0.05 ? 0 : watts
        return String(format: abs(value) >= 99.95 ? "%.0f" : "%.1f", locale: locale, value) + " W"
    }
}
