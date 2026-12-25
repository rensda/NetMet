import AppKit
import NetMetCore
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let loginItem = NSMenuItem(title: "Bei Anmeldung starten", action: #selector(toggleLoginItem), keyEquivalent: "")
    private let clock = ContinuousClock()
    private lazy var start = clock.now
    private var meter = RateMeter()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "NetMet beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        refresh()
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        timer.tolerance = 0.1
        // .common keeps the display live while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func refresh() {
        let elapsed = start.duration(to: clock.now).components
        let time = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        let rate = meter.update(counters: NetworkCounters.read(), time: time)
        let upload = RateFormatter.string(rate.upload)
        let download = RateFormatter.string(rate.download)
        statusItem.button?.image = StatusImage.make(upload: upload, download: download)
        statusItem.button?.setAccessibilityLabel("Download \(download), Upload \(upload)")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }
}

/// Two right-aligned lines: upload above download.
enum StatusImage {
    private static let size = NSSize(width: 64, height: 22)
    private static let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
        .foregroundColor: NSColor.black,
    ]

    static func make(upload: String, download: String) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            draw(arrow: "↑", text: upload, y: 11)
            draw(arrow: "↓", text: download, y: 0)
            return true
        }
        // macOS colors template images to match the menu bar.
        image.isTemplate = true
        return image
    }

    private static func draw(arrow: String, text: String, y: CGFloat) {
        (arrow as NSString).draw(at: NSPoint(x: 0, y: y), withAttributes: attributes)
        let width = (text as NSString).size(withAttributes: attributes).width
        (text as NSString).draw(at: NSPoint(x: size.width - width, y: y), withAttributes: attributes)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
