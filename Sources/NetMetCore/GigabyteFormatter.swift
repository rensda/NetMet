import Foundation

public enum GigabyteFormatter {
    /// One decimal below 100 GB, for example "3.4 GB". Counts 1024 MB per GB, as usual for memory.
    public static func string(_ bytes: UInt64, locale: Locale = .current) -> String {
        let value = Double(bytes) / Double(1 << 30)
        return String(format: value >= 99.95 ? "%.0f" : "%.1f", locale: locale, value) + " GB"
    }
}
