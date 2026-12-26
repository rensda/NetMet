// Drags the first segment of NetMet's display to the end of the menu bar item and checks that NetMet remembers it.
// Then checks that a click still opens the menu. Usage: swift scripts/check-drag.swift <png>
import AppKit

let domain = "io.github.rensda.netmet"

func fail(_ text: String) -> Never {
    print("Failed: \(text)")
    exit(1)
}

func windows() -> [[String: Any]] {
    CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
}

func bounds(_ window: [String: Any]) -> CGRect {
    (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .null
}

func isNetMet(_ window: [String: Any]) -> Bool { window[kCGWindowOwnerName as String] as? String == "NetMet" }

/// From accessibility, because since macOS 26 the window in the menu bar can belong to another process.
func statusItemFrame() -> CGRect? {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: domain).first else { fail("NetMet is not running") }
    func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    let element = AXUIElementCreateApplication(app.processIdentifier)
    if let bar = value(element, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
       let item = (value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement])?.first,
       let position = value(item, kAXPositionAttribute), let size = value(item, kAXSizeAttribute) {
        var frame = CGRect.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin)
        AXValueGetValue(size as! AXValue, .cgSize, &frame.size)
        return frame
    }
    // The item is as high as the menu bar and at the top.
    return windows().filter(isNetMet).map(bounds).first { $0.minY < 5 && $0.height < 60 && $0.width > 60 }
}

func post(_ type: CGEventType, _ point: CGPoint) {
    guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { fail("cannot create a mouse event") }
    event.post(tap: .cghidEventTap)
}

func storedOrder() -> [String]? {
    CFPreferencesAppSynchronize(domain as CFString)
    return CFPreferencesCopyAppValue("segmentOrder" as CFString, domain as CFString) as? [String]
}

func menuIsOpen() -> Bool {
    windows().contains { isNetMet($0) && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow)) }
}

guard CGPreflightPostEventAccess() else {
    print("Not checked: dragging. macOS does not let this script use the mouse.")
    exit(0)
}
for window in windows() where isNetMet(window) || bounds(window).minY < 5 {
    print(window[kCGWindowOwnerName as String] ?? "", window[kCGWindowLayer as String] ?? "", bounds(window))
}
guard let frame = statusItemFrame() else { fail("NetMet is not in the menu bar") }
print("The display is at \(frame).")
guard storedOrder() == nil else { fail("there already is an order") }

let start = CGPoint(x: frame.minX + 25, y: frame.midY)
let end = CGPoint(x: frame.maxX - 5, y: frame.midY)
post(.mouseMoved, start)
usleep(300_000)
post(.leftMouseDown, start)
for step in 1...20 {
    usleep(50_000)
    post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * CGFloat(step) / 20, y: start.y))
}
usleep(500_000)
let capture = Process()
capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
capture.arguments = ["-x", "-R", "\(Int(frame.minX) - 20),0,\(Int(frame.width) + 40),\(Int(frame.maxY) + 6)", CommandLine.arguments[1]]
try? capture.run()
capture.waitUntilExit()
post(.leftMouseUp, end)
usleep(1_000_000)
guard !menuIsOpen() else { fail("dragging opened the menu") }
guard let order = storedOrder() else { fail("NetMet did not remember an order") }
print("Order: \(order)")
// The power is the last one that is shown. Hidden segments can come behind it.
guard let power = order.firstIndex(of: "power"), let network = order.firstIndex(of: "network"), network > power else { fail("the bandwidth is not at the end") }

// Twice, because the first menu must leave the item as it was.
for _ in 1...2 {
    post(.leftMouseDown, start)
    usleep(80_000)
    post(.leftMouseUp, start)
    usleep(1_500_000)
    guard menuIsOpen() else {
        windows().filter(isNetMet).forEach { print($0) }
        fail("a click does not open the menu")
    }
    for isDown in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: isDown)?.post(tap: .cghidEventTap) } // Escape
    usleep(1_000_000)
    guard !menuIsOpen() else { fail("the menu stays open") }
}
guard storedOrder() == order else { fail("a click changed the order") }
print("The segments can be dragged, and a click opens the menu.")
