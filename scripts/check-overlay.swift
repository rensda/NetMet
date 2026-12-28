// Opens a full-screen window and checks that NetMet's overlay is in front of it, at the standard transparency,
// that the shortcut ⌃⌘K hides it and brings it back, and that a right click on it opens the panel.
// Usage: swift scripts/check-overlay.swift <png>
import AppKit

func fail(_ text: String) -> Never {
    print("Failed: \(text)")
    exit(1)
}

/// From front to back.
func windowsOnScreen() -> [[String: Any]] {
    CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
}

/// The transparency tells the overlay from the menu bar item.
func overlayIndex(in windows: [[String: Any]]) -> Int? {
    windows.firstIndex {
        $0[kCGWindowOwnerName as String] as? String == "NetMet" && abs(($0[kCGWindowAlpha as String] as? Double ?? 1) - 0.7) < 0.01
    }
}

func pressShortcut() {
    for isDown in [true, false] {
        guard let key = CGEvent(keyboardEventSource: nil, virtualKey: 40, keyDown: isDown) else { fail("cannot create a key press") }
        key.flags = [.maskControl, .maskCommand]
        key.post(tap: .cghidEventTap)
    }
}

func panelIsOpen() -> Bool {
    windowsOnScreen().contains {
        $0[kCGWindowOwnerName as String] as? String == "NetMet" && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow))
    }
}

func waitForOverlay(visible: Bool) {
    let end = Date() + 5
    while (overlayIndex(in: windowsOnScreen()) != nil) != visible {
        if Date() > end { fail("after the shortcut, the overlay is \(visible ? "not back" : "still there")") }
        RunLoop.current.run(until: Date() + 0.2)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
window.collectionBehavior = .fullScreenPrimary
window.backgroundColor = .systemTeal
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now() + 2) { window.toggleFullScreen(nil) }
DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
    guard window.styleMask.contains(.fullScreen), window.isOnActiveSpace else { fail("the test window is not in full screen") }
    let windows = windowsOnScreen()
    for window in windows {
        print(window[kCGWindowOwnerName as String] ?? "", window[kCGWindowLayer as String] ?? "", window[kCGWindowAlpha as String] ?? "", window[kCGWindowBounds as String] ?? "")
    }
    let overlay = overlayIndex(in: windows)
    let fullScreen = windows.firstIndex { $0[kCGWindowNumber as String] as? Int == window.windowNumber }
    guard let fullScreen else { fail("the test window is not on the screen") }
    guard let overlay else { fail("the overlay is not on the screen") }
    guard overlay < fullScreen else { fail("the overlay is behind the full-screen window") }
    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", CommandLine.arguments[1]]
    try? capture.run()
    capture.waitUntilExit()
    print("The overlay is in front of the full-screen window.")
    guard CGPreflightPostEventAccess() else {
        print("Not checked: the shortcut. macOS does not let this script press keys.")
        exit(ProcessInfo.processInfo.environment["CI"] == nil ? 0 : 1) // A check that does nothing must not pass a release.
    }
    pressShortcut()
    waitForOverlay(visible: false)
    pressShortcut()
    waitForOverlay(visible: true)
    print("The shortcut hides the overlay and brings it back.")
    let shown = windowsOnScreen()
    guard let index = overlayIndex(in: shown), let bounds = shown[index][kCGWindowBounds as String] as? NSDictionary,
          let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { fail("the overlay has no place") }
    for type in [CGEventType.rightMouseDown, .rightMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: frame.midX, y: frame.midY), mouseButton: .right)?.post(tap: .cghidEventTap)
        RunLoop.current.run(until: Date() + 0.1)
    }
    let end = Date() + 5
    while !panelIsOpen() {
        if Date() > end { fail("a right click on the overlay does not open the panel") }
        RunLoop.current.run(until: Date() + 0.2)
    }
    print("A right click on the overlay opens the panel.")
    exit(0)
}
app.run()
