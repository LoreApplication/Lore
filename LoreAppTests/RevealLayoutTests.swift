import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The reveal's Share and Done buttons must never sit on top of the ranking: at accessibility text
/// sizes the whole screen scrolls (buttons at the end), at normal sizes it stays on one page.
@MainActor
final class RevealLayoutTests: XCTestCase {
    private let result = RevealResult(
        nightScore: 9.4, position: 1, total: 12, aggregate: 8.8,
        stops: [], person: "Sam", title: "Tacos and a long walk", bucket: .loved,
        showNightScore: true, showStopScores: true,
        climb: RevealClimb(title: "Rooftop Fridays", wasPosition: 1, nowPosition: 2),
        date: "2026-12-06")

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
        XCTAssertFalse(scrolls.isEmpty, "at XL the reveal and its buttons must scroll together")
        XCTAssertTrue(scrolls.contains { $0.contentSize.height > $0.bounds.height },
                      "the content is taller than the screen, so it has to be reachable by scrolling")
    }

    func testNormalTextFitsWithoutScrolling() {
        let scrolls = render(.large)
        XCTAssertTrue(scrolls.allSatisfy { $0.contentSize.height <= $0.bounds.height + 1 },
                      "at normal text the reveal fits on one page")
    }
}
