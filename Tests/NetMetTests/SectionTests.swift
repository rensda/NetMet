import ServiceManagement
import XCTest
@testable import NetMet

final class SectionTests: XCTestCase {
    private let suite = "NetMetTests-\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testNewerSectionsStartSwitchedOff() {
        XCTAssertEqual(Section.visible(in: defaults), [.network, .cpu, .memory, .power])
    }

    func testAnUpdateKeepsWhatWasHidden() {
        defaults.set(["cpu", "memory"], forKey: "hiddenSections")
        XCTAssertEqual(Section.visible(in: defaults), [.network, .power])
        Section.toggle(.gpu, in: defaults)
        XCTAssertEqual(Section.visible(in: defaults), [.network, .gpu, .power])
        XCTAssertEqual(defaults.stringArray(forKey: "hiddenSections"), ["cpu", "memory"])
        XCTAssertEqual(defaults.stringArray(forKey: "shownSections"), ["gpu"])
    }

    func testEverySectionCanBeSwitchedOnAndOff() {
        for section in Section.allCases {
            let before = Section.visible(in: defaults)
            Section.toggle(section, in: defaults)
            XCTAssertEqual(Section.visible(in: defaults), before.symmetricDifference([section]))
            Section.toggle(section, in: defaults)
            XCTAssertEqual(Section.visible(in: defaults), before)
        }
    }

    func testTheLastSectionStaysOn() {
        Section.toggle(.disk, in: defaults)
        for section in [Section.network, .cpu, .memory, .power] { Section.toggle(section, in: defaults) }
        XCTAssertEqual(Section.visible(in: defaults), [.disk])
        Section.toggle(.disk, in: defaults)
        XCTAssertEqual(Section.visible(in: defaults), [.disk])

        defaults.set(["network", "cpu", "memory", "power"], forKey: "hiddenSections")
        defaults.set([String](), forKey: "shownSections")
        XCTAssertEqual(Section.visible(in: defaults), [.network])
    }
}

final class LoginItemTests: XCTestCase {
    private func step(_ status: SMAppService.Status, build: String? = "1.1", registered: String?) -> LoginItemStep {
        LoginItemStep(status: status, build: build, registeredBuild: registered)
    }

    func testARemovedLoginItemIsNotAddedAgain() {
        XCTAssertEqual(step(.notRegistered, registered: "1.1"), .giveUp)
        XCTAssertEqual(step(.notFound, registered: "1.1"), .giveUp)
    }

    func testANewInstallationOrAnUpdateRegisters() {
        XCTAssertEqual(step(.notRegistered, registered: nil), .register)
        XCTAssertEqual(step(.notFound, registered: "1.0"), .register)
        XCTAssertEqual(step(.notRegistered, build: nil, registered: nil), .register)
    }

    func testAnExistingLoginItemIsLeftAlone() {
        XCTAssertEqual(step(.enabled, registered: nil), .remember)
        XCTAssertEqual(step(.requiresApproval, registered: "1.0"), .leave)
        XCTAssertEqual(step(.requiresApproval, registered: "1.1"), .leave)
    }
}
