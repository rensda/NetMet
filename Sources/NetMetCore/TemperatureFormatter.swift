public enum TemperatureUnit: String, CaseIterable {
    case celsius, fahrenheit

    public var symbol: String {
        switch self {
        case .celsius: "°C"
        case .fahrenheit: "°F"
        }
    }
}

public enum TemperatureFormatter {
    /// Whole degrees, for example "52 °C".
    public static func string(_ celsius: Double, unit: TemperatureUnit) -> String {
        let value = unit == .celsius ? celsius : celsius * 9 / 5 + 32
        // Int also turns -0 into 0.
        return "\(Int(value.rounded())) \(unit.symbol)"
    }
}
