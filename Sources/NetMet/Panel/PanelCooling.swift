import AppKit
import NetMetCore

/// Where the charts of temperatures and fans are. The origin is at the top left of the body.
struct PanelCooling {
    static let textHeight: CGFloat = 20
    /// Only wider cells have room for the unit of a fan.
    static let wide: CGFloat = 170

    let frame: NSRect
    /// With the text above the chart.
    let temperatures: [NSRect]
    let fans: [NSRect]

    /// The temperatures are in a column on the left, the fans side by side next to it.
    init(temperatures: Int, fans: Int, in layout: PanelLayout = .standard) {
        let frame = PanelCores.frame(in: layout)
        self.frame = frame
        let width: CGFloat = fans == 0 ? frame.width : min(240, max(150, frame.width / 4)).rounded()
        self.temperatures = Self.cells(temperatures, columns: 1, in: NSRect(x: frame.minX, y: frame.minY, width: width, height: frame.height))
        let left = temperatures == 0 ? 0 : width + 16
        let space = NSRect(x: frame.minX + left, y: frame.minY, width: frame.width - left, height: frame.height)
        // With more than three, a second row keeps the names readable.
        let isNarrow = fans > 1 && space.width / CGFloat(fans) < 110
        self.fans = Self.cells(fans, columns: isNarrow ? (fans + 1) / 2 : fans, in: space)
    }

    private static func cells(_ count: Int, columns: Int, in space: NSRect) -> [NSRect] {
        guard count > 0 else { return [] }
        let gap = NSSize(width: 10, height: 12)
        let rows = (count + columns - 1) / columns
        let size = NSSize(width: (space.width - gap.width * CGFloat(columns - 1)) / CGFloat(columns), height: (space.height - gap.height * CGFloat(rows - 1)) / CGFloat(rows))
        return (0..<count).map { index in
            NSRect(x: space.minX + (size.width + gap.width) * CGFloat(index % columns), y: space.minY + (size.height + gap.height) * CGFloat(index / columns),
                   width: size.width, height: size.height)
        }
    }

    static func chart(_ cell: NSRect) -> NSRect {
        NSRect(x: cell.minX, y: cell.minY + textHeight, width: cell.width, height: cell.height - textHeight)
    }
}

extension PanelScene {
    private struct CoolingCell {
        var id: String
        var icon: Icon
        var color: NSColor
        var series: PanelChart.Series
        var frame: NSRect
        /// The widest value.
        var longest: PanelValue
    }

    private var coolingCells: [CoolingCell] {
        let samples = state.history.samples
        let reported = state.history.reported
        var temperatures: [(id: String, device: PanelDevice, values: [Double?])] = []
        if reported.contains(.cpuTemperature) { temperatures.append((id: "cpu", device: .cpu, values: samples.map(\.cpuTemperature))) }
        if reported.contains(.gpuTemperature) { temperatures.append((id: "gpu", device: .gpu, values: samples.map(\.gpuTemperature))) }
        let fans = state.readings.fans
        let places = PanelCooling(temperatures: temperatures.count, fans: fans.count, in: layout)

        var cells: [CoolingCell] = []
        for (temperature, frame) in zip(temperatures, places.temperatures) {
            let values = temperature.values
            let series = PanelChart.Series(name: temperature.device.title, label: "", stroke: .dotted, isFilled: false, shares: values.map { $0.map { $0 / 100 } },
                                           value: { state.temperature(values[$0]) })
            cells.append(CoolingCell(
                id: temperature.id, icon: temperature.device.icon, color: PanelColor.device(temperature.device), series: series, frame: frame,
                longest: state.temperature(100)))
        }
        for ((fan, series), frame) in zip(zip(fans, PanelChart(.cooling, state).series), places.fans) {
            cells.append(CoolingCell(id: fan.id, icon: .fan, color: PanelColor.device(.cooling), series: series, frame: frame, longest: state.speed(9999)))
        }
        return cells
    }

    func cooling() {
        let ages = state.history.ages
        let cells = coolingCells
        let charts = cells.map { PanelCooling.chart($0.frame) }
        let mark = mark(in: charts)
        let shown = mark?.sample ?? ages.indices.last
        // Above every chart is the value of that moment.
        let when = mark.map { text(age: ages[$0.sample]) }
        let hint = when.map { $0 == state.history.range.marks.last ? "" : "Werte \($0)" } ?? "jeweils ab 0"
        for (index, cell) in cells.enumerated() {
            let chart = charts[index]
            let value = shown.map(cell.series.value) ?? .missing
            canvas.fill(NSRect(x: chart.minX, y: chart.midY.rounded(), width: chart.width, height: 1), PanelColor.grid)
            if let mark {
                canvas.fill(NSRect(x: x(age: ages[mark.sample], in: chart) - 0.5, y: chart.minY, width: 1, height: chart.height), PanelColor.text.withAlphaComponent(0.7))
            }
            canvas.shifted(visible: chart) {
                draw(cell.series, color: cell.color, width: 1.5, opacity: 0.28, base: chart.maxY) { index, share in
                    NSPoint(x: x(age: ages[index], in: chart), y: chart.maxY - 1 - CGFloat(min(max(share, 0), 1)) * (chart.height - 2))
                }
            }
            canvas.border(chart, PanelColor.grid)

            heading(of: cell, value)
        }
        footer(below: PanelCores.frame(in: layout), hint, isHovered: mark != nil)
    }

    /// Name and value. The name does not change with the value.
    private func heading(of cell: CoolingCell, _ value: PanelValue) {
        let frame = cell.frame
        let baseline = PanelFont.baseline(PanelFont.small, top: frame.minY - 2, height: PanelCooling.textHeight)
        canvas.icon(cell.icon, NSRect(x: frame.minX, y: frame.minY + 1, width: 14, height: 14), cell.color)
        let unit = frame.width >= PanelCooling.wide || cell.longest.unit.count <= 3 ? cell.longest.unit : ""
        func width(_ number: String, _ unit: String) -> CGFloat {
            PanelCanvas.width(number, PanelFont.smallBold) + (unit.isEmpty ? 0 : 3 + PanelCanvas.width(unit, PanelFont.small))
        }
        let left = frame.minX + 19
        let limit = frame.maxX - left - max(width(cell.longest.number, unit), width(value.number, value.unit.isEmpty ? "" : unit)) - 6
        let name = cell.series.name
        canvas.text(name, x: left, baseline: baseline, PanelFont.small, PanelColor.dim, limit: limit)
        var end = frame.maxX
        if !value.unit.isEmpty, !unit.isEmpty { end -= 3 + canvas.text(unit, x: end, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right) }
        canvas.text(value.number, x: end, baseline: baseline, PanelFont.smallBold, value.isMissing ? PanelColor.dim : PanelColor.text(value.heat), align: .right)
        let isComplete = PanelCanvas.width(name, PanelFont.small) <= limit
        canvas.add(PanelItem(id: "cooling.\(cell.id)", role: .text, frame: frame, label: name, value: value.text, help: isComplete ? nil : name))
    }
}
