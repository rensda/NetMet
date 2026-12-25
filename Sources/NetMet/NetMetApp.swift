import AppKit
import NetMetCore
import ServiceManagement
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let clock = ContinuousClock()
    private lazy var start = clock.now
    private static let startAtLoginKey = "startAtLogin"
    private var meter = RateMeter()
    private var cpuMeter = CPUMeter()
    private let memoryReader = MemoryReader()
    private let powerReader = PowerReader()
    private var readings = Readings()
    private var timer: Timer?
    private var lastRefresh = 0.0
    private let selection = AdapterSelection()
    private var updater: SPUStandardUpdaterController?
    /// Version of an update that was found but not shown yet.
    private var pendingUpdate: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Only release builds carry the key that updates are checked against.
        if Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil {
            updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        }

        registerLoginItemIfWanted()

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        startTimer()
    }

    private func startTimer() {
        timer?.invalidate()
        let interval = RefreshRate.current.seconds
        // Readings taken at another rate would distort the graph.
        readings.history = RateHistory(interval: interval)
        refresh()
        let timer = Timer(timeInterval: interval, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        timer.tolerance = interval / 10
        self.timer = timer
        // .common keeps the display live while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func refresh() {
        let elapsed = start.duration(to: clock.now).components
        let time = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        let rate = meter.update(counters: selection.filter(NetworkCounters.read()), time: time)
        // After sleep the old values no longer lead up to the new ones.
        let interval = RefreshRate.current.seconds
        if time - lastRefresh > max(5, 3 * interval) { readings.history = RateHistory(interval: interval) }
        lastRefresh = time
        readings.history.append(rate)

        readings.cpu = cpuMeter.update()
        readings.memory = memoryReader.read()
        readings.power = powerReader.read()
        updateImage()
    }

    private func updateImage() {
        let image = StatusImage(
            readings: readings, sections: Section.visible, badge: pendingUpdate != nil,
            layout: .current, graph: .current, colors: .current, font: .current
        )
        statusItem.button?.image = image.make()
        statusItem.button?.setAccessibilityLabel(image.columns.flatMap(\.lines).map { "\($0.name) \($0.text)" }.joined(separator: ", "))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        for text in details { menu.addItem(disabledItem(text)) }
        menu.addItem(.separator())

        menu.addItem(disabledItem("Netzwerkadapter"))
        let names = AdapterNames.read()
        let adapters = NetworkCounters.read().keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for id in adapters {
            let item = menu.addItem(withTitle: adapterTitle(id, name: names[id]), action: #selector(toggleAdapter), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            item.state = selection.includes(id) ? .on : .off
        }
        menu.addItem(.separator())

        menu.addItem(sectionsItem())
        menu.addItem(submenu("Upload und Download", action: #selector(chooseLayout)) { (_: Layout, _) in })
        menu.addItem(submenu("Graph", action: #selector(chooseGraph)) { (_: GraphStyle, _) in })
        menu.addItem(submenu("Farbe", action: #selector(chooseColors)) { (choice: ColorScheme, item) in
            guard choice != .automatic else { return }
            item.image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
                NSBezierPath(ovalIn: rect).addClip()
                choice.primary.setFill()
                rect.fill()
                choice.secondary.setFill()
                NSRect(x: rect.midX, y: rect.minY, width: rect.width / 2, height: rect.height).fill()
                return true
            }
        })
        menu.addItem(submenu("Schrift", action: #selector(chooseFont)) { (choice: FontStyle, item) in
            item.attributedTitle = NSAttributedString(string: choice.title, attributes: [.font: choice.font(size: NSFont.systemFontSize)])
        })
        menu.addItem(submenu("Aktualisierung", action: #selector(chooseRefreshRate)) { (_: RefreshRate, _) in })
        menu.addItem(.separator())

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

    /// Values that are too long for the menu bar.
    private var details: [String] {
        var lines: [String] = []
        if let cpu = readings.cpu {
            lines.append("CPU: \(Int((cpu * 100).rounded())) %")
        }
        if let memory = readings.memory {
            let used = ByteCountFormatter.string(fromByteCount: Int64(memory.used), countStyle: .memory)
            let total = ByteCountFormatter.string(fromByteCount: Int64(memory.total), countStyle: .memory)
            lines.append("RAM: \(used) von \(total)")
        }
        guard let power = readings.power else { return lines + ["Strom: auf diesem Mac nicht messbar"] }
        if let system = power.system {
            lines.append("Verbrauch: \(WattFormatter.string(system))")
        }
        if power.isConnected {
            let input = power.input.map { WattFormatter.string($0) } ?? "angeschlossen"
            lines.append("Netzteil: \(input)" + (power.adapterRating.map { " von maximal \($0) W" } ?? ""))
        }
        if let battery = power.battery {
            lines.append(battery > 0.05 ? "Akku lädt mit \(WattFormatter.string(battery))"
                : battery < -0.05 ? "Akku gibt \(WattFormatter.string(-battery)) ab" : "Akku lädt nicht")
        }
        return lines
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func sectionsItem() -> NSMenuItem {
        let menu = NSMenu()
        for section in Section.allCases {
            let item = menu.addItem(withTitle: section.title, action: #selector(toggleSection), keyEquivalent: "")
            item.target = self
            item.representedObject = section.rawValue
            item.state = Section.visible.contains(section) ? .on : .off
        }
        let parent = NSMenuItem(title: "In der Menüleiste", action: nil, keyEquivalent: "")
        parent.submenu = menu
        return parent
    }

    @objc private func toggleSection(_ sender: NSMenuItem) {
        guard let section = (sender.representedObject as? String).flatMap(Section.init) else { return }
        Section.toggle(section)
        updateImage()
    }

    @objc private func chooseRefreshRate(_ sender: NSMenuItem) {
        choose(RefreshRate.self, from: sender)
        startTimer()
    }

    @objc private func toggleAdapter(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        selection.toggle(id)
        // The old values include or lack this adapter's traffic.
        readings.history = RateHistory(interval: RefreshRate.current.seconds)
    }

    /// Some names from macOS already contain the ID, such as "Ethernet Adapter (en3)".
    private func adapterTitle(_ id: String, name: String?) -> String {
        guard let name else { return id }
        return name.contains(id) ? name : "\(name) (\(id))"
    }

    private func submenu<Choice: MenuChoice>(_ title: String, action: Selector, decorate: (Choice, NSMenuItem) -> Void) -> NSMenuItem {
        let menu = NSMenu()
        for choice in Choice.allCases {
            let item = menu.addItem(withTitle: choice.title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            item.state = choice == Choice.current ? .on : .off
            decorate(choice, item)
        }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = menu
        return parent
    }

    @objc private func chooseLayout(_ sender: NSMenuItem) { choose(Layout.self, from: sender) }
    @objc private func chooseGraph(_ sender: NSMenuItem) { choose(GraphStyle.self, from: sender) }
    @objc private func chooseColors(_ sender: NSMenuItem) { choose(ColorScheme.self, from: sender) }
    @objc private func chooseFont(_ sender: NSMenuItem) { choose(FontStyle.self, from: sender) }

    private func choose<Choice: MenuChoice>(_: Choice.Type, from item: NSMenuItem) {
        guard let choice = (item.representedObject as? String).flatMap(Choice.init) else { return }
        Choice.current = choice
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

    // MARK: Updates

    /// Sparkle counts a failed check as done and waits a day. At login the network
    /// is often not up yet, so try again sooner.
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        guard updateCheck == .updatesInBackground, let error = error as NSError?,
              error.domain == SUSparkleErrorDomain, error.code == Int(SUError.downloadError.rawValue) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak updater] in
            guard let updater, !updater.sessionInProgress else { return }
            updater.checkForUpdatesInBackground()
        }
    }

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
