import AppKit
import IOKit.ps
import NetMetCore
import ServiceManagement
import Sparkle

/// What to do about the login item at launch.
enum LoginItemStep {
    case leave, remember, register, giveUp

    /// `registeredBuild` is the build that was last seen as a login item.
    init(status: SMAppService.Status, build: String?, registeredBuild: String?) {
        switch status {
        case .enabled:
            self = .remember
        case .requiresApproval:
            self = .leave // Switched off in System Settings.
        default:
            // Only an update can lose the registration. If this very build had
            // one, the user removed it with the minus button in System Settings.
            self = build != nil && build == registeredBuild ? .giveUp : .register
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let clock = ContinuousClock()
    private lazy var start = clock.now
    private static let startAtLoginKey = "startAtLogin"
    /// The build that was last seen as a login item.
    private static let loginItemBuildKey = "loginItemBuild"
    private var meter = RateMeter()
    private var diskMeter = RateMeter()
    private var cpuMeter = CPUMeter()
    private let memoryReader = MemoryReader()
    private let gpuReader = GPUReader()
    private let temperatureReader = TemperatureReader()
    private let powerReader = PowerReader()
    private var readings = Readings()
    private var timer: Timer?
    private let menu = NSMenu()
    private lazy var overlay = Overlay(menu: menu)
    private lazy var overlayShortcut = OverlayShortcut { [weak self] shortcut in
        HotKey(shortcut) { self?.toggleOverlay() }
    }
    private lazy var shortcutPanel = ShortcutPanel(shortcut: overlayShortcut)
    private var detailItems: [NSMenuItem] = []
    private var lastRefresh = 0.0
    private var segmentOrder = SegmentOrder(defaults: .standard)
    private let segmentDrag = SegmentDrag()
    private let adapterSelection = Selection(key: "hiddenAdapters")
    private let diskSelection = DiskSelection(key: "hiddenDisks")
    private var updater: SPUStandardUpdaterController?
    /// Version of an update that was found but not shown yet.
    private var pendingUpdate: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Only release builds carry the key that updates are checked against.
        if Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil {
            updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        }

        registerLoginItemIfWanted()

        menu.delegate = self
        // With a menu of its own, the status item would never pass on the mouse.
        statusItem.button?.target = self
        statusItem.button?.action = #selector(pressDisplay)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        segmentDrag.onHighlight = { [weak self] in self?.updateImage() }

        // The first use registers it with macOS.
        _ = overlayShortcut
        refresh()
        startTimer()
        watchPowerSource()
    }

    /// With little space next to the notch, macOS hides the menu bar item. Opening
    /// NetMet again shows the menu anyway, so that parts of it can be switched off.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        return false
    }

    /// The left mouse button drags a segment or, if the mouse stays where it is, opens the menu.
    @objc private func pressDisplay() {
        // Without a mouse, for example from VoiceOver, there is nothing to drag.
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown, !event.modifierFlags.contains(.control),
              let button = statusItem.button, let window = button.window, let image = button.image else { return openMenu() }
        // With this key, macOS moves the whole item.
        guard !event.modifierFlags.contains(.command) else { return }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        segmentDrag.start(slots: look.slots, imageLeft: frame.midX - image.size.width / 2) { [weak self] segment, left in
            self?.drag(segment, to: left)
        } onEnd: { [weak self] wasDragged in
            guard let self else { return }
            if wasDragged {
                segmentOrder.save()
            } else {
                // Waits until the button is done with the mouse.
                perform(#selector(openMenu), with: nil, afterDelay: 0)
            }
        }
    }

    private func drag(_ segment: Segment, to left: CGFloat) {
        let slots = look.slots
        guard let index = slots.firstIndex(where: { $0.segments.contains(segment) }) else { return }
        let order = segmentOrder.moving(from: index, to: SegmentSlot.target(of: index, left: left, in: slots), in: slots.map(\.segments))
        guard order != segmentOrder else { return }
        segmentOrder = order
        updateImage()
    }

    @objc private func openMenu() {
        // The click below must not get here again.
        guard statusItem.menu == nil else { return }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    /// Shows a plugged in cable at once, even at a slow refresh rate.
    private func watchPowerSource() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            // The source is attached to the main run loop below.
            MainActor.assumeIsolated { delegate.refreshPower() }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    private func refreshPower() {
        readings.power = powerReader.read()
        updateImage()
    }

    private func startTimer() {
        timer?.invalidate()
        let interval = RefreshRate.current.seconds
        // Readings taken at another rate would distort the graph.
        resetHistories()
        // The first reading comes early so that slow rates do not start with an empty display.
        let timer = Timer(fireAt: Date() + min(1, interval), interval: interval, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        timer.tolerance = interval / 10
        self.timer = timer
        // .common keeps the display live while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
    }

    private func resetHistories() {
        let interval = RefreshRate.current.seconds
        readings.history = RateHistory(interval: interval)
        readings.diskHistory = RateHistory(interval: interval)
        readings.loads = LoadHistories()
    }

    @objc private func refresh() {
        let elapsed = start.duration(to: clock.now).components
        let time = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        let rate = meter.update(counters: NetworkCounters.read(), time: time, isIncluded: adapterSelection.includes)
        // After sleep the old values no longer lead up to the new ones.
        if time - lastRefresh > max(5, 3 * RefreshRate.current.seconds) { resetHistories() }
        lastRefresh = time
        readings.history.append(rate)
        let disks = DiskCounters.read()
        if !disks.isEmpty {
            let hidden = diskSelection.hidden(among: Set(disks.keys))
            readings.diskHistory.append(diskMeter.update(counters: disks, time: time, isIncluded: { !hidden.contains($0) }))
        }

        readings.cpu = cpuMeter.update()
        readings.memory = memoryReader.read()
        readings.gpu = gpuReader.read()
        readings.temperatures = temperatureReader.read()
        readings.power = powerReader.read()
        readings.recordLoads()
        updateImage()
    }

    /// The display as it is set up right now.
    private var look: StatusImage {
        StatusImage(
            readings: readings, sections: Section.visible(), order: segmentOrder, badge: pendingUpdate != nil,
            design: .current, icons: .current, layout: .current, graph: .current, colors: .current, font: .current, size: .current, weight: .current,
            bandwidthUnit: .current, temperatureUnit: .current, videoMemoryUnit: .current
        )
    }

    private func updateImage() {
        let image = look
        let dragged = segmentDrag.dragged.flatMap { segment in image.slots.first { $0.segments.contains(segment) } }
        statusItem.button?.image = dragged.map { image.make().highlighting($0) } ?? image.make()
        overlay.update(image.make)
        updateDetails()
        statusItem.button?.setAccessibilityLabel(image.columns.flatMap(\.lines).map { "\($0.name) \($0.text)" }.joined(separator: ", "))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        detailItems = details.map { disabledItem($0) }
        detailItems.forEach { menu.addItem($0) }
        menu.addItem(.separator())

        menu.addItem(disabledItem("Netzwerkadapter"))
        let names = AdapterNames.read()
        let adapters = NetworkCounters.read().keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for id in adapters {
            let item = menu.addItem(withTitle: adapterTitle(id, name: names[id]), action: #selector(toggleAdapter), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            item.state = adapterSelection.includes(id) ? .on : .off
        }
        menu.addItem(.separator())

        menu.addItem(sectionsItem())
        if let disks = disksItem() { menu.addItem(disks) }
        let previews = DesignPreview.images(look: look)
        menu.addItem(submenu("Design", action: #selector(chooseDesign)) { (choice: Design, item) in item.image = previews[choice] })
        if Design.current != .text {
            menu.addItem(submenu("Icons", action: #selector(chooseIcons)) { (_: IconSet, _) in })
        }
        let traffic = submenu("Upload und Download", action: #selector(chooseLayout)) { (_: Layout, _) in }
        if let menu = traffic.submenu {
            menu.addItem(.separator())
            addChoices(to: menu, action: #selector(chooseBandwidthUnit)) { (_: BandwidthUnit, _) in }
        }
        menu.addItem(traffic)
        // This design has a curve behind every device instead.
        if Design.current != .tiles {
            menu.addItem(submenu("Graph", action: #selector(chooseGraph)) { (_: GraphStyle, _) in })
        }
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
        menu.addItem(submenu("Schriftgröße", action: #selector(chooseFontSize)) { (_: FontSize, _) in })
        menu.addItem(submenu("Schriftdicke", action: #selector(chooseFontWeight)) { (choice: FontWeight, item) in
            let font = FontStyle.current
            item.attributedTitle = NSAttributedString(string: choice.title, attributes: [.font: font.font(size: NSFont.systemFontSize, weight: choice)])
            // Few fonts have every weight. The check mark shows the one in use.
            item.isEnabled = font.has(choice)
            item.state = choice == font.available(.current) ? .on : .off
        })
        menu.addItem(overlayItem())
        menu.addItem(submenu("Temperatur", action: #selector(chooseTemperatureUnit)) { (_: TemperatureUnit, _) in })
        menu.addItem(submenu("VRAM", action: #selector(chooseVideoMemoryUnit)) { (_: VideoMemoryUnit, _) in })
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
        readings.details(temperatureUnit: .current)
    }

    /// Keeps the values at the top of the menu live while it is open.
    private func updateDetails() {
        guard !detailItems.isEmpty else { return }
        let details = details
        if details.count == detailItems.count {
            for (item, text) in zip(detailItems, details) { item.title = text }
        } else {
            detailItems.forEach { menu.removeItem($0) }
            detailItems = details.map { disabledItem($0) }
            for (index, item) in detailItems.enumerated() { menu.insertItem(item, at: index) }
        }
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func sectionsItem() -> NSMenuItem {
        let menu = NSMenu()
        let visible = Section.visible()
        for section in Section.allCases {
            let item = menu.addItem(withTitle: section.title, action: #selector(toggleSection), keyEquivalent: "")
            item.target = self
            item.representedObject = section.rawValue
            item.state = visible.contains(section) ? .on : .off
        }
        menu.addItem(.separator())
        menu.addItem(disabledItem("Reihenfolge: Segmente in der Anzeige mit der Maus ziehen"))
        // Without an action, macOS shows it as disabled.
        let reset = menu.addItem(withTitle: "Reihenfolge zurücksetzen", action: segmentOrder.segments == nil ? nil : #selector(resetSegmentOrder), keyEquivalent: "")
        reset.target = self
        let parent = NSMenuItem(title: "In der Menüleiste", action: nil, keyEquivalent: "")
        parent.submenu = menu
        return parent
    }

    private func disksItem() -> NSMenuItem? {
        let disks = DiskNames.read().sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }
        guard !disks.isEmpty else { return nil }
        let hidden = diskSelection.hidden(among: Set(disks.map { $0.key }))
        let menu = NSMenu()
        for (id, title) in disks {
            let item = menu.addItem(withTitle: title, action: #selector(toggleDisk), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            item.state = hidden.contains(id) ? .off : .on
        }
        let parent = NSMenuItem(title: "Festplatten", action: nil, keyEquivalent: "")
        parent.submenu = menu
        return parent
    }

    private func overlayItem() -> NSMenuItem {
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "Immer im Vordergrund anzeigen", action: #selector(toggleOverlay), keyEquivalent: "")
        item.target = self
        item.state = overlay.isEnabled ? .on : .off
        let slider = NSMenuItem()
        slider.view = TransparencySlider(value: overlay.transparency) { [overlay] in overlay.transparency = $0 }
        menu.addItem(slider)
        let keys = overlayShortcut.shortcut.map { "Tastenkombination: \($0.title)\(overlayShortcut.isActive ? "" : " (nicht verfügbar)") …" }
        menu.addItem(withTitle: keys ?? "Tastenkombination festlegen …", action: #selector(chooseOverlayShortcut), keyEquivalent: "").target = self
        let parent = NSMenuItem(title: "Overlay", action: nil, keyEquivalent: "")
        parent.submenu = menu
        return parent
    }

    @objc private func toggleOverlay() {
        overlay.isEnabled.toggle()
        updateImage()
    }

    @objc private func chooseOverlayShortcut() { shortcutPanel.show() }

    @objc private func toggleSection(_ sender: NSMenuItem) {
        guard let section = (sender.representedObject as? String).flatMap(Section.init) else { return }
        Section.toggle(section)
        updateImage()
    }

    @objc private func resetSegmentOrder() {
        segmentOrder = SegmentOrder()
        segmentOrder.save()
        updateImage()
    }

    @objc private func chooseRefreshRate(_ sender: NSMenuItem) {
        choose(RefreshRate.self, from: sender)
        startTimer()
    }

    @objc private func toggleAdapter(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        adapterSelection.toggle(id)
        // The old values include or lack this adapter's traffic.
        startTimer()
    }

    @objc private func toggleDisk(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        diskSelection.toggle(id, among: Set(DiskCounters.read().keys))
        startTimer()
    }

    /// Some names from macOS already contain the ID, such as "Ethernet Adapter (en3)".
    private func adapterTitle(_ id: String, name: String?) -> String {
        guard let name else { return id }
        return name.contains(id) ? name : "\(name) (\(id))"
    }

    private func submenu<Choice: MenuChoice>(_ title: String, action: Selector, decorate: (Choice, NSMenuItem) -> Void) -> NSMenuItem {
        let menu = NSMenu()
        // Otherwise macOS enables every item that has an action.
        menu.autoenablesItems = false
        addChoices(to: menu, action: action, decorate: decorate)
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = menu
        return parent
    }

    private func addChoices<Choice: MenuChoice>(to menu: NSMenu, action: Selector, decorate: (Choice, NSMenuItem) -> Void) {
        for choice in Choice.allCases {
            let item = menu.addItem(withTitle: choice.title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            item.state = choice == Choice.current ? .on : .off
            decorate(choice, item)
        }
    }

    @objc private func chooseDesign(_ sender: NSMenuItem) { choose(Design.self, from: sender) }
    @objc private func chooseIcons(_ sender: NSMenuItem) { choose(IconSet.self, from: sender) }
    @objc private func chooseLayout(_ sender: NSMenuItem) { choose(Layout.self, from: sender) }
    @objc private func chooseBandwidthUnit(_ sender: NSMenuItem) { choose(BandwidthUnit.self, from: sender) }
    @objc private func chooseGraph(_ sender: NSMenuItem) { choose(GraphStyle.self, from: sender) }
    @objc private func chooseColors(_ sender: NSMenuItem) { choose(ColorScheme.self, from: sender) }
    @objc private func chooseFont(_ sender: NSMenuItem) { choose(FontStyle.self, from: sender) }
    @objc private func chooseFontSize(_ sender: NSMenuItem) { choose(FontSize.self, from: sender) }
    @objc private func chooseFontWeight(_ sender: NSMenuItem) { choose(FontWeight.self, from: sender) }
    @objc private func chooseTemperatureUnit(_ sender: NSMenuItem) { choose(TemperatureUnit.self, from: sender) }
    @objc private func chooseVideoMemoryUnit(_ sender: NSMenuItem) { choose(VideoMemoryUnit.self, from: sender) }

    private func choose<Choice: MenuChoice>(_: Choice.Type, from item: NSMenuItem) {
        guard let choice = (item.representedObject as? String).flatMap(Choice.init) else { return }
        Choice.current = choice
        updateImage()
    }

    /// On by default. Registering again on launch repairs a registration that got
    /// lost in an update. What the user chose in System Settings is left alone.
    /// Copies outside an Applications folder usually get moved or deleted.
    private func registerLoginItemIfWanted() {
        let wanted = UserDefaults.standard.object(forKey: Self.startAtLoginKey) as? Bool ?? true
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent
        guard wanted, folder == "Applications" else { return }
        let step = LoginItemStep(status: SMAppService.mainApp.status, build: Self.build,
                                 registeredBuild: UserDefaults.standard.string(forKey: Self.loginItemBuildKey))
        switch step {
        case .leave:
            break
        case .remember:
            rememberLoginItem()
        case .giveUp:
            UserDefaults.standard.set(false, forKey: Self.startAtLoginKey)
        case .register:
            do {
                try SMAppService.mainApp.register()
                rememberLoginItem()
            } catch {
                NSLog("Could not register the login item: %@", error.localizedDescription)
            }
        }
    }

    private static var build: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    private func rememberLoginItem() {
        UserDefaults.standard.set(Self.build, forKey: Self.loginItemBuildKey)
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
                rememberLoginItem()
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
