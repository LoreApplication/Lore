import XCTest
@testable import LoreCore

/// Profile v2's bottom bar and Activity bell (`LaunchFlags.profileV2`, on for launch), and the
/// bar before it (the flag off), which must not change. Each test names its flags; only the
/// "Flags" tests read the shipping defaults.
final class MainNavTests: XCTestCase {
    private let main = MainNav(exploreTab: true, profileV2: false)
    private let v2 = MainNav(exploreTab: true, profileV2: true)
    private let neither = MainNav(exploreTab: false, profileV2: false)

    // MARK: Flags

    /// Profile v2 ships in the launch build (Noah, Dec 16): the default nav is the v2 bar.
    func testProfileV2IsOnForLaunch() {
        XCTAssertTrue(LaunchFlags.profileV2)
        XCTAssertEqual(MainNav(), MainNav(exploreTab: LaunchFlags.exploreTab, profileV2: true))
        XCTAssertEqual(MainNav().bar, v2.bar)
        XCTAssertTrue(MainNav().hasActivityBell)
        XCTAssertTrue(MainNav().hasActivity, "the bell's dot still loads")
    }

    /// Someone updating from a build with the Activity tab lands on Feed, where its bell is.
    func testShippingDefaultsMoveActivityToFeed() {
        XCTAssertFalse(MainNav().shows(.activity))
        XCTAssertEqual(MainNav().restore("activity"), .feed)
        XCTAssertEqual(MainNav().resolve(.activity), .feed)
        XCTAssertEqual(MainNav().restore("lists"), .lists)
    }

    // MARK: The bar

    func testFlagOffIsMainsBar() {
        XCTAssertEqual(main.bar, [.tab(.feed), .tab(.explore), .add, .tab(.activity), .tab(.profile)])
        XCTAssertEqual(main.tabs, [.feed, .explore, .activity, .profile])
        XCTAssertFalse(main.shows(.lists))
        XCTAssertFalse(main.hasActivityBell)
        XCTAssertTrue(main.hasActivity)
    }

    func testNoFlagsIsTheThreeSlotBar() {
        XCTAssertEqual(neither.bar, [.tab(.feed), .add, .tab(.profile)])
        XCTAssertFalse(neither.hasActivityBell)
        XCTAssertFalse(neither.hasActivity)
    }

    func testProfileV2BarIsFeedExplorePlusListsProfile() {
        XCTAssertEqual(v2.bar, [.tab(.feed), .tab(.explore), .add, .tab(.lists), .tab(.profile)])
        XCTAssertFalse(v2.shows(.activity), "Activity is the Feed bell, not a tab")
        XCTAssertTrue(v2.hasActivityBell)
        XCTAssertTrue(v2.hasActivity)
    }

    func testProfileV2BarIsTheSameWithExploreOff() {
        XCTAssertEqual(MainNav(exploreTab: false, profileV2: true).bar, v2.bar)
    }

    func testPlusIsAlwaysTheMiddleSlot() {
        for nav in [main, v2, neither] {
            XCTAssertEqual(nav.bar.firstIndex(of: .add), nav.bar.count / 2)
            XCTAssertEqual(nav.bar.filter { $0 == .add }.count, 1)
        }
    }

    // MARK: Restore and resolve

    func testSavedActivityTabLandsOnFeedWithProfileV2() {
        XCTAssertEqual(v2.resolve(.activity), .feed)
        XCTAssertEqual(v2.restore("activity"), .feed)
    }

    func testSavedTabsTheBarHasAreKept() {
        for tab in v2.tabs { XCTAssertEqual(v2.resolve(tab), tab) }
        for tab in main.tabs { XCTAssertEqual(main.resolve(tab), tab) }
        XCTAssertEqual(main.restore("activity"), .activity)
        XCTAssertEqual(v2.restore("lists"), .lists)
    }

    func testListsWithoutProfileV2LandsOnProfile() {
        XCTAssertEqual(main.resolve(.lists), .profile)
        XCTAssertEqual(main.restore("lists"), .profile)
    }

    func testExploreAndActivityWithNeitherFlagLandOnFeed() {
        XCTAssertEqual(neither.resolve(.explore), .feed)
        XCTAssertEqual(neither.resolve(.activity), .feed)
    }

    func testUnknownOrMissingSavedTabLandsOnFeed() {
        XCTAssertEqual(v2.restore(nil), .feed)
        XCTAssertEqual(v2.restore("stats"), .feed)
        XCTAssertEqual(main.restore(""), .feed)
    }

    func testEveryTabResolvesToOneTheBarShows() {
        for nav in [main, v2, neither, MainNav(exploreTab: false, profileV2: true)] {
            for tab in MainTab.allCases { XCTAssertTrue(nav.shows(nav.resolve(tab)), "\(tab) with \(nav)") }
        }
    }

    // MARK: Activity over Feed

    func testTappingFeedOnFeedClosesActivity() {
        XCTAssertFalse(v2.activityOpenAfterTap(.feed, from: .feed, activityOpen: true))
    }

    func testOtherTabsKeepActivityForComingBack() {
        XCTAssertTrue(v2.activityOpenAfterTap(.profile, from: .feed, activityOpen: true))
        XCTAssertTrue(v2.activityOpenAfterTap(.lists, from: .feed, activityOpen: true))
        // Back on Feed from another tab: Activity is still on top, as iOS tab stacks do.
        XCTAssertTrue(v2.activityOpenAfterTap(.feed, from: .explore, activityOpen: true))
    }

    func testClosedStaysClosed() {
        for tab in MainTab.allCases {
            XCTAssertFalse(v2.activityOpenAfterTap(tab, from: .feed, activityOpen: false))
        }
    }

    func testNoBellNeverOpensActivityOverFeed() {
        XCTAssertFalse(main.activityOpenAfterTap(.profile, from: .feed, activityOpen: true))
    }

    // MARK: The bell's VoiceOver label

    func testBellLabel() {
        XCTAssertEqual(MainNav.activityBellLabel(hasUnread: false), "Activity")
        XCTAssertEqual(MainNav.activityBellLabel(hasUnread: true), "Activity, new activity")
    }
}
