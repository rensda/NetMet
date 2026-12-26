import AppKit
import NetMetCore

/// Small pictures of the designs for the menu, in the size of the menu bar.
@MainActor
enum DesignPreview {
    /// One picture per design, all of them equally wide, so that the names next to them line up.
    /// Everything else about `look` stays as it is.
    static func images(look: StatusImage) -> [Design: NSImage] {
        let images = Design.allCases.map { design in
            var preview = look
            preview.readings = readings
            preview.sections = [.network, .cpu]
            preview.badge = false
            preview.design = design
            return (design, preview.make())
        }
        let width = images.map(\.1.size.width).max() ?? 0
        return Dictionary(uniqueKeysWithValues: images.map { ($0, widened($1, to: width)) })
    }

    private static func widened(_ image: NSImage, to width: CGFloat) -> NSImage {
        let result = NSImage(size: NSSize(width: width, height: image.size.height), flipped: false) { _ in
            image.draw(in: NSRect(origin: .zero, size: image.size))
            return true
        }
        // macOS colors template images to match the menu.
        result.isTemplate = image.isTemplate
        return result
    }

    /// Made up, because real values can be zero, and then curves and rings would be empty.
    private static let readings: Readings = {
        var readings = Readings(cpu: 0.62)
        for index in 0..<RateHistory.capacity {
            let x = Double(index)
            readings.history.append(Rate(download: 2_500_000 * (1.1 + sin(x / 6)), upload: 700_000 * (1.1 + cos(x / 9))))
            readings.loads.cpu.append(0.5 + 0.3 * sin(x / 5) + 0.08 * sin(x * 1.3))
        }
        return readings
    }()
}
