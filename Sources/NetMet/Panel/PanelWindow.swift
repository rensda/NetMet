import AppKit

/// A window without a title bar that still gets the keyboard, without activating NetMet.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Opens the panel and closes it as soon as the user turns to something else.
@MainActor
final class PanelWindow: NSObject, NSWindowDelegate {
    /// Between the menu bar and the panel.
    static let gap: CGFloat = 6
    /// Between the panel and the edges of the screen.
    static let margin: CGFloat = 12

    let view = PanelView()
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}
    /// When the panel was last closed, in the time of events. A click on the display that has just closed it must not open it again.
    private(set) var closedAt: TimeInterval = 0
    private let window: NSPanel
    private var monitor: Any?

    override init() {
        window = KeyPanel(contentRect: NSRect(origin: .zero, size: PanelScene.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        window.title = "NetMet"
        // Like a menu, in front of the overlay and of full-screen apps.
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.animationBehavior = .none
        window.contentView = view
        window.delegate = self
        view.onClose = { [weak self] in self?.close() }
    }

    var isOpen: Bool { window.isVisible }
    /// While `onOpen` is running.
    private(set) var isOpening = false

    /// `anchor` is what was clicked, in the coordinates of the screens. Without it, the panel opens at the top right of `screen`.
    func open(at anchor: NSRect?, on screen: NSScreen?) {
        guard !isOpen, let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = Self.frame(anchor: anchor, visible: screen.visibleFrame)
        view.reset()
        view.update { $0.height = frame.height }
        isOpening = true
        onOpen()
        isOpening = false
        view.updateLabels()
        window.setFrame(frame, display: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        // The shape of the shadow follows what has been drawn.
        window.invalidateShadow()
        // Other programs get their clicks as usual. Clicks on NetMet's own windows do not arrive here.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            // Such events arrive in the main event loop.
            MainActor.assumeIsolated { self?.close() }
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

    func windowDidResignKey(_ notification: Notification) {
        // While NetMet is being activated, the panel can lose the keyboard for a moment.
        DispatchQueue.main.async { [weak self] in
            guard let self, isOpen, !window.isKeyWindow else { return }
            close()
        }
    }

    /// Below `anchor` or, if there is no space, above it, but always inside of `visible`. Gets lower if the screen is too small.
    static func frame(anchor: NSRect?, visible: NSRect) -> NSRect {
        let size = PanelScene.size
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
}
