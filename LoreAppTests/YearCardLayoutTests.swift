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

    /// Draws `view` at `size` text in a phone-width window and returns its height there.
    private func drawnHeight<V: View>(_ view: V, at size: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: AnyView(view.frame(width: width).environment(\.dynamicTypeSize, size)))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let height = host.sizeThatFits(in: CGSize(width: 393, height: CGFloat.greatestFiniteMagnitude)).height
        window.isHidden = true
        window.rootViewController = nil
        return height
    }

    /// Draws the card (built outside any view body, as the screenshot does) at `size` text.
    /// Returns the layout it drew and its height.
    private func draw(at size: DynamicTypeSize) -> (stacked: Bool?, height: CGFloat) {
        let recorder = Recorder()
        let card = YearCardLabel(title: title, summary: summary, showsSpinner: false)
            .onPreferenceChange(YearCardStackedKey.self) { recorder.stacked = $0 }
        let height = drawnHeight(card, at: size)
        return (recorder.stacked, height)
    }

    func testCardIsAColumnAtAccessibilitySizesWhereverItIsBuilt() {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            XCTAssertEqual(draw(at: size).stacked, true, "\(size): the year card should be a column")
        }
        for size in [DynamicTypeSize.large, .xxxLarge] {
            XCTAssertEqual(draw(at: size).stacked, false, "\(size): the year card should stay a row")
        }
    }

    /// At AX3 the card is as tall as the same content laid out as a plain full-width column
    /// (icon, then title, summary and "See it →" each at the card's full width). The old row
    /// squeezed the title and summary into a narrow middle column, which made it taller.
    func testTitleAndSummaryGetTheFullWidthAtAX3() {
        let size = DynamicTypeSize.accessibility3
        let column = VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Color.clear.frame(width: 36, height: 36)
            Text(title).font(Theme.title).fixedSize(horizontal: false, vertical: true)
            Text(summary).font(Theme.caption).fixedSize(horizontal: false, vertical: true)
            Text("See it →").font(Theme.caption.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        let expected = drawnHeight(column, at: size)
        let drawn = draw(at: size).height
        XCTAssertEqual(drawn, expected, accuracy: 2,
                       "the year card is \(drawn)pt tall at AX3; the same content as a full-width column is \(expected)pt")
    }
}
