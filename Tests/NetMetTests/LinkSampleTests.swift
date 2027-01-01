import NetMetCore
import XCTest
@testable import NetMet

final class LinkSampleTests: XCTestCase {
    private func sample(_ time: Double, lost: UInt64, signal: Double?) -> PanelSample {
        PanelSample(time: time, links: [LinkSample(id: "en0", change: LinkChange(packets: 100, lost: lost, errors: 1), isWireless: true, signal: signal, noise: -90)])
    }

    func testCountsAddUpAndLevelsBecomeTheirMean() {
        let links = LinkSample.combined([sample(0, lost: 2, signal: -50), sample(1, lost: 3, signal: nil), PanelSample(time: 2), sample(3, lost: 0, signal: -60)])
        XCTAssertEqual(links, [LinkSample(id: "en0", change: LinkChange(packets: 300, lost: 5, errors: 3), isWireless: true, signal: -55, noise: -90)])
    }

    /// In long ranges the curves have sums, and those of the whole range only count what is in it.
    func testLongRangesKeepEveryCount() {
        var history = PanelHistory(range: .sixty)
        for second in 0...600 { history.append(sample(Double(second), lost: 1, signal: -50)) }
        let shown = history.shown(in: .five)
        XCTAssertEqual(shown.extremes.links, ["en0": LinkChange(packets: 30_100, lost: 301, errors: 301)])
        let sixty = history.shown(in: .sixty)
        XCTAssertEqual(sixty.extremes.links["en0"]?.lost, 601)
        XCTAssertEqual(sixty.samples.flatMap(\.links).reduce(0) { $0 + $1.change.lost }, 601)
        // A point stands for 12 seconds.
        XCTAssertEqual(sixty.samples[3].links[0].change, LinkChange(packets: 1_200, lost: 12, errors: 12))
    }
}
