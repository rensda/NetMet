import AppKit
import NetMetCore

/// The menu bar image. In the text design: an optional graph, then up to six columns of one or two lines.
struct StatusImage {
    var readings: Readings
    var sections = Set(Section.allCases)
    /// Shows a dot at the right edge.
    var badge = false
    var design = Design.standard
    var layout = Layout.standard
    var graph = GraphStyle.standard
    var colors = ColorScheme.standard
    var font = FontStyle.standard
    var size = FontSize.standard
    var weight = FontWeight.standard
    var temperatureUnit = TemperatureUnit.standard
    var videoMemoryUnit = VideoMemoryUnit.standard

    static let height: CGFloat = 22
    private static let graphWidth: CGFloat = 36
    private static let gap: CGFloat = 5
    private static let columnGap: CGFloat = 9
    private static let barPitch: CGFloat = 2
    /// Below this peak (100 kbit/s) the graph stops scaling up, so idle traffic stays flat.
    private static let minimumScale = 12_500.0

    private var showsGraph: Bool { graph != .off && sections.contains(.network) }

    /// The font for text that uses the height of one line or, if it `isLarge`, of both.
    func fittingFont(isLarge: Bool) -> NSFont {
        let wanted = font.font(size: isLarge ? size.oneLine : size.twoLines, weight: weight)
        // At the largest size, a few fonts are too tall for two lines. They get as large as fits.
        let share = (Self.height / (isLarge ? 1 : 2) - 2 * StatusImage.Line.margin) / wanted.ink.height
        return share < 1 ? font.font(size: wanted.pointSize * share, weight: weight) : wanted
    }

    func make() -> NSImage {
        switch design {
        case .tiles: TileImage(look: self).make()
        case .text: makeText()
        }
    }

    private func makeText() -> NSImage {
        var x = showsGraph ? Self.graphWidth + Self.gap : 0
        var placed: [(column: Column, x: CGFloat, width: CGFloat)] = []
        for column in columns {
            let width = column.width(font: fittingFont(isLarge: column.isLarge))
            placed.append((column, x, width))
            x += width + Self.columnGap
        }
        let textEnd = x - Self.columnGap
        let imageSize = NSSize(width: textEnd + (badge ? 8 : 0), height: Self.height)

        let image = NSImage(size: imageSize, flipped: false) { _ in
            if showsGraph { drawGraph() }
            for (column, x, width) in placed {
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
    }

    /// Also what VoiceOver reads in every design.
    var columns: [Column] {
        var columns: [Column] = []
        if sections.contains(.network) {
            columns.append(Column(lines: networkLines, samples: ["99,9 Mbit/s", "99,9 Gbit/s", "999 kbit/s"], isLarge: layout == .combined))
        }
        if sections.contains(.disk) {
            columns.append(Column(lines: diskLines, samples: ["99,9 MB/s", "99,9 GB/s", "999 kB/s"]))
        }

        let pairs = [
            pair((.cpu, "CPU", percent(readings.cpu)), (.memory, "RAM", percent(readings.memory?.share)), samples: ["100 %"]),
            pair((.gpu, "GPU", percent(readings.gpu?.load)), (.videoMemory, "VRAM", videoMemory),
                 samples: sections.contains(.videoMemory) && videoMemoryUnit == .gigabytes ? ["100 %", "99,9 GB", "999 GB"] : ["100 %"]),
            pair((.cpuTemperature, "CPU", degrees(readings.temperatures.cpu)), (.gpuTemperature, "GPU", degrees(readings.temperatures.gpu)),
                 samples: temperatureSamples),
        ]
        columns += pairs.compactMap { $0 }

        if sections.contains(.power) {
            var lines = [Line(label: .symbol("bolt.fill"), text: watts(readings.power?.system), name: "Verbrauch", color: colors.secondary)]
            if let power = readings.power, power.isConnected {
                lines.append(Line(label: .symbol("powerplug.fill"), text: watts(power.input), name: "Netzteil liefert", color: colors.primary))
            }
            // Always small, so that plugging in the cable does not resize the text.
            columns.append(Column(lines: lines, samples: ["99,9 W", "– W"], labelSamples: [.symbol("powerplug.fill")]))
        }
        return columns
    }

    private typealias Value = (section: Section, label: String, text: String)

    /// Two values that belong together, or just one of them in a larger size. Nil if both are switched off.
    private func pair(_ upper: Value, _ lower: Value, samples: [String]) -> Column? {
        var lines: [Line] = []
        for (value, color) in [(upper, colors.secondary), (lower, colors.primary)] where sections.contains(value.section) {
            lines.append(Line(label: .text(value.label), text: value.text, name: value.section.title, color: color))
        }
        return lines.isEmpty ? nil : Column(lines: lines, samples: samples, isLarge: lines.count == 1)
    }

    /// Not every font has digits of equal width. Up to 199 °C or 299 °F, no text is wider than all of these.
    private var temperatureSamples: [String] {
        let first = temperatureUnit == .celsius ? "1" : "2"
        return (0...9).map { "\(first)\($0)\($0) \(temperatureUnit.symbol)" }
    }

    private var networkLines: [Line] {
        func line(_ arrow: String, _ name: String, _ value: (Rate) -> Double, _ color: NSColor) -> Line {
            Line(label: .text(arrow), text: readings.history.text(value, unit: .bits), name: name, color: color)
        }
        switch layout {
        case .separate:
            return [line("↑", "Upload", \.upload, colors.secondary), line("↓", "Download", \.download, colors.primary)]
        case .combined:
            return [line("↕", "Bandbreite", \.total, colors.primary)]
        }
    }

    private var diskLines: [Line] {
        // "L" is for "Lesen" and "S" for "Schreiben".
        let read = readings.diskHistory.text(\.download, unit: .bytes)
        let written = readings.diskHistory.text(\.upload, unit: .bytes)
        return [
            Line(label: .text("L"), text: read, name: "Festplatte liest", color: colors.secondary),
            Line(label: .text("S"), text: written, name: "Festplatte schreibt", color: colors.primary),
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

    func watts(_ value: Double?) -> String {
        value.map { WattFormatter.string($0) } ?? "– W"
    }

    // MARK: Graph, newest value on the right

    private var area: NSRect {
        NSRect(x: 0.5, y: 3, width: Self.graphWidth - 1, height: Self.height - 6)
    }

    private func drawGraph() {
        // The sum takes the place of the download. It has no second curve.
        let combined = layout == .combined
        let rates = readings.history.rates
        let first = rates.map { combined ? $0.total : $0.download }
        let second = combined ? [] : rates.map(\.upload)
        let peak = (first + second).reduce(Self.minimumScale, max)
        let downloads = first.map { CGFloat($0 / peak) }
        let uploads = second.map { CGFloat($0 / peak) }
        switch graph {
        case .off:
            return
        case .area:
            drawBaseline(y: area.minY)
            fill(downloads, from: area.minY, height: area.height, color: colors.primary.withAlphaComponent(0.5))
            stroke(uploads, color: colors.secondary)
        case .line:
            drawBaseline(y: area.minY)
            stroke(uploads, color: colors.secondary.withAlphaComponent(0.5))
            stroke(downloads, color: colors.primary)
        case .bars:
            drawBaseline(y: area.minY)
            drawBars(downloads: downloads, uploads: combined ? downloads.map { _ in 0 } : uploads)
        case .mirrored:
            // Upload grows upwards from the middle, download downwards. The sum grows both ways.
            if combined {
                fill(downloads, from: area.midY, height: area.height / 2, color: colors.primary)
            } else {
                fill(uploads, from: area.midY, height: area.height / 2, color: colors.secondary.withAlphaComponent(0.6))
            }
            fill(downloads, from: area.midY, height: -area.height / 2, color: colors.primary)
            drawBaseline(y: area.midY)
        }
    }

    private func drawBaseline(y: CGFloat) {
        colors.primary.withAlphaComponent(0.3).setFill()
        NSRect(x: area.minX, y: y - 0.25, width: area.width, height: 0.5).fill()
    }

    private func points(_ values: [CGFloat], from y: CGFloat, height: CGFloat) -> [NSPoint] {
        let step = area.width / CGFloat(RateHistory.capacity - 1)
        return values.enumerated().map { index, value in
            NSPoint(x: area.maxX - CGFloat(values.count - 1 - index) * step, y: y + height * value)
        }
    }

    private func fill(_ values: [CGFloat], from y: CGFloat, height: CGFloat, color: NSColor) {
        let points = points(values, from: y, height: height)
        guard let first = points.first, let last = points.last else { return }
        let path = NSBezierPath()
        path.move(to: NSPoint(x: first.x, y: y))
        points.forEach { path.line(to: $0) }
        path.line(to: NSPoint(x: last.x, y: y))
        path.close()
        color.setFill()
        path.fill()
    }

    private func stroke(_ values: [CGFloat], color: NSColor) {
        let points = points(values, from: area.minY, height: area.height)
        guard let first = points.first else { return }
        let path = NSBezierPath()
        path.lineWidth = 1
        path.lineJoinStyle = .round
        path.move(to: first)
        points.dropFirst().forEach { path.line(to: $0) }
        color.setStroke()
        path.stroke()
    }

    /// One bar per refresh for as many as fit, upload stacked on download.
    private func drawBars(downloads: [CGFloat], uploads: [CGFloat]) {
        let count = Int(area.width / Self.barPitch)
        let bars = Array(zip(downloads, uploads).suffix(count))
        // Stacked bars can be higher than the peak of either direction.
        let scale = max(1, bars.map { $0 + $1 }.max() ?? 1)
        for (index, bar) in bars.enumerated() {
            let x = area.maxX - CGFloat(bars.count - index) * Self.barPitch
            let downloadHeight = area.height * bar.0 / scale
            colors.primary.setFill()
            NSRect(x: x, y: area.minY, width: Self.barPitch - 0.5, height: downloadHeight).fill()
            colors.secondary.withAlphaComponent(0.6).setFill()
            NSRect(x: x, y: area.minY + downloadHeight, width: Self.barPitch - 0.5, height: area.height * bar.1 / scale).fill()
        }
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
