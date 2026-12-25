import AppKit
import NetMetCore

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
    case automatic, blue, green, orange, pink, purple
    // The first color is for downloads, the second for uploads. "twoTone" is the name version 1.0 stored.
    case blueOrange = "twoTone"
    case greenPurple, tealPink, redBlue, indigoGreen, orangePurple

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
        case .blueOrange: "Blau und Orange"
        case .greenPurple: "Grün und Lila"
        case .tealPink: "Türkis und Pink"
        case .redBlue: "Rot und Blau"
        case .indigoGreen: "Indigo und Grün"
        case .orangePurple: "Orange und Lila"
        }
    }

    /// For downloads and every lower line.
    var primary: NSColor { pair.0 }
    /// For uploads and every upper line.
    var secondary: NSColor { pair.1 }

    private var pair: (NSColor, NSColor) {
        switch self {
        case .automatic: (.black, .black) // Drawn as a template, so macOS picks the real color.
        case .blue: (.systemBlue, .systemBlue)
        case .green: (.systemGreen, .systemGreen)
        case .orange: (.systemOrange, .systemOrange)
        case .pink: (.systemPink, .systemPink)
        case .purple: (.systemPurple, .systemPurple)
        case .blueOrange: (.systemBlue, .systemOrange)
        case .greenPurple: (.systemGreen, .systemPurple)
        case .tealPink: (.systemTeal, .systemPink)
        case .redBlue: (.systemRed, .systemBlue)
        case .indigoGreen: (.systemIndigo, .systemGreen)
        case .orangePurple: (.systemOrange, .systemPurple)
        }
    }
}

enum FontStyle: String, MenuChoice {
    case system, rounded, monospaced, serif, avenir, helvetica, futura, din, optima, typewriter

    static let defaultsKey = "fontStyle"
    static let standard = system

    var title: String {
        switch self {
        case .system: "Standard"
        case .rounded: "Rund"
        case .monospaced: "Feste Breite"
        case .serif: "Serifen"
        case .avenir: "Avenir Next"
        case .helvetica: "Helvetica Neue"
        case .futura: "Futura"
        case .din: "DIN"
        case .optima: "Optima"
        case .typewriter: "American Typewriter"
        }
    }

    /// Fonts that come with macOS. Nil for the variants of the system font.
    var fontName: String? {
        switch self {
        case .system, .rounded, .monospaced, .serif: nil
        case .avenir: "AvenirNext-Medium"
        case .helvetica: "HelveticaNeue-Medium"
        case .futura: "Futura-Medium"
        case .din: "DINAlternate-Bold"
        case .optima: "Optima-Bold"
        case .typewriter: "AmericanTypewriter"
        }
    }

    func font(size: CGFloat) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: .medium)
        let descriptor: NSFontDescriptor? = switch self {
        case .rounded: system.fontDescriptor.withDesign(.rounded)
        case .monospaced: system.fontDescriptor.withDesign(.monospaced)
        case .serif: system.fontDescriptor.withDesign(.serif)
        default: fontName.flatMap { NSFont(name: $0, size: size) }?.fontDescriptor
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

enum RefreshRate: String, MenuChoice {
    case half = "0.5", one = "1", two = "2", five = "5", ten = "10"

    static let defaultsKey = "refreshInterval"
    static let standard = one

    var seconds: Double { Double(rawValue)! }

    var title: String {
        switch self {
        case .half: "Zweimal pro Sekunde"
        case .one: "Jede Sekunde"
        case .two: "Alle 2 Sekunden"
        case .five: "Alle 5 Sekunden"
        case .ten: "Alle 10 Sekunden"
        }
    }
}

extension TemperatureUnit: MenuChoice {
    static let defaultsKey = "temperatureUnit"
    static let standard = TemperatureUnit.celsius

    var title: String {
        switch self {
        case .celsius: "Celsius (°C)"
        case .fahrenheit: "Fahrenheit (°F)"
        }
    }
}

/// What the menu bar shows. At least one stays on, or there would be nothing left to click.
enum Section: String, CaseIterable {
    case network, disk, cpu, memory, gpu, videoMemory, cpuTemperature, gpuTemperature, power

    private static let hiddenKey = "hiddenSections"
    private static let shownKey = "shownSections"

    var title: String {
        switch self {
        case .network: "Bandbreite"
        case .disk: "Festplatte"
        case .cpu: "CPU"
        case .memory: "RAM"
        case .gpu: "GPU"
        case .videoMemory: "VRAM"
        case .cpuTemperature: "CPU-Temperatur"
        case .gpuTemperature: "GPU-Temperatur"
        case .power: "Strom in Watt"
        }
    }

    /// Next to the notch, macOS hides an item that gets too wide. An update must not cause
    /// that, so sections that were added later wait to be switched on.
    private var startsVisible: Bool {
        switch self {
        case .network, .cpu, .memory, .power: true
        case .disk, .gpu, .videoMemory, .cpuTemperature, .gpuTemperature: false
        }
    }

    static func visible(in defaults: UserDefaults = .standard) -> Set<Section> {
        let hidden = defaults.stringArray(forKey: hiddenKey) ?? []
        let shown = defaults.stringArray(forKey: shownKey) ?? []
        let visible = allCases.filter { $0.startsVisible ? !hidden.contains($0.rawValue) : shown.contains($0.rawValue) }
        return visible.isEmpty ? [.network] : Set(visible)
    }

    static func toggle(_ section: Section, in defaults: UserDefaults = .standard) {
        let sections = visible(in: defaults).symmetricDifference([section])
        guard !sections.isEmpty else { return }
        defaults.set(allCases.filter { $0.startsVisible && !sections.contains($0) }.map(\.rawValue), forKey: hiddenKey)
        defaults.set(allCases.filter { !$0.startsVisible && sections.contains($0) }.map(\.rawValue), forKey: shownKey)
    }
}
