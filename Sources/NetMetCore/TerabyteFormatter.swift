import Foundation

public enum TerabyteFormatter {
    /// What a drive has written in its life, for example "56.6 TB". Counts 1000 GB per TB, like its manufacturer.
    public static func string(_ bytes: UInt64, locale: Locale = .current) -> String {
        let gigabytes = Double(bytes) / 1e9
        if gigabytes < 999.5 { return number(gigabytes, decimals: 0, locale) + " GB" }
        return number(gigabytes / 1e3, decimals: gigabytes >= 99_950 ? 0 : 1, locale) + " TB"
    }

    private static func number(_ value: Double, decimals: Int, _ locale: Locale) -> String {
        value.formatted(FloatingPointFormatStyle<Double>(locale: locale).precision(.fractionLength(decimals)).grouping(.never))
    }
}
