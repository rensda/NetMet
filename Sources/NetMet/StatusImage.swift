import AppKit
import NetMetCore

/// The menu bar image: an optional graph, then upload above download or their sum.
struct StatusImage {
    var history: RateHistory
    /// Shows a dot at the right edge.
    var badge = false
    var layout = Layout.standard
    var graph = GraphStyle.standard
    var colors = ColorScheme.standard
    var font = FontStyle.standard

    private static let height: CGFloat = 22
    private static let graphWidth: CGFloat = 36
    private static let gap: CGFloat = 5
    private static let barPitch: CGFloat = 2
    /// Below this peak (100 kbit/s) the graph stops scaling up, so idle traffic stays flat.
    private static let minimumScale = 12_500.0

    func make() -> NSImage {
        let font = font.font(size: layout == .combined ? 12 : 9)
        let lines = lines
        // Wide enough for the longest text, so that the width never changes.
        let textWidth = ["↓ 99,9 Mbit/s", "↓ 99,9 Gbit/s", "↓ 999 kbit/s"]
            .map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }.max()! + 3
        let textX = graph == .off ? 0 : Self.graphWidth + Self.gap
        let size = NSSize(width: textX + textWidth + (badge ? 8 : 0), height: Self.height)

        let image = NSImage(size: size, flipped: false) { _ in
            drawGraph()
            let lineHeight = Self.height / CGFloat(lines.count)
            for (index, line) in lines.enumerated() {
                let y = Self.height - CGFloat(index + 1) * lineHeight
                draw(line, font: font, in: NSRect(x: textX, y: y, width: textWidth, height: lineHeight))
            }
            if badge {
                colors.download.setFill()
                NSBezierPath(ovalIn: NSRect(x: textX + textWidth + 3, y: Self.height / 2 - 2.5, width: 5, height: 5)).fill()
            }
            return true
        }
        // macOS colors template images to match the menu bar.
        image.isTemplate = colors == .automatic
        return image
    }

    struct Line {
        var arrow: String
        var text: String
        var color: NSColor
    }

    /// From top to bottom.
    var lines: [Line] {
        func line(_ arrow: String, _ value: (Rate) -> Double, _ color: NSColor) -> Line {
            let text = RateFormatter.string(value(history.rates.last ?? .zero), peak: history.recentPeak(value))
            return Line(arrow: arrow, text: text, color: color)
        }
        switch layout {
        case .separate: return [line("↑", \.upload, colors.upload), line("↓", \.download, colors.download)]
        case .combined: return [line("↕", \.total, colors.download)]
        }
    }

    private func draw(_ line: Line, font: NSFont, in rect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: line.color]
        // Fonts differ in line height. Centering keeps all of them in place.
        let size = (line.text as NSString).size(withAttributes: attributes)
        let y = rect.midY - size.height / 2
        (line.arrow as NSString).draw(at: NSPoint(x: rect.minX, y: y), withAttributes: attributes)
        (line.text as NSString).draw(at: NSPoint(x: rect.maxX - size.width, y: y), withAttributes: attributes)
    }

    // MARK: Graph, newest value on the right

    private var area: NSRect {
        NSRect(x: 0.5, y: 3, width: Self.graphWidth - 1, height: Self.height - 6)
    }

    private func drawGraph() {
        // The sum takes the place of the download. It has no second curve.
        let combined = layout == .combined
        let first = history.rates.map { combined ? $0.total : $0.download }
        let second = combined ? [] : history.rates.map(\.upload)
        let peak = (first + second).reduce(Self.minimumScale, max)
        let downloads = first.map { CGFloat($0 / peak) }
        let uploads = second.map { CGFloat($0 / peak) }
        switch graph {
        case .off:
            return
        case .area:
            drawBaseline(y: area.minY)
            fill(downloads, from: area.minY, height: area.height, color: colors.download.withAlphaComponent(0.5))
            stroke(uploads, color: colors.upload)
        case .line:
            drawBaseline(y: area.minY)
            stroke(uploads, color: colors.upload.withAlphaComponent(0.5))
            stroke(downloads, color: colors.download)
        case .bars:
            drawBaseline(y: area.minY)
            drawBars(downloads: downloads, uploads: combined ? downloads.map { _ in 0 } : uploads)
        case .mirrored:
            // Upload grows upwards from the middle, download downwards. The sum grows both ways.
            fill(combined ? downloads : uploads, from: area.midY, height: area.height / 2, color: colors.upload.withAlphaComponent(combined ? 1 : 0.6))
            fill(downloads, from: area.midY, height: -area.height / 2, color: colors.download)
            drawBaseline(y: area.midY)
        }
    }

    private func drawBaseline(y: CGFloat) {
        colors.download.withAlphaComponent(0.3).setFill()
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

    /// One bar per second for as many seconds as fit, upload stacked on download.
    private func drawBars(downloads: [CGFloat], uploads: [CGFloat]) {
        let count = Int(area.width / Self.barPitch)
        let bars = Array(zip(downloads, uploads).suffix(count))
        // Stacked bars can be higher than the peak of either direction.
        let scale = max(1, bars.map { $0 + $1 }.max() ?? 1)
        for (index, bar) in bars.enumerated() {
            let x = area.maxX - CGFloat(bars.count - index) * Self.barPitch
            let downloadHeight = area.height * bar.0 / scale
            colors.download.setFill()
            NSRect(x: x, y: area.minY, width: Self.barPitch - 0.5, height: downloadHeight).fill()
            colors.upload.withAlphaComponent(0.6).setFill()
            NSRect(x: x, y: area.minY + downloadHeight, width: Self.barPitch - 0.5, height: area.height * bar.1 / scale).fill()
        }
    }
}
