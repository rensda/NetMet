import Foundation
import NetMetCore

/// What the user has chosen for the fans.
struct FanSettings: Equatable {
    static let namesKey = "fanNames"
    static let shownKey = "shownFans"
    static let maximumLength = 24

    /// Only the changed names, by the ID of the fan.
    var names: [String: String] = [:]
    /// The IDs of the fans in the display. Empty as long as nobody has chosen any.
    var shown: [String] = []

    func name(of fan: Fan) -> String { names[fan.id] ?? fan.name }

    /// The fans in the display, in the order of the Mac: the chosen ones or the first two.
    func visible(_ fans: [Fan]) -> [Fan] {
        let chosen = fans.filter { shown.contains($0.id) }
        // The settings can come from another Mac.
        return chosen.isEmpty ? Array(fans.prefix(2)) : chosen
    }

    /// An empty name brings the original one back.
    mutating func rename(_ fan: Fan, to text: String) {
        let name = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maximumLength)).trimmingCharacters(in: .whitespaces)
        names[fan.id] = name.isEmpty || name == fan.name ? nil : name
    }
}

extension FanSettings {
    init(defaults: UserDefaults) {
        self.init(names: defaults.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:], shown: defaults.stringArray(forKey: Self.shownKey) ?? [])
    }

    func save(in defaults: UserDefaults = .standard) {
        defaults.set(names, forKey: Self.namesKey)
        defaults.set(shown, forKey: Self.shownKey)
    }

    /// Switches one fan in the display on or off. The first one brings its section along, and the last one takes it away.
    static func toggle(_ id: String, of fans: [Fan], in defaults: UserDefaults = .standard) {
        var settings = FanSettings(defaults: defaults)
        guard Section.visible(in: defaults).contains(.fans) else {
            settings.shown = [id]
            settings.save(in: defaults)
            return Section.toggle(.fans, in: defaults)
        }
        let ids = Set(settings.visible(fans).map(\.id)).symmetricDifference([id])
        // If nothing else is visible, this changes nothing.
        guard !ids.isEmpty else { return Section.toggle(.fans, in: defaults) }
        settings.shown = fans.map(\.id).filter(ids.contains)
        settings.save(in: defaults)
    }
}
