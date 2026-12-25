import AppKit
import NetMetCore
import ServiceManagement
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, SPUStandardUserDriverDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let clock = ContinuousClock()
    private lazy var start = clock.now
    private static let showGraphKey = "showGraph"
    private static let startAtLoginKey = "startAtLogin"
    private var meter = RateMeter()
    private var history = RateHistory()
    private var lastRefresh = 0.0
    private let selection = AdapterSelection()
    private var updater: SPUStandardUpdaterController?
    /// Version of an update that was found but not shown yet.
    private var pendingUpdate: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Only release builds carry the key that updates are checked against.
        if Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil {
            updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        }

        registerLoginItemIfWanted()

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
        // After sleep the old values are no longer the last 60 seconds.
        if time - lastRefresh > 5 { history = RateHistory() }
        lastRefresh = time
        history.append(rate)
        updateImage()
    }

    private func updateImage() {
        let rate = history.rates.last ?? .zero
        let peak = history.recentPeak
        let upload = RateFormatter.string(rate.upload, peak: peak.upload)
        let download = RateFormatter.string(rate.download, peak: peak.download)
        let showGraph = UserDefaults.standard.bool(forKey: Self.showGraphKey)
        statusItem.button?.image = StatusImage.make(upload: upload, download: download, graph: showGraph ? history.rates : nil, badge: pendingUpdate != nil)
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
            let item = menu.addItem(withTitle: title(of: id, name: names[id]), action: #selector(toggleAdapter), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            item.state = selection.includes(id) ? .on : .off
        }
        menu.addItem(.separator())

        let graphItem = menu.addItem(withTitle: "Livegraph anzeigen", action: #selector(toggleGraph), keyEquivalent: "")
        graphItem.target = self
        graphItem.state = UserDefaults.standard.bool(forKey: Self.showGraphKey) ? .on : .off
        let loginItem = menu.addItem(withTitle: "Bei Anmeldung starten", action: #selector(toggleLoginItem), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        if let updater {
            let item = menu.addItem(withTitle: pendingUpdate.map { "Update \($0) installieren …" } ?? "Nach Updates suchen …", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
            item.target = updater
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "NetMet beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func toggleAdapter(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        selection.toggle(id)
        // The old values include or lack this adapter's traffic.
        history = RateHistory()
    }

    /// Some names from macOS already contain the ID, such as "Ethernet Adapter (en3)".
    private func title(of id: String, name: String?) -> String {
        guard let name else { return id }
        return name.contains(id) ? name : "\(name) (\(id))"
    }

    @objc private func toggleGraph() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: Self.showGraphKey), forKey: Self.showGraphKey)
        updateImage()
    }

    /// On by default. Registering again on launch repairs a registration that got
    /// lost, for example in an update. If the user switched NetMet off in System
    /// Settings the status is .requiresApproval, and that choice is left alone.
    /// Copies outside an Applications folder usually get moved or deleted.
    private func registerLoginItemIfWanted() {
        let wanted = UserDefaults.standard.object(forKey: Self.startAtLoginKey) as? Bool ?? true
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent
        let status = SMAppService.mainApp.status
        guard wanted, folder == "Applications", status != .enabled, status != .requiresApproval else { return }
        do {
            try SMAppService.mainApp.register()
        } catch {
            NSLog("Could not register the login item: %@", error.localizedDescription)
        }
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
                UserDefaults.standard.set(false, forKey: Self.startAtLoginKey)
            case .requiresApproval:
                // Only the user can switch it back on, in System Settings.
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                UserDefaults.standard.set(true, forKey: Self.startAtLoginKey)
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }

    // MARK: Updates found in the background

    // Without this, Sparkle opens its window behind other apps, where it is easy
    // to miss because NetMet has no Dock icon. Instead a dot appears in the menu bar.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        pendingUpdate = handleShowingUpdate ? nil : update.displayVersionString
        updateImage()
    }

    func standardUserDriverWillFinishUpdateSession() {
        pendingUpdate = nil
        updateImage()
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
