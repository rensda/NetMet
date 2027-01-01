import AppKit
import XCTest
@testable import NetMet

@MainActor
final class OverlayTests: XCTestCase {
    private let size = NSSize(width: 300, height: 30)
    private let main = NSRect(x: 0, y: 0, width: 1440, height: 900)
    private let left = NSRect(x: -1920, y: 0, width: 1920, height: 1080)

    private func makeOverlay() throws -> Overlay {
        let name = "OverlayTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return Overlay(defaults: defaults)
    }

    private var stored: UserDefaults? { UserDefaults(suiteName: "OverlayTests") }

    func testShowsTheValuesOfTheMenuBarUntilSomeAreChosen() throws {
        let overlay = try makeOverlay()
        XCTAssertFalse(overlay.hasOwnSections)
        XCTAssertEqual(overlay.sections(), [.network, .cpu, .memory, .power])
        Section.toggle(.gpu, in: try XCTUnwrap(stored))
        XCTAssertEqual(overlay.sections(), [.network, .cpu, .memory, .gpu, .power])
    }

    func testItsOwnValuesAndThoseOfTheMenuBarAreIndependent() throws {
        let overlay = try makeOverlay()
        let defaults = try XCTUnwrap(stored)
        overlay.toggle(.gpu)
        overlay.toggle(.network)
        XCTAssertTrue(overlay.hasOwnSections)
        XCTAssertEqual(overlay.sections(), [.cpu, .memory, .gpu, .power])
        XCTAssertEqual(defaults.stringArray(forKey: "overlaySections"), ["cpu", "memory", "gpu", "power"])
        XCTAssertEqual(Section.visible(in: defaults), [.network, .cpu, .memory, .power])
        Section.toggle(.cpu, in: defaults)
        XCTAssertEqual(overlay.sections(), [.cpu, .memory, .gpu, .power])

        overlay.followMenuBar()
        XCTAssertFalse(overlay.hasOwnSections)
        XCTAssertEqual(overlay.sections(), [.network, .memory, .power])
    }

    func testItsLastValueStaysOn() throws {
        let overlay = try makeOverlay()
        for section in [Section.network, .cpu, .memory, .power] { overlay.toggle(section) }
        XCTAssertEqual(overlay.sections(), [.power])
    }

    func testFansOnlyCountOnAMacThatHasSome() throws {
        let overlay = try makeOverlay()
        stored?.set(["fans", "future"], forKey: "overlaySections")
        XCTAssertEqual(overlay.sections(), [.fans])
        XCTAssertEqual(overlay.sections(hasFans: false), [.network])
        overlay.toggle(.network, hasFans: false)
        XCTAssertEqual(overlay.sections(hasFans: false), [.network], "the last one")
    }

    func testStartsAtTheTopOfTheMainScreen() {
        XCTAssertEqual(Overlay.frame(size: size, origin: nil, screens: [main, left]), NSRect(x: 570, y: 826, width: 300, height: 30))
    }

    func testStaysWhereItWasPut() {
        let origin = NSPoint(x: -1000, y: 500)
        XCTAssertEqual(Overlay.frame(size: size, origin: origin, screens: [main, left]), NSRect(origin: origin, size: size))
    }

    func testReturnsFromAScreenThatIsGone() {
        XCTAssertEqual(Overlay.frame(size: size, origin: NSPoint(x: -1000, y: 1000), screens: [main]).origin, NSPoint(x: 0, y: 870))
    }

    func testAWiderDisplayStaysOnTheScreen() {
        XCTAssertEqual(Overlay.frame(size: size, origin: NSPoint(x: 1300, y: 0), screens: [main]).origin, NSPoint(x: 1140, y: 0))
    }

    func testIsOffUntilSwitchedOn() throws {
        let overlay = try makeOverlay()
        overlay.update { XCTFail("draws although it is off"); return NSImage() }
        XCTAssertFalse(overlay.panel.isVisible)

        overlay.isEnabled = true
        overlay.update { NSImage(size: NSSize(width: 100, height: 22)) }
        XCTAssertTrue(overlay.panel.isVisible)
        XCTAssertEqual(overlay.panel.frame.size, NSSize(width: 116, height: 30))

        overlay.isEnabled = false
        overlay.update { NSImage() }
        XCTAssertFalse(overlay.panel.isVisible)
    }

    func testTransparencyIsRememberedAndNeverComplete() throws {
        let overlay = try makeOverlay()
        XCTAssertEqual(overlay.panel.alphaValue, 0.7, accuracy: 0.001)
        overlay.transparency = 0.5
        XCTAssertEqual(overlay.panel.alphaValue, 0.5, accuracy: 0.001)
        overlay.transparency = 1
        XCTAssertEqual(overlay.panel.alphaValue, 0.1, accuracy: 0.001)
    }

    func testADamagedTransparencyBecomesTheStandard() throws {
        let overlay = try makeOverlay()
        UserDefaults(suiteName: "OverlayTests")?.set(Double.nan, forKey: "overlayTransparency")
        XCTAssertEqual(overlay.transparency, 0.3)
    }

    func testTellsTheMouseButtonsApart() throws {
        let overlay = try makeOverlay()
        var clicks: [Bool] = []
        overlay.onClick = { clicks.append($0) }
        func click(_ type: NSEvent.EventType, _ modifiers: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: overlay.panel.windowNumber,
                                                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            type == .rightMouseDown ? overlay.panel.contentView?.rightMouseDown(with: event) : overlay.panel.contentView?.mouseDown(with: event)
        }
        try click(.rightMouseDown)
        try click(.leftMouseDown, .control)
        try click(.leftMouseDown)
        XCTAssertEqual(clicks, [true, true, false])
    }
}
