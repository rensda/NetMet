import XCTest
@testable import NetMet

final class SegmentTests: XCTestCase {
    private let suite = "NetMetTests-\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func slots(_ widths: [CGFloat], gap: CGFloat = 3) -> [SegmentSlot] {
        var x: CGFloat = 0
        return zip(Segment.allCases, widths).map { segment, width in
            defer { x += width + gap }
            return SegmentSlot(segments: [segment], x: x, width: width)
        }
    }

    func testWithoutAnOrderNothingMoves() {
        XCTAssertNil(SegmentOrder(defaults: defaults).segments)
        XCTAssertEqual(SegmentOrder().sorted([3, 1, 2]) { _ in [.cpu] }, [3, 1, 2])
    }

    func testTheOrderIsRemembered() {
        let order = SegmentOrder([.cpu, .memory, .network])
        order.save(in: defaults)
        XCTAssertEqual(SegmentOrder(defaults: defaults), order)
        SegmentOrder().save(in: defaults)
        XCTAssertNil(defaults.object(forKey: SegmentOrder.key))
    }

    func testAnUnusableOrderIsRepaired() {
        defaults.set(["power", "fan", "cpu", "power"], forKey: SegmentOrder.key)
        // What is missing follows the segment that it follows without an order.
        XCTAssertEqual(SegmentOrder(defaults: defaults).segments, [.network, .disk, .power, .cpu, .gpu, .memory, .temperature, .fans])
        defaults.set(["fan"], forKey: SegmentOrder.key)
        XCTAssertNil(SegmentOrder(defaults: defaults).segments)
    }

    func testHiddenSegmentsStayBehindTheirPredecessor() {
        let shown: [[Segment]] = [[.network], [.cpu], [.memory], [.power]]
        let order = SegmentOrder().moving(from: 1, to: 0, in: shown)
        XCTAssertEqual(order.segments, [.cpu, .gpu, .network, .disk, .memory, .temperature, .fans, .power])
        XCTAssertEqual(order.sorted(shown) { $0 }, [[.cpu], [.network], [.memory], [.power]])
        XCTAssertEqual(order.moving(from: 2, to: 2, in: shown), order)
    }

    func testCPUAndRAMMoveTogetherInTheTextDesign() {
        let order = SegmentOrder().moving(from: 0, to: 1, in: [[.network], [.cpu, .memory]])
        XCTAssertEqual(order.sorted([[.network], [.disk], [.cpu], [.memory]]) { $0 }, [[.cpu], [.memory], [.network], [.disk]])
        // The pair stands where the first of the two is.
        XCTAssertEqual(SegmentOrder([.memory, .network, .cpu]).sorted([[.network], [.cpu, .memory]]) { $0 }, [[.cpu, .memory], [.network]])
    }

    func testTheMouseFindsTheNearestGroup() {
        let slots = slots([10, 20])
        XCTAssertEqual([-5, 5, 11, 12.5, 40].map { SegmentSlot.index(at: $0, in: slots) }, [0, 0, 0, 1, 1])
        XCTAssertNil(SegmentSlot.index(at: 0, in: []))
    }

    /// A narrow and a wide group swap once and stay there while the mouse goes on in the same direction.
    func testDraggingNeverJumpsBack() {
        for widths: [CGFloat] in [[100, 20, 60, 5], [5, 100, 20, 200], [40, 40, 40]] {
            for dragged in widths.indices {
                var order = Array(widths.indices)
                var place = dragged
                var previous = -1
                for left in stride(from: CGFloat(-50), through: 400, by: 1) {
                    let shown = slots(order.map { widths[$0] })
                    let target = SegmentSlot.target(of: place, left: left, in: shown)
                    order.insert(order.remove(at: place), at: target)
                    place = target
                    // With the group in its new place, the answer is the same.
                    XCTAssertEqual(SegmentSlot.target(of: place, left: left, in: slots(order.map { widths[$0] })), place)
                    XCTAssertGreaterThanOrEqual(place, previous)
                    previous = place
                }
                XCTAssertEqual(place, widths.count - 1)
            }
        }
        XCTAssertEqual(SegmentSlot.target(of: 0, left: 500, in: slots([30])), 0)
    }

    func testAGroupStaysWhereItIsPressed() {
        let slots = slots([100, 20, 60])
        for index in slots.indices { XCTAssertEqual(SegmentSlot.target(of: index, left: slots[index].x, in: slots), index) }
    }
}
