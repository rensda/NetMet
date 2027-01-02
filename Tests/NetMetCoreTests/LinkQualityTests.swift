import XCTest
@testable import NetMetCore

final class LinkQualityTests: XCTestCase {
    private let german = Locale(identifier: "de_DE")

    func testCountsWhatHappenedInBetween() {
        var meter = LinkMeter()
        let before = LinkCounters(receivedPackets: 1_000, sentPackets: 500, receivedLost: 10, sentLost: 20, receivedErrors: 1, sentErrors: 2)
        XCTAssertEqual(meter.update(counters: ["en0": before]), [:])
        let now = LinkCounters(receivedPackets: 1_090, sentPackets: 505, receivedLost: 14, sentLost: 21, receivedErrors: 4, sentErrors: 2)
        let change = meter.update(counters: ["en0": now])["en0"]
        XCTAssertEqual(change, LinkChange(packets: 95, lost: 5, errors: 3))
        XCTAssertEqual(change?.lossShare, 0.05)
    }

    func testNewInterfaceAndResetCounterCauseNoSpike() {
        var meter = LinkMeter()
        _ = meter.update(counters: ["en0": LinkCounters(receivedPackets: 9_000, sentPackets: 9_000, receivedLost: 9_000, sentLost: 4_294_967_295)])
        let changes = meter.update(counters: ["en0": LinkCounters(receivedPackets: 9_001, sentPackets: 5, receivedLost: 5, sentLost: 3), "en7": LinkCounters(receivedLost: 1_000)])
        XCTAssertEqual(changes, ["en0": LinkChange(packets: 1)])
    }

    func testNothingIsLostWithoutTraffic() {
        XCTAssertEqual(LinkChange().lossShare, 0)
        XCTAssertEqual(LinkChange(packets: 0, lost: 3).lossShare, 1)
    }

    func testSmallLossesAreVisible() {
        let cases: [(Double, String)] = [(0, "0 %"), (0.00001, "< 0,01 %"), (0.0001, "0,01 %"), (0.0345, "3,45 %"), (0.09994, "9,99 %"), (0.09996, "10,0 %"), (0.12345, "12,3 %"), (1, "100,0 %")]
        for (share, expected) in cases { XCTAssertEqual(LinkFormatter.loss(share, locale: german), expected) }
    }

    func testCountsAndLevels() {
        XCTAssertEqual(LinkFormatter.count(1_234_567, locale: german), "1.234.567")
        XCTAssertEqual(LinkFormatter.level(-57.6), "\u{2212}58 dBm")
        XCTAssertEqual(LinkFormatter.level(0), "0 dBm")
    }

    func testSpeeds() {
        let cases: [(LinkSpeed, String?)] = [
            (LinkSpeed(), nil), (LinkSpeed(both: 0), nil), (LinkSpeed(both: 100e6), "Link 100 Mbit/s"), (LinkSpeed(both: 1e9), "Link 1 Gbit/s"), (LinkSpeed(both: 2.5e9), "Link 2,5 Gbit/s"),
            (LinkSpeed(both: 10e9), "Link 10 Gbit/s"), (LinkSpeed(both: 999.97e6), "Link 1 Gbit/s"), (LinkSpeed(upload: 866e6), "Link ↑ 866 Mbit/s"), (LinkSpeed(upload: 866.7e6), "Link ↑ 866,7 Mbit/s"),
            (LinkSpeed(download: 1.2e9, upload: 866e6), "Link ↓ 1,2 Gbit/s  ↑ 866 Mbit/s"),
        ]
        for (speed, expected) in cases { XCTAssertEqual(LinkFormatter.speed(speed, locale: german), expected) }
    }

    func testReadsTheInterfacesOfThisMac() {
        let links = NetworkCounters.readLinks()
        XCTAssertEqual(Set(links.keys), Set(NetworkCounters.read().keys))
        for id in ConnectedAdapters.read().intersection(links.keys) { XCTAssertGreaterThan(links[id]?.receivedPackets ?? 0, 0, id) }
        // There may be no Wi-Fi, but what there is has a plausible signal.
        for (id, reading) in WiFiReader().read() {
            print("\(id): \(reading)")
            if let signal = reading.signal { XCTAssertTrue((-120 ... -1).contains(signal), id) }
        }
        print(links.mapValues(\.bitsPerSecond))
    }
}
