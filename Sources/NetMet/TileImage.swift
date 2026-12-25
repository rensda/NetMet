import AppKit
import NetMetCore

/// The menu bar image with one tile per device: its icon, its values and behind them the curve of the last refreshes.
struct TileImage {
    let look: StatusImage

    private static let height = StatusImage.height
    private static let tileGap: CGFloat = 3
    private static let iconGap: CGFloat = 3.5
    private static let cellGap: CGFloat = 3
    /// Below these peaks in bytes per second the curves stop scaling up, so idle traffic stays flat.
    private static let minimumNetworkScale = 12_500.0
    private static let minimumDiskScale = 1_000_000.0

    struct Cell {
        var icon: Icon?
        var number: String
        var unit: String
        /// All units that can appear, so that the width never changes.
        var units: [String]
        var hasDecimals = false
        var color = TileImage.textColor
    }

    struct Tile {
        var icon: Icon?
        /// Whether the icon is small and above the values instead of next to them.
        var isStacked = false
        /// From top to bottom.
        var rows: [[Cell]]
        /// Whether the text uses the height of both lines.
        var isLarge = false
        /// From 0 to 1, oldest first.
        var curve: [Double] = []
        /// Without a color, the tile has neither background nor curve.
        var color: NSColor?
    }

    func make() -> NSImage {
        var x: CGFloat = 0
        var placed: [(tile: Tile, x: CGFloat, width: CGFloat)] = []
        for tile in tiles {
            let width = width(of: tile)
            placed.append((tile, x, width))
            x += width + Self.tileGap
        }
        let end = x - Self.tileGap
        // Not a template, or macOS would remove the colors. All colors adapt to the menu bar when they are drawn.
        return NSImage(size: NSSize(width: end + (look.badge ? 8 : 0), height: Self.height), flipped: false) { _ in
            for (tile, x, width) in placed {
                draw(tile, in: NSRect(x: x, y: 0, width: width, height: Self.height))
            }
            if look.badge {
                (look.colors == .automatic ? Self.textColor : look.colors.primary).setFill()
                NSBezierPath(ovalIn: NSRect(x: end + 3, y: Self.height / 2 - 2.5, width: 5, height: 5)).fill()
            }
            return true
        }
    }

    // MARK: Colors

    static let textColor = NSColor.adapting(light: 0x1A1A1A, dark: 0xFFFFFF)
    static let warmColor = NSColor.adapting(light: 0xB45300, dark: 0xFFB43D)
    static let hotColor = NSColor.adapting(light: 0xC42B1C, dark: 0xFF6B60)

    static func color(celsius: Double?) -> NSColor {
        switch (celsius ?? 0).rounded() {
        case 90...: hotColor
        case 80...: warmColor
        default: textColor
        }
    }

    private func color(_ automatic: NSColor, _ chosen: NSColor) -> NSColor {
        look.colors == .automatic ? automatic : chosen
    }

    // MARK: Content

    var tiles: [Tile] {
        let readings = look.readings
        let (primary, secondary) = (look.colors.primary, look.colors.secondary)
        func shows(_ section: Section) -> Bool { look.sections.contains(section) }
        var tiles: [Tile] = []

        if shows(.network) {
            func row(_ icon: Icon, _ value: (Rate) -> Double) -> [Cell] {
                [cell(readings.history.text(value, unit: .bits), icon: icon, units: ["kbit/s", "Mbit/s", "Gbit/s"], hasDecimals: true)]
            }
            let rows = look.layout == .combined ? [row(.both, \.total)] : [row(.up, \.upload), row(.down, \.download)]
            tiles.append(tile(rows: rows, curve: curve(readings.history, minimum: Self.minimumNetworkScale),
                              color: color(NSColor.adapting(light: 0x007D8A, dark: 0x3FD9E0), primary)))
        }

        if shows(.disk) {
            func row(_ icon: Icon, _ value: (Rate) -> Double) -> [Cell] {
                [cell(readings.diskHistory.text(value, unit: .bytes), icon: icon, units: ["kB/s", "MB/s", "GB/s"], hasDecimals: true)]
            }
            // Reads count as downloads, but come out of the disk.
            tiles.append(tile(.disk, rows: [row(.up, \.download), row(.down, \.upload)],
                              curve: curve(readings.diskHistory, minimum: Self.minimumDiskScale),
                              color: color(NSColor.adapting(light: 0xB85300, dark: 0xFFA94D), secondary)))
        }

        if shows(.cpu) || shows(.cpuTemperature) {
            var rows: [[Cell]] = []
            if shows(.cpu) { rows.append([percentCell(readings.cpu)]) }
            if shows(.cpuTemperature) { rows.append([temperatureCell(readings.temperatures.cpu)]) }
            tiles.append(tile(.cpu, rows: rows, curve: shows(.cpu) ? readings.loads.cpu.values : [],
                              color: color(NSColor.adapting(light: 0x0067C0, dark: 0x4CC2FF), primary)))
        }

        if shows(.gpu) || shows(.videoMemory) || shows(.gpuTemperature) {
            var cells: [Cell] = []
            if shows(.gpu) { cells.append(percentCell(readings.gpu?.load)) }
            if shows(.gpuTemperature) { cells.append(temperatureCell(readings.temperatures.gpu)) }
            // The video memory takes the second row, so the other two share the first one.
            var rows = shows(.videoMemory) && !cells.isEmpty ? [cells] : cells.map { [$0] }
            if shows(.videoMemory) { rows.append([videoMemoryCell]) }
            let curve = shows(.gpu) ? readings.loads.gpu.values : shows(.videoMemory) ? readings.loads.videoMemory.values : []
            tiles.append(tile(.gpu, rows: rows, curve: curve, color: color(NSColor.adapting(light: 0x0F7B0F, dark: 0x5FD97A), secondary)))
        }

        if shows(.memory) {
            tiles.append(Tile(icon: .memory, isStacked: true, rows: [[percentCell(readings.memory?.share)]], curve: readings.loads.memory.values,
                              color: color(NSColor.adapting(light: 0x8A2BC2, dark: 0xC896FF), primary)))
        }

        if shows(.power) {
            var rows = [[cell(look.watts(readings.power?.system), icon: .bolt, units: ["W"], hasDecimals: true)]]
            if let power = readings.power, power.isConnected {
                rows.append([cell(look.watts(power.input), icon: .plug, units: ["W"], hasDecimals: true)])
            }
            // Always small, so that plugging in the cable does not resize the text.
            tiles.append(Tile(rows: rows))
        }
        return tiles
    }

    private func tile(_ icon: Icon? = nil, rows: [[Cell]], curve: [Double], color: NSColor) -> Tile {
        Tile(icon: icon, rows: rows, isLarge: rows.count == 1, curve: curve, color: color)
    }

    /// `text` is a number and its unit with a space in between.
    private func cell(_ text: String, icon: Icon? = nil, units: [String], hasDecimals: Bool = false) -> Cell {
        let parts = text.split(separator: " ")
        return Cell(icon: icon, number: String(parts.first ?? ""), unit: String(parts.last ?? ""), units: units, hasDecimals: hasDecimals)
    }

    private func percentCell(_ share: Double?) -> Cell {
        cell(look.percent(share), units: ["%"])
    }

    private var videoMemoryCell: Cell {
        let inGigabytes = look.videoMemoryUnit == .gigabytes
        return cell(look.videoMemory, units: [inGigabytes ? "GB" : "%"], hasDecimals: inGigabytes)
    }

    private func temperatureCell(_ celsius: Double?) -> Cell {
        var cell = cell(look.degrees(celsius), units: ["°"])
        cell.unit = "°"
        cell.color = Self.color(celsius: celsius)
        return cell
    }

    private func curve(_ history: RateHistory, minimum: Double) -> [Double] {
        let totals = history.rates.map(\.total)
        let peak = totals.reduce(minimum, max)
        return totals.map { $0 / peak }
    }

    // MARK: Sizes

    private struct Fonts {
        var number: NSFont
        var unit: NSFont
        /// As large as the number, because the sign itself is tiny.
        var degree: NSFont
        /// The widest digit and decimal separator. Not every font has digits of equal width.
        var digit: CGFloat
        var separator: CGFloat
    }

    private func fonts(_ tile: Tile) -> Fonts {
        let number = look.fittingFont(isLarge: tile.isLarge)
        let weight = [.light, .regular].contains(look.weight) ? look.weight : FontWeight.regular
        return Fonts(number: number, unit: look.font.font(size: number.pointSize * 0.8, weight: weight),
                     degree: look.font.font(size: number.pointSize, weight: weight),
                     digit: (0...9).map { number.width(of: "\($0)") }.max() ?? 0, separator: max(number.width(of: ","), number.width(of: ".")))
    }

    private func rowHeight(_ tile: Tile) -> CGFloat {
        Self.height / (tile.isLarge ? 1 : 2)
    }

    /// Width and height of an icon in a line or on top of one.
    private func iconSize(_ icon: Icon, _ tile: Tile) -> CGFloat {
        let isArrow = [.up, .down, .both].contains(icon)
        return min(look.size.twoLines * (isArrow ? 0.85 : 1.15), rowHeight(tile) - 2 * StatusImage.Line.margin)
    }

    private var largeIconSize: CGFloat { look.size.twoLines * 1.45 }

    private func padding(_ tile: Tile) -> CGFloat { tile.color == nil ? 2 : 5 }

    /// The space for the number, up to "99,9" or "100".
    private func numberWidth(_ cell: Cell, _ fonts: Fonts) -> CGFloat {
        max(3 * fonts.digit + (cell.hasDecimals ? fonts.separator : 0), fonts.number.width(of: cell.number))
    }

    private func unitFont(_ cell: Cell, _ fonts: Fonts) -> NSFont {
        cell.unit == "°" ? fonts.degree : fonts.unit
    }

    private func unitGap(_ cell: Cell, _ fonts: Fonts) -> CGFloat {
        cell.unit == "°" ? 0 : fonts.number.pointSize * 0.14
    }

    private func width(of cell: Cell, _ fonts: Fonts, _ tile: Tile) -> CGFloat {
        let icon = cell.icon.map { iconSize($0, tile) + Self.cellGap } ?? 0
        let unit = cell.units.map { unitFont(cell, fonts).width(of: $0) }.max() ?? 0
        return icon + numberWidth(cell, fonts) + unitGap(cell, fonts) + unit
    }

    private func width(of tile: Tile) -> CGFloat {
        let fonts = fonts(tile)
        let rows = tile.rows.map { row in
            row.map { width(of: $0, fonts, tile) }.reduce(0, +) + CGFloat(row.count - 1) * Self.cellGap
        }
        let text = rows.max() ?? 0
        let content: CGFloat
        if let icon = tile.icon {
            content = tile.isStacked ? max(text, iconSize(icon, tile)) : largeIconSize + Self.iconGap + text
        } else {
            content = text
        }
        return ceil(content + 2 * padding(tile))
    }

    // MARK: Drawing

    private func draw(_ tile: Tile, in rect: NSRect) {
        if let color = tile.color {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).addClip()
            color.withAlphaComponent(0.1).setFill()
            rect.fill()
            drawCurve(tile.curve, color: color, in: rect)
            NSGraphicsContext.restoreGraphicsState()
        }

        let fonts = fonts(tile)
        let height = rowHeight(tile)
        var left = rect.minX + padding(tile)
        var top = rect.midY + height * CGFloat(tile.rows.count) / 2
        if let icon = tile.icon {
            let size = tile.isStacked ? iconSize(icon, tile) : largeIconSize
            if tile.isStacked {
                icon.draw(in: NSRect(x: rect.midX - size / 2, y: rect.maxY - (height + size) / 2, width: size, height: size), color: Self.textColor)
                top = rect.midY
            } else {
                icon.draw(in: NSRect(x: left, y: rect.midY - size / 2, width: size, height: size), color: Self.textColor)
                left += size + Self.iconGap
            }
        }
        for (index, row) in tile.rows.enumerated() {
            let line = NSRect(x: left, y: top - CGFloat(index + 1) * height, width: 0, height: height)
            var x = left
            for cell in row {
                draw(cell, at: x, in: line, fonts, tile)
                x += width(of: cell, fonts, tile) + Self.cellGap
            }
        }
    }

    private func draw(_ cell: Cell, at left: CGFloat, in line: NSRect, _ fonts: Fonts, _ tile: Tile) {
        var x = left
        if let icon = cell.icon {
            let size = iconSize(icon, tile)
            icon.draw(in: NSRect(x: x, y: line.midY - size / 2, width: size, height: size), color: cell.color.withAlphaComponent(0.85))
            x += size + Self.cellGap
        }
        x += numberWidth(cell, fonts)
        let baseline = fonts.number.baseline(in: line)
        fonts.number.draw(cell.number, at: NSPoint(x: x - fonts.number.width(of: cell.number), y: baseline), color: cell.color)
        unitFont(cell, fonts).draw(cell.unit, at: NSPoint(x: x + unitGap(cell, fonts), y: baseline), color: cell.color.withAlphaComponent(0.85))
    }

    /// Newest value on the right.
    private func drawCurve(_ values: [Double], color: NSColor, in rect: NSRect) {
        guard values.count > 1 else { return }
        let step = rect.width / CGFloat(RateHistory.capacity - 1)
        let (bottom, top) = (rect.minY + 1.5, rect.maxY - 3.5)
        let points = values.enumerated().map { index, value in
            NSPoint(x: rect.maxX - CGFloat(values.count - 1 - index) * step, y: bottom + (top - bottom) * CGFloat(value))
        }
        let line = NSBezierPath()
        line.lineWidth = 1
        line.move(to: points[0])
        for (previous, next) in zip(points, points.dropFirst()) {
            let middle = (previous.x + next.x) / 2
            line.curve(to: next, controlPoint1: NSPoint(x: middle, y: previous.y), controlPoint2: NSPoint(x: middle, y: next.y))
        }
        let area = NSBezierPath()
        area.append(line)
        area.line(to: NSPoint(x: rect.maxX, y: rect.minY))
        area.line(to: NSPoint(x: points[0].x, y: rect.minY))
        area.close()
        color.withAlphaComponent(0.26).setFill()
        area.fill()
        color.withAlphaComponent(0.45).setStroke()
        line.stroke()
    }
}

private extension NSColor {
    /// Picks one of two colors, given as 0xRRGGBB, whenever it is drawn.
    static func adapting(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark])
            let value = match == .darkAqua || match == .vibrantDark ? dark : light
            func channel(_ shift: Int) -> CGFloat { CGFloat(value >> shift & 0xFF) / 255 }
            return NSColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: 1)
        }
    }
}
