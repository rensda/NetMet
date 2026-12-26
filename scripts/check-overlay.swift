// Opens a full-screen window and checks that NetMet's overlay is in front of it, at the standard transparency.
// Usage: swift scripts/check-overlay.swift <png>
import AppKit

func fail(_ text: String) -> Never {
    print("Failed: \(text)")
    exit(1)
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
    // From front to back.
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    for window in windows {
        print(window[kCGWindowOwnerName as String] ?? "", window[kCGWindowLayer as String] ?? "", window[kCGWindowAlpha as String] ?? "", window[kCGWindowBounds as String] ?? "")
    }
    // The transparency tells the overlay from the menu bar item.
    let overlay = windows.firstIndex {
        $0[kCGWindowOwnerName as String] as? String == "NetMet" && abs(($0[kCGWindowAlpha as String] as? Double ?? 1) - 0.7) < 0.01
    }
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
    exit(0)
}
app.run()
