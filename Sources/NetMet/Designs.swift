import AppKit
import NetMetCore

/// What each design shows, and in which colors.
extension DesignImage {
    /// Below this peak in bytes per second the curve of the disk stops scaling up, so idle traffic stays flat.
    private static let minimumDiskScale = 1_000_000.0

    var style: Style {
        // The designs were drawn with text of 14 points.
        func scaled(_ size: CGFloat) -> CGFloat { (size * look.size.twoLines / 14).rounded() }
        switch look.design {
        case .tiles: return Style(gap: 3, padding: 5, tint: 0.1)
        case .icons, .rings, .text: return Style(gap: scaled(14))
        case .underline: return Style(gap: scaled(13), bottom: 2.5)
        case .segments: return Style(gap: scaled(11))
        case .iconRings: return Style(gap: scaled(9))
        case .iconsAbove: return Style(padding: scaled(8), divider: 0.16, dividerInset: 2)
        case .glass: return Style(padding: scaled(9), divider: 0.15, dividerInset: 4)
        case .colorTiles: return Style(gap: 3, padding: scaled(9), tint: 0.13)
        }
    }

    // MARK: Colors

    static let textColor = NSColor.adapting(light: 0x1A1A1A, dark: 0xFFFFFF)
    static let calmColor = NSColor.adapting(light: 0x12834A, dark: 0x4CD98A)
    static let warmColor = NSColor.adapting(light: 0xB45300, dark: 0xFFB43D)
    static let hotColor = NSColor.adapting(light: 0xC42B1C, dark: 0xFF6B60)

    enum Heat {
        case calm, warm, hot

        init(celsius: Double?) {
            switch (celsius ?? 0).rounded() {
            case 90...: self = .hot
            case 80...: self = .warm
            default: self = .calm
            }
        }
    }

    static func color(celsius: Double?) -> NSColor {
        switch Heat(celsius: celsius) {
        case .hot: hotColor
        case .warm: warmColor
        case .calm: textColor
        }
    }

    enum Device {
        case network, disk, cpu, gpu, memory, cooling

        static let colors: [Device: NSColor] = [
            .network: .adapting(light: 0x007D8A, dark: 0x3FD9E0),
            .disk: .adapting(light: 0xB85300, dark: 0xFFA94D),
            .cpu: .adapting(light: 0x0067C0, dark: 0x4CC2FF),
            .gpu: .adapting(light: 0x0F7B0F, dark: 0x5FD97A),
            .memory: .adapting(light: 0x8A2BC2, dark: 0xC896FF),
            .cooling: .adapting(light: 0xC2255C, dark: 0xFF8FB8),
        ]
    }

    func color(_ device: Device) -> NSColor {
        if look.colors == .automatic { return Device.colors[device] ?? Self.textColor }
        return device == .disk || device == .gpu ? look.colors.secondary : look.colors.primary
    }

    func iconColor(_ device: Device) -> NSColor {
        switch look.design {
        case .tiles: Self.textColor
        // One color for all.
        case .glass: color(.cpu)
        case .colorTiles: color(device)
        default: look.colors == .automatic ? Self.textColor : color(device)
        }
    }

    /// For downloads and for uploads.
    var graphColors: (NSColor, NSColor) {
        let color = iconColor(.network)
        let hasOneColor = look.colors == .automatic || look.design == .glass || look.design == .colorTiles
        return hasOneColor ? (color, color) : (look.colors.primary, look.colors.secondary)
    }

    // MARK: Groups

    var groups: [Group] {
        look.order.sorted([network, disk, cpu, gpu, memory, fans, power].compactMap { $0 }) { [$0.segment] }
    }

    private func shows(_ section: Section) -> Bool { look.sections.contains(section) }

    private func icon(_ icon: Icon, _ device: Device, size: CGFloat = 1.45) -> Element {
        .icon(icon, size: look.size.twoLines * size, color: iconColor(device))
    }

    /// A small icon and below it a value.
    private func above(_ icon: Icon, _ device: Device, _ value: Element) -> Element {
        .column([self.icon(icon, device, size: 1.15), value], isCentered: true)
    }

    private func ring(_ share: Double?, _ device: Device, around icon: Icon) -> Element {
        .ring(share, color: color(device), lineWidth: 1.5, .icon(icon, iconColor(device)))
    }

    private func ring(_ share: Double?, _ device: Device, around value: Value, size: CGFloat = 12) -> Element {
        .ring(share, color: color(device), lineWidth: 1.75, .number(value.number, size: look.size.twoLines * size / 14))
    }

    private var network: Group? {
        guard shows(.network) else { return nil }
        let history = look.readings.history
        func rate(_ icon: Icon, _ value: (Rate) -> Double) -> Element {
            var rate = rateValue(history.text(value, unit: look.bandwidthUnit), icon: icon, units: look.bandwidthUnit.symbols)
            rate.digits = look.bandwidthUnit.digits
            return .value(rate)
        }
        let rates = look.layout == .combined ? [rate(.both, \.total)] : [rate(.up, \.upload), rate(.down, \.download)]
        let content: Element = switch look.design {
        case .tiles: .column(rates, isCentered: false)
        case .iconsAbove: .column([graph, .row(rates, gap: Self.cellGap)], isCentered: true)
        default: .row([graph, .column(rates, isCentered: false)], gap: Self.iconGap)
        }
        return Group(.network, content, color: color(.network), curve: curve(history, minimum: NetworkGraph.minimumScale))
    }

    /// The network graph or, if it is switched off, a globe.
    private var graph: Element {
        if look.graph == .off { return icon(.net, .network, size: look.design == .iconsAbove ? 1.15 : 1.45) }
        let width: CGFloat
        switch look.design {
        case .iconsAbove: return .graph(width: nil)
        case .underline: width = 30
        case .segments: width = 26
        case .iconRings: width = 24
        default: width = 34
        }
        return .graph(width: look.size.twoLines * width / 14)
    }

    private var disk: Group? {
        guard shows(.disk) else { return nil }
        let history = look.readings.diskHistory
        func rate(_ icon: Icon, _ value: (Rate) -> Double) -> Element {
            .value(rateValue(history.text(value, unit: .bytes), icon: icon, units: RateUnit.bytes.symbols))
        }
        // Reads count as downloads, but come out of the disk.
        let rates = [rate(.up, \.download), rate(.down, \.upload)]
        let content: Element = look.design == .iconsAbove ? above(.disk, .disk, .row(rates, gap: Self.cellGap))
            : .row([icon(.disk, .disk), .column(rates, isCentered: false)], gap: Self.iconGap)
        return Group(.disk, content, color: color(.disk), curve: curve(history, minimum: Self.minimumDiskScale))
    }

    /// A load, how it is shown and its last values.
    private struct Usage {
        var load: Load
        var value: Value
        var history: [Double]
    }

    private var cpu: Group? {
        let readings = look.readings
        let load: Usage? = shows(.cpu) ? Usage(load: Load(share: readings.cpu), value: percentValue(readings.cpu), history: readings.loads.cpu.values) : nil
        let temperature = shows(.cpuTemperature) ? temperatureValue(readings.temperatures.cpu) : nil
        return processor(.cpu, .cpu, load: load, temperature: temperature, memory: nil)
    }

    private var gpu: Group? {
        let readings = look.readings
        let share = readings.gpu?.load
        let load: Usage? = shows(.gpu) ? Usage(load: Load(share: share), value: percentValue(share), history: readings.loads.gpu.values) : nil
        let memoryLoad = Load(share: readings.gpu?.memory?.share, isProcessor: false)
        let memory: Usage? = shows(.videoMemory) ? Usage(load: memoryLoad, value: videoMemoryValue, history: readings.loads.videoMemory.values) : nil
        let temperature = shows(.gpuTemperature) ? temperatureValue(readings.temperatures.gpu) : nil
        return processor(.gpu, .gpu, load: load, temperature: temperature, memory: memory)
    }

    private func processor(_ symbol: Icon, _ device: Device, load: Usage?, temperature: Value?, memory: Usage?) -> Group? {
        let values = [load?.value, temperature].compactMap { $0 }.map { Element.value($0) }
        let usages = [load, memory].compactMap { $0 }
        guard !values.isEmpty || memory != nil else { return nil }
        // The video memory takes the second row, so the other two share the first one.
        var rows = memory != nil && !values.isEmpty ? [Element.row(values, gap: Self.cellGap)] : values
        if let memory { rows.append(.value(memory.value)) }
        let column = Element.column(rows, isCentered: false)
        let icon = icon(symbol, device, size: look.design == .tiles ? 1.45 : 1.57)

        let content: Element
        switch look.design {
        case .segments:
            let meters = usages.map { Element.meter($0.load.share) }
            let front = meters.isEmpty ? [icon] : [icon, .row(meters, gap: 1.5)]
            content = .row(front + [column], gap: Self.iconGap)
        case .iconRings:
            let front = load.map { ring($0.load.share, device, around: symbol) } ?? icon
            content = .row([front, column], gap: Self.iconGap)
        case .iconsAbove:
            let small = self.icon(symbol, device, size: 1.15)
            if let memory, !values.isEmpty {
                let top = Element.row([small, .value(memory.value)], gap: Self.iconGap)
                content = .column([top, .row(values, gap: Self.cellGap)], isCentered: true)
            } else {
                content = above(symbol, device, .row(memory != nil ? rows : values, gap: Self.cellGap))
            }
        case .rings:
            var elements: [Element] = []
            if let load { elements.append(ring(load.load.share, device, around: load.value)) }
            if let memory { elements.append(ring(memory.load.share, device, around: memory.value, size: 11)) }
            elements.append(temperature.map { above(symbol, device, .value($0)) } ?? self.icon(symbol, device))
            content = .row(elements, gap: Self.iconGap)
        default:
            content = .row([icon, column], gap: Self.iconGap)
        }
        return Group(device == .cpu ? .cpu : .gpu, content, color: color(device), curve: usages.first?.history ?? [], loads: usages.map(\.load))
    }

    private var memory: Group? {
        guard shows(.memory) else { return nil }
        let share = look.readings.memory?.share
        let number = percentValue(share)
        let value = Element.value(number)
        let content: Element = switch look.design {
        case .tiles, .underline, .iconsAbove, .text: above(.memory, .memory, value)
        case .segments: .row([.meter(share), above(.memory, .memory, value)], gap: Self.iconGap)
        case .iconRings: .row([ring(share, .memory, around: .memory), value], gap: Self.iconGap)
        case .rings: .row([ring(share, .memory, around: number), icon(.memory, .memory, size: 1.29)], gap: Self.iconGap)
        case .icons, .glass, .colorTiles: .row([icon(.memory, .memory), value], gap: Self.iconGap)
        }
        return Group(.memory, content, color: color(.memory), curve: look.readings.loads.memory.values, loads: [Load(share: share, isProcessor: false)])
    }

    /// A single one has a large icon like the other devices. Of several, each has a small one, with two below each other.
    private var fans: Group? {
        guard shows(.fans) else { return nil }
        let fans = look.shownFans
        guard let first = fans.first else { return nil }
        let speeds = look.readings.loads.fans[first.id] ?? []
        let scale = PanelAxis.speed(peak: speeds.max() ?? 0)
        let values = fans.map { Element.value(speedValue($0.rpm, icon: look.design == .iconsAbove || fans.count == 1 ? nil : .fan)) }
        let columns = stride(from: 0, to: values.count, by: 2).map { Element.column(Array(values[$0..<min($0 + 2, values.count)]), isCentered: false) }
        let content: Element = look.design == .iconsAbove ? above(.fan, .cooling, .row(values, gap: 2 * Self.cellGap))
            : .row((fans.count == 1 ? [icon(.fan, .cooling)] : []) + columns, gap: fans.count == 1 ? Self.iconGap : 2 * Self.cellGap)
        return Group(.fans, content, color: color(.cooling), curve: speeds.map { $0 / scale })
    }

    private var power: Group? {
        guard shows(.power) else { return nil }
        func watts(_ icon: Icon, _ watts: Double?) -> Element {
            .value(value(look.watts(watts), icon: icon, units: ["W"], hasDecimals: true))
        }
        var rows = [watts(.bolt, look.readings.power?.system)]
        if let power = look.readings.power, power.isConnected { rows.append(watts(.plug, power.input)) }
        var group = Group(.power, .column(rows, isCentered: false))
        // Always small, so that plugging in the cable does not resize the text.
        group.isLarge = false
        return group
    }

    // MARK: Values

    /// `text` is a number and its unit with a space in between.
    private func value(_ text: String, icon: Icon? = nil, units: [String], hasDecimals: Bool = false) -> Value {
        let parts = text.split(separator: " ")
        return Value(icon: icon, number: String(parts.first ?? ""), unit: String(parts.last ?? ""), units: units, hasDecimals: hasDecimals)
    }

    private func rateValue(_ text: String, icon: Icon, units: [String]) -> Value {
        func short(_ unit: String) -> String {
            switch look.design {
            case .iconRings, .glass: unit.replacingOccurrences(of: "/s", with: "")
            case .iconsAbove: String(unit.prefix(1))
            default: unit
            }
        }
        var value = value(text, icon: icon, units: units.map(short), hasDecimals: true)
        value.unit = short(value.unit)
        return value
    }

    private func percentValue(_ share: Double?) -> Value {
        value(look.percent(share), units: ["%"])
    }

    private var videoMemoryValue: Value {
        let inGigabytes = look.videoMemoryUnit == .gigabytes
        return value(look.videoMemory, units: [inGigabytes ? "GB" : "%"], hasDecimals: inGigabytes)
    }

    private func temperatureValue(_ celsius: Double?) -> Value {
        var value = value(look.degrees(celsius), units: ["°"])
        value.unit = "°"
        value.color = Self.color(celsius: celsius)
        return value
    }

    /// Every digit, because not every font has digits of equal width.
    private static var speedSamples: [String] {
        (1...9).map { String(RPMFormatter.string(Double($0 * 1111)).dropLast(RPMFormatter.unit.count + 1)) } + [StatusImage.standstill]
    }

    /// The design with the shortest units has no space for this one.
    private func speedValue(_ rpm: Double?, icon: Icon?) -> Value {
        let units = look.design == .iconsAbove ? [] : [RPMFormatter.unit]
        var value = value(look.speed(rpm), icon: icon, units: units)
        if units.isEmpty || value.number == StatusImage.standstill { value.unit = "" }
        value.samples = Self.speedSamples
        return value
    }

    private func curve(_ history: RateHistory, minimum: Double) -> [Double] {
        let totals = history.rates.map(\.total)
        let peak = totals.reduce(minimum, max)
        return totals.map { $0 / peak }
    }
}
