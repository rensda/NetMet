// Takes pictures of all pages of NetMet's panel, which must be open, records a shortcut in it, changes its size and pins it. Usage: swift scripts/check-panel.swift <folder>
import AppKit

func fail(_ text: String) -> Never {
    print("Failed: \(text)")
    exit(1)
}

/// A pinned panel is further back.
func panel() -> CGRect? {
    let levels = [CGWindowLevelForKey(.popUpMenuWindow), CGWindowLevelForKey(.floatingWindow)].map { Int($0) }
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.first {
        $0[kCGWindowOwnerName as String] as? String == "NetMet" && levels.contains($0[kCGWindowLayer as String] as? Int ?? 0)
    }.flatMap { $0[kCGWindowBounds as String] as? NSDictionary }.flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
}

func capture(_ name: String, _ frame: CGRect) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    // With the shadow.
    let area = frame.insetBy(dx: -40, dy: -40).intersection(CGDisplayBounds(CGMainDisplayID()))
    process.arguments = ["-x", "-R", "\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))", "\(CommandLine.arguments[1])/\(name).png"]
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
// The two views of the network, on the first tab.
click(CGPoint(x: frame.minX + 50, y: frame.minY + 50))
for (view, x) in [("quality", 240.0), ("bandwidth", 168)] {
    click(CGPoint(x: frame.minX + x, y: frame.minY + 128))
    let domain = "io.github.rensda.netmet" as CFString
    CFPreferencesAppSynchronize(domain)
    guard CFPreferencesCopyAppValue("networkView" as CFString, domain) as? String == view else { fail("the panel did not switch between bandwidth and quality") }
    if view == "quality" { capture("network-quality", frame) }
}
click(CGPoint(x: frame.minX + 290, y: frame.minY + 50))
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
// What is there of it comes from the files that build.yml has written.
chooseRange(5, "1440")
capture("cpu-24-hours", frame)
chooseRange(6, "10080")
capture("cpu-7-days", frame)
chooseRange(0, "1")

// The size of the panel.
let domain = "io.github.rensda.netmet" as CFString
func stored(_ key: String) -> Any? {
    CFPreferencesAppSynchronize(domain)
    return CFPreferencesCopyAppValue(key as CFString, domain)
}
func expect(_ expected: CGRect, _ text: String) {
    guard let now = panel(), abs(now.minX - expected.minX) <= 1, abs(now.minY - expected.minY) <= 1, abs(now.maxX - expected.maxX) <= 1, abs(now.maxY - expected.maxY) <= 1 else {
        fail("\(text): the panel is at \(String(describing: panel())) instead of \(expected)")
    }
}
func drag(from start: CGPoint, x: CGFloat, y: CGFloat) {
    func post(_ type: CGEventType, _ share: CGFloat) {
        let point = CGPoint(x: start.x + x * share, y: start.y + y * share)
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(50_000)
    }
    post(.mouseMoved, 0)
    post(.leftMouseDown, 0)
    for step in 1...5 { post(.leftMouseDragged, CGFloat(step) / 5) }
    post(.leftMouseUp, 1)
    usleep(500_000)
}
guard let screen = NSScreen.screens.first else { fail("there is no screen") }
// AppKit counts from the bottom of the screen.
let room = CGRect(x: screen.visibleFrame.minX, y: screen.frame.maxY - screen.visibleFrame.maxY, width: screen.visibleFrame.width, height: screen.visibleFrame.height)
// The grip is at the bottom, on the side with more space. The panel may cover the Dock.
let isLeft = frame.minX - room.minX > room.maxX - frame.maxX
let wider = min(120, (isLeft ? frame.minX - room.minX : room.maxX - frame.maxX) - 10).rounded(.down)
let higher = min(40, screen.frame.height - frame.maxY - 10).rounded(.down)
guard wider > 0, higher >= 0 else { fail("there is no space to enlarge the panel") }
let large = CGRect(x: frame.minX - (isLeft ? wider : 0), y: frame.minY, width: frame.width + wider, height: frame.height + higher)
func grip(_ frame: CGRect) -> CGPoint { CGPoint(x: isLeft ? frame.minX + 6 : frame.maxX - 6, y: frame.maxY - 6) }
drag(from: grip(frame), x: isLeft ? -wider : wider, y: higher)
expect(large, "after dragging the corner")
guard (stored("panelWidth") as? NSNumber)?.doubleValue == Double(large.width) else { fail("the panel did not store its width") }
capture("large", large)
// The button left of the one that quits, which ends 13 points before the edge.
let quitWidth = 38 + ("NetMet beenden" as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)]).width
func maximize(_ frame: CGRect) { click(CGPoint(x: frame.maxX - 13 - quitWidth - 24, y: frame.maxY - 23)) }
maximize(large)
expect(room, "maximized")
guard stored("panelMaximized") as? Bool == true else { fail("the panel did not store that it is maximized") }
capture("maximized", room)
maximize(room)
expect(large, "restored")
drag(from: grip(large), x: isLeft ? wider : -wider, y: -higher)
expect(frame, "after dragging the corner back")

// A pinned panel stays open when something else is clicked, here the wallpaper. With that click macOS also moves
// the windows of all programs out of the way, and back with the next one.
func clickElsewhere() {
    click(CGPoint(x: isLeft ? room.minX + 25 : room.maxX - 25, y: frame.midY))
    sleep(1)
}
func pin(_ frame: CGRect) { click(CGPoint(x: frame.maxX - 13 - quitWidth - 64, y: frame.maxY - 23)) }
pin(frame)
guard stored("panelPinned") as? Bool == true else { fail("the panel did not store that it is pinned") }
clickElsewhere()
expect(frame, "after a click elsewhere, pinned")
clickElsewhere()
expect(frame, "after another click elsewhere, pinned")
// Between the title of the chart and its time range there is nothing to click.
drag(from: CGPoint(x: frame.minX + 280, y: frame.minY + 128), x: isLeft ? -wider / 2 : wider / 2, y: 0)
guard let moved = panel(), moved.size == frame.size, abs(moved.minX - frame.minX) >= wider / 4 else { fail("the mouse did not move the pinned panel: \(String(describing: panel()))") }
print("The pinned panel moved to \(moved).")
capture("pinned", moved)
pin(moved)
guard stored("panelPinned") as? Bool == false else { fail("the panel did not store that it is no longer pinned") }
clickElsewhere()
guard panel() == nil else { fail("a click elsewhere did not close the panel") }
clickElsewhere()
// The next steps start with the standard size.
for key in ["panelWidth", "panelHeight", "panelMaximized", "panelPinned"] { CFPreferencesSetAppValue(key as CFString, nil, domain) }
CFPreferencesAppSynchronize(domain)
print("The panel shows all pages, records a shortcut, changes its size and stays open when it is pinned.")
