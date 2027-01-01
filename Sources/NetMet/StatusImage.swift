import AppKit
import NetMetCore

/// The menu bar image. `DesignImage` draws most designs. The text design is an optional graph, then columns of one or two lines.
struct StatusImage {
    var readings: Readings
    var sections = Set(Section.allCases)
    var order = SegmentOrder()
    /// Shows a dot at the right edge.
    var badge = false
    var design = Design.standard
    var icons = IconSet.standard
    var layout = Layout.standard
    var graph = GraphStyle.standard
    var colors = ColorScheme.standard
    var font = FontStyle.standard
    var size = FontSize.standard
    var weight = FontWeight.standard
    var bandwidthUnit = BandwidthUnit.standard
    var temperatureUnit = TemperatureUnit.standard
    var videoMemoryUnit = VideoMemoryUnit.standard
    var fans = FanSettings()

    static let height: CGFloat = 22
    private static let graphWidth: CGFloat = 36
    private static let gap: CGFloat = 5
    private static let columnGap: CGFloat = 9

    /// What the display says about a fan that does not turn.
    static var standstill: String { tr("steht") }

    var shownFans: [Fan] { fans.visible(readings.fans) }

    private var showsGraph: Bool { graph != .off && sections.contains(.network) }

    /// The font for text that uses the height of one line or, if it `isLarge`, of both.
    func fittingFont(isLarge: Bool, height: CGFloat = StatusImage.height) -> NSFont {
        let wanted = font.font(size: isLarge ? size.oneLine : size.twoLines, weight: weight)
        // At the largest size, a few fonts are too tall for two lines. They get as large as fits.
        let share = (height / (isLarge ? 1 : 2) - 2 * StatusImage.Line.margin) / wanted.ink.height
        return share < 1 ? font.font(size: wanted.pointSize * share, weight: weight) : wanted
    }

    func make() -> NSImage {
        design == .text ? makeText() : DesignImage(look: self).make()
    }

    /// The groups that `make` draws, from left to right.
    var slots: [SegmentSlot] {
        guard design == .text else { return DesignImage(look: self).slots }
        // More than two fans have several columns, which move together.
        return placedColumns.map(\.slot).reduce(into: []) { slots, slot in
            if let last = slots.last, last.segments == slot.segments {
                slots[slots.count - 1].width = slot.x + slot.width - last.x
            } else {
                slots.append(slot)
            }
        }
    }

    /// `x` and `width` are those of the text. The network column starts with the graph.
    private var placedColumns: [(column: Column, x: CGFloat, width: CGFloat, slot: SegmentSlot)] {
        var left: CGFloat = 0
        return columns.map { column in
            let x = left + (showsGraph && column.segments == [.network] ? Self.graphWidth + Self.gap : 0)
            let width = column.width(font: fittingFont(isLarge: column.isLarge))
            let slot = SegmentSlot(segments: column.segments, x: left, width: x + width - left)
            left = x + width + Self.columnGap
            return (column, x, width, slot)
        }
    }

    private func makeText() -> NSImage {
        let placed = placedColumns
        let textEnd = placed.last.map { $0.x + $0.width } ?? 0
        let graphLeft = placed.first { $0.column.segments == [.network] }?.slot.x ?? 0
        let imageSize = NSSize(width: textEnd + (badge ? 8 : 0), height: Self.height)

        let image = NSImage(size: imageSize, flipped: false) { _ in
            if showsGraph {
                let area = NSRect(x: graphLeft + 0.5, y: 3, width: Self.graphWidth - 1, height: Self.height - 6)
                NetworkGraph(look: self, area: area, primary: colors.primary, secondary: colors.secondary).draw()
            }
            for (column, x, width, _) in placed {
                let lineHeight = Self.height / CGFloat(column.lines.count)
                for (index, line) in column.lines.enumerated() {
                    let y = Self.height - CGFloat(index + 1) * lineHeight
                    line.draw(font: fittingFont(isLarge: column.isLarge), in: NSRect(x: x, y: y, width: width, height: lineHeight))
                }
            }
            if badge {
                colors.primary.setFill()
                NSBezierPath(ovalIn: NSRect(x: textEnd + 3, y: Self.height / 2 - 2.5, width: 5, height: 5)).fill()
            }
            return true
        }
        // macOS colors template images to match the menu bar.
        image.isTemplate = colors == .automatic
        return image
    }

    // MARK: Text

    enum Label: Equatable {
        case text(String)
        case symbol(String)
    }

    struct Line {
        var label: Label
        var text: String
        /// Read out by VoiceOver.
        var name: String
        var color: NSColor
    }

    struct Column {
        /// From top to bottom.
        var lines: [Line]
        /// The longest texts that can appear, so that the width never changes.
        var samples: [String]
        /// Labels that can appear besides those of the lines, for the same reason.
        var labelSamples: [Label] = []
        /// Whether the text uses the height of both lines.
        var isLarge = false
        /// Moved together.
        var segments: [Segment]
    }

    /// Also what VoiceOver reads in every design.
    var columns: [Column] {
        var columns: [Column] = []
        if sections.contains(.network) {
            columns.append(Column(lines: networkLines, samples: networkSamples, isLarge: layout == .combined, segments: [.network]))
        }
        if sections.contains(.disk) {
            columns.append(Column(lines: diskLines, samples: ["99,9 MB/s", "99,9 GB/s", "999 kB/s"], segments: [.disk]))
        }

        let pairs = [
            pair((.cpu, "CPU", percent(readings.cpu)), (.memory, "RAM", percent(readings.memory?.share)), samples: ["100 %"]),
            pair((.gpu, "GPU", percent(readings.gpu?.load)), (.videoMemory, "VRAM", videoMemory),
                 samples: sections.contains(.videoMemory) && videoMemoryUnit == .gigabytes ? ["100 %", "99,9 GB", "999 GB"] : ["100 %"]),
            pair((.cpuTemperature, "CPU", degrees(readings.temperatures.cpu)), (.gpuTemperature, "GPU", degrees(readings.temperatures.gpu)),
                 samples: temperatureSamples),
        ]
        columns += pairs.compactMap { $0 }

        if sections.contains(.fans) {
            let fans = shownFans
            for first in stride(from: 0, to: fans.count, by: 2) {
                let pair = fans[first..<min(first + 2, fans.count)]
                let lines = pair.enumerated().map { index, fan in
                    Line(label: .text(Fan.single), text: speed(fan.rpm), name: self.fans.name(of: fan), color: index == 0 ? colors.secondary : colors.primary)
                }
                columns.append(Column(lines: lines, samples: speedSamples, isLarge: fans.count == 1, segments: [.fans]))
            }
        }
        if sections.contains(.power) {
            var lines = [Line(label: .symbol("bolt.fill"), text: watts(readings.power?.system), name: tr("Verbrauch"), color: colors.secondary)]
            if let power = readings.power, power.isConnected {
                lines.append(Line(label: .symbol("powerplug.fill"), text: watts(power.input), name: tr("Netzteil liefert"), color: colors.primary))
            }
            // Always small, so that plugging in the cable does not resize the text.
            columns.append(Column(lines: lines, samples: ["99,9 W", "– W"], labelSamples: [.symbol("powerplug.fill")], segments: [.power]))
        }
        return order.sorted(columns, by: \.segments)
    }

    private typealias Value = (section: Section, label: String, text: String)

    /// Two values that belong together, or just one of them in a larger size. Nil if both are switched off.
    private func pair(_ upper: Value, _ lower: Value, samples: [String]) -> Column? {
        var lines: [Line] = []
        var segments: [Segment] = []
        for (value, color) in [(upper, colors.secondary), (lower, colors.primary)] where sections.contains(value.section) {
            lines.append(Line(label: .text(value.label), text: value.text, name: value.section.title, color: color))
            if !segments.contains(value.section.segment) { segments.append(value.section.segment) }
        }
        return lines.isEmpty ? nil : Column(lines: lines, samples: samples, isLarge: lines.count == 1, segments: segments)
    }

    /// Not every font has digits of equal width. Up to 199 °C or 299 °F, no text is wider than all of these.
    private var temperatureSamples: [String] {
        let first = temperatureUnit == .celsius ? "1" : "2"
        return (0...9).map { "\(first)\($0)\($0) \(temperatureUnit.symbol)" }
    }

    private var speedSamples: [String] {
        (1...9).map { RPMFormatter.string(Double($0 * 1111)) } + [Self.standstill, "– \(RPMFormatter.unit)"]
    }

    private var networkSamples: [String] {
        let whole = String(repeating: "9", count: bandwidthUnit.digits)
        return bandwidthUnit.symbols.flatMap { ["\(whole) \($0)", "99,9 \($0)"] }
    }

    private var networkLines: [Line] {
        func line(_ arrow: String, _ name: String, _ value: (Rate) -> Double, _ color: NSColor) -> Line {
            Line(label: .text(arrow), text: readings.history.text(value, unit: bandwidthUnit), name: name, color: color)
        }
        switch layout {
        case .separate:
            return [line("↑", "Upload", \.upload, colors.secondary), line("↓", "Download", \.download, colors.primary)]
        case .combined:
            return [line("↕", Section.network.title, \.total, colors.primary)]
        }
    }

    private var diskLines: [Line] {
        // "L" is for "Lesen" and "S" for "Schreiben", in English "R" and "W".
        let read = readings.diskHistory.text(\.download, unit: .bytes)
        let written = readings.diskHistory.text(\.upload, unit: .bytes)
        return [
            Line(label: .text(tr("L")), text: read, name: tr("Festplatte liest"), color: colors.secondary),
            Line(label: .text(tr("S")), text: written, name: tr("Festplatte schreibt"), color: colors.primary),
        ]
    }

    func percent(_ share: Double?) -> String {
        share.map { PercentFormatter.string($0) } ?? "– %"
    }

    var videoMemory: String {
        let memory = readings.gpu?.memory
        switch videoMemoryUnit {
        case .gigabytes: return memory.map { GigabyteFormatter.string($0.used) } ?? "– GB"
        case .percent: return percent(memory?.share)
        }
    }

    func degrees(_ celsius: Double?) -> String {
        celsius.map { TemperatureFormatter.string($0, unit: temperatureUnit) } ?? "– \(temperatureUnit.symbol)"
    }

    func speed(_ rpm: Double?) -> String {
        rpm.map { $0 < Fan.slowest ? Self.standstill : RPMFormatter.string($0) } ?? "– \(RPMFormatter.unit)"
    }

    func watts(_ value: Double?) -> String {
        value.map { WattFormatter.string($0) } ?? "– W"
    }
}

extension StatusImage.Column {
    func width(font: NSFont) -> CGFloat {
        let label = (labelSamples + lines.map(\.label)).map { $0.width(font: font) }.max() ?? 0
        let text = (samples + lines.map(\.text)).map { font.width(of: $0) }.max() ?? 0
        return ceil(label + font.pointSize / 2 + text)
    }
}

extension StatusImage.Line {
    /// Kept free above and below the text of a line. macOS moves text to whole pixels, which takes up to half a pixel of it.
    static let margin: CGFloat = 0.35

    func draw(font: NSFont, in rect: NSRect) {
        let baseline = font.baseline(in: rect)
        font.draw(text, at: NSPoint(x: rect.maxX - font.width(of: text), y: baseline), color: color)
        switch label {
        case .text(let label):
            font.draw(label, at: NSPoint(x: rect.minX, y: baseline), color: color)
        case .symbol(let name):
            guard let image = StatusImage.Label.image(name, font: font, color: color) else { return }
            // At the largest size, symbols are higher than a line.
            let scale = min(1, (rect.height - 2 * Self.margin) / image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: NSRect(x: rect.minX, y: rect.midY - size.height / 2, width: size.width, height: size.height))
        }
    }
}

extension NSFont {
    func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: self]).width
    }

    /// `origin` is the start of the baseline.
    func draw(_ text: String, at origin: NSPoint, color: NSColor) {
        // Without options, the rectangle starts at the baseline.
        (text as NSString).draw(with: NSRect(origin: origin, size: .zero), options: [], attributes: [.font: self, .foregroundColor: color])
    }

    /// Fonts differ in line height. Centering keeps all of them in place. At the largest size,
    /// slashes and arrows can then reach out of the line, so the baseline moves until they fit.
    func baseline(in line: NSRect) -> CGFloat {
        let height = ("0" as NSString).size(withAttributes: [.font: self]).height
        let centered = line.midY + height / 2 - NSLayoutManager().defaultBaselineOffset(for: self)
        let ink = self.ink
        let margin = StatusImage.Line.margin
        return max(min(centered, line.maxY - margin - ink.maxY), line.minY + margin - ink.minY)
    }

    /// The area that the tallest characters of the display cover, relative to the baseline.
    /// The slash stands between letters, because the system font draws it differently there.
    var ink: CGRect {
        let tallest = NSAttributedString(string: "Mbit/s,%↑↓↕", attributes: [.font: self])
        return CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(tallest), .useGlyphPathBounds)
    }
}

extension StatusImage.Label {
    static func image(_ name: String, font: NSFont, color: NSColor) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: font.pointSize - 1, weight: .medium)
            .applying(.init(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
    }

    func width(font: NSFont) -> CGFloat {
        switch self {
        case .text(let text): font.width(of: text)
        case .symbol(let name): Self.image(name, font: font, color: .black)?.size.width ?? 0
        }
    }
}
