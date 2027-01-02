import AppKit
import NetMetCore

/// The pages that take the place of the chart.
extension PanelScene {
    private static let contentY: CGFloat = 48

    func draw(_ page: PanelPage) {
        canvas.shifted(x: layout.pageX) {
            head(page.title, page == .system ? tr("Version {}", state.version) : "", limit: Self.margin + layout.pageWidth)
            switch page {
            case .look: look()
            case .units: units()
            case .overlay: overlay()
            case .system: system()
            }
        }
    }

    // MARK: Look

    private func look() {
        for (index, design) in Design.allCases.enumerated() {
            let column = layout.pageColumn(index % 5, of: 5, gap: 12, in: layout.pageWidth)
            miniature(design, NSRect(x: Self.margin + column.x, y: Self.contentY + 72 * CGFloat(index / 5), width: column.width, height: 44))
        }

        var y = Self.contentY + 148
        let x = Self.margin + 104
        let width = layout.pageWidth - 104
        /// Translates the title.
        func label(_ title: String, isEnabled: Bool = true) {
            canvas.faded(isEnabled ? 1 : 0.42) {
                canvas.text(tr(title), x: Self.margin, baseline: PanelFont.baseline(PanelFont.text, top: y, height: 28), PanelFont.text, PanelColor.text)
            }
        }
        /// Choices of the same kind.
        func row(_ title: String, _ choices: [PanelChoice], columns: Int, font: (PanelChoice) -> NSFont? = { _ in nil }) {
            label(title, isEnabled: choices.contains(where: state.isEnabled))
            let widths = Self.columnWidths(choices.map { PanelCanvas.width($0.title, font($0) ?? PanelFont.smallBold) }, columns: columns, width: width - 4)
            group(title, choices.map { ($0, $0.title) }, x: x, y: y, widths: widths, rowHeight: 24, font: font)
            y += 24 * CGFloat((choices.count + columns - 1) / columns) + 4 + 10
        }

        let hasIcons = state.isEnabled(.icons(state.settings.icons))
        label("Icons", isEnabled: hasIcons)
        canvas.faded(hasIcons ? 1 : 0.42) {
            for (index, set) in IconSet.allCases.enumerated() {
                let column = layout.pageColumn(index % 3, of: 3, gap: 7, in: width)
                icons(set, NSRect(x: x + column.x, y: y + 32 * CGFloat(index / 3), width: column.width, height: 28))
            }
        }
        y += 70
        label("Farbe")
        colors(x: x + 4, y: y, right: x + width)
        y += 38
        row("Graph", GraphStyle.allCases.map { .graph($0) }, columns: 5)
        row("Schrift", FontStyle.allCases.map { .font($0) }, columns: 5) { choice in
            guard case .font(let font) = choice else { return nil }
            return font.font(size: 11, weight: font == state.settings.font ? .semibold : .standard)
        }
        row("Schriftgröße", FontSize.allCases.map { .size($0) }, columns: 4)
        row("Schriftdicke", FontWeight.allCases.map { .weight($0) }, columns: 5)
    }

    /// Equal widths, unless a text needs more space. `texts` go from left to right in rows of `columns`.
    static func columnWidths(_ texts: [CGFloat], columns: Int, width: CGFloat) -> [CGFloat] {
        let needed = (0..<columns).map { column -> CGFloat in
            let widest = stride(from: column, to: texts.count, by: columns).map { texts[$0] }.max() ?? 0
            return widest + 12
        }
        let equal = width / CGFloat(columns)
        guard needed.contains(where: { $0 > equal }) else { return needed.map { _ in equal } }
        // What is left over is the same for all.
        let rest = (width - needed.reduce(0, +)) / CGFloat(columns)
        return needed.map { $0 + rest }
    }

    /// Drawn like the display itself, with everything else as the user has set it up.
    private func miniature(_ design: Design, _ frame: NSRect) {
        let choice = PanelChoice.design(design)
        let isOn = state.settings.contains(choice)
        let edge: CGFloat = isOn ? 2 : 1
        canvas.fill(frame.insetBy(dx: -edge, dy: -edge), isOn ? PanelColor.accent : PanelColor.border, radius: 5 + edge)
        canvas.fill(frame, PanelColor.preview, radius: 5)
        if let image = state.previews[design] {
            let scale = min(1.5, (frame.width - 12) / image.size.width, (frame.height - 8) / image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            canvas.image(image, NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height))
        }
        let font = isOn ? PanelFont.smallBold : PanelFont.small
        canvas.text(choice.title, x: frame.midX, baseline: PanelFont.baseline(font, top: frame.maxY + 4, height: 16), font, isOn ? PanelColor.text : PanelColor.dim, align: .center)
        canvas.add(PanelItem(id: choice.id, role: .choice, frame: NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: 64), label: choice.title,
                             action: .choose(choice), isOn: isOn, group: "Design", focusFrame: frame.insetBy(dx: -2, dy: -2), focusRadius: 7))
    }

    private func icons(_ set: IconSet, _ cell: NSRect) {
        let choice = PanelChoice.icons(set)
        let isEnabled = state.isEnabled(choice)
        let isOn = isEnabled && state.settings.contains(choice)
        canvas.fill(cell, PanelColor.group, radius: 6)
        canvas.border(cell, isOn ? PanelColor.accent : PanelColor.groupBorder, width: isOn ? 2 : 1, radius: 6)
        canvas.icon(.disk, NSRect(x: cell.minX + 8, y: cell.minY + 6, width: 16, height: 16), PanelColor.text, set: set)
        canvas.icon(.cpu, NSRect(x: cell.minX + 30, y: cell.minY + 6, width: 16, height: 16), PanelColor.text, set: set)
        let font = isOn ? PanelFont.smallBold : PanelFont.small
        canvas.text(choice.title, x: cell.minX + 54, baseline: PanelFont.baseline(font, top: cell.minY, height: cell.height), font, PanelColor.text)
        canvas.add(PanelItem(id: choice.id, role: .choice, frame: cell, label: choice.title, action: .choose(choice), isEnabled: isEnabled, isOn: isOn, group: "Icons", focusRadius: 6))
    }

    /// The upper left half of a dot is for downloads, the lower right one for uploads.
    private func colors(x: CGFloat, y: CGFloat, right: CGFloat) {
        for (index, scheme) in ColorScheme.allCases.enumerated() {
            let choice = PanelChoice.colors(scheme)
            let dot = NSRect(x: x + 29 * CGFloat(index), y: y + 4, width: 20, height: 20)
            let isOn = state.settings.contains(choice)
            if isOn {
                canvas.fill(dot.insetBy(dx: -4, dy: -4), PanelColor.accent, radius: 14)
                canvas.fill(dot.insetBy(dx: -2, dy: -2), PanelColor.surface, radius: 12)
            }
            canvas.rounded(dot, radius: 10) {
                // The automatic color is the one that macOS picks for the menu bar.
                canvas.fill(dot, scheme == .automatic ? PanelColor.text : scheme.primary)
                if scheme != .automatic {
                    canvas.polygon([NSPoint(x: dot.maxX, y: dot.minY), NSPoint(x: dot.maxX, y: dot.maxY), NSPoint(x: dot.minX, y: dot.maxY)], fill: scheme.secondary)
                }
            }
            canvas.add(PanelItem(id: choice.id, role: .choice, frame: dot.insetBy(dx: -4, dy: -4), label: choice.title, action: .choose(choice), isOn: isOn,
                                 group: "Farbe", focusFrame: dot.insetBy(dx: -4, dy: -4), focusRadius: 14, help: choice.title))
        }
        canvas.text(PanelChoice.colors(state.settings.colors).name, x: right, baseline: PanelFont.baseline(PanelFont.text, top: y, height: 28), PanelFont.text, PanelColor.text, align: .right)
    }

    // MARK: Units

    private func units() {
        let columnWidth = ((layout.pageWidth - 32) / 2).rounded(.down)
        let columns = [Self.margin, Self.margin + columnWidth + 32]
        var y = Self.contentY
        heading("Bandbreite", x: Self.margin, y: y)
        y += 24
        let bits: [BandwidthUnit] = [.automatic, .kilobits, .megabits, .gigabits]
        let bytes: [BandwidthUnit] = [.automaticBytes, .kilobytes, .megabytes, .gigabytes]
        for (x, units) in zip(columns, [bits, bytes]) {
            for (row, unit) in units.enumerated() {
                radio(.bandwidthUnit(unit), group: "Bandbreite", x: x, y: y + Self.rowHeight * CGFloat(row), width: columnWidth)
            }
        }
        y += 4 * Self.rowHeight + 28
        heading("Upload und Download", x: Self.margin, y: y)
        y += 24
        for (x, layout) in zip(columns, Layout.allCases) { radio(.layout(layout), group: "Upload und Download", x: x, y: y, width: columnWidth) }
        y += Self.rowHeight + 28
        func wide(_ title: String, _ choices: [PanelChoice], x: CGFloat, width: CGFloat) {
            heading(title, x: x, y: y)
            let widths = Self.columnWidths(choices.map { PanelCanvas.width($0.title, PanelFont.smallBold) }, columns: choices.count, width: width - 4)
            group(title, choices.map { ($0, $0.title) }, x: x, y: y + 24, widths: widths, rowHeight: 24)
        }
        wide("Temperatur", TemperatureUnit.allCases.map { .temperatureUnit($0) }, x: columns[0], width: columnWidth)
        wide("VRAM", VideoMemoryUnit.allCases.map { .videoMemoryUnit($0) }, x: columns[1], width: columnWidth)
        y += 24 + 28 + 28
        wide("Aktualisierung", RefreshRate.allCases.map { .refreshRate($0) }, x: columns[0], width: layout.pageWidth)
    }

    private func radio(_ choice: PanelChoice, group: String, x: CGFloat, y: CGFloat, width: CGFloat) {
        let frame = NSRect(x: x - 8, y: y, width: width + 16, height: Self.rowHeight)
        if state.hovered == choice.id { canvas.fill(frame, state.pressed == choice.id ? PanelColor.pressed : PanelColor.hover, radius: 6) }
        let isOn = state.settings.contains(choice)
        let circle = NSRect(x: x, y: y + 5, width: 18, height: 18)
        if isOn {
            canvas.fill(circle, PanelColor.accent, radius: 9)
            canvas.circle(NSPoint(x: circle.midX, y: circle.midY), diameter: 8, fill: PanelColor.onAccent)
        } else {
            canvas.border(circle, PanelColor.radio, radius: 9)
        }
        let baseline = PanelFont.baseline(PanelFont.text, top: y, height: Self.rowHeight)
        canvas.text(choice.name, x: x + 28, baseline: baseline, PanelFont.text, PanelColor.text)
        if let detail = choice.detail { canvas.text(detail, x: x + width, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right) }
        canvas.add(PanelItem(id: choice.id, role: .choice, frame: frame, label: choice.title, action: .choose(choice), isOn: isOn, group: group, focusFrame: circle, focusRadius: 9))
    }

    // MARK: Overlay and system

    private static func rowTop(_ index: Int) -> CGFloat { contentY + 60 * CGFloat(index) }

    /// A row of 60 points with a line below it. Translates both texts. `limit` is the space for `detail`, which may need two lines.
    private func row(_ index: Int, _ title: String, _ detail: String? = nil, limit: CGFloat? = nil, isEnabled: Bool = true) {
        let y = Self.rowTop(index)
        let limit = limit ?? layout.pageWidth
        let details = detail.map { Self.lines(tr($0), PanelFont.small, limit: limit) } ?? []
        let top = y + (59 - 18 - 16 * CGFloat(details.count)) / 2
        canvas.faded(isEnabled ? 1 : 0.42) {
            canvas.text(tr(title), x: Self.margin, baseline: PanelFont.baseline(PanelFont.text, top: top, height: 18), PanelFont.text, PanelColor.text)
            for (line, text) in details.enumerated() {
                let baseline = PanelFont.baseline(PanelFont.small, top: top + 18 + 16 * CGFloat(line), height: 16)
                canvas.text(text, x: Self.margin, baseline: baseline, PanelFont.small, PanelColor.dim, limit: limit)
            }
        }
        canvas.fill(NSRect(x: Self.margin, y: y + 59, width: layout.pageWidth, height: 1), PanelColor.divider)
    }

    /// Breaks a text between words. The second line gets all that is left.
    static func lines(_ text: String, _ font: NSFont, limit: CGFloat) -> [String] {
        guard PanelCanvas.width(text, font) > limit else { return [text] }
        var first: [String] = []
        var rest = text.components(separatedBy: " ")
        while rest.count > 1, PanelCanvas.width((first + [rest[0]]).joined(separator: " "), font) <= limit { first.append(rest.removeFirst()) }
        return first.isEmpty ? [text] : [first.joined(separator: " "), rest.joined(separator: " ")]
    }

    /// Translates its texts.
    private func wideSwitch(_ index: Int, id: String, _ title: String, detail: String? = nil, isOn: Bool, action: PanelAction) {
        row(index, title, detail)
        let y = Self.rowTop(index)
        let toggleFrame = NSRect(x: Self.margin + layout.pageWidth - 34, y: y + 20, width: 34, height: 20)
        toggle(isOn, x: toggleFrame.minX, y: toggleFrame.minY)
        canvas.add(PanelItem(id: id, role: .toggle, frame: NSRect(x: Self.margin, y: y, width: layout.pageWidth, height: 59),
                             label: [title, detail].compactMap { $0 }.map { tr($0) }.joined(separator: ", "), action: action, isOn: isOn, focusFrame: toggleFrame, focusRadius: 10))
    }

    /// A row with a button at its right edge. Translates its texts. While the button is `isActive`, it waits for something.
    private func buttonRow(_ index: Int, id: String, _ title: String, _ detail: String, button: String, action: PanelAction, isEnabled: Bool = true, isActive: Bool = false) {
        let button = tr(button)
        let width = max(isActive ? 120 : 0, PanelCanvas.width(button, PanelFont.text) + 24)
        row(index, title, detail, limit: layout.pageWidth - width - 16)
        let frame = NSRect(x: Self.margin + layout.pageWidth - width, y: Self.rowTop(index) + 16, width: width, height: 28)
        let isHovered = state.hovered == id && isEnabled
        canvas.faded(isEnabled ? 1 : 0.42) {
            canvas.fill(frame, isHovered ? (state.pressed == id ? PanelColor.pressed : PanelColor.buttonHover) : PanelColor.button, radius: 6)
            canvas.border(frame, isActive ? PanelColor.accent : PanelColor.groupBorder, width: isActive ? 2 : 1, radius: 6)
            canvas.text(button, x: frame.midX, baseline: PanelFont.baseline(PanelFont.text, top: frame.minY, height: frame.height), PanelFont.text, PanelColor.text, align: .center)
        }
        canvas.add(PanelItem(id: id, role: .button, frame: frame, label: button, value: isActive ? tr(detail) : nil, action: action, isEnabled: isEnabled, focusRadius: 6))
    }

    static let sliderWidth: CGFloat = 240
    private static let knob: CGFloat = 20

    /// Which transparency belongs to a place on the slider, `x` points from its left end. Whole percent.
    static func transparency(at x: CGFloat) -> Double {
        let share = min(max((x - knob / 2) / (sliderWidth - knob), 0), 1)
        return (Double(share) * Overlay.maximumTransparency * 100).rounded() / 100
    }

    private func overlay() {
        wideSwitch(0, id: "overlay", "Immer im Vordergrund anzeigen", isOn: state.isOverlayOn, action: .toggleOverlay)

        let isOn = state.isOverlayOn
        row(1, "Transparenz", isEnabled: isOn)
        let y = Self.rowTop(1)
        let right = Self.margin + layout.pageWidth
        let percent = "\(Int((state.transparency * 100).rounded())) %"
        let slider = NSRect(x: right - 54 - Self.sliderWidth, y: y + 20, width: Self.sliderWidth, height: Self.knob)
        let share = CGFloat(state.transparency / Overlay.maximumTransparency)
        let knob = NSPoint(x: slider.minX + Self.knob / 2 + share * (Self.sliderWidth - Self.knob), y: slider.midY)
        canvas.faded(isOn ? 1 : 0.42) {
            canvas.fill(NSRect(x: slider.minX, y: slider.midY - 2, width: slider.width, height: 4), PanelColor.sliderTrack, radius: 2)
            canvas.fill(NSRect(x: slider.minX, y: slider.midY - 2, width: knob.x - slider.minX, height: 4), PanelColor.accent, radius: 2)
            canvas.circle(knob, diameter: 22, fill: PanelColor.listBorder)
            canvas.circle(knob, diameter: 20, fill: PanelColor.sliderRing)
            canvas.circle(knob, diameter: 12, fill: PanelColor.accent)
            canvas.text(percent, x: right, baseline: PanelFont.baseline(PanelFont.text, top: y + 20.5, height: 18), PanelFont.text, PanelColor.text, align: .right)
        }
        canvas.add(PanelItem(id: "transparency", role: .slider, frame: slider, label: tr("Transparenz"), value: percent, action: .setTransparency(state.transparency), isEnabled: isOn,
                             focusFrame: NSRect(x: knob.x - 11, y: knob.y - 11, width: 22, height: 22), focusRadius: 11))

        if let recording = state.recording {
            buttonRow(2, id: "shortcut", "Tastenkombination", recording.hint, button: recording.keys, action: .chooseShortcut, isActive: true)
        } else {
            buttonRow(2, id: "shortcut", "Tastenkombination", state.shortcutHint ?? "Schaltet das Overlay in allen Programmen ein und aus",
                      button: state.shortcut ?? "Tastenkombination festlegen …", action: .chooseShortcut)
        }

        let bottom = overlayValues(top: Self.rowTop(3) + 20)
        preview(NSRect(x: Self.margin, y: bottom + 12, width: layout.pageWidth, height: min(168, layout.bodyHeight - 10 - bottom - 12)))
    }

    /// The ID of the link that makes the overlay follow the menu bar again.
    static let resetOverlaySections = "resetOverlaySections"

    /// The switches for the values of the overlay. Returns where they end.
    private func overlayValues(top: CGFloat) -> CGFloat {
        heading("Werte im Overlay", x: Self.margin, y: top)
        let right = Self.margin + layout.pageWidth
        let baseline = PanelFont.baseline(PanelFont.small, top: top, height: 20)
        if state.hasOwnOverlaySections {
            let id = Self.resetOverlaySections
            let text = tr("Wie in der Menüleiste")
            let width = PanelCanvas.width(text, PanelFont.small)
            let frame = NSRect(x: right - width - 6, y: top, width: width + 12, height: 20)
            if state.hovered == id { canvas.fill(frame, state.pressed == id ? PanelColor.pressed : PanelColor.hover, radius: 4) }
            canvas.text(text, x: right, baseline: baseline, PanelFont.small, PanelColor.accent, align: .right)
            canvas.add(PanelItem(id: id, role: .button, frame: frame, label: tr("Werte wie in der Menüleiste"), action: .resetOverlaySections))
        } else {
            canvas.text(tr("wie in der Menüleiste"), x: right, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right)
        }

        let fans: [Section] = state.availableFans.isEmpty ? [] : [.fans]
        let columns: [[Section]] = [[.network, .disk, .memory, .power], [.cpu, .cpuTemperature] + fans, [.gpu, .gpuTemperature, .videoMemory]]
        for (index, sections) in columns.enumerated() {
            let column = layout.pageColumn(index, of: columns.count, gap: 24, in: layout.pageWidth)
            for (row, section) in sections.enumerated() {
                overlaySwitch(section, x: Self.margin + column.x, y: top + 24 + Self.rowHeight * CGFloat(row), width: column.width)
            }
        }
        return top + 24 + Self.rowHeight * CGFloat(columns.map(\.count).max() ?? 0)
    }

    /// The overlay in front of a document.
    private func preview(_ frame: NSRect) {
        func shade(_ value: Int) -> NSColor { .adapting(light: value, dark: value) }
        canvas.fill(frame.insetBy(dx: -1, dy: -1), PanelColor.border, radius: 6)
        canvas.rounded(frame, radius: 5) {
            canvas.fill(frame, shade(0xE9EDF1))
            let widths: [CGFloat] = [210, 520, 488, 540, 300, 512, 534, 440, 498, 526, 320]
            let stretch = frame.width / PanelLayout.standard.pageWidth
            for (index, width) in widths.enumerated() {
                let line = NSRect(x: frame.minX + 24, y: frame.minY + 16 + 13 * CGFloat(index), width: width * stretch, height: index == 0 ? 7 : 4)
                canvas.fill(line, shade(index == 0 ? 0x5E6A76 : 0xAAB4BE), radius: 2)
            }
            guard let display = state.display else { return }
            let whole = NSSize(width: display.size.width + 2 * Overlay.padding.width, height: display.size.height + 2 * Overlay.padding.height)
            let scale = min(1, (frame.width - 32) / whole.width, (frame.height - 16) / whole.height)
            let window = NSRect(x: frame.midX - whole.width * scale / 2, y: frame.midY - whole.height * scale / 2, width: whole.width * scale, height: whole.height * scale)
            canvas.faded(1 - state.transparency) {
                canvas.fill(window, Overlay.background, radius: Overlay.radius * scale)
                // The overlay is dark, whatever macOS looks like.
                NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
                    canvas.image(display, window.insetBy(dx: Overlay.padding.width * scale, dy: Overlay.padding.height * scale))
                }
            }
        }
    }

    /// In the line of the title.
    private func languages() {
        let choices = LanguageChoice.allCases.map { PanelChoice.language($0) }.map { (choice: $0, title: $0.title) }
        let widths = choices.map { (PanelCanvas.width($0.title, PanelFont.smallBold) + 20).rounded(.up) }
        let x = Self.margin + layout.pageWidth - widths.reduce(4, +)
        canvas.text(tr("Sprache"), x: x - 10, baseline: PanelFont.baseline(PanelFont.text, top: 13, height: 28), PanelFont.text, PanelColor.text, align: .right)
        group("Sprache", choices, x: x, y: 15, widths: widths, rowHeight: 20)
    }

    private func system() {
        languages()
        wideSwitch(0, id: "login", "Bei Anmeldung starten", detail: state.needsApproval ? "In den Systemeinstellungen ausgeschaltet" : nil, isOn: state.startsAtLogin, action: .toggleLoginItem)
        buttonRow(1, id: "update", "Updates", tr("Installiert ist Version {}", state.version),
                  button: state.pendingUpdate.map { tr("Update {} installieren …", $0) } ?? "Nach Updates suchen …", action: .update, isEnabled: state.canUpdate)
        buttonRow(2, id: "reset", "Reihenfolge", "Reiter oder Segmente in der Menüleiste mit der Maus ziehen",
                  button: "Reihenfolge zurücksetzen", action: .resetOrder, isEnabled: state.order.segments != nil)
        buttonRow(3, id: "history", "Verlauf", "Die letzten 7 Tage, nur auf diesem Mac gespeichert", button: "Als CSV speichern …", action: .exportHistory)

        let top = Self.rowTop(4) + 20
        heading("In der Menüleiste", x: Self.margin, y: top)
        let columnWidth = ((layout.pageWidth - 32) / 2).rounded(.down)
        let fans: [Section] = state.availableFans.isEmpty ? [] : [.fans]
        let columns: [[Section]] = [[.network, .disk, .cpu, .cpuTemperature] + fans, [.gpu, .gpuTemperature, .videoMemory, .memory, .power]]
        for (column, sections) in columns.enumerated() {
            for (row, section) in sections.enumerated() {
                sectionSwitch(section, x: Self.margin + (columnWidth + 32) * CGFloat(column), y: top + 24 + Self.rowHeight * CGFloat(row), width: columnWidth)
            }
        }
    }
}
