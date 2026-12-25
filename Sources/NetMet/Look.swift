import AppKit

/// One of a fixed set of choices, stored in the user defaults and shown as a submenu.
protocol MenuChoice: CaseIterable, RawRepresentable where RawValue == String {
    static var defaultsKey: String { get }
    static var standard: Self { get }
    var title: String { get }
}

extension MenuChoice {
    static var current: Self {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(Self.init) ?? standard }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }
}

enum Layout: String, MenuChoice {
    case separate, combined

    static let defaultsKey = "layout"
    static let standard = separate

    var title: String {
        switch self {
        case .separate: "Upload und Download getrennt"
        case .combined: "Zusammen als Summe"
        }
    }
}

enum GraphStyle: String, MenuChoice {
    case off, area, line, bars, mirrored

    static let defaultsKey = "graphStyle"
    static let standard = off

    var title: String {
        switch self {
        case .off: "Aus (nur Zahlen)"
        case .area: "Fläche"
        case .line: "Linien"
        case .bars: "Balken"
        case .mirrored: "Gespiegelt"
        }
    }
}

enum ColorScheme: String, MenuChoice {
    case automatic, blue, green, orange, pink, purple, twoTone

    static let defaultsKey = "colorScheme"
    static let standard = automatic

    var title: String {
        switch self {
        case .automatic: "Automatisch (wie die Menüleiste)"
        case .blue: "Blau"
        case .green: "Grün"
        case .orange: "Orange"
        case .pink: "Pink"
        case .purple: "Lila"
        case .twoTone: "Zweifarbig (↓ Blau, ↑ Orange)"
        }
    }

    var download: NSColor {
        switch self {
        case .automatic: .black // Drawn as a template, so macOS picks the real color.
        case .blue, .twoTone: .systemBlue
        case .green: .systemGreen
        case .orange: .systemOrange
        case .pink: .systemPink
        case .purple: .systemPurple
        }
    }

    var upload: NSColor {
        self == .twoTone ? .systemOrange : download
    }
}

enum FontStyle: String, MenuChoice {
    case system, rounded, condensed, monospaced, serif

    static let defaultsKey = "fontStyle"
    static let standard = system

    var title: String {
        switch self {
        case .system: "Standard"
        case .rounded: "Rund"
        case .condensed: "Schmal"
        case .monospaced: "Schreibmaschine"
        case .serif: "Serifen"
        }
    }

    func font(size: CGFloat) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: .medium)
        let descriptor: NSFontDescriptor? = switch self {
        case .system: system.fontDescriptor
        case .rounded: system.fontDescriptor.withDesign(.rounded)
        case .condensed: NSFont.systemFont(ofSize: size, weight: .medium, width: .condensed).fontDescriptor
        case .monospaced: system.fontDescriptor.withDesign(.monospaced)
        case .serif: system.fontDescriptor.withDesign(.serif)
        }
        // Digits of equal width keep the numbers from jittering.
        let fixedDigits = (descriptor ?? system.fontDescriptor).addingAttributes([
            .featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
            ]],
        ])
        return NSFont(descriptor: fixedDigits, size: size) ?? system
    }
}
