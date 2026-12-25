import AppKit
import NetMetCore
import XCTest
@testable import NetMet

final class StatusImageTests: XCTestCase {
    private func image(layout: Layout = .separate, graph: GraphStyle = .area, colors: ColorScheme = .automatic, font: FontStyle = .system) -> NSImage {
        var history = RateHistory()
        for second in 0..<60 {
            let wave = sin(Double(second) / 5) + 1
            history.append(Rate(download: 6_000_000 * wave + Double(second % 7) * 200_000, upload: 2_400_000 * (2 - wave)))
        }
        return StatusImage(history: history, layout: layout, graph: graph, colors: colors, font: font).make()
    }

    func testOnlyAutomaticColorsUseATemplate() {
        for colors in ColorScheme.allCases {
            XCTAssertEqual(image(colors: colors).isTemplate, colors == .automatic)
        }
    }

    func testWidthDoesNotDependOnTheNumbers() {
        for font in FontStyle.allCases {
            for layout in Layout.allCases {
                XCTAssertEqual(StatusImage(history: RateHistory(), layout: layout, font: font).make().size,
                               image(layout: layout, graph: .off, font: font).size)
            }
        }
    }

    func testCombinedShowsTheSum() {
        var history = RateHistory()
        history.append(Rate(download: 25_000, upload: 12_500))
        XCTAssertEqual(StatusImage(history: history).lines.map(\.text), ["100 kbit/s", "200 kbit/s"])
        XCTAssertEqual(StatusImage(history: history, layout: .combined).lines.map(\.text), ["300 kbit/s"])
    }

    /// Draws every design on a light and a dark bar. Saves the picture if NETMET_LOOKS_FILE is set.
    func testDrawsEveryLook() throws {
        let images = GraphStyle.allCases.map { image(graph: $0) }
            + ColorScheme.allCases.dropFirst().map { image(graph: .mirrored, colors: $0) }
            + FontStyle.allCases.map { image(graph: .off, font: $0) }
            + GraphStyle.allCases.map { image(layout: .combined, graph: $0) }
        let row: CGFloat = 26
        let size = NSSize(width: 320, height: row * CGFloat(images.count))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 3, pixelsHigh: Int(size.height) * 3, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        defer { NSGraphicsContext.current = nil }
        for (column, name) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                let bar = NSRect(x: CGFloat(column) * 160, y: 0, width: 160, height: size.height)
                (column == 0 ? NSColor(white: 0.9, alpha: 1) : NSColor(white: 0.15, alpha: 1)).setFill()
                bar.fill()
                for (index, image) in images.enumerated() {
                    let target = NSRect(origin: NSPoint(x: bar.minX + 8, y: size.height - CGFloat(index + 1) * row + 2), size: image.size)
                    XCTAssertLessThan(image.size.width, 152)
                    if image.isTemplate, column == 1 {
                        // Template images are black here; macOS would show them in white.
                        let white = NSImage(size: image.size, flipped: false) { rect in
                            image.draw(in: rect)
                            NSColor.white.setFill()
                            rect.fill(using: .sourceAtop)
                            return true
                        }
                        white.draw(in: target)
                    } else {
                        image.draw(in: target)
                    }
                }
            }
        }
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        if let path = ProcessInfo.processInfo.environment["NETMET_LOOKS_FILE"] {
            try png.write(to: URL(fileURLWithPath: path))
        }
    }
}
