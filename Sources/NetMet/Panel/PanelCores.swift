import AppKit

/// Where the small charts of the cores are. The origin is at the top left of the body.
struct PanelCores {
    static let textHeight: CGFloat = 16

    /// All of them together.
    static func frame(in layout: PanelLayout) -> NSRect {
        NSRect(x: PanelScene.margin, y: 52, width: layout.contentWidth, height: 266 + layout.chartExtra)
    }

    let frame: NSRect
    let count: Int
    let columns: Int
    let hasText: Bool
    private let gap: NSSize
    private let cell: NSSize

    init(count: Int, in layout: PanelLayout = .standard) {
        let frame = Self.frame(in: layout)
        self.frame = frame
        self.count = count
        // More of them leave no space for text.
        let hasText = count <= 64
        let gap = hasText ? NSSize(width: 10, height: 8) : NSSize(width: 4, height: 4)
        func size(_ columns: Int) -> NSSize {
            let rows = CGFloat((count + columns - 1) / columns)
            return NSSize(width: (frame.width - gap.width * CGFloat(columns - 1)) / CGFloat(columns), height: (frame.height - gap.height * (rows - 1)) / rows)
        }
        /// Low for charts that are a little wider than high, in complete rows.
        func cost(_ columns: Int) -> CGFloat {
            let size = size(columns)
            let height = size.height - (hasText ? Self.textHeight : 0)
            guard size.width >= 8, height >= 8 else { return .infinity }
            let empty = (count + columns - 1) / columns * columns - count
            return abs(log(size.width / height / 1.8)) + CGFloat(empty) / CGFloat(columns)
        }
        columns = (1...max(1, count)).min { cost($0) < cost($1) } ?? 1
        cell = size(columns)
        self.hasText = hasText
        self.gap = gap
    }

    /// With the text above the chart.
    func cell(_ index: Int) -> NSRect {
        NSRect(x: frame.minX + (cell.width + gap.width) * CGFloat(index % columns), y: frame.minY + (cell.height + gap.height) * CGFloat(index / columns),
               width: cell.width, height: cell.height)
    }

    func chart(_ index: Int) -> NSRect {
        let cell = cell(index)
        let top = hasText ? Self.textHeight : 0
        return NSRect(x: cell.minX, y: cell.minY + top, width: cell.width, height: cell.height - top)
    }
}

extension PanelScene {
    /// Next to the title of the chart.
    func cpuViews() {
        let choices = CPUView.allCases.map { (choice: PanelChoice.cpuView($0), title: $0.title) }
        let widths = choices.map { (PanelCanvas.width($0.title, PanelFont.smallBold) + 20).rounded(.up) }
        group("Ansicht", choices, x: Self.margin + PanelCanvas.width(state.device.title, PanelFont.title).rounded(.up) + 16, y: 15, widths: widths, rowHeight: 20)
    }

    func cores() {
        let history = state.history
        let (samples, ages) = (history.samples, history.ages)
        let frame = PanelCores.frame(in: layout)
        guard let count = samples.last(where: { !$0.cores.isEmpty })?.cores.count else {
            canvas.text("gerade kein Messwert", x: frame.midX, baseline: frame.midY, PanelFont.text, PanelColor.dim, align: .center)
            return
        }
        let cores = PanelCores(count: count, in: layout)
        let color = PanelColor.device(.cpu)
        func x(_ index: Int, in chart: NSRect) -> CGFloat { chart.maxX - CGFloat(ages[index] / history.range.seconds) * chart.width }

        // The mouse marks the same moment in every chart.
        let mouse = state.mouse.map(canvas.local)
        let hovered = mouse.flatMap { mouse in (0..<count).first { cores.chart($0).contains(mouse) } }
        let marked = hovered.flatMap { core -> Int? in
            guard let mouse else { return nil }
            let chart = cores.chart(core)
            return ages.indices.filter { ages[$0] <= history.range.seconds + 1e-6 }.min { abs(x($0, in: chart) - mouse.x) < abs(x($1, in: chart) - mouse.x) }
        }
        let shown = marked ?? samples.count - 1

        // Without enough space only the number stays, then nothing. The longest texts decide, so that all cores look the same.
        let space = cores.cell(0).width - PanelCanvas.width(state.percent(1).text, PanelFont.smallBold) - 6
        let name = ["Kern ", ""].first { PanelCanvas.width("\($0)\(count)", PanelFont.small) <= space }

        var hint = "jeweils 0 bis 100 %"
        for core in 0..<count {
            let shares: [Double?] = samples.map { core < $0.cores.count ? Double($0.cores[core]) : nil }
            let value = state.percent(shares[shown])
            let chart = cores.chart(core)
            if cores.hasText {
                let cell = cores.cell(core)
                let baseline = PanelFont.baseline(PanelFont.small, top: cell.minY, height: PanelCores.textHeight)
                if let name { canvas.text("\(name)\(core + 1)", x: cell.minX, baseline: baseline, PanelFont.small, PanelColor.dim) }
                canvas.text(value.isMissing ? value.number : value.text, x: cell.maxX, baseline: baseline, PanelFont.smallBold, PanelColor.text, align: .right)
            }
            canvas.fill(NSRect(x: chart.minX, y: chart.midY.rounded(), width: chart.width, height: 1), PanelColor.grid)
            if let marked {
                canvas.fill(NSRect(x: x(marked, in: chart) - 0.5, y: chart.minY, width: 1, height: chart.height), PanelColor.text.withAlphaComponent(0.7))
            }
            let series = PanelChart.Series(name: "", label: "", shares: shares) { state.percent(shares[$0]) }
            canvas.shifted(visible: chart) {
                draw(series, color: color, width: 1.25, opacity: 0.28, base: chart.maxY) { index, share in
                    NSPoint(x: x(index, in: chart), y: chart.maxY - 1 - CGFloat(min(max(share, 0), 1)) * (chart.height - 2))
                }
            }
            canvas.border(chart, PanelColor.grid)
            if core == hovered { hint = "Kern \(core + 1), \(text(age: ages[shown])): \(value.text)" }
            canvas.add(PanelItem(id: "core.\(core + 1)", role: .text, frame: cores.cell(core), label: "Kern \(core + 1)", value: value.text))
        }

        let baseline = frame.maxY + 20
        canvas.text(history.range.marks.first ?? "", x: frame.minX, baseline: baseline, PanelFont.small, PanelColor.dim)
        canvas.text(hint, x: frame.midX, baseline: baseline, PanelFont.small, hovered == nil ? PanelColor.dim : PanelColor.text, align: .center)
        canvas.text(history.range.marks.last ?? "", x: frame.maxX, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right)
    }
}
