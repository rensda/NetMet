import AppKit
import NetMetCore

/// How well an adapter worked since the sample before.
struct LinkSample: Equatable {
    var id: String
    var change: LinkChange
    var isWireless = false
    /// In dBm.
    var signal: Double?
    var noise: Double?

    /// Counts add up, levels become their mean.
    static func combined(_ samples: [PanelSample]) -> [LinkSample] {
        var ids: [String] = []
        var groups: [String: [LinkSample]] = [:]
        for sample in samples {
            for link in sample.links {
                if groups[link.id] == nil { ids.append(link.id) }
                groups[link.id, default: []].append(link)
            }
        }
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        return ids.map { id -> LinkSample in
            let links = groups[id] ?? []
            var change = LinkChange()
            for link in links { change.add(link.change) }
            return LinkSample(id: id, change: change, isWireless: links.contains { $0.isWireless }, signal: mean(links.compactMap(\.signal)), noise: mean(links.compactMap(\.noise)))
        }
    }
}

/// Where the small charts of the adapters are. The origin is at the top left of the body.
struct PanelQuality {
    static let headHeight: CGFloat = 18
    static let textHeight: CGFloat = 16
    static let detailHeight: CGFloat = 14
    private static let gap = NSSize(width: 16, height: 10)
    /// Any lower, and nothing would be left of the charts.
    private static let lowestBlock: CGFloat = 58

    let frame: NSRect
    /// One for every adapter that has enough space.
    let blocks: [NSRect]
    /// The parts of each block, with the texts above and below the chart.
    let cells: [[NSRect]]

    /// `counts` has the number of cells of every adapter.
    init(counts: [Int], in layout: PanelLayout = .standard) {
        let frame = PanelCores.frame(in: layout)
        let gap = Self.gap
        let fitting = Int((frame.height + gap.height) / (Self.lowestBlock + gap.height))
        let shown = min(counts.count, max(1, fitting))
        let height = (frame.height - gap.height * CGFloat(max(0, shown - 1))) / CGFloat(max(1, shown))
        let blocks = (0..<shown).map { index -> NSRect in
            NSRect(x: frame.minX, y: frame.minY + (height + gap.height) * CGFloat(index), width: frame.width, height: height)
        }
        self.frame = frame
        self.blocks = blocks
        cells = zip(blocks, counts).map { block, count -> [NSRect] in
            (0..<count).map { index -> NSRect in
                let place = layout.pageColumn(index, of: count, gap: gap.width, in: block.width)
                return NSRect(x: block.minX + place.x, y: block.minY + Self.headHeight, width: place.width, height: block.height - Self.headHeight)
            }
        }
    }

    static func chart(in cell: NSRect) -> NSRect {
        NSRect(x: cell.minX, y: cell.minY + textHeight, width: cell.width, height: cell.height - textHeight - detailHeight)
    }
}

/// One value of an adapter.
struct PanelQualityValue {
    /// Part of the ID of its item.
    var key: String
    var title: String
    /// Nil if there is no reading.
    var value: String?
    var detail: String
    /// Shares of the height of the chart, one for every sample.
    var shares: [Double?]
}

extension PanelState {
    /// Whether the adapters with their losses take the place of the big chart.
    var showsQuality: Bool { page == nil && device == .network && settings.networkView == .quality }

    /// Whether an adapter that counts is in use.
    var isConnected: Bool { adapters.contains { $0.isOn && $0.isConnected } }

    var qualityAdapters: [(adapter: PanelSource, isWireless: Bool)] {
        let links = history.samples.last?.links ?? []
        let used = adapters.filter { $0.isOn && $0.isConnected }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return used.map { adapter in (adapter: adapter, isWireless: links.contains { $0.id == adapter.id && $0.isWireless }) }
    }

    /// `marked` is the sample under the mouse. Without one, losses and errors are those of the whole range.
    func quality(of id: String, isWireless: Bool, marked: Int?) -> [PanelQualityValue] {
        let links: [LinkSample?] = history.samples.map { sample in sample.links.first { $0.id == id } }
        let shown: LinkSample? = links.isEmpty ? nil : links[marked ?? links.count - 1]
        let change: LinkChange? = marked == nil ? history.extremes.links[id] : shown?.change

        /// The scale ends at the peak, but never below `lowest`.
        func shares(_ value: (LinkSample) -> Double, lowest: Double) -> [Double?] {
            let values: [Double?] = links.map { link in link.map(value) }
            let peak = values.compactMap { $0 }.reduce(lowest, max)
            return values.map { value in value.map { $0 / peak } }
        }
        func detail(_ received: KeyPath<LinkCounters, UInt64>, _ sent: KeyPath<LinkCounters, UInt64>) -> String {
            guard let counters = linkCounters[id] else { return "" }
            return "↓ \(LinkFormatter.count(counters[keyPath: received], locale: locale))  ↑ \(LinkFormatter.count(counters[keyPath: sent], locale: locale))"
        }
        var values = [
            PanelQualityValue(key: "loss", title: "Paketverlust", value: change.map { LinkFormatter.loss($0.lossShare, locale: locale) },
                              detail: detail(\.receivedLost, \.sentLost), shares: shares({ $0.change.lossShare }, lowest: 0.01)),
            PanelQualityValue(key: "errors", title: "Fehler", value: change.map { LinkFormatter.count($0.errors, locale: locale) },
                              detail: detail(\.receivedErrors, \.sentErrors), shares: shares({ Double($0.change.errors) }, lowest: 5)),
        ]
        if isWireless {
            // From -90 dBm, where hardly anything works, to -30 dBm right next to the router.
            let levels: [Double?] = links.map { link in link?.signal.map { min(max(($0 + 90) / 60, 0), 1) } }
            let noise = shown?.noise.map { "Rauschen \(LinkFormatter.level($0))" }
            values.append(PanelQualityValue(key: "signal", title: "Signal", value: shown?.signal.map { LinkFormatter.level($0) }, detail: noise ?? "", shares: levels))
        }
        return values
    }
}

extension PanelScene {
    private var networkChoices: [(choice: PanelChoice, title: String)] { NetworkView.allCases.map { (choice: PanelChoice.networkView($0), title: $0.title) } }
    private var networkViewsX: CGFloat { Self.margin + PanelCanvas.width(PanelDevice.network.title, PanelFont.title).rounded(.up) + 16 }
    private var networkViewWidths: [CGFloat] { networkChoices.map { (PanelCanvas.width($0.title, PanelFont.smallBold) + 20).rounded(.up) } }
    var networkViewsEnd: CGFloat { networkViewWidths.reduce(networkViewsX + 4, +) }

    /// Next to the title of the chart.
    func networkViews() {
        group("Ansicht", networkChoices, x: networkViewsX, y: 15, widths: networkViewWidths, rowHeight: 20)
    }

    /// Next to the title there is not always enough space for this.
    func noConnection(in frame: NSRect) {
        canvas.text(state.subtitle(of: .network), x: frame.midX, baseline: frame.midY, PanelFont.text, PanelColor.dim, align: .center, halo: PanelColor.chart)
    }

    /// A block with small charts for every adapter.
    func quality() {
        let adapters = state.qualityAdapters
        let places = PanelQuality(counts: adapters.map { $0.isWireless ? 3 : 2 }, in: layout)
        guard !adapters.isEmpty else { return noConnection(in: places.frame) }
        let ages = state.history.ages
        let charts = places.cells.flatMap { $0 }.map { PanelQuality.chart(in: $0) }
        let marked = mark(in: charts)?.sample

        for (index, block) in places.blocks.enumerated() {
            let (adapter, isWireless) = adapters[index]
            qualityHead(adapter, in: block)
            let values = state.quality(of: adapter.id, isWireless: isWireless, marked: marked)
            for (value, cell) in zip(values, places.cells[index]) { qualityCell(value, of: adapter, in: cell, ages: ages, marked: marked) }
        }

        let hidden = adapters.count - places.blocks.count
        var hint = hidden > 0 ? "\(hidden) weitere bei größerem Fenster" : "↓ ↑ Zählerstand insgesamt"
        if let marked { hint = text(age: ages[marked]) }
        footer(below: places.frame, hint, isHovered: marked != nil)
    }

    /// The name on the left and the speed of the connection on the right. A long name gives way.
    private func qualityHead(_ adapter: PanelSource, in block: NSRect) {
        let baseline = PanelFont.baseline(PanelFont.smallBold, top: block.minY, height: PanelQuality.headHeight - 2)
        let speed = state.linkSpeeds[adapter.id].flatMap { LinkFormatter.speed($0, locale: state.locale) }
        var space = block.width
        if let speed { space -= canvas.text(speed, x: block.maxX, baseline: baseline, PanelFont.small, PanelColor.dim, align: .right) + 16 }
        let detail = adapter.detail ?? ""
        if !detail.isEmpty { space -= PanelCanvas.width(detail, PanelFont.small) + 6 }
        let width = canvas.text(adapter.name, x: block.minX, baseline: baseline, PanelFont.smallBold, PanelColor.text, limit: space)
        canvas.text(detail, x: block.minX + width + 6, baseline: baseline, PanelFont.small, PanelColor.dim)
        canvas.add(PanelItem(id: "link.\(adapter.id)", role: .text, frame: NSRect(x: block.minX, y: block.minY, width: block.width, height: PanelQuality.headHeight - 2),
                             label: adapter.title, value: speed))
    }

    private func qualityCell(_ value: PanelQualityValue, of adapter: PanelSource, in cell: NSRect, ages: [Double], marked: Int?) {
        let chart = PanelQuality.chart(in: cell)
        let top = PanelFont.baseline(PanelFont.small, top: cell.minY, height: PanelQuality.textHeight)
        let bottom = PanelFont.baseline(PanelFont.small, top: chart.maxY + 1, height: PanelQuality.detailHeight)
        canvas.text(value.title, x: cell.minX, baseline: top, PanelFont.small, PanelColor.dim)
        canvas.text(value.value ?? PanelValue.missing.number, x: cell.maxX, baseline: top, PanelFont.smallBold, value.value == nil ? PanelColor.dim : PanelColor.text, align: .right)
        canvas.text(value.detail, x: cell.minX, baseline: bottom, PanelFont.small, PanelColor.dim, limit: cell.width)

        canvas.fill(NSRect(x: chart.minX, y: chart.midY.rounded(), width: chart.width, height: 1), PanelColor.grid)
        if let marked {
            canvas.fill(NSRect(x: x(age: ages[marked], in: chart) - 0.5, y: chart.minY, width: 1, height: chart.height), PanelColor.text.withAlphaComponent(0.7))
        }
        let series = PanelChart.Series(name: "", label: "", shares: value.shares) { _ in .missing }
        canvas.shifted(visible: chart) {
            draw(series, color: PanelColor.device(.network), width: 1.25, opacity: 0.28, base: chart.maxY) { index, share in
                NSPoint(x: x(age: ages[index], in: chart), y: chart.maxY - 1 - CGFloat(min(max(share, 0), 1)) * (chart.height - 2))
            }
        }
        canvas.border(chart, PanelColor.grid)
        let spoken = (value.value ?? PanelValue.missing.text) + (value.detail.isEmpty ? "" : ", \(value.detail)")
        canvas.add(PanelItem(id: "link.\(adapter.id).\(value.key)", role: .text, frame: cell, label: "\(adapter.name), \(value.title)", value: spoken))
    }
}
