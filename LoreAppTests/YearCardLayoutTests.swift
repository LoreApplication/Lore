import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// The year-in-review card at large text. As a row (icon | title | "See it →") at accessibility
/// sizes, the title stacked one word per line and the card was cut off at the bottom. It must
/// switch to a column at every accessibility size, and stay a row at every standard size.
final class YearCardLayoutTests: XCTestCase {
    func testStacksAtEveryAccessibilitySize() {
        let accessibility: [DynamicTypeSize] = [.accessibility1, .accessibility2, .accessibility3,
                                                .accessibility4, .accessibility5]
        for size in accessibility {
            XCTAssertTrue(yearCardStacks(at: size), "\(size)")
        }
    }

    func testStaysARowAtStandardSizes() {
        let standard: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
        for size in standard {
            XCTAssertFalse(yearCardStacks(at: size), "\(size)")
        }
    }
}

/// The card as drawn. Regression (#120 XL review, round 4): the card took `stacked` from
/// ProfileView's environment, so wherever it was built outside ProfileView's body (the Profile
/// screenshot builds it from a bare `ProfileView` value) it was told "standard size" and stayed
/// a row at AX3: "2026 / in / review" with "See it →" in a column beside it. It now reads the
/// text size where it is drawn.
@MainActor
final class YearCardRenderTests: XCTestCase {
    private final class Recorder: @unchecked Sendable { var stacked: Bool? }

    private let title = "2026 in review"
    private let summary = "No nights logged yet this year."
    /// The Profile page's width (393 minus 16 each side).
    private let width: CGFloat = 361

    /// Draws the card (built outside any view body, as the screenshot does) at `size` text in a
    /// phone-width window. Returns the layout it drew and its height.
    private func draw(at size: DynamicTypeSize) -> (stacked: Bool?, height: CGFloat) {
        let recorder = Recorder()
        let card = YearCardLabel(title: title, summary: summary, showsSpinner: false)
        let root = card
            .frame(width: width)
            .environment(\.dynamicTypeSize, size)
            .onPreferenceChange(YearCardStackedKey.self) { recorder.stacked = $0 }
        let host = UIHostingController(rootView: AnyView(root))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let height = host.sizeThatFits(in: CGSize(width: 393, height: CGFloat.greatestFiniteMagnitude)).height
        window.isHidden = true
        window.rootViewController = nil
        return (recorder.stacked, height)
    }

    private func textHeight(_ text: String, _ font: Font, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let view = Text(text).font(font).fixedSize(horizontal: false, vertical: true)
            .environment(\.dynamicTypeSize, size)
        return UIHostingController(rootView: AnyView(view))
            .sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)).height
    }

    func testCardIsAColumnAtAccessibilitySizesWhereverItIsBuilt() {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            XCTAssertEqual(draw(at: size).stacked, true, "\(size): the year card should be a column")
        }
        for size in [DynamicTypeSize.large, .xxxLarge] {
            XCTAssertEqual(draw(at: size).stacked, false, "\(size): the year card should stay a row")
        }
    }

    /// At AX3 the title, summary and "See it →" each get the card's full width: the card is no
    /// taller than the icon plus those three laid out at full width (the row's word stack was
    /// far taller).
    func testTitleAndSummaryGetTheFullWidthAtAX3() {
        let size = DynamicTypeSize.accessibility3
        let inner = width - 28   // 14pt padding each side
        let expected = 28 + 36 + 3 * Theme.spaceSM
            + textHeight(title, Theme.title, width: inner, size: size)
            + textHeight(summary, Theme.caption, width: inner, size: size)
            + textHeight("See it →", Theme.caption.weight(.semibold), width: inner, size: size)
        let drawn = draw(at: size).height
        XCTAssertLessThanOrEqual(drawn, expected + 6,
                                 "the year card is \(drawn)pt tall at AX3; a full-width column is \(expected)pt")
    }
}
