import AppKit
import NetMetCore
import ServiceManagement
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let clock = ContinuousClock()
    private lazy var start = clock.now
    private var meter = RateMeter()
    private let selection = AdapterSelection()
    private var updater: SPUStandardUpdaterController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Only release builds carry the key that updates are checked against.
        if Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil {
            updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        }

        enableLoginItemOnFirstLaunch()

        let menu = NSMenu()
        menu.delegate = self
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
        let rate = meter.update(counters: selection.filter(NetworkCounters.read()), time: time)
        let upload = RateFormatter.string(rate.upload)
        let download = RateFormatter.string(rate.download)
        statusItem.button?.image = StatusImage.make(upload: upload, download: download)
        statusItem.button?.setAccessibilityLabel("Download \(download), Upload \(upload)")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let title = NSMenuItem(title: "Netzwerkadapter", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        let names = AdapterNames.read()
        let adapters = NetworkCounters.read().keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for id in adapters {
            let item = menu.addItem(withTitle: names[id].map { "\($0) (\(id))" } ?? id, action: #selector(toggleAdapter), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            item.state = selection.includes(id) ? .on : .off
        }
        menu.addItem(.separator())

        let loginItem = menu.addItem(withTitle: "Bei Anmeldung starten", action: #selector(toggleLoginItem), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        if let updater {
            let item = menu.addItem(withTitle: "Nach Updates suchen …", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
            item.target = updater
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "NetMet beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func toggleAdapter(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        selection.toggle(id)
    }

    /// Runs once, so unchecking the menu item later sticks. Copies outside an
    /// Applications folder are skipped because they usually get moved or deleted.
    private func enableLoginItemOnFirstLaunch() {
        let key = "didEnableLoginItem"
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent
        guard folder == "Applications", !UserDefaults.standard.bool(forKey: key) else { return }
        do {
            try SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: key)
        } catch {
            NSLog("Could not enable the login item: %@", error.localizedDescription)
        }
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

@main
@MainActor
enum NetMetApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
