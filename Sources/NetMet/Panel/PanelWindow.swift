import AppKit

/// A window without a title bar that still gets the keyboard, without activating NetMet.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// The panel knows best where it belongs, also when it fills the screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Opens the panel and closes it as soon as the user turns to something else, unless it is pinned.
@MainActor
final class PanelWindow: NSObject, NSWindowDelegate {
    /// Between the menu bar and the panel.
    static let gap: CGFloat = 6
    /// Between the panel and the edges of the screen.
    static let margin: CGFloat = 12
    /// Only what the user has dragged, never a size that was reduced to fit on a small screen.
    static let widthKey = "panelWidth"
    static let heightKey = "panelHeight"
    static let maximizedKey = "panelMaximized"
    static let pinnedKey = "panelPinned"

    let view = PanelView()
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}
    /// When the panel was last closed, in the time of events. A click on the display that has just closed it must not open it again.
    private(set) var closedAt: TimeInterval = 0
    private let window: NSPanel
    private var monitor: Any?
    private let defaults: UserDefaults
    /// Where the panel goes when it is no longer maximized.
    private var restoredFrame = NSRect.zero

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        window = KeyPanel(contentRect: NSRect(origin: .zero, size: PanelScene.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        window.title = "NetMet"
        // Stationary, or macOS would move a pinned panel off the screen with a click on the wallpaper.
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.animationBehavior = .none
        window.contentView = view
        window.delegate = self
        view.onClose = { [weak self] in self?.close() }
        view.onResize = { [weak self] in self?.place($0, isMaximized: false) }
        view.onResized = { [weak self] in self?.saveSize(before: $0) }
        view.onMove = { [weak self] in self?.window.performDrag(with: $0) }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    var isOpen: Bool { window.isVisible }
    var frame: NSRect { window.frame }
    /// While `onOpen` is running.
    private(set) var isOpening = false

    /// `anchor` is what was clicked, in the coordinates of the screens. Without it, the panel opens at the top right of `screen`.
    func open(at anchor: NSRect?, on screen: NSScreen?) {
        guard !isOpen, let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        restoredFrame = Self.frame(anchor: anchor, visible: visible, size: storedSize)
        let isMaximized = defaults.bool(forKey: Self.maximizedKey)
        let frame = isMaximized ? visible : restoredFrame
        view.reset()
        view.update { state in
            state.size = frame.size
            state.isMaximized = isMaximized
            state.isPinned = defaults.bool(forKey: Self.pinnedKey)
            state.grip = Self.grip(anchor: anchor, frame: restoredFrame, visible: visible)
        }
        isOpening = true
        onOpen()
        isOpening = false
        place(frame, isMaximized: isMaximized)
        updateLevel()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        // The shape of the shadow follows what has been drawn.
        window.invalidateShadow()
        // Other programs get their clicks as usual. Clicks on NetMet's own windows do not arrive here.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            // Such events arrive in the main event loop.
            MainActor.assumeIsolated { self?.turnAway() }
        }
    }

    func close() {
        guard isOpen else { return }
        closedAt = ProcessInfo.processInfo.systemUptime
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window.orderOut(nil)
        view.reset()
        onClose()
    }

    /// The user does something else.
    func turnAway() {
        if isPinned { view.settle() } else { close() }
    }

    // MARK: Pin

    var isPinned: Bool { view.state.isPinned }

    func togglePinned() {
        guard isOpen else { return }
        view.update { $0.isPinned.toggle() }
        defaults.set(isPinned, forKey: Self.pinnedKey)
        updateLevel()
    }

    /// Like a menu, in front of the overlay and of full-screen apps. But a panel that stays must not cover the menus and messages of other programs.
    private func updateLevel() { window.level = isPinned ? .floating : .popUpMenu }

    /// A pinned panel can be on a screen that is gone or smaller now.
    @objc private func screensChanged() {
        guard isOpen, isPinned, let screen = window.screen ?? NSScreen.main else { return }
        let isMaximized = view.state.isMaximized
        place(isMaximized ? screen.visibleFrame : Self.frame(window.frame, inside: screen.visibleFrame), isMaximized: isMaximized)
    }

    /// Moves `frame` no further than necessary, and only makes it smaller if it has no room.
    static func frame(_ frame: NSRect, inside visible: NSRect) -> NSRect {
        let size = NSSize(width: max(PanelScene.size.width, min(frame.width, visible.width.rounded(.down))), height: min(frame.height, visible.height.rounded(.down)))
        return NSRect(x: max(visible.minX, min(frame.minX, visible.maxX - size.width)), y: max(visible.minY, min(frame.minY, visible.maxY - size.height)),
                      width: size.width, height: size.height)
    }

    private func place(_ frame: NSRect, isMaximized: Bool) {
        window.setFrame(frame, display: false)
        view.fit(frame.size, isMaximized: isMaximized)
        window.displayIfNeeded()
        window.invalidateShadow()
        window.invalidateCursorRects(for: view)
    }

    // MARK: Size

    func toggleMaximized() {
        guard isOpen, let screen = window.screen ?? NSScreen.main else { return }
        let isMaximized = !view.state.isMaximized
        defaults.set(isMaximized, forKey: Self.maximizedKey)
        if isMaximized { restoredFrame = window.frame }
        // The screen can have changed in the meantime. Otherwise the panel may cover the Dock, as before.
        let restored = screen.frame.contains(restoredFrame) ? restoredFrame : Self.frame(restoredFrame, inside: screen.visibleFrame)
        place(isMaximized ? screen.visibleFrame : restored, isMaximized: isMaximized)
    }

    private var storedSize: NSSize {
        func length(_ key: String, _ standard: CGFloat, minimum: CGFloat) -> CGFloat {
            // Damaged settings may contain something that is not a number.
            guard let stored = defaults.object(forKey: key) as? Double, stored.isFinite else { return standard }
            return max(minimum, CGFloat(stored.rounded()))
        }
        return NSSize(width: length(Self.widthKey, PanelScene.size.width, minimum: PanelResize.minimum.width),
                      height: length(Self.heightKey, PanelScene.size.height, minimum: PanelResize.minimum.height))
    }

    /// The other length can be reduced right now, so it stays as it was stored.
    private func saveSize(before: NSSize) {
        let size = window.frame.size
        if size.width != before.width { defaults.set(Double(size.width), forKey: Self.widthKey) }
        if size.height != before.height { defaults.set(Double(size.height), forKey: Self.heightKey) }
    }

    func windowDidResignKey(_ notification: Notification) {
        // While NetMet is being activated, the panel can lose the keyboard for a moment.
        DispatchQueue.main.async { [weak self] in
            guard let self, isOpen, !window.isKeyWindow else { return }
            turnAway()
        }
    }

    /// Below `anchor` or, if there is no space, above it, but always inside of `visible`. Gets smaller if the screen has no room for `size`.
    static func frame(anchor: NSRect?, visible: NSRect, size: NSSize = PanelScene.size) -> NSRect {
        let room = (visible.width - 2 * margin).rounded(.down)
        let size = NSSize(width: max(PanelScene.size.width, min(size.width, room)), height: size.height)
        let anchor = anchor ?? NSRect(x: visible.maxX, y: visible.maxY, width: 0, height: 0)
        let x = max(visible.minX + margin, min(anchor.minX, visible.maxX - margin - size.width))
        // The menu bar itself is not visible space.
        let top = min(anchor.minY, visible.maxY) - gap
        let lowest = visible.minY + margin
        if top - size.height >= lowest { return NSRect(x: x, y: top - size.height, width: size.width, height: size.height) }
        if anchor.maxY + gap + size.height <= visible.maxY { return NSRect(x: x, y: anchor.maxY + gap, width: size.width, height: size.height) }
        // Over the anchor if need be. Only an anchor in the menu bar stays free.
        let highest = visible.maxY - gap
        let height = min(size.height, highest - lowest).rounded(.down)
        return NSRect(x: x, y: anchor.minY >= visible.maxY - 1 ? highest - height : max(lowest, min(top - height, highest - height)), width: size.width, height: height)
    }

    /// The corner with the most room to grow: away from what was clicked, and towards the larger free part of the screen.
    static func grip(anchor: NSRect?, frame: NSRect, visible: NSRect) -> PanelEdges {
        let isAbove = anchor.map { frame.midY > $0.midY } ?? false
        let isLeftFree = frame.minX - visible.minX > visible.maxX - frame.maxX
        return [isAbove ? .top : .bottom, isLeftFree ? .left : .right]
    }
}
