import AppKit

/// Shows the display a second time, in front of all windows and full-screen apps. It can have values of its own.
@MainActor
final class Overlay {
    /// Between 0 and `maximumTransparency`, so that the overlay never gets impossible to find.
    static let transparencyKey = "overlayTransparency"
    nonisolated static let maximumTransparency = 0.9
    nonisolated static let standardTransparency = 0.3
    private static let enabledKey = "overlay"
    private static let originKey = "overlayOrigin"
    private static let sectionsKey = "overlaySections"
    nonisolated static let padding = NSSize(width: 8, height: 4)
    nonisolated static let background = NSColor(white: 0.08, alpha: 0.85)
    nonisolated static let radius: CGFloat = 8
    /// Clear of the menu bar, also next to a notch.
    static let topMargin: CGFloat = 44

    let panel: NSPanel
    private let content = OverlayView()
    private let defaults: UserDefaults

    /// Called with every click on the overlay. `isSecondary` is true for the right mouse button.
    var onClick: (_ isSecondary: Bool) -> Void = { _ in }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Its background is dark, whatever the menu bar looks like.
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = content
        content.onClick = { [weak self] in self?.onClick($0) }
        content.onMoved = { [weak self] in
            guard let self else { return }
            defaults.set(NSStringFromPoint(panel.frame.origin), forKey: Self.originKey)
        }
        panel.alphaValue = 1 - transparency
    }

    var isEnabled: Bool {
        get { defaults.bool(forKey: Self.enabledKey) }
        set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    var transparency: Double {
        get {
            let stored = defaults.object(forKey: Self.transparencyKey) as? Double ?? Self.standardTransparency
            // Damaged settings may contain something that is not a number.
            return stored.isFinite ? min(max(stored, 0), Self.maximumTransparency) : Self.standardTransparency
        }
        set {
            defaults.set(newValue, forKey: Self.transparencyKey)
            panel.alphaValue = 1 - transparency
        }
    }

    /// Whether the user has chosen values for the overlay. Until then it shows those of the menu bar.
    var hasOwnSections: Bool { defaults.stringArray(forKey: Self.sectionsKey) != nil }

    /// On a Mac without fans, their section does not count.
    func sections(hasFans: Bool = true) -> Set<Section> {
        guard let stored = defaults.stringArray(forKey: Self.sectionsKey) else { return Section.visible(in: defaults, hasFans: hasFans) }
        let sections = stored.compactMap { Section(rawValue: $0) }.filter { $0 != .fans || hasFans }
        return sections.isEmpty ? [.network] : Set(sections)
    }

    /// The first change makes the values independent of the menu bar. The last one stays on.
    func toggle(_ section: Section, hasFans: Bool = true) {
        let sections = sections(hasFans: hasFans).symmetricDifference([section])
        guard !sections.isEmpty else { return }
        defaults.set(Section.allCases.filter { sections.contains($0) }.map(\.rawValue), forKey: Self.sectionsKey)
    }

    /// Shows the values of the menu bar again.
    func followMenuBar() { defaults.removeObject(forKey: Self.sectionsKey) }

    /// `makeImage` is only called while the overlay is switched on.
    func update(_ makeImage: () -> NSImage) {
        guard isEnabled else { return panel.orderOut(nil) }
        let image = makeImage()
        content.show(image)
        // While it is being dragged, the mouse decides.
        if !content.isDragging {
            let size = NSSize(width: image.size.width + 2 * Self.padding.width, height: image.size.height + 2 * Self.padding.height)
            let origin = defaults.string(forKey: Self.originKey).map(NSPointFromString)
            let frame = Self.frame(size: size, origin: origin, screens: NSScreen.screens.map(\.frame))
            if panel.frame != frame { panel.setFrame(frame, display: true) }
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// Keeps the overlay on the nearest screen. Without an `origin` it goes to the top of the first screen, the one with the menu bar.
    static func frame(size: NSSize, origin: NSPoint?, screens: [NSRect]) -> NSRect {
        guard let first = screens.first else { return NSRect(origin: origin ?? .zero, size: size) }
        let origin = origin ?? NSPoint(x: first.midX - size.width / 2, y: first.maxY - topMargin - size.height)
        let middle = NSPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        func distance(_ screen: NSRect) -> CGFloat {
            hypot(max(screen.minX - middle.x, 0, middle.x - screen.maxX), max(screen.minY - middle.y, 0, middle.y - screen.maxY))
        }
        let screen = screens.min { distance($0) < distance($1) } ?? first
        return NSRect(x: max(screen.minX, min(origin.x, screen.maxX - size.width)),
                      y: max(screen.minY, min(origin.y, screen.maxY - size.height)), width: size.width, height: size.height)
    }
}

/// The dark background with the display on it. The mouse can drag it.
private final class OverlayView: NSView {
    var onMoved: () -> Void = {}
    var onClick: (Bool) -> Void = { _ in }
    private let imageView = NSImageView()
    /// Where the mouse holds the window.
    private var grip: NSPoint?
    private var hasMoved = false

    var isDragging: Bool { grip != nil }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Overlay.background.cgColor
        layer?.cornerRadius = Overlay.radius
        imageView.imageScaling = .scaleNone
        // Only colors template images.
        imageView.contentTintColor = .white
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ image: NSImage) { imageView.image = image }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func rightMouseDown(with event: NSEvent) { onClick(true) }

    override func mouseDown(with event: NSEvent) {
        let isSecondary = event.modifierFlags.contains(.control)
        onClick(isSecondary)
        guard !isSecondary else { return }
        grip = event.locationInWindow
        hasMoved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grip, let window else { return }
        let mouse = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: mouse.x - grip.x, y: mouse.y - grip.y))
        hasMoved = true
    }

    override func mouseUp(with event: NSEvent) {
        grip = nil
        if hasMoved { onMoved() }
    }
}
