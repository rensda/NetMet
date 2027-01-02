import AppKit
import NetMetCore
import XCTest
@testable import NetMet

/// Looks for texts that are still German in the English interface.
@MainActor
final class EnglishTests: XCTestCase {
    /// Words that are the same in both languages. A new text that is missing in English.txt belongs there, not here.
    private static let sameWords: Set<String> = [
        "CPU", "GPU", "RAM", "VRAM", "Upload", "Download", "Overlay", "System", "Updates", "Version", "Min", "Max",
        "Icons", "Graph", "Standard", "Orange", "Pink", "Lucide", "Deutsch", "English",
        "Avenir", "Next", "Helvetica", "Neue", "Futura", "DIN", "Optima", "American", "Typewriter",
        "Celsius", "Fahrenheit", "C", "F", "W", "kB", "MB", "GB", "TB", "SSD", "Link", "Signal", "dBm", "kbit", "Mbit", "Gbit", "s",
    ]

    override func tearDown() async throws {
        Language.shown = .german
    }

    /// Names that are not from NetMet.
    private func names(_ state: PanelState) -> [String] {
        let sources = (state.adapters + state.disks).flatMap { [$0.name, $0.detail ?? ""] }
        let names = sources + Array(state.settings.fans.names.values) + [state.chip, state.renaming?.text ?? ""]
        // The longest first, because they can contain each other.
        return names.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
    }

    /// Whether a text has words that should be translated. `names` can be in it, and also shortened.
    private func isSuspicious(_ text: String, names: [String]) -> Bool {
        let shown = text.replacingOccurrences(of: "…", with: "")
        if names.contains(where: { $0.contains(shown) }) { return false }
        let rest = names.reduce(shown) { $0.replacingOccurrences(of: $1, with: " ") }
        return rest.components(separatedBy: CharacterSet.letters.inverted).contains { !$0.isEmpty && !Self.sameWords.contains($0) }
    }

    private func draw(_ state: PanelState) -> PanelCanvas {
        let canvas = PanelCanvas(context: nil)
        PanelScene(state: state, canvas: canvas).draw()
        return canvas
    }

    /// Everything that the panel shows or says, drawn in both languages.
    func testEveryTextIsTranslated() {
        Language.shown = .german
        let german = (PanelSceneTests.states() + PanelSceneTests.rare()).map { (name: $0.name, canvas: draw($0.state)) }
        Language.shown = .english
        let english = PanelSceneTests.states() + PanelSceneTests.rare()
        XCTAssertEqual(german.map(\.name), english.map(\.name))
        var missing: Set<String> = []
        for (before, now) in zip(german, english) {
            let canvas = draw(now.state)
            let names = names(now.state)
            XCTAssertEqual(before.canvas.items.map(\.id), canvas.items.map(\.id), "\(now.name): an ID depends on the language")
            for (old, new) in zip(before.canvas.items, canvas.items) {
                for (first, second) in [(old.label, new.label), (old.value, new.value), (old.help, new.help)] as [(String?, String?)] {
                    if let first, first == second, isSuspicious(first, names: names) { missing.insert(first) }
                }
            }
            let texts = Set(before.canvas.runs.map(\.text))
            for run in canvas.runs where texts.contains(run.text) && isSuspicious(run.text, names: names) { missing.insert(run.text) }
        }
        XCTAssertEqual(missing.sorted(), [], "not in English.txt or not passed to tr()")
    }

    /// The same for the display and for what VoiceOver says about it.
    func testTheDisplayIsTranslated() {
        func lines() -> [[String]] {
            var state = PanelSceneTests.withFans(3)
            state.readings.fans[1].rpm = 0
            state.settings.sections = Set(Section.allCases)
            return Layout.allCases.flatMap { layout -> [[String]] in
                state.settings.layout = layout
                return PanelSceneTests.look(state).columns.flatMap(\.lines).map { line in
                    if case .text(let label) = line.label { return [line.name, line.text, label] }
                    return [line.name, line.text]
                }
            }
        }
        let german = lines()
        Language.shown = .english
        let english = lines()
        XCTAssertEqual(german.count, english.count)
        for (first, second) in zip(german.joined(), english.joined()) where first == second { XCTAssertFalse(isSuspicious(first, names: []), first) }
        XCTAssertTrue(english.contains { $0.contains("R") })
        XCTAssertTrue(english.contains { $0.contains("stopped") })
    }

    func testEveryHintIsTranslated() {
        Language.shown = .english
        for hint in [ShortcutRecording.hint, ShortcutRecording.savedHint, ShortcutRecording.removedHint, ShortcutRecording.invalidHint, ShortcutRecording.refusedHint] {
            XCTAssertNotEqual(tr(hint), hint)
        }
    }

    func testKeysWithANameAreTranslated() throws {
        Language.shown = .english
        XCTAssertEqual(Shortcut(keyCode: 49, modifiers: .control, key: "Leertaste")?.title, "⌃Space")
        XCTAssertEqual(Shortcut(keyCode: 93, modifiers: .control, key: "Taste 93")?.title, "⌃Key 93")
        // The short form for reading from a disk is an "L" in German.
        XCTAssertEqual(Shortcut(keyCode: 37, modifiers: .control, key: "L")?.title, "⌃L")
    }

    func testTheChoiceDecides() throws {
        let name = "EnglishTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        func own() -> [String]? { defaults.persistentDomain(forName: name)?[LanguageChoice.systemKey] as? [String] }

        LanguageChoice.german.tellSystem(in: defaults)
        XCTAssertEqual(own(), ["de"])
        XCTAssertEqual(LanguageChoice.german.language(in: defaults), .german)
        XCTAssertEqual(LanguageChoice.english.language(in: defaults), .english)
        XCTAssertEqual(LanguageChoice.automatic.language(in: defaults), .german)
        LanguageChoice.english.tellSystem(in: defaults)
        XCTAssertEqual(own(), ["en"])
        LanguageChoice.automatic.tellSystem(in: defaults)
        XCTAssertNil(own())
        // Now the preferred languages of this Mac count.
        XCTAssertEqual(LanguageChoice.automatic.language(in: defaults), Language.preferred(Locale.preferredLanguages))
    }
}
