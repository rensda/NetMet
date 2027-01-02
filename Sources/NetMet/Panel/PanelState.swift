import AppKit
import NetMetCore

/// The tabs of the panel. Their order follows the segments of the display.
enum PanelDevice: String, CaseIterable {
    case network, disk, cpu, gpu, memory, cooling, power

    var title: String {
        let title: String = switch self {
        case .network: "Netzwerk"
        case .disk: "Festplatte"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "RAM"
        case .cooling: "Kühlung"
        case .power: "Strom"
        }
        return tr(title)
    }

    var icon: Icon {
        switch self {
        case .network: .net
        case .disk: .disk
        case .cpu: .cpu
        case .gpu: .gpu
        case .memory: .memory
        case .cooling: .fan
        case .power: .bolt
        }
    }

    var segment: Segment {
        switch self {
        case .network: .network
        case .disk: .disk
        case .cpu: .cpu
        case .gpu: .gpu
        case .memory: .memory
        case .cooling: .fans
        case .power: .power
        }
    }
}

/// The pages behind the tools at the bottom. They take the place of the chart.
enum PanelPage: String, CaseIterable {
    case look, units, overlay, system

    var title: String {
        let title: String = switch self {
        case .look: "Aussehen"
        case .units: "Einheiten"
        case .overlay: "Overlay"
        case .system: "System"
        }
        return tr(title)
    }

    var icon: PanelIcon {
        switch self {
        case .look: .palette
        case .units: .ruler
        case .overlay: .pictureInPicture
        case .system: .settings
        }
    }
}

/// A list that drops down from the text in front of it.
enum PanelList: String {
    case timeRange, refreshRate, bandwidthUnit

    var choices: [PanelChoice] {
        switch self {
        case .timeRange: TimeRange.allCases.map { .timeRange($0) }
        case .refreshRate: RefreshRate.allCases.map { .refreshRate($0) }
        case .bandwidthUnit: BandwidthUnit.allCases.map { .bandwidthUnit($0) }
        }
    }

    /// For VoiceOver.
    var name: String {
        let name: String = switch self {
        case .timeRange: "Zeitraum"
        case .refreshRate: "Aktualisierung"
        case .bandwidthUnit: "Einheit"
        }
        return tr(name)
    }

    var width: CGFloat { self == .timeRange ? 160 : 304 }
}

/// One setting with its new value.
enum PanelChoice: Equatable {
    case design(Design), icons(IconSet), layout(Layout), graph(GraphStyle), colors(ColorScheme)
    case font(FontStyle), size(FontSize), weight(FontWeight)
    case bandwidthUnit(BandwidthUnit), temperatureUnit(TemperatureUnit), videoMemoryUnit(VideoMemoryUnit), refreshRate(RefreshRate), timeRange(TimeRange)
    case cpuView(CPUView), networkView(NetworkView), diskView(DiskView)
    case language(LanguageChoice)

    private var value: any MenuChoice {
        switch self {
        case .design(let value): value
        case .icons(let value): value
        case .layout(let value): value
        case .graph(let value): value
        case .colors(let value): value
        case .font(let value): value
        case .size(let value): value
        case .weight(let value): value
        case .bandwidthUnit(let value): value
        case .temperatureUnit(let value): value
        case .videoMemoryUnit(let value): value
        case .refreshRate(let value): value
        case .timeRange(let value): value
        case .cpuView(let value): value
        case .networkView(let value): value
        case .diskView(let value): value
        case .language(let value): value
        }
    }

    /// In the language of NetMet.
    var title: String { tr(value.title) }

    /// Without the addition in parentheses, which the panel shows in gray or leaves out.
    var name: String { title.components(separatedBy: " (").first ?? title }

    /// What is in the parentheses.
    var detail: String? {
        guard title.hasSuffix(")"), let start = title.range(of: " (") else { return nil }
        return String(title[start.upperBound...].dropLast())
    }

    /// Tells the choice from all others.
    var id: String { Self.id(of: value) }

    func save() { Self.save(value) }

    private static func id<Choice: MenuChoice>(of choice: Choice) -> String { "\(Choice.defaultsKey).\(choice.rawValue)" }
    private static func save<Choice: MenuChoice>(_ choice: Choice) { Choice.current = choice }
}

/// Everything that a click in the panel can do.
enum PanelAction: Equatable {
    // The panel does these itself. The others only have to know that something else is visible now.
    case show(PanelDevice), toggle(PanelPage), open(PanelList), editFanName(String), toggleHiddenFans

    case choose(PanelChoice)
    case toggleSection(Section), toggleAdapter(String), toggleDisk(String), toggleFan(String)
    /// The ID of the fan and its new name, which can be empty.
    case renameFan(String, String)
    /// Hides a fan or brings it back.
    case hideFan(String)
    case toggleOverlay, setTransparency(Double), chooseShortcut, endRecording
    /// The values of the overlay. Resetting them makes it follow the menu bar again.
    case toggleOverlaySection(Section), resetOverlaySections
    /// `isFinal` is false while the mouse still holds the tab.
    case setOrder(SegmentOrder, isFinal: Bool), resetOrder
    case exportHistory
    case toggleLoginItem, update, togglePinned, toggleMaximized, quit
}

/// The settings that the panel shows.
struct PanelSettings: Equatable {
    var design = Design.current
    var icons = IconSet.current
    var layout = Layout.current
    var graph = GraphStyle.current
    var colors = ColorScheme.current
    var font = FontStyle.current
    var size = FontSize.current
    var weight = FontWeight.current
    var bandwidthUnit = BandwidthUnit.current
    var temperatureUnit = TemperatureUnit.current
    var videoMemoryUnit = VideoMemoryUnit.current
    var refreshRate = RefreshRate.current
    var timeRange = TimeRange.current
    var cpuView = CPUView.current
    var networkView = NetworkView.current
    var diskView = DiskView.current
    var language = LanguageChoice.current
    var sections = Section.visible()
    var fans = FanSettings(defaults: .standard)

    func contains(_ choice: PanelChoice) -> Bool {
        switch choice {
        case .design(let value): value == design
        case .icons(let value): value == icons
        case .layout(let value): value == layout
        case .graph(let value): value == graph
        case .colors(let value): value == colors
        case .font(let value): value == font
        case .size(let value): value == size
        // Few fonts have every weight. The one in use is marked.
        case .weight(let value): value == font.available(weight)
        case .bandwidthUnit(let value): value == bandwidthUnit
        case .temperatureUnit(let value): value == temperatureUnit
        case .videoMemoryUnit(let value): value == videoMemoryUnit
        case .refreshRate(let value): value == refreshRate
        case .timeRange(let value): value == timeRange
        case .cpuView(let value): value == cpuView
        case .networkView(let value): value == networkView
        case .diskView(let value): value == diskView
        case .language(let value): value == language
        }
    }
}

/// A network adapter, a disk or a fan that can be switched on and off.
struct PanelSource: Equatable {
    var id: String
    var name: String
    var detail: String?
    var isOn = true
    /// Adapters without a connection are not in the title of the chart.
    var isConnected = true
    var canToggle = true
    /// Only for fans. Hidden ones have no switch.
    var isHidden = false

    /// Some names from macOS already contain the ID, such as "Ethernet Adapter (en3)".
    static func adapter(_ id: String, name: String?, isOn: Bool, isConnected: Bool) -> PanelSource {
        guard let name else { return PanelSource(id: id, name: id, isOn: isOn, isConnected: isConnected) }
        let short = name.replacingOccurrences(of: " (\(id))", with: "")
        return PanelSource(id: id, name: short, detail: short.contains(id) ? nil : id, isOn: isOn, isConnected: isConnected)
    }

    static func disk(_ id: String, name: DiskName, isOn: Bool) -> PanelSource {
        PanelSource(id: id, name: name.product, detail: name.places.isEmpty ? nil : name.places.joined(separator: ", "), isOn: isOn)
    }

    var title: String { detail.map { "\(name) (\($0))" } ?? name }
}

/// A tab that the mouse holds.
struct PanelDrag: Equatable {
    var device: PanelDevice
    /// The left edge of the tab.
    var left: CGFloat

    /// The place that the tab is closest to. All tabs are equally wide.
    static func target(left: CGFloat, count: Int, width: CGFloat) -> Int {
        guard count > 0, width > 0 else { return 0 }
        return max(0, min(count - 1, Int((left * CGFloat(count) / width).rounded())))
    }
}

/// A number and its unit, which the panel shows in different fonts.
struct PanelValue: Equatable {
    var number: String
    var unit = ""
    var heat = DesignImage.Heat.calm

    static let missing = PanelValue(number: "–")

    init(number: String, unit: String = "", heat: DesignImage.Heat = .calm) {
        self.number = number
        self.unit = unit
        self.heat = heat
    }

    /// `text` is a number and its unit with a space in between.
    init(_ text: String, heat: DesignImage.Heat = .calm) {
        let parts = text.split(separator: " ", maxSplits: 1)
        self.init(number: String(parts.first ?? ""), unit: parts.count > 1 ? String(parts[1]) : "", heat: heat)
    }

    var isMissing: Bool { self == .missing }
    var text: String { isMissing ? tr("kein Messwert") : unit.isEmpty ? number : "\(number) \(unit)" }
}

/// Everything that the panel shows, and how.
struct PanelState {
    // MARK: From NetMet

    var locale = Locale.current
    var readings = Readings()
    /// What the charts show, see `PanelHistory.shown`.
    var history = PanelHistory()
    var settings = PanelSettings()
    var order = SegmentOrder()
    var adapters: [PanelSource] = []
    /// What macOS has counted so far and how fast the connections are, by the ID of the adapter.
    var linkCounters: [String: LinkCounters] = [:]
    var linkSpeeds: [String: LinkSpeed] = [:]
    var disks: [PanelSource] = []
    /// Such as "Apple M3 Pro".
    var chip = ""
    var isOverlayOn = false
    var transparency = Overlay.standardTransparency
    /// What the overlay shows, and whether the user has chosen it. Otherwise it is the same as in the menu bar.
    var overlaySections = Section.visible()
    var hasOwnOverlaySections = false
    /// The keys that switch the overlay, if there are any.
    var shortcut: String?
    /// While the panel waits for the keys of a new shortcut: what the button shows and what is below the title.
    struct Recording: Equatable {
        var keys: String
        var hint: String
    }
    var recording: Recording?
    /// What became of the keys that were just chosen.
    var shortcutHint: String?
    var startsAtLogin = false
    /// Whether the login item was switched off in System Settings.
    var needsApproval = false
    var version = "0.0.0"
    /// Only release builds can.
    var canUpdate = false
    /// Version of an update that waits to be installed.
    var pendingUpdate: String?
    /// Only needed on the page about the look.
    var previews: [Design: NSImage] = [:]
    /// The display as the overlay shows it. Only needed on its page.
    var display: NSImage?

    // MARK: From the panel itself

    /// As large as the user wants it, or as the screen allows.
    var size = PanelScene.size
    /// Fills the screen. Then no edge can be dragged.
    var isMaximized = false
    /// Stays open when the user turns to something else, and can be moved.
    var isPinned = false
    /// The corner with the visible grip.
    var grip: PanelEdges = [.bottom, .right]
    var device = PanelDevice.network
    /// Nil as long as the chart is visible.
    var page: PanelPage?
    var list: PanelList?
    /// Items by their ID, see `PanelItem`.
    var hovered: String?
    var pressed: String?
    var focused: String?
    /// Only keys show the focus.
    var showsFocus = false
    /// The mouse over the chart.
    var mouse: NSPoint?
    var drag: PanelDrag?
    /// A fan whose name is being edited, and what is in the field. Until something is typed, it is the old name, which is selected.
    struct Renaming: Equatable {
        var id: String
        var text: String
        var isOld = true
    }
    var renaming: Renaming?
    /// Whether the page of the fans also shows the hidden ones.
    var showsHiddenFans = false
    /// Where the tabs are that slide to their new place.
    var tabPositions: [PanelDevice: CGFloat] = [:]
    /// How far the part between tabs and tools has scrolled, and the list of adapters or disks in it.
    var scroll: CGFloat = 0
    var sourceScroll: CGFloat = 0
    /// Where the names of the curves stand, see `PanelChart.labels`.
    var labels: [PanelDevice: [CGFloat]] = [:]
}

extension PanelState {
    /// From left to right. Fans and power only if this Mac has or measures them.
    var devices: [PanelDevice] {
        let devices = PanelDevice.allCases.filter { device in
            switch device {
            // With all of them hidden, this is the way to bring them back.
            case .cooling: !readings.fans.isEmpty
            case .power: history.reported.contains(.power)
            default: true
            }
        }
        return order.sorted(devices) { [$0.segment] }
    }

    /// The order after a tab was moved.
    func order(moving device: PanelDevice, to place: Int) -> SegmentOrder {
        let devices = devices
        guard let index = devices.firstIndex(of: device) else { return order }
        return order.moving(from: index, to: place, in: devices.map { [$0.segment] })
    }

    /// Whether the cores take the place of the big chart.
    var showsCores: Bool { page == nil && device == .cpu && settings.cpuView == .cores }

    /// Whether any drive tells about its condition.
    var hasHealth: Bool { readings.drives.contains(where: \.hasValues) }

    /// Whether the condition of the drives takes the place of the big chart.
    var showsHealth: Bool { page == nil && device == .disk && settings.diskView == .health && hasHealth }

    var layout: PanelLayout {
        let sources = switch device {
        case .network: adapters.count
        case .disk: disks.count
        default: 0
        }
        return PanelLayout(size: size, sources: sources)
    }

    /// How far the list of adapters, disks or fans can scroll.
    var sourceScrollLimit: CGFloat { device == .cooling ? cooling.scrollLimit : layout.sourceScrollLimit }

    // MARK: Values

    func rate(_ bytesPerSecond: Double?, _ unit: BandwidthUnit) -> PanelValue {
        guard let bytesPerSecond else { return .missing }
        return PanelValue(RateFormatter.string(bytesPerSecond, peak: 0, unit: unit.unit, step: unit.step, locale: locale))
    }

    func percent(_ share: Double?) -> PanelValue {
        share.map { PanelValue(PercentFormatter.string($0)) } ?? .missing
    }

    func temperature(_ celsius: Double?) -> PanelValue {
        celsius.map { PanelValue(TemperatureFormatter.string($0, unit: settings.temperatureUnit), heat: DesignImage.Heat(celsius: $0)) } ?? .missing
    }

    func gigabytes(_ bytes: Double?) -> PanelValue {
        bytes.map { PanelValue(GigabyteFormatter.string(UInt64(max(0, $0)), locale: locale)) } ?? .missing
    }

    func terabytes(_ bytes: UInt64?) -> PanelValue {
        bytes.map { PanelValue(TerabyteFormatter.string($0, locale: locale)) } ?? .missing
    }

    func watts(_ watts: Double?) -> PanelValue {
        watts.map { PanelValue(WattFormatter.string($0, locale: locale)) } ?? .missing
    }

    func speed(_ rpm: Double?) -> PanelValue {
        guard let rpm else { return .missing }
        return rpm < Fan.slowest ? PanelValue(number: StatusImage.standstill) : PanelValue(RPMFormatter.string(rpm, locale: locale))
    }

    /// Without a decimal if it is a whole number, such as "18 GB".
    func size(_ bytes: UInt64) -> String {
        let value = Double(bytes) / Double(1 << 30)
        return PanelAxis.text(value.rounded(), locale: locale) == PanelAxis.text((value * 10).rounded() / 10, locale: locale)
            ? "\(Int(value.rounded())) GB" : gigabytes(Double(bytes)).text
    }

    func videoMemory(share: Double?) -> PanelValue {
        switch settings.videoMemoryUnit {
        case .percent: percent(share)
        case .gigabytes: gigabytes(share.flatMap { share in readings.gpu?.memory.map { share * Double($0.total) } })
        }
    }

    /// What is on the tab of a device.
    func summary(of device: PanelDevice) -> [PanelValue] {
        let latest = history.samples.last
        func degrees(_ celsius: Double?) -> PanelValue {
            var value = temperature(celsius)
            if !value.isMissing { value = PanelValue(number: value.number + "°", heat: value.heat) }
            return value
        }
        switch device {
        case .network:
            let isSum = settings.layout == .combined
            var value = rate(isSum ? latest?.network?.total : latest?.network?.download, settings.bandwidthUnit)
            if !value.isMissing { value.number = (isSum ? "↕ " : "↓ ") + value.number }
            return [value]
        case .disk:
            return [rate(latest?.disk?.total, .automaticBytes)]
        case .cpu:
            return [percent(readings.cpu)] + (history.reported.contains(.cpuTemperature) ? [degrees(readings.temperatures.cpu)] : [])
        case .gpu:
            return [percent(readings.gpu?.load)] + (history.reported.contains(.gpuTemperature) ? [degrees(readings.temperatures.gpu)] : [])
        case .memory:
            return [percent(readings.memory?.share)]
        case .cooling:
            let temperatures = history.reported.contains(.cpuTemperature) ? [degrees(readings.temperatures.cpu)] : []
            var speed = speed(availableFans.first?.rpm)
            // Next to the temperature there is no space for it.
            if !temperatures.isEmpty { speed.unit = "" }
            return temperatures + [speed]
        case .power:
            return [watts(readings.power?.system)]
        }
    }

    /// A line in the column with the current values.
    struct Line: Equatable {
        /// In German, because the ID of the line must not depend on the language.
        var name: String
        /// Nil if the name says it all.
        var value: PanelValue?
        /// Shown instead of the unit.
        var addition: String?
    }

    /// The current values of a device. Those that this Mac never reports are left out.
    func lines(of device: PanelDevice) -> [Line] {
        let latest = history.samples.last
        let reported = history.reported
        switch device {
        case .network:
            if settings.layout == .combined { return [Line(name: "Summe", value: rate(latest?.network?.total, settings.bandwidthUnit))] }
            return [Line(name: "Upload", value: rate(latest?.network?.upload, settings.bandwidthUnit)),
                    Line(name: "Download", value: rate(latest?.network?.download, settings.bandwidthUnit))]
        case .disk:
            return [Line(name: "Liest", value: rate(latest?.disk?.download, .automaticBytes)),
                    Line(name: "Schreibt", value: rate(latest?.disk?.upload, .automaticBytes))]
        case .cpu:
            return [Line(name: "Auslastung", value: percent(readings.cpu))]
                + (reported.contains(.cpuTemperature) ? [Line(name: "Temperatur", value: temperature(readings.temperatures.cpu))] : [])
        case .gpu:
            var lines = [Line(name: "Auslastung", value: percent(readings.gpu?.load))]
            if reported.contains(.gpuTemperature) { lines.append(Line(name: "Temperatur", value: temperature(readings.temperatures.gpu))) }
            if reported.contains(.videoMemory) {
                let memory = readings.gpu?.memory
                // Apple Silicon shares the memory between CPU and GPU.
                let total = settings.videoMemoryUnit == .gigabytes ? memory.map { tr("von {}", size($0.total)) } : nil
                lines.append(Line(name: "VRAM", value: videoMemory(share: memory?.share), addition: total))
            }
            return lines
        case .memory:
            let memory = readings.memory
            return [Line(name: "Auslastung", value: percent(memory?.share)),
                    Line(name: "Belegt", value: gigabytes(memory.map { Double($0.used) }), addition: memory.map { tr("von {}", size($0.total)) }),
                    Line(name: "Frei", value: gigabytes(memory.map { Double($0.total) - Double($0.used) }))]
        case .cooling:
            // They are next to their curves.
            return []
        case .power:
            let power = readings.power
            var lines = [Line(name: "Verbrauch", value: watts(power?.system))]
            guard let power, power.isConnected else { return lines }
            lines.append(Line(name: "Netzteil", value: watts(power.input), addition: power.adapterRating.map { tr("von {} W", $0) }))
            if let battery = power.battery {
                lines.append(battery > 0.05 ? Line(name: "Akku lädt mit", value: watts(battery))
                    : battery < -0.05 ? Line(name: "Akku gibt ab", value: watts(-battery)) : Line(name: "Akku lädt nicht"))
            }
            return lines
        }
    }

    /// The condition of the battery. Empty on a Mac without one.
    var batteryLines: [Line] {
        guard let battery = readings.power?.condition else { return [] }
        /// Hours and minutes, such as "3:42 Std.".
        func duration(_ minutes: Int?) -> PanelValue {
            minutes.map { PanelValue(number: String(format: "%d:%02d", $0 / 60, $0 % 60), unit: tr("Std.")) } ?? .missing
        }
        var lines: [Line] = []
        switch battery.time {
        case .left(let minutes): lines.append(Line(name: "Restlaufzeit", value: duration(minutes)))
        case .untilFull(let minutes): lines.append(Line(name: "Voll in", value: duration(minutes)))
        case nil: break
        }
        return lines + [Line(name: "Zustand", value: percent(battery.wear.capacity)),
                        Line(name: "Ladezyklen", value: battery.wear.cycles.map { PanelValue(number: String($0)) } ?? .missing)]
    }

    /// Next to the title of the chart.
    func subtitle(of device: PanelDevice) -> String {
        func names(_ names: [String], many: String) -> String {
            switch names.count {
            case 0, 1: names.first ?? ""
            case 2: tr("{} und {}", names[0], names[1])
            default: tr(many, names.count)
            }
        }
        switch device {
        case .network:
            let on = adapters.filter(\.isOn)
            guard !on.isEmpty else { return tr("Kein Netzwerkadapter eingeschaltet") }
            let connected = on.filter(\.isConnected)
            return connected.isEmpty ? tr("Kein Netzwerkadapter verbunden") : names(connected.map(\.name), many: "{} Netzwerkadapter")
        case .disk:
            guard !disks.isEmpty else { return tr("Keine Festplatte gefunden") }
            let on = disks.filter(\.isOn)
            return on.isEmpty ? tr("Keine Festplatte eingeschaltet") : names(on.map { $0.detail ?? $0.name }, many: "{} Festplatten")
        case .cpu:
            return ""
        case .gpu:
            return chip
        case .memory:
            return readings.memory.map { size($0.total) } ?? ""
        case .cooling:
            return tr(history.reported.isDisjoint(with: [.cpuTemperature, .gpuTemperature, .driveTemperature]) ? "Drehzahl" : "Temperatur und Drehzahl")
        case .power:
            return tr(readings.power?.system == nil ? "gerade kein Messwert" : "Verbrauch")
        }
    }

    /// The last value of the display stays on, or there would be nothing left to click.
    func canToggle(_ section: Section) -> Bool { settings.sections != [section] }
    func canToggleInOverlay(_ section: Section) -> Bool { overlaySections != [section] }

    var availableFans: [Fan] { settings.fans.available(readings.fans) }
    var hiddenFans: [Fan] { readings.fans.filter { settings.fans.hidden.contains($0.id) } }
    /// The rows of their page.
    var listedFans: [Fan] { availableFans + (showsHiddenFans ? hiddenFans : []) }

    /// The rows with their switches for the display.
    var fanSources: [PanelSource] {
        let shown = settings.sections.contains(.fans) ? settings.fans.visible(readings.fans).map(\.id) : []
        return listedFans.map { fan in
            PanelSource(id: fan.id, name: settings.fans.name(of: fan), isOn: shown.contains(fan.id), canToggle: shown != [fan.id] || canToggle(.fans),
                        isHidden: settings.fans.hidden.contains(fan.id))
        }
    }

    func isEnabled(_ choice: PanelChoice) -> Bool {
        switch choice {
        // This design has a curve behind every device instead.
        case .graph: settings.design != .tiles
        case .icons: settings.design != .text
        case .weight(let weight): settings.font.has(weight)
        default: true
        }
    }
}
