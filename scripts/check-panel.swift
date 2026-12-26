// Takes pictures of all pages of NetMet's panel, which must be open. Usage: swift scripts/check-panel.swift <folder>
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

guard let frame = panel() else { fail("the panel is not open") }
print("The panel is at \(frame).")
guard CGDisplayBounds(CGMainDisplayID()).contains(frame) else { fail("the panel is not completely on the screen") }
capture("network", frame)
guard CGPreflightPostEventAccess() else {
    print("Not checked: the other pages. macOS does not let this script use the mouse.")
    exit(0)
}
// The tools at the bottom, by the middle of their text.
for (name, x) in [("look", 62.0), ("units", 168), ("overlay", 267), ("system", 360)] {
    click(CGPoint(x: frame.minX + x, y: frame.maxY - 22))
    guard panel() == frame else { fail("a click in the panel closed it") }
    capture(name, frame)
}
// Back to the chart of the CPU, the third of five or six tabs, with the mouse in the grid.
click(CGPoint(x: frame.minX + 290, y: frame.minY + 50))
CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: frame.minX + 560, y: frame.minY + 300), mouseButton: .left)?.post(tap: .cghidEventTap)
usleep(500_000)
capture("cpu", frame)
print("The panel shows all pages.")
