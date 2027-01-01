import AppKit
import NetMetCore

/// The menu bar image with icons: one group per device from left to right. Designs.swift says what each design puts into them.
struct DesignImage {
    let look: StatusImage

    static let height = StatusImage.height
    static let iconGap: CGFloat = 3.5
    static let cellGap: CGFloat = 3
    private static let ringDiameter: CGFloat = 19
    private static let segment = NSSize(width: 4, height: 1.75)
    private static let segmentGap: CGFloat = 0.75

    struct Value {
        var icon: Icon?
        var number: String
        var unit: String
        /// All units that can appear, so that the width never changes.
        var units: [String]
        var hasDecimals = false
        /// Longest number without decimals to keep space for.
        var digits = 3
        /// Other texts to keep space for.
        var samples: [String] = []
        var color = DesignImage.textColor
    }

    enum RingContent {
        case icon(Icon, NSColor)
        case number(String, size: CGFloat)
    }

    /// Every element is centered vertically in the height it gets.
    indirect enum Element {
        /// Shrinks to the height of its line.
        case icon(Icon, size: CGFloat, color: NSColor)
        case value(Value)
        /// The network graph. Without a width it is as wide as the column around it.
        case graph(width: CGFloat?)
        case ring(Double?, color: NSColor, lineWidth: CGFloat, RingContent)
        case meter(Double?)
        case row([Element], gap: CGFloat)
        /// Each element gets one line.
        case column([Element], isCentered: Bool)

        var lines: Int {
            switch self {
            case .column(let elements, _): elements.count
            case .row(let elements, _): elements.map(\.lines).max() ?? 1
            default: 1
            }
        }
    }

    struct Load {
        var share: Double?
        /// CPU and GPU, unlike memory, count as hot when they are busy.
        var isProcessor = true
    }

    struct Group {
        var segment: Segment
        var content: Element
        /// Without a color, the group never has a background.
        var color: NSColor?
        /// From 0 to 1, oldest first.
        var curve: [Double] = []
        var loads: [Load] = []
        /// Whether the text uses the height of both lines.
        var isLarge: Bool

        init(_ segment: Segment, _ content: Element, color: NSColor? = nil, curve: [Double] = [], loads: [Load] = []) {
            self.segment = segment
            self.content = content
            self.color = color
            self.curve = curve
            self.loads = loads
            isLarge = content.lines == 1
        }
    }

    /// How a design sets its groups apart.
    struct Style {
        var gap: CGFloat = 0
        var padding: CGFloat = 0
        /// Opacity of the background behind each group.
        var tint: CGFloat = 0
        /// Opacity of the lines between groups.
        var divider: CGFloat = 0
        var dividerInset: CGFloat = 0
        /// Kept free below the content.
        var bottom: CGFloat = 0
    }

    /// The groups that `make` draws, from left to right.
    var slots: [SegmentSlot] {
        placedGroups.map { SegmentSlot(segments: [$0.group.segment], x: $0.frame.minX, width: $0.frame.width) }
    }

    private var placedGroups: [Placed] {
        let style = style
        var x: CGFloat = 0
        var placed: [Placed] = []
        for group in groups {
            let metrics = metrics(isLarge: group.isLarge, height: Self.height - style.bottom)
            let padding = style.tint > 0 && group.color == nil ? 2 : style.padding
            let width = ceil(width(of: group.content, height: Self.height - style.bottom, metrics) + 2 * padding)
            placed.append(Placed(group: group, metrics: metrics, padding: padding, frame: NSRect(x: x, y: 0, width: width, height: Self.height)))
            x += width + style.gap
        }
        return placed
    }

    func make() -> NSImage {
        let style = style
        let placed = placedGroups
        let end = placed.last?.frame.maxX ?? 0
        // Not a template, or macOS would remove the colors. All colors adapt to the menu bar when they are drawn.
        return NSImage(size: NSSize(width: end + (look.badge ? 8 : 0), height: Self.height), flipped: false) { _ in
            if look.design == .glass { drawGlass(in: NSRect(x: 0, y: 0, width: end, height: Self.height), around: placed) }
            for (index, group) in placed.enumerated() {
                if index > 0, style.divider > 0 {
                    Self.textColor.withAlphaComponent(style.divider).setFill()
                    NSRect(x: group.frame.minX - 0.5, y: style.dividerInset, width: 1, height: Self.height - 2 * style.dividerInset).fill(using: .sourceOver)
                }
                draw(group, style)
            }
            if look.badge {
                (look.colors == .automatic ? Self.textColor : look.colors.primary).setFill()
                NSBezierPath(ovalIn: NSRect(x: end + 3, y: Self.height / 2 - 2.5, width: 5, height: 5)).fill()
            }
            return true
        }
    }

    private struct Placed {
        var group: Group
        var metrics: Metrics
        var padding: CGFloat
        var frame: NSRect
    }

    // MARK: Sizes

    private struct Metrics {
        var number: NSFont
        var unit: NSFont
        /// As large as the number, because the sign itself is tiny.
        var degree: NSFont
        /// The widest digit and decimal separator. Not every font has digits of equal width.
        var digit: CGFloat
        var separator: CGFloat
        var lineHeight: CGFloat
    }

    private func metrics(isLarge: Bool, height: CGFloat) -> Metrics {
        let number = look.fittingFont(isLarge: isLarge, height: height)
        return Metrics(number: number, unit: look.font.unitFont(size: number.pointSize * 0.8, weight: look.weight),
                       degree: look.font.unitFont(size: number.pointSize, weight: look.weight),
                       digit: (0...9).map { number.width(of: "\($0)") }.max() ?? 0,
                       separator: max(number.width(of: ","), number.width(of: ".")),
                       lineHeight: height / (isLarge ? 1 : 2))
    }

    private func fitting(_ size: CGFloat, height: CGFloat) -> CGFloat {
        min(size, height - 2 * StatusImage.Line.margin)
    }

    /// Width and height of an icon in front of a number.
    private func iconSize(_ icon: Icon, _ metrics: Metrics) -> CGFloat {
        fitting(look.size.twoLines * (icon.isArrow ? 0.85 : 1.15), height: metrics.lineHeight)
    }

    /// The space for the number, up to "99,9" or "100", or more digits in a small unit.
    private func numberWidth(_ value: Value, _ metrics: Metrics) -> CGFloat {
        let samples = value.samples.map { metrics.number.width(of: $0) }.max() ?? 0
        return max(3 * metrics.digit + (value.hasDecimals ? metrics.separator : 0), CGFloat(value.digits) * metrics.digit, metrics.number.width(of: value.number), samples)
    }

    private func unitFont(_ value: Value, _ metrics: Metrics) -> NSFont {
        value.unit == "°" ? metrics.degree : metrics.unit
    }

    private func unitGap(_ value: Value, _ metrics: Metrics) -> CGFloat {
        value.unit == "°" || value.units.isEmpty ? 0 : metrics.number.pointSize * 0.14
    }

    private func width(of value: Value, _ metrics: Metrics) -> CGFloat {
        let icon = value.icon.map { iconSize($0, metrics) + Self.cellGap } ?? 0
        let unit = value.units.map { unitFont(value, metrics).width(of: $0) }.max() ?? 0
        return icon + numberWidth(value, metrics) + unitGap(value, metrics) + unit
    }

    private func width(of element: Element, height: CGFloat, _ metrics: Metrics) -> CGFloat {
        switch element {
        case .icon(_, let size, _):
            return fitting(size, height: height)
        case .value(let value):
            return width(of: value, metrics)
        case .graph(let width):
            return width ?? 0
        case .ring:
            return Self.ringDiameter
        case .meter:
            return Self.segment.width
        case .row(let elements, let gap):
            let widths = elements.map { width(of: $0, height: height, metrics) }
            return widths.reduce(0, +) + CGFloat(elements.count - 1) * gap
        case .column(let elements, _):
            return elements.map { width(of: $0, height: metrics.lineHeight, metrics) }.max() ?? 0
        }
    }

    // MARK: Drawing

    private func draw(_ placed: Placed, _ style: Style) {
        let (group, frame) = (placed.group, placed.frame)
        if style.tint > 0, let color = group.color {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4).addClip()
            color.withAlphaComponent(style.tint).setFill()
            frame.fill(using: .sourceOver)
            if look.design == .tiles { drawCurve(group.curve, color: color, in: frame) }
            NSGraphicsContext.restoreGraphicsState()
        }
        if look.design == .underline, let color = group.color { drawBars(group.loads, color: color, in: frame) }
        let content = NSRect(x: frame.minX + placed.padding, y: style.bottom, width: frame.width - 2 * placed.padding, height: frame.height - style.bottom)
        draw(group.content, in: content, placed.metrics)
    }

    private func draw(_ element: Element, in rect: NSRect, _ metrics: Metrics) {
        switch element {
        case .icon(let icon, let wanted, let color):
            let size = fitting(wanted, height: rect.height)
            icon.draw(in: NSRect(x: rect.minX, y: rect.midY - size / 2, width: size, height: size), color: color, set: look.icons)
        case .value(let value):
            draw(value, in: rect, metrics)
        case .graph:
            let height = min(16, rect.height - 2)
            let area = NSRect(x: rect.minX + 0.5, y: rect.midY - height / 2, width: rect.width - 1, height: height)
            let (primary, secondary) = graphColors
            NetworkGraph(look: look, area: area, primary: primary, secondary: secondary).draw()
        case .ring(let share, let color, let lineWidth, let content):
            drawRing(share, color: color, lineWidth: lineWidth, content, center: NSPoint(x: rect.minX + Self.ringDiameter / 2, y: rect.midY))
        case .meter(let share):
            drawMeter(share, in: rect)
        case .row(let elements, let gap):
            var x = rect.minX
            for element in elements {
                let width = width(of: element, height: rect.height, metrics)
                draw(element, in: NSRect(x: x, y: rect.minY, width: width, height: rect.height), metrics)
                x += width + gap
            }
        case .column(let elements, let isCentered):
            let height = metrics.lineHeight
            let top = rect.midY + height * CGFloat(elements.count) / 2
            for (index, element) in elements.enumerated() {
                var line = NSRect(x: rect.minX, y: top - CGFloat(index + 1) * height, width: rect.width, height: height)
                if case .graph(nil) = element {} else {
                    line.size.width = width(of: element, height: height, metrics)
                }
                if isCentered { line.origin.x = rect.midX - line.width / 2 }
                draw(element, in: line, metrics)
            }
        }
    }

    private func draw(_ value: Value, in line: NSRect, _ metrics: Metrics) {
        var x = line.minX
        if let icon = value.icon {
            let size = iconSize(icon, metrics)
            icon.draw(in: NSRect(x: x, y: line.midY - size / 2, width: size, height: size), color: value.color.withAlphaComponent(0.85), set: look.icons,
                      lineScale: icon.isArrow ? look.font.available(look.weight).arrowScale : 1)
            x += size + Self.cellGap
        }
        x += numberWidth(value, metrics)
        // A word takes the place of the unit, too.
        if value.unit.isEmpty { x = line.maxX }
        let baseline = metrics.number.baseline(in: line)
        metrics.number.draw(value.number, at: NSPoint(x: x - metrics.number.width(of: value.number), y: baseline), color: value.color)
        unitFont(value, metrics).draw(value.unit, at: NSPoint(x: x + unitGap(value, metrics), y: baseline), color: value.color.withAlphaComponent(0.85))
    }

    /// Fills clockwise from the top.
    private func drawRing(_ share: Double?, color: NSColor, lineWidth: CGFloat, _ content: RingContent, center: NSPoint) {
        let radius = (Self.ringDiameter - lineWidth) / 2
        let circle = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        circle.lineWidth = lineWidth
        Self.textColor.withAlphaComponent(0.2).setStroke()
        circle.stroke()
        color.setStroke()
        if let share, share >= 0.995 {
            circle.stroke()
        } else if let share, share > 0 {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * CGFloat(share), clockwise: true)
            arc.lineWidth = lineWidth
            arc.lineCapStyle = .round
            arc.stroke()
        }

        switch content {
        case .icon(let icon, let color):
            let size = Self.ringDiameter / 2
            icon.draw(in: NSRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size), color: color, set: look.icons)
        case .number(let number, let size):
            let wanted = look.font.font(size: size, weight: look.weight)
            let space = Self.ringDiameter - 2 * lineWidth - 1.5
            let font = look.font.font(size: size * min(1, space / wanted.width(of: number)), weight: look.weight)
            let inside = NSRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
            font.draw(number, at: NSPoint(x: center.x - font.width(of: number) / 2, y: font.baseline(in: inside)), color: Self.textColor)
        }
    }

    /// How many of the eight segments light up. Any load lights the first one.
    static func litSegments(_ share: Double?) -> Int {
        guard let share, share > 0 else { return 0 }
        return min(8, max(1, Int((share * 8).rounded())))
    }

    private func drawMeter(_ share: Double?, in rect: NSRect) {
        let lit = Self.litSegments(share)
        let pitch = Self.segment.height + Self.segmentGap
        let bottom = rect.midY - (8 * pitch - Self.segmentGap) / 2
        for index in 0..<8 {
            let color = index == 7 ? Self.hotColor : index > 4 ? Self.warmColor : Self.calmColor
            (index < lit ? color : Self.textColor.withAlphaComponent(0.17)).setFill()
            let segment = NSRect(origin: NSPoint(x: rect.minX, y: bottom + CGFloat(index) * pitch), size: Self.segment)
            NSBezierPath(roundedRect: segment, xRadius: 0.5, yRadius: 0.5).fill()
        }
    }

    /// Side by side below the content.
    private func drawBars(_ loads: [Load], color: NSColor, in frame: NSRect) {
        let gap: CGFloat = 2
        let height: CGFloat = 1.5
        let width = (frame.width - gap * CGFloat(loads.count - 1)) / CGFloat(max(loads.count, 1))
        for (index, load) in loads.enumerated() {
            var bar = NSRect(x: frame.minX + CGFloat(index) * (width + gap), y: 0.5, width: width, height: height)
            Self.textColor.withAlphaComponent(0.2).setFill()
            NSBezierPath(roundedRect: bar, xRadius: height / 2, yRadius: height / 2).fill()
            guard let share = load.share else { continue }
            bar.size.width = max(height, width * CGFloat(min(share, 1)))
            (load.isProcessor && share >= 0.9 ? Self.hotColor : color).setFill()
            NSBezierPath(roundedRect: bar, xRadius: height / 2, yRadius: height / 2).fill()
        }
    }

    /// One capsule behind everything, with the loads of CPU and GPU as lines at its bottom.
    private func drawGlass(in rect: NSRect, around groups: [Placed]) {
        let isDark = NSAppearance.currentDrawing().isDark
        let capsule = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        NSGradient(starting: NSColor(white: 1, alpha: isDark ? 0.11 : 0.85), ending: NSColor(white: 1, alpha: isDark ? 0.055 : 0.6))?
            .draw(in: capsule, angle: -90)
        NSGraphicsContext.saveGraphicsState()
        capsule.addClip()
        color(.cpu).setFill()
        for placed in groups {
            guard let load = placed.group.loads.first(where: \.isProcessor), let share = load.share else { continue }
            NSRect(x: placed.frame.minX, y: 0, width: placed.frame.width * CGFloat(min(share, 1)), height: 1.5).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: 4.75, yRadius: 4.75)
        border.lineWidth = 0.5
        NSColor(white: isDark ? 1 : 0, alpha: isDark ? 0.12 : 0.1).setStroke()
        border.stroke()
    }

    /// Newest value on the right.
    private func drawCurve(_ values: [Double], color: NSColor, in rect: NSRect) {
        guard values.count > 1 else { return }
        let step = rect.width / CGFloat(RateHistory.capacity - 1)
        let (bottom, top) = (rect.minY + 1.5, rect.maxY - 3.5)
        let points = values.enumerated().map { index, value in
            NSPoint(x: rect.maxX - CGFloat(values.count - 1 - index) * step, y: bottom + (top - bottom) * CGFloat(value))
        }
        let line = NSBezierPath()
        line.lineWidth = 1
        line.move(to: points[0])
        for (previous, next) in zip(points, points.dropFirst()) {
            let middle = (previous.x + next.x) / 2
            line.curve(to: next, controlPoint1: NSPoint(x: middle, y: previous.y), controlPoint2: NSPoint(x: middle, y: next.y))
        }
        let area = NSBezierPath()
        area.append(line)
        area.line(to: NSPoint(x: rect.maxX, y: rect.minY))
        area.line(to: NSPoint(x: points[0].x, y: rect.minY))
        area.close()
        color.withAlphaComponent(0.26).setFill()
        area.fill()
        color.withAlphaComponent(0.45).setStroke()
        line.stroke()
    }
}

extension NSColor {
    /// Picks one of two colors, given as 0xRRGGBB, whenever it is drawn.
    static func adapting(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = appearance.isDark ? dark : light
            func channel(_ shift: Int) -> CGFloat { CGFloat(value >> shift & 0xFF) / 255 }
            return NSColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: 1)
        }
    }
}

private extension NSAppearance {
    var isDark: Bool {
        let match = bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark])
        return match == .darkAqua || match == .vibrantDark
    }
}
