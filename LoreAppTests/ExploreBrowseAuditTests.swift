import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Regression tests from the #287 audit (Dec 16): the swipeable card row, and the Near me
/// switch and Apple's Maps logo at the accessibility text sizes.
@MainActor
final class ExploreBrowseAuditTests: XCTestCase {
    private let soho = ExploreCoordinate(latitude: 40.7233, longitude: -74.0030)

    private func route(_ id: String) -> ExploreRoute {
        ExploreRoute(id: id, kind: .friend, title: "WV Holiday Bar Crawl \(id)",
                     stops: [ExploreStop(name: "Dante", coordinate: soho)])
    }

    /// The sheet as Explore builds it while a card fits: a vertical scroll view with scrolling
    /// turned off (so a drag moves the sheet), and the card row inside it.
    private struct SheetWithCards: View {
        let routes: [ExploreRoute]
        @State var page: String? = nil
        var body: some View {
            ScrollView {
                VStack(spacing: 0) {
                    ExploreCardPager(routes: routes, page: $page, start: routes[0].id) { r in
                        Text(r.title).frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
            }
            .scrollDisabled(true)
        }
    }

    private func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }

    private func canScroll(_ s: UIScrollView) -> Bool { s.isScrollEnabled && s.panGestureRecognizer.isEnabled }

    /// The sheet's "don't scroll" flows down SwiftUI's environment to every scroll view inside
    /// it, so at standard text (where the card fits) the cards couldn't be swiped at all.
    func testCardsStillSwipeWhileTheSheetsOwnScrollingIsOff() throws {
        let host = UIHostingController(rootView: SheetWithCards(routes: ["a", "b", "c"].map { route($0) }))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        Until.spin {
            let drawn = all(host.view).compactMap { $0 as? UIScrollView }
            guard let row = drawn.first(where: { $0.contentSize.width > $0.bounds.width * 2 && $0.bounds.width > 0 }),
                  let sheet = drawn.first(where: { $0 !== row && $0.bounds.height > 400 }) else { return false }
            return canScroll(row) && !canScroll(sheet)
        }

        let scrolls = all(host.view).compactMap { $0 as? UIScrollView }
        let row = try XCTUnwrap(scrolls.first { $0.contentSize.width > $0.bounds.width * 2 && $0.bounds.width > 0 },
                                "the card row: three pages side by side")
        let sheet = try XCTUnwrap(scrolls.first { $0 !== row && $0.bounds.height > 400 }, "the sheet's scroll view")
        XCTAssertFalse(canScroll(sheet), "the sheet itself stays still, so a drag moves the sheet")
        XCTAssertTrue(canScroll(row), "the cards swipe sideways")
    }

    private struct UnevenCards: View {
        let routes: [ExploreRoute]
        @State var page: String?
        var body: some View {
            ScrollView {
                ExploreCardPager(routes: routes, page: $page, start: page ?? routes[0].id) { r in
                    Color.red.frame(maxWidth: .infinity).frame(height: r.id == "b" ? 310 : 150)
                }
            }
        }
    }

    /// Noah, Dec 24: the second night open had its bottom, and its button, cut off: the row was as tall
    /// as the first night's card.
    func testTheRowIsNeverShorterThanTheNightOnScreen() throws {
        for (open, tall) in [("a", CGFloat(150)), ("b", 310)] {
            let host = UIHostingController(rootView: UnevenCards(routes: ["a", "b", "c"].map { route($0) }, page: open))
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            window.rootViewController = host
            window.isHidden = false
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            host.view.layoutIfNeeded()
            @MainActor func cards() -> UIScrollView? {
                all(host.view).compactMap { $0 as? UIScrollView }
                    .first { $0.contentSize.width > $0.bounds.width * 2 && $0.bounds.width > 0 }
            }
            // Where it ends up, not a height it passes through: a while to lay out, and longer if it isn't there.
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            Until.spin { (cards()?.bounds.height ?? 0) >= tall - 1 }
            let row = try XCTUnwrap(cards())
            XCTAssertGreaterThanOrEqual(row.bounds.height, tall - 1, "night \(open)")
        }
    }

    /// At XL the Near me switch wraps to two lines under the search bar. The peek used to grow to
    /// `total - 96` and cover it; now it stops below the measured top bar, with room for the
    /// Maps logo and Legal link between them.
    func testAtXLThePeekStopsBelowTheNearMeSwitch() {
        let total: CGFloat = 710, topBar: CGFloat = 200
        let cap = ExploreView.peekCap(total: total, accessibility: true, topBar: topBar)
        XCTAssertLessThanOrEqual(cap + topBar + ExploreView.attributionRoom, total + 0.01)
        XCTAssertGreaterThanOrEqual(ExploreView.attributionRoom, 30, "room for the Maps logo")
        // Standard text: the 62% cap is unchanged, and the top bar is far above it.
        XCTAssertEqual(ExploreView.peekCap(total: total, accessibility: false, topBar: 112), total * 0.62, accuracy: 0.01)
        // A short top bar keeps the old XL cap.
        XCTAssertEqual(ExploreView.peekCap(total: total, accessibility: true, topBar: 40), total - 96, accuracy: 0.01)
    }

    /// With the top bar measured, the Maps logo sits on the sheet's top edge even when the XL peek
    /// is taller than 70% of the screen (no location, so no switch: a short top bar).
    func testTheMapsLogoSitsOnATallXLPeek() {
        let total: CGFloat = 710, topBar: CGFloat = 82
        let peek = ExploreView.peekCap(total: total, accessibility: true, topBar: topBar)
        XCTAssertGreaterThan(peek, total * 0.7)
        XCTAssertEqual(ExploreView.legalInset(sheet: peek, total: total, topBar: topBar), peek, accuracy: 0.01)
        // The full sheet can't push it under the top bar.
        XCTAssertEqual(ExploreView.legalInset(sheet: total - 72, total: total, topBar: topBar),
                       total - topBar - ExploreView.attributionRoom, accuracy: 0.01)
    }
}
