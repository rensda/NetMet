import AppKit
import Carbon.HIToolbox
import NetMetCore
import XCTest
@testable import NetMet

/// Draws every page of the panel in light and dark mode. Saves the pictures if NETMET_PANEL_FOLDER is set.
@MainActor
final class PanelSceneTests: XCTestCase {
    /// Some cores have much more to do than others.
    private static func cores(_ count: Int, _ second: Int, load: Double) -> [Float] {
        (0..<count).map { core in
            let wave = 0.5 + 0.5 * sin(Double(second) / (3 + Double(core % 5)) + Double(core * core))
            return Float(min(1, max(0, load * (core % 4 == 0 ? 3 : 0.7) * wave + (core == 5 ? 0.6 * wave : 0.01))))
        }
    }

    /// The same made up values as in the drafts of the panel.
    static func demo() -> PanelState {
        func random(_ index: Int, _ seed: Int) -> Double {
            let value = sin(Double(index) * 12.9898 + Double(seed) * 78.233) * 43758.5
            return value - floor(value)
        }
        func curve(_ value: @escaping (Int) -> Double) -> (Int) -> Double {
            { second in
                let place = Double(second) * 47 / 60
                let index = min(47, Int(place)), next = min(47, index + 1)
                return value(index) + (value(next) - value(index)) * (place - Double(index))
            }
        }
        func bump(_ second: Int, _ start: Double, _ top: Double, _ end: Double) -> Double {
            let second = Double(second)
            if second <= start || second >= end { return 0 }
            return second < top ? sin((second - start) / (top - start) * .pi / 2) : cos((second - top) / (end - top) * .pi / 2)
        }
        let down = curve { 0.06 + (random($0, 1) > 0.62 ? random($0, 3) * 0.85 : random($0, 2) * 0.1) }
        let up = curve { 0.05 + (random($0, 7) > 0.75 ? random($0, 8) * 0.5 : random($0, 9) * 0.08) }
        let disk = curve { $0 > 40 ? 0.2 + 0.7 * random($0, 4) : 0.03 + 0.06 * random($0, 5) }
        let cpu = curve { 0.07 + 0.1 * random($0, 6) + ($0 > 15 && $0 < 20 ? 0.3 : 0) }
        let gpu = curve { 0.02 + 0.03 * random($0, 11) + ($0 > 28 && $0 < 33 ? 0.18 : 0) }
        let memory = curve { 0.41 + 0.03 * sin(Double($0) / 7) }
        let gigabyte = Double(1 << 30)

        var state = PanelState(locale: Locale(identifier: "de_DE"))
        for second in 0...60 {
            let isLast = second == 60
            state.history.append(PanelSample(
                time: Double(second),
                network: isLast ? Rate(download: 150_000, upload: 8_750) : Rate(download: down(second) * 250_000, upload: up(second) * 187_500),
                disk: isLast ? Rate(download: 0, upload: 800_000) : Rate(download: max(0, up(second) - 0.12) * 900_000, upload: disk(second) * 1_000_000),
                cpu: isLast ? 0.08 : cpu(second) - 0.03, cores: cores(12, second, load: isLast ? 0.08 : cpu(second) - 0.03), memory: isLast ? 0.43 : memory(second),
                gpu: isLast ? 0.01 : max(0.01, gpu(second) * 1.1 - 0.02), videoMemory: 0.16 + 0.05 * bump(second, 35, 38, 46),
                cpuTemperature: isLast ? 54 : 47 + 1.2 * sin(Double(second) / 7) + 6 * bump(second, 18, 24, 40), gpuTemperature: 45 + 6 * bump(second, 36, 42, 56),
                power: isLast ? 8.4 : 6 + 14 * cpu(second)))
        }
        state.readings = Readings(cpu: 0.08, memory: MemoryUsage(used: UInt64(7.7 * gigabyte), total: UInt64(18 * gigabyte)),
                                  gpu: GPUReading(load: 0.01, memory: MemoryUsage(used: UInt64(2.9 * gigabyte), total: UInt64(18 * gigabyte))),
                                  temperatures: Temperatures(cpu: 54, gpu: 45), power: PowerReading(system: 8.4, input: 45.2, battery: 36.8, adapterRating: 96, isConnected: true,
                                                                                                     condition: BatteryReading(wear: BatteryWear(capacity: 0.92, cycles: 212), time: .untilFull(74))))
        for second in 0..<60 {
            state.readings.history.append(state.history.samples[second + 1].network ?? .zero)
            state.readings.diskHistory.append(state.history.samples[second + 1].disk ?? .zero)
            state.readings.loads.cpu.append(state.history.samples[second + 1].cpu)
            state.readings.loads.gpu.append(state.history.samples[second + 1].gpu)
            state.readings.loads.memory.append(state.history.samples[second + 1].memory)
        }
        state.settings.design = .tiles
        state.settings.icons = .ssd
        state.settings.layout = .separate
        state.settings.graph = .off
        state.settings.colors = .automatic
        state.settings.font = .system
        state.settings.size = .standard
        state.settings.weight = .standard
        state.settings.bandwidthUnit = .automatic
        state.settings.temperatureUnit = .celsius
        state.settings.videoMemoryUnit = .gigabytes
        state.settings.refreshRate = .one
        state.settings.timeRange = .one
        state.settings.cpuView = .total
        state.settings.networkView = .bandwidth
        state.settings.diskView = .traffic
        state.settings.language = .automatic
        state.settings.sections = Set(Section.allCases).subtracting([.power, .fans])
        state.settings.fans = FanSettings()
        state.overlaySections = state.settings.sections
        state.adapters = [PanelSource(id: "en0", name: "WLAN", detail: "en0"), PanelSource(id: "en5", name: "Thunderbolt Ethernet", detail: "en5")]
        state.disks = [PanelSource(id: "1", name: "APPLE SSD AP0512Z", detail: "Macintosh HD"), PanelSource(id: "2", name: "Samsung PSSD T7", detail: "Backup")]
        state.chip = "Apple M3 Pro"
        state.version = "1.5.0"
        state.isOverlayOn = true
        state.startsAtLogin = true
        state.canUpdate = true
        return state
    }

    /// The same on a Mac with fans. They follow the CPU, each a little faster than the one before.
    static func withFans(_ count: Int, _ given: PanelState? = nil) -> PanelState {
        var state = given ?? demo()
        let samples = state.history.samples
        state.history = PanelHistory()
        for var sample in samples {
            let base = 1180 + 9 * ((sample.cpuTemperature ?? 47) - 47) * 10
            sample.fans = (0..<count).map { fan in fan == 1 && sample.time < 20 ? 0 : base + 420 * Double(fan) }
            state.history.append(sample)
        }
        state.readings.fans = (0..<count).map { Fan(id: "F\($0)", name: count == 1 ? Fan.single : tr("Lüfter {}", $0 + 1), rpm: state.history.samples.last?.fans[$0]) }
        state.device = .cooling
        state.settings.fans.shown = ["F0", "F1"]
        state.settings.sections.insert(.fans)
        state.overlaySections.insert(.fans)
        return state
    }

    /// The same with what the adapters report. Wi-Fi loses some packets every now and then.
    static func withLinks(_ given: PanelState? = nil) -> PanelState {
        var state = given ?? demo()
        let samples = state.history.samples
        state.history = PanelHistory()
        for var sample in samples {
            let second = Int(sample.time)
            let wireless = LinkChange(packets: 400, lost: second % 17 == 5 ? 6 : 0, errors: second == 30 ? 4 : 0)
            let signal = -58 + 5 * sin(sample.time / 9)
            sample.links = [LinkSample(id: "en0", change: wireless, isWireless: true, signal: signal, noise: -92), LinkSample(id: "en5", change: LinkChange(packets: 900))]
            state.history.append(sample)
        }
        state.linkCounters = ["en0": LinkCounters(receivedPackets: 8_123_456, sentPackets: 2_345_678, receivedLost: 1_234, sentLost: 3, receivedErrors: 4, sentErrors: 0),
                              "en5": LinkCounters(receivedPackets: 900_000, sentPackets: 500_000)]
        state.linkSpeeds = ["en0": LinkSpeed(upload: 866e6), "en5": LinkSpeed(both: 2.5e9)]
        state.settings.networkView = .quality
        return state
    }

    /// The same with drives that tell about their condition, and with one behind USB that does not.
    static func withHealth(_ given: PanelState? = nil) -> PanelState {
        var state = given ?? demo()
        let samples = state.history.samples
        state.history = PanelHistory()
        for var sample in samples {
            sample.drives = [39 + 3 * sin(sample.time / 9), 52 + 8 * sin(sample.time / 14), nil]
            state.history.append(sample)
        }
        let latest = state.history.samples.last?.drives ?? []
        state.disks = [PanelSource(id: "1", name: "APPLE SSD AP0512Z", detail: "Macintosh HD"), PanelSource(id: "2", name: "Samsung SSD 990", detail: "Fotos"),
                       PanelSource(id: "3", name: "Samsung PSSD T7", detail: "Backup", isOn: false)]
        state.readings.drives = [DriveHealth(id: "1", temperature: latest.first ?? nil, wear: 0.04, written: 56_579_395_584_000),
                                 DriveHealth(id: "2", temperature: latest.dropFirst().first ?? nil, wear: 1.07, written: 812_400_000_000, warning: "Reserve fast verbraucht"),
                                 DriveHealth(id: "3")]
        state.device = .disk
        state.settings.diskView = .health
        return state
    }

    static func look(_ state: PanelState) -> StatusImage {
        let settings = state.settings
        return StatusImage(readings: state.readings, sections: settings.sections, order: state.order, design: settings.design, icons: settings.icons, layout: settings.layout,
                           graph: settings.graph, colors: settings.colors, font: settings.font, size: settings.size, weight: settings.weight, fans: settings.fans)
    }

    private static var longestKeys: String { tr("{} (nicht verfügbar)", "⌃⌥⇧⌘" + tr("Leertaste")) }

    /// Everything that looks different, by the name of its picture.
    static func states() -> [(name: String, state: PanelState)] {
        var states: [(String, PanelState)] = []
        func add(_ name: String, _ change: (inout PanelState) -> Void) {
            var state = demo()
            change(&state)
            if state.page == .look { state.previews = DesignPreview.images(look: look(state)) }
            if state.page == .overlay {
                var overlay = look(state)
                overlay.sections = state.overlaySections
                let image = overlay.make()
                state.display = image.isTemplate ? DesignPreview.tinted(image) : image
            }
            states.append((name, state))
        }
        for device in PanelDevice.allCases where device != .cooling { add(device.rawValue) { $0.device = device } }
        add("cooling") { $0 = withFans(2, $0) }
        add("cooling-one-fan") { $0 = withFans(1, $0) }
        add("cooling-readout") {
            $0 = withFans(2, $0)
            $0.mouse = NSPoint(x: 300, y: 300)
        }
        add("cooling-rename") {
            $0 = withFans(2, $0)
            $0.settings.fans.names["F0"] = "Hinten links"
            $0.renaming = PanelState.Renaming(id: "F0", text: "Hinten rechts unten im Mac", isOld: false)
        }
        add("cooling-seven-fans") {
            $0 = withFans(7, $0)
            $0.settings.fans.names = ["F0": "CPU", "F3": "Gehäuse hinten"]
            $0.hovered = PanelScene.id(nameOf: "F3")
        }
        add("cooling-hidden-shown") {
            $0 = withFans(7, $0)
            $0.settings.fans.hidden = ["F1", "F4"]
            $0.settings.fans.names["F4"] = "Unbekannt"
            $0.showsHiddenFans = true
            $0.hovered = PanelScene.id(eyeOf: "F2")
        }
        add("cooling-hidden") {
            $0 = withFans(7, $0)
            $0.settings.fans.hidden = ["F1", "F4"]
        }
        add("cooling-all-hidden") {
            $0 = withFans(2, $0)
            $0.settings.fans.hidden = ["F0", "F1"]
            $0.settings.sections.remove(.fans)
        }
        // The longest name, more fans than the page shows, no temperatures, and the last value of the display.
        add("cooling-crowded") { state in
            var bare = state
            bare.history = PanelHistory()
            for var sample in state.history.samples {
                sample.cpuTemperature = nil
                sample.gpuTemperature = nil
                bare.history.append(sample)
            }
            state = withFans(12, bare)
            state.settings.fans = FanSettings(names: ["F1": "Belkin mit 24 WWWWWWWWWW"], shown: ["F2"])
            state.settings.sections = [.fans]
            state.readings.fans[1].rpm = 0
            state.readings.fans[2].rpm = nil
            state.sourceScroll = 20
        }
        add("cooling-60-minutes") { state in
            state = withFans(7, state)
            var history = PanelHistory(range: .sixty)
            for second in 0...3600 {
                history.append(PanelSample(time: Double(second), cpu: 0.1, power: 9, fans: (0..<7).map { 1200 + 300 * Double($0) + 400 * sin(Double(second) / 300) }))
            }
            state.history = history.shown(in: .sixty)
            state.settings.timeRange = .sixty
            state.settings.fans.names["F0"] = "Belkin mit 24 WWWWWWWWWW"
            state.mouse = NSPoint(x: 330, y: 300)
        }
        add("cooling-seven-tabs") { state in
            state = withFans(2, state)
            state.device = .disk
            state.settings.temperatureUnit = .fahrenheit
            state.settings.bandwidthUnit = .kilobits
            state.readings.cpu = 1
            state.readings.temperatures.cpu = 104
            state.history.append(PanelSample(time: 61, network: Rate(download: 312_500_000, upload: 1), disk: Rate(download: 120_000_000, upload: 0), power: 99, fans: [4000, 0]))
        }
        add("system-fans") {
            $0 = withFans(2, $0)
            $0.page = .system
        }
        for page in PanelPage.allCases { add(page.rawValue) { $0.page = page } }
        add("gpu-readout") {
            $0.device = .gpu
            $0.mouse = NSPoint(x: 398, y: 300)
        }
        add("network-readout") { $0.mouse = NSPoint(x: 560, y: 300) }
        add("network-list") {
            $0.list = .bandwidthUnit
            $0.hovered = PanelScene.id(entry: 3)
        }
        add("network-rate-list") { $0.list = .refreshRate }
        for range in TimeRange.allCases where range != .one {
            add("cpu-\(range.rawValue)-minutes") { state in
                state.device = .cpu
                state.settings.timeRange = range
                // The long ranges get a sample per minute, with two hours without NetMet.
                let step = range.isLong ? 60 : 1
                var history = PanelHistory(range: range.isLong ? .week : .sixty)
                for index in 0...(range.isLong ? 10_200 : 3700) where !range.isLong || !(9500..<9620).contains(index) {
                    let second = index * step
                    let place = Double(second)
                    let load = 0.12 + 0.05 * sin(place / Double(40 * step)) + (index % 700 > 560 ? 0.45 : 0) + 0.06 * sin(place * 1.7)
                    history.append(PanelSample(time: place, interval: Double(step), network: Rate(download: load * 250_000, upload: load * 90_000), disk: Rate(download: 0, upload: load * 1_000_000),
                                               cpu: load, memory: 0.43, gpu: load / 3, videoMemory: 0.16, cpuTemperature: 45 + 30 * load, gpuTemperature: 45, power: 6 + 14 * load))
                }
                state.history = history.shown(in: range)
                if range == .fifteen { state.list = .timeRange }
                if range == .sixty || range == .week { state.mouse = NSPoint(x: 300, y: 300) }
            }
        }
        add("cpu-cores") {
            $0.device = .cpu
            $0.settings.cpuView = .cores
        }
        // In the third chart of the second row.
        add("cpu-cores-readout") {
            $0.device = .cpu
            $0.settings.cpuView = .cores
            $0.mouse = NSPoint(x: 400, y: 300)
        }
        for count in [8, 14, 32, 64, 128] {
            add("cpu-cores-\(count)") { state in
                state.device = .cpu
                state.settings.cpuView = .cores
                state.history = PanelHistory()
                for second in 0...60 { state.history.append(PanelSample(time: Double(second), cpu: 0.2, cores: cores(count, second, load: count == 32 ? 2 : 0.3))) }
                if count == 128 { state.mouse = NSPoint(x: 300, y: 300) }
            }
        }
        add("cpu-cores-missing") { state in
            state.device = .cpu
            state.settings.cpuView = .cores
            state.history = PanelHistory()
            state.history.append(PanelSample(time: 0))
        }
        add("network-quality") { $0 = withLinks($0) }
        // In the curve of the signal.
        add("network-quality-readout") {
            $0 = withLinks($0)
            $0.mouse = NSPoint(x: 540, y: 380)
        }
        // More adapters than the panel has space for, one with a very long name and another one that reports nothing.
        add("network-quality-crowded") { state in
            state = withLinks(state)
            state.adapters += [PanelSource(id: "en12", name: "Belkin USB-C 2.5 Gigabit Ethernet Adapter mit einem Namen, der in keine Zeile passt und deshalb gekürzt wird", detail: "en12"),
                               PanelSource(id: "en13", name: "iPhone USB", detail: "en13"), PanelSource(id: "en14", name: "Dock", detail: "en14"),
                               PanelSource(id: "en15", name: "USB-LAN", detail: "en15")]
            state.linkSpeeds["en12"] = LinkSpeed(download: 1.2e9, upload: 866.7e6)
        }
        add("network-quality-60-minutes") { state in
            state = withLinks(state)
            var history = PanelHistory(range: .sixty)
            for second in 0...3700 {
                let change = LinkChange(packets: 500, lost: second % 900 < 60 ? 20 : 0, errors: second % 1300 == 7 ? 9 : 0)
                let signal = -62 + 12 * sin(Double(second) / 400)
                history.append(PanelSample(time: Double(second), links: [LinkSample(id: "en0", change: change, isWireless: true, signal: signal, noise: -90)]))
            }
            state.history = history.shown(in: .sixty)
            state.settings.timeRange = .sixty
            state.adapters.removeLast()
        }
        add("network-quality-unconnected") { state in
            state = withLinks(state)
            for index in state.adapters.indices { state.adapters[index].isConnected = false }
        }
        add("disk-traffic") {
            $0 = withHealth($0)
            $0.settings.diskView = .traffic
        }
        add("disk-health") { $0 = withHealth($0) }
        add("disk-health-readout") {
            $0 = withHealth($0)
            $0.settings.temperatureUnit = .fahrenheit
            $0.mouse = NSPoint(x: 330, y: 250)
        }
        // More drives than rows, the longest name, and a very busy one.
        for count in [1, 7, 14] {
            add("disk-health-\(count)") { state in
                state = withHealth(state)
                state.disks = (1...count).map { PanelSource(id: "\($0)", name: $0 == 1 ? "Belkin USB-C 2.5 Gigabit Festplatte" : "Samsung SSD \($0)", detail: "Daten \($0)") }
                state.readings.drives[0].written = 1_250_000_000_000_000
                state.readings.drives[0].temperature = 104
            }
        }
        add("cooling-ssd") {
            $0 = withHealth(withFans(4, $0))
            $0.device = .cooling
            $0.mouse = NSPoint(x: 560, y: 170)
        }
        add("network-drag") {
            $0.order = $0.order(moving: .cpu, to: 0)
            $0.drag = PanelDrag(device: .cpu, left: 12)
        }
        add("network-sum") {
            $0.settings.layout = .combined
            $0.settings.sections = [.network]
        }
        // The longest texts: many adapters with long names, a unit that does not fit the traffic.
        add("network-crowded") { state in
            state.adapters += [PanelSource(id: "en12", name: "Belkin USB-C 2.5 Gigabit Ethernet Adapter", detail: "en12"), PanelSource(id: "en13", name: "iPhone USB", detail: "en13", isOn: false),
                               PanelSource(id: "en14", name: "Thunderbolt Bridge", detail: "en14")]
            state.sourceScroll = 20
            state.settings.bandwidthUnit = .kilobits
            state.settings.refreshRate = .half
            state.history.append(PanelSample(time: 61, network: Rate(download: 312_500_000, upload: 118_000_000)))
            state.focused = "adapter.en13"
            state.showsFocus = true
        }
        add("cpu-hot") { state in
            state.device = .cpu
            state.settings.temperatureUnit = .fahrenheit
            state.readings.cpu = 1
            state.readings.temperatures.cpu = 104
            state.readings.temperatures.gpu = 84
            state.history.append(PanelSample(time: 61, cpu: 1, cpuTemperature: 104, gpuTemperature: 84))
            state.settings.refreshRate = .half
        }
        // Just started on a Mac that reports little, without a connection.
        add("network-empty") { state in
            state.history = PanelHistory()
            for second in 0...12 { state.history.append(PanelSample(time: Double(second), cpu: 0.1)) }
            state.adapters = [PanelSource(id: "en0", name: "WLAN", detail: "en0", isOn: false)]
        }
        add("cpu-started") { state in
            state.device = .cpu
            state.history = PanelHistory()
            for second in 0...12 { state.history.append(PanelSample(time: Double(second), cpu: second == 5 ? nil : 0.1 + 0.02 * Double(second % 3), gpu: 0.02)) }
            state.readings.temperatures = Temperatures()
        }
        add("network-small") { state in
            state.size.height = 500
            state.scroll = 135
        }
        add("look-text") { state in
            state.page = .look
            state.settings.design = .text
            state.settings.graph = .mirrored
            state.settings.colors = .tealPink
            state.settings.font = .futura
        }
        add("system-update") { state in
            state.page = .system
            state.pendingUpdate = "1.6.0"
            state.needsApproval = true
            state.startsAtLogin = false
            state.order = state.order(moving: .cpu, to: 0)
            state.focused = "update"
            state.showsFocus = true
        }
        add("overlay-off") { state in
            state.page = .overlay
            state.isOverlayOn = false
            state.shortcut = longestKeys
        }
        add("overlay-recording") { state in
            state.page = .overlay
            state.recording = PanelState.Recording(keys: "⌃⌘", hint: ShortcutRecording.hint)
        }
        add("overlay-own") { state in
            state = withFans(2, state)
            state.page = .overlay
            state.overlaySections = [.cpu, .cpuTemperature, .gpu, .gpuTemperature, .fans]
            state.hasOwnOverlaySections = true
        }
        // The longest text next to the longest keys.
        add("overlay-refused") { state in
            state.page = .overlay
            state.recording = PanelState.Recording(keys: longestKeys, hint: ShortcutRecording.refusedHint)
        }
        return states
    }

    /// What hardly any Mac shows. Nothing in here gets saved as a picture.
    static func rare() -> [(name: String, state: PanelState)] {
        func state(_ name: String, _ device: PanelDevice, _ change: (inout PanelState) -> Void) -> (name: String, state: PanelState) {
            var state = demo()
            state.device = device
            change(&state)
            return (name: name, state: state)
        }
        func power(_ battery: Double, _ time: BatteryReading.Time?) -> PowerReading {
            PowerReading(system: 20.5, input: 12.3, battery: battery, adapterRating: 140, isConnected: true,
                         condition: BatteryReading(wear: BatteryWear(capacity: 1, cycles: 1234), time: time))
        }
        return [
            state("power-from-battery", .power) { $0.readings.power = power(-12.3, .left(1222)) },
            state("power-not-charging", .power) { $0.readings.power = power(0, nil) },
            state("power-missing", .power) { $0.readings.power = PowerReading() },
            state("gpu-hot", .gpu) {
                $0.settings.temperatureUnit = .fahrenheit
                $0.readings.temperatures.gpu = 104
            },
            state("disk-none", .disk) { $0.disks = [] },
            state("disk-off", .disk) { $0.disks = $0.disks.map { PanelSource(id: $0.id, name: $0.name, detail: $0.detail, isOn: false) } },
            state("disk-many", .disk) { $0.disks.append(PanelSource(id: "3", name: "Backup")) },
            state("network-many", .network) { $0.adapters.append(PanelSource(id: "en7", name: "iPhone USB")) },
            state("network-disconnected", .network) { $0.adapters = [PanelSource(id: "en0", name: "WLAN", detail: "en0", isConnected: false)] },
            state("network-none", .network) { $0.adapters = [] },
        ]
    }

    /// The same at other sizes. Nothing in here gets saved as a picture.
    private static func resized() -> [(name: String, state: PanelState)] {
        let sizes = [NSSize(width: 640, height: 400), NSSize(width: 900, height: 635), NSSize(width: 1000, height: 900), NSSize(width: 1900, height: 1050)]
        let states = states()
        return sizes.flatMap { size in
            states.map { name, state -> (name: String, state: PanelState) in
                var state = state
                state.size = size
                state.scroll = 0
                state.sourceScroll = min(state.sourceScroll, state.sourceScrollLimit)
                // A list only opens where its text is visible.
                if size.height < PanelScene.size.height { state.list = nil }
                return (name: "\(name) \(Int(size.width))x\(Int(size.height))", state: state)
            }
        }
    }

    /// Only a few, because every picture goes through the log.
    private static func large() -> [(name: String, isDark: Bool, state: PanelState)] {
        let wanted: [(String, Bool)] = [("network-crowded", false), ("cpu-cores", true), ("look", false), ("gpu", true), ("cooling", true)]
        return states().flatMap { name, state -> [(name: String, isDark: Bool, state: PanelState)] in
            guard let (_, isDark) = wanted.first(where: { $0.0 == name }) else { return [] }
            var state = state
            state.size = NSSize(width: 1280, height: 800)
            state.sourceScroll = 0
            state.isMaximized = name == "gpu"
            state.isPinned = name == "cooling"
            return [(name: "\(name)-\(state.isMaximized ? "maximized" : "large")", isDark: isDark, state: state)]
        }
    }

    private func draw(_ state: PanelState, dark: Bool) throws -> (canvas: PanelCanvas, bitmap: NSBitmapImageRep) {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2 * Int(state.size.width), pixelsHigh: 2 * Int(state.size.height), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = state.size
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap)).cgContext
        context.translateBy(x: 0, y: state.size.height)
        context.scaleBy(x: 1, y: -1)
        let canvas = PanelCanvas(context: context)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = nil }
        try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
            PanelScene(state: state, canvas: canvas).draw()
        }
        return (canvas, bitmap)
    }

    func testDrawsEveryPage() throws {
        let folder = ProcessInfo.processInfo.environment["NETMET_PANEL_FOLDER"].map { URL(fileURLWithPath: $0) }
        if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        var pictures = Self.large()
        for (name, state) in Self.states() {
            for isDark in [false, true] { pictures.append((name: name, isDark: isDark, state: state)) }
        }
        try save(pictures, in: folder)
        // Only the main ones, because every picture goes through the log.
        Language.shown = .english
        defer { Language.shown = .german }
        let pages = Set(PanelDevice.allCases.map(\.rawValue) + PanelPage.allCases.map(\.rawValue))
        try save(Self.states().filter { pages.contains($0.name) }.map { (name: $0.name, isDark: false, state: $0.state) }, in: folder, suffix: "-en")
    }

    private func save(_ pictures: [(name: String, isDark: Bool, state: PanelState)], in folder: URL?, suffix: String = "") throws {
        for (name, isDark, state) in pictures {
            let bitmap = try draw(state, dark: isDark).bitmap
            // The middle of the left edge is inside of the panel, the corner only if it fills the screen.
            XCTAssertEqual(bitmap.colorAt(x: 6, y: bitmap.pixelsHigh / 2)?.alphaComponent ?? 0, 1, accuracy: 0.01, name)
            XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent ?? 0.5, state.isMaximized ? 1 : 0, accuracy: 0.01, name)
            guard let folder else { continue }
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: folder.appendingPathComponent("\(name)-\(isDark ? "dark" : "light")\(suffix).png"))
        }
    }

    /// No text is cut off, runs out of the panel or covers another one.
    func testEveryTextHasItsSpace() {
        for (name, state) in Self.states() + Self.rare() + Self.resized() {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            let whole = NSRect(x: 1, y: 1, width: state.size.width - 2, height: state.size.height - 2)
            for run in canvas.runs {
                // Only the adapter with the very long name may be shortened.
                if run.isShortened { XCTAssertTrue(run.text.hasPrefix("Belkin"), "\(name): \(run.text)") }
                // A list that is scrolled out of a low panel.
                if run.clip.isNull { continue }
                XCTAssertGreaterThanOrEqual(run.frame.minX, max(whole.minX, run.clip.minX), "\(name): \(run.text)")
                XCTAssertLessThanOrEqual(run.frame.maxX, min(whole.maxX, run.clip.maxX), "\(name): \(run.text)")
                if run.clip == .infinite { XCTAssertTrue(whole.contains(run.frame), "\(name): \(run.text) at \(run.frame)") }
            }
            for (index, run) in canvas.runs.enumerated() {
                for other in canvas.runs[..<index] where other.layer == run.layer {
                    let common = run.frame.intersection(run.clip).intersection(other.frame.intersection(other.clip))
                    XCTAssertTrue(common.width < 1 || common.height < 1, "\(name): \(run.text) covers \(other.text)")
                }
            }
        }
    }

    /// The line with the lowest and highest values ends before the numbers of the right axis, however long it is.
    func testExtremesFitAboveTheGrid() throws {
        for (name, state) in Self.states() + Self.resized() where state.page == nil {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            let item = canvas.items.first { $0.id == "extremes" }
            // The charts of the cores, drives and fans have no such line.
            if name.hasPrefix("network-empty") || state.showsCores || state.showsQuality || state.showsHealth || state.device == .cooling {
                XCTAssertNil(item, name)
                continue
            }
            let frame = try XCTUnwrap(item, name).frame
            let grid = try XCTUnwrap(PanelScene.grid(state))
            XCTAssertLessThanOrEqual(frame.maxX, grid.maxX, name)
            XCTAssertLessThan(frame.maxY, grid.minY, name)
        }
    }

    func testGroupsStayInsideTheirCells() {
        for (name, state) in Self.states() + Self.resized() where state.page != nil {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            for item in canvas.items where item.role == .choice && item.group != "Design" {
                for run in canvas.runs where item.frame.intersection(item.clip).contains(NSPoint(x: run.frame.midX, y: run.frame.midY)) {
                    XCTAssertGreaterThanOrEqual(run.frame.minX, item.frame.minX + 3, "\(name): \(run.text)")
                    XCTAssertLessThanOrEqual(run.frame.maxX, item.frame.maxX - 3, "\(name): \(run.text)")
                }
            }
        }
    }

    /// What can be clicked is inside of the panel and never on top of something else. The grip is clear of everything.
    func testNothingToClickOverlaps() {
        for (name, state) in Self.states() + Self.resized() {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            let whole = NSRect(origin: .zero, size: state.size).insetBy(dx: 1, dy: 1)
            var items = canvas.items.filter { $0.action != nil && (state.list == nil || $0.role == .menuItem) }
            for index in items.indices { items[index].frame = items[index].frame.intersection(items[index].clip) }
            items.removeAll { $0.frame.isEmpty }
            XCTAssertFalse(items.isEmpty, name)
            for (index, item) in items.enumerated() {
                XCTAssertTrue(whole.contains(item.frame), "\(name): \(item.id) at \(item.frame)")
                for other in items[..<index] {
                    let common = item.frame.intersection(other.frame)
                    XCTAssertTrue(common.width < 0.01 || common.height < 0.01, "\(name): \(item.id) covers \(other.id)")
                }
                // Tabs fill the upper corners, but their content does not.
                guard item.role != .tab else { continue }
                for x in [4, state.size.width - 12] {
                    for y in [4, state.size.height - 12] {
                        XCTAssertFalse(item.frame.intersects(NSRect(x: x, y: y, width: 8, height: 8)), "\(name): \(item.id) covers the grip")
                    }
                }
            }
        }
    }

    func testEnglishFitsAsWell() throws {
        Language.shown = .english
        defer { Language.shown = .german }
        testEveryTextHasItsSpace()
        try testExtremesFitAboveTheGrid()
        testGroupsStayInsideTheirCells()
        testNothingToClickOverlaps()
        testEverythingHasANameAndIsUnique()
    }

    func testChartsGrowWithThePanel() throws {
        var state = Self.demo()
        for change in [{ _ in }, { $0.device = .cpu }, { $0.settings.cpuView = .cores },
                       { $0.device = .network; $0.settings.networkView = .quality }] as [(inout PanelState) -> Void] {
            change(&state)
            state.size = PanelScene.size
            let before = try XCTUnwrap(PanelScene.grid(state))
            state.size = NSSize(width: 900, height: 735)
            XCTAssertEqual(try XCTUnwrap(PanelScene.grid(state)), NSRect(origin: before.origin, size: NSSize(width: before.width + 260, height: before.height + 100)))
        }
    }

    func testAMaximizedPanelCanBeRestored() {
        var state = Self.demo()
        func button() -> PanelItem? {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            return canvas.items.first { $0.id == "maximize" }
        }
        XCTAssertEqual(button()?.label, "Maximieren")
        XCTAssertEqual(button()?.help, "Maximieren")
        XCTAssertEqual(button()?.frame.size, NSSize(width: 32, height: 28))
        state.isMaximized = true
        XCTAssertEqual(button()?.label, "Wiederherstellen")
    }

    func testThePinShowsItsState() {
        var state = Self.demo()
        func items() -> [PanelItem] {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            return canvas.items
        }
        let pin = items().first { $0.id == "pin" }
        XCTAssertEqual(pin?.label, "Immer geöffnet lassen")
        XCTAssertEqual(pin?.help, "Immer geöffnet lassen")
        XCTAssertEqual(pin?.isOn, false)
        XCTAssertEqual(pin?.frame.size, NSSize(width: 32, height: 28))
        XCTAssertEqual(pin?.frame.maxX, items().first { $0.id == "maximize" }.map { $0.frame.minX - 8 })
        state.isPinned = true
        XCTAssertEqual(items().first { $0.id == "pin" }?.isOn, true)
    }

    func testEverythingHasANameAndIsUnique() {
        for (name, state) in Self.states() {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            XCTAssertEqual(Set(canvas.items.map(\.id)).count, canvas.items.count, name)
            for item in canvas.items { XCTAssertFalse(item.label.isEmpty, "\(name): \(item.id)") }
        }
    }

    /// Every choice of the old menu is still there.
    func testEverySettingIsReachable() {
        var choices: Set<String> = []
        var sections: Set<String> = []
        var overlaySections: Set<Section> = []
        for (_, state) in Self.states() {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            for item in canvas.items {
                if case .choose(let choice)? = item.action { choices.insert(choice.id) }
                if case .toggleSection(let section)? = item.action { sections.insert(section.rawValue) }
                if case .toggleOverlaySection(let section)? = item.action { overlaySections.insert(section) }
            }
        }
        var expected = Set(Design.allCases.map { PanelChoice.design($0).id })
        expected.formUnion(IconSet.allCases.map { PanelChoice.icons($0).id })
        expected.formUnion(Layout.allCases.map { PanelChoice.layout($0).id })
        expected.formUnion(GraphStyle.allCases.map { PanelChoice.graph($0).id })
        expected.formUnion(ColorScheme.allCases.map { PanelChoice.colors($0).id })
        expected.formUnion(FontStyle.allCases.map { PanelChoice.font($0).id })
        expected.formUnion(FontSize.allCases.map { PanelChoice.size($0).id })
        expected.formUnion(FontWeight.allCases.map { PanelChoice.weight($0).id })
        expected.formUnion(BandwidthUnit.allCases.map { PanelChoice.bandwidthUnit($0).id })
        expected.formUnion(TemperatureUnit.allCases.map { PanelChoice.temperatureUnit($0).id })
        expected.formUnion(VideoMemoryUnit.allCases.map { PanelChoice.videoMemoryUnit($0).id })
        expected.formUnion(TimeRange.allCases.map { PanelChoice.timeRange($0).id })
        expected.formUnion(RefreshRate.allCases.map { PanelChoice.refreshRate($0).id })
        expected.formUnion(CPUView.allCases.map { PanelChoice.cpuView($0).id })
        expected.formUnion(NetworkView.allCases.map { PanelChoice.networkView($0).id })
        expected.formUnion(DiskView.allCases.map { PanelChoice.diskView($0).id })
        expected.formUnion(LanguageChoice.allCases.map { PanelChoice.language($0).id })
        XCTAssertEqual(choices, expected)
        XCTAssertEqual(sections, Set(Section.allCases.map(\.rawValue)))
        XCTAssertEqual(overlaySections, Set(Section.allCases))
    }

    func testTheMouseReadsACore() throws {
        var state = Self.demo()
        state.device = .cpu
        state.settings.cpuView = .cores
        func scene() -> PanelCanvas {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            return canvas
        }
        XCTAssertEqual(scene().items.filter { $0.id.hasPrefix("core.") }.map(\.label), (1...12).map { "Kern \($0)" })
        XCTAssertTrue(scene().runs.contains { $0.text == "jeweils 0 bis 100 %" })
        XCTAssertFalse(scene().items.contains { $0.id == "chart" })
        // The middle of the chart is half a minute ago.
        let chart = PanelCores(count: 12).chart(6)
        let mouse = NSPoint(x: chart.midX + 1, y: 1 + PanelScene.tabHeight + chart.midY)
        XCTAssertEqual(PanelScene.grid(state)?.contains(mouse), true)
        state.mouse = mouse
        let value = PercentFormatter.string(Double(state.history.samples[30].cores[6]))
        XCTAssertTrue(scene().runs.contains { $0.text == "Kern 7, vor 30 s: \(value)" }, "\(scene().runs.map(\.text))")
        XCTAssertEqual(scene().items.first { $0.id == "core.7" }?.value, value)
    }

    func testTheQualityOfEveryAdapter() throws {
        var state = Self.withLinks()
        func scene() -> PanelCanvas {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            return canvas
        }
        func values() -> [String] { scene().items.filter { $0.id.hasPrefix("link.") }.map { "\($0.label): \($0.value ?? "")" } }
        // By name. 4 times 6 packets of 61 times 400 were lost.
        XCTAssertEqual(values(), [
            "Thunderbolt Ethernet (en5): Link 2,5 Gbit/s", "Thunderbolt Ethernet, Paketverlust: 0 %, ↓ 0  ↑ 0", "Thunderbolt Ethernet, Fehler: 0, ↓ 0  ↑ 0",
            "WLAN (en0): Link ↑ 866 Mbit/s", "WLAN, Paketverlust: 0,10 %, ↓ 1.234  ↑ 3", "WLAN, Fehler: 4, ↓ 4  ↑ 0",
            "WLAN, Signal: \u{2212}56 dBm, Rauschen \u{2212}92 dBm",
        ])
        XCTAssertFalse(scene().items.contains { $0.id == "chart" })
        XCTAssertTrue(scene().runs.contains { $0.text == "↓ ↑ Zählerstand insgesamt" })

        // The middle of every chart is half a minute ago, when there were the errors.
        let chart = PanelQuality.chart(in: PanelQuality(counts: [2, 3]).cells[1][1])
        state.mouse = NSPoint(x: chart.midX + 1, y: 1 + PanelScene.tabHeight + chart.midY)
        XCTAssertEqual(PanelScene.grid(state)?.contains(try XCTUnwrap(state.mouse)), true)
        XCTAssertTrue(scene().runs.contains { $0.text == "vor 30 s" })
        XCTAssertTrue(values().contains("WLAN, Paketverlust: 0 %, ↓ 1.234  ↑ 3"), "\(values())")
        XCTAssertTrue(values().contains("WLAN, Fehler: 4, ↓ 4  ↑ 0"), "\(values())")

        // Only what counts and is connected.
        state.mouse = nil
        state.adapters[1].isOn = false
        XCTAssertEqual(values().count, 4)
        state.adapters[0].isConnected = false
        XCTAssertEqual(values(), [])
        XCTAssertTrue(scene().runs.contains { $0.text == "Kein Netzwerkadapter verbunden" })
        state.adapters[0].isOn = false
        XCTAssertTrue(scene().runs.contains { $0.text == "Kein Netzwerkadapter eingeschaltet" })
    }

    func testAnAdapterWithoutReadingsShowsDashes() {
        var state = Self.withLinks()
        state.adapters = [PanelSource(id: "en9", name: "Dock")]
        let canvas = PanelCanvas(context: nil)
        PanelScene(state: state, canvas: canvas).draw()
        let items = canvas.items.filter { $0.id.hasPrefix("link.en9") }
        XCTAssertEqual(items.map(\.value), [nil, "kein Messwert", "kein Messwert"])
        XCTAssertEqual(canvas.runs.filter { $0.text == "–" }.count, 2)
    }

    func testTheMouseReadsADrive() throws {
        var state = Self.withHealth()
        func scene() -> PanelCanvas {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            return canvas
        }
        func rows() -> [PanelItem] { scene().items.filter { $0.id.hasPrefix("health.") } }
        XCTAssertFalse(scene().items.contains { $0.id == "chart" })
        XCTAssertEqual(rows().map(\.label), ["APPLE SSD AP0512Z (Macintosh HD)", "Samsung SSD 990 (Fotos)", "Samsung PSSD T7 (Backup)"])
        let now = state.temperature(state.history.samples.last?.drives[0]).text
        XCTAssertEqual(rows()[0].value, "Temperatur \(now), Verschleiß 4 %, geschrieben 56,6 TB")
        XCTAssertEqual(rows()[1].value?.hasPrefix("Reserve fast verbraucht, "), true)
        XCTAssertEqual(rows()[1].value?.hasSuffix("Verschleiß 107 %, geschrieben 812 GB"), true)
        XCTAssertEqual(rows()[2].value, "Temperatur kein Messwert, Verschleiß kein Messwert, geschrieben kein Messwert")
        let row = rows()[1].frame
        state.mouse = NSPoint(x: row.midX, y: row.midY)
        XCTAssertEqual(PanelScene.grid(state)?.contains(state.mouse ?? .zero), true)
        XCTAssertTrue(scene().runs.contains { $0.text.hasPrefix("vor ") && $0.text != "vor 60 s" }, "\(scene().runs.map(\.text))")
        // Without any values there is no second view.
        state.readings.drives = [DriveHealth(id: "1")]
        XCTAssertFalse(state.showsHealth)
        XCTAssertFalse(scene().items.contains { $0.id.hasPrefix("diskView.") })
        XCTAssertTrue(scene().items.contains { $0.id == "chart" })
    }

    func testEveryDriveHasARowOrIsCounted() {
        for size in [PanelScene.size, NSSize(width: 1000, height: 900)] {
            let layout = PanelLayout(size: size, sources: 0)
            let frame = PanelCores.frame(in: layout)
            for count in 1...40 {
                let places = PanelDrives(count: count, in: layout)
                XCTAssertEqual(places.rest == nil, places.rows.count == count)
                XCTAssertTrue(places.rows.allSatisfy { frame.contains($0) && PanelDrives.rowHeights.contains($0.height) }, "\(count)")
                XCTAssertLessThanOrEqual(places.rest?.maxY ?? 0, frame.maxY)
                XCTAssertEqual(places.rest?.minY ?? places.list.maxY, places.list.maxY)
            }
        }
        XCTAssertEqual(PanelDrives(count: 3).rows.map(\.height), [72, 72, 72])
        XCTAssertEqual(PanelDrives(count: 11).rows.count, 9)
    }

    func testTheLastValueOfTheDisplayStaysOn() {
        var state = Self.demo()
        state.settings.sections = [.network]
        let canvas = PanelCanvas(context: nil)
        PanelScene(state: state, canvas: canvas).draw()
        XCTAssertEqual(canvas.items.first { $0.id == "section.network" }?.isEnabled, false)
    }

    func testTheOverlayHasItsOwnSwitches() {
        var state = Self.demo()
        state.page = .overlay
        func items() -> [PanelItem] {
            let canvas = PanelCanvas(context: nil)
            PanelScene(state: state, canvas: canvas).draw()
            return canvas.items
        }
        XCTAssertNil(items().first { $0.id == PanelScene.resetOverlaySections })
        XCTAssertNil(items().first { $0.id == "overlaySection.fans" }, "this Mac has none")
        state.overlaySections = [.gpu]
        state.hasOwnOverlaySections = true
        XCTAssertNotNil(items().first { $0.id == PanelScene.resetOverlaySections })
        let on = items().filter { $0.id.hasPrefix("overlaySection.") && $0.isOn }
        XCTAssertEqual(on.map(\.label), ["GPU im Overlay"])
        XCTAssertEqual(on.map(\.isEnabled), [false], "the last one stays")
    }

    func testEveryIconOfTheControlsIsDrawn() {
        for icon in PanelIcon.allCases {
            let path = icon.path(in: NSRect(x: 0, y: 0, width: 24, height: 24), lineWidth: 2)
            XCTAssertFalse(path.isEmpty)
            XCTAssertTrue(NSRect(x: 1, y: 1, width: 22, height: 22).contains(path.bounds), "\(icon): \(path.bounds)")
        }
    }
}

/// Clicks and types in the panel.
@MainActor
final class PanelViewTests: XCTestCase {
    private var view: PanelView!
    private var window: NSWindow!
    private var actions: [PanelAction] = []
    private var closed = 0

    override func setUp() async throws {
        view = PanelView()
        actions = []
        closed = 0
        window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.update { $0 = PanelSceneTests.demo() }
        view.onAction = { [weak self] in self?.actions.append($0) }
        view.onClose = { [weak self] in self?.closed += 1 }
    }

    private func mouse(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func center(_ id: String) throws -> NSPoint {
        let item = try XCTUnwrap(view.items.last { $0.id == id }, id)
        return NSPoint(x: item.frame.midX, y: item.frame.midY)
    }

    private func click(_ id: String) throws {
        let point = try center(id)
        view.mouseDown(with: try mouse(.leftMouseDown, point))
        view.mouseUp(with: try mouse(.leftMouseUp, point))
    }

    private func key(_ code: Int, _ modifiers: NSEvent.ModifierFlags = [], characters: String = "", type: NSEvent.EventType = .keyDown, isARepeat: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       characters: characters, charactersIgnoringModifiers: characters, isARepeat: isARepeat, keyCode: UInt16(code)))
    }

    private func press(_ codes: Int...) throws {
        for code in codes { view.keyDown(with: try key(code)) }
    }

    func testClicksSwitchTabsAndPages() throws {
        try click("tab.gpu")
        XCTAssertEqual(view.state.device, .gpu)
        try click("page.system")
        XCTAssertEqual(view.state.page, .system)
        try click("page.system")
        XCTAssertNil(view.state.page)
        try click("page.units")
        try click("tab.disk")
        XCTAssertNil(view.state.page)
        XCTAssertEqual(view.state.device, .disk)
    }

    func testClicksReachNetMet() throws {
        try click("adapter.en5")
        try click("section.network")
        try click("quit")
        XCTAssertEqual(actions, [.toggleAdapter("en5"), .toggleSection(.network), .quit])
    }

    func testClicksChooseTheValuesOfTheOverlay() throws {
        try click("page.overlay")
        actions = []
        try click("overlaySection.power")
        view.update { $0.hasOwnOverlaySections = true }
        try click(PanelScene.resetOverlaySections)
        XCTAssertEqual(actions, [.toggleOverlaySection(.power), .resetOverlaySections])
    }

    func testTheNetworkHasTwoViews() throws {
        try click("networkView.quality")
        XCTAssertEqual(actions, [.choose(.networkView(.quality))])
        XCTAssertEqual(view.items.first { $0.id == "networkView.bandwidth" }?.isOn, true)
        view.update { $0.settings.networkView = .quality }
        XCTAssertEqual(view.items.first { $0.id == "networkView.quality" }?.isOn, true)
    }

    func testAPressThatMovesAwayDoesNothing() throws {
        view.mouseDown(with: try mouse(.leftMouseDown, center("quit")))
        view.mouseUp(with: try mouse(.leftMouseUp, center("page.look")))
        XCTAssertEqual(actions, [])
    }

    func testAListOpensAndCloses() throws {
        try click("list.bandwidthUnit")
        XCTAssertEqual(view.state.list, .bandwidthUnit)
        // Only closes the list. What is behind it does not react.
        let quit = try XCTUnwrap(view.items.last { $0.id == "quit" }).frame
        view.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: quit.midX, y: quit.midY)))
        view.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: quit.midX, y: quit.midY)))
        XCTAssertNil(view.state.list)
        XCTAssertFalse(actions.contains(.quit))
        try click("list.bandwidthUnit")
        try click(PanelScene.id(entry: 3))
        XCTAssertNil(view.state.list)
        XCTAssertEqual(actions.last, .choose(.bandwidthUnit(BandwidthUnit.allCases[3])))
    }

    func testDraggingATabChangesTheOrder() throws {
        let start = try center("tab.cpu")
        view.mouseDown(with: try mouse(.leftMouseDown, start))
        view.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: start.x + 2, y: start.y)))
        XCTAssertNil(view.state.drag)
        view.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 40, y: start.y)))
        XCTAssertEqual(view.state.devices.first, .cpu)
        XCTAssertEqual(actions, [.setOrder(view.state.order, isFinal: false)])
        view.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 40, y: start.y)))
        XCTAssertNil(view.state.drag)
        XCTAssertEqual(actions.last, .setOrder(view.state.order, isFinal: true))
        // Another tab was selected before, and it still is.
        XCTAssertEqual(view.state.device, .network)
    }

    func testEscapeBringsTheOldOrderBack() throws {
        let start = try center("tab.memory")
        view.mouseDown(with: try mouse(.leftMouseDown, start))
        view.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 40, y: start.y)))
        try press(kVK_Escape)
        XCTAssertEqual(view.state.devices, PanelDevice.allCases.filter { $0 != .cooling })
        XCTAssertEqual(actions.last, .setOrder(SegmentOrder(), isFinal: true))
        view.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 40, y: start.y)))
        XCTAssertEqual(view.state.device, .network)
        XCTAssertEqual(closed, 0)
        try press(kVK_Escape)
        XCTAssertEqual(closed, 1)
    }

    func testTheKeyboardReachesEverything() throws {
        try press(kVK_Tab)
        XCTAssertEqual(view.state.focused, "tab.network")
        try press(kVK_RightArrow, kVK_RightArrow)
        XCTAssertEqual(view.state.device, .cpu)
        var stops: [String] = []
        for _ in 0..<20 {
            try press(kVK_Tab)
            let focused = try XCTUnwrap(view.state.focused)
            if focused == "tab.cpu" { break }
            stops.append(focused)
        }
        XCTAssertEqual(stops, ["cpuView.total", "list.timeRange", "list.refreshRate", "section.cpu", "section.cpuTemperature", "temperatureUnit.celsius", "page.look", "page.units", "page.overlay", "page.system", "pin", "maximize", "quit"])
        view.keyDown(with: try key(kVK_Tab, .shift))
        XCTAssertEqual(view.state.focused, "quit")
        try press(kVK_Space)
        XCTAssertEqual(actions.last, .quit)
    }

    func testTheMouseDragsTheEdges() throws {
        var mouse = NSPoint(x: 500, y: 500)
        var sizes: [NSSize] = []
        view.mouseLocation = { mouse }
        view.onResize = { [weak self] frame in
            self?.window.setFrame(frame, display: false)
            self?.view.fit(frame.size, isMaximized: false)
        }
        view.onResized = { sizes.append($0) }
        let before = window.frame
        let corner = NSPoint(x: before.width - 6, y: before.height - 6)
        func drag(to point: NSPoint) throws {
            mouse = point
            // Its own place does not matter.
            view.mouseDragged(with: try self.mouse(.leftMouseDragged, corner))
        }

        try click("list.refreshRate")
        view.mouseDown(with: try self.mouse(.leftMouseDown, corner))
        XCTAssertNil(view.state.list)
        try drag(to: NSPoint(x: 600, y: 450))
        XCTAssertEqual(window.frame, NSRect(x: before.minX, y: before.minY - 50, width: before.width + 100, height: before.height + 50))
        XCTAssertEqual(view.state.size, window.frame.size)
        XCTAssertEqual(view.items.first { $0.id == "quit" }?.frame.maxX, window.frame.width - 13)
        XCTAssertEqual(sizes, [])
        view.mouseUp(with: try self.mouse(.leftMouseUp, corner))
        XCTAssertEqual(sizes, [before.size])

        // Escape brings the size from before back, and closing in the middle does no harm.
        let large = window.frame
        view.mouseDown(with: try self.mouse(.leftMouseDown, NSPoint(x: 2, y: 300)))
        try drag(to: NSPoint(x: 400, y: 450))
        XCTAssertEqual(window.frame.maxX, large.maxX)
        XCTAssertEqual(window.frame.width, large.width + 200)
        try press(kVK_Escape)
        XCTAssertEqual(window.frame, large)
        XCTAssertEqual(closed, 0)
        view.mouseDown(with: try self.mouse(.leftMouseDown, NSPoint(x: 2, y: 300)))
        view.reset()
        try drag(to: NSPoint(x: 100, y: 450))
        view.mouseUp(with: try self.mouse(.leftMouseUp, NSPoint(x: 2, y: 300)))
        XCTAssertEqual(window.frame, large)
        XCTAssertEqual(sizes, [before.size])
        XCTAssertFalse(actions.contains(.quit))
    }

    func testOnlyAPinnedPanelMovesByItsEmptySpots() throws {
        var moves = 0
        view.onMove = { _ in moves += 1 }
        let chart = NSPoint(x: 300, y: 300)
        func press(_ point: NSPoint) throws {
            view.mouseDown(with: try mouse(.leftMouseDown, point))
            view.mouseUp(with: try mouse(.leftMouseUp, point))
        }
        try press(chart)
        XCTAssertEqual(moves, 0)
        try click("pin")
        XCTAssertEqual(actions, [.togglePinned])
        view.update { $0.isPinned = true }
        try press(chart)
        XCTAssertEqual(moves, 1)
        // Buttons and edges do what they always do, and a click beside an open list closes it.
        try click("page.system")
        try click("page.system")
        try press(NSPoint(x: 2, y: 300))
        try click("list.refreshRate")
        try press(chart)
        XCTAssertNil(view.state.list)
        XCTAssertEqual(moves, 1)
        view.fit(PanelScene.size, isMaximized: true)
        try press(chart)
        XCTAssertEqual(moves, 1)
    }

    func testEndsWhatNeedsTheKeyboardWhenTheUserTurnsAway() throws {
        let (shortcut, isRegistered) = try startRecording()
        view.settle()
        XCTAssertNil(view.state.recording)
        XCTAssertEqual(shortcut.shortcut?.title, "⌃⌘K")
        XCTAssertTrue(isRegistered())
        try click("tab.network")
        try press(kVK_Tab)
        XCTAssertTrue(view.state.showsFocus)
        view.settle()
        XCTAssertFalse(view.state.showsFocus)
        try click("list.refreshRate")
        XCTAssertEqual(view.state.list, .refreshRate)
        view.settle()
        XCTAssertNil(view.state.list)
        XCTAssertEqual(closed, 0)
    }

    func testAMaximizedPanelHasNoEdgesToDrag() throws {
        view.fit(PanelScene.size, isMaximized: true)
        view.onResize = { _ in XCTFail("dragged") }
        view.mouseLocation = { NSPoint(x: 500, y: 500) }
        view.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 2, y: 2)))
        view.mouseLocation = { NSPoint(x: 400, y: 600) }
        view.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 2, y: 2)))
        view.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 2, y: 2)))
        try click("maximize")
        XCTAssertEqual(actions.last, .toggleMaximized)
    }

    func testShortensToWhatFits() {
        let font = NSFont.systemFont(ofSize: 13)
        XCTAssertEqual(PanelCanvas.shortened("Kurz", font, limit: 100), "Kurz")
        XCTAssertEqual(PanelCanvas.shortened("Lang", font, limit: 1), "…")
        let text = String(repeating: "Sehr lang ", count: 5000)
        let short = PanelCanvas.shortened(text, font, limit: 100)
        XCTAssertTrue(short.hasSuffix("…") && text.hasPrefix(short.dropLast()))
        XCTAssertLessThanOrEqual(PanelCanvas.width(short, font), 100)
        XCTAssertGreaterThan(PanelCanvas.width(short, font), 80)
    }

    func testAKeyThatIsHeldPressesOnlyOnce() throws {
        // Past the two views of the network.
        try press(kVK_Tab, kVK_Tab, kVK_Tab, kVK_Space)
        for code in [kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter] { view.keyDown(with: try key(code, isARepeat: true)) }
        XCTAssertEqual(view.state.list, .timeRange)
        XCTAssertEqual(actions, [.open(.timeRange)])
        try press(kVK_Escape)
        XCTAssertNil(view.state.list)
        view.keyDown(with: try key(kVK_Escape, isARepeat: true))
        XCTAssertEqual(closed, 0, "Only the list closes")
        try press(kVK_Escape)
        XCTAssertEqual(closed, 1)
    }

    func testTheKeyboardUsesLists() throws {
        // Past the two views of the network.
        try press(kVK_Tab, kVK_Tab, kVK_Tab, kVK_Space)
        XCTAssertEqual(view.state.list, .timeRange)
        try press(kVK_DownArrow, kVK_Return)
        XCTAssertEqual(actions.last, .choose(.timeRange(.five)))
        try press(kVK_Tab, kVK_Space)
        XCTAssertEqual(view.state.list, .refreshRate)
        XCTAssertEqual(view.state.hovered, PanelScene.id(entry: 1))
        try press(kVK_DownArrow, kVK_Return)
        XCTAssertNil(view.state.list)
        XCTAssertEqual(actions.last, .choose(.refreshRate(.two)))
        try press(kVK_Space, kVK_Escape)
        XCTAssertNil(view.state.list)
        XCTAssertEqual(closed, 0)
    }

    func testArrowsMoveThroughRows() {
        // Three in the first row, two in the second one.
        let frames = [0, 1, 2, 3, 4].map { NSRect(x: CGFloat($0 % 3) * 100, y: CGFloat($0 / 3) * 50, width: 90, height: 40) }
        XCTAssertEqual(PanelView.neighbor(of: 1, .down, in: frames), 4)
        XCTAssertEqual(PanelView.neighbor(of: 2, .down, in: frames), 4)
        XCTAssertEqual(PanelView.neighbor(of: 3, .up, in: frames), 0)
        XCTAssertNil(PanelView.neighbor(of: 1, .up, in: frames))
        XCTAssertEqual(PanelView.neighbor(of: 2, .right, in: frames), 3)
        XCTAssertEqual(PanelView.neighbor(of: 0, .down, in: Array(frames.prefix(3))), 1)
    }

    func testTheSliderSetsWholePercent() throws {
        try click("page.overlay")
        let frame = try XCTUnwrap(view.items.first { $0.id == "transparency" }).frame
        view.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: frame.minX + 120, y: frame.midY)))
        XCTAssertEqual(actions.last, .setTransparency(0.45))
        view.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: frame.maxX + 50, y: frame.midY)))
        XCTAssertEqual(actions.last, .setTransparency(0.9))
        view.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: frame.maxX + 50, y: frame.midY)))
        // The first key only shows the focus.
        try press(kVK_LeftArrow, kVK_LeftArrow, kVK_PageDown)
        XCTAssertEqual(view.state.transparency, 0.79, accuracy: 0.001)
        XCTAssertEqual(view.state.page, .overlay)
    }

    func testTheMarkFollowsTheMouse() throws {
        view.mouseMoved(with: try mouse(.mouseMoved, NSPoint(x: 300, y: 300)))
        XCTAssertEqual(view.state.mouse, NSPoint(x: 300, y: 300))
        view.mouseMoved(with: try mouse(.mouseMoved, NSPoint(x: 300, y: 500)))
        XCTAssertNil(view.state.mouse)
    }

    func testCommandQQuits() throws {
        XCTAssertTrue(view.performKeyEquivalent(with: try key(kVK_ANSI_Q, .command, characters: "q")))
        XCTAssertEqual(actions, [.quit])
    }

    /// A shortcut that is already chosen, and what macOS has registered. It works like in the app.
    private func startRecording() throws -> (shortcut: OverlayShortcut, isRegistered: () -> Bool) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PanelViewTests"))
        defaults.removePersistentDomain(forName: "PanelViewTests")
        weak var registration: NSObject?
        let shortcut = OverlayShortcut(defaults: defaults) { _ in
            let new = NSObject()
            registration = new
            return new
        }
        XCTAssertTrue(shortcut.choose(try XCTUnwrap(Shortcut(keyCode: 40, modifiers: [.control, .command], key: "K"))))
        view.onAction = { [weak self] action in
            guard let self else { return }
            actions.append(action)
            if action == .chooseShortcut { view.record(ShortcutRecording(shortcut: shortcut)) }
            view.update { $0.shortcut = shortcut.keys }
        }
        try click("page.overlay")
        XCTAssertTrue(registration != nil)
        try click("shortcut")
        XCTAssertEqual(view.state.recording, PanelState.Recording(keys: "⌃⌘K", hint: ShortcutRecording.hint))
        XCTAssertTrue(registration == nil, "the old shortcut would switch the overlay")
        return (shortcut, { registration != nil })
    }

    private func type(_ text: String) throws {
        for character in text { view.keyDown(with: try key(kVK_ANSI_A, characters: String(character))) }
    }

    private func startRenaming(_ fan: Int = 0) throws {
        try click(PanelScene.id(nameOf: "F\(fan)"))
        actions = []
    }

    func testAFanGetsANewName() throws {
        view.update { $0 = PanelSceneTests.withFans(2) }
        try startRenaming(1)
        XCTAssertEqual(view.state.renaming, PanelState.Renaming(id: "F1", text: "Lüfter 2"))
        // The old name is selected, so typing replaces it. A click into the field does no harm.
        try type(" Hintten")
        try click(PanelScene.nameField)
        XCTAssertEqual(view.state.renaming?.text, "Hintten")
        try press(kVK_Delete, kVK_Delete, kVK_Delete)
        try type("en ü")
        view.keyDown(with: try key(kVK_LeftArrow, characters: "\u{F702}"))
        view.keyDown(with: try key(kVK_ANSI_A, .command, characters: "a"))
        XCTAssertEqual(view.state.renaming?.text, "Hinten ü")
        XCTAssertEqual(view.items.first { $0.id == PanelScene.nameField }?.value, "Hinten ü")
        XCTAssertEqual(actions, [])
        try press(kVK_Return)
        XCTAssertNil(view.state.renaming)
        XCTAssertEqual(actions, [.renameFan("F1", "Hinten ü")])
    }

    func testEscapeAndAnUntouchedNameChangeNothing() throws {
        view.update { $0 = PanelSceneTests.withFans(2) }
        try startRenaming()
        try type("x")
        try press(kVK_Escape)
        XCTAssertNil(view.state.renaming)
        view.keyDown(with: try key(kVK_Escape, isARepeat: true))
        XCTAssertEqual(closed, 0)
        try startRenaming()
        try press(kVK_Return)
        XCTAssertNil(view.state.renaming)
        XCTAssertEqual(actions, [])
    }

    func testAClickElsewhereKeepsTheName() throws {
        view.update { $0 = PanelSceneTests.withFans(2) }
        try startRenaming()
        try type(String(repeating: "x", count: 30))
        try click("tab.cpu")
        XCTAssertEqual(actions, [.renameFan("F0", String(repeating: "x", count: 24)), .show(.cpu)])
        // Nothing left means the original name.
        try click("tab.cooling")
        try startRenaming()
        try press(kVK_Delete)
        XCTAssertEqual(view.state.renaming, PanelState.Renaming(id: "F0", text: "", isOld: false))
        view.reset()
        XCTAssertEqual(actions, [.renameFan("F0", "")])
    }

    func testTabGoesFromNameToName() throws {
        view.update { $0 = PanelSceneTests.withFans(12) }
        try startRenaming(8)
        try type("Pumpe")
        try press(kVK_Tab)
        XCTAssertEqual(actions, [.renameFan("F8", "Pumpe"), .editFanName("F9")])
        XCTAssertEqual(view.state.renaming, PanelState.Renaming(id: "F9", text: "Lüfter 10"))
        try press(kVK_Tab, kVK_Tab)
        XCTAssertEqual(view.state.renaming?.id, "F11")
        // The list has followed.
        XCTAssertEqual(view.state.sourceScroll, view.state.sourceScrollLimit, accuracy: 7)
        view.keyDown(with: try key(kVK_Tab, .shift))
        XCTAssertEqual(view.state.renaming?.id, "F10")
        // After the last name, the focus stays there.
        try press(kVK_Tab, kVK_Tab)
        XCTAssertNil(view.state.renaming)
        XCTAssertEqual(view.state.focused, PanelScene.id(nameOf: "F11"))
        XCTAssertEqual(actions.filter { if case .renameFan = $0 { true } else { false } }.count, 1)
    }

    func testFansHaveSwitches() throws {
        view.update { $0 = PanelSceneTests.withFans(3) }
        try click("fan.F2")
        XCTAssertEqual(actions, [.toggleFan("F2")])
    }

    func testFansCanBeHiddenAndBroughtBack() throws {
        view.update { $0 = PanelSceneTests.withFans(3) }
        view.onAction = { [unowned self] action in
            actions.append(action)
            guard case .hideFan(let id) = action else { return }
            view.update { state in
                if state.settings.fans.hidden.contains(id) { state.settings.fans.hidden.removeAll { $0 == id } } else { state.settings.fans.hidden.append(id) }
            }
        }
        func rows() -> [String] { view.items.filter { $0.id.hasPrefix("hide.") }.map(\.label) }
        XCTAssertFalse(view.items.contains { $0.id == PanelScene.hiddenFans })
        try click("hide.F1")
        XCTAssertEqual(actions, [.hideFan("F1")])
        XCTAssertEqual(rows(), ["Lüfter 1 ausblenden", "Lüfter 3 ausblenden"])
        // The keyboard can go on with the next one.
        XCTAssertEqual(view.state.focused, "hide.F2")
        XCTAssertEqual(view.items.first { $0.id == PanelScene.hiddenFans }?.label, "1 ausgeblendete anzeigen")
        try click(PanelScene.hiddenFans)
        XCTAssertEqual(view.items.first { $0.id == PanelScene.hiddenFans }?.label, "Ausgeblendete verbergen")
        XCTAssertEqual(rows(), ["Lüfter 1 ausblenden", "Lüfter 3 ausblenden", "Lüfter 2 einblenden"])
        XCTAssertFalse(view.items.contains { $0.id == "fan.F1" })
        XCTAssertEqual(view.items.first { $0.id == "hide.F1" }?.help, "Wieder einblenden")
        // They can get a name, too.
        try startRenaming(1)
        try type("Pumpe")
        try press(kVK_Return)
        XCTAssertEqual(actions, [.renameFan("F1", "Pumpe")])
        // Leaving the page closes them.
        try click("page.system")
        try click("tab.cooling")
        XCTAssertFalse(view.state.showsHiddenFans)
        try click(PanelScene.hiddenFans)
        try click("hide.F1")
        XCTAssertEqual(rows(), ["Lüfter 1 ausblenden", "Lüfter 2 ausblenden", "Lüfter 3 ausblenden"])
        for fan in ["F0", "F1", "F2"] { try click("hide.\(fan)") }
        view.update { $0.showsHiddenFans = false }
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(view.state.device, .cooling)
        XCTAssertEqual(view.items.first { $0.id == "noFans" }?.label, "Alle Lüfter sind ausgeblendet")
        XCTAssertEqual(view.items.first { $0.id == PanelScene.hiddenFans }?.label, "3 ausgeblendete anzeigen")
    }

    func testTheLastValueOfTheDisplayCannotBeHidden() throws {
        view.update {
            $0 = PanelSceneTests.withFans(2)
            $0.settings.sections = [.fans]
            $0.settings.fans.shown = ["F1"]
        }
        let eye = try XCTUnwrap(view.items.first { $0.id == "hide.F1" })
        XCTAssertFalse(eye.isEnabled)
        XCTAssertEqual(eye.help, "Bleibt, weil sonst nichts in der Menüleiste steht")
        try click("hide.F1")
        XCTAssertEqual(actions, [])
        XCTAssertEqual(view.items.first { $0.id == "hide.F0" }?.help, "Komplett ausblenden")
    }

    func testAShortcutBeingRecordedGetsAllKeys() throws {
        let (shortcut, isRegistered) = try startRecording()
        XCTAssertTrue(view.performKeyEquivalent(with: try key(kVK_ANSI_Q, .command, characters: "q")))
        XCTAssertEqual(view.state.recording?.keys, "⌘Q")
        XCTAssertFalse(actions.contains(.quit))
        // Tab does not move the focus.
        view.keyDown(with: try key(kVK_Tab, .control))
        XCTAssertEqual(view.state.recording?.keys, "⌃⇥")
        view.keyUp(with: try key(kVK_Tab, .control, type: .keyUp))
        XCTAssertNil(view.state.recording)
        XCTAssertEqual(view.state.shortcut, "⌃⇥")
        XCTAssertEqual(view.state.shortcutHint, ShortcutRecording.savedHint)
        XCTAssertEqual(shortcut.shortcut?.title, "⌃⇥")
        XCTAssertTrue(isRegistered())
        // The hint goes with the next click.
        try click("page.overlay")
        XCTAssertNil(view.state.shortcutHint)
    }

    func testEscapeEndsOnlyTheRecording() throws {
        let (shortcut, isRegistered) = try startRecording()
        try press(kVK_Escape)
        XCTAssertNil(view.state.recording)
        XCTAssertEqual(view.state.page, .overlay)
        XCTAssertEqual(shortcut.shortcut?.title, "⌃⌘K")
        XCTAssertTrue(isRegistered())
        XCTAssertEqual(closed, 0)
        try press(kVK_Escape)
        XCTAssertEqual(closed, 1)
    }

    func testTheOldShortcutWorksAgainWithoutTheRow() throws {
        let clicked = try startRecording()
        try click("page.system")
        XCTAssertNil(view.state.recording)
        XCTAssertTrue(clicked.isRegistered())

        // The same as closing the panel.
        view.reset()
        let closed = try startRecording()
        view.reset()
        XCTAssertNil(view.state.recording)
        XCTAssertTrue(closed.isRegistered())
    }

    func testDeleteRemovesTheShortcut() throws {
        let (shortcut, isRegistered) = try startRecording()
        try press(kVK_Delete)
        XCTAssertNil(shortcut.shortcut)
        XCTAssertNil(view.state.shortcut)
        XCTAssertEqual(view.state.shortcutHint, ShortcutRecording.removedHint)
        XCTAssertFalse(isRegistered())
    }

    func testAnotherLanguageReplacesEveryText() throws {
        let elements = try XCTUnwrap(view.accessibilityChildren() as? [NSAccessibilityElement])
        let quit = try XCTUnwrap(elements.first { $0.accessibilityIdentifier() == "quit" })
        XCTAssertEqual(quit.accessibilityLabel(), "NetMet beenden")
        try click("page.system")
        try click("language.english")
        XCTAssertEqual(actions.last, .choose(.language(.english)))
        // What the app does then.
        Language.shown = .english
        defer { Language.shown = .german }
        view.updateTexts()
        XCTAssertEqual(quit.accessibilityLabel(), "Quit NetMet")
    }

    func testVoiceOverFindsAndPressesEverything() throws {
        let elements = try XCTUnwrap(view.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(elements.count, view.items.count)
        for element in elements { XCTAssertNotNil(element.accessibilityRole()) }
        let tab = try XCTUnwrap(elements.first { $0.accessibilityLabel()?.hasPrefix("GPU") == true })
        XCTAssertEqual(tab.accessibilityValue() as? Int, 0)
        XCTAssertTrue(tab.accessibilityPerformPress())
        XCTAssertEqual(view.state.device, .gpu)
        // The same object as before, now selected.
        let again = try XCTUnwrap(view.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertTrue(again.contains { $0 === tab })
        XCTAssertEqual(tab.accessibilityValue() as? Int, 1)
    }
}

/// Opens the real window.
@MainActor
final class PanelWindowTests: XCTestCase {
    func testAPinnedPanelStaysOpen() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let name = "PanelWindowTests.pin"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let panel = PanelWindow(defaults: defaults)
        defer { panel.close() }

        panel.open(at: nil, on: screen)
        XCTAssertFalse(panel.isPinned)
        panel.turnAway()
        XCTAssertFalse(panel.isOpen)

        panel.open(at: nil, on: screen)
        panel.togglePinned()
        XCTAssertTrue(defaults.bool(forKey: PanelWindow.pinnedKey))
        panel.turnAway()
        XCTAssertTrue(panel.isOpen)
        // Escape still closes it, and it is pinned again the next time.
        panel.view.onClose()
        XCTAssertFalse(panel.isOpen)
        panel.open(at: nil, on: screen)
        XCTAssertTrue(panel.isPinned)
        panel.turnAway()
        XCTAssertTrue(panel.isOpen)

        // It was moved to a place that no longer exists.
        let usual = panel.frame
        panel.view.onResize(usual.offsetBy(dx: 0, dy: -usual.height))
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        XCTAssertTrue(panel.isOpen)
        XCTAssertEqual(panel.frame.size, usual.size)
        XCTAssertTrue(screen.visibleFrame.contains(panel.frame))

        panel.togglePinned()
        XCTAssertFalse(defaults.bool(forKey: PanelWindow.pinnedKey))
        panel.turnAway()
        XCTAssertFalse(panel.isOpen)
    }

    func testMovesNoFurtherThanNecessary() {
        let visible = NSRect(x: 0, y: 50, width: 1000, height: 700)
        let inside = NSRect(x: 100, y: 60, width: 640, height: 600)
        XCTAssertEqual(PanelWindow.frame(inside, inside: visible), inside)
        XCTAssertEqual(PanelWindow.frame(NSRect(x: 900, y: 0, width: 640, height: 600), inside: visible), NSRect(x: 360, y: 50, width: 640, height: 600))
        XCTAssertEqual(PanelWindow.frame(NSRect(x: -2000, y: 900, width: 1900, height: 1000), inside: visible), visible)
    }

    func testRemembersItsSize() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let visible = screen.visibleFrame
        let name = "PanelWindowTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let panel = PanelWindow(defaults: defaults)
        defer { panel.close() }
        let standard = PanelWindow.frame(anchor: nil, visible: visible)

        panel.open(at: nil, on: screen)
        XCTAssertEqual(panel.frame, standard)
        panel.toggleMaximized()
        XCTAssertEqual(panel.frame, visible)
        XCTAssertTrue(panel.view.state.isMaximized)
        XCTAssertEqual(panel.view.state.size, visible.size)
        panel.toggleMaximized()
        XCTAssertEqual(panel.frame, standard)
        XCTAssertFalse(panel.view.state.isMaximized)

        // Only the width was dragged.
        let wide = NSRect(x: standard.minX - 60, y: standard.minY, width: standard.width + 60, height: standard.height)
        panel.view.onResize(wide)
        panel.view.onResized(standard.size)
        XCTAssertEqual(panel.frame, wide)
        XCTAssertEqual(defaults.object(forKey: PanelWindow.widthKey) as? Double, 700)
        XCTAssertNil(defaults.object(forKey: PanelWindow.heightKey))

        // It opens maximized again, and then goes to its usual place.
        panel.toggleMaximized()
        panel.close()
        panel.open(at: nil, on: screen)
        XCTAssertEqual(panel.frame, visible)
        panel.toggleMaximized()
        XCTAssertEqual(panel.frame, PanelWindow.frame(anchor: nil, visible: visible, size: NSSize(width: 700, height: PanelScene.size.height)))
        XCTAssertFalse(defaults.bool(forKey: PanelWindow.maximizedKey))
        panel.close()

        // Damaged or far too large settings do no harm.
        defaults.set("x", forKey: PanelWindow.widthKey)
        defaults.set(1e9, forKey: PanelWindow.heightKey)
        panel.open(at: nil, on: screen)
        XCTAssertEqual(panel.frame.width, PanelScene.size.width)
        XCTAssertTrue(visible.contains(panel.frame))
        XCTAssertEqual(defaults.double(forKey: PanelWindow.heightKey), 1e9)
    }
}
