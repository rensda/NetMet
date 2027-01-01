import AppKit
import NetMetCore

/// The current values and the settings of a device below its chart.
extension PanelScene {
    private var headingY: CGFloat { layout.chartHeight + 14 }
    private var rowsY: CGFloat { headingY + 24 }

    /// Where the list of adapters, disks or fans is, in the coordinates of the panel, if it can scroll.
    static func sourceList(_ state: PanelState) -> NSRect? {
        let layout = state.layout
        guard state.page == nil, state.sourceScrollLimit > 0 else { return nil }
        if state.device == .cooling {
            let list = state.cooling.list
            return NSRect(x: list.minX, y: list.minY, width: list.width + 16, height: list.height).offsetBy(dx: 1, dy: 1 + tabHeight - state.scroll)
        }
        let column = layout.columns(of: state.device)[1]
        return NSRect(x: column.x, y: layout.chartHeight + 14 + 24, width: column.width + 16, height: layout.sourceListHeight).offsetBy(dx: 1, dy: 1 + tabHeight - state.scroll)
    }

    func settings() {
        let device = state.device
        let columns = layout.columns(of: device)
        guard !columns.isEmpty else { return }
        let (current, middle, last) = (columns[0], columns[1], columns[2])
        heading("Aktuell", x: Self.margin, y: headingY)
        switch device {
        case .network:
            blocks()
            sources(state.adapters, title: "Netzwerkadapter", prefix: "adapter", x: middle.x, width: middle.width) { .toggleAdapter($0) }
            heading("Anzeige", x: last.x, y: headingY)
            sectionSwitch(.network, title: "In der Menüleiste", row: 0, x: last.x, width: last.width)
            unitRow(row: 1, x: last.x, width: last.width)
            chooser("Werte", [(.layout(.separate), "Getrennt"), (.layout(.combined), "Summe")], row: 2, x: last.x, width: last.width)
        case .disk:
            blocks()
            sources(state.disks, title: "Festplatten", prefix: "disk", x: middle.x, width: middle.width) { .toggleDisk($0) }
            heading("Anzeige", x: last.x, y: headingY)
            sectionSwitch(.disk, title: "In der Menüleiste", row: 0, x: last.x, width: last.width)
        case .cpu:
            lines(width: current.width, unitWidth: 18)
            heading("In der Menüleiste", x: middle.x, y: headingY)
            sectionSwitches([.cpu, .cpuTemperature], x: middle.x, width: middle.width)
            heading("Anzeige", x: last.x, y: headingY)
            temperatureUnit(row: 0, x: last.x, width: last.width)
        case .gpu:
            lines(width: current.width, unitWidth: 64)
            heading("In der Menüleiste", x: middle.x, y: headingY)
            sectionSwitches([.gpu, .videoMemory, .gpuTemperature], x: middle.x, width: middle.width)
            heading("Anzeige", x: last.x, y: headingY)
            chooser("VRAM", [(.videoMemoryUnit(.gigabytes), "GB"), (.videoMemoryUnit(.percent), "%")], row: 0, x: last.x, width: last.width)
            temperatureUnit(row: 1, x: last.x, width: last.width)
        case .memory:
            lines(width: current.width, unitWidth: 64)
            heading("Anzeige", x: middle.x, y: headingY)
            sectionSwitch(.memory, title: "In der Menüleiste", row: 0, x: middle.x, width: middle.width)
        case .cooling:
            // Has a page of its own.
            break
        case .power:
            lines(width: current.width, unitWidth: 64)
            let battery = state.batteryLines
            if !battery.isEmpty {
                heading("Akku", x: middle.x, y: headingY)
                lines(battery, x: middle.x, width: middle.width, unitWidth: 26)
            }
            let display = battery.isEmpty ? middle : last
            heading("Anzeige", x: display.x, y: headingY)
            sectionSwitch(.power, title: "In der Menüleiste", row: 0, x: display.x, width: display.width)
        }
    }

    /// Translates the title.
    func heading(_ title: String, x: CGFloat, y: CGFloat) {
        canvas.text(tr(title), x: x, baseline: PanelFont.baseline(PanelFont.bold, top: y, height: 20), PanelFont.bold, PanelColor.text)
    }

    private func rowY(_ row: Int) -> CGFloat { rowsY + Self.rowHeight * CGFloat(row) }

    // MARK: Current values

    /// Two large values, each below its name.
    private func blocks() {
        for (index, line) in state.lines(of: state.device).enumerated() {
            let top = rowsY + 44 * CGFloat(index)
            canvas.text(tr(line.name), x: Self.margin, baseline: PanelFont.baseline(PanelFont.small, top: top + 2, height: 16), PanelFont.small, PanelColor.dim)
            guard let value = line.value else { continue }
            let baseline = PanelFont.baseline(PanelFont.title, top: top + 18, height: 24)
            let end = Self.margin + canvas.text(value.number, x: Self.margin, baseline: baseline, PanelFont.title, value.isMissing ? PanelColor.dim : PanelColor.text)
            canvas.text(value.unit, x: end + 4, baseline: baseline, PanelFont.small, PanelColor.dim)
            add(line, NSRect(x: Self.margin, y: top, width: 116, height: 44))
        }
    }

    /// The name on the left, the number at the right edge and behind it the unit.
    private func lines(_ lines: [PanelState.Line]? = nil, x: CGFloat = PanelScene.margin, width: CGFloat, unitWidth: CGFloat) {
        for (index, line) in (lines ?? state.lines(of: state.device)).enumerated() {
            let top = rowY(index)
            let baseline = PanelFont.baseline(PanelFont.title, top: top - 3, height: Self.rowHeight)
            let end = x + width - unitWidth - 4
            let name = tr(line.name)
            // Next to a long number, a long name gets smaller.
            let space = line.value.map { end - x - PanelCanvas.width($0.number, PanelFont.title) - 6 } ?? width
            canvas.text(name, x: x, baseline: baseline, PanelCanvas.width(name, PanelFont.text) <= space ? PanelFont.text : PanelFont.small, PanelColor.dim)
            add(line, NSRect(x: x, y: top, width: width, height: Self.rowHeight))
            guard let value = line.value else { continue }
            canvas.text(value.number, x: end, baseline: baseline, PanelFont.title, value.isMissing ? PanelColor.dim : PanelColor.text(value.heat), align: .right)
            if !value.isMissing { canvas.text(line.addition ?? value.unit, x: end + 4, baseline: baseline, PanelFont.small, PanelColor.dim) }
        }
    }

    private func add(_ line: PanelState.Line, _ frame: NSRect) {
        let value = [line.value?.text, line.value?.isMissing == false ? line.addition : nil].compactMap { $0 }.joined(separator: " ")
        canvas.add(PanelItem(id: "value.\(line.name)", role: .text, frame: frame, label: tr(line.name), value: value))
    }

    // MARK: Switches

    /// Reacts to a click anywhere in the row. If there is not enough space, `detail` goes first. `label` is for VoiceOver, if the title alone is not clear.
    private func switchRow(id: String, _ title: String, detail: String? = nil, label: String? = nil, isOn: Bool, isEnabled: Bool = true, action: PanelAction, x: CGFloat, y: CGFloat, width: CGFloat) {
        let limit = width - 34 - 8
        let baseline = PanelFont.baseline(PanelFont.text, top: y, height: Self.rowHeight)
        let nameWidth = PanelCanvas.width(title, PanelFont.text)
        let showsDetail = detail.map { nameWidth + 6 + PanelCanvas.width($0, PanelFont.small) <= limit } ?? false
        canvas.faded(isEnabled ? 1 : 0.42) {
            canvas.text(title, x: x, baseline: baseline, PanelFont.text, PanelColor.text, limit: limit)
            if let detail, showsDetail { canvas.text(detail, x: x + nameWidth + 6, baseline: baseline, PanelFont.small, PanelColor.dim) }
            toggle(isOn, x: x + width - 34, y: y + 4)
        }
        let whole = detail.map { "\(title) (\($0))" } ?? title
        let isComplete = nameWidth <= limit && (detail == nil || showsDetail)
        canvas.add(PanelItem(id: id, role: .toggle, frame: NSRect(x: x, y: y, width: width, height: Self.rowHeight), label: label ?? whole, action: action, isEnabled: isEnabled,
                             isOn: isOn, focusFrame: NSRect(x: x + width - 34, y: y + 4, width: 34, height: 20), focusRadius: 10, help: isComplete ? nil : whole))
    }

    func toggle(_ isOn: Bool, x: CGFloat, y: CGFloat) {
        canvas.fill(NSRect(x: x, y: y, width: 34, height: 20), isOn ? PanelColor.accent : PanelColor.switchOff, radius: 10)
        canvas.circle(NSPoint(x: isOn ? x + 24 : x + 10, y: y + 10), diameter: 16, fill: .white)
    }

    /// Translates the title, like the next one.
    private func sectionSwitch(_ section: Section, title: String? = nil, row: Int, x: CGFloat, width: CGFloat) {
        sectionSwitch(section, title: title, x: x, y: rowY(row), width: width)
    }

    func sectionSwitch(_ section: Section, title: String? = nil, x: CGFloat, y: CGFloat, width: CGFloat) {
        switchRow(id: "section.\(section.rawValue)", title.map { tr($0) } ?? section.title, isOn: state.settings.sections.contains(section), isEnabled: state.canToggle(section),
                  action: .toggleSection(section), x: x, y: y, width: width)
    }

    func overlaySwitch(_ section: Section, x: CGFloat, y: CGFloat, width: CGFloat) {
        switchRow(id: "overlaySection.\(section.rawValue)", section.title, label: tr("{} im Overlay", section.title), isOn: state.overlaySections.contains(section),
                  isEnabled: state.canToggleInOverlay(section), action: .toggleOverlaySection(section), x: x, y: y, width: width)
    }

    /// Leaves out what this Mac does not report, unless it is switched on.
    private func sectionSwitches(_ sections: [Section], x: CGFloat, width: CGFloat) {
        let extras: [Section: PanelHistory.Extra] = [.cpuTemperature: .cpuTemperature, .gpuTemperature: .gpuTemperature, .videoMemory: .videoMemory]
        let shown = sections.filter { section in
            guard let extra = extras[section] else { return true }
            return state.settings.sections.contains(section) || state.history.reported.contains(extra)
        }
        for (row, section) in shown.enumerated() { sectionSwitch(section, row: row, x: x, width: width) }
    }

    private func sources(_ sources: [PanelSource], title: String, prefix: String, x: CGFloat, width: CGFloat, action: (String) -> PanelAction) {
        heading(title, x: x, y: headingY)
        if sources.isEmpty {
            canvas.text(tr("Nicht gefunden"), x: x, baseline: PanelFont.baseline(PanelFont.text, top: rowsY, height: Self.rowHeight), PanelFont.text, PanelColor.dim)
        }
        func rows() {
            for (row, source) in sources.enumerated() {
                switchRow(id: "\(prefix).\(source.id)", source.name, detail: source.detail, isOn: source.isOn, action: action(source.id), x: x, y: rowY(row), width: width)
            }
        }
        guard layout.sourceScrollLimit > 0 else { return rows() }
        // A little wider for the focus ring.
        let visible = NSRect(x: x - 4, y: rowsY, width: width + 8, height: layout.sourceListHeight)
        canvas.shifted(y: -state.sourceScroll, visible: visible) { rows() }
        let isHovered = state.hovered?.hasPrefix(prefix + ".") == true
        let height = visible.height * visible.height / (CGFloat(sources.count) * Self.rowHeight)
        let y = visible.minY + (visible.height - height) * state.sourceScroll / layout.sourceScrollLimit
        canvas.fill(NSRect(x: x + width + 8, y: y, width: isHovered ? 6 : 3, height: height), PanelColor.radio, radius: isHovered ? 3 : 1.5)
    }

    // MARK: Choices

    /// Translates the title and returns where it ends.
    @discardableResult
    private func rowTitle(_ title: String, row: Int, x: CGFloat) -> CGFloat {
        x + canvas.text(tr(title), x: x, baseline: PanelFont.baseline(PanelFont.text, top: rowY(row), height: Self.rowHeight), PanelFont.text, PanelColor.text)
    }

    private func unitRow(row: Int, x: CGFloat, width: CGFloat) {
        let space = x + width - 17 - rowTitle("Einheit", row: row, x: x) - 8
        let choice = PanelChoice.bandwidthUnit(state.settings.bandwidthUnit)
        // Long names give way to the unit alone.
        let fits = PanelCanvas.width(choice.name, PanelFont.text) <= space
        dropDown(.bandwidthUnit, fits ? choice.name : choice.detail ?? choice.name, right: x + width, y: rowY(row), limit: space)
    }

    private func temperatureUnit(row: Int, x: CGFloat, width: CGFloat) {
        chooser("Temperatur", [(.temperatureUnit(.celsius), "°C"), (.temperatureUnit(.fahrenheit), "°F")], row: row, x: x, width: width)
    }

    /// A small group of choices at the right edge of a row. Translates all its texts.
    private func chooser(_ title: String, _ choices: [(choice: PanelChoice, title: String)], row: Int, x: CGFloat, width: CGFloat) {
        rowTitle(title, row: row, x: x)
        let choices = choices.map { (choice: $0.choice, title: tr($0.title)) }
        let widths = choices.map { max(40, (PanelCanvas.width($0.title, PanelFont.smallBold) + 20).rounded(.up)) }
        let total = widths.reduce(4, +)
        group(title, choices, x: x + width - total, y: rowY(row) + 2, widths: widths, rowHeight: 20)
    }

    /// Choices side by side in one or more rows, of which one is selected. Nobody sees the `name`. `widths` are those of the columns.
    func group(_ name: String, _ choices: [(choice: PanelChoice, title: String)], x: CGFloat, y: CGFloat, widths: [CGFloat], rowHeight: CGFloat,
               font: (PanelChoice) -> NSFont? = { _ in nil }) {
        let rows = (choices.count + widths.count - 1) / widths.count
        let frame = NSRect(x: x, y: y, width: widths.reduce(4, +), height: rowHeight * CGFloat(rows) + 4)
        let isEnabled = choices.contains { state.isEnabled($0.choice) }
        canvas.faded(isEnabled ? 1 : 0.42) {
            canvas.fill(frame, PanelColor.group, radius: 6)
            for (index, (choice, title)) in choices.enumerated() {
                let (row, column) = (index / widths.count, index % widths.count)
                let cell = NSRect(x: x + 2 + widths[..<column].reduce(0, +), y: y + 2 + rowHeight * CGFloat(row), width: widths[column], height: rowHeight)
                let canChoose = state.isEnabled(choice)
                // Nothing is selected in a group that has no effect.
                let isOn = isEnabled && state.settings.contains(choice)
                if isOn {
                    canvas.fill(cell, PanelColor.groupSelection, radius: 5)
                    canvas.border(cell, PanelColor.groupSelectionBorder, width: 0.5, radius: 5)
                }
                let cellFont = font(choice) ?? (isOn ? PanelFont.smallBold : PanelFont.small)
                canvas.faded(isEnabled && !canChoose ? 0.42 : 1) {
                    canvas.text(title, x: cell.midX, baseline: PanelFont.baseline(cellFont, top: cell.minY, height: cell.height), cellFont,
                                isOn ? PanelColor.text : PanelColor.dim, align: .center)
                }
                canvas.add(PanelItem(id: choice.id, role: .choice, frame: cell, label: choice.title, action: .choose(choice), isEnabled: canChoose, isOn: isOn, group: name))
            }
        }
    }
}
