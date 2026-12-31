// Takes pictures of all pages of NetMet's panel, which must be open, and records a shortcut in it. Usage: swift scripts/check-panel.swift <folder>
import AppKit

func fail(_ text: String) -> Never {
    print("Failed: \(text)")
    exit(1)
}

func panel() -> CGRect? {
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.first {
        $0[kCGWindowOwnerName as String] as? String == "NetMet" && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow))
    }.flatMap { $0[kCGWindowBounds as String] as? NSDictionary }.flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
}

func capture(_ name: String, _ frame: CGRect) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    // With the shadow.
    let area = frame.insetBy(dx: -40, dy: -40)
    process.arguments = ["-x", "-R", "\(Int(area.minX)),\(max(0, Int(area.minY))),\(Int(area.width)),\(Int(area.height))", "\(CommandLine.arguments[1])/\(name).png"]
    try? process.run()
    process.waitUntilExit()
}

func click(_ point: CGPoint) {
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(100_000)
    }
    usleep(500_000)
}

func press(_ key: CGKeyCode, _ flags: CGEventFlags = []) {
    for isDown in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        usleep(100_000)
    }
    usleep(500_000)
}

func storedShortcut() -> [String: Any]? {
    let domain = "io.github.rensda.netmet" as CFString
    CFPreferencesAppSynchronize(domain)
    return CFPreferencesCopyAppValue("overlayShortcut" as CFString, domain) as? [String: Any]
}

guard let frame = panel() else { fail("the panel is not open") }
print("The panel is at \(frame).")
guard CGDisplayBounds(CGMainDisplayID()).contains(frame) else { fail("the panel is not completely on the screen") }
capture("network", frame)
guard CGPreflightPostEventAccess() else {
    print("Not checked: the other pages. macOS does not let this script use the mouse.")
    exit(ProcessInfo.processInfo.environment["CI"] == nil ? 0 : 1) // A check that does nothing must not pass a release.
}
// The tools at the bottom, by the middle of their text.
for (name, x) in [("look", 62.0), ("units", 168), ("overlay", 267), ("system", 360)] {
    click(CGPoint(x: frame.minX + x, y: frame.maxY - 22))
    guard panel() == frame else { fail("a click in the panel closed it") }
    capture(name, frame)
    guard name == "overlay" else { continue }
    // The button at the right edge of the third row.
    let button = CGPoint(x: frame.maxX - 60, y: frame.minY + 299)
    click(button)
    capture("recording", frame)
    press(38, .maskControl) // Control and J.
    guard storedShortcut()?["keyCode"] as? Int == 38 else { fail("the panel did not record the shortcut") }
    capture("recorded", frame)
    click(button)
    press(53) // Escape only ends the recording.
    guard panel() == frame, storedShortcut() != nil else { fail("Escape did more than end the recording") }
    click(button)
    press(51) // Delete.
    guard storedShortcut() == nil else { fail("the panel did not remove the shortcut") }
}
// Back to the chart of the CPU, the third of five or six tabs, with the mouse in the grid.
click(CGPoint(x: frame.minX + 290, y: frame.minY + 50))
CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: frame.minX + 560, y: frame.minY + 300), mouseButton: .left)?.post(tap: .cghidEventTap)
usleep(500_000)
capture("cpu", frame)
// The two views of the CPU next to its title.
for (view, x) in [("cores", 167.0), ("total", 110)] {
    click(CGPoint(x: frame.minX + x, y: frame.minY + 128))
    let domain = "io.github.rensda.netmet" as CFString
    CFPreferencesAppSynchronize(domain)
    guard CFPreferencesCopyAppValue("cpuView" as CFString, domain) as? String == view else { fail("the panel did not switch between the CPU and its cores") }
    if view == "cores" { capture("cpu-cores", frame) }
}
// The list with the time ranges next to the refresh rate, which is still "Jede Sekunde".
func chooseRange(_ row: Int, _ minutes: String) {
    click(CGPoint(x: frame.minX + 460, y: frame.minY + 128))
    if row > 0 { capture("ranges", frame) }
    click(CGPoint(x: frame.minX + 400, y: frame.minY + 163 + 24 * CGFloat(row)))
    let domain = "io.github.rensda.netmet" as CFString
    CFPreferencesAppSynchronize(domain)
    guard CFPreferencesCopyAppValue("timeRange" as CFString, domain) as? String == minutes else { fail("the panel did not change its time range") }
}
chooseRange(1, "5")
capture("cpu-5-minutes", frame)
chooseRange(0, "1")
print("The panel shows all pages and records a shortcut.")
