import AppKit
import NetMetCore

/// Where everything is on the page of temperatures and fans. The origin is at the top left of the body.
struct PanelCooling {
    static let tileHeight: CGFloat = 52
    /// Lower rows would be hard to read, and higher ones would only be empty.
    static let rowHeights: ClosedRange<CGFloat> = 36...96
    private static let captionHeight: CGFloat = 16
    /// For the times below the rows.
    private static let footerHeight: CGFloat = 32

    /// One for every temperature.
    let tiles: [NSRect]
    /// The line above the rows.
    let caption: NSRect
    /// What is visible of the rows. They scroll if they do not fit.
    let list: NSRect
    /// One for every fan, over the full width, before scrolling.
    let rows: [NSRect]

    init(temperatures: Int, fans: Int, in layout: PanelLayout = .standard) {
        let (x, width) = (PanelScene.margin, layout.contentWidth)
        var top = PanelScene.headHeight + 4
        tiles = (0..<temperatures).map { index in
            let place = layout.pageColumn(index, of: temperatures, gap: 12, in: width)
            return NSRect(x: x + place.x, y: PanelScene.headHeight + 4, width: place.width, height: Self.tileHeight)
        }
        if temperatures > 0 { top += Self.tileHeight + 12 }
        caption = NSRect(x: x, y: top, width: width, height: Self.captionHeight)
        top = caption.maxY + 4
        let space = layout.bodyHeight - Self.footerHeight - top
        let height = min(max((space / CGFloat(max(1, fans))).rounded(.down), Self.rowHeights.lowerBound), Self.rowHeights.upperBound)
        rows = (0..<fans).map { NSRect(x: x, y: top + height * CGFloat($0), width: width, height: height) }
        list = NSRect(x: x, y: top, width: width, height: fans == 0 ? min(space, 120) : min(space, height * CGFloat(fans)))
    }

    var scrollLimit: CGFloat { max(0, (rows.last?.maxY ?? list.maxY) - list.maxY) }
}

extension PanelState {
    /// The devices with a thermometer.
    var thermometers: [PanelDevice] {
        [(PanelDevice.cpu, PanelHistory.Extra.cpuTemperature), (.gpu, .gpuTemperature), (.disk, .driveTemperature)].filter { history.reported.contains($0.1) }.map(\.0)
    }

    /// Of a device with a thermometer. Of several drives, the warmest one counts.
    func temperature(of device: PanelDevice, in sample: PanelSample) -> Double? {
        switch device {
        case .cpu: sample.cpuTemperature
        case .gpu: sample.gpuTemperature
        case .disk: sample.drives.compactMap { $0 }.max()
        default: nil
        }
    }

    var cooling: PanelCooling { PanelCooling(temperatures: thermometers.count, fans: listedFans.count, in: layout) }
}

extension PanelScene {
    /// The ID of the field for the name of a fan, and of the button that it replaces.
    static let nameField = "fanName"
    static func id(nameOf fan: String) -> String { "name.\(fan)" }
    static func id(eyeOf fan: String) -> String { "hide.\(fan)" }
    /// The ID of the link that shows the hidden fans.
    static let hiddenFans = "hiddenFans"
    /// The eye with the space before it.
    private static let eyeWidth: CGFloat = 32

    /// From left to right, the same in all rows.
    private struct Columns {
        var name: ClosedRange<CGFloat>
        var chart: ClosedRange<CGFloat>
        /// Where the speed ends.
        var speed: CGFloat
        var toggle: CGFloat
    }

    private func columns(in row: NSRect) -> Columns {
        let names = state.listedFans.map { PanelCanvas.width(state.settings.fans.name(of: $0), PanelFont.text) }
        // The pencil is behind the name. Long names do not take the space of the curves.
        let width = min(max((names.max() ?? 0).rounded(.up) + 28, 130), min(280, (row.width * 0.27).rounded()))
        let left = row.minX + 22
        let toggle = row.maxX - Self.eyeWidth - 34
        let speed = toggle - 18
        let longest = state.speed(9999)
        let speedWidth = PanelCanvas.width(longest.number, PanelFont.bold) + 3 + PanelCanvas.width(longest.unit, PanelFont.small)
        return Columns(name: left...(left + width), chart: (left + width + 10)...(speed - speedWidth - 14).rounded(.down), speed: speed, toggle: toggle)
    }

    /// Temperatures at the top, and below them a row for every fan.
    func cooling() {
        canvas.fill(NSRect(x: 0, y: 0, width: layout.width, height: layout.bodyHeight), PanelColor.chart)
        head()
        let places = state.cooling
        let columns = columns(in: places.list)
        let tiles = places.tiles.map { NSRect(x: $0.minX + 82, y: $0.minY + 6, width: $0.width - 90, height: $0.height - 12) }
        let charts = places.rows.map { NSRect(x: columns.chart.lowerBound, y: $0.minY + 6, width: columns.chart.upperBound - columns.chart.lowerBound, height: $0.height - 12) }
        let visible = charts.map { $0.offsetBy(dx: 0, dy: -state.sourceScroll).intersection(places.list) }
        let mark = mark(in: tiles + visible)?.sample

        for (index, device) in state.thermometers.enumerated() { tile(device, places.tiles[index], chart: tiles[index], mark: mark) }

        let baseline = PanelFont.baseline(PanelFont.small, top: places.caption.minY, height: places.caption.height)
        canvas.text(tr("Lüfter"), x: places.caption.minX, baseline: baseline, PanelFont.small, PanelColor.dim)
        canvas.text(tr("In der Menüleiste"), x: places.caption.maxX - Self.eyeWidth, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right)
        hiddenLink(places.caption, baseline: baseline)
        guard !places.rows.isEmpty else {
            let text = tr("Alle Lüfter sind ausgeblendet")
            canvas.text(text, x: places.list.midX, baseline: PanelFont.baseline(PanelFont.text, top: places.list.minY, height: places.list.height), PanelFont.text, PanelColor.dim, align: .center)
            canvas.add(PanelItem(id: "noFans", role: .text, frame: places.list, label: text))
            return
        }

        // A little wider for the focus ring.
        canvas.shifted(y: -state.sourceScroll, visible: places.list.insetBy(dx: -6, dy: 0)) {
            let fans = zip(state.fanSources, PanelChart(.cooling, state).series)
            for (index, (fan, series)) in fans.enumerated() {
                let row = places.rows[index]
                if index > 0 { canvas.fill(NSRect(x: row.minX, y: row.minY, width: row.width, height: 1), PanelColor.divider) }
                self.row(fan, series, row, columns, chart: charts[index], mark: mark)
            }
        }
        if places.scrollLimit > 0 { scrollBar(places) }

        let when = mark.map { text(age: state.history.ages[$0]) }
        let hint = when.map { $0 == state.history.range.marks.last ? "" : tr("Werte {}", $0) } ?? tr("jeweils ab 0")
        footer(below: NSRect(x: columns.chart.lowerBound, y: places.list.minY, width: columns.chart.upperBound - columns.chart.lowerBound, height: places.list.height),
               hint, isHovered: mark != nil)
    }

    /// Only if there is something to bring back.
    private func hiddenLink(_ caption: NSRect, baseline: CGFloat) {
        let count = state.hiddenFans.count
        guard count > 0 else { return }
        let text = state.showsHiddenFans ? tr("Ausgeblendete verbergen") : tr("{} ausgeblendete anzeigen", count)
        let x = caption.minX + PanelCanvas.width(tr("Lüfter"), PanelFont.small) + 14
        let frame = NSRect(x: x - 6, y: caption.minY - 2, width: PanelCanvas.width(text, PanelFont.small) + 12, height: caption.height + 4)
        if state.hovered == Self.hiddenFans { canvas.fill(frame, state.pressed == Self.hiddenFans ? PanelColor.pressed : PanelColor.hover, radius: 4) }
        canvas.text(text, x: x, baseline: baseline, PanelFont.small, PanelColor.accent)
        canvas.add(PanelItem(id: Self.hiddenFans, role: .button, frame: frame, label: text, action: .toggleHiddenFans))
    }

    private func scrollBar(_ places: PanelCooling) {
        let list = places.list
        let isHovered = ["fan.", "name.", "hide."].contains { state.hovered?.hasPrefix($0) == true }
        let height = list.height * list.height / (list.height + places.scrollLimit)
        let y = list.minY + (list.height - height) * state.sourceScroll / places.scrollLimit
        canvas.fill(NSRect(x: list.maxX + 8, y: y, width: isHovered ? 6 : 3, height: height), PanelColor.radio, radius: isHovered ? 3 : 1.5)
    }

    /// Icon and name, below them the temperature, and next to both the curve.
    private func tile(_ device: PanelDevice, _ frame: NSRect, chart: NSRect, mark: Int?) {
        let title = device == .disk ? "SSD" : device.title
        let values = state.history.samples.map { state.temperature(of: device, in: $0) }
        let value = state.temperature(values.indices.contains(mark ?? values.count - 1) ? values[mark ?? values.count - 1] : nil)
        let series = PanelChart.Series(name: title, label: "", stroke: .dotted, isFilled: false, shares: values.map { $0.map { $0 / 100 } },
                                       value: { state.temperature(values[$0]) })
        curve(series, PanelColor.device(device), chart, mark: mark)
        canvas.border(frame, PanelColor.divider, radius: 6)
        canvas.icon(device.icon, NSRect(x: frame.minX + 10, y: frame.minY + 9, width: 14, height: 14), PanelColor.device(device))
        canvas.text(title, x: frame.minX + 29, baseline: PanelFont.baseline(PanelFont.small, top: frame.minY + 8, height: 16), PanelFont.small, PanelColor.dim)
        let baseline = PanelFont.baseline(PanelFont.bold, top: frame.minY + 26, height: 18)
        let end = frame.minX + 10 + canvas.text(value.number, x: frame.minX + 10, baseline: baseline, PanelFont.bold, value.isMissing ? PanelColor.dim : PanelColor.text(value.heat))
        canvas.text(value.unit, x: end + 3, baseline: baseline, PanelFont.small, PanelColor.dim)
        canvas.add(PanelItem(id: "cooling.\(device.rawValue)", role: .text, frame: frame, label: title, value: value.text, help: device == .disk ? warmestDrive : nil))
    }

    /// Only if there are several with a thermometer.
    private var warmestDrive: String? {
        let drives = state.readings.drives.filter { $0.temperature != nil }
        guard drives.count > 1, let warmest = drives.max(by: { ($0.temperature ?? 0) < ($1.temperature ?? 0) }) else { return nil }
        return tr("Wärmstes Laufwerk: {}", state.disks.first { $0.id == warmest.id }?.title ?? tr("unbekannt"))
    }

    private func row(_ fan: PanelSource, _ series: PanelChart.Series, _ row: NSRect, _ columns: Columns, chart: NSRect, mark: Int?) {
        let middle = row.midY.rounded()
        let opacity: CGFloat = fan.isHidden ? 0.42 : 1
        let place = NSRect(x: columns.name.lowerBound, y: middle - 12, width: columns.name.upperBound - columns.name.lowerBound, height: 24)
        if let renaming = state.renaming, renaming.id == fan.id {
            nameField(renaming, fan.name, place)
        } else {
            canvas.faded(opacity) { name(fan, place) }
        }

        let value = state.history.samples.isEmpty ? .missing : series.value(mark ?? state.history.samples.count - 1)
        let baseline = PanelFont.baseline(PanelFont.bold, top: middle - 12, height: 24)
        canvas.faded(opacity) {
            canvas.icon(.fan, NSRect(x: row.minX, y: middle - 8, width: 16, height: 16), PanelColor.device(.cooling))
            curve(series, PanelColor.device(.cooling), chart, mark: mark)
            var end = columns.speed
            if !value.unit.isEmpty { end -= 3 + canvas.text(value.unit, x: end, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right) }
            canvas.text(value.number, x: end, baseline: baseline, PanelFont.bold, value.isMissing ? PanelColor.dim : PanelColor.text, align: .right)
        }
        canvas.add(PanelItem(id: "cooling.\(fan.id)", role: .text, frame: NSRect(x: chart.minX, y: row.minY, width: columns.speed - chart.minX, height: row.height),
                             label: fan.name, value: value.text))

        if !fan.isHidden {
            let toggle = NSRect(x: columns.toggle, y: middle - 10, width: 34, height: 20)
            canvas.faded(fan.canToggle ? 1 : 0.42) { self.toggle(fan.isOn, x: toggle.minX, y: toggle.minY) }
            canvas.add(PanelItem(id: "fan.\(fan.id)", role: .toggle, frame: toggle.insetBy(dx: -6, dy: -6), label: tr("{} in der Menüleiste", fan.name), action: .toggleFan(fan.id),
                                 isEnabled: fan.canToggle, isOn: fan.isOn, focusFrame: toggle, focusRadius: 10))
        }
        eye(fan, NSRect(x: row.maxX - 22, y: middle - 14, width: 28, height: 28))
    }

    /// Hides a fan everywhere, or brings it back.
    private func eye(_ fan: PanelSource, _ frame: NSRect) {
        let id = Self.id(eyeOf: fan.id)
        let isHovered = state.hovered == id
        if isHovered { canvas.fill(frame, state.pressed == id ? PanelColor.pressed : PanelColor.hover, radius: 6) }
        canvas.faded(fan.canToggle ? 1 : 0.42) {
            canvas.icon(fan.isHidden ? .eyeOff : .eye, frame.insetBy(dx: 6, dy: 6), isHovered ? PanelColor.text : PanelColor.dim)
        }
        let help = tr(fan.isHidden ? "Wieder einblenden" : fan.canToggle ? "Komplett ausblenden" : "Bleibt, weil sonst nichts in der Menüleiste steht")
        canvas.add(PanelItem(id: id, role: .button, frame: frame, label: tr(fan.isHidden ? "{} einblenden" : "{} ausblenden", fan.name), action: .hideFan(fan.id),
                             isEnabled: fan.canToggle, focusRadius: 6, help: help))
    }

    /// A button that turns into the field for a new name.
    private func name(_ fan: PanelSource, _ place: NSRect) {
        let id = Self.id(nameOf: fan.id)
        let isHovered = state.hovered == id
        let limit = place.width - 28
        let width = PanelCanvas.width(fan.name, PanelFont.text)
        let frame = NSRect(x: place.minX - 2, y: place.minY, width: min(width, limit) + 28, height: place.height)
        if isHovered { canvas.fill(frame, state.pressed == id ? PanelColor.pressed : PanelColor.hover, radius: 6) }
        canvas.text(fan.name, x: place.minX + 4, baseline: PanelFont.baseline(PanelFont.text, top: place.minY, height: place.height), PanelFont.text, PanelColor.text, limit: limit)
        canvas.icon(.pencil, NSRect(x: frame.maxX - 17, y: place.minY + 6, width: 12, height: 12), isHovered ? PanelColor.accent : PanelColor.dim)
        canvas.add(PanelItem(id: id, role: .button, frame: frame, label: tr("{} umbenennen", fan.name), action: .editFanName(fan.id), focusRadius: 6, help: width <= limit ? nil : fan.name))
    }

    private func nameField(_ renaming: PanelState.Renaming, _ old: String, _ place: NSRect) {
        let frame = NSRect(x: place.minX - 2, y: place.minY, width: place.width + 2, height: place.height)
        canvas.fill(frame, PanelColor.button, radius: 4)
        canvas.border(frame, PanelColor.accent, width: 2, radius: 4)
        // Of a long name, the end is visible, where it is being written.
        var shown = Substring(renaming.text)
        while !shown.isEmpty, PanelCanvas.width(String(shown), PanelFont.text) > frame.width - 14 { shown.removeFirst() }
        let x = frame.minX + 6
        let width = PanelCanvas.width(String(shown), PanelFont.text)
        if renaming.isOld { canvas.fill(NSRect(x: x - 1, y: frame.minY + 4, width: width + 2, height: frame.height - 8), PanelColor.accent) }
        canvas.text(String(shown), x: x, baseline: PanelFont.baseline(PanelFont.text, top: frame.minY, height: frame.height), PanelFont.text,
                    renaming.isOld ? PanelColor.onAccent : PanelColor.text)
        if !renaming.isOld { canvas.fill(NSRect(x: x + width + 1, y: frame.minY + 5, width: 1, height: frame.height - 10), PanelColor.text) }
        canvas.add(PanelItem(id: Self.nameField, role: .textField, frame: frame, label: tr("Neuer Name für {}", old), value: renaming.text))
    }

    func curve(_ series: PanelChart.Series, _ color: NSColor, _ chart: NSRect, mark: Int?) {
        let ages = state.history.ages
        canvas.fill(NSRect(x: chart.minX, y: chart.maxY - 1, width: chart.width, height: 1), PanelColor.grid)
        if let mark {
            canvas.fill(NSRect(x: x(age: ages[mark], in: chart) - 0.5, y: chart.minY, width: 1, height: chart.height), PanelColor.text.withAlphaComponent(0.7))
        }
        canvas.shifted(visible: chart) {
            draw(series, color: color, width: 1.5, opacity: 0.28, base: chart.maxY) { index, share in
                NSPoint(x: x(age: ages[index], in: chart), y: chart.maxY - 1 - CGFloat(min(max(share, 0), 1)) * (chart.height - 2))
            }
        }
    }
}
