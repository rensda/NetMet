public enum PercentFormatter {
    /// Formats a share from 0 to 1 as whole percent, for example "12 %".
    public static func string(_ share: Double) -> String {
        "\(Int((share * 100).rounded())) %"
    }
}
