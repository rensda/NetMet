import AppKit
import NetMetCore

/// The menu bar image: an optional graph, then upload above download.
enum StatusImage {
    private static let height: CGFloat = 22
    private static let textWidth: CGFloat = 66
    private static let graphWidth: CGFloat = 36
    private static let gap: CGFloat = 5
    /// Below this peak (100 kbit/s) the graph stops scaling up, so idle traffic stays flat.
    private static let minimumScale = 12_500.0
    private static let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
        .foregroundColor: NSColor.black,
    ]

    /// Pass `graph` as nil to show only the numbers. The badge is a dot at the right edge.
    static func make(upload: String, download: String, graph: [Rate]?, badge: Bool) -> NSImage {
        let textX = graph == nil ? 0 : graphWidth + gap
        let image = NSImage(size: NSSize(width: textX + textWidth + (badge ? 8 : 0), height: height), flipped: false) { _ in
            if let graph { draw(graph: graph) }
            draw(arrow: "↑", text: upload, x: textX, y: 11)
            draw(arrow: "↓", text: download, x: textX, y: 0)
            if badge {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: textX + textWidth + 3, y: height / 2 - 2.5, width: 5, height: 5)).fill()
            }
            return true
        }
        // macOS colors template images to match the menu bar.
        image.isTemplate = true
        return image
    }

    private static func draw(arrow: String, text: String, x: CGFloat, y: CGFloat) {
        (arrow as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
        let width = (text as NSString).size(withAttributes: attributes).width
        (text as NSString).draw(at: NSPoint(x: x + textWidth - width, y: y), withAttributes: attributes)
    }

    /// Download is the filled area, upload the line. The newest value is on the right.
    private static func draw(graph rates: [Rate]) {
        let area = NSRect(x: 0.5, y: 3, width: graphWidth - 1, height: height - 6)
        let peak = rates.reduce(minimumScale) { max($0, $1.download, $1.upload) }
        let step = area.width / CGFloat(RateHistory.capacity - 1)
        func points(_ value: (Rate) -> Double) -> [NSPoint] {
            rates.enumerated().map { index, rate in
                NSPoint(x: area.maxX - CGFloat(rates.count - 1 - index) * step,
                        y: area.minY + area.height * CGFloat(value(rate) / peak))
            }
        }

        NSColor.black.withAlphaComponent(0.3).setFill()
        NSRect(x: area.minX, y: area.minY - 0.5, width: area.width, height: 0.5).fill()

        let download = points(\.download)
        if let first = download.first, let last = download.last {
            let fill = NSBezierPath()
            fill.move(to: NSPoint(x: first.x, y: area.minY))
            download.forEach { fill.line(to: $0) }
            fill.line(to: NSPoint(x: last.x, y: area.minY))
            fill.close()
            NSColor.black.withAlphaComponent(0.5).setFill()
            fill.fill()
        }

        let upload = points(\.upload)
        if let first = upload.first {
            let line = NSBezierPath()
            line.lineWidth = 1
            line.lineJoinStyle = .round
            line.move(to: first)
            upload.dropFirst().forEach { line.line(to: $0) }
            NSColor.black.setStroke()
            line.stroke()
        }
    }
}
