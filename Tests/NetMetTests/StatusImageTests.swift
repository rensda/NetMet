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

    private func image(_ sections: Set<Section> = [.network], design: Design = .text, icons: IconSet = .standard, connected: Bool = true, layout: Layout = .separate, graph: GraphStyle = .area,
                       colors: ColorScheme = .automatic, font: FontStyle = .system,
                       size: FontSize = .standard, weight: FontWeight = .standard, unit: TemperatureUnit = .celsius,
                       videoMemoryUnit: VideoMemoryUnit = .gigabytes) -> NSImage {
        StatusImage(readings: readings(connected: connected), sections: sections, design: design, icons: icons, layout: layout, graph: graph, colors: colors, font: font,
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

    func testTheWidthStaysInEnglish() {
        Language.shown = .english
        defer { Language.shown = .german }
        testWidthOfTheNewerSectionsDoesNotDependOnTheNumbers()
        testWidthDoesNotDependOnTheNumbersInAnySizeAndWeight()
    }

    func testLargerSizesAreWider() {
        let widths = FontSize.allCases.map { image(graph: .off, size: $0).size.width }
        XCTAssertEqual(widths, widths.sorted())
        XCTAssertEqual(Set(widths).count, widths.count)
    }

    /// Two lines have 11 points each. Solid ink in the outermost rows would mean that text is cut off.
    func testTheLargestTextIsNotCutOff() throws {
        // Without loads, because the glass design has a line for them at its lower edge.
        var readings = readings()
        readings.cpu = 0
        readings.gpu?.load = 0
        for design in Design.allCases {
            for font in FontStyle.allCases {
                for layout in Layout.allCases {
                    for sections: Set<Section> in [Set(Section.allCases), [.cpu, .network]] {
                        let look = StatusImage(readings: readings, sections: sections, design: design, layout: layout, font: font,
                                               size: .largest, weight: .bold)
                        try checkEdges(look.make(), "\(design) \(font) \(layout)")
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
        // In light mode the glass itself is almost opaque.
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            image.draw(in: NSRect(origin: .zero, size: image.size))
        }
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

    func testBandwidthUnitAppliesToTheNetworkOnly() {
        var readings = Readings()
        readings.history.append(Rate(download: 25_000_000, upload: 12_500_000))
        readings.diskHistory.append(Rate(download: 250_000, upload: 250_000))
        let disk = ["250 kB/s", "250 kB/s"]
        func shown(_ unit: BandwidthUnit) -> [[String]] {
            texts(StatusImage(readings: readings, sections: [.network, .disk], bandwidthUnit: unit))
        }
        XCTAssertEqual(shown(.automatic), [["100 Mbit/s", "200 Mbit/s"], disk])
        XCTAssertEqual(shown(.kilobits), [["100000 kbit/s", "200000 kbit/s"], disk])
        XCTAssertEqual(shown(.kilobytes), [["12500 kB/s", "25000 kB/s"], disk])
        let bytes = [12_500_000.0, 25_000_000].map { RateFormatter.string($0, peak: 0, unit: .bytes) }
        XCTAssertEqual(shown(.megabytes), [bytes, disk])
        XCTAssertEqual(shown(.automaticBytes), [bytes, disk])
    }

    /// The menu bar must not move while the traffic changes.
    func testWidthStaysTheSameInEveryBandwidthUnit() {
        let peaks: [BandwidthUnit: Double] = [.kilobits: 124e6, .kilobytes: 99e6, .megabits: 1.2e9, .megabytes: 9e9]
        for unit in BandwidthUnit.allCases {
            for design in Design.allCases {
                func width(_ bytes: Double) -> CGFloat {
                    var readings = Readings()
                    readings.history.append(Rate(download: bytes, upload: bytes / 7))
                    return StatusImage(readings: readings, sections: [.network], design: design, bandwidthUnit: unit).make().size.width
                }
                for bytes in [4_250, 1_540_000, 12_340_000, peaks[unit] ?? 1.2e9] {
                    XCTAssertEqual(width(bytes), width(0), "\(unit), \(design), \(bytes) bytes")
                }
            }
        }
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

    // MARK: Designs with icons

    private static let iconDesigns = Design.allCases.filter { $0 != .text }

    private func groups(_ readings: Readings, _ sections: Set<Section>, design: Design = .tiles, layout: Layout = .separate, graph: GraphStyle = .off,
                        unit: TemperatureUnit = .celsius) -> [DesignImage.Group] {
        DesignImage(look: StatusImage(readings: readings, sections: sections, design: design, layout: layout, graph: graph, temperatureUnit: unit)).groups
    }

    /// Rows in brackets, the elements of a column with a slash in between.
    private func text(_ element: DesignImage.Element) -> String {
        switch element {
        case .icon(let icon, _, _):
            return "\(icon)"
        case .value(let value):
            let icon = value.icon.map { "\($0) " } ?? ""
            return icon + value.number + " " + value.unit
        case .graph:
            return "graph"
        case .ring(let share, _, _, let content):
            let percent = share.map { "\(Int(($0 * 100).rounded()))" } ?? "–"
            switch content {
            case .icon(let icon, _): return "ring \(percent) \(icon)"
            case .number(let number, _): return "ring \(percent) \(number)"
            }
        case .meter(let share):
            return "meter \(DesignImage.litSegments(share))"
        case .row(let elements, _):
            return "[" + elements.map { text($0) }.joined(separator: ", ") + "]"
        case .column(let elements, _):
            return "(" + elements.map { text($0) }.joined(separator: " / ") + ")"
        }
    }

    private func texts(_ groups: [DesignImage.Group]) -> [String] {
        groups.map { text($0.content) }
    }

    private func values(_ element: DesignImage.Element) -> [DesignImage.Value] {
        switch element {
        case .value(let value): return [value]
        case .row(let elements, _): return elements.flatMap { values($0) }
        case .column(let elements, _): return elements.flatMap { values($0) }
        default: return []
        }
    }

    func testTheWidthOfDesignsDoesNotDependOnTheNumbers() {
        let everything = Set(Section.allCases)
        let choices: [Set<Section>] = Section.allCases.map { [$0] } + [everything, [.gpu, .videoMemory], [.cpu, .cpuTemperature]]
        let readings = readings()
        func check(_ look: StatusImage) {
            var idle = look
            idle.readings = Readings()
            XCTAssertEqual(idle.make().size, look.make().size, "\(look.design) \(look.sections) \(look.font) \(look.size) \(look.weight)")
        }
        for design in Self.iconDesigns {
            for font in [FontStyle.system, .futura, .typewriter] {
                for unit in TemperatureUnit.allCases {
                    for sections in choices {
                        check(StatusImage(readings: readings, sections: sections, design: design, font: font, temperatureUnit: unit,
                                          videoMemoryUnit: unit == .celsius ? .gigabytes : .percent))
                    }
                }
            }
            for font in FontStyle.allCases {
                for size in FontSize.allCases {
                    check(StatusImage(readings: readings, sections: everything, design: design, layout: .combined, graph: .area, font: font, size: size))
                }
            }
            for weight in FontWeight.allCases {
                check(StatusImage(readings: readings, sections: everything, design: design, size: .largest, weight: weight))
            }
        }
    }

    func testTilesGroupTheValuesByDevice() {
        let readings = readings(), gigabytes = GigabyteFormatter.string(3 << 30)
        let all = groups(readings, Set(Section.allCases))
        XCTAssertEqual(all.count, 6)
        XCTAssertEqual(Array(texts(all)[2...4]), ["[cpu, (12 % / 52 °)]", "[gpu, ([34 %, 48 °] / \(gigabytes))]", "(memory / 63 %)"])
        XCTAssertFalse(all.contains(where: \.isLarge))
        XCTAssertEqual(texts(groups(readings, [.gpu, .gpuTemperature])), ["[gpu, (34 % / 48 °)]"])
        XCTAssertEqual(texts(groups(readings, [.gpuTemperature, .videoMemory])), ["[gpu, ([48 °] / \(gigabytes))]"])
        XCTAssertEqual(texts(groups(readings, [.videoMemory])), ["[gpu, (\(gigabytes))]"])
        XCTAssertEqual(texts(groups(readings, [.cpuTemperature], unit: .fahrenheit)), ["[cpu, (126 °)]"])
        XCTAssertTrue(groups(readings, [.cpu]).allSatisfy(\.isLarge))
        XCTAssertEqual(texts(groups(Readings(), [.cpu, .cpuTemperature, .gpu, .videoMemory, .memory, .power])),
                       ["[cpu, (– % / – °)]", "[gpu, ([– %] / – GB)]", "(memory / – %)", "(bolt – W)"])
    }

    func testEveryDesignArrangesTheValuesItsOwnWay() {
        let sections: Set<Section> = [.cpu, .cpuTemperature, .gpu, .gpuTemperature, .videoMemory, .memory]
        let gigabytes = GigabyteFormatter.string(3 << 30)
        let used = String(gigabytes.prefix { $0 != " " })
        let plain = ["[cpu, (12 % / 52 °)]", "[gpu, ([34 %, 48 °] / \(gigabytes))]"]
        let expected: [Design: [String]] = [
            .tiles: plain + ["(memory / 63 %)"],
            .icons: plain + ["[memory, 63 %]"],
            .underline: plain + ["(memory / 63 %)"],
            .segments: ["[cpu, [meter 1], (12 % / 52 °)]", "[gpu, [meter 3, meter 1], ([34 %, 48 °] / \(gigabytes))]", "[meter 5, (memory / 63 %)]"],
            .iconRings: ["[ring 12 cpu, (12 % / 52 °)]", "[ring 34 gpu, ([34 %, 48 °] / \(gigabytes))]", "[ring 63 memory, 63 %]"],
            .iconsAbove: ["(cpu / [12 %, 52 °])", "([gpu, \(gigabytes)] / [34 %, 48 °])", "(memory / 63 %)"],
            .glass: plain + ["[memory, 63 %]"],
            .colorTiles: plain + ["[memory, 63 %]"],
            .rings: ["[ring 12 12, (cpu / 52 °)]", "[ring 34 34, ring 8 \(used), (gpu / 48 °)]", "[ring 63 63, memory]"],
        ]
        for design in Self.iconDesigns {
            XCTAssertEqual(texts(groups(readings(), sections, design: design)), expected[design], "\(design)")
        }
        XCTAssertEqual(texts(groups(readings(), [.cpu], design: .rings)), ["[ring 12 12, cpu]"])
        XCTAssertEqual(texts(groups(readings(), [.cpuTemperature], design: .iconRings)), ["[cpu, (52 °)]"])
        XCTAssertEqual(texts(groups(readings(), [.videoMemory], design: .iconsAbove)), ["(gpu / [\(gigabytes)])"])
    }

    func testArrowsUnitsAndCurves() {
        var readings = Readings()
        readings.history.append(Rate(download: 25_000, upload: 12_500))
        readings.history.append(Rate(download: 75_000, upload: 0))
        readings.diskHistory.append(Rate(download: 250_000, upload: 250_000))
        let separate = groups(readings, [.network, .disk])
        XCTAssertEqual(texts(separate), ["(up 0 kbit/s / down 600 kbit/s)", "[disk, (up 250 kB/s / down 250 kB/s)]"])
        XCTAssertEqual(separate.map(\.curve), [[0.5, 1], [0.5]])
        XCTAssertEqual(texts(groups(readings, [.network], layout: .combined)), ["(both 600 kbit/s)"])
        XCTAssertEqual(texts(groups(readings, [.network], design: .icons)), ["[net, (up 0 kbit/s / down 600 kbit/s)]"])
        XCTAssertEqual(texts(groups(readings, [.network], design: .glass, graph: .line)), ["[graph, (up 0 kbit / down 600 kbit)]"])
        XCTAssertEqual(texts(groups(readings, [.network, .disk], design: .iconsAbove, graph: .line)),
                       ["(graph / [up 0 k, down 600 k])", "(disk / [up 250 k, down 250 k])"])

        let loads = self.readings().loads
        XCTAssertEqual(groups(self.readings(), [.gpu, .videoMemory]).map(\.curve), [loads.gpu.values])
        XCTAssertEqual(groups(self.readings(), [.videoMemory]).map(\.curve), [loads.videoMemory.values])
        XCTAssertEqual(groups(self.readings(), [.cpuTemperature]).map(\.curve), [[]])
    }

    func testAnyLoadLightsASegment() {
        XCTAssertEqual([nil, 0, 0.01, 0.12, 0.5, 0.95, 1].map { DesignImage.litSegments($0) }, [0, 0, 1, 1, 4, 8, 8])
    }

    func testHotTemperaturesAreColoredInBothUnits() {
        for unit in TemperatureUnit.allCases {
            for (celsius, color) in [(79.4, DesignImage.textColor), (79.5, DesignImage.warmColor), (90, DesignImage.hotColor)] {
                let readings = Readings(temperatures: Temperatures(cpu: celsius, gpu: 20))
                let shown = groups(readings, [.cpuTemperature, .gpuTemperature], unit: unit).flatMap { values($0.content) }
                XCTAssertEqual(shown.map(\.color), [color, DesignImage.textColor])
            }
        }
    }

    func testIconsFollowTheColors() {
        for design in Self.iconDesigns {
            for colors in [ColorScheme.automatic, .blueOrange] {
                let image = DesignImage(look: StatusImage(readings: Readings(), design: design, colors: colors))
                let isAutomatic = colors == .automatic
                XCTAssertEqual(image.color(.cpu), isAutomatic ? DesignImage.Device.colors[.cpu] : NSColor.systemBlue)
                XCTAssertEqual(image.color(.gpu), isAutomatic ? DesignImage.Device.colors[.gpu] : NSColor.systemOrange)
                let expected: NSColor = switch design {
                case .tiles: DesignImage.textColor
                case .glass: image.color(.cpu)
                case .colorTiles: image.color(.gpu)
                default: isAutomatic ? DesignImage.textColor : image.color(.gpu)
                }
                XCTAssertEqual(image.iconColor(.gpu), expected, "\(design) \(colors)")
            }
        }
    }

    func testDesignsWithIconsAreNeverATemplate() {
        for design in Self.iconDesigns {
            XCTAssertFalse(image(design: design).isTemplate)
        }
    }

    func testIconsStayInsideTheirSquare() {
        let square = NSRect(x: 0, y: 0, width: 24, height: 24)
        for set in IconSet.allCases {
            for icon in Icon.allCases {
                let layers = icon.allLayers(in: square, set: set)
                XCTAssertFalse(layers.isEmpty, "\(set) \(icon)")
                for (ink, path) in layers {
                    var bounds = path.bounds
                    if case .line = ink { bounds = bounds.insetBy(dx: -path.lineWidth / 2, dy: -path.lineWidth / 2) }
                    XCTAssertTrue(square.insetBy(dx: -0.05, dy: -0.05).contains(bounds), "\(set) \(icon) \(bounds)")
                }
            }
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

    /// How much of the area digits cover, in points.
    private func ink(_ font: NSFont) throws -> CGFloat {
        let scale = 4, size = NSSize(width: 100, height: 24)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        font.draw("0123456789", at: NSPoint(x: 4, y: 6), color: .black)
        NSGraphicsContext.restoreGraphicsState()
        var sum: CGFloat = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide { sum += bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        }
        return sum / CGFloat(scale * scale)
    }

    /// Weights that macOS tells apart by name can still look the same in the menu bar.
    func testEveryWeightIsClearlyHeavierThanTheOneBefore() throws {
        for font in FontStyle.allCases {
            let weights = FontWeight.allCases.filter { font.has($0) }
            for size in [FontSize.small.twoLines, FontSize.standard.twoLines, FontSize.standard.oneLine] {
                let numbers = try weights.map { try ink(font.font(size: size, weight: $0)) }
                let units = try weights.map { try ink(font.unitFont(size: size, weight: $0)) }
                for index in weights.indices.dropFirst() {
                    XCTAssertGreaterThan(numbers[index] / numbers[index - 1], 1.15, "\(font) \(weights[index]) \(size)")
                    XCTAssertGreaterThanOrEqual(units[index], units[index - 1], "\(font) \(weights[index]) \(size)")
                }
                XCTAssertGreaterThan(try XCTUnwrap(units.last) / units[0], weights.count > 1 ? 1.4 : 0.99, "\(font) \(size)")
            }
        }
    }

    func testThickArrowsStayInsideTheirSquare() {
        let square = NSRect(x: 0, y: 0, width: 24, height: 24)
        for icon in Icon.allCases where icon.isArrow {
            for (_, path) in icon.allLayers(in: square, set: .standard, lineScale: FontWeight.bold.arrowScale) {
                XCTAssertTrue(square.contains(path.bounds.insetBy(dx: -path.lineWidth / 2, dy: -path.lineWidth / 2)), "\(icon)")
            }
        }
    }

    func testSymbolsExist() {
        for name in ["bolt.fill", "powerplug.fill"] {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }

    func testDrawsEveryDesignWithEveryIconSet() {
        for design in Self.iconDesigns {
            for icons in IconSet.allCases {
                let image = image(Set(Section.allCases), design: design, icons: icons, graph: .off)
                XCTAssertNotNil(image.tiffRepresentation, "\(design) \(icons)")
            }
        }
    }

    @MainActor
    func testEveryDesignHasAPreview() throws {
        for (font, size) in [(FontStyle.system, FontSize.standard), (.typewriter, .largest)] {
            // Hidden sections and missing values must not leave a preview empty.
            let previews = DesignPreview.images(look: StatusImage(readings: Readings(), sections: [.power], font: font, size: size))
            XCTAssertEqual(Set(previews.keys), Set(Design.allCases))
            XCTAssertEqual(Set(previews.values.map(\.size.height)), [StatusImage.height])
            // Wide enough to show something. The panel has 98 points of space and must not make it tiny.
            for (design, preview) in previews {
                XCTAssertGreaterThan(preview.size.width, 40, "\(design)")
                XCTAssertGreaterThan(98 / preview.size.width, size == .standard ? 0.75 : 0.5, "\(design)")
            }
            // Every design looks different.
            XCTAssertEqual(Set(try previews.values.map { try XCTUnwrap($0.tiffRepresentation) }).count, Design.allCases.count)
        }
    }

    func testEveryDesignFollowsTheOrder() {
        let order = SegmentOrder([.cpu, .memory, .network])
        let sections: Set<Section> = [.network, .disk, .cpu, .memory]
        for design in Design.allCases {
            var look = StatusImage(readings: readings(), sections: sections, design: design)
            let before = look.slots
            let segments = before.flatMap(\.segments)
            XCTAssertEqual(segments, [.network, .disk, .cpu, .memory], "\(design)")
            let width = look.make().size.width
            look.order = order
            XCTAssertEqual(look.slots.flatMap(\.segments), [.cpu, .memory, .network, .disk], "\(design)")
            XCTAssertEqual(look.slots.map(\.width).sorted(), before.map(\.width).sorted(), "\(design)")
            XCTAssertEqual(look.make().size.width, width, "\(design)")
            XCTAssertEqual(look.slots.last.map { $0.x + $0.width }, width, "\(design)")
            XCTAssertEqual(look.make().highlighting(look.slots[0]).isTemplate, look.make().isTemplate)
        }
    }

    func testTheGraphMovesWithTheBandwidth() throws {
        var look = StatusImage(readings: readings(), sections: [.network, .power], design: .text, graph: .area)
        let first = try XCTUnwrap(look.slots.first)
        look.order = SegmentOrder([.power, .network])
        let last = try XCTUnwrap(look.slots.last)
        XCTAssertEqual(last.segments, [.network])
        XCTAssertEqual(last.width, first.width)
        look.graph = .off
        XCTAssertLessThan(try XCTUnwrap(look.slots.last).width, last.width)
        XCTAssertEqual(look.columns.map(\.segments), [[.power], [.network]])
    }

    /// Draws every design on a light and a dark bar. Saves the picture if NETMET_LOOKS_FILE is set.
    @MainActor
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
        let added: Set<Section> = [.disk, .gpu, .videoMemory, .cpuTemperature, .gpuTemperature]
        for unit in TemperatureUnit.allCases {
            images.append(image(Set(Section.allCases), layout: .combined, colors: .blueOrange, unit: unit))
            images.append(image(added, graph: .off, unit: unit, videoMemoryUnit: unit == .celsius ? .gigabytes : .percent))
            images.append(image([.disk, .gpu, .cpuTemperature], graph: .off, colors: .greenPurple, unit: unit))
        }
        for unit in BandwidthUnit.allCases {
            for design in [Design.tiles, .iconsAbove, .text] {
                images.append(StatusImage(readings: readings(), sections: [.network, .disk], design: design, bandwidthUnit: unit).make())
            }
        }
        let everything = Set(Section.allCases)
        images += [image(everything, design: .tiles), image(everything, design: .tiles, connected: false, layout: .combined, unit: .fahrenheit, videoMemoryUnit: .percent)]
        images += [ColorScheme.blue, .blueOrange, .tealPink].map { image(everything, design: .tiles, colors: $0) }
        images += FontSize.allCases.map { image(everything, design: .tiles, size: $0) }
        images += FontStyle.allCases.map { image(everything, design: .tiles, font: $0, size: .large) }
        images += Section.allCases.filter { $0 != .fans }.map { image([$0], design: .tiles) }
        var fans = readings()
        fans.fans = [Fan(id: "F0", name: "Lüfter 1", rpm: 1180), Fan(id: "F1", name: "Lüfter 2", rpm: 0.4), Fan(id: "F2", name: "Lüfter 3", rpm: 2850)]
        fans.loads.fans["F0"] = (0..<60).map { 1180 + 300 * sin(Double($0) / 9) }
        for design in Design.allCases {
            for shown in [["F0"], [], ["F0", "F1", "F2"]] {
                images.append(StatusImage(readings: fans, sections: [.cpu, .fans], design: design, fans: FanSettings(shown: shown)).make())
            }
        }
        images.append(image([.network, .cpu, .memory, .power], design: .tiles))
        var hot = readings()
        hot.temperatures = Temperatures(cpu: 93, gpu: 84)
        hot.gpu?.load = 0.95
        for design in Self.iconDesigns {
            images.append(image(everything, design: design, graph: .mirrored))
            images.append(StatusImage(readings: hot, sections: everything, badge: true, design: design, icons: .solid, colors: .tealPink).make())
        }
        for design in [Design.tiles, .icons, .rings] {
            images += FontWeight.allCases.map { image(everything, design: design, weight: $0) }
        }
        images += [FontStyle.monospaced, .serif].flatMap { font in FontWeight.allCases.map { image(everything, font: font, weight: $0) } }
        images += IconSet.allCases.map { image(everything, design: .icons, icons: $0, size: .large) }
        let previews = DesignPreview.images(look: StatusImage(readings: Readings()))
        images += Design.allCases.compactMap { previews[$0] }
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
