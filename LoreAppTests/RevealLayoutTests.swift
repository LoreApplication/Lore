import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The reveal's Share and Done buttons must never sit on top of the ranking. At normal sizes the
/// content fits above a bar with the buttons. At accessibility sizes (XL review round 4) the
/// buttons follow the content inside one scroll view, so no pinned bar cuts the cards.
@MainActor
final class RevealLayoutTests: XCTestCase {
    /// The Saved reveal (rank-fun R3) lists tonight's spots where the climb card used to be, so
    /// the fixtures carry three, as a 3-stop night does.
    private let result: RevealResult = {
        var r = RevealResult(
            nightScore: 9.4, position: 1, total: 12, aggregate: 8.8,
            stops: [], person: "Sam", title: "Tacos and a long walk", bucket: .loved,
            showNightScore: true, showStopScores: true,
            climb: RevealClimb(title: "Rooftop Fridays", wasPosition: 1, nowPosition: 2),
            date: "2026-12-06")
        r.spots = revealLayoutThreeSpots()
        r.taps = 11
        r.stopCount = 3
        r.streakWeeks = 3
        return r
    }()

    private func scrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        if let s = view as? UIScrollView { found.append(s) }
        for sub in view.subviews { found += scrollViews(in: sub) }
        return found
    }

    private func render(_ size: DynamicTypeSize) -> [UIScrollView] {
        let page = RevealStepView(result: result, onDone: {})
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.dynamicTypeSize, size)
        let host = UIHostingController(rootView: AnyView(page))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let found = scrollViews(in: host.view).filter { $0.contentSize.height > 0 }
        window.isHidden = true
        window.rootViewController = nil
        return found
    }

    func testAccessibilityTextScrollsEverythingTogether() {
        let scrolls = render(.accessibility3)
        XCTAssertFalse(scrolls.isEmpty, "at XL the reveal content must scroll")
        XCTAssertTrue(scrolls.contains { $0.contentSize.height > $0.bounds.height },
                      "the content is taller than the screen, so it has to be reachable by scrolling")
    }

    /// Ben's #134 review (reveal-scores-locked at XL: the body was cut), and the XL review round 4
    /// (a pinned Share / Done bar still cut the ranking card at XL). With scores shown or locked:
    /// at normal text the content scrolls in a view that stops above Share and Done; at XL text
    /// that view runs to the bottom of the page and Share and Done scroll with the content.
    func testButtonsNeverCoverTheContent() {
        var locked = RevealResult(
            nightScore: 6.1, position: 3, total: 4, aggregate: 6.0,
            stops: [], person: "", title: "Noah's Friday night", bucket: .fine,
            showNightScore: false, showStopScores: false,
            climb: RevealClimb(title: "Karaoke on 2nd Ave", wasPosition: 3, nowPosition: 4),
            date: "2026-12-05")
        locked.spots = revealLayoutThreeSpots()
        for r in [result, locked] {
            // Share (about 50pt) and Done (about 40pt) sit under the scroll view.
            XLLayoutProbe.assertButtonsBelowScroll(
                XLLayoutProbe.flowPage(RevealStepView(result: r, onDone: {})), size: .large, buttonArea: 80,
                "\(r.title) at large")
            RevealLayoutProbe.assertButtonsScrollWithContent(
                XLLayoutProbe.flowPage(RevealStepView(result: r, onDone: {})), size: .accessibility3,
                "\(r.title) at accessibility3")
        }
    }

    func testNormalTextFitsWithoutScrolling() {
        let scrolls = render(.large)
        XCTAssertTrue(scrolls.allSatisfy { $0.contentSize.height <= $0.bounds.height + 1 },
                      "at normal text the reveal fits on one page")
    }
}

/// Checks for the reveal at accessibility text sizes, where ScreenWithActions puts Share and Done
/// inside the scroll view, after the content.
@MainActor
enum RevealLayoutProbe {
    /// The main scroll view runs to the bottom of the page (no bar pinned under it), pads nothing
    /// under it, and its content is taller than it, so the buttons are reached by scrolling.
    static func assertButtonsScrollWithContent<V: View>(_ view: V, size: DynamicTypeSize, _ message: String,
                                                        file: StaticString = #filePath, line: UInt = #line) {
        guard let main = XLLayoutProbe.scrollViews(view, size: size).first else {
            XCTFail("\(message): no scroll view", file: file, line: line)
            return
        }
        let pageBottom = XLLayoutProbe.phone.height - XLLayoutProbe.pagePadding
        XCTAssertGreaterThan(main.frame.maxY, pageBottom - 2,
                             "\(message): something is pinned under the scroll view (\(main.frame))",
                             file: file, line: line)
        XCTAssertLessThan(main.bottomInset, 1, "\(message): content is inset under a pinned bar",
                          file: file, line: line)
        XCTAssertGreaterThan(main.contentHeight, main.frame.height,
                             "\(message): the content and buttons should scroll", file: file, line: line)
    }
}

/// Three of tonight's spots for the Saved reveal's layout checks (#1, #3 and #6 of 9).
func revealLayoutThreeSpots() -> [RevealSpot] {
    func spot(_ id: String, _ name: String, _ category: LoreCore.Category, _ index: Int) -> RevealSpot {
        RevealSpot(id: id, name: name, category: category,
                   placement: SpotPlacement(stopId: id, category: category, bucket: index < 3 ? .loved : .fine,
                                            index: index, total: 9, estimated: false, faceOffs: 2,
                                            firstInList: false))
    }
    return [spot("insa", "Insa", .club, 0), spot("dante", "Dante", .drinks, 2), spot("lucien", "Lucien", .dinner, 5)]
}
