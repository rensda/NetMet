import AppKit

/// The current values and the settings of a device below its chart.
extension PanelScene {
    private var headingY: CGFloat { layout.chartHeight + 14 }
    private var rowsY: CGFloat { headingY + 24 }

    /// Where the list of adapters, disks or fans is, in the coordinates of the panel, if it can scroll.
    static func sourceList(_ state: PanelState) -> NSRect? {
        let layout = state.layout
        guard state.page == nil, layout.sourceScrollLimit > 0 else { return nil }
        let column = layout.columns(of: state.device)[1]
        return NSRect(x: column.x, y: layout.chartHeight + 14 + 24, width: column.width + 16, height: layout.sourceListHeight).offsetBy(dx: 1, dy: 1 + tabHeight - state.scroll)
    }

    func settings() {
        let device = state.device
        let columns = layout.columns(of: device)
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
            lines(width: current.width, unitWidth: 36)
            sources(state.fanSources, title: "In der Menüleiste", prefix: "fan", x: middle.x, width: middle.width) { .toggleFan($0) }
            heading("Anzeige", x: last.x, y: headingY)
            let hasTemperature = !state.history.reported.isDisjoint(with: [.cpuTemperature, .gpuTemperature])
            if hasTemperature { temperatureUnit(row: 0, x: last.x, width: last.width) }
            renameRow(hasTemperature ? 1 : 0, x: last.x, width: last.width)
        case .power:
            lines(width: current.width, unitWidth: 64)
            heading("Anzeige", x: middle.x, y: headingY)
            sectionSwitch(.power, title: "In der Menüleiste", row: 0, x: middle.x, width: middle.width)
        }
    }

    func heading(_ title: String, x: CGFloat, y: CGFloat) {
        canvas.text(title, x: x, baseline: PanelFont.baseline(PanelFont.bold, top: y, height: 20), PanelFont.bold, PanelColor.text)
    }

    private func rowY(_ row: Int) -> CGFloat { rowsY + Self.rowHeight * CGFloat(row) }

    // MARK: Current values

    /// Two large values, each below its name.
    private func blocks() {
        for (index, line) in state.lines(of: state.device).enumerated() {
            let top = rowsY + 44 * CGFloat(index)
            canvas.text(line.name, x: Self.margin, baseline: PanelFont.baseline(PanelFont.small, top: top + 2, height: 16), PanelFont.small, PanelColor.dim)
            guard let value = line.value else { continue }
            let baseline = PanelFont.baseline(PanelFont.title, top: top + 18, height: 24)
            let end = Self.margin + canvas.text(value.number, x: Self.margin, baseline: baseline, PanelFont.title, value.isMissing ? PanelColor.dim : PanelColor.text)
            canvas.text(value.unit, x: end + 4, baseline: baseline, PanelFont.small, PanelColor.dim)
            add(line, NSRect(x: Self.margin, y: top, width: 116, height: 44))
        }
    }

    /// The name on the left, the number at the right edge and behind it the unit.
    private func lines(width: CGFloat, unitWidth: CGFloat) {
        for (index, line) in state.lines(of: state.device).enumerated() {
            let top = rowY(index)
            let baseline = PanelFont.baseline(PanelFont.title, top: top - 3, height: Self.rowHeight)
            let end = Self.margin + width - unitWidth - 4
            // Only the names of fans can be too long.
            let longest = state.device == .cooling ? state.speed(9999) : line.value
            let limit = longest.map { end - PanelCanvas.width($0.number, PanelFont.title) - 6 - Self.margin } ?? .infinity
            canvas.text(line.name, x: Self.margin, baseline: baseline, PanelFont.text, PanelColor.dim, limit: limit)
            let isComplete = PanelCanvas.width(line.name, PanelFont.text) <= limit
            add(line, NSRect(x: Self.margin, y: top, width: width, height: Self.rowHeight), help: isComplete ? nil : line.name)
            guard let value = line.value else { continue }
            canvas.text(value.number, x: end, baseline: baseline, PanelFont.title, value.isMissing ? PanelColor.dim : PanelColor.text(value.heat), align: .right)
            if !value.isMissing { canvas.text(line.addition ?? value.unit, x: end + 4, baseline: baseline, PanelFont.small, PanelColor.dim) }
        }
    }

    private func add(_ line: PanelState.Line, _ frame: NSRect, help: String? = nil) {
        let value = [line.value?.text, line.value?.isMissing == false ? line.addition : nil].compactMap { $0 }.joined(separator: " ")
        canvas.add(PanelItem(id: "value.\(line.id ?? line.name)", role: .text, frame: frame, label: line.name, value: value, help: help))
    }

    // MARK: Switches

    /// Reacts to a click anywhere in the row. If there is not enough space, `detail` goes first.
    private func switchRow(id: String, _ title: String, detail: String? = nil, isOn: Bool, isEnabled: Bool = true, action: PanelAction, x: CGFloat, y: CGFloat, width: CGFloat) {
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
        canvas.add(PanelItem(id: id, role: .toggle, frame: NSRect(x: x, y: y, width: width, height: Self.rowHeight), label: whole, action: action, isEnabled: isEnabled,
                             isOn: isOn, focusFrame: NSRect(x: x + width - 34, y: y + 4, width: 34, height: 20), focusRadius: 10, help: isComplete ? nil : whole))
    }

    func toggle(_ isOn: Bool, x: CGFloat, y: CGFloat) {
        canvas.fill(NSRect(x: x, y: y, width: 34, height: 20), isOn ? PanelColor.accent : PanelColor.switchOff, radius: 10)
        canvas.circle(NSPoint(x: isOn ? x + 24 : x + 10, y: y + 10), diameter: 16, fill: .white)
    }

    private func sectionSwitch(_ section: Section, title: String? = nil, row: Int, x: CGFloat, width: CGFloat) {
        sectionSwitch(section, title: title, x: x, y: rowY(row), width: width)
    }

    func sectionSwitch(_ section: Section, title: String? = nil, x: CGFloat, y: CGFloat, width: CGFloat) {
        switchRow(id: "section.\(section.rawValue)", title ?? section.title, isOn: state.settings.sections.contains(section), isEnabled: state.canToggle(section),
                  action: .toggleSection(section), x: x, y: y, width: width)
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
            canvas.text("Nicht gefunden", x: x, baseline: PanelFont.baseline(PanelFont.text, top: rowsY, height: Self.rowHeight), PanelFont.text, PanelColor.dim)
        }
        func rows() {
            for (row, source) in sources.enumerated() {
                switchRow(id: "\(prefix).\(source.id)", source.name, detail: source.detail, isOn: source.isOn, isEnabled: source.canToggle, action: action(source.id), x: x, y: rowY(row), width: width)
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

    /// Returns where the title ends.
    @discardableResult
    private func rowTitle(_ title: String, row: Int, x: CGFloat) -> CGFloat {
        x + canvas.text(title, x: x, baseline: PanelFont.baseline(PanelFont.text, top: rowY(row), height: Self.rowHeight), PanelFont.text, PanelColor.text)
    }

    private func unitRow(row: Int, x: CGFloat, width: CGFloat) {
        let space = x + width - 17 - rowTitle("Einheit", row: row, x: x) - 8
        let choice = PanelChoice.bandwidthUnit(state.settings.bandwidthUnit)
        // Long names give way to the unit alone.
        let fits = PanelCanvas.width(choice.name, PanelFont.text) <= space
        dropDown(.bandwidthUnit, fits ? choice.name : choice.detail ?? choice.name, right: x + width, y: rowY(row), limit: space)
    }

    /// The ID of the field for the name of a fan.
    static let nameField = "fanName"

    /// A button that opens the list of all fans. The field for the new name takes its place.
    private func renameRow(_ row: Int, x: CGFloat, width: CGFloat) {
        if let renaming = state.renaming {
            return nameField(renaming, NSRect(x: x - 8, y: rowY(row) + 2, width: width + 16, height: Self.rowHeight - 4))
        }
        let title = "Umbenennen …"
        let list = PanelList.fanNames
        let id = "list.\(list.rawValue)"
        let frame = NSRect(x: x - 8, y: rowY(row), width: 8 + 22 + PanelCanvas.width(title, PanelFont.text) + 8, height: Self.rowHeight)
        if state.list == list {
            canvas.fill(frame, PanelColor.open, radius: 6)
        } else if state.hovered == id {
            canvas.fill(frame, state.pressed == id ? PanelColor.pressed : PanelColor.hover, radius: 6)
        }
        canvas.icon(.pencil, NSRect(x: x, y: frame.minY + 6, width: 16, height: 16), PanelColor.accent)
        canvas.text(title, x: x + 22, baseline: PanelFont.baseline(PanelFont.text, top: frame.minY, height: frame.height), PanelFont.text, PanelColor.text)
        canvas.add(PanelItem(id: id, role: .popUp, frame: frame, label: list.name, action: .open(list), focusRadius: 6))
    }

    private func nameField(_ renaming: PanelState.Renaming, _ frame: NSRect) {
        canvas.fill(frame, PanelColor.button, radius: 4)
        canvas.border(frame, PanelColor.accent, width: 2, radius: 4)
        // Of a long name, the end is visible, where it is being written.
        var shown = Substring(renaming.text)
        while !shown.isEmpty, PanelCanvas.width(String(shown), PanelFont.text) > frame.width - 18 { shown.removeFirst() }
        let x = frame.minX + 8
        let width = PanelCanvas.width(String(shown), PanelFont.text)
        if renaming.isOld { canvas.fill(NSRect(x: x - 1, y: frame.minY + 4, width: width + 2, height: frame.height - 8), PanelColor.accent) }
        canvas.text(String(shown), x: x, baseline: PanelFont.baseline(PanelFont.text, top: frame.minY, height: frame.height), PanelFont.text,
                    renaming.isOld ? PanelColor.onAccent : PanelColor.text)
        if !renaming.isOld { canvas.fill(NSRect(x: x + width + 1, y: frame.minY + 5, width: 1, height: frame.height - 10), PanelColor.text) }
        let name = state.readings.fans.first { $0.id == renaming.id }.map(state.settings.fans.name) ?? ""
        canvas.add(PanelItem(id: Self.nameField, role: .textField, frame: frame, label: "Neuer Name für \(name)", value: renaming.text))
    }

    private func temperatureUnit(row: Int, x: CGFloat, width: CGFloat) {
        chooser("Temperatur", [(.temperatureUnit(.celsius), "°C"), (.temperatureUnit(.fahrenheit), "°F")], row: row, x: x, width: width)
    }

    /// A small group of choices at the right edge of a row.
    private func chooser(_ title: String, _ choices: [(choice: PanelChoice, title: String)], row: Int, x: CGFloat, width: CGFloat) {
        rowTitle(title, row: row, x: x)
        let widths = choices.map { max(40, (PanelCanvas.width($0.title, PanelFont.smallBold) + 20).rounded(.up)) }
        let total = widths.reduce(4, +)
        group(title, choices, x: x + width - total, y: rowY(row) + 2, widths: widths, rowHeight: 20)
    }

    /// Choices side by side in one or more rows, of which one is selected. `widths` are those of the columns.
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
