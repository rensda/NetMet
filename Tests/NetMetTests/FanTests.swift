import AppKit
import NetMetCore
import XCTest
@testable import NetMet

final class FanSettingsTests: XCTestCase {
    private let suite = "NetMetTests-\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let fans = (0..<3).map { Fan(id: "F\($0)", name: "Lüfter \($0 + 1)", rpm: 1000) }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private var shown: [String] { FanSettings(defaults: defaults).visible(fans).map(\.id) }

    func testTheFirstTwoAreShownUntilSomeoneChooses() {
        XCTAssertEqual(shown, ["F0", "F1"])
        defaults.set(["F2", "F0"], forKey: "shownFans")
        XCTAssertEqual(shown, ["F0", "F2"])
        // From a Mac with more fans.
        defaults.set(["F7"], forKey: "shownFans")
        XCTAssertEqual(shown, ["F0", "F1"])
    }

    func testAFanBringsItsSectionAlongAndTakesItAway() {
        XCTAssertFalse(Section.visible(in: defaults).contains(.fans))
        FanSettings.toggle("F1", of: fans, in: defaults)
        XCTAssertTrue(Section.visible(in: defaults).contains(.fans))
        XCTAssertEqual(shown, ["F1"])
        FanSettings.toggle("F0", of: fans, in: defaults)
        XCTAssertEqual(shown, ["F0", "F1"])
        FanSettings.toggle("F1", of: fans, in: defaults)
        XCTAssertEqual(shown, ["F0"])
        FanSettings.toggle("F0", of: fans, in: defaults)
        XCTAssertFalse(Section.visible(in: defaults).contains(.fans))
    }

    func testTheLastValueOfTheDisplayStaysOn() {
        Section.toggle(.fans, in: defaults)
        for section in [Section.network, .cpu, .memory, .power] { Section.toggle(section, in: defaults) }
        XCTAssertEqual(Section.visible(in: defaults), [.fans])
        FanSettings.toggle("F0", of: fans, in: defaults)
        FanSettings.toggle("F1", of: fans, in: defaults)
        XCTAssertEqual(Section.visible(in: defaults), [.fans])
        XCTAssertEqual(shown, ["F1"])
        // The same settings on a Mac without fans.
        XCTAssertEqual(Section.visible(in: defaults, hasFans: false), [.network])

        var state = PanelState()
        state.readings.fans = fans
        state.settings.sections = [.fans]
        state.settings.fans = FanSettings(shown: ["F1"])
        XCTAssertEqual(state.fanSources.map(\.isOn), [false, true, false])
        XCTAssertEqual(state.fanSources.map(\.canToggle), [true, false, true])
        state.settings.sections = [.fans, .cpu]
        XCTAssertEqual(state.fanSources.map(\.canToggle), [true, true, true])
        state.settings.sections = [.cpu]
        XCTAssertEqual(state.fanSources.map(\.isOn), [false, false, false])
    }

    func testAHiddenFanIsGoneAndComesBackSwitchedOff() {
        func sections() -> Set<Section> { Section.visible(in: defaults) }
        FanSettings.toggle("F0", of: fans, in: defaults)
        FanSettings.toggle("F1", of: fans, in: defaults)
        FanSettings.toggleHidden("F0", of: fans, in: defaults)
        XCTAssertEqual(defaults.stringArray(forKey: "hiddenFans"), ["F0"])
        XCTAssertEqual(shown, ["F1"])
        FanSettings.toggleHidden("F0", of: fans, in: defaults)
        XCTAssertEqual(defaults.stringArray(forKey: "hiddenFans"), [])
        XCTAssertEqual(shown, ["F1"])
        // The last one takes its section along.
        FanSettings.toggleHidden("F1", of: fans, in: defaults)
        XCTAssertFalse(sections().contains(.fans))
        FanSettings.toggleHidden("F1", of: fans, in: defaults)
        XCTAssertFalse(sections().contains(.fans))
        for fan in fans { FanSettings.toggleHidden(fan.id, of: fans, in: defaults) }
        XCTAssertEqual(shown, [])
        XCTAssertEqual(FanSettings(defaults: defaults).available(fans), [])
    }

    func testAFanThatComesBackIsNotOneOfTheFirstTwo() {
        Section.toggle(.fans, in: defaults)
        FanSettings.toggleHidden("F2", of: fans, in: defaults)
        XCTAssertEqual(shown, ["F0", "F1"])
        defaults.removeObject(forKey: "shownFans")
        defaults.set(["F0"], forKey: "hiddenFans")
        XCTAssertEqual(shown, ["F1", "F2"])
        FanSettings.toggleHidden("F0", of: fans, in: defaults)
        XCTAssertEqual(shown, ["F1", "F2"])
    }

    func testTheLastValueOfTheDisplayCannotBeHidden() {
        FanSettings.toggle("F0", of: fans, in: defaults)
        for section in [Section.network, .cpu, .memory, .power] { Section.toggle(section, in: defaults) }
        XCTAssertEqual(Section.visible(in: defaults), [.fans])
        FanSettings.toggleHidden("F0", of: fans, in: defaults)
        XCTAssertEqual(FanSettings(defaults: defaults).hidden, [])
        XCTAssertEqual(shown, ["F0"])
    }

    func testNamesAreRemembered() {
        var settings = FanSettings(defaults: defaults)
        settings.rename(fans[0], to: "  Hinten ")
        settings.rename(fans[1], to: String(repeating: "x", count: 30))
        settings.save(in: defaults)
        settings = FanSettings(defaults: defaults)
        XCTAssertEqual(fans.map(settings.name), ["Hinten", String(repeating: "x", count: 24), "Lüfter 3"])
        settings.rename(fans[0], to: " ")
        settings.rename(fans[1], to: "Lüfter 2")
        XCTAssertEqual(settings.names, [:])
    }
}

final class CoolingTests: XCTestCase {
    func testEveryFanHasItsOwnMean() {
        var history = PanelHistory(range: .sixty)
        let samples: [[Double?]] = [[], [1000, 500], [2000, nil], [nil, 1500]]
        for (index, fans) in samples.enumerated() { history.append(PanelSample(time: Double(index), fans: fans)) }
        let shown = history.shown(in: .fifteen)
        XCTAssertEqual(shown.samples.map(\.fans), [[1500, 500], [nil, 1500]])
        XCTAssertEqual(shown.extremes.fans, [1000...2000, 500...1500])
    }

    func testOnlyAMacWithFansHasTheTab() {
        var state = PanelState(locale: Locale(identifier: "de_DE"))
        XCTAssertFalse(state.devices.contains(.cooling))
        state.readings = Readings(temperatures: Temperatures(cpu: 62), fans: [Fan(id: "F0", name: "Lüfter", rpm: 2850)])
        state.settings.temperatureUnit = .celsius
        XCTAssertTrue(state.devices.contains(.cooling))
        XCTAssertEqual(state.summary(of: .cooling).map(\.text), ["2.850 U/min"])
        XCTAssertEqual(state.subtitle(of: .cooling), "Drehzahl")
        state.history.append(PanelSample(time: 1, cpuTemperature: 62, fans: [2850]))
        XCTAssertEqual(state.summary(of: .cooling).map(\.text), ["62°", "2.850"])
        state.readings.fans[0].rpm = 0.4
        XCTAssertEqual(state.summary(of: .cooling).map(\.text), ["62°", "steht"])
        state.readings.fans[0].rpm = nil
        XCTAssertEqual(state.summary(of: .cooling).map(\.text), ["62°", "kein Messwert"])
    }

    func testTheWarmestDriveIsNextToTheOthers() {
        var state = PanelState(locale: Locale(identifier: "de_DE"))
        state.readings.drives = [DriveHealth(id: "1", temperature: 40), DriveHealth(id: "2", temperature: 50)]
        state.history.append(PanelSample(time: 1, drives: [40, 50]))
        XCTAssertEqual(state.thermometers, [.disk])
        XCTAssertEqual(state.temperature(of: .disk, in: PanelSample(time: 1, drives: [60, 50, nil])), 60)
        XCTAssertNil(state.temperature(of: .disk, in: PanelSample(time: 1, drives: [nil])))
        // Drives alone are no reason for this tab.
        XCTAssertFalse(state.devices.contains(.cooling))
        XCTAssertEqual(state.subtitle(of: .cooling), "Temperatur und Drehzahl")
        var history = PanelHistory(range: .sixty)
        let samples: [[Double?]] = [[40], [42, 50], [nil, 52]]
        for (index, drives) in samples.enumerated() { history.append(PanelSample(time: Double(index), drives: drives)) }
        XCTAssertEqual(history.shown(in: .sixty).samples.map(\.drives), [[41, 50], [nil, 52]])
    }

    func testAHiddenFanKeepsItsHistory() {
        var state = PanelState(locale: Locale(identifier: "de_DE"))
        state.settings.sections = [.network]
        state.readings.fans = [Fan(id: "F0", name: "Lüfter 1", rpm: 1000), Fan(id: "F1", name: "Lüfter 2", rpm: 2000)]
        state.history.append(PanelSample(time: 1, fans: [1000, 2000]))
        state.settings.fans = FanSettings(hidden: ["F0"])
        XCTAssertEqual(state.summary(of: .cooling).map(\.text), ["2.000 U/min"])
        XCTAssertEqual(state.fanSources.map(\.id), ["F1"])
        XCTAssertEqual(PanelChart(.cooling, state).series.map(\.name), ["Lüfter 2", "Lüfter 1"])
        XCTAssertEqual(PanelChart(.cooling, state).series.map { $0.value(0).number }, ["2.000", "1.000"])
        state.showsHiddenFans = true
        XCTAssertEqual(state.fanSources.map(\.isHidden), [false, true])
        state.settings.fans.hidden = ["F0", "F1"]
        XCTAssertTrue(state.devices.contains(.cooling))
        XCTAssertEqual(state.summary(of: .cooling).map(\.number), ["–"])
    }

    func testTheScaleEndsAtTheNextFiveHundred() {
        XCTAssertEqual([0, 499, 500, 501, 2850].map(PanelAxis.speed), [500, 500, 500, 1000, 3000])
        var state = PanelState()
        state.readings.fans = [Fan(id: "F0", name: "Lüfter 1"), Fan(id: "F1", name: "Lüfter 2")]
        state.history.append(PanelSample(time: 1, fans: [1000, 0]))
        state.history.append(PanelSample(time: 2, fans: [1250, nil]))
        XCTAssertEqual(PanelChart(.cooling, state).series.map(\.shares), [[1000.0 / 1500, 1250.0 / 1500], [0, nil]])
    }

    func testEveryFanHasARow() {
        for size in [PanelScene.size, NSSize(width: 640, height: 400), NSSize(width: 1900, height: 1050)] {
            let layout = PanelLayout(size: size, sources: 0)
            for temperatures in 0...3 {
                for fans in 1...12 {
                    let places = PanelCooling(temperatures: temperatures, fans: fans, in: layout)
                    let name = "\(size) \(temperatures) \(fans)"
                    XCTAssertEqual([places.tiles.count, places.rows.count], [temperatures, fans])
                    let parts = places.tiles + [places.caption] + places.rows
                    for (index, part) in parts.enumerated() {
                        XCTAssertTrue(part.minX >= 20 && part.maxX <= 20 + layout.contentWidth && part.minY >= PanelScene.headHeight, name)
                        for other in parts[..<index] { XCTAssertFalse(part.insetBy(dx: 0.01, dy: 0.01).intersects(other), name) }
                    }
                    for row in places.rows {
                        XCTAssertEqual(row.width, layout.contentWidth)
                        XCTAssertTrue(PanelCooling.rowHeights.contains(row.height), name)
                    }
                    XCTAssertLessThanOrEqual(places.list.maxY, layout.bodyHeight - 32, name)
                    XCTAssertEqual(places.list.maxY + places.scrollLimit, places.rows.last?.maxY ?? 0, accuracy: 0.01, name)
                }
            }
        }
        XCTAssertEqual(PanelCooling(temperatures: 2, fans: 2).rows[0].height, 96)
        XCTAssertEqual(PanelCooling(temperatures: 2, fans: 7).scrollLimit, 0)
        XCTAssertGreaterThan(PanelCooling(temperatures: 2, fans: 10).scrollLimit, 0)
    }

    @MainActor
    func testSevenTabsGetSmallerTogether() {
        var state = PanelSceneTests.withFans(2)
        XCTAssertEqual(state.devices.count, 7)
        let scale = PanelScene.tabScale(state)
        XCTAssertLessThan(scale, 1)
        XCTAssertGreaterThan(scale, 0.7)
        state.size.width = 1000
        XCTAssertEqual(PanelScene.tabScale(state), 1)
        XCTAssertEqual(PanelScene.tabScale(PanelSceneTests.demo()), 1)
    }

    @MainActor
    func testTheMouseReadsEveryCurve() throws {
        var state = PanelSceneTests.withFans(2)
        func scene() -> PanelCanvas {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            return canvas
        }
        XCTAssertTrue(scene().runs.contains { $0.text == "jeweils ab 0" })
        XCTAssertEqual(scene().items.filter { $0.id.hasPrefix("cooling.") }.map(\.label), ["CPU", "GPU", "Lüfter 1", "Lüfter 2"])
        let frames = scene().items.filter { ["name.F0", "cooling.F0", "fan.F0"].contains($0.id) }.map(\.frame)
        XCTAssertEqual(frames.map(\.midY).map { ($0 - frames[0].midY).rounded() }, [0, 0, 0])
        // Of the curve, whose end is before the speed. The moment is the same in all charts.
        let speed = PanelCanvas.width("9.999", PanelFont.bold) + 3 + PanelCanvas.width("U/min", PanelFont.small)
        let row = try XCTUnwrap(scene().items.first { $0.id == "cooling.F1" }).frame
        state.mouse = NSPoint(x: (row.minX + row.maxX - speed - 14) / 2, y: row.midY)
        XCTAssertEqual(PanelScene.grid(state)?.contains(state.mouse ?? .zero), true)
        let sample = state.history.samples[30]
        XCTAssertTrue(scene().runs.contains { $0.text == "Werte vor 30 s" }, "\(scene().runs.map(\.text))")
        XCTAssertEqual(scene().items.filter { $0.id.hasPrefix("cooling.") }.map(\.value), [
            state.temperature(sample.cpuTemperature).text, state.temperature(sample.gpuTemperature).text, state.speed(sample.fans[0]).text, state.speed(sample.fans[1]).text,
        ])
    }
}

/// The fans in the menu bar.
final class FanImageTests: XCTestCase {
    private func look(_ speeds: [Double?], design: Design, font: FontStyle = .system) -> StatusImage {
        var readings = Readings()
        readings.fans = speeds.enumerated().map { Fan(id: "F\($0)", name: "Lüfter \($0 + 1)", rpm: $1) }
        readings.recordLoads()
        return StatusImage(readings: readings, sections: [.cpu, .fans], design: design, font: font, fans: FanSettings(shown: speeds.indices.map { "F\($0)" }))
    }

    private func flat(_ element: DesignImage.Element) -> [DesignImage.Element] {
        switch element {
        case .row(let elements, _), .column(let elements, _): elements.flatMap { flat($0) }
        default: [element]
        }
    }

    func testEveryDesignShowsEveryChosenFanOnce() throws {
        for design in Design.allCases {
            for count in 1...4 {
                let speeds = (0..<count).map { 700 + 1000 * Double($0) }
                let look = look(speeds, design: design)
                let expected = speeds.map { String(RPMFormatter.string($0).dropLast(6)) }
                XCTAssertEqual(look.slots.map(\.segments), [[.cpu], [.fans]], "\(design)")
                guard design != .text else {
                    let columns = look.columns.filter { $0.segments == [.fans] }
                    XCTAssertEqual(columns.flatMap(\.lines).map(\.text), speeds.map { RPMFormatter.string($0) })
                    XCTAssertEqual(columns.map(\.lines.count).max(), min(2, count))
                    continue
                }
                let group = try XCTUnwrap(DesignImage(look: look).groups.last)
                XCTAssertEqual(group.segment, .fans)
                XCTAssertLessThanOrEqual(group.content.lines, 2)
                var numbers: [String] = [], icons = 0
                for element in flat(group.content) {
                    if case .icon(.fan, _, _) = element { icons += 1 }
                    guard case .value(let value) = element else { continue }
                    numbers.append(value.number)
                    if value.icon == .fan { icons += 1 }
                    XCTAssertEqual(value.unit, design == .iconsAbove ? "" : "U/min")
                }
                XCTAssertEqual(numbers, expected, "\(design)")
                XCTAssertEqual(icons, design == .iconsAbove ? 1 : count, "\(design)")
                XCTAssertEqual(group.curve, [0.7], "\(design)")
            }
        }
    }

    func testTheWidthDoesNotDependOnTheSpeed() {
        for design in Design.allCases {
            for font in FontStyle.allCases {
                for count in [1, 2, 3] {
                    let widths = [nil, 0, 7, 820, 1111, 2850, 9999].map { look(Array(repeating: $0, count: count), design: design, font: font).make().size.width }
                    XCTAssertEqual(Set(widths).count, 1, "\(design) \(font) \(count): \(widths)")
                }
            }
        }
    }

    func testTheWidthStaysInEnglish() {
        Language.shown = .english
        defer { Language.shown = .german }
        testTheWidthDoesNotDependOnTheSpeed()
    }
}
