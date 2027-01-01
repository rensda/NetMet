import XCTest
@testable import NetMetCore

final class LanguageTests: XCTestCase {
    override func tearDown() {
        Language.shown = .german
    }

    private func count(_ text: String) -> Int { text.components(separatedBy: "{}").count }

    func testEveryLineOfTheTableIsComplete() {
        let lines = String(decoding: PackageResources.English_txt, as: UTF8.self).split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }
        XCTAssertGreaterThan(Language.entries.count, 100)
        XCTAssertEqual(Language.entries.count, lines.count)
        XCTAssertEqual(Language.table.count, Language.entries.count, "a German text is there twice")
        for (german, english) in Language.entries {
            XCTAssertFalse(german.isEmpty || english.isEmpty, "\(german) = \(english)")
            XCTAssertEqual(count(german), count(english), german)
            // Helpers of the panel translate what others may have translated already.
            XCTAssertEqual(Language.table[english] ?? english, english, "translated twice: \(german)")
        }
    }

    func testTranslates() {
        XCTAssertEqual(tr("Netzwerk"), "Netzwerk")
        XCTAssertEqual(tr("{} min vor {}", 5, "zwölf"), "5 min vor zwölf")
        Language.shown = .english
        XCTAssertEqual(tr("Netzwerk"), "Network")
        XCTAssertEqual(tr("vor {} min {} s", 2, 30), "2 min 30 s ago")
        XCTAssertEqual(tr("Das kennt niemand"), "Das kennt niemand")
        XCTAssertEqual(tr("Das kennt {}", "niemand"), "Das kennt niemand")
    }

    func testValuesStayAsTheyAre() {
        Language.shown = .english
        XCTAssertEqual(tr("{} und {}", "{}", "Netzwerk"), "{} and Netzwerk")
        XCTAssertEqual(tr("{} und {}", "a"), "a and {}")
    }

    func testTheFirstPreferredLanguageDecides() {
        let cases: [([String], Language)] = [(["de-AT", "en"], .german), (["de"], .german), (["de_CH"], .german), (["en-US"], .english),
                                             (["en-DE", "de-DE"], .english), (["fr-FR"], .english), ([], .english)]
        for (languages, expected) in cases {
            XCTAssertEqual(Language.preferred(languages), expected, "\(languages)")
        }
    }

    func testFansAndSpeedsFollowTheLanguage() {
        Language.shown = .english
        XCTAssertEqual(Fan.list(keys: ["F0Ac"]) { _ in 1 }.map(\.name), ["Fan"])
        XCTAssertEqual(Fan.list(keys: ["F0Ac", "F1Ac"]) { _ in 1 }.map(\.name), ["Fan 1", "Fan 2"])
        XCTAssertEqual(RPMFormatter.string(2850, locale: Locale(identifier: "de_DE")), "2.850 rpm")
        XCTAssertEqual(DiskNames.name(device: [:], volumes: [], part: "disk4").title, "Disk (disk4)")
    }
}
