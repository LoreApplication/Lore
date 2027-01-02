import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Regression (#230 sim tests): Profile → Nights built every night's card at once (a VStack over
/// all nights). With 60 nights that was 924 accessibility elements and a 20–24 s read before
/// VoiceOver or the UI tests could do anything. The list is lazy now: only the cards near the
/// screen are built, and scrolling builds the rest, with the same ranks.
@MainActor
final class NightsListLazyTests: XCTestCase {

    private var session: TestSession!

    override func setUp() async throws {
        // Signed out: no stored session, an empty Keychain.
        session = .begin()
        // Photo and tag loads answer empty; nothing leaves the phone.
        StubNetwork.start { _ in (200, "[]") }
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    private static func title(_ i: Int) -> String { String(format: "Outing %02d", i) }

    /// 60 ranked nights, best first, one stop each.
    private func modelWith60Nights() -> AppModel { model(nights: 60) }

    private func model(nights: Int) -> AppModel {
        var db = emptyDatabase()
        for i in 1...nights {
            let id = "night-\(i)"
            let stop = "stop-\(i)"
            db.items[stop] = Venue(id: stop, name: "Place \(i)", category: .drinks, eveningId: id,
                                   bucket: i <= 20 ? .loved : i <= 40 ? .fine : .meh)
            db.catRanks[.drinks, default: []].append(stop)
            db.evenings[id] = Evening(id: id, title: Self.title(i), person: "", date: "2026-11-01", stopIds: [stop])
            db.eveningRank.append(id)
            db.eveningBucket[id] = i <= 20 ? .loved : i <= 40 ? .fine : .meh
        }
        let m = AppModel()
        m.db = db
        return m
    }

    private static func enableAccessibility() throws {
        let handle = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        let symbol = try XCTUnwrap(dlsym(handle, "_AXSApplicationAccessibilitySetEnabled"))
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }

    private func labels(in root: NSObject) -> [String] {
        var found: [String] = []
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 80 else { return }
            if let l = object.accessibilityLabel, !l.isEmpty { found.append(l) }
            if let children = object.accessibilityElements as? [NSObject], !children.isEmpty {
                children.forEach { visit($0, depth: depth + 1) }
                return
            }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for i in 0..<count {
                    if let child = object.accessibilityElement(at: i) as? NSObject { visit(child, depth: depth + 1) }
                }
                return
            }
            if let view = object as? UIView {
                for sub in view.subviews where !sub.isHidden { visit(sub, depth: depth + 1) }
            }
        }
        visit(root, depth: 0)
        return found
    }

    private func titlesShown(_ labels: [String]) -> Set<Int> {
        Set((1...60).filter { i in labels.contains { $0.contains(Self.title(i)) } })
    }

    /// Hosts the Nights list in a scroll view on a phone-sized window and lets it lay out.
    private func show(_ list: NightsView) -> (host: UIHostingController<AnyView>, window: UIWindow) {
        show(page: list, size: CGSize(width: XLLayoutProbe.phone.width, height: 852))
    }

    private func show<Page: View>(page: Page, size: CGSize) -> (host: UIHostingController<AnyView>, window: UIWindow) {
        let host = UIHostingController(rootView: AnyView(
            NavigationStack { ScrollView { page } }))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        return (host, window)
    }

    private func close(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Scrolls the tallest scroll view to its end, a few times, so a lazy list builds as it goes, and on until
    /// night `last` is built.
    private func scrollToEnd(_ host: UIHostingController<AnyView>, last: Int) throws {
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        let scroll = try XCTUnwrap(all(host.view).compactMap { $0 as? UIScrollView }
            .max { $0.contentSize.height < $1.contentSize.height })
        @MainActor func scrollOn() {
            let bottom = max(0, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        }
        for _ in 0..<12 { scrollOn() }
        Until.spin {
            if titlesShown(labels(in: host.view)).contains(last) { return true }
            scrollOn()
            return false
        }
    }

    /// The card list (`NightCard`), the Nights tab while `ProfileFlags.showsTabs` is on.
    func testOnlyTheCardsNearTheScreenAreBuiltAndScrollingBuildsTheRest() throws {
        try Self.enableAccessibility()
        let m = modelWith60Nights()
        let (host, window) = show(NightsView(model: m))
        defer { close(window) }

        let top = labels(in: host.view)
        let shownAtTop = titlesShown(top)
        // The #1 night is the hero above this list on Profile, so the list starts at #2.
        XCTAssertFalse(shownAtTop.contains(1), "the #1 night is the hero, not a card here")
        XCTAssertTrue(shownAtTop.contains(2), "the #2 night is on screen: \(top.prefix(40))")
        XCTAssertFalse(shownAtTop.contains(60), "the 60th card isn't built before it's near the screen")
        XCTAssertLessThan(shownAtTop.count, 20, "cards built at the top: \(shownAtTop.sorted())")
        XCTAssertLessThan(top.count, 400, "accessibility elements at the top (924 before)")
        // #2 is in the top three, so its rank is a trophy, read as "Rank 2" (`NightRankColumn`).
        XCTAssertTrue(top.contains { $0.contains("Rank 2") }, "ranks as before: a trophy for #2 on the first card")

        // Scroll to the end: the last cards are built, with their ranks.
        try scrollToEnd(host, last: 60)
        let end = labels(in: host.view)
        XCTAssertTrue(titlesShown(end).contains(60), "the last night is built once scrolled to: \(end.suffix(40))")
        XCTAssertTrue(end.contains { $0.contains("#60") }, "with its rank")
    }

    /// Regression (InvitedFriendJourneyTests, iPhone 15 Pro Max): Profile froze for good with 3
    /// nights. The list sits under the header, the shelf and the calendar, so on that phone it
    /// starts just below the screen; as a lazy stack it kept building and dropping its cards, a
    /// new layout each time. A short list is built whole now, wherever it starts: every card is
    /// there before any scroll, and the page settles.
    func testAShortListUnderATallHeaderIsBuiltWholeWhereverItStarts() throws {
        try Self.enableAccessibility()
        for header in stride(from: CGFloat(700), through: 1_150, by: 75) {
            let list = NightsView(model: model(nights: 3), timeline: true)
            let page = VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: header)
                list
            }
            let (host, window) = show(page: page, size: CGSize(width: 440, height: 956))
            defer { close(window) }
            let shown = titlesShown(labels(in: host.view))
            XCTAssertEqual(shown, [1, 2, 3], "every card is built with \(header) pt above the list")
        }
    }

    /// The Nights tab's own list (`timeline: true`) stays lazy for a long history.
    func testALongTimelineBuildsOnlyTheCardsNearTheScreen() throws {
        try Self.enableAccessibility()
        let (host, window) = show(NightsView(model: modelWith60Nights(), timeline: true))
        defer { close(window) }
        let shown = titlesShown(labels(in: host.view))
        XCTAssertTrue(shown.contains(1), "the first card is on screen")
        XCTAssertLessThan(shown.count, 20, "cards built at the top: \(shown.sorted())")
    }

    /// The round-3 list Profile shows while the tabs are hidden (`simple: true`, `SimpleNightRow`):
    /// one element per night, read as "Number n, title, …". The same behaviour as the card list:
    /// only the rows near the screen are built, scrolling builds the rest, and ranks stay right.
    func testRoundThreeRowsNearTheScreenAreBuiltAndScrollingBuildsTheRest() throws {
        try Self.enableAccessibility()
        let m = modelWith60Nights()
        let (host, window) = show(NightsView(model: m, simple: true))
        defer { close(window) }

        let top = labels(in: host.view)
        let shownAtTop = titlesShown(top)
        XCTAssertFalse(shownAtTop.contains(1), "the #1 night is the hero, not a row here")
        XCTAssertTrue(shownAtTop.contains(2), "the #2 night is on screen: \(top.prefix(20))")
        XCTAssertFalse(shownAtTop.contains(60), "the 60th row isn't built before it's near the screen")
        XCTAssertLessThan(shownAtTop.count, 30, "rows built at the top: \(shownAtTop.sorted())")
        XCTAssertLessThan(top.count, 400, "accessibility elements at the top (924 before)")
        XCTAssertTrue(top.contains { $0.hasPrefix("Number 2, \(Self.title(2))") },
                      "ranks as before: the first row reads #2 with its own night: \(top.prefix(10))")

        try scrollToEnd(host, last: 60)
        let end = labels(in: host.view)
        XCTAssertTrue(titlesShown(end).contains(60), "the last night is built once scrolled to: \(end.suffix(10))")
        XCTAssertTrue(end.contains { $0.hasPrefix("Number 60, \(Self.title(60))") },
                      "the last row reads #60 with its own night: \(end.suffix(10))")
    }
}
