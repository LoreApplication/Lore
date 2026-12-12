import XCTest
@testable import LoreApp

/// BB-42: on Nights or Spots (pushed from Profile), the tab bar buttons did nothing. Both tabs'
/// roots share one navigation stack, and a tab button only set the tab: Feed swapped the root
/// underneath the pushed screen and Profile changed nothing. A tab button now pops to the root
/// and selects the tab, the one you're on included.
final class TabBarNavigationTests: XCTestCase {

    private func on(_ tab: AppTab, _ path: [ProfileDestination]) -> TabNavigation {
        TabNavigation(tab: tab, path: path)
    }

    // MARK: - The reported bug

    func testFeedFromNightsGoesToFeedRoot() {
        let next = TabNavigation.afterTabTap(.feed, from: on(.profile, [.nights]))
        XCTAssertEqual(next.tab, .feed)
        XCTAssertEqual(next.path, [])
    }

    func testProfileFromNightsPopsToProfileRoot() {
        let next = TabNavigation.afterTabTap(.profile, from: on(.profile, [.nights]))
        XCTAssertEqual(next.tab, .profile)
        XCTAssertEqual(next.path, [])
    }

    func testFeedFromSpotsGoesToFeedRoot() {
        XCTAssertEqual(TabNavigation.afterTabTap(.feed, from: on(.profile, [.spots])), on(.feed, []))
    }

    func testProfileFromSpotsPopsToProfileRoot() {
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: on(.profile, [.spots])), on(.profile, []))
    }

    /// Nights left on top while Feed was selected underneath (the stuck state on main).
    func testEitherTabClearsAStaleStackUnderFeed() {
        XCTAssertEqual(TabNavigation.afterTabTap(.feed, from: on(.feed, [.nights])), on(.feed, []))
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: on(.feed, [.nights])), on(.profile, []))
    }

    // MARK: - Tabs at their roots still switch

    func testSwitchingTabsAtRoot() {
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: on(.feed, [])), on(.profile, []))
        XCTAssertEqual(TabNavigation.afterTabTap(.feed, from: on(.profile, [])), on(.feed, []))
    }

    func testTappingTheCurrentTabAtRootChangesNothing() {
        XCTAssertEqual(TabNavigation.afterTabTap(.feed, from: on(.feed, [])), on(.feed, []))
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: on(.profile, [])), on(.profile, []))
    }

    // MARK: - Logging a night still lands on Nights

    func testAfterLoggingANightLandsOnNights() {
        XCTAssertEqual(TabNavigation.afterLoggingNight, on(.profile, [.nights]))
    }

    /// The state logging a night leaves you in is the one BB-42 was reported from: both tab
    /// buttons must work from it.
    func testTabBarWorksAfterLoggingANight() {
        let landed = TabNavigation.afterLoggingNight
        XCTAssertEqual(TabNavigation.afterTabTap(.feed, from: landed), on(.feed, []))
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: landed), on(.profile, []))
    }
}
