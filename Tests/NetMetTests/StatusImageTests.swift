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
        var readings = Readings(history: history, diskHistory: diskHistory, cpu: 0.12, memory: MemoryUsage(used: 63, total: 100),
                        gpu: GPUReading(load: 0.34, memory: MemoryUsage(used: 3 << 30, total: 36 << 30)), temperatures: Temperatures(cpu: 52.2, gpu: 48),
                        power: PowerReading(system: 8.4, input: connected ? 45.2 : 0, isConnected: connected))
        for second in 0..<40 {
            readings.loads.cpu.append(0.3 + 0.25 * sin(Double(second) / 3))
            readings.loads.gpu.append(second < 20 ? 0.05 : 0.95)
            readings.loads.memory.append(0.63)
            readings.loads.videoMemory.append(0.08)
        }
        return readings
    }

    private func image(_ sections: Set<Section> = [.network], design: Design = .text, connected: Bool = true, layout: Layout = .separate, graph: GraphStyle = .area,
                       colors: ColorScheme = .automatic, font: FontStyle = .system,
                       size: FontSize = .standard, weight: FontWeight = .standard, unit: TemperatureUnit = .celsius,
                       videoMemoryUnit: VideoMemoryUnit = .gigabytes) -> NSImage {
        StatusImage(readings: readings(connected: connected), sections: sections, design: design, layout: layout, graph: graph, colors: colors, font: font,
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
                    XCTAssertEqual(StatusImage(readings: Readings(), sections: sections, design: .text, layout: layout, font: font).make().size,
                                   image(sections, layout: layout, graph: .off, font: font).size)
                }
            }
        }
    }

    func testWidthOfTheNewerSectionsDoesNotDependOnTheNumbers() {
        for font in FontStyle.allCases {
            for unit in TemperatureUnit.allCases {
                for sections: Set<Section> in [[.disk], [.gpu], [.videoMemory], [.gpu, .videoMemory], [.cpuTemperature], [.cpuTemperature, .gpuTemperature]] {
                    XCTAssertEqual(StatusImage(readings: Readings(), sections: sections, design: .text, font: font, temperatureUnit: unit).make().size,
                                   image(sections, graph: .off, font: font, unit: unit).size)
                }
            }
        }
    }

    func testWidthDoesNotDependOnTheNumbersInAnySizeAndWeight() {
        let everything = Set(Section.allCases)
        for size in FontSize.allCases {
            for weight in FontWeight.allCases {
                XCTAssertEqual(StatusImage(readings: Readings(), sections: everything, design: .text, size: size, weight: weight).make().size,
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
        for design in Design.allCases {
            for font in FontStyle.allCases {
                for layout in Layout.allCases {
                    for sections: Set<Section> in [Set(Section.allCases), [.cpu, .network]] {
                        let image = image(sections, design: design, layout: layout, graph: .off, font: font, size: .largest, weight: .bold)
                        try checkEdges(image, "\(design) \(font) \(layout)")
                    }
                }
            }
        }
    }

    private func checkEdges(_ image: NSImage, _ name: String) throws {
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
            XCTAssertTrue(ink.isEmpty, "\(name): ink in row \(y) at \(ink.map { $0 / scale })")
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
                XCTAssertEqual(StatusImage(readings: Readings(), sections: sections, design: .text, font: font, videoMemoryUnit: unit).make().size,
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

    // MARK: Tiles

    private func tiles(_ readings: Readings, _ sections: Set<Section>, layout: Layout = .separate, unit: TemperatureUnit = .celsius) -> [TileImage.Tile] {
        TileImage(look: StatusImage(readings: readings, sections: sections, layout: layout, temperatureUnit: unit)).tiles
    }

    private func texts(_ tiles: [TileImage.Tile]) -> [[[String]]] {
        tiles.map { $0.rows.map { $0.map { "\($0.number) \($0.unit)" } } }
    }

    func testTheWidthOfTilesDoesNotDependOnTheNumbers() {
        let everything = Set(Section.allCases)
        let choices: [Set<Section>] = Section.allCases.map { [$0] } + [everything, [.gpu, .videoMemory], [.cpu, .cpuTemperature]]
        func check(_ look: StatusImage) {
            var idle = look
            idle.readings = Readings()
            XCTAssertEqual(idle.make().size, look.make().size, "\(look.sections) \(look.font) \(look.size) \(look.weight)")
        }
        for font in FontStyle.allCases {
            for sections in choices {
                for unit in TemperatureUnit.allCases {
                    check(StatusImage(readings: readings(), sections: sections, design: .tiles, font: font, temperatureUnit: unit,
                                      videoMemoryUnit: unit == .celsius ? .gigabytes : .percent))
                }
            }
            for size in FontSize.allCases {
                for weight in FontWeight.allCases {
                    check(StatusImage(readings: readings(), sections: everything, design: .tiles, layout: .combined, font: font, size: size, weight: weight))
                }
            }
        }
    }

    func testTilesGroupTheValuesByDevice() {
        let readings = readings(), gigabytes = GigabyteFormatter.string(3 << 30)
        let all = tiles(readings, Set(Section.allCases))
        XCTAssertEqual(all.map(\.icon), [nil, .disk, .cpu, .gpu, .memory, nil])
        XCTAssertEqual(Array(texts(all)[2...4]), [[["12 %"], ["52 °"]], [["34 %", "48 °"], [gigabytes]], [["63 %"]]])
        XCTAssertFalse(all.contains(where: \.isLarge))
        XCTAssertEqual(texts(tiles(readings, [.gpu, .gpuTemperature])), [[["34 %"], ["48 °"]]])
        XCTAssertEqual(texts(tiles(readings, [.gpuTemperature, .videoMemory])), [[["48 °"], [gigabytes]]])
        XCTAssertEqual(texts(tiles(readings, [.videoMemory])), [[[gigabytes]]])
        XCTAssertEqual(texts(tiles(readings, [.cpuTemperature], unit: .fahrenheit)), [[["126 °"]]])
        XCTAssertTrue(tiles(readings, [.cpu]).allSatisfy(\.isLarge))
        XCTAssertEqual(texts(tiles(Readings(), [.cpu, .cpuTemperature, .gpu, .videoMemory, .memory, .power])),
                       [[["– %"], ["– °"]], [["– %"], ["– GB"]], [["– %"]], [["– W"]]])
    }

    func testTileArrowsAndCurves() {
        var readings = Readings()
        readings.history.append(Rate(download: 25_000, upload: 12_500))
        readings.history.append(Rate(download: 75_000, upload: 0))
        readings.diskHistory.append(Rate(download: 250_000, upload: 250_000))
        let separate = tiles(readings, [.network, .disk])
        XCTAssertEqual(separate.map { $0.rows.map { $0.map(\.icon) } }, [[[.up], [.down]], [[.up], [.down]]])
        XCTAssertEqual(separate.map(\.curve), [[0.5, 1], [0.5]])
        XCTAssertEqual(separate.last?.rows.first?.first?.number, "250")
        let combined = tiles(readings, [.network], layout: .combined)
        XCTAssertEqual(combined.map { $0.rows.map { $0.map(\.icon) } }, [[[.both]]])
        XCTAssertEqual(texts(combined), [[["600 kbit/s"]]])

        let loads = self.readings().loads
        XCTAssertEqual(tiles(self.readings(), [.gpu, .videoMemory]).map(\.curve), [loads.gpu.values])
        XCTAssertEqual(tiles(self.readings(), [.videoMemory]).map(\.curve), [loads.videoMemory.values])
        XCTAssertEqual(tiles(self.readings(), [.cpuTemperature]).map(\.curve), [[]])
    }

    func testHotTemperaturesAreColoredInBothUnits() {
        for unit in TemperatureUnit.allCases {
            for (celsius, color) in [(79.4, TileImage.textColor), (79.5, TileImage.warmColor), (90, TileImage.hotColor)] {
                let readings = Readings(temperatures: Temperatures(cpu: celsius, gpu: 20))
                let cells = tiles(readings, [.cpuTemperature, .gpuTemperature], unit: unit).flatMap(\.rows).flatMap { $0 }
                XCTAssertEqual(cells.map(\.color), [color, TileImage.textColor])
            }
        }
    }

    func testTilesAreNeverATemplate() {
        for colors in ColorScheme.allCases {
            XCTAssertFalse(image(design: .tiles, colors: colors).isTemplate)
        }
    }

    func testIconsStayInsideTheirSquare() {
        let square = NSRect(x: 0, y: 0, width: 24, height: 24)
        for icon in Icon.allCases {
            let path = icon.path(in: square)
            XCTAssertGreaterThan(path.elementCount, 3)
            XCTAssertTrue(square.contains(path.bounds.insetBy(dx: -path.lineWidth / 2, dy: -path.lineWidth / 2)), "\(icon) \(path.bounds)")
        }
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
        let everything = Set(Section.allCases)
        images += [image(everything, design: .tiles), image(everything, design: .tiles, connected: false, layout: .combined, unit: .fahrenheit, videoMemoryUnit: .percent)]
        images += [ColorScheme.blue, .blueOrange, .tealPink].map { image(everything, design: .tiles, colors: $0) }
        images += FontSize.allCases.map { image(everything, design: .tiles, size: $0) }
        images += FontWeight.allCases.map { image(everything, design: .tiles, weight: $0) }
        images += FontStyle.allCases.map { image(everything, design: .tiles, font: $0, size: .large) }
        images += Section.allCases.map { image([$0], design: .tiles) }
        images.append(image([.network, .cpu, .memory, .power], design: .tiles))
        var hot = readings()
        hot.temperatures = Temperatures(cpu: 93, gpu: 84)
        images.append(StatusImage(readings: hot, sections: everything, badge: true, design: .tiles).make())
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
