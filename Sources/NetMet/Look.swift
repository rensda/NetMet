import AppKit
import NetMetCore

/// One of a fixed set of choices, stored in the user defaults and shown in the panel.
protocol MenuChoice: CaseIterable, RawRepresentable where RawValue == String {
    static var defaultsKey: String { get }
    static var standard: Self { get }
    /// In German. The panel shows the one of `PanelChoice`, which is translated.
    var title: String { get }
}

extension MenuChoice {
    static var current: Self {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(Self.init) ?? standard }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }
}

enum Design: String, MenuChoice {
    case tiles, icons, underline, segments, iconRings, iconsAbove, glass, colorTiles, rings, text

    static let defaultsKey = "design"
    static let standard = tiles

    var title: String {
        switch self {
        case .tiles: "Verlaufskurven"
        case .icons: "Ein Icon pro Gerät"
        case .underline: "Unterlinie"
        case .segments: "Segmentanzeige"
        case .iconRings: "Icon im Ring"
        case .iconsAbove: "Icon oben"
        case .glass: "Glasleiste"
        case .colorTiles: "Farbige Felder"
        case .rings: "Ringe mit Zahl"
        case .text: "Nur Text"
        }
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

    /// Fonts that come with macOS, by weight. Nil for the variants of the system font, see `systemWeights`.
    var fontNames: [FontWeight: String]? {
        switch self {
        case .system, .rounded, .monospaced, .serif: nil
        case .avenir: [.standard: "AvenirNext-Medium", .regular: "AvenirNext-Regular", .semibold: "AvenirNext-DemiBold", .bold: "AvenirNext-Bold"]
        case .helvetica: [.standard: "HelveticaNeue-Medium", .light: "HelveticaNeue-Light", .regular: "HelveticaNeue", .bold: "HelveticaNeue-Bold"]
        case .futura: [.standard: "Futura-Medium", .bold: "Futura-Bold"]
        case .din: [.standard: "DINAlternate-Bold"]
        case .optima: [.standard: "Optima-Bold", .regular: "Optima-Regular", .bold: "Optima-ExtraBlack"]
        case .typewriter: [.standard: "AmericanTypewriter", .light: "AmericanTypewriter-Light", .semibold: "AmericanTypewriter-Semibold", .bold: "AmericanTypewriter-Bold"]
        }
    }

    /// For the variants of the system font. Neighboring weights of macOS look the same at 9 points, so these are further apart
    /// than their names. The monospaced and the serif variant have fewer weights: nothing below light and regular.
    private var systemWeights: [FontWeight: NSFont.Weight] {
        switch self {
        case .monospaced: [.light: .light, .standard: .medium, .semibold: .bold, .bold: .heavy]
        case .serif: [.light: .regular, .standard: .medium, .semibold: .bold, .bold: .black]
        default: [.light: .thin, .regular: .light, .standard: .medium, .semibold: .bold, .bold: .black]
        }
    }

    func has(_ weight: FontWeight) -> Bool {
        fontNames.map { $0[weight] != nil } ?? (systemWeights[weight] != nil)
    }

    /// The weight that gets drawn: few fonts have all of them.
    func available(_ weight: FontWeight) -> FontWeight {
        has(weight) ? weight : .standard
    }

    func font(size: CGFloat, weight: FontWeight = .standard) -> NSFont {
        font(size: size, systemWeight: systemWeights[available(weight)] ?? .medium, name: fontNames?[available(weight)])
    }

    /// For the units behind the numbers. They are a little lighter in the standard weight and follow every other choice.
    func unitFont(size: CGFloat, weight: FontWeight) -> NSFont {
        guard available(weight) == .standard else { return font(size: size, weight: weight) }
        return font(size: size, systemWeight: .regular, name: fontNames?[available(.regular)])
    }

    private func font(size: CGFloat, systemWeight: NSFont.Weight, name: String?) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: systemWeight)
        let descriptor: NSFontDescriptor? = switch self {
        case .rounded: system.fontDescriptor.withDesign(.rounded)
        case .monospaced: system.fontDescriptor.withDesign(.monospaced)
        case .serif: system.fontDescriptor.withDesign(.serif)
        default: name.flatMap { NSFont(name: $0, size: size) }?.fontDescriptor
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

enum FontSize: String, MenuChoice {
    case small, standard, large, largest

    static let defaultsKey = "fontSize"

    var title: String {
        switch self {
        case .small: "Klein"
        case .standard: "Standard"
        case .large: "Groß"
        case .largest: "Sehr groß"
        }
    }

    /// For columns of two lines. More than 11 points do not fit twice into the menu bar.
    var twoLines: CGFloat {
        switch self {
        case .small: 8
        case .standard: 9
        case .large: 10
        case .largest: 11
        }
    }

    /// For columns of one line.
    var oneLine: CGFloat {
        switch self {
        case .small: 10.5
        case .standard: 12
        case .large: 14
        case .largest: 16
        }
    }
}

enum FontWeight: String, MenuChoice {
    case light, regular, standard, semibold, bold

    static let defaultsKey = "fontWeight"

    var title: String {
        switch self {
        case .light: "Leicht"
        case .regular: "Normal"
        case .standard: "Standard"
        case .semibold: "Halbfett"
        case .bold: "Fett"
        }
    }

    /// How much thicker than usual the arrows in front of the numbers are.
    var arrowScale: CGFloat {
        switch self {
        case .light: 0.65
        case .regular: 0.8
        case .standard: 1
        case .semibold: 1.3
        case .bold: 1.6
        }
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

/// How far the charts of the panel look back.
enum TimeRange: String, MenuChoice {
    case one = "1", five = "5", fifteen = "15", thirty = "30", sixty = "60", day = "1440", week = "10080"

    static let defaultsKey = "timeRange"
    static let standard = one

    var minutes: Int { Int(rawValue)! }
    var seconds: Double { 60 * Double(minutes) }

    /// How many seconds one point of a curve stands for. The shortest range shows every measurement.
    var bucket: Double { self == .one ? 0 : seconds / 300 }

    /// Further back than the single measurements go. See `LongHistory`.
    var isLong: Bool { self == .day || self == .week }

    var title: String {
        switch self {
        case .one: "1 Minute"
        case .day: "24 Stunden"
        case .week: "7 Tage"
        default: "\(rawValue) Minuten"
        }
    }

    /// What is below the grid of the chart, from left to right.
    var marks: [String] {
        switch self {
        case .one: (0..<6).map { Self.ago(seconds: 60 - 10 * $0) } + [tr("jetzt")]
        case .five, .fifteen: (0..<5).map { Self.ago(minutes: minutes - minutes / 5 * $0) } + [tr("jetzt")]
        case .thirty, .sixty: (0..<6).map { Self.ago(minutes: minutes - minutes / 6 * $0) } + [tr("jetzt")]
        case .day: (0..<6).map { tr("vor {} h", 24 - 4 * $0) } + [tr("jetzt")]
        case .week: (0..<7).map { Self.ago(days: 7 - $0) } + [tr("jetzt")]
        }
    }

    private static func ago(seconds: Int) -> String { tr("vor {} s", seconds) }
    private static func ago(minutes: Int) -> String { tr("vor {} min", minutes) }
    private static func ago(days: Int) -> String { days == 1 ? tr("vor 1 Tag") : tr("vor {} Tagen", days) }

    /// `age` is in whole seconds.
    static func text(age: Int) -> String {
        switch age {
        case ..<1: return tr("jetzt")
        case ..<60: return ago(seconds: age)
        case ..<3600: return age % 60 == 0 ? ago(minutes: age / 60) : tr("vor {} min {} s", age / 60, age % 60)
        case ..<86_400:
            let minutes = age / 60 % 60
            return minutes == 0 ? tr("vor {} h", age / 3600) : tr("vor {} h {} min", age / 3600, minutes)
        default:
            let days = age / 86_400, hours = age / 3600 % 24
            if hours == 0 { return ago(days: days) }
            return days == 1 ? tr("vor 1 Tag {} h", hours) : tr("vor {} Tagen {} h", days, hours)
        }
    }
}

extension BandwidthUnit: MenuChoice {
    static let defaultsKey = "bandwidthUnit"
    static let standard = BandwidthUnit.automatic

    var title: String {
        switch self {
        case .automatic: "Automatisch in Bit (kbit/s bis Gbit/s)"
        case .automaticBytes: "Automatisch in Byte (kB/s bis GB/s)"
        case .kilobits: "Kilobit pro Sekunde (kbit/s)"
        case .megabits: "Megabit pro Sekunde (Mbit/s)"
        case .gigabits: "Gigabit pro Sekunde (Gbit/s)"
        case .kilobytes: "Kilobyte pro Sekunde (kB/s)"
        case .megabytes: "Megabyte pro Sekunde (MB/s)"
        case .gigabytes: "Gigabyte pro Sekunde (GB/s)"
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

enum VideoMemoryUnit: String, MenuChoice {
    case gigabytes, percent

    static let defaultsKey = "videoMemoryUnit"
    static let standard = gigabytes

    var title: String {
        switch self {
        case .gigabytes: "GB"
        case .percent: "Prozent"
        }
    }
}

/// The language of NetMet.
enum LanguageChoice: String, MenuChoice {
    case automatic, german, english

    static let defaultsKey = "language"
    static let standard = automatic
    /// Where macOS keeps the preferred languages, for all apps and for a single one.
    static let systemKey = "AppleLanguages"

    /// Languages have their own name everywhere.
    var title: String {
        switch self {
        case .automatic: "Automatisch"
        case .german: "Deutsch"
        case .english: "English"
        }
    }

    func language(in defaults: UserDefaults = .standard) -> Language {
        switch self {
        case .automatic: .preferred(defaults.stringArray(forKey: Self.systemKey) ?? [])
        case .german: .german
        case .english: .english
        }
    }

    /// Tells macOS, so that the windows of Sparkle have the same language. They follow when NetMet starts the next time.
    func tellSystem(in defaults: UserDefaults = .standard) {
        switch self {
        case .automatic: defaults.removeObject(forKey: Self.systemKey)
        case .german: defaults.set(["de"], forKey: Self.systemKey)
        case .english: defaults.set(["en"], forKey: Self.systemKey)
        }
    }
}

/// What the panel shows of the CPU over time.
enum CPUView: String, MenuChoice {
    case total, cores

    static let defaultsKey = "cpuView"
    static let standard = total

    var title: String {
        switch self {
        case .total: "Gesamt"
        case .cores: "Kerne"
        }
    }
}

/// What the panel shows of the network over time.
enum NetworkView: String, MenuChoice {
    case bandwidth, quality

    static let defaultsKey = "networkView"
    static let standard = bandwidth

    var title: String {
        switch self {
        case .bandwidth: "Bandbreite"
        case .quality: "Qualität"
        }
    }
}

/// What the panel shows of the disks.
enum DiskView: String, MenuChoice {
    case traffic, health

    static let defaultsKey = "diskView"
    static let standard = traffic

    var title: String {
        switch self {
        case .traffic: "Durchsatz"
        case .health: "Zustand"
        }
    }
}

/// What the menu bar shows. At least one stays on, or there would be nothing left to click.
enum Section: String, CaseIterable {
    case network, disk, cpu, memory, gpu, videoMemory, cpuTemperature, gpuTemperature, fans, power

    private static let hiddenKey = "hiddenSections"
    private static let shownKey = "shownSections"

    var title: String {
        let title: String = switch self {
        case .network: "Bandbreite"
        case .disk: "Festplatte"
        case .cpu: "CPU"
        case .memory: "RAM"
        case .gpu: "GPU"
        case .videoMemory: "VRAM"
        case .cpuTemperature: "CPU-Temperatur"
        case .gpuTemperature: "GPU-Temperatur"
        case .fans: "Lüfter"
        case .power: "Strom in Watt"
        }
        return tr(title)
    }

    /// Next to the notch, macOS hides an item that gets too wide. An update must not cause
    /// that, so sections that were added later wait to be switched on.
    private var startsVisible: Bool {
        switch self {
        case .network, .cpu, .memory, .power: true
        case .disk, .gpu, .videoMemory, .cpuTemperature, .gpuTemperature, .fans: false
        }
    }

    /// On a Mac without fans, which can have the settings of another one, their section does not count.
    static func visible(in defaults: UserDefaults = .standard, hasFans: Bool = true) -> Set<Section> {
        let hidden = defaults.stringArray(forKey: hiddenKey) ?? []
        let shown = defaults.stringArray(forKey: shownKey) ?? []
        let visible = allCases.filter { $0 != .fans || hasFans }.filter { $0.startsVisible ? !hidden.contains($0.rawValue) : shown.contains($0.rawValue) }
        return visible.isEmpty ? [.network] : Set(visible)
    }

    static func toggle(_ section: Section, in defaults: UserDefaults = .standard, hasFans: Bool = true) {
        let sections = visible(in: defaults, hasFans: hasFans).symmetricDifference([section])
        guard !sections.isEmpty else { return }
        defaults.set(allCases.filter { $0.startsVisible && !sections.contains($0) }.map(\.rawValue), forKey: hiddenKey)
        defaults.set(allCases.filter { !$0.startsVisible && sections.contains($0) }.map(\.rawValue), forKey: shownKey)
    }
}
