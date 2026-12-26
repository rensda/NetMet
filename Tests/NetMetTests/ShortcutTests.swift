import AppKit
import XCTest
@testable import NetMet

@MainActor
final class ShortcutTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let name = "ShortcutTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func event(_ type: NSEvent.EventType, _ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = [], _ characters: String = "") throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                                       characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }

    private func event(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = [], _ characters: String = "") throws -> NSEvent {
        try event(.keyDown, keyCode, modifiers, characters)
    }

    func testTitleHasTheOrderOfMacOS() throws {
        XCTAssertEqual(Shortcut(event: try event(40, [.command, .control], "k"))?.title, "⌃⌘K")
        XCTAssertEqual(Shortcut(event: try event(123, [.command, .shift, .option, .control]))?.title, "⌃⌥⇧⌘←")
        XCTAssertEqual(Shortcut(event: try event(49, .control, " "))?.title, "⌃Leertaste")
    }

    func testKeysForTypingNeedCommandOrControl() throws {
        XCTAssertNil(Shortcut(event: try event(40, [], "k")))
        XCTAssertNil(Shortcut(event: try event(40, .shift, "K")))
        XCTAssertNil(Shortcut(event: try event(40, .option, "k")))
        XCTAssertNotNil(Shortcut(event: try event(40, .control, "k")))
        XCTAssertNotNil(Shortcut(event: try event(40, .command, "k")))
        // macOS marks these keys with .function.
        XCTAssertEqual(Shortcut(event: try event(97, .function))?.title, "F6")
        XCTAssertEqual(Shortcut(event: try event(90, .shift))?.title, "⇧F20")
    }

    func testIsStored() throws {
        let shortcut = try XCTUnwrap(Shortcut(keyCode: 40, modifiers: [.control, .command], key: "K"))
        XCTAssertEqual(shortcut.stored["modifiers"] as? Int, 1_310_720, "build.yml uses this number")
        XCTAssertEqual(Shortcut(stored: shortcut.stored), shortcut)
        XCTAssertNil(Shortcut(stored: ["keyCode": 40, "modifiers": 0, "key": "K"]))
        XCTAssertNil(Shortcut(stored: ["keyCode": -1, "modifiers": 1_310_720, "key": "K"]))
        XCTAssertNil(Shortcut(stored: [:]))
    }

    func testIsRememberedAndRemoved() throws {
        let defaults = try makeDefaults()
        let new = try XCTUnwrap(Shortcut(keyCode: 40, modifiers: .command, key: "K"))
        let shortcut = OverlayShortcut(defaults: defaults) { _ in NSObject() }
        XCTAssertNil(shortcut.shortcut)
        XCTAssertFalse(shortcut.isActive)
        XCTAssertTrue(shortcut.choose(new))
        XCTAssertTrue(shortcut.isActive)

        let restarted = OverlayShortcut(defaults: defaults) { _ in NSObject() }
        XCTAssertEqual(restarted.shortcut, new)
        XCTAssertTrue(restarted.isActive)
        restarted.remove()
        XCTAssertFalse(restarted.isActive)
        XCTAssertNil(OverlayShortcut(defaults: defaults) { _ in NSObject() }.shortcut)
    }

    func testKeepsTheOldOneIfTheNewOneIsRefused() throws {
        let old = try XCTUnwrap(Shortcut(keyCode: 40, modifiers: .command, key: "K"))
        let new = try XCTUnwrap(Shortcut(keyCode: 38, modifiers: .command, key: "J"))
        let defaults = try makeDefaults()
        let shortcut = OverlayShortcut(defaults: defaults) { $0 == old ? NSObject() : nil }
        XCTAssertTrue(shortcut.choose(old))
        XCTAssertFalse(shortcut.choose(new))
        XCTAssertEqual(shortcut.shortcut, old)
        XCTAssertTrue(shortcut.isActive)

        let refused = OverlayShortcut(defaults: defaults) { _ in nil }
        XCTAssertEqual(refused.shortcut, old)
        XCTAssertEqual(refused.keys, "⌘K (nicht verfügbar)")
        XCTAssertFalse(refused.isActive)
    }

    func testMacOSAcceptsAShortcut() throws {
        let shortcut = try XCTUnwrap(Shortcut(keyCode: 40, modifiers: [.control, .option, .shift, .command], key: "K"))
        XCTAssertNotNil(HotKey(shortcut) {})
        XCTAssertNotNil(HotKey(shortcut) {}, "the first one was not given back")
    }

    func testRecordsOnceTheKeysAreReleased() throws {
        let shortcut = OverlayShortcut(defaults: try makeDefaults()) { _ in NSObject() }
        let recorder = ShortcutRecorder(shortcut: shortcut)
        recorder.flagsChanged(with: try event(.flagsChanged, 55, .command))
        XCTAssertEqual(recorder.keysLabel.stringValue, "⌘")
        XCTAssertTrue(recorder.performKeyEquivalent(with: try event(40, .command, "k")))
        XCTAssertEqual(recorder.keysLabel.stringValue, "⌘K")
        XCTAssertNil(shortcut.shortcut)
        // With ⌘ there is no keyUp.
        recorder.flagsChanged(with: try event(.flagsChanged, 55))
        XCTAssertEqual(shortcut.shortcut?.title, "⌘K")
        XCTAssertEqual(recorder.hintLabel.stringValue, ShortcutRecording.savedHint)

        recorder.keyDown(with: try event(97))
        XCTAssertEqual(shortcut.shortcut?.title, "⌘K")
        recorder.keyUp(with: try event(.keyUp, 97))
        XCTAssertEqual(shortcut.shortcut?.title, "F6")
    }

    func testRecorderExplainsWhatDoesNotWork() throws {
        let shortcut = OverlayShortcut(defaults: try makeDefaults()) { _ in nil }
        let recorder = ShortcutRecorder(shortcut: shortcut)
        recorder.keyDown(with: try event(40, [], "k"))
        recorder.keyUp(with: try event(.keyUp, 40, [], "k"))
        XCTAssertEqual(recorder.hintLabel.stringValue, ShortcutRecording.invalidHint)
        recorder.keyDown(with: try event(97))
        recorder.keyUp(with: try event(.keyUp, 97))
        XCTAssertEqual(recorder.hintLabel.stringValue, ShortcutRecording.refusedHint)
        XCTAssertNil(shortcut.shortcut)
    }

    func testDeleteRemovesAndEscapeCloses() throws {
        let shortcut = OverlayShortcut(defaults: try makeDefaults()) { _ in NSObject() }
        XCTAssertTrue(shortcut.choose(try XCTUnwrap(Shortcut(keyCode: 40, modifiers: .command, key: "K"))))
        let recorder = ShortcutRecorder(shortcut: shortcut)
        var closed = 0
        recorder.onClose = { closed += 1 }
        recorder.keyDown(with: try event(53))
        XCTAssertEqual(closed, 1)
        XCTAssertNotNil(shortcut.shortcut)
        recorder.keyDown(with: try event(51))
        XCTAssertNil(shortcut.shortcut)
        XCTAssertEqual(recorder.keysLabel.stringValue, "Keine")
        XCTAssertEqual(closed, 1)
    }

    func testTheOldShortcutPausesWhileRecording() throws {
        weak var registration: NSObject?
        let shortcut = OverlayShortcut(defaults: try makeDefaults()) { _ in
            let new = NSObject()
            registration = new
            return new
        }
        XCTAssertTrue(shortcut.choose(try XCTUnwrap(Shortcut(keyCode: 40, modifiers: .command, key: "K"))))
        XCTAssertNotNil(registration)

        let recording = ShortcutRecording(shortcut: shortcut)
        XCTAssertNil(registration)
        XCTAssertEqual(recording.keys, "⌘K")
        XCTAssertEqual(recording.handle(try event(97)), .handled)
        recording.cancel()
        XCTAssertNotNil(registration)
        XCTAssertEqual(recording.keys, "⌘K")
        XCTAssertEqual(recording.handle(try event(.keyUp, 97)), .handled, "it was cancelled")

        let again = ShortcutRecording(shortcut: shortcut)
        XCTAssertEqual(again.handle(try event(53)), .done)
        XCTAssertNotNil(registration)

        let last = ShortcutRecording(shortcut: shortcut)
        XCTAssertEqual(last.handle(try event(97)), .handled)
        XCTAssertEqual(last.handle(try event(.keyUp, 97)), .chosen)
        XCTAssertNotNil(registration)
        XCTAssertEqual(shortcut.keys, "F6")
    }
}
