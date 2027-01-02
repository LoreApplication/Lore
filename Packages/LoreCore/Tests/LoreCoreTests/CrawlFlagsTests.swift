import XCTest
@testable import LoreCore

/// Bar crawls are on universe/bar-crawls and ship in nothing. The day a flag is turned on, this is
/// the test that has to change, on purpose (docs/universe/bar-crawls.md, section 4).
final class CrawlFlagsTests: XCTestCase {

    func testEveryBarCrawlFlagIsOff() {
        XCTAssertFalse(LaunchFlags.barCrawls)
        XCTAssertFalse(LaunchFlags.barCrawlHosts)
        XCTAssertFalse(LaunchFlags.barCrawlRSVP)
        XCTAssertFalse(LaunchFlags.barCrawlLive)
        XCTAssertFalse(LaunchFlags.barCrawlRecap)
        XCTAssertEqual(CrawlFlags.launch, .allOff)
    }

    func testWithTheDefaultsNoFeatureIsOn() {
        XCTAssertEqual(CrawlFeature.allCases.count, 5)
        for feature in CrawlFeature.allCases {
            XCTAssertFalse(CrawlGate.isOn(feature), "\(feature)")
            XCTAssertFalse(CrawlGate.isOn(feature, flags: .launch, debugOverride: false), "\(feature)")
        }
    }

    func testASubFlagWithoutTheMasterIsOff() {
        let noMaster = CrawlFlags(planning: false, hosts: true, rsvp: true, live: true, recap: true)
        for feature in CrawlFeature.allCases {
            XCTAssertFalse(CrawlGate.isOn(feature, flags: noMaster), "\(feature)")
        }
    }

    func testTheMasterAloneTurnsOnOnlyPlanning() {
        let onlyMaster = CrawlFlags(planning: true, hosts: false, rsvp: false, live: false, recap: false)
        XCTAssertTrue(CrawlGate.isOn(.planning, flags: onlyMaster))
        for feature in CrawlFeature.allCases where feature != .planning {
            XCTAssertFalse(CrawlGate.isOn(feature, flags: onlyMaster), "\(feature)")
        }
        var withLive = onlyMaster
        withLive.live = true
        XCTAssertTrue(CrawlGate.isOn(.live, flags: withLive))
        XCTAssertFalse(CrawlGate.isOn(.recap, flags: withLive))
    }

    func testAllOnTurnsAllFiveOn() {
        for feature in CrawlFeature.allCases {
            XCTAssertTrue(CrawlGate.isOn(feature, flags: .allOn), "\(feature)")
            XCTAssertTrue(CrawlFlags.allOn[feature], "\(feature)")
            XCTAssertFalse(CrawlFlags.allOff[feature], "\(feature)")
        }
    }

    func testTheDebugOverrideTurnsThemOn() {
        for feature in CrawlFeature.allCases {
            XCTAssertTrue(CrawlGate.isOn(feature, debugOverride: true), "\(feature)")
            XCTAssertTrue(CrawlGate.isOn(feature, flags: .allOff, debugOverride: true), "\(feature)")
        }
    }
}
