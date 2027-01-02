import AppKit
import NetMetCore

/// Draws the whole panel for one state. Everything is drawn anew each time, in the same pass that finds out what can be clicked.
struct PanelScene {
    /// The standard size and, for the width, also the smallest one. See `PanelLayout` for others.
    static let size = NSSize(width: 640, height: 635)
    static let radius: CGFloat = 12
    static let margin: CGFloat = 20
    static let tabHeight: CGFloat = 100
    static let toolHeight: CGFloat = 44
    static let rowHeight: CGFloat = 28
    /// The title above the chart, inside the body.
    static let headHeight: CGFloat = 44
    /// With more adapters or disks than this, their list scrolls.
    static let visibleSources = 3
    /// A little higher than three rows, so that a part of the next one shows that there are more.
    static let sourceListHeight: CGFloat = 92

    let state: PanelState
    let canvas: PanelCanvas
    let layout: PanelLayout
    /// How much smaller titles and icons on the tabs are.
    private let tabScale: CGFloat

    init(state: PanelState, canvas: PanelCanvas) {
        self.state = state
        self.canvas = canvas
        layout = state.layout
        tabScale = Self.tabScale(state)
    }

    /// Up to six tabs always have enough space. With more, all get smaller together until the longest title fits.
    static func tabScale(_ state: PanelState) -> CGFloat {
        let devices = state.devices
        guard devices.count > 6 else { return 1 }
        // Bold, so that nothing changes with the selection.
        func isTooWide(_ scale: CGFloat) -> Bool {
            let font = tabFont(scale, isBold: true)
            return devices.enumerated().contains { index, device in
                21 * scale + PanelCanvas.width(device.title, font) > state.layout.tabFrame(index, of: devices.count).width - 2 * tabPadding(devices.count)
            }
        }
        var scale: CGFloat = 1
        while scale > 0.5, isTooWide(scale) { scale -= 0.02 }
        return scale
    }

    private static func tabFont(_ scale: CGFloat, isBold: Bool) -> NSFont {
        guard scale < 1 else { return isBold ? PanelFont.bold : PanelFont.text }
        return .monospacedDigitSystemFont(ofSize: 13 * scale, weight: isBold ? .semibold : .regular)
    }

    private static func tabPadding(_ count: Int) -> CGFloat { count > 6 ? 8 : count > 5 ? 10 : 12 }

    func draw() {
        let outside = NSRect(origin: .zero, size: state.size)
        // Maximized, it reaches into the corners of the screen.
        let radius = state.isMaximized ? 0 : Self.radius
        canvas.rounded(outside, radius: radius) {
            canvas.fill(outside, PanelColor.surface)
            canvas.shifted(x: 1, y: 1) {
                let body = layout.body
                tabs()
                canvas.shifted(y: body.minY - state.scroll, visible: body) {
                    if let page = state.page {
                        draw(page)
                    } else if state.device == .cooling {
                        cooling()
                    } else {
                        chart()
                        settings()
                    }
                }
                scrollBar(body)
                tools(top: body.maxY)
            }
        }
        canvas.border(outside, PanelColor.border, radius: radius)
        if !state.isMaximized { grip() }
        canvas.shifted(x: 1, y: 1) {
            liftedTab()
            if state.list != nil { canvas.layer += 1 }
            list()
        }
        focusRing()
    }

    /// Two short lines across the corner that has the most room to grow.
    private func grip() {
        let isLeft = state.grip.contains(.left), isTop = state.grip.contains(.top)
        let corner = NSPoint(x: isLeft ? 0 : state.size.width, y: isTop ? 0 : state.size.height)
        let (x, y): (CGFloat, CGFloat) = (isLeft ? 1 : -1, isTop ? 1 : -1)
        let near: CGFloat = 4
        let ends: [CGFloat] = [8, 12]
        for far in ends {
            canvas.line([NSPoint(x: corner.x + x * near, y: corner.y + y * far), NSPoint(x: corner.x + x * far, y: corner.y + y * near)], PanelColor.dim, width: 1)
        }
    }

    /// Only if the panel is lower than its content.
    private func scrollBar(_ body: NSRect) {
        guard layout.scrollLimit > 0 else { return }
        let height = body.height * body.height / layout.bodyHeight
        let y = body.minY + (body.height - height) * state.scroll / layout.scrollLimit
        canvas.fill(NSRect(x: layout.width - 6, y: y + 2, width: 3, height: height - 4), PanelColor.radio, radius: 1.5)
    }

    private func focusRing() {
        guard state.showsFocus, state.list == nil, state.renaming == nil, let item = canvas.items.last(where: { $0.id == state.focused }) else { return }
        canvas.shifted(visible: item.clip == .infinite ? nil : item.clip) {
            // Tabs and tools fill their place, so the ring goes inside there.
            let frame = item.role == .tab ? (item.focusFrame ?? item.frame).insetBy(dx: 5, dy: 5) : (item.focusFrame ?? item.frame)
            canvas.border(frame.insetBy(dx: -3, dy: -3), PanelColor.text, width: 2, radius: item.focusRadius + 3)
        }
    }

    // MARK: Tabs

    private func tabs() {
        let devices = state.devices
        let selected = state.page == nil ? state.device : nil
        canvas.fill(NSRect(x: 0, y: Self.tabHeight - 1, width: layout.width, height: 1), selected == nil ? PanelColor.divider : PanelColor.border)
        // The selected one is the last, because its background covers the line between its neighbors.
        let order = devices.indices.filter { devices[$0] != selected } + devices.indices.filter { devices[$0] == selected }
        for index in order {
            let device = devices[index]
            var frame = layout.tabFrame(index, of: devices.count)
            if state.drag?.device == device {
                canvas.fill(frame, PanelColor.chart)
                canvas.border(frame, PanelColor.border)
                continue
            }
            let isMoving = state.tabPositions[device] != nil
            if let x = state.tabPositions[device] { frame.origin.x = x }
            if device == selected {
                canvas.fill(frame, PanelColor.chart)
                for (x, isAtEdge) in [(frame.minX, frame.minX <= 0), (frame.maxX - 1, frame.maxX >= layout.width)] where !isAtEdge {
                    canvas.fill(NSRect(x: x, y: 0, width: 1, height: Self.tabHeight), PanelColor.border)
                }
                canvas.fill(NSRect(x: frame.minX, y: 0, width: frame.width, height: 2), PanelColor.accent)
            } else {
                if state.hovered == Self.id(device), state.drag == nil {
                    canvas.fill(NSRect(x: frame.minX, y: 0, width: frame.width, height: Self.tabHeight - 1), PanelColor.hover)
                }
                let before = index > 0 ? devices[index - 1] : nil
                if let before, before != selected, before != state.drag?.device, !isMoving {
                    canvas.fill(NSRect(x: frame.minX, y: 20, width: 1, height: 64), PanelColor.divider)
                }
            }
            tab(device, in: frame, isSelected: device == selected)
        }
        // The keyboard and VoiceOver go from left to right.
        for (index, device) in devices.enumerated() {
            var frame = layout.tabFrame(index, of: devices.count)
            if let x = state.tabPositions[device] { frame.origin.x = x }
            let summary = state.summary(of: device).map(\.text).joined(separator: ", ")
            canvas.add(PanelItem(id: Self.id(device), role: .tab, frame: frame, label: device.title, value: summary, action: .show(device),
                                 isOn: device == selected, group: "tabs", focusRadius: 6))
        }
    }

    static func id(_ device: PanelDevice) -> String { "tab.\(device.rawValue)" }

    private func liftedTab() {
        guard let drag = state.drag, let index = state.devices.firstIndex(of: drag.device) else { return }
        let width = layout.tabFrame(index, of: state.devices.count).width
        let frame = NSRect(x: drag.left, y: 5, width: width, height: Self.tabHeight)
        canvas.layer += 1
        canvas.shadow(y: 8, blur: 20, opacity: 0.5) {
            canvas.fill(frame, PanelColor.lifted, radius: 6)
            canvas.border(frame, PanelColor.accent, radius: 6)
        }
        tab(drag.device, in: frame, isSelected: false)
    }

    private func tab(_ device: PanelDevice, in frame: NSRect, isSelected: Bool) {
        let color = PanelColor.device(device)
        let left = frame.minX + Self.tabPadding(state.devices.count)
        let width = frame.maxX - (left - frame.minX) - left
        let isHovered = state.hovered == Self.id(device) || state.drag?.device == device
        canvas.icon(.grip, NSRect(x: (frame.midX - 7).rounded(), y: frame.minY + 3, width: 14, height: 14),
                    PanelColor.dim.withAlphaComponent(isHovered ? 1 : 0.75), lineWidth: 2)
        let size = 16 * tabScale
        canvas.icon(device.icon, NSRect(x: left, y: frame.minY + 25 - size / 2, width: size, height: size), color)
        let nameFont = Self.tabFont(tabScale, isBold: isSelected)
        canvas.text(device.title, x: left + 21 * tabScale, baseline: PanelFont.baseline(nameFont, top: frame.minY + 16, height: 18), nameFont,
                    isSelected ? PanelColor.text : PanelColor.dim, limit: width - 21 * tabScale)
        values(state.summary(of: device), x: left, top: frame.minY + 36, width: width)
        canvas.shifted(x: left, y: frame.minY + 60) { miniature(device, color, width: width) }
    }

    /// The values on a tab. In a fixed unit they can be very long. Then they get smaller.
    private func values(_ values: [PanelValue], x: CGFloat, top: CGFloat, width: CGFloat) {
        func total(_ number: NSFont, _ unit: NSFont) -> CGFloat {
            values.reduce(12 * CGFloat(values.count - 1)) { sum, value in
                sum + PanelCanvas.width(value.number, number) + (value.unit.isEmpty ? 0 : 3 + PanelCanvas.width(value.unit, unit))
            }
        }
        var fonts = (number: PanelFont.bold, unit: PanelFont.small)
        let baseline = PanelFont.baseline(fonts.number, top: top, height: 18)
        let scale = width / total(fonts.number, fonts.unit)
        if scale < 1 {
            func smaller(_ font: NSFont, _ weight: NSFont.Weight) -> NSFont {
                .monospacedDigitSystemFont(ofSize: floor(font.pointSize * scale * 10) / 10, weight: weight)
            }
            fonts = (smaller(fonts.number, .semibold), smaller(fonts.unit, .regular))
            // The space between the values stays, and small fonts are a little wider than their size says.
            while state.devices.count > 6, fonts.unit.pointSize > 4, total(fonts.number, fonts.unit) > width {
                fonts = (.monospacedDigitSystemFont(ofSize: fonts.number.pointSize - 0.2, weight: .semibold),
                         .monospacedDigitSystemFont(ofSize: fonts.unit.pointSize - 0.2, weight: .regular))
            }
        }
        var x = x
        for value in values {
            let isMissing = value.isMissing
            x += canvas.text(value.number, x: x, baseline: baseline, fonts.number, isMissing ? PanelColor.dim : PanelColor.text(value.heat))
            if !value.unit.isEmpty { x += 3 + canvas.text(value.unit, x: x + 3, baseline: baseline, fonts.unit, PanelColor.dim) }
            x += 12
        }
    }

    /// The first curve of a device, or both if they are mirrored.
    private func miniature(_ device: PanelDevice, _ color: NSColor, width: CGFloat) {
        let height: CGFloat = 26
        // The tab has one value for reading and writing together, and so has its curve.
        if device == .cooling, state.availableFans.isEmpty { return }
        let chart = PanelChart(device, state, isSum: device == .disk ? true : nil)
        let ages = state.history.ages
        canvas.shifted(visible: NSRect(x: 0, y: -1, width: width, height: height + 2)) {
            for series in chart.isMirrored ? chart.series : Array(chart.series.prefix(1)) {
                let base: CGFloat = series.side == .whole ? height : height / 2
                draw(series, color: color, width: 1.25, opacity: 0.2, base: base) { index, share in
                    let share = CGFloat(min(max(share, 0), 1))
                    let y = switch series.side {
                    case .whole: height - 1 - share * (height - 2)
                    case .upper: height / 2 - share * (height / 2 - 1)
                    case .lower: height / 2 + share * (height / 2 - 1)
                    }
                    return NSPoint(x: width * (1 - CGFloat(ages[index] / state.history.range.seconds)), y: y)
                }
            }
        }
    }

    /// Areas and lines, interrupted where values are missing.
    func draw(_ series: PanelChart.Series, color: NSColor, width: CGFloat, opacity: CGFloat, base: CGFloat, point: (Int, Double) -> NSPoint) {
        for run in PanelChart.runs(series.shares, isAfterGap: state.history.isAfterGap) {
            let points = PanelChart.widened(run.compactMap { index in series.shares[index].map { point(index, $0) } })
            guard let first = points.first, let last = points.last else { continue }
            if series.isFilled {
                canvas.polygon([NSPoint(x: first.x, y: base)] + points + [NSPoint(x: last.x, y: base)], fill: color.withAlphaComponent(opacity))
            }
            switch series.stroke {
            case .solid: canvas.line(points, color, width: width)
            case .dashed: canvas.line(points, color, width: width, dash: [7, 4])
            case .dotted: canvas.line(points, color, width: width, dash: [2, 4], isRound: true)
            }
        }
    }

    // MARK: Chart

    /// `addition` is gray and stands next to the title, or behind `end` if there is enough space for all of it.
    func head(_ title: String, _ addition: String, limit: CGFloat, behind end: CGFloat? = nil) {
        let baseline = PanelFont.baseline(PanelFont.title, top: 14, height: 24)
        let x = max(Self.margin + canvas.text(title, x: Self.margin, baseline: baseline, PanelFont.title, PanelColor.text) + 8, (end ?? 0) + 12)
        if end == nil || PanelCanvas.width(addition, PanelFont.text) <= limit - x {
            canvas.text(addition, x: x, baseline: baseline, PanelFont.text, PanelColor.dim, limit: limit - x)
        }
        canvas.add(PanelItem(id: "title", role: .text, frame: NSRect(x: Self.margin, y: 14, width: 300, height: 24), label: addition.isEmpty ? title : "\(title), \(addition)"))
    }

    private func chart() {
        canvas.fill(NSRect(x: 0, y: 0, width: layout.width, height: layout.chartHeight - 1), PanelColor.chart)
        canvas.fill(NSRect(x: 0, y: layout.chartHeight - 1, width: layout.width, height: 1), PanelColor.border)
        head()
        if state.showsCores { return cores() }
        if state.showsQuality { return quality() }
        if state.showsHealth { return health() }
        canvas.shifted(y: Self.headHeight) { plot() }
    }

    /// The title of the device, and on the right what its curves show.
    func head() {
        let rate = PanelChoice.refreshRate(state.settings.refreshRate)
        let range = PanelChoice.timeRange(state.settings.timeRange)
        /// Where a text with an icon and an arrow starts.
        func start(_ title: String, right: CGFloat) -> CGFloat { right - 17 - PanelCanvas.width(title, PanelFont.text) - 22 }
        // Both light up 8 points beyond their ends, with 12 points in between.
        let rangeRight = start(rate.name, right: layout.width - Self.margin) - 28
        let views = views()
        // The condition is that of all drives, not only of those that count for the rates.
        head(state.device.title, state.showsHealth ? "" : state.subtitle(of: state.device), limit: start(range.name, right: rangeRight) - 16, behind: views?.end)
        if let views { group(tr("Ansicht"), views.choices, x: views.x, y: 15, widths: views.widths, rowHeight: 20) }
        dropDown(.timeRange, range.name, right: rangeRight, y: 13, icon: .history)
        dropDown(.refreshRate, rate.name, right: layout.width - Self.margin, y: 13, icon: .timer)
    }

    /// Text with an arrow that opens a list. `right` is where the arrow ends.
    func dropDown(_ list: PanelList, _ title: String, right: CGFloat, y: CGFloat, icon: PanelIcon? = nil, limit: CGFloat = .infinity) {
        let id = "list.\(list.rawValue)"
        let width = min(PanelCanvas.width(title, PanelFont.text), limit)
        let text = right - 11 - 6 - width
        let left = text - (icon == nil ? 0 : 22)
        let frame = NSRect(x: left - 8, y: y, width: right + 8 - left + 8, height: Self.rowHeight)
        if state.list == list {
            canvas.fill(frame, PanelColor.open, radius: 6)
        } else if state.hovered == id {
            canvas.fill(frame, state.pressed == id ? PanelColor.pressed : PanelColor.hover, radius: 6)
        }
        if let icon { canvas.icon(icon, NSRect(x: left, y: y + 6, width: 16, height: 16), PanelColor.dim) }
        canvas.text(title, x: text, baseline: PanelFont.baseline(PanelFont.text, top: y, height: Self.rowHeight), PanelFont.text, PanelColor.text, limit: limit)
        canvas.icon(.chevronDown, NSRect(x: right - 11, y: y + 7, width: 14, height: 14), PanelColor.dim)
        canvas.add(PanelItem(id: id, role: .popUp, frame: frame, label: list.name, value: title, action: .open(list), focusRadius: 6))
    }

    /// Where the grid of the chart is, in the coordinates of the panel.
    static func grid(_ state: PanelState) -> NSRect? {
        guard state.page == nil else { return nil }
        if state.device == .cooling {
            let places = state.cooling
            return places.tiles.reduce(places.list) { $0.union($1) }.offsetBy(dx: 1, dy: 1 + tabHeight - state.scroll)
        }
        if state.showsHealth { return PanelDrives(count: state.disks.count, in: state.layout).list.offsetBy(dx: 1, dy: 1 + tabHeight - state.scroll) }
        if state.showsCores || state.showsQuality { return PanelCores.frame(in: state.layout).offsetBy(dx: 1, dy: 1 + tabHeight - state.scroll) }
        return PanelPlot(hasRightAxis: PanelChart(state.device, state).right != nil, layout: state.layout).frame.offsetBy(dx: 1, dy: 1 + tabHeight - state.scroll + headHeight)
    }

    /// Where the names of the curves should be, see `PanelState.labels`.
    static func labels(_ state: PanelState) -> [CGFloat] {
        guard state.device != .cooling else { return [] }
        let chart = PanelChart(state.device, state)
        let widths = chart.series.map { PanelCanvas.width($0.label, PanelFont.small) }
        return PanelPlot(hasRightAxis: chart.right != nil, range: state.history.range, layout: state.layout)
            .labels(for: chart, ages: state.history.ages, widths: widths, previous: state.labels[state.device])
    }

    private func plot() {
        let chart = PanelChart(state.device, state)
        let range = state.history.range
        let plot = PanelPlot(hasRightAxis: chart.right != nil, range: range, layout: layout)
        let color = PanelColor.device(state.device)
        let ages = state.history.ages
        let (left, top, right, bottom) = (PanelPlot.left, PanelPlot.top, plot.right, plot.bottom)
        let font = PanelFont.small

        // The grid.
        for (row, y) in plot.lines.enumerated() {
            canvas.fill(NSRect(x: left, y: y, width: right - left, height: 1), row == (chart.isMirrored ? 2 : 4) ? PanelColor.axis : PanelColor.grid)
            axisText(chart.left.labels[row], x: left - 10, y: y + 4.5, align: .right)
            if let axis = chart.right { axisText(axis.labels[row], x: right + 10, y: y + 4.5, align: .left) }
        }
        let marks = range.marks
        for (column, mark) in marks.enumerated() {
            let isLast = column == marks.count - 1
            let x = plot.x(age: range.seconds * (1 - Double(column) / Double(marks.count - 1))).rounded()
            canvas.fill(NSRect(x: x, y: top, width: 1, height: bottom - top), PanelColor.grid)
            canvas.fill(NSRect(x: x, y: bottom, width: 1, height: 4), PanelColor.axis)
            canvas.text(mark, x: isLast ? right : x + 0.5, baseline: bottom + 20, font, PanelColor.dim, align: isLast ? .right : .center)
        }
        // Short units stand above the numbers, long ones start at the margin.
        let isLong = chart.left.unit.count > 3
        canvas.text(chart.left.unit, x: isLong ? Self.margin : left - 10, baseline: top - (isLong ? 12 : 14), font, PanelColor.dim, align: isLong ? .left : .right)
        if let axis = chart.right { canvas.text(axis.unit, x: right + 10, baseline: top - 14, font, PanelColor.dim) }

        extremes(chart, left: PanelPlot.labelX, right: right, baseline: top - 14)

        let mouse = state.mouse.map(canvas.local)
        let marked = mouse.flatMap { plot.sample(at: $0.x, ages: ages) }
        if let marked {
            canvas.fill(NSRect(x: plot.x(age: ages[marked]) - 0.5, y: top, width: 1, height: bottom - top), PanelColor.text.withAlphaComponent(0.7))
        }

        // The curves. The oldest sample can be a little to the left of the grid.
        canvas.shifted(visible: NSRect(x: left, y: top - 2, width: right - left + 2, height: bottom - top + 4)) {
            for series in chart.series {
                let isThin = series.side != .whole || series.stroke == .dashed
                draw(series, color: color, width: isThin ? 1.5 : 1.75, opacity: series.side == .whole ? 0.28 : 0.2, base: plot.y(0, series.side)) { index, share in
                    NSPoint(x: plot.x(age: ages[index]), y: plot.y(share, series.side))
                }
            }
        }
        let known = state.labels[state.device] ?? []
        let labels = known.count == chart.series.count ? known : Self.labels(state)
        for (series, baseline) in zip(chart.series, labels) {
            canvas.text(series.label, x: PanelPlot.labelX, baseline: baseline, font, PanelColor.text, halo: PanelColor.chart)
        }
        for series in chart.series {
            if let share = series.shares.last ?? nil {
                let point = NSPoint(x: right, y: plot.y(share, series.side))
                canvas.circle(point, diameter: 10, fill: PanelColor.chart)
                canvas.circle(point, diameter: 6, fill: color)
            }
            if let marked, let share = series.shares[marked] {
                let point = NSPoint(x: plot.x(age: ages[marked]), y: plot.y(share, series.side))
                canvas.circle(point, diameter: 11, fill: .white)
                canvas.circle(point, diameter: 7, fill: color)
            }
        }
        if state.device == .network, !state.isConnected { noConnection(in: plot.frame.offsetBy(dx: 0, dy: -14)) }
        if let marked { readout(chart, marked, plot: plot, color: color) }

        let summary = state.lines(of: state.device).map { "\(tr($0.name)) \($0.value?.text ?? "")" }.joined(separator: ", ")
        canvas.add(PanelItem(id: "chart", role: .image, frame: plot.frame, label: tr("Verlauf der letzten {}", tr(range == .one ? "60 Sekunden" : range.title)), value: summary))
    }

    /// The lowest and the highest reading of every curve in one line. In a fixed unit they can be very long. Then they get smaller.
    private func extremes(_ chart: PanelChart, left: CGFloat, right: CGFloat, baseline: CGFloat) {
        var parts: [(text: String, color: NSColor, isBold: Bool, space: CGFloat)] = []
        var spoken: [String] = []
        for series in chart.series {
            guard let extremes = series.extremes else { continue }
            parts.append((series.name, PanelColor.dim, false, parts.isEmpty ? 0 : 20))
            for (name, value) in [("Min", extremes.lowest), ("Max", extremes.highest)] {
                parts.append((name, PanelColor.dim, false, 8))
                parts.append((value.text, PanelColor.text(value.heat), true, 4))
            }
            spoken.append(tr("{} mindestens {}, höchstens {}", series.name, extremes.lowest.text, extremes.highest.text))
        }
        guard !parts.isEmpty else { return }
        func width(_ scale: CGFloat) -> CGFloat {
            parts.reduce(0) { $0 + $1.space * scale + PanelCanvas.width($1.text, font($1.isBold, scale)) }
        }
        func font(_ isBold: Bool, _ scale: CGFloat) -> NSFont {
            scale == 1 ? (isBold ? PanelFont.smallBold : PanelFont.small) : .monospacedDigitSystemFont(ofSize: 11 * scale, weight: isBold ? .semibold : .regular)
        }
        var scale: CGFloat = 1
        // Small fonts are a little wider than their size says, so one division is not enough.
        while scale > 0.5, width(scale) > right - left { scale -= 0.02 }
        var x = left
        for part in parts {
            x += part.space * scale
            x += canvas.text(part.text, x: x, baseline: baseline, font(part.isBold, scale), part.color)
        }
        canvas.add(PanelItem(id: "extremes", role: .text, frame: NSRect(x: left, y: baseline - 12, width: x - left, height: 16),
                             label: tr("Kleinste und größte Messwerte im Zeitraum"), value: spoken.joined(separator: "; ")))
    }

    /// In a fixed unit the numbers on the axis can be very long. Then they get smaller.
    private func axisText(_ text: String, x: CGFloat, y: CGFloat, align: PanelCanvas.Alignment) {
        let width = PanelCanvas.width(text, PanelFont.small)
        let font = width <= 38 ? PanelFont.small : .monospacedDigitSystemFont(ofSize: floor(11 * 38 / width * 10) / 10, weight: .regular)
        canvas.text(text, x: x, baseline: y, font, PanelColor.dim, align: align)
    }

    func text(age: Double) -> String {
        guard state.history.range == .one else { return TimeRange.text(age: Int(age.rounded())) }
        let seconds = PanelAxis.text(state.settings.refreshRate == .half ? (age * 2).rounded() / 2 : age.rounded(), locale: state.locale)
        return seconds == "0" ? tr("jetzt") : tr("vor {} s", seconds)
    }

    /// The values under the mouse.
    private func readout(_ chart: PanelChart, _ index: Int, plot: PanelPlot, color: NSColor) {
        let age = state.history.ages[index]
        let x = plot.x(age: age)
        // From top to bottom like the curves.
        let series = chart.isMirrored ? chart.series : chart.series.sorted { ($0.shares[index] ?? 0) > ($1.shares[index] ?? 0) }
        let hasSamples = chart.series.contains { $0.stroke != .solid }
        // Kilobits of a fast line have many digits.
        let needed = series.map { series in
            let value = series.value(index)
            let unit = value.unit.isEmpty ? 0 : PanelCanvas.width(value.unit, PanelFont.small) + 3
            return 26 + (hasSamples ? 24 : 0) + PanelCanvas.width(series.name, PanelFont.text) + 8 + PanelCanvas.width(value.number, PanelFont.bold) + unit
        }
        let size = NSSize(width: max(168, (needed.max() ?? 0).rounded(.up)), height: 36 + 20 * CGFloat(series.count))
        let isRight = x + 14 + size.width <= plot.right
        let frame = NSRect(x: (isRight ? x + 14 : x - 14 - size.width).rounded(), y: 36, width: size.width, height: size.height)
        canvas.layer += 1
        canvas.fill(frame, PanelColor.readout, radius: 6)
        canvas.border(frame, PanelColor.readoutBorder, radius: 6)
        let (left, right) = (frame.minX + 13, frame.maxX - 13)
        canvas.text(text(age: age), x: left, baseline: PanelFont.baseline(PanelFont.small, top: frame.minY + 9, height: 16), PanelFont.small, PanelColor.dim)
        for (row, series) in series.enumerated() {
            let top = frame.minY + 27 + 20 * CGFloat(row)
            var name = left
            if hasSamples {
                let line = [NSPoint(x: left + 1, y: top + 10), NSPoint(x: left + 15, y: top + 10)]
                switch series.stroke {
                case .solid: canvas.line(line, color, width: 2)
                case .dashed: canvas.line(line, color, width: 2, dash: [5, 3])
                case .dotted: canvas.line(line, color, width: 2, dash: [1.5, 3.5], isRound: true)
                }
                name += 24
            }
            let baseline = PanelFont.baseline(PanelFont.text, top: top, height: 20)
            canvas.text(series.name, x: name, baseline: baseline, PanelFont.text, PanelColor.text)
            let value = series.value(index)
            var end = right
            if !value.unit.isEmpty { end -= canvas.text(value.unit, x: right, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right) + 3 }
            canvas.text(value.number, x: end, baseline: baseline, PanelFont.bold, value.isMissing ? PanelColor.dim : PanelColor.text(value.heat), align: .right)
        }
        canvas.layer -= 1
    }

    // MARK: Tools

    static func id(_ page: PanelPage) -> String { "page.\(page.rawValue)" }

    private func tools(top: CGFloat) {
        canvas.fill(NSRect(x: 0, y: top, width: layout.width, height: 1), PanelColor.divider)
        var x: CGFloat = 12
        for page in PanelPage.allCases {
            let width = 16 + 16 + 6 + PanelCanvas.width(page.title, PanelFont.text)
            tool(id: Self.id(page), page.icon, page.title, frame: NSRect(x: x, y: top + 8, width: width, height: Self.rowHeight), action: .toggle(page), isOn: state.page == page)
            if page == .system, state.pendingUpdate != nil {
                canvas.circle(NSPoint(x: x + 24, y: top + 15), diameter: 8, fill: state.page == page ? PanelColor.accent : PanelColor.surface)
                canvas.circle(NSPoint(x: x + 24, y: top + 15), diameter: 6, fill: state.page == page ? PanelColor.onAccent : PanelColor.accent)
            }
            x += width + 8
        }
        let quit = tr("NetMet beenden")
        let width = 16 + 16 + 6 + PanelCanvas.width(quit, PanelFont.text)
        let right = NSRect(x: layout.width - 12 - width, y: top + 8, width: width, height: Self.rowHeight)
        let beside = NSRect(x: right.minX - 8 - 32, y: right.minY, width: 32, height: right.height)
        tool(id: "pin", .pin, "Immer geöffnet lassen", frame: beside.offsetBy(dx: -8 - 32, dy: 0), action: .togglePinned, isOn: state.isPinned, showsTitle: false)
        tool(id: "maximize", state.isMaximized ? .restore : .maximize, state.isMaximized ? "Wiederherstellen" : "Maximieren",
             frame: beside, action: .toggleMaximized, isOn: false, showsTitle: false)
        tool(id: "quit", .power, quit, frame: right, action: .quit, isOn: false)
    }

    /// Without its title, which gets translated, the button shows it when the mouse rests on it.
    private func tool(id: String, _ icon: PanelIcon, _ title: String, frame: NSRect, action: PanelAction, isOn: Bool, showsTitle: Bool = true) {
        let title = tr(title)
        if isOn {
            canvas.fill(frame, PanelColor.accent, radius: 6)
        } else if state.hovered == id {
            canvas.fill(frame, state.pressed == id ? PanelColor.pressed : PanelColor.hover, radius: 6)
        }
        canvas.icon(icon, NSRect(x: frame.minX + 8, y: frame.minY + 6, width: 16, height: 16), isOn ? PanelColor.onAccent : PanelColor.dim)
        if showsTitle {
            canvas.text(title, x: frame.minX + 30, baseline: PanelFont.baseline(PanelFont.text, top: frame.minY, height: frame.height), PanelFont.text, isOn ? PanelColor.onAccent : PanelColor.text)
        }
        canvas.add(PanelItem(id: id, role: .button, frame: frame, label: title, action: action, isOn: isOn, focusRadius: 6, help: showsTitle ? nil : title))
    }

    // MARK: List

    static func id(entry index: Int) -> String { "entry.\(index)" }

    private func list() {
        guard let list = state.list, let anchor = canvas.items.first(where: { $0.id == "list.\(list.rawValue)" })?.frame.offsetBy(dx: -1, dy: -1) else { return }
        let choices = list.choices
        let size = NSSize(width: list.width, height: 10 + 24 * CGFloat(choices.count))
        let panelHeight = state.size.height - 2
        // Below the text if there is enough space, otherwise above it.
        let below = anchor.maxY + 4
        let y = below + size.height + 4 <= panelHeight ? below : max(4, anchor.minY - 4 - size.height)
        let right = min(anchor.maxX, layout.width - 16)
        let frame = NSRect(x: right - size.width, y: y, width: size.width, height: size.height)
        canvas.shadow(y: 8, blur: 20, opacity: 0.45) {
            canvas.fill(frame, PanelColor.list, radius: 8)
            canvas.border(frame, PanelColor.listBorder, radius: 8)
        }
        for (index, choice) in choices.enumerated() {
            let row = NSRect(x: frame.minX + 5, y: frame.minY + 5 + 24 * CGFloat(index), width: size.width - 10, height: 24)
            let id = Self.id(entry: index)
            if state.hovered == id { canvas.fill(row, PanelColor.listHover, radius: 4) }
            let isOn = state.settings.contains(choice)
            if isOn { canvas.icon(.check, NSRect(x: row.minX + 8, y: row.minY + 4, width: 16, height: 16), PanelColor.accent, lineWidth: 2) }
            let baseline = PanelFont.baseline(PanelFont.text, top: row.minY, height: row.height)
            canvas.text(choice.name, x: row.minX + 32, baseline: baseline, PanelFont.text, PanelColor.text)
            if let detail = choice.detail {
                canvas.text(detail, x: row.maxX - 10, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right)
            }
            canvas.add(PanelItem(id: id, role: .menuItem, frame: row, label: choice.title, action: .choose(choice), isOn: isOn))
        }
    }
}
