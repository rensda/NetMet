import XCTest
@testable import NetMetCore

final class FanTests: XCTestCase {
    func testTheSearchEndsAtTheFirstMissingKey() {
        XCTAssertEqual(Fan.keys { ["F0Ac", "F1Ac", "F3Ac"].contains($0) }, ["F0Ac", "F1Ac"])
        XCTAssertEqual(Fan.keys { _ in false }, [])
        XCTAssertEqual(Fan.keys { _ in true }.last, "F9Ac")
    }

    func testASingleFanHasNoNumber() {
        XCTAssertEqual(Fan.list(keys: ["F0Ac"]) { _ in 1180.4 }, [Fan(id: "F0", name: "Lüfter", rpm: 1180.4)])
        XCTAssertEqual(Fan.list(keys: ["F0Ac", "F1Ac"]) { $0 == "F0Ac" ? 0 : nil }, [Fan(id: "F0", name: "Lüfter 1", rpm: 0), Fan(id: "F1", name: "Lüfter 2")])
        XCTAssertEqual(Fan.list(keys: []) { _ in 1 }, [])
    }

    func testImpossibleSpeedsAreLeftOut() {
        for speed in [-1, .infinity, .nan] as [Double] { XCTAssertNil(Fan.list(keys: ["F0Ac"]) { _ in speed }[0].rpm) }
    }

    func testSpeedsAreWholeNumbersWithTheSeparatorOfTheLocale() {
        for (rpm, locale, expected) in [(2850.4, "de_DE", "2.850 U/min"), (2850, "en_US", "2,850 U/min"), (819.6, "de_DE", "820 U/min")] {
            XCTAssertEqual(RPMFormatter.string(rpm, locale: Locale(identifier: locale)), expected)
        }
    }

    func testReadingNeverFailsBadly() {
        let reader = FanReader()
        let first = reader.read()
        print("fans on this Mac: \(first)")
        XCTAssertEqual(reader.read().map(\.id), first.map(\.id))
        for rpm in first.compactMap(\.rpm) { XCTAssertTrue((0...20000).contains(rpm), "\(rpm)") }
    }
}
