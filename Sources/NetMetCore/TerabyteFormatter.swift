import Foundation

public enum TerabyteFormatter {
    /// What a drive has written in its life, for example "56.6 TB". Counts 1000 GB per TB, like its manufacturer.
    public static func string(_ bytes: UInt64, locale: Locale = .current) -> String {
        let gigabytes = Double(bytes) / 1e9
        if gigabytes < 999.5 { return String(format: "%.0f", locale: locale, gigabytes) + " GB" }
        return String(format: gigabytes >= 99_950 ? "%.0f" : "%.1f", locale: locale, gigabytes / 1e3) + " TB"
    }
}
