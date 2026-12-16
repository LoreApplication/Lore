import XCTest
import LoreCore
@testable import LoreApp

/// The tab bar and Profile's own tabs (profile redesign). Nights and Spots used to be pushed
/// from Profile; BB-42 was the tab bar doing nothing on them. They're tabs inside Profile now,
/// so there's nothing to pop: a tab button selects its tab, a second tap on Profile scrolls it
/// to the top, and logging a night lands on Profile → Nights at that night.
final class TabBarNavigationTests: XCTestCase {

    private func on(_ tab: AppTab, _ profileTab: ProfileTab = .nights,
                    scroll: ProfileScrollTarget? = nil) -> TabNavigation {
        TabNavigation(tab: tab, profileTab: profileTab, scrollTarget: scroll)
    }

    // MARK: - Tab buttons

    func testFeedFromProfileGoesToFeed() {
        let next = TabNavigation.afterTabTap(.feed, from: on(.profile, .spots))
        XCTAssertEqual(next.tab, .feed)
        XCTAssertNil(next.scrollTarget)
    }

    func testProfileFromFeedSelectsProfileWithoutScrolling() {
        let next = TabNavigation.afterTabTap(.profile, from: on(.feed))
        XCTAssertEqual(next.tab, .profile)
        XCTAssertNil(next.scrollTarget, "coming back to Profile keeps where it was")
    }

    /// #182: tapping the tab you're on goes back to its start. For Profile that's the top.
    func testTappingProfileOnProfileScrollsToTop() {
        let next = TabNavigation.afterTabTap(.profile, from: on(.profile, .nights))
        XCTAssertEqual(next, on(.profile, .nights, scroll: .top))
    }

    func testTappingProfileOnProfileKeepsItsTab() {
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: on(.profile, .stats)).profileTab, .stats)
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: on(.profile, .map)).profileTab, .map)
    }

    func testTappingFeedOnFeedDoesNotScrollProfile() {
        XCTAssertEqual(TabNavigation.afterTabTap(.feed, from: on(.feed)), on(.feed))
    }

    /// Profile's tab (Stats here) is still selected after a trip to Feed.
    func testProfileKeepsItsTabAcrossFeed() {
        let feed = TabNavigation.afterTabTap(.feed, from: on(.profile, .stats))
        XCTAssertEqual(feed.profileTab, .stats)
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: feed), on(.profile, .stats))
    }

    /// A scroll asked for once isn't asked for again by the next tap.
    func testAnOldScrollTargetDoesNotCarryOver() {
        let landed = on(.profile, .nights, scroll: .night("n1"))
        XCTAssertNil(TabNavigation.afterTabTap(.feed, from: landed).scrollTarget)
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: landed).scrollTarget, .top)
    }

    // MARK: - Logging a night

    func testAfterLoggingANightLandsOnNightsAtThatNight() {
        let next = TabNavigation.afterLoggingNight("n1", from: on(.feed, .map))
        XCTAssertEqual(next, on(.profile, .nights, scroll: .night("n1")))
    }

    func testAfterLoggingFromProfileStatsSwitchesToNights() {
        let next = TabNavigation.afterLoggingNight("n2", from: on(.profile, .stats))
        XCTAssertEqual(next.tab, .profile)
        XCTAssertEqual(next.profileTab, .nights)
        XCTAssertEqual(next.scrollTarget, .night("n2"))
    }

    /// With no id to go to, it lands on Nights at the top.
    func testAfterLoggingWithoutAnIdScrollsToTop() {
        XCTAssertEqual(TabNavigation.afterLoggingNight(nil, from: on(.feed)), on(.profile, .nights, scroll: .top))
    }

    /// The state logging a night leaves you in is the one BB-42 was reported from: both tab
    /// buttons must work from it.
    func testTabBarWorksAfterLoggingANight() {
        let landed = TabNavigation.afterLoggingNight("n1", from: on(.feed))
        XCTAssertEqual(TabNavigation.afterTabTap(.feed, from: landed).tab, .feed)
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: landed), on(.profile, .nights, scroll: .top))
    }
}
