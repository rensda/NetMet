import AppKit
import NetMetCore

/// Where the rows with the condition of the drives are. The origin is at the top left of the body.
struct PanelDrives {
    /// Lower rows would be hard to read, and higher ones would only be empty.
    static let rowHeights: ClosedRange<CGFloat> = 24...72
    private static let captionHeight: CGFloat = 18

    /// The line with the names of the columns.
    let caption: NSRect
    /// One for every drive that fits.
    let rows: [NSRect]
    /// Instead of the last row, if there are more drives than that.
    let rest: NSRect?

    init(count: Int, in layout: PanelLayout = .standard) {
        let frame = PanelCores.frame(in: layout)
        let caption = NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: Self.captionHeight)
        self.caption = caption
        let space = frame.maxY - caption.maxY
        let height = min(max((space / CGFloat(max(1, count))).rounded(.down), Self.rowHeights.lowerBound), Self.rowHeights.upperBound)
        let places = (0..<min(count, Int(space / height))).map { NSRect(x: frame.minX, y: caption.maxY + height * CGFloat($0), width: frame.width, height: height) }
        rows = places.count < count ? Array(places.dropLast()) : places
        rest = places.count < count ? places.last : nil
    }

    /// Everything from the first row to the last.
    var list: NSRect { rows.reduce(NSRect(x: caption.minX, y: caption.maxY, width: caption.width, height: 0)) { $0.union($1) } }

    /// Whether the rows have a second line below the name.
    var hasDetail: Bool { (rows.first?.height ?? 0) >= 38 }
}

extension PanelScene {
    /// The names of the two views of a device, next to its title. `end` is where they stop.
    func views() -> (choices: [(choice: PanelChoice, title: String)], x: CGFloat, widths: [CGFloat], end: CGFloat)? {
        let choices: [(choice: PanelChoice, title: String)]
        switch state.device {
        case .cpu: choices = CPUView.allCases.map { PanelChoice.cpuView($0) }.map { (choice: $0, title: $0.title) }
        case .network: choices = NetworkView.allCases.map { PanelChoice.networkView($0) }.map { (choice: $0, title: $0.title) }
        // Without any values there is nothing to choose.
        case .disk where state.hasHealth: choices = DiskView.allCases.map { PanelChoice.diskView($0) }.map { (choice: $0, title: $0.title) }
        default: return nil
        }
        let widths = choices.map { (PanelCanvas.width($0.title, PanelFont.smallBold) + 20).rounded(.up) }
        let x = Self.margin + PanelCanvas.width(state.device.title, PanelFont.title).rounded(.up) + 16
        return (choices, x, widths, x + widths.reduce(4, +))
    }

    /// From left to right, the same in all rows. All numbers are on the right of their column.
    private struct DriveColumns {
        var name: ClosedRange<CGFloat>
        var chart: ClosedRange<CGFloat>
        /// Where the numbers end.
        var temperature: CGFloat
        var wear: CGFloat
        var written: CGFloat
    }

    private func driveColumns(in row: NSRect) -> DriveColumns {
        let warnings = state.readings.drives.compactMap(\.warning).map { tr($0) }
        let names = state.disks.map { PanelCanvas.width($0.name, PanelFont.text) } + warnings.map { PanelCanvas.width($0, PanelFont.small) }
        // Long names do not take the space of the curves.
        let width = min(max((names.max() ?? 0).rounded(.up) + 2, 130), min(280, (row.width * 0.27).rounded()))
        let left = row.minX + 24
        let written = row.maxX, wear = written - 78, temperature = wear - 72
        let number = PanelCanvas.width("999", PanelFont.bold) + 3 + PanelCanvas.width(state.settings.temperatureUnit.symbol, PanelFont.small)
        return DriveColumns(name: left...(left + width), chart: (left + width + 12)...(temperature - number - 14).rounded(.down),
                            temperature: temperature, wear: wear, written: written)
    }

    /// A row for every drive: its temperature over time, its wear and how much it has written.
    func health() {
        let places = PanelDrives(count: state.disks.count, in: layout)
        let columns = driveColumns(in: places.caption)
        let charts = places.rows.map { row in
            let inset: CGFloat = row.height < 38 ? 3 : 7
            return NSRect(x: columns.chart.lowerBound, y: row.minY + inset, width: columns.chart.upperBound - columns.chart.lowerBound, height: row.height - 2 * inset)
        }
        let mark = mark(in: charts)?.sample

        let baseline = PanelFont.baseline(PanelFont.small, top: places.caption.minY - 2, height: 16)
        let scale = state.settings.temperatureUnit == .celsius ? "0 bis 100 °C" : "32 bis 212 °F"
        canvas.text(tr(scale), x: columns.chart.lowerBound, baseline: baseline, PanelFont.small, PanelColor.dim)
        for (title, right) in [("Temperatur", columns.temperature), ("Verschleiß", columns.wear), ("Geschrieben", columns.written)] {
            canvas.text(tr(title), x: right, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right)
        }
        for (index, (disk, row)) in zip(state.disks, places.rows).enumerated() {
            if index > 0 { canvas.fill(NSRect(x: row.minX, y: row.minY, width: row.width, height: 1), PanelColor.divider) }
            drive(disk, index, row, columns, chart: charts[index], hasDetail: places.hasDetail, mark: mark)
        }
        if let rest = places.rest {
            let text = tr("{} weitere…", state.disks.count - places.rows.count)
            canvas.text(text, x: columns.name.lowerBound, baseline: PanelFont.baseline(PanelFont.small, top: rest.minY, height: rest.height), PanelFont.small, PanelColor.dim)
            canvas.add(PanelItem(id: "health.rest", role: .text, frame: rest, label: text))
        }

        let when = mark.map { text(age: state.history.ages[$0]) } ?? ""
        footer(below: NSRect(x: columns.chart.lowerBound, y: places.list.minY, width: columns.chart.upperBound - columns.chart.lowerBound, height: places.list.height),
               when == state.history.range.marks.last ? "" : when, isHovered: true)
    }

    private func drive(_ disk: PanelSource, _ index: Int, _ row: NSRect, _ columns: DriveColumns, chart: NSRect, hasDetail: Bool, mark: Int?) {
        let place = state.readings.drives.firstIndex { $0.id == disk.id }
        let health = place.map { state.readings.drives[$0] }
        let middle = row.midY.rounded()
        canvas.icon(.disk, NSRect(x: row.minX, y: middle - 8, width: 16, height: 16), PanelColor.device(.disk))

        // A warning of the drive is more important than its volumes. Without a second line only the color tells of it.
        let warning = health?.warning.map { tr($0) }
        let detail = warning ?? disk.detail
        let detailColor = warning == nil ? PanelColor.dim : PanelColor.warm
        let limit = columns.name.upperBound - columns.name.lowerBound
        let showsDetail = hasDetail && detail != nil
        canvas.text(disk.name, x: columns.name.lowerBound, baseline: PanelFont.baseline(PanelFont.text, top: middle - (showsDetail ? 17 : 9), height: 18), PanelFont.text,
                    hasDetail || warning == nil ? PanelColor.text : PanelColor.warm, limit: limit)
        if showsDetail, let detail {
            canvas.text(detail, x: columns.name.lowerBound, baseline: PanelFont.baseline(PanelFont.small, top: middle + 1, height: 16), PanelFont.small, detailColor, limit: limit)
        }

        let values = state.history.samples.map { sample in place.flatMap { $0 < sample.drives.count ? sample.drives[$0] : nil } }
        // The newest sample can be older than the reading.
        let celsius: Double?
        if let mark { celsius = values[mark] } else { celsius = health?.temperature }
        let temperature = state.temperature(celsius)
        curve(PanelChart.Series(name: disk.name, label: "", stroke: .dotted, isFilled: false, shares: values.map { $0.map { $0 / 100 } },
                                value: { state.temperature(values[$0]) }),
              PanelColor.device(.disk), chart, mark: mark)
        let wear = state.percent(health?.wear), written = state.terabytes(health?.written)
        let baseline = PanelFont.baseline(PanelFont.bold, top: middle - 9, height: 18)
        for (value, right) in [(temperature, columns.temperature), (wear, columns.wear), (written, columns.written)] {
            var end = right
            if !value.unit.isEmpty { end -= 3 + canvas.text(value.unit, x: end, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right) }
            canvas.text(value.number, x: end, baseline: baseline, PanelFont.bold, value.isMissing ? PanelColor.dim : PanelColor.text(value.heat), align: .right)
        }

        let spoken = [warning, tr("Temperatur {}", temperature.text), tr("Verschleiß {}", wear.text), tr("geschrieben {}", written.text)].compactMap { $0 }
        let isShortened = PanelCanvas.width(disk.name, PanelFont.text) > limit || detail.map { !showsDetail || PanelCanvas.width($0, PanelFont.small) > limit } ?? false
        canvas.add(PanelItem(id: "health.\(index)", role: .text, frame: row, label: disk.title, value: spoken.joined(separator: ", "),
                             help: isShortened ? [disk.title, warning].compactMap { $0 }.joined(separator: ", ") : nil))
    }
}
