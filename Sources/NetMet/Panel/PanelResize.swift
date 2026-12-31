import AppKit

/// One edge of the panel, or two for a corner.
struct PanelEdges: OptionSet {
    let rawValue: Int
    static let left = PanelEdges(rawValue: 1)
    static let right = PanelEdges(rawValue: 2)
    static let top = PanelEdges(rawValue: 4)
    static let bottom = PanelEdges(rawValue: 8)

    /// Where the mouse can drag which edges, inside of the panel. The origin is at the top left.
    static func zones(in size: NSSize) -> [(edges: PanelEdges, frame: NSRect)] {
        let edge: CGFloat = 5
        let corner: CGFloat = 12
        let (right, bottom) = (size.width - corner, size.height - corner)
        let (width, height) = (size.width - 2 * corner, size.height - 2 * corner)
        var zones: [(edges: PanelEdges, frame: NSRect)] = []
        zones.append((edges: [.top, .left], frame: NSRect(x: 0, y: 0, width: corner, height: corner)))
        zones.append((edges: [.top, .right], frame: NSRect(x: right, y: 0, width: corner, height: corner)))
        zones.append((edges: [.bottom, .left], frame: NSRect(x: 0, y: bottom, width: corner, height: corner)))
        zones.append((edges: [.bottom, .right], frame: NSRect(x: right, y: bottom, width: corner, height: corner)))
        zones.append((edges: .top, frame: NSRect(x: corner, y: 0, width: width, height: edge)))
        zones.append((edges: .bottom, frame: NSRect(x: corner, y: size.height - edge, width: width, height: edge)))
        zones.append((edges: .left, frame: NSRect(x: 0, y: corner, width: edge, height: height)))
        zones.append((edges: .right, frame: NSRect(x: size.width - edge, y: corner, width: edge, height: height)))
        return zones
    }

    /// Empty if the mouse would drag nothing there.
    static func at(_ point: NSPoint, in size: NSSize) -> PanelEdges {
        zones(in: size).first { $0.frame.contains(point) }?.edges ?? []
    }

    @MainActor
    var cursor: NSCursor {
        let isAtSide = contains(.left) || contains(.right)
        let isAtEnd = contains(.top) || contains(.bottom)
        guard #available(macOS 15, *) else {
            // Older versions have no diagonal arrows for other programs.
            return isAtSide && isAtEnd ? .crosshair : isAtSide ? .resizeLeftRight : .resizeUpDown
        }
        let position: NSCursor.FrameResizePosition
        if contains(.top) {
            position = contains(.left) ? .topLeft : contains(.right) ? .topRight : .top
        } else if contains(.bottom) {
            position = contains(.left) ? .bottomLeft : contains(.right) ? .bottomRight : .bottom
        } else {
            position = contains(.left) ? .left : .right
        }
        return .frameResize(position: position, directions: .all)
    }
}

/// The mouse drags one or two edges of the panel. The others stay where they are.
struct PanelResize {
    static let minimum = NSSize(width: PanelScene.size.width, height: 400)

    var edges: PanelEdges
    /// The panel and the mouse on the screen, both before the mouse has moved.
    var frame: NSRect
    var mouse: NSPoint

    /// Where the panel is once the mouse is at `point`, on whole points.
    func frame(mouse point: NSPoint) -> NSRect {
        let (x, y) = ((point.x - mouse.x).rounded(), (point.y - mouse.y).rounded())
        // On a small screen it can be lower already.
        let (width, height) = (min(Self.minimum.width, frame.width), min(Self.minimum.height, frame.height))
        var (left, right, bottom, top) = (frame.minX, frame.maxX, frame.minY, frame.maxY)
        if edges.contains(.left) { left = min(left + x, right - width) }
        if edges.contains(.right) { right = max(right + x, left + width) }
        if edges.contains(.bottom) { bottom = min(bottom + y, top - height) }
        if edges.contains(.top) { top = max(top + y, bottom + height) }
        return NSRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }
}
