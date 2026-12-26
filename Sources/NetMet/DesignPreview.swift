import AppKit
import NetMetCore

/// Small pictures of the designs for the menu, in the size of the menu bar.
@MainActor
enum DesignPreview {
    nonisolated static let padding = NSSize(width: 4, height: 1)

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
        return Dictionary(uniqueKeysWithValues: images.map { ($0, plate($1, width: width)) })
    }

    /// Places the picture on a plate, because the blue of a selected menu item would make it unreadable.
    private static func plate(_ image: NSImage, width: CGFloat) -> NSImage {
        let size = NSSize(width: width + 2 * padding.width, height: image.size.height + 2 * padding.height)
        return NSImage(size: size, flipped: false) { rect in
            NSColor.adapting(light: 0xE6E6E6, dark: 0x2B2B2B).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            (image.isTemplate ? tinted(image) : image).draw(in: NSRect(origin: NSPoint(x: padding.width, y: padding.height), size: image.size))
            return true
        }
    }

    /// macOS only colors a template image if nothing else is in the picture.
    private nonisolated static func tinted(_ image: NSImage) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            DesignImage.textColor.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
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
