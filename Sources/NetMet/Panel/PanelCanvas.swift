import AppKit

enum PanelColor {
    static let surface = NSColor.adapting(light: 0xF7F7F8, dark: 0x2B2B2B)
    /// Behind the chart and the selected tab.
    static let chart = NSColor.adapting(light: 0xFFFFFF, dark: 0x1F2123)
    static let border = NSColor.adapting(light: 0xD3D3D6, dark: 0x454545)
    static let text = NSColor.adapting(light: 0x1A1A1A, dark: 0xFFFFFF)
    static let dim = NSColor.adapting(light: 0x5D5D63, dark: 0xB8B8B8)
    static let divider = NSColor.adapting(light: 0xE3E3E4, dark: 0x3E3E3E)
    static let grid = NSColor.adapting(light: 0xEDEDED, dark: 0x303234)
    static let axis = NSColor.adapting(light: 0xB2B2B2, dark: 0x595B5C)
    static let hover = NSColor.adapting(light: 0xEBEBEC, dark: 0x3A3A3A)
    static let pressed = NSColor.adapting(light: 0xE3E3E4, dark: 0x333333)
    /// Behind the text of an open list.
    static let open = NSColor.adapting(light: 0xE1E1E2, dark: 0x444444)
    static let group = NSColor.adapting(light: 0xE6E6E7, dark: 0x383838)
    static let groupBorder = NSColor.adapting(light: 0xD4D4D5, dark: 0x494949)
    static let groupSelection = NSColor.adapting(light: 0xFFFFFF, dark: 0x565656)
    static let groupSelectionBorder = NSColor.adapting(light: 0xD0D0D1, dark: 0x5F5F5F)
    static let button = NSColor.adapting(light: 0xFFFFFF, dark: 0x3C3C3C)
    static let buttonHover = NSColor.adapting(light: 0xF2F2F2, dark: 0x454545)
    static let accent = NSColor.adapting(light: 0x0067C0, dark: 0x4CC2FF)
    static let onAccent = NSColor.adapting(light: 0xFFFFFF, dark: 0x001A26)
    static let switchOff = NSColor.adapting(light: 0xC9C9CD, dark: 0x5A5A5E)
    static let radio = NSColor.adapting(light: 0x76767C, dark: 0x9A9A9A)
    static let list = NSColor.adapting(light: 0xFFFFFF, dark: 0x303030)
    static let listBorder = NSColor.adapting(light: 0xC8C8CC, dark: 0x555555)
    static let listHover = NSColor.adapting(light: 0xF2F2F2, dark: 0x454545)
    static let readout = NSColor.adapting(light: 0xFFFFFF, dark: 0x2B2B2B)
    static let readoutBorder = NSColor.adapting(light: 0xC8C8CC, dark: 0x5A5A5A)
    static let lifted = NSColor.adapting(light: 0xFFFFFF, dark: 0x383838)
    static let preview = NSColor.adapting(light: 0xEEF1F4, dark: 0x1C1E20)
    static let sliderTrack = NSColor.adapting(light: 0x8A8A90, dark: 0x8F8F8F)
    static let sliderRing = NSColor.adapting(light: 0xFFFFFF, dark: 0x454545)
    /// A little darker than in the menu bar, for enough contrast.
    static let warm = NSColor.adapting(light: 0xA34A00, dark: 0xFFB43D)
    static let hot = NSColor.adapting(light: 0xC42B1C, dark: 0xFF6B60)

    static func text(_ heat: DesignImage.Heat) -> NSColor {
        switch heat {
        case .calm: text
        case .warm: warm
        case .hot: hot
        }
    }

    /// Always the same, whatever color the user chose for the menu bar.
    static func device(_ device: PanelDevice) -> NSColor {
        let color: DesignImage.Device? = switch device {
        case .network: .network
        case .disk: .disk
        case .cpu: .cpu
        case .gpu: .gpu
        case .memory: .memory
        case .cooling: .cooling
        case .power: nil
        }
        return color.flatMap { DesignImage.Device.colors[$0] } ?? dim
    }
}

/// The system font with digits of equal width.
enum PanelFont {
    static let title = NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
    static let text = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    static let bold = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
    static let small = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    static let smallBold = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)

    /// Where text stands that is centered in a line of this height.
    static func baseline(_ font: NSFont, top: CGFloat, height: CGFloat) -> CGFloat {
        ((top + (height + font.ascender + font.descender) / 2) * 2).rounded() / 2
    }
}

/// A part of the panel that the mouse, the keyboard or VoiceOver can reach.
struct PanelItem {
    enum Role { case tab, choice, toggle, button, popUp, slider, menuItem, text, textField, image }

    /// Stays the same when the panel is drawn again.
    var id: String
    var role: Role
    /// In the coordinates of the panel, also if it is scrolled out of sight.
    var frame: NSRect
    /// The part of the panel where it is visible.
    var clip = NSRect.infinite
    /// Read out by VoiceOver.
    var label: String
    var value: String?
    var action: PanelAction?
    var isEnabled = true
    var isOn = false
    /// Arrow keys move between items of the same group.
    var group: String?
    /// Where the focus ring goes, if not around the whole frame.
    var focusFrame: NSRect?
    var focusRadius: CGFloat = 4
    /// The whole text, if it was shortened.
    var help: String?

    var canFocus: Bool { action != nil && isEnabled }
}

/// Draws and at the same time collects what can be clicked. Without a context it only does the latter.
/// The origin is at the top left.
final class PanelCanvas {
    /// A text and where it was placed, for tests.
    struct Run {
        var text: String
        var frame: NSRect
        var clip: NSRect
        var isShortened: Bool
        /// Texts in different layers may cover each other.
        var layer: Int
    }

    enum Alignment { case left, center, right }

    private let context: CGContext?
    private(set) var items: [PanelItem] = []
    private(set) var runs: [Run] = []
    /// Goes up with everything that is in front of the rest.
    var layer = 0
    private var offset = NSPoint.zero
    private var clip = NSRect.infinite

    init(context: CGContext?) { self.context = context }

    // MARK: Coordinates

    /// Moves everything that `body` draws. `visible` is in the coordinates before.
    func shifted(x: CGFloat = 0, y: CGFloat = 0, visible: NSRect? = nil, _ body: () -> Void) {
        let before = (offset, clip)
        context?.saveGState()
        if let visible {
            context?.clip(to: visible)
            clip = clip.intersection(visible.offsetBy(dx: offset.x, dy: offset.y))
        }
        context?.translateBy(x: x, y: y)
        offset.x += x
        offset.y += y
        body()
        (offset, clip) = before
        context?.restoreGState()
    }

    /// From the coordinates of the panel to the current ones.
    func local(_ point: NSPoint) -> NSPoint { NSPoint(x: point.x - offset.x, y: point.y - offset.y) }

    // MARK: Items

    func add(_ item: PanelItem) {
        var item = item
        item.frame = item.frame.offsetBy(dx: offset.x, dy: offset.y)
        item.focusFrame = item.focusFrame?.offsetBy(dx: offset.x, dy: offset.y)
        item.clip = clip
        items.append(item)
    }

    // MARK: Shapes

    func fill(_ rect: NSRect, _ color: NSColor, radius: CGFloat = 0) {
        guard let context, rect.width > 0, rect.height > 0 else { return }
        context.setFillColor(color.cgColor)
        if radius == 0 { return context.fill(rect) }
        context.addPath(Self.rounded(rect, radius))
        context.fillPath()
    }

    /// The line runs inside of `rect`.
    func border(_ rect: NSRect, _ color: NSColor, width: CGFloat = 1, radius: CGFloat = 0) {
        guard let context else { return }
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(width)
        context.addPath(Self.rounded(rect.insetBy(dx: width / 2, dy: width / 2), max(0, radius - width / 2)))
        context.strokePath()
    }

    func circle(_ center: NSPoint, diameter: CGFloat, fill color: NSColor) {
        guard let context else { return }
        context.setFillColor(color.cgColor)
        context.fillEllipse(in: NSRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter))
    }

    func polygon(_ points: [NSPoint], fill color: NSColor) {
        guard let context, points.count > 2 else { return }
        context.setFillColor(color.cgColor)
        context.addLines(between: points)
        context.closePath()
        context.fillPath()
    }

    func line(_ points: [NSPoint], _ color: NSColor, width: CGFloat, dash: [CGFloat] = [], isRound: Bool = false) {
        guard let context, points.count > 1 else { return }
        context.saveGState()
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(width)
        context.setLineJoin(.round)
        context.setLineCap(isRound ? .round : .butt)
        if !dash.isEmpty { context.setLineDash(phase: 0, lengths: dash) }
        context.addLines(between: points)
        context.strokePath()
        context.restoreGState()
    }

    /// Everything that `body` draws gets this shadow, as one shape.
    func shadow(y: CGFloat, blur: CGFloat, opacity: CGFloat, _ body: () -> Void) {
        guard let context else { return body() }
        context.saveGState()
        let shadow = NSShadow()
        // Shadows ignore that the origin is at the top.
        shadow.shadowOffset = NSSize(width: 0, height: -y)
        shadow.shadowBlurRadius = blur
        shadow.shadowColor = NSColor(white: 0, alpha: opacity)
        shadow.set()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// Draws `body` as one picture with this opacity.
    func faded(_ opacity: CGFloat, _ body: () -> Void) {
        guard opacity < 1, let context else { return body() }
        context.saveGState()
        context.setAlpha(opacity)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// Draws nothing outside of a rounded rectangle.
    func rounded(_ rect: NSRect, radius: CGFloat, _ body: () -> Void) {
        context?.saveGState()
        context?.addPath(Self.rounded(rect, radius))
        context?.clip()
        body()
        context?.restoreGState()
    }

    private static func rounded(_ rect: NSRect, _ radius: CGFloat) -> CGPath {
        let radius = max(0, min(radius, rect.width / 2, rect.height / 2))
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    // MARK: Pictures

    func icon(_ icon: Icon, _ rect: NSRect, _ color: NSColor, set: IconSet = .ssd) {
        upright(rect) { icon.draw(in: rect, color: color, set: set) }
    }

    func icon(_ icon: PanelIcon, _ rect: NSRect, _ color: NSColor, lineWidth: CGFloat = 1.75) {
        upright(rect) {
            color.setStroke()
            icon.path(in: rect, lineWidth: lineWidth).stroke()
        }
    }

    func image(_ image: NSImage, _ rect: NSRect) {
        upright(rect) { image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1) }
    }

    /// Icons and images expect the origin at the bottom left.
    private func upright(_ rect: NSRect, _ draw: () -> Void) {
        guard let context else { return }
        let before = NSGraphicsContext.current
        context.saveGState()
        context.translateBy(x: 0, y: rect.minY + rect.maxY)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw()
        NSGraphicsContext.current = before
        context.restoreGState()
    }

    // MARK: Text

    static func width(_ text: String, _ font: NSFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line(text, font), nil, nil, nil))
    }

    /// Shortens text that is wider than `limit`. `halo` keeps it readable on a curve. Returns the width.
    @discardableResult
    func text(_ text: String, x: CGFloat, baseline: CGFloat, _ font: NSFont, _ color: NSColor, align: Alignment = .left,
              limit: CGFloat = .infinity, halo: NSColor? = nil) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let shown = Self.shortened(text, font, limit: limit)
        let line = Self.line(shown, font)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let left: CGFloat = switch align {
        case .left: x
        case .center: x - width / 2
        case .right: x - width
        }
        // Only the capitals, because the space around them may overlap with that of the next line.
        let frame = NSRect(x: left, y: baseline - font.capHeight, width: width, height: font.capHeight)
        runs.append(Run(text: shown, frame: frame.offsetBy(dx: offset.x, dy: offset.y), clip: clip, isShortened: shown != text, layer: layer))
        guard let context else { return width }
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        if let halo {
            context.setTextDrawingMode(.stroke)
            context.setStrokeColor(halo.cgColor)
            context.setLineWidth(5)
            context.setLineJoin(.round)
            context.textPosition = NSPoint(x: left, y: baseline)
            CTLineDraw(line, context)
            context.setTextDrawingMode(.fill)
        }
        context.setFillColor(color.cgColor)
        context.textPosition = NSPoint(x: left, y: baseline)
        CTLineDraw(line, context)
        context.restoreGState()
        return width
    }

    static func shortened(_ text: String, _ font: NSFont, limit: CGFloat) -> String {
        guard limit < .infinity, width(text, font) > limit else { return text }
        // A disk can bring a very long name, so this does not try every length.
        let characters = Array(text)
        func candidate(_ count: Int) -> String { String(characters[..<count]).trimmingCharacters(in: .whitespaces) + "…" }
        var (fits, tooLong) = (0, characters.count)
        while tooLong - fits > 1 {
            let middle = (fits + tooLong) / 2
            if width(candidate(middle), font) <= limit { fits = middle } else { tooLong = middle }
        }
        return candidate(fits)
    }

    private static func line(_ text: String, _ font: NSFont) -> CTLine {
        // The color comes from the context, so that it adapts to the appearance.
        let fromContext = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, fromContext: true]))
    }
}
