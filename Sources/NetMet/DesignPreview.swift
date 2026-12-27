import AppKit
import NetMetCore

/// Small pictures of the designs for the panel, drawn like the display itself.
@MainActor
enum DesignPreview {
    /// One picture per design. Everything else about `look` stays as it is.
    static func images(look: StatusImage) -> [Design: NSImage] {
        Dictionary(uniqueKeysWithValues: Design.allCases.map { design in
            var preview = look
            preview.readings = readings
            preview.sections = [.cpu, .memory]
            preview.order = SegmentOrder()
            preview.badge = false
            preview.design = design
            let image = preview.make()
            let picture = image.isTemplate ? tinted(image) : image
            // Otherwise it could keep the colors of light mode after a change to dark mode.
            picture.cacheMode = .never
            return (design, picture)
        })
    }

    /// macOS only colors a template image if nothing else is in the picture.
    nonisolated static func tinted(_ image: NSImage) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            DesignImage.textColor.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    /// Made up, because real values can be zero, and then curves and rings would be empty.
    private static let readings: Readings = {
        var readings = Readings(cpu: 0.28, memory: MemoryUsage(used: 43, total: 100))
        for index in 0..<RateHistory.capacity {
            let x = Double(index)
            readings.loads.cpu.append(0.3 + 0.2 * sin(x / 5) + 0.08 * sin(x * 1.3))
            readings.loads.memory.append(0.43 + 0.04 * sin(x / 9))
        }
        return readings
    }()
}
