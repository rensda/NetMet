import AppKit

/// A part of the display that can be dragged to another place. The order here is the one without any dragging.
enum Segment: String, CaseIterable {
    case network, disk, cpu, gpu, memory
    /// Only the text design has a column of its own for temperatures.
    case temperature
    case fans
    case power
}

extension Section {
    /// Where the text design shows it.
    var segment: Segment {
        switch self {
        case .network: .network
        case .disk: .disk
        case .cpu: .cpu
        case .memory: .memory
        case .gpu, .videoMemory: .gpu
        case .cpuTemperature, .gpuTemperature: .temperature
        case .fans: .fans
        case .power: .power
        }
    }
}

/// The order that the user has dragged the segments into.
struct SegmentOrder: Equatable {
    static let key = "segmentOrder"
    /// All segments, or nil as long as every design keeps its own order.
    private(set) var segments: [Segment]?

    init(_ segments: [Segment]? = nil) {
        var known: [Segment] = []
        for segment in segments ?? [] where !known.contains(segment) { known.append(segment) }
        self.segments = known.isEmpty ? nil : Self.complete(known, from: Segment.allCases)
    }

    init(defaults: UserDefaults) {
        self.init(defaults.stringArray(forKey: Self.key)?.compactMap { Segment(rawValue: $0) })
    }

    func save(in defaults: UserDefaults = .standard) {
        if let segments {
            defaults.set(segments.map(\.rawValue), forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }

    /// `segments` says what a group shows. The text design shows CPU and RAM in one.
    func sorted<Group>(_ groups: [Group], by segments: (Group) -> [Segment]) -> [Group] {
        guard let order = self.segments else { return groups }
        let places = groups.enumerated().map { offset, group in
            (place: segments(group).compactMap { order.firstIndex(of: $0) }.min() ?? order.count, offset: offset, group: group)
        }
        return places.sorted { ($0.place, $0.offset) < ($1.place, $1.offset) }.map(\.group)
    }

    /// The order after the displayed group at `from` has been moved to `to`.
    func moving(from: Int, to: Int, in groups: [[Segment]]) -> SegmentOrder {
        guard from != to, groups.indices.contains(from), groups.indices.contains(to) else { return self }
        var groups = groups
        let moved = groups.remove(at: from)
        groups.insert(moved, at: to)
        return SegmentOrder(Self.complete(groups.flatMap { $0 }, from: segments ?? Segment.allCases))
    }

    /// Adds what is missing, each one after the segment that it follows in `order`.
    private static func complete(_ shown: [Segment], from order: [Segment]) -> [Segment] {
        var result = shown
        for (index, segment) in order.enumerated() where !result.contains(segment) {
            let previous = index > 0 ? result.firstIndex(of: order[index - 1]) : nil
            result.insert(segment, at: previous.map { $0 + 1 } ?? 0)
        }
        return result
    }
}

/// Where the display shows a group.
struct SegmentSlot: Equatable {
    var segments: [Segment]
    var x: CGFloat
    var width: CGFloat

    /// The one at `x`, or the nearest one.
    static func index(at x: CGFloat, in slots: [SegmentSlot]) -> Int? {
        func distance(_ slot: SegmentSlot) -> CGFloat { max(slot.x - x, 0, x - slot.x - slot.width) }
        return slots.indices.min { distance(slots[$0]) < distance(slots[$1]) }
    }

    /// Where the group at `index` belongs while the mouse holds it with its left edge at `left`. This only depends on
    /// the other groups, so the group does not jump back and forth, however wide its neighbors are.
    static func target(of index: Int, left: CGFloat, in slots: [SegmentSlot]) -> Int {
        guard slots.count > 1, slots.indices.contains(index) else { return index }
        let gap = slots[1].x - slots[0].x - slots[0].width
        var others = slots
        others.remove(at: index)
        var start = slots[0].x
        var best = (place: 0, distance: abs(start - left))
        for (place, other) in others.enumerated() {
            start += other.width + gap
            if abs(start - left) < best.distance { best = (place + 1, abs(start - left)) }
        }
        return best.place
    }
}

extension NSImage {
    /// Dims everything outside of `slot`.
    func highlighting(_ slot: SegmentSlot) -> NSImage {
        let highlighted = NSImage(size: size, flipped: false) { rect in
            let end = slot.x + slot.width
            let parts: [(left: CGFloat, right: CGFloat, opacity: CGFloat)] = [(rect.minX, slot.x, 0.45), (slot.x, end, 1), (end, rect.maxX, 0.45)]
            for (left, right, opacity) in parts where right > left {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: NSRect(x: left, y: rect.minY, width: right - left, height: rect.height)).addClip()
                self.draw(in: rect, from: .zero, operation: .sourceOver, fraction: opacity)
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }
        highlighted.isTemplate = isTemplate
        return highlighted
    }
}

/// Follows the mouse from the moment it is pressed on the display. It asks for the position instead of waiting for
/// events, because it is not certain that macOS passes on every event for an item in the menu bar.
@MainActor
final class SegmentDrag: NSObject {
    /// The mouse moves a little during a click, too.
    private static let threshold: CGFloat = 4

    /// What is being dragged, once the mouse has moved.
    private(set) var dragged: Segment? {
        didSet { if dragged != oldValue { onHighlight() } }
    }
    /// Called when `dragged` changes.
    var onHighlight: () -> Void = {}
    private var pressed: Segment?
    private var origin = NSPoint.zero
    private var last = NSPoint.zero
    /// The left edge of the pressed group in the display.
    private var left: CGFloat = 0
    private var timer: Timer?
    private var onMove: (Segment, CGFloat) -> Void = { _, _ in }
    private var onEnd: (Bool) -> Void = { _ in }

    /// `imageLeft` is the left edge of the display on the screen. `onMove` gets the dragged segment and where the left edge
    /// of its group would be if it followed the mouse exactly. `onEnd` gets whether anything was dragged; if not, it was a click.
    func start(slots: [SegmentSlot], imageLeft: CGFloat, onMove: @escaping (Segment, CGFloat) -> Void, onEnd: @escaping (Bool) -> Void) {
        timer?.invalidate()
        dragged = nil
        pressed = nil
        origin = NSEvent.mouseLocation
        last = origin
        // A single group has nowhere to go.
        if slots.count > 1, let index = SegmentSlot.index(at: origin.x - imageLeft, in: slots) {
            pressed = slots[index].segments.first
            left = slots[index].x
        }
        self.onMove = onMove
        self.onEnd = onEnd
        let timer = Timer(timeInterval: 1 / 60, target: self, selector: #selector(follow), userInfo: nil, repeats: true)
        self.timer = timer
        // .common also covers the time while the button waits for the mouse to be released.
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func follow() {
        let mouse = NSEvent.mouseLocation
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            timer?.invalidate()
            timer = nil
            let wasDragged = dragged != nil
            dragged = nil
            return onEnd(wasDragged)
        }
        guard mouse != last else { return }
        last = mouse
        if dragged == nil, hypot(mouse.x - origin.x, mouse.y - origin.y) >= Self.threshold { dragged = pressed }
        if let dragged { onMove(dragged, left + mouse.x - origin.x) }
    }
}
