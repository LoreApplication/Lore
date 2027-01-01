import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// The first-open tips on the phone (`FirstTipsStore`): one at a time, once ever per account, and
/// nothing for someone who already logs nights. Offline.
@MainActor
final class FirstTipsAppTests: XCTestCase {
    private let suite = "first-tips-tests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    private func store(_ user: String = "u1", nights: Int? = 0, tab: AppTab = .profile) -> FirstTipsStore {
        let s = FirstTipsStore(defaults: defaults)
        s.open(userId: user, nightCount: nights)
        s.show(tab: tab, covered: false, isLogging: false)
        return s
    }

    func testATapPutsItAwayForGood() {
        let s = store()
        XCTAssertEqual(s.showing, .you)
        s.close(.you)
        XCTAssertNil(s.showing)
        XCTAssertNil(store().showing, "nor after a relaunch")
        XCTAssertEqual(store("u2").showing, .you, "another account has its own")
    }

    func testLeavingThePageCountsAsSeen() {
        let s = store()
        s.wasDrawn(.you)
        s.show(tab: .lists, covered: false, isLogging: false)
        XCTAssertEqual(s.showing, .lists)
        s.show(tab: .profile, covered: false, isLogging: false)
        XCTAssertNil(s.showing)
    }

    func testOneThatNeverGotOnScreenIsStillDue() {
        let s = store()
        s.show(tab: .lists, covered: false, isLogging: false)
        s.show(tab: .profile, covered: false, isLogging: false)
        XCTAssertEqual(s.showing, .you)
    }

    func testSomethingOverThePageOnlyHidesIt() {
        let s = store()
        s.wasDrawn(.you)
        s.show(tab: .profile, covered: true, isLogging: false)
        XCTAssertNil(s.showing)
        s.show(tab: .profile, covered: false, isLogging: false)
        XCTAssertEqual(s.showing, .you)
    }

    func testLoggingHasItsOwnAndEndsThePages() {
        let s = store()
        s.wasDrawn(.you)
        s.show(tab: .profile, covered: false, isLogging: true)
        XCTAssertEqual(s.showing, .log)
        s.show(tab: .profile, covered: false, isLogging: false)
        XCTAssertNil(s.showing, "opening the log was the page's one thing to do")
    }

    func testTheFeedsWaitsUntilTheFeedIsFree() {
        let s = store(tab: .feed)
        XCTAssertNil(s.showing)
        s.feed(isFree: true)
        XCTAssertEqual(s.showing, .feed)
    }

    /// First run is over the feed while it loads: what's up there hasn't been seen until it's gone
    /// (the feed's setup turn was used up behind it, and its tip never came).
    func testTheFeedIsInSightOnceFirstRunIsGone() {
        let s = FirstTipsStore(defaults: defaults)
        XCTAssertFalse(s.feedInSight)
        s.show(tab: .feed, covered: true, isLogging: false)
        XCTAssertFalse(s.feedInSight)
        s.show(tab: .profile, covered: false, isLogging: false)
        XCTAssertFalse(s.feedInSight)
        s.show(tab: .feed, covered: false, isLogging: false)
        XCTAssertTrue(s.feedInSight)
    }

    func testNightsAlreadyLoggedMeanNoTipsEver() {
        XCTAssertNil(store(nights: nil).showing, "not known yet")
        XCTAssertNil(store(nights: 3).showing)
        XCTAssertNil(store(nights: 0).showing, "deleting them all doesn't bring tips")
    }

    func testALoggedFirstNightKeepsTheRest() {
        _ = store()
        XCTAssertEqual(store(nights: 1, tab: .lists).showing, .lists)
    }

    func testTheCardsFitAtLargeText() {
        for tip in FirstTip.allCases {
            let size = XLLayoutProbe.fittingSize(FirstTipCard(tip: tip, onClose: {}), width: 357)
            XCTAssertLessThanOrEqual(size.width, 358, tip.rawValue)
        }
    }

    /// Nothing made-up stands in for a new person's page.
    func testTheSampleProfileIsGone() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let rootView = try String(contentsOf: root.appendingPathComponent("LoreApp/RootView.swift"), encoding: .utf8)
        XCTAssertFalse(rootView.contains("LoreIntro"))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("LoreApp/Views/LoreIntroViews.swift").path))
    }
}
