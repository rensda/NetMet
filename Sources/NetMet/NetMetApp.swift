import AppKit
import IOKit.ps
import NetMetCore
import ServiceManagement
import Sparkle
import UniformTypeIdentifiers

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
final class AppDelegate: NSObject, NSApplicationDelegate, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let clock = ContinuousClock()
    private lazy var start = clock.now
    private static let startAtLoginKey = "startAtLogin"
    /// The build that was last seen as a login item.
    private static let loginItemBuildKey = "loginItemBuild"
    private var meter = RateMeter()
    private var diskMeter = RateMeter()
    private var linkMeter = LinkMeter()
    private var linkCounters: [String: LinkCounters] = [:]
    private var linkSpeeds: [String: LinkSpeed] = [:]
    private let wifiReader = WiFiReader()
    private var cpuMeter = CPUMeter()
    private var coreMeter = CoreMeter()
    private let memoryReader = MemoryReader()
    private let gpuReader = GPUReader()
    private let temperatureReader = TemperatureReader()
    private let powerReader = PowerReader()
    private let fanReader = FanReader()
    private let driveReader = DriveHealthReader()
    private var readings = Readings()
    private var timer: Timer?
    /// The same values as in `readings`, but always for the longest time that the panel can show.
    private var panelHistory = PanelHistory(range: .sixty)
    /// The last seven days, which also survive a restart.
    private var longHistory = LongHistory()
    private let historyFile = HistoryFile(folder: HistoryFile.standardFolder)
    private let panel = PanelWindow()
    private let overlay = Overlay()
    private lazy var overlayShortcut = OverlayShortcut { [weak self] shortcut in
        HotKey(shortcut) { self?.toggleOverlay() }
    }
    private var adapterNames: [String: String] = [:]
    private var diskNames: [String: DiskName] = [:]
    /// What was connected when the names were read.
    private var connectedAdapters: Set<String> = []
    private var connectedDisks: Set<String> = []
    private lazy var chip = Self.readChip()
    private var lastRefresh = 0.0
    private var lastDriveReading = -Double.infinity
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

        statusItem.button?.target = self
        statusItem.button?.action = #selector(pressDisplay)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        segmentDrag.onHighlight = { [weak self] in self?.updateImage() }
        panel.view.onAction = { [weak self] in self?.perform($0) }
        panel.onOpen = { [weak self] in
            self?.readNames()
            self?.readDrives()
            self?.updatePanel()
        }
        panel.onClose = { [weak self] in self?.statusItem.button?.highlight(false) }
        overlay.onClick = { [weak self] isSecondary in
            guard let self else { return }
            // The left button also moves the overlay, which is no reason to close a pinned panel.
            if !isSecondary { return panel.turnAway() }
            if panel.isOpen { return panel.close() }
            panel.open(at: overlay.panel.frame, on: overlay.panel.screen)
        }

        // The first use registers it with macOS.
        _ = overlayShortcut
        refresh()
        resetHistories()
        loadHistory()
        startTimer()
        watchPowerSource()
        watchVolumes()
    }

    /// An update can lose the registration, so the next build could not tell whether the user has removed the login item.
    /// Without the app, for example in the Trash, its status says nothing.
    func applicationWillTerminate(_ notification: Notification) {
        if let minute = longHistory.finish() { store(minute) }
        guard wantsLoginItem, FileManager.default.fileExists(atPath: Bundle.main.bundlePath), loginItemStep == .giveUp else { return }
        UserDefaults.standard.set(false, forKey: Self.startAtLoginKey)
    }

    /// With little space next to the notch, macOS hides the menu bar item. Opening
    /// NetMet again shows the panel anyway, so that parts of it can be switched off.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let isVisible = statusItem.button?.window?.occlusionState.contains(.visible) == true
        if let frame = statusItemFrame, isVisible {
            panel.open(at: frame, on: screen(at: NSPoint(x: frame.midX, y: frame.midY)))
        } else {
            panel.open(at: nil, on: screen(at: NSEvent.mouseLocation))
        }
        return false
    }

    /// The left mouse button drags a segment or, if the mouse stays where it is, opens or closes the panel.
    @objc private func pressDisplay() {
        // Without a mouse, for example from VoiceOver, there is nothing to drag.
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .rightMouseDown else { return togglePanel() }
        // This click can have closed the panel already.
        let wasOpen = panel.isOpen || event.timestamp <= panel.closedAt + 0.05
        guard event.type == .leftMouseDown, !event.modifierFlags.contains(.control), let frame = statusItemFrame, let image = statusItem.button?.image else {
            return wasOpen ? panel.close() : openPanel()
        }
        // With this key, macOS moves the whole item.
        guard !event.modifierFlags.contains(.command) else { return }
        segmentDrag.start(slots: look.slots, imageLeft: frame.midX - image.size.width / 2) { [weak self] segment, left in
            self?.drag(segment, to: left)
        } onEnd: { [weak self] wasDragged in
            guard let self else { return }
            if wasDragged {
                segmentOrder.save()
            } else if wasOpen {
                panel.close()
            } else {
                // Waits until the button is done with the mouse.
                perform(#selector(openPanel), with: nil, afterDelay: 0)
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

    /// On the screen, in the coordinates of AppKit.
    private var statusItemFrame: NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func screen(at point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    @objc private func openPanel() {
        guard !panel.isOpen else { return }
        let frame = statusItemFrame
        panel.open(at: frame, on: frame.flatMap { screen(at: NSPoint(x: $0.midX, y: $0.midY)) })
        statusItem.button?.highlight(true)
    }

    private func togglePanel() {
        if panel.isOpen { panel.close() } else { openPanel() }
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

    /// The volumes of a disk appear a moment after the disk itself, and can go before it.
    private func watchVolumes() {
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(volumesChanged), name: name, object: nil)
        }
    }

    @objc private func volumesChanged() {
        guard panel.isOpen else { return }
        readNames()
        updatePanel()
    }

    private func refreshPower() {
        readings.power = powerReader.read()
        updateImage()
    }

    /// Reading a week takes a moment, so the display does not wait for it.
    private func loadHistory() {
        let file = historyFile, offset = longHistory.offset
        Task { [weak self] in
            let stored = await Task.detached(priority: .utility) { file.load(offset: offset) }.value
            guard let self else { return }
            let places = driveReader.places(of: stored.drives)
            let minutes = stored.samples.map { $0.movingDrives(to: places) }
            longHistory.insert(older: minutes)
            panelHistory.insert(older: minutes)
            updatePanel()
        }
    }

    private func store(_ minute: LongHistory.Minute) {
        historyFile.append(minute, drives: readings.drives.map(\.id))
    }

    private func exportHistory() {
        // The panel would be in front of the dialog.
        panel.close()
        NSApp.activate(ignoringOtherApps: true)
        let dialog = NSSavePanel()
        dialog.nameFieldStringValue = tr("NetMet-Verlauf.csv")
        dialog.allowedContentTypes = [.commaSeparatedText]
        dialog.begin { [weak self] response in
            guard response == .OK, let url = dialog.url, let self else { return }
            let settings = FanSettings(defaults: .standard)
            let drives = readings.drives.enumerated().map { self.diskNames[$1.id]?.product ?? tr("Laufwerk {}", $0 + 1) }
            let text = longHistory.csv(fans: readings.fans.map(settings.name), drives: drives, adapters: adapterNames, locale: .current, timeZone: .current)
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        let interval = RefreshRate.current.seconds
        // The first reading comes early so that slow rates do not start with an empty display.
        let timer = Timer(fireAt: Date() + min(1, interval), interval: interval, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        timer.tolerance = interval / 10
        self.timer = timer
        // .common keeps the display live while the mouse is held down.
        RunLoop.main.add(timer, forMode: .common)
    }

    private func resetHistories() {
        let interval = RefreshRate.current.seconds
        readings.history = RateHistory(interval: interval)
        readings.diskHistory = RateHistory(interval: interval)
        readings.loads = LoadHistories()
    }

    /// In seconds since the start, including sleep.
    private var now: Double {
        let elapsed = start.duration(to: clock.now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    private func readDrives() {
        readings.drives = driveReader.read()
        lastDriveReading = now
    }

    @objc private func refresh() {
        let time = now
        let adapters = NetworkCounters.read()
        let rate = meter.update(counters: adapters, time: time, isIncluded: adapterSelection.includes)
        // After sleep the old values no longer lead up to the new ones.
        if time - lastRefresh > max(5, 3 * RefreshRate.current.seconds) { resetHistories() }
        lastRefresh = time
        readings.history.append(rate)
        var sample = PanelSample(time: time, interval: RefreshRate.current.seconds)
        // The first reading has nothing to compare with.
        if !panelHistory.samples.isEmpty, adapters.keys.contains(where: adapterSelection.includes) { sample.network = rate }
        sample.links = readLinks()
        let disks = DiskCounters.read()
        if !disks.isEmpty {
            let hidden = diskSelection.hidden(among: Set(disks.keys))
            let rate = diskMeter.update(counters: disks, time: time, isIncluded: { !hidden.contains($0) })
            readings.diskHistory.append(rate)
            if !panelHistory.samples.isEmpty, hidden.count < disks.count { sample.disk = rate }
        }

        readings.cpu = cpuMeter.update()
        readings.memory = memoryReader.read()
        readings.gpu = gpuReader.read()
        readings.temperatures = temperatureReader.read()
        readings.power = powerReader.read()
        readings.fans = fanReader.read()
        // On battery, a drive may rest while nobody looks.
        let isOnBattery = readings.power.map { $0.battery != nil && !$0.isConnected } ?? false
        if time - lastDriveReading >= DriveHealthReader.interval, panel.isOpen || !isOnBattery { readDrives() }
        readings.recordLoads()
        sample.cpu = readings.cpu
        sample.cores = coreMeter.update()
        sample.memory = readings.memory?.share
        sample.gpu = readings.gpu?.load
        sample.videoMemory = readings.gpu?.memory?.share
        sample.cpuTemperature = readings.temperatures.cpu
        sample.gpuTemperature = readings.temperatures.gpu
        sample.power = readings.power?.system
        sample.fans = readings.fans.map(\.rpm)
        if time - lastDriveReading <= DriveHealthReader.interval + RefreshRate.current.seconds { sample.drives = readings.drives.map(\.temperature) }
        panelHistory.append(sample)
        // Nobody has to wait for a disk that is busy, because this only happens once a minute.
        if let minute = longHistory.append(sample, offset: Date().timeIntervalSince1970 - time) { store(minute) }
        // Something was connected or taken away.
        if panel.isOpen, Set(adapters.keys) != connectedAdapters || Set(disks.keys) != connectedDisks { readNames() }
        updateImage()
        if panel.isOpen { panel.view.updateLabels() }
    }

    /// How well the connected adapters have worked since the last refresh.
    private func readLinks() -> [LinkSample] {
        linkCounters = NetworkCounters.readLinks()
        let changes = linkMeter.update(counters: linkCounters)
        let connected = ConnectedAdapters.read()
        let wifi = wifiReader.read()
        linkSpeeds = linkCounters.mapValues { LinkSpeed(both: Double($0.bitsPerSecond)) }.merging(wifi.mapValues(\.speed)) { $1 }
        return changes.filter { connected.contains($0.key) }.sorted { $0.key < $1.key }.map { id, change in
            LinkSample(id: id, change: change, isWireless: wifi[id] != nil, signal: wifi[id]?.signal, noise: wifi[id]?.noise)
        }
    }

    /// Whether there is one that is not hidden.
    private var hasFans: Bool { !FanSettings(defaults: .standard).available(readings.fans).isEmpty }

    /// The display as it is set up right now.
    private var look: StatusImage {
        StatusImage(
            readings: readings, sections: Section.visible(hasFans: hasFans), order: segmentOrder, badge: pendingUpdate != nil,
            design: .current, icons: .current, layout: .current, graph: .current, colors: .current, font: .current, size: .current, weight: .current,
            bandwidthUnit: .current, temperatureUnit: .current, videoMemoryUnit: .current, fans: FanSettings(defaults: .standard)
        )
    }

    /// The same with the values of the overlay.
    private var overlayLook: StatusImage {
        var look = look
        look.sections = overlay.sections(hasFans: hasFans)
        return look
    }

    private func updateImage() {
        let image = look
        let dragged = segmentDrag.dragged.flatMap { segment in image.slots.first { $0.segments.contains(segment) } }
        statusItem.button?.image = dragged.map { image.make().highlighting($0) } ?? image.make()
        overlay.update { overlayLook.make() }
        updatePanel()
        statusItem.button?.setAccessibilityLabel(image.columns.flatMap(\.lines).map { "\($0.name) \($0.text)" }.joined(separator: ", "))
    }

    // MARK: Panel

    /// Names change much less often than the values, and reading them takes longer.
    private func readNames() {
        adapterNames = AdapterNames.read()
        diskNames = DiskNames.read()
        connectedAdapters = Set(NetworkCounters.read().keys)
        connectedDisks = Set(DiskCounters.read().keys)
    }

    private static func readChip() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return "" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// Tells the panel everything that it shows. Without an open panel there is nothing to do.
    private func updatePanel() {
        guard panel.isOpen || panel.isOpening else { return }
        let running = ConnectedAdapters.read()
        let adapters = connectedAdapters.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { id in
            PanelSource.adapter(id, name: adapterNames[id], isOn: adapterSelection.includes(id), isConnected: running.contains(id))
        }
        let hiddenDisks = diskSelection.hidden(among: Set(diskNames.keys))
        let disks = diskNames.sorted { $0.value.title.localizedStandardCompare($1.value.title) == .orderedAscending }
            .map { PanelSource.disk($0.key, name: $0.value, isOn: !hiddenDisks.contains($0.key)) }
        // Asking takes a moment, and only one page shows it.
        let loginItem = panel.view.state.page == .system ? SMAppService.mainApp.status : .notRegistered
        let look = look
        panel.view.update { state in
            state.readings = readings
            let range = TimeRange.current
            state.history = range.isLong ? longHistory.shown(in: range) : panelHistory.shown(in: range)
            // The images are only made again if they would look different.
            let settings = PanelSettings(sections: look.sections)
            if state.page != .look {
                state.previews = [:]
            } else if state.previews.isEmpty || state.settings != settings {
                state.previews = DesignPreview.images(look: look)
            }
            state.settings = settings
            state.order = segmentOrder
            state.adapters = adapters
            state.linkCounters = linkCounters
            state.linkSpeeds = linkSpeeds
            state.disks = disks
            state.chip = chip
            state.isOverlayOn = overlay.isEnabled
            state.transparency = overlay.transparency
            state.overlaySections = overlay.sections(hasFans: hasFans)
            state.hasOwnOverlaySections = overlay.hasOwnSections
            state.shortcut = overlayShortcut.keys
            state.startsAtLogin = loginItem == .enabled
            state.needsApproval = loginItem == .requiresApproval
            state.version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
            state.canUpdate = updater != nil
            state.pendingUpdate = pendingUpdate
            state.display = state.page == .overlay ? Self.overlayImage(overlayLook) : nil
        }
    }

    /// The overlay colors template images white.
    private static func overlayImage(_ look: StatusImage) -> NSImage {
        let image = look.make()
        return image.isTemplate ? DesignPreview.tinted(image) : image
    }

    private func perform(_ action: PanelAction) {
        switch action {
        case .show, .toggle, .open, .editFanName, .toggleHiddenFans, .endRecording:
            updatePanel()
        case .choose(let choice):
            let interval = RefreshRate.current.seconds
            choice.save()
            if case .language(let language) = choice { use(language) }
            if RefreshRate.current.seconds != interval {
                // Readings taken at another rate would distort the graph.
                resetHistories()
                startTimer()
            }
            updateImage()
            switch choice {
            case .timeRange: panel.view.updateLabels()
            case .language: panel.view.updateTexts()
            default: break
            }
        case .toggleSection(let section):
            Section.toggle(section, hasFans: hasFans)
            updateImage()
        case .toggleFan(let id):
            FanSettings.toggle(id, of: readings.fans)
            updateImage()
        case .hideFan(let id):
            FanSettings.toggleHidden(id, of: readings.fans)
            updateImage()
        case .renameFan(let id, let name):
            guard let fan = readings.fans.first(where: { $0.id == id }) else { return }
            var settings = FanSettings(defaults: .standard)
            settings.rename(fan, to: name)
            settings.save()
            updateImage()
        case .toggleAdapter(let id):
            adapterSelection.toggle(id)
            // The old values include or lack this adapter's traffic.
            panelHistory.forgetNetwork()
            longHistory.forgetNetwork()
            readings.history = RateHistory(interval: RefreshRate.current.seconds)
            startTimer()
            updateImage()
        case .toggleDisk(let id):
            diskSelection.toggle(id, among: Set(DiskCounters.read().keys))
            panelHistory.forgetDisks()
            longHistory.forgetDisks()
            readings.diskHistory = RateHistory(interval: RefreshRate.current.seconds)
            startTimer()
            updateImage()
        case .toggleOverlay:
            toggleOverlay()
        case .toggleOverlaySection(let section):
            overlay.toggle(section, hasFans: hasFans)
            updateImage()
        case .resetOverlaySections:
            overlay.followMenuBar()
            updateImage()
        case .setTransparency(let transparency):
            overlay.transparency = transparency
        case .chooseShortcut:
            panel.view.record(ShortcutRecording(shortcut: overlayShortcut))
        case .setOrder(let order, let isFinal):
            segmentOrder = order
            if isFinal { segmentOrder.save() }
            updateImage()
        case .resetOrder:
            segmentOrder = SegmentOrder()
            segmentOrder.save()
            updateImage()
        case .exportHistory:
            exportHistory()
        case .toggleLoginItem:
            toggleLoginItem()
            updatePanel()
        case .update:
            // A pinned panel would be in front of the window with the update.
            panel.close()
            updater?.checkForUpdates(nil)
        case .togglePinned:
            panel.togglePinned()
        case .toggleMaximized:
            panel.toggleMaximized()
        case .quit:
            NSApp.terminate(nil)
        }
    }

    private func use(_ choice: LanguageChoice) {
        choice.tellSystem()
        Language.shown = choice.language()
        // Fans and disks without a name have one from NetMet.
        readings.fans = fanReader.read()
        readNames()
    }

    private func toggleOverlay() {
        overlay.isEnabled.toggle()
        updateImage()
    }

    /// On by default. Registering again on launch repairs a registration that got
    /// lost in an update. What the user chose in System Settings is left alone.
    /// Copies outside an Applications folder usually get moved or deleted.
    private func registerLoginItemIfWanted() {
        guard wantsLoginItem else { return }
        switch loginItemStep {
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

    private var wantsLoginItem: Bool {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent
        return UserDefaults.standard.object(forKey: Self.startAtLoginKey) as? Bool ?? true && folder == "Applications"
    }

    private var loginItemStep: LoginItemStep {
        LoginItemStep(status: SMAppService.mainApp.status, build: Self.build,
                      registeredBuild: UserDefaults.standard.string(forKey: Self.loginItemBuildKey))
    }

    private static var build: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    private func rememberLoginItem() {
        UserDefaults.standard.set(Self.build, forKey: Self.loginItemBuildKey)
    }

    private func toggleLoginItem() {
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
            // The panel would be in front of the message.
            panel.close()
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
        Language.shown = LanguageChoice.current.language()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
