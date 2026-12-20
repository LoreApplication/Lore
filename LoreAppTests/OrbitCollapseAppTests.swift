import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The Orbit nav folds on scroll (#370) but every tab stays reachable: folded, the sun and the
/// tab you're on stay, and that planet opens the nav (VoiceOver included). Offline, no simulator UI.
@MainActor
final class OrbitCollapseAppTests: XCTestCase {

    func testEveryTabIsReachableFromTheFoldedNav() {
        for tab in [AppTab.feed, .profile, .explore, .lists] {
            let bar = TabBarView(tab: tab, onTab: { _ in }, onAdd: {}, collapsed: true)
            let planets = bar.planets
            let selected = bar.selectedIndex
            var state = OrbitCollapse()
            state.scrolled(to: 0)
            state.scrolled(to: 200)
            XCTAssertTrue(state.isCollapsed)
            // Folded: one control for the tabs (the one you're on), and the sun.
            let shown = OrbitCollapse.shownPlanets(count: planets.count, selected: selected,
                                                   collapsed: state.isCollapsed)
            XCTAssertEqual(shown.count, 1, "\(tab): one folded control")
            let control = planets[shown[0]]
            XCTAssertEqual(control.tab, tab)
            XCTAssertTrue(OrbitCollapse.collapsedAccessibilityLabel(current: control.accessibilityLabel)
                .hasPrefix("Show all tabs"))
            XCTAssertEqual(OrbitNavBar.sunIdentifier, "tab.add", "the + is never hidden")
            // Activating it opens the nav: every tab is back.
            XCTAssertTrue(state.expand())
            let all = OrbitCollapse.shownPlanets(count: planets.count, selected: selected, collapsed: state.isCollapsed)
            XCTAssertEqual(all.map { planets[$0].identifier }, planets.map(\.identifier))
            XCTAssertEqual(Set(planets.map(\.identifier)), ["tab.feed", "tab.explore", "tab.lists", "tab.profile"])
        }
    }

    func testTheFoldedControlOpensTheNavAndDoesNotSwitchTabs() {
        var expanded = 0
        var tapped: [MainTab] = []
        let bar = OrbitNavBar(planets: OrbitNav.planets(for: MainNav(exploreTab: true, profileV2: true)), selected: 0,
                              onTab: { tapped.append($0) }, onSun: {}, collapsed: true, onExpand: { expanded += 1 })
        bar.onExpand()
        XCTAssertEqual(expanded, 1)
        XCTAssertTrue(tapped.isEmpty)
    }

    /// Both states lay out at the phone's width.
    func testBothStatesRender() {
        for collapsed in [false, true] {
            let view = OrbitNavBar(planets: OrbitNav.planets(for: MainNav(exploreTab: true, profileV2: true)),
                                   selected: 3, initial: "M", onTab: { _ in }, onSun: {}, collapsed: collapsed)
            let host = UIHostingController(rootView: view)
            let size = host.sizeThatFits(in: CGSize(width: 393, height: 400))
            XCTAssertGreaterThanOrEqual(size.height, CGFloat(OrbitNav.heightAboveSafeArea) - 1,
                                        "folded keeps the nav's height, so the page doesn't jump")
            host.view.frame = CGRect(origin: .zero, size: CGSize(width: 393, height: size.height))
            host.view.layoutIfNeeded()
        }
    }

    func testTheSimJourneysKeepTheNavOpen() {
        // The journeys set LORE_SIM_OUT; unit tests don't, so the fold is on here as in the app.
        XCTAssertEqual(TabBarView.collapsesOnScroll, ProcessInfo.processInfo.environment["LORE_SIM_OUT"] == nil)
    }
}
