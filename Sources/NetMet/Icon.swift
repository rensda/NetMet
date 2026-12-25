import AppKit

/// Line icons on a grid of 24 by 24 with the origin at the top left. CPU and GPU are from Tabler Icons (MIT license),
/// memory, bolt and plug from Lucide (ISC license).
enum Icon: CaseIterable {
    case disk, cpu, gpu, memory, bolt, plug, up, down, both

    private static let grid: CGFloat = 24

    /// Absolute coordinates, only with the commands M, L, C and Z.
    private var outline: String {
        switch self {
        case .disk: "M6.3 2 L17.7 2 C18.44 2 19.15 2.29 19.68 2.82 C20.21 3.35 20.5 4.06 20.5 4.8 L20.5 19.2 C20.5 19.94 20.21 20.65 19.68 21.18 C19.15 21.71 18.44 22 17.7 22 L6.3 22 C5.56 22 4.85 21.71 4.32 21.18 C3.79 20.65 3.5 19.94 3.5 19.2 L3.5 4.8 C3.5 4.06 3.79 3.35 4.32 2.82 C4.85 2.29 5.56 2 6.3 2 Z M7.5 6.5 L16.5 6.5 M7.5 10 L12.5 10 M7.8 18.5 L7.8 16.5 M10.6 18.5 L10.6 16.5 M13.4 18.5 L13.4 16.5 M16.2 18.5 L16.2 16.5"
        case .cpu: "M5 6 C5 5.45 5.45 5 6 5 L18 5 C18.55 5 19 5.45 19 6 L19 18 C19 18.55 18.55 19 18 19 L6 19 C5.45 19 5 18.55 5 18 L5 6 M9 9 L15 9 L15 15 L9 15 L9 9 M3 10 L5 10 M3 14 L5 14 M10 3 L10 5 M14 3 L14 5 M21 10 L19 10 M21 14 L19 14 M14 21 L14 19 M10 21 L10 19"
        case .gpu: "M3 4 L3 18 M3 6 L20 6 C20.55 6 21 6.45 21 7 L21 15 C21 15.55 20.55 16 20 16 L3 16 M9 13 C10.1 13 11 12.1 11 11 C11 9.9 10.1 9 9 9 C7.9 9 7 9.9 7 11 C7 12.1 7.9 13 9 13 M15 9 L15 13 M18 9 L18 13 M7 16 L7 19 L15 19 L15 16"
        case .memory: "M12 12 L12 10 M12 18 L12 16 M16 12 L16 10 M16 18 L16 16 M2 11 L3.5 11 M20 18 L20 16 M20.5 11 L22 11 M4 18 L4 16 M8 12 L8 10 M8 18 L8 16 M4 6 L20 6 C21.1 6 22 6.9 22 8 L22 14 C22 15.1 21.1 16 20 16 L4 16 C2.9 16 2 15.1 2 14 L2 8 C2 6.9 2.9 6 4 6 Z"
        case .bolt: "M15.91 4 C16.15 3.34 15.89 2.61 15.3 2.23 C14.71 1.86 13.94 1.94 13.44 2.44 L4.44 11.44 C4.01 11.87 3.88 12.51 4.11 13.07 C4.35 13.63 4.89 14 5.5 14 L9.5 14 C9.66 14 9.82 14.08 9.91 14.21 C10 14.34 10.03 14.51 9.97 14.67 L8.09 20 C7.85 20.66 8.11 21.39 8.7 21.77 C9.29 22.14 10.07 22.06 10.56 21.56 L19.56 12.56 C19.99 12.13 20.12 11.49 19.89 10.93 C19.65 10.37 19.11 10 18.5 10 L14.5 10 C14.34 10 14.19 9.92 14.09 9.79 C14 9.66 13.98 9.49 14.03 9.33 Z"
        case .plug: "M12 22 L12 17 M15 8 L15 2 M17 8 C17.55 8 18 8.45 18 9 L18 13 C18 15.21 16.21 17 14 17 L10 17 C7.79 17 6 15.21 6 13 L6 9 C6 8.45 6.45 8 7 8 Z M9 8 L9 2"
        case .up: "M12 20 L12 4 M6 10 L12 4 L18 10"
        case .down: "M12 4 L12 20 M6 14 L12 20 L18 14"
        case .both: "M12 21 L12 3 M7 8 L12 3 L17 8 M7 16 L12 21 L17 16"
        }
    }

    func path(in rect: NSRect) -> NSBezierPath {
        let scale = rect.width / Self.grid
        let path = NSBezierPath()
        path.lineWidth = (self == .disk ? 1.6 : 2) * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        var command: Character = "M"
        var numbers: [CGFloat] = []
        func point(_ index: Int) -> NSPoint {
            NSPoint(x: rect.minX + numbers[index] * scale, y: rect.maxY - numbers[index + 1] * scale)
        }
        for token in outline.split(separator: " ") {
            if let first = token.first, first.isLetter {
                command = first
                numbers = []
            }
            if command == "Z" {
                path.close()
                continue
            }
            numbers.append(CGFloat(Double(token.drop(while: \.isLetter)) ?? 0))
            switch (command, numbers.count) {
            case ("M", 2): path.move(to: point(0))
            case ("L", 2): path.line(to: point(0))
            case ("C", 6): path.curve(to: point(4), controlPoint1: point(0), controlPoint2: point(2))
            default: break
            }
        }
        return path
    }

    func draw(in rect: NSRect, color: NSColor) {
        color.setStroke()
        path(in: rect).stroke()
    }
}
