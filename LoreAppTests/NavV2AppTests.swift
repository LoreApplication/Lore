import XCTest
import LoreCore
@testable import LoreApp

/// Profile v2's navigation on the app side (behind `LaunchFlags.profileV2`, on for launch): the
/// tab bar's slots, the tab taps with Activity open over Feed, and that the bar before it is
/// unchanged with the flag off. Tests that aren't about the shipping default pass their flags.
@MainActor
final class NavV2AppTests: XCTestCase {
    private let v2 = MainNav(exploreTab: true, profileV2: true)
    private let main = MainNav(exploreTab: true, profileV2: false)

    /// The launch build's bar: Feed · Explore · + · Lists · Profile, no Activity tab.
    func testTabBarIsTheV2BarByDefault() {
        let bar = TabBarView(tab: .feed, onTab: { _ in }, onAdd: {})
        XCTAssertTrue(bar.profileV2)
        XCTAssertEqual(bar.nav, MainNav())
        XCTAssertEqual(bar.nav.tabs, [.feed, .explore, .lists, .profile])
    }

    func testTabBarIsMainsWithTheFlagOff() {
        XCTAssertEqual(TabBarView(tab: .feed, onTab: { _ in }, onAdd: {}, fiveSlots: true, profileV2: false).nav.tabs,
                       [.feed, .explore, .activity, .profile])
    }

    /// RootView's taps use the default nav: an Activity request lands on Feed, and tapping Feed
    /// on Feed closes Activity.
    func testDefaultTabTapsAreV2s() {
        XCTAssertEqual(TabNavigation.afterTabTap(.activity, from: TabNavigation(tab: .profile)).tab, .feed)
        let open = TabNavigation(tab: .feed, activityOpen: true)
        XCTAssertFalse(TabNavigation.afterTabTap(.feed, from: open).activityOpen)
        XCTAssertTrue(TabNavigation.afterTabTap(.lists, from: open).activityOpen)
    }

    func testTabBarWithProfileV2HasListsAndNoActivity() {
        let bar = TabBarView(tab: .feed, onTab: { _ in }, onAdd: {}, fiveSlots: true, profileV2: true)
        XCTAssertEqual(bar.nav.tabs, [.feed, .explore, .lists, .profile])
    }

    func testListsIsAFullBleedTab() {
        XCTAssertTrue(AppTab.lists.isFullBleed)
    }

    func testHeaderHasNoBellByDefault() {
        XCTAssertFalse(HeaderView(tab: .feed).activityBell)
    }

    func testTappingFeedOnFeedClosesActivity() {
        let open = TabNavigation(tab: .feed, activityOpen: true)
        let next = TabNavigation.afterTabTap(.feed, from: open, nav: v2)
        XCTAssertEqual(next.tab, .feed)
        XCTAssertFalse(next.activityOpen)
    }

    func testSwitchingTabsKeepsActivityForFeed() {
        let open = TabNavigation(tab: .feed, activityOpen: true)
        let lists = TabNavigation.afterTabTap(.lists, from: open, nav: v2)
        XCTAssertEqual(lists.tab, .lists)
        XCTAssertTrue(lists.activityOpen)
        let back = TabNavigation.afterTabTap(.feed, from: lists, nav: v2)
        XCTAssertEqual(back.tab, .feed)
        XCTAssertTrue(back.activityOpen, "Activity is still on top of Feed")
    }

    func testAnActivityTabRequestLandsOnFeedWithProfileV2() {
        let next = TabNavigation.afterTabTap(.activity, from: TabNavigation(tab: .profile), nav: v2)
        XCTAssertEqual(next.tab, .feed)
    }

    func testFlagOffTapsAreUnchanged() {
        for tab in main.tabs {
            let next = TabNavigation.afterTabTap(tab, from: TabNavigation(tab: .feed), nav: main)
            XCTAssertEqual(next.tab, tab)
            XCTAssertFalse(next.activityOpen)
        }
        // Profile on Profile still scrolls to the top.
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: TabNavigation(tab: .profile), nav: main).scrollTarget, .top)
    }

    func testLoggingANightKeepsActivityOverFeedForLater() {
        let open = TabNavigation(tab: .feed, activityOpen: true)
        let landed = TabNavigation.afterLoggingNight("n1", from: open)
        XCTAssertEqual(landed.tab, .profile)
        XCTAssertTrue(landed.activityOpen)
    }
}
