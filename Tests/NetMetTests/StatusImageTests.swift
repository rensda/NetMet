import AppKit
import NetMetCore
import XCTest
@testable import NetMet

final class StatusImageTests: XCTestCase {
    private func readings(connected: Bool = true) -> Readings {
        var history = RateHistory()
        for second in 0..<60 {
            let wave = sin(Double(second) / 5) + 1
            history.append(Rate(download: 6_000_000 * wave + Double(second % 7) * 200_000, upload: 2_400_000 * (2 - wave)))
        }
        var diskHistory = RateHistory()
        diskHistory.append(Rate(download: 12_300_000, upload: 450_000))
        return Readings(history: history, diskHistory: diskHistory, cpu: 0.12, memory: MemoryUsage(used: 63, total: 100),
                        gpu: GPUReading(load: 0.34, memory: MemoryUsage(used: 3 << 30, total: 36 << 30)), temperatures: Temperatures(cpu: 52.2, gpu: 48),
                        power: PowerReading(system: 8.4, input: connected ? 45.2 : 0, isConnected: connected))
    }

    private func image(_ sections: Set<Section> = [.network], connected: Bool = true, layout: Layout = .separate, graph: GraphStyle = .area,
                       colors: ColorScheme = .automatic, font: FontStyle = .system,
                       size: FontSize = .standard, weight: FontWeight = .standard, unit: TemperatureUnit = .celsius,
                       videoMemoryUnit: VideoMemoryUnit = .gigabytes) -> NSImage {
        StatusImage(readings: readings(connected: connected), sections: sections, layout: layout, graph: graph, colors: colors, font: font,
                    size: size, weight: weight, temperatureUnit: unit, videoMemoryUnit: videoMemoryUnit).make()
    }

    private func texts(_ image: StatusImage) -> [[String]] {
        image.columns.map { $0.lines.map(\.text) }
    }

    func testOnlyAutomaticColorsUseATemplate() {
        for colors in ColorScheme.allCases {
            XCTAssertEqual(image(colors: colors).isTemplate, colors == .automatic)
        }
    }

    func testWidthDoesNotDependOnTheNumbers() {
        for font in FontStyle.allCases {
            for layout in Layout.allCases {
                for sections: Set<Section> in [[.network], [.cpu, .memory], [.cpu], [.power]] {
                    XCTAssertEqual(StatusImage(readings: Readings(), sections: sections, layout: layout, font: font).make().size,
                                   image(sections, layout: layout, graph: .off, font: font).size)
                }
            }
        }
    }

    func testWidthOfTheNewerSectionsDoesNotDependOnTheNumbers() {
        for font in FontStyle.allCases {
            for unit in TemperatureUnit.allCases {
                for sections: Set<Section> in [[.disk], [.gpu], [.videoMemory], [.gpu, .videoMemory], [.cpuTemperature], [.cpuTemperature, .gpuTemperature]] {
                    XCTAssertEqual(StatusImage(readings: Readings(), sections: sections, font: font, temperatureUnit: unit).make().size,
                                   image(sections, graph: .off, font: font, unit: unit).size)
                }
            }
        }
    }

    func testWidthDoesNotDependOnTheNumbersInAnySizeAndWeight() {
        let everything = Set(Section.allCases)
        for size in FontSize.allCases {
            for weight in FontWeight.allCases {
                XCTAssertEqual(StatusImage(readings: Readings(), sections: everything, size: size, weight: weight).make().size,
                               image(everything, graph: .off, size: size, weight: weight).size)
            }
        }
    }

    func testLargerSizesAreWider() {
        let widths = FontSize.allCases.map { image(graph: .off, size: $0).size.width }
        XCTAssertEqual(widths, widths.sorted())
        XCTAssertEqual(Set(widths).count, widths.count)
    }

    /// Two lines have 11 points each. Solid ink in the outermost rows would mean that text is cut off.
    func testTheLargestTextIsNotCutOff() throws {
        for font in FontStyle.allCases {
            for layout in Layout.allCases {
                let image = image(Set(Section.allCases), layout: layout, graph: .off, font: font, size: .largest, weight: .bold)
                let scale = 4
                let bitmap = try XCTUnwrap(NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(image.size.width) * scale, pixelsHigh: Int(image.size.height) * scale, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = image.size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                image.draw(in: NSRect(origin: .zero, size: image.size))
                NSGraphicsContext.restoreGraphicsState()
                for y in [0, bitmap.pixelsHigh - 1] {
                    let ink = (0..<bitmap.pixelsWide).filter { (bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.75 }
                    XCTAssertTrue(ink.isEmpty, "\(font) \(layout): ink in row \(y) at \(ink.map { $0 / scale })")
                }
            }
        }
    }

    func testCombinedShowsTheSum() {
        var readings = Readings()
        readings.history.append(Rate(download: 25_000, upload: 12_500))
        XCTAssertEqual(texts(StatusImage(readings: readings, sections: [.network])), [["100 kbit/s", "200 kbit/s"]])
        XCTAssertEqual(texts(StatusImage(readings: readings, sections: [.network], layout: .combined)), [["300 kbit/s"]])
    }

    func testChargingLineOnlyAppearsWithTheCableConnected() {
        let locale = Locale.current
        let used = WattFormatter.string(8.4, locale: locale), input = WattFormatter.string(45.2, locale: locale)
        XCTAssertEqual(texts(StatusImage(readings: readings(), sections: [.power])), [[used, input]])
        XCTAssertEqual(texts(StatusImage(readings: readings(connected: false), sections: [.power])), [[used]])
        XCTAssertEqual(texts(StatusImage(readings: Readings(), sections: [.cpu, .memory, .power])), [["– %", "– %"], ["– W"]])
    }

    func testDiskShowsReadsAboveWrites() {
        let image = StatusImage(readings: readings(), sections: [.disk])
        let read = RateFormatter.string(12_300_000, peak: 0, unit: .bytes), written = RateFormatter.string(450_000, peak: 0, unit: .bytes)
        XCTAssertEqual(texts(image), [[read, written]])
        XCTAssertEqual(image.columns.first?.lines.map(\.label), [.text("L"), .text("S")])
        XCTAssertEqual(image.columns.first?.lines.map(\.name), ["Festplatte liest", "Festplatte schreibt"])
        XCTAssertEqual(texts(StatusImage(readings: Readings(), sections: [.disk])), [["0 kB/s", "0 kB/s"]])
    }

    func testTemperaturesFollowTheUnit() {
        let sections: Set<Section> = [.cpuTemperature, .gpuTemperature]
        XCTAssertEqual(texts(StatusImage(readings: readings(), sections: sections)), [["52 °C", "48 °C"]])
        XCTAssertEqual(texts(StatusImage(readings: readings(), sections: sections, temperatureUnit: .fahrenheit)), [["126 °F", "118 °F"]])
        XCTAssertEqual(texts(StatusImage(readings: Readings(), sections: sections, temperatureUnit: .fahrenheit)), [["– °F", "– °F"]])
        XCTAssertEqual(texts(StatusImage(readings: Readings(), sections: [.gpuTemperature])), [["– °C"]])
    }

    func testVideoMemoryFollowsTheUnit() {
        let sections: Set<Section> = [.gpu, .videoMemory]
        XCTAssertEqual(texts(StatusImage(readings: readings(), sections: sections)), [["34 %", GigabyteFormatter.string(3 << 30)]])
        XCTAssertEqual(texts(StatusImage(readings: readings(), sections: sections, videoMemoryUnit: .percent)), [["34 %", "8 %"]])
        XCTAssertEqual(texts(StatusImage(readings: Readings(), sections: sections)), [["– %", "– GB"]])
        XCTAssertEqual(texts(StatusImage(readings: Readings(), sections: sections, videoMemoryUnit: .percent)), [["– %", "– %"]])
        for font in FontStyle.allCases {
            for unit in VideoMemoryUnit.allCases {
                XCTAssertEqual(StatusImage(readings: Readings(), sections: sections, font: font, videoMemoryUnit: unit).make().size,
                               image(sections, graph: .off, font: font, videoMemoryUnit: unit).size)
            }
        }
    }

    func testColumnsKeepTheirOrderAndGrowIfTheyHaveOneLine() {
        let all = StatusImage(readings: readings(), sections: Set(Section.allCases)).columns
        XCTAssertEqual(all.map { $0.lines.map(\.name) }, [
            ["Upload", "Download"], ["Festplatte liest", "Festplatte schreibt"], ["CPU", "RAM"], ["GPU", "VRAM"],
            ["CPU-Temperatur", "GPU-Temperatur"], ["Verbrauch", "Netzteil liefert"],
        ])
        XCTAssertFalse(all.contains(where: \.isLarge))
        let single = StatusImage(readings: readings(), sections: [.memory, .videoMemory, .cpuTemperature]).columns
        XCTAssertEqual(single.map { $0.lines.map(\.text) }, [["63 %"], [GigabyteFormatter.string(3 << 30)], ["52 °C"]])
        XCTAssertTrue(single.allSatisfy(\.isLarge))
    }

    func testEveryNamedFontComesWithMacOS() {
        for font in FontStyle.allCases {
            for (weight, name) in font.fontNames ?? [:] {
                XCTAssertEqual(font.font(size: 9, weight: weight).fontName, name)
            }
        }
    }

    func testAMissingWeightFallsBackToTheStandard() {
        for font in FontStyle.allCases {
            XCTAssertTrue(font.has(.standard))
            for weight in FontWeight.allCases where !font.has(weight) {
                XCTAssertEqual(font.font(size: 9, weight: weight), font.font(size: 9))
            }
        }
    }

    func testSystemFontWeightsDiffer() {
        XCTAssertEqual(Set(FontWeight.allCases.map { FontStyle.system.font(size: 9, weight: $0).fontName }).count, FontWeight.allCases.count)
    }

    func testSymbolsExist() {
        for name in ["bolt.fill", "powerplug.fill"] {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }

    /// Draws every design on a light and a dark bar. Saves the picture if NETMET_LOOKS_FILE is set.
    func testDrawsEveryLook() throws {
        var images = GraphStyle.allCases.map { image(graph: $0) }
            + ColorScheme.allCases.dropFirst().map { image(graph: .mirrored, colors: $0) }
            + FontStyle.allCases.map { image(graph: .off, font: $0) }
            + GraphStyle.allCases.map { image(layout: .combined, graph: $0) }
            + [.automatic, .blueOrange, .tealPink].map { image(Set(Section.allCases), colors: $0) }
            + [image(Set(Section.allCases), connected: false), image([.cpu, .memory, .power], graph: .off), image([.cpu], graph: .off)]
            + FontSize.allCases.map { image(Set(Section.allCases), size: $0) }
            + FontSize.allCases.map { image([.cpu, .power], layout: .combined, size: $0) }
            + FontWeight.allCases.map { image(Set(Section.allCases), graph: .off, weight: $0) }
            + FontStyle.allCases.map { image(Set(Section.allCases), graph: .off, font: $0, size: .largest, weight: .bold) }
        let added: Set<Section> = [.disk, .gpu, .videoMemory, .cpuTemperature, .gpuTemperature]
        for unit in TemperatureUnit.allCases {
            images.append(image(Set(Section.allCases), layout: .combined, colors: .blueOrange, unit: unit))
            images.append(image(added, graph: .off, unit: unit, videoMemoryUnit: unit == .celsius ? .gigabytes : .percent))
            images.append(image([.disk, .gpu, .cpuTemperature], graph: .off, colors: .greenPurple, unit: unit))
        }
        let row: CGFloat = 26
        let barWidth: CGFloat = 640
        let size = NSSize(width: 2 * barWidth, height: row * CGFloat(images.count))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 3, pixelsHigh: Int(size.height) * 3, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        defer { NSGraphicsContext.current = nil }
        for (column, name) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                let bar = NSRect(x: CGFloat(column) * barWidth, y: 0, width: barWidth, height: size.height)
                (column == 0 ? NSColor(white: 0.9, alpha: 1) : NSColor(white: 0.15, alpha: 1)).setFill()
                bar.fill()
                for (index, image) in images.enumerated() {
                    let target = NSRect(origin: NSPoint(x: bar.minX + 8, y: size.height - CGFloat(index + 1) * row + 2), size: image.size)
                    XCTAssertLessThan(image.size.width, barWidth - 8)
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
