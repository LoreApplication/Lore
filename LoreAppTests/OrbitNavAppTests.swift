import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The Orbit bottom nav in the app (TabBarView, LoreApp/Facelift/OrbitNavBar.swift): its planets
/// and which one is filled in, what VoiceOver finds (labels, identifiers, the selected trait), that
/// the sun opens Log a night and a planet selects its tab, 44 pt targets at large text sizes, and
/// the Feed's wordmark title. The layout and motion numbers are tested in LoreCore
/// (OrbitNavTests). Offline: nothing here reaches Supabase.
@MainActor
final class OrbitNavAppTests: XCTestCase {

    // MARK: Planets and selection

    func testLaunchBarHasFourPlanetsAndTheSun() {
        let bar = TabBarView(tab: .feed, onTab: { _ in }, onAdd: {})
        XCTAssertEqual(bar.planets.map(\.tab), [.feed, .explore, .lists, .profile])
        XCTAssertEqual(bar.planets.map(\.label), ["feed", "explore", "lists", "you"])
    }

    func testEachTabFillsInItsPlanet() {
        for (i, tab) in MainNav().tabs.enumerated() {
            XCTAssertEqual(TabBarView(tab: tab, onTab: { _ in }, onAdd: {}).selectedIndex, i, "\(tab)")
        }
        // Activity (from Feed's bell) is on Feed, so Feed stays filled in.
        XCTAssertEqual(TabBarView(tab: .activity, onTab: { _ in }, onAdd: {}).selectedIndex, 0)
    }

    func testFollowRequestsPutTheDotOnYou() {
        let bar = TabBarView(tab: .feed, onTab: { _ in }, onAdd: {}, followRequests: 1)
        XCTAssertTrue(bar.planets[3].hasDot)
        XCTAssertEqual(bar.planets[3].accessibilityLabel, "Profile, 1 follow request")
    }

    func testFlagOffBarStillHasActivityWithItsDot() {
        let bar = TabBarView(tab: .activity, onTab: { _ in }, onAdd: {}, activityDot: true,
                             fiveSlots: true, profileV2: false)
        XCTAssertEqual(bar.planets.map(\.tab), [.feed, .explore, .activity, .profile])
        XCTAssertEqual(bar.selectedIndex, 2)
        XCTAssertEqual(bar.planets[2].accessibilityLabel, "Activity, new activity")
    }

    // MARK: What VoiceOver and the UI tests find

    /// The identifier XCUITest reads. SwiftUI's accessibility nodes answer `accessibilityIdentifier`
    /// without formally adopting `UIAccessibilityIdentification`, so a protocol cast gives nil.
    private func identifier(_ element: NSObject) -> String? {
        if let id = (element as? UIAccessibilityIdentification)?.accessibilityIdentifier { return id }
        guard element.responds(to: NSSelectorFromString("accessibilityIdentifier")) else { return nil }
        return element.value(forKey: "accessibilityIdentifier") as? String
    }

    func testVoiceOverLabelsIdentifiersAndSelection() throws {
        let bar = VStack(spacing: 0) {
            Spacer()
            TabBarView(tab: .explore, onTab: { _ in }, onAdd: {}, initial: "M")
        }
        try ScreenElements.read(bar, height: 852) { elements in
            let expected = [("Feed", "tab.feed"), ("Explore", "tab.explore"), ("Lists", "tab.lists"),
                            ("Profile", "tab.profile"), ("Log a night", "tab.add")]
            for (label, id) in expected {
                let button = try XCTUnwrap(ScreenElements.button(label, in: elements),
                                           "no \(label) button in \(ScreenElements.labels(elements))")
                XCTAssertEqual(identifier(button), id, label)
            }
            let explore = try XCTUnwrap(ScreenElements.button("Explore", in: elements))
            XCTAssertTrue(explore.accessibilityTraits.contains(.selected), "the tab you're on is selected")
            let feed = try XCTUnwrap(ScreenElements.button("Feed", in: elements))
            XCTAssertFalse(feed.accessibilityTraits.contains(.selected))
            // "you" is written under the planet; VoiceOver says the tab's name instead.
            XCTAssertFalse(ScreenElements.labels(elements).contains { $0.lowercased() == "you" })
        }
    }

    /// VoiceOver reads the bar left to right with the sun in the middle.
    func testVoiceOverOrderIsLeftToRightWithTheSunInTheMiddle() throws {
        let bar = VStack(spacing: 0) {
            Spacer()
            TabBarView(tab: .feed, onTab: { _ in }, onAdd: {})
        }
        try ScreenElements.read(bar, height: 852) { elements in
            let order = ScreenElements.labels(elements).filter {
                ["Feed", "Explore", "Log a night", "Lists", "Profile"].contains($0)
            }
            XCTAssertEqual(order, ["Feed", "Explore", "Log a night", "Lists", "Profile"])
        }
    }

    // MARK: Taps

    func testTheSunOpensLogANight() throws {
        var added = 0
        var tapped: [AppTab] = []
        let bar = VStack(spacing: 0) {
            Spacer()
            TabBarView(tab: .feed, onTab: { tapped.append($0) }, onAdd: { added += 1 })
        }
        try ScreenElements.read(bar, height: 852) { elements in
            let sun = try XCTUnwrap(ScreenElements.button("Log a night", in: elements))
            XCTAssertTrue(sun.accessibilityActivate())
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertEqual(added, 1)
            XCTAssertEqual(tapped, [], "the sun isn't a tab")
        }
    }

    func testEachPlanetSelectsItsTab() throws {
        for (label, tab) in [("Feed", AppTab.feed), ("Explore", .explore), ("Lists", .lists), ("Profile", .profile)] {
            var added = 0
            var tapped: [AppTab] = []
            let bar = VStack(spacing: 0) {
                Spacer()
                TabBarView(tab: .feed, onTab: { tapped.append($0) }, onAdd: { added += 1 })
            }
            try ScreenElements.read(bar, height: 852) { elements in
                let planet = try XCTUnwrap(ScreenElements.button(label, in: elements), label)
                XCTAssertTrue(planet.accessibilityActivate(), label)
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            }
            XCTAssertEqual(tapped, [tab], label)
            XCTAssertEqual(added, 0, label)
        }
    }

    /// RootView's tap handling is unchanged: a planet tap goes through `TabNavigation.afterTabTap`.
    func testPlanetTapsKeepTheTabRules() {
        XCTAssertEqual(TabNavigation.afterTabTap(.profile, from: TabNavigation(tab: .profile)).scrollTarget, .top)
        XCTAssertEqual(TabNavigation.afterTabTap(.lists, from: TabNavigation(tab: .feed)).tab, .lists)
    }

    // MARK: Sizes

    /// Every planet and the sun are at least 44 pt, at the standard size and the largest.
    func testTargetsAreAtLeast44PointsAtEveryTextSize() throws {
        let bar = VStack(spacing: 0) {
            Spacer()
            TabBarView(tab: .lists, onTab: { _ in }, onAdd: {}, initial: "N")
        }
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            try ScreenElements.read(bar, size: size, height: 852) { elements in
                for label in ["Feed", "Explore", "Lists", "Profile", "Log a night"] {
                    let element = try XCTUnwrap(ScreenElements.button(label, in: elements), "\(label) \(size)")
                    let frame = element.accessibilityFrame
                    XCTAssertGreaterThanOrEqual(frame.width, 43.5, "\(label) \(size): \(frame)")
                    XCTAssertGreaterThanOrEqual(frame.height, 43.5, "\(label) \(size): \(frame)")
                }
            }
        }
    }

    /// The nav draws in light and dark (a smoke test for the adaptive colors).
    func testDrawsInLightAndDark() throws {
        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(content: TabBarView(tab: .profile, onTab: { _ in }, onAdd: {}, initial: "M")
                .frame(width: 393)
                .environment(\.colorScheme, scheme))
            let image = try XCTUnwrap(renderer.uiImage, "\(scheme)")
            XCTAssertEqual(image.size.width, 393, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(image.size.height, CGFloat(OrbitNav.heightAboveSafeArea) - 0.5)
        }
    }

    // MARK: Feed's title

    func testFeedTitleIsTheBigWordmark() {
        XCTAssertEqual(HeaderView.wordmarkSize(for: .feed), .feedTitle)
        XCTAssertEqual(HeaderView.wordmarkSize(for: .profile), .header)
        XCTAssertEqual(LoreWordmark.Size.feedTitle.baseHeight, 44)
        XCTAssertEqual(LoreWordmark.Size.header.baseHeight, LoreWordmark.baseHeight)
        XCTAssertEqual(LoreWordmark.Size.feedTitle.height(scaled: 500), LoreWordmark.feedTitleMaxHeight)
    }

    /// Feed's header is tight above and below (Ben, Dec 22), with the mockup's sides.
    func testFeedHeaderSpacing() {
        XCTAssertEqual(HeaderView.edges(for: .feed), EdgeInsets(top: 4, leading: 20, bottom: 5, trailing: 16))
        XCTAssertEqual(HeaderView.edges(for: .profile),
                       EdgeInsets(top: Theme.spaceLG, leading: Theme.pageEdge, bottom: Theme.spaceSM, trailing: Theme.pageEdge))
    }

    /// Feed's bell is the mockup's 44 pt button, and still says whether there's something new.
    func testFeedBellIsAButtonWithItsLabel() throws {
        let header = HeaderView(tab: .feed, activityBell: true, activityDot: true)
        try ScreenElements.read(header, height: 200) { elements in
            let bell = try XCTUnwrap(ScreenElements.button("Activity, new activity", in: elements),
                                     "\(ScreenElements.labels(elements))")
            XCTAssertGreaterThanOrEqual(bell.accessibilityFrame.width, 43.5)
            XCTAssertGreaterThanOrEqual(bell.accessibilityFrame.height, 43.5)
        }
    }

    /// About 30% shorter than it was (95.6 pt), bell and date line included.
    func testFeedHeaderDrawsAtItsNewHeight() throws {
        let renderer = ImageRenderer(content: HeaderView(tab: .feed, activityBell: true).frame(width: 393)
            .environment(\.dynamicTypeSize, .large))
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertEqual(image.size.height, CGFloat(FeedHeaderSpec.height), accuracy: 2)
    }

    /// 44 pt tall and as wide as the drawing makes it: smaller, not squeezed.
    func testFeedTitleKeepsItsShape() throws {
        let renderer = ImageRenderer(content: LoreWordmark(isHeader: true, size: .feedTitle)
            .environment(\.dynamicTypeSize, .large))
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertEqual(image.size.height, 44, accuracy: 1)
        XCTAssertEqual(image.size.width / image.size.height, 780.13 / 330.96, accuracy: 0.05)
    }

    /// The header on Feed reads "Lore, heading" (the wordmark), not "Feed".
    func testFeedHeaderSaysLoreNotFeed() throws {
        try ScreenElements.read(HeaderView(tab: .feed), height: 200) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains(LoreWordmark.accessibilityLabel), "\(labels)")
            XCTAssertFalse(labels.contains("Feed"), "\(labels)")
        }
    }
}
