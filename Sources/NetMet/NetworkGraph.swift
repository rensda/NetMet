import AppKit
import NetMetCore

/// The rates of the last refreshes, newest on the right.
struct NetworkGraph {
    let look: StatusImage
    let area: NSRect
    /// For downloads and for uploads.
    let primary, secondary: NSColor

    private static let barPitch: CGFloat = 2
    /// Below this peak (100 kbit/s) the graph stops scaling up, so idle traffic stays flat.
    static let minimumScale = 12_500.0

    func draw() {
        // The sum takes the place of the download. It has no second curve.
        let combined = look.layout == .combined
        let rates = look.readings.history.rates
        let first = rates.map { combined ? $0.total : $0.download }
        let second = combined ? [] : rates.map(\.upload)
        let peak = (first + second).reduce(Self.minimumScale, max)
        let downloads = first.map { CGFloat($0 / peak) }
        let uploads = second.map { CGFloat($0 / peak) }
        switch look.graph {
        case .off:
            return
        case .area:
            drawBaseline(y: area.minY)
            fill(downloads, from: area.minY, height: area.height, color: primary.withAlphaComponent(0.5))
            stroke(uploads, color: secondary)
        case .line:
            drawBaseline(y: area.minY)
            stroke(uploads, color: secondary.withAlphaComponent(0.5))
            stroke(downloads, color: primary)
        case .bars:
            drawBaseline(y: area.minY)
            drawBars(downloads: downloads, uploads: combined ? downloads.map { _ in 0 } : uploads)
        case .mirrored:
            // Upload grows upwards from the middle, download downwards. The sum grows both ways.
            if combined {
                fill(downloads, from: area.midY, height: area.height / 2, color: primary)
            } else {
                fill(uploads, from: area.midY, height: area.height / 2, color: secondary.withAlphaComponent(0.6))
            }
            fill(downloads, from: area.midY, height: -area.height / 2, color: primary)
            drawBaseline(y: area.midY)
        }
    }

    private func drawBaseline(y: CGFloat) {
        primary.withAlphaComponent(0.3).setFill()
        NSRect(x: area.minX, y: y - 0.25, width: area.width, height: 0.5).fill(using: .sourceOver)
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
            primary.setFill()
            NSRect(x: x, y: area.minY, width: Self.barPitch - 0.5, height: downloadHeight).fill(using: .sourceOver)
            secondary.withAlphaComponent(0.6).setFill()
            NSRect(x: x, y: area.minY + downloadHeight, width: Self.barPitch - 0.5, height: area.height * bar.1 / scale).fill(using: .sourceOver)
        }
    }
}
