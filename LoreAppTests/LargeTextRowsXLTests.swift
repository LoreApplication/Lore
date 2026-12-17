import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Three rows that squeezed their words at accessibility text sizes: Find friends results, the
/// Profile bars, and Edit night's "Re-rank night".
///
/// A word broken mid-word takes an extra line, so most checks compare heights: a row with a long
/// word must be exactly as tall as the same row with a short one.
@MainActor
final class LargeTextRowsXLTests: XCTestCase {

    private let width = XLLayoutProbe.phone.width
    private let accessibilitySizes = DynamicTypeSize.allCases.filter(\.isAccessibilitySize)

    private func size<V: View>(_ view: V, width: CGFloat, at size: DynamicTypeSize) -> CGSize {
        XLLayoutProbe.fittingSize(view, width: width, size: size)
    }

    // MARK: Find friends

    private func friendRow(_ name: String, state: FollowState = .none) -> some View {
        let user = SBProfile(id: "u1", username: "sam", phone: nil, displayName: name, bio: nil,
                             avatarUrl: nil, tasteTags: nil, inviteCode: nil)
        // The "…" menu is hidden while signed out, so a box its size stands in for it.
        return FindFriendRow(user: user, state: state, onFollow: {}) {
            Color.clear.frame(width: 34, height: 34)
        }
    }

    func testFindFriendsNameIsNeverBrokenMidWord() {
        for text in accessibilitySizes {
            let short = size(friendRow("Sam"), width: width, at: text)
            let long = size(friendRow("Alexandra"), width: width, at: text)
            XCTAssertEqual(long.height, short.height, accuracy: 0.5, "\(text)")
        }
    }

    func testFindFriendsRowStaysOnScreenWithLongWordsAndPills() {
        for text in DynamicTypeSize.allCases {
            for name in ["Alexandra Montgomery-Whitfield", "Wolfeschlegelsteinhausen"] {
                let row = size(friendRow(name, state: .requested), width: width, at: text)
                XCTAssertLessThanOrEqual(row.width, width + 0.5, "\(name) at \(text)")
            }
        }
    }

    /// A word too long for the largest size is drawn smaller, still on one line: the row is no
    /// taller than the short name's plus the avatar's own line.
    func testFindFriendsVeryLongWordShrinksInsteadOfBreaking() {
        let short = size(friendRow("Sam"), width: width, at: .accessibility5)
        let long = size(friendRow("Wolfeschlegelsteinhausen"), width: width, at: .accessibility5)
        XCTAssertLessThanOrEqual(long.height, short.height + 56 + Theme.spaceSM + 0.5)
    }

    /// Names have no length limit. A word too long even for the smallest text has to break: kept
    /// whole, it made the row wider than the screen and pushed the list sideways.
    func testFindFriendsRowStaysOnScreenWithAWordLongerThanTheScreen() {
        let name = String(repeating: "Wolfeschlegel", count: 6)
        for text in DynamicTypeSize.allCases {
            let row = size(friendRow(name, state: .requested), width: width, at: text)
            XCTAssertLessThanOrEqual(row.width, width + 0.5, "\(text)")
        }
    }

    func testFollowPillTapAreaIsAtLeast44ptAtAccessibilitySizes() {
        for text in accessibilitySizes {
            for state in [FollowState.none, .requested, .following] {
                let pill = FollowPill(state: state) {}.buttonStyle(MinTapTargetButtonStyle())
                let area = size(pill, width: width, at: text)
                XCTAssertGreaterThanOrEqual(area.height, 44, "\(state) at \(text)")
                XCTAssertGreaterThanOrEqual(area.width, 44, "\(state) at \(text)")
            }
        }
    }

    // MARK: Profile bars

    private func bar(_ label: String) -> some View {
        StatBarRow(label: label, count: 12, maxCount: 12, fill: Theme.accent, labelWidth: 76) {
            Circle().frame(width: 9, height: 9)
        }
    }

    func testBarLabelsStayOnOneLineAtAccessibilitySizes() {
        // Profile's 16pt side padding.
        let column = width - 2 * Theme.spaceLG
        let labels = Category.allCases.map(\.label) + [Bucket.loved, .fine, .meh].map { band(for: $0).label }
        for text in accessibilitySizes {
            let short = size(bar("I"), width: column, at: text)
            for label in labels {
                let row = size(bar(label), width: column, at: text)
                XCTAssertEqual(row.height, short.height, accuracy: 0.5, "\(label) at \(text)")
                XCTAssertLessThanOrEqual(row.width, column + 0.5, "\(label) at \(text)")
            }
        }
    }

    // MARK: Edit night

    /// Nothing in the card wraps at XL: it is as tall on a phone as with unlimited width.
    func testRerankNightCardDoesNotSqueezeItsButtonAtXL() {
        let card = NightRankingCard(rankLine: "#1 of 12 nights", bandLine: "Loved it · 10.0", onRerank: {})
        // Edit night's 18pt side padding.
        let column = width - 2 * XLLayoutProbe.pagePadding
        for text in [DynamicTypeSize.accessibility1, .accessibility2, .accessibility3] {
            let phone = size(card, width: column, at: text)
            let roomy = size(card, width: 2000, at: text)
            XCTAssertEqual(phone.height, roomy.height, accuracy: 0.5, "\(text)")
        }
        for text in DynamicTypeSize.allCases {
            XCTAssertLessThanOrEqual(size(card, width: column, at: text).width, column + 0.5, "\(text)")
        }
    }

    // MARK: Standard sizes keep the one-line layouts

    func testStandardSizesKeepOneLineRows() {
        for text in DynamicTypeSize.allCases where !text.isAccessibilitySize {
            // Wide enough that nothing wraps, so the height says which layout was used.
            XCTAssertLessThan(size(friendRow("Sam"), width: 2000, at: text).height, 88, "\(text)")
            XCTAssertLessThan(size(bar("Club"), width: 2000, at: text).height, 30, "\(text)")
            let card = NightRankingCard(rankLine: "#1 of 12 nights", bandLine: "Loved it", onRerank: {})
            XCTAssertLessThan(size(card, width: 2000, at: text).height, 88, "\(text)")
        }
    }
}
