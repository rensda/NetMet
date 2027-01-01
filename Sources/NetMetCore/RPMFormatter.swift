import Foundation

public enum RPMFormatter {
    public static var unit: String { tr("U/min") }

    /// Whole revolutions per minute, for example "2,850 U/min".
    public static func string(_ rpm: Double, locale: Locale = .current) -> String {
        rpm.formatted(FloatingPointFormatStyle<Double>(locale: locale).precision(.fractionLength(0))) + " " + unit
    }
}
