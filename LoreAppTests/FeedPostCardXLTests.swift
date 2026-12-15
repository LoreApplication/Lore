import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// A friend's night in the feed at accessibility text sizes. The name, date and title used to share
/// their rows with the buttons and the score, which broke "maya" and "Save" in the middle.
@MainActor
final class FeedPostCardXLTests: XCTestCase {

    /// The feed's card width (393 minus 16pt each side).
    private let cardWidth: CGFloat = 361

    private func post(who: String = "maya", title: String = "Friday dinner") -> FeedPost {
        FeedPost(id: "0de00000-0000-4000-8000-000000000011", who: who, initials: "M", when: "8h",
                 dateLabel: "Nov 15", title: title, person: "", score: 8.1,
                 stops: [FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: false, repeatCount: 1)],
                 rankContext: "a great night", comments: 0,
                 ownerId: "0de00000-0000-4000-8000-000000000012",
                 nightId: "0de00000-0000-4000-8000-000000000011")
    }

    private func size(_ post: FeedPost, _ text: DynamicTypeSize) -> CGSize {
        XLLayoutProbe.fittingSize(FeedPostCard(post: .constant(post)), width: cardWidth, size: text)
    }

    func testCardFitsTheWidthAtEveryAccessibilitySize() {
        for text in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            XCTAssertLessThanOrEqual(size(post(), text).width, cardWidth + 1, "\(text)")
        }
    }

    /// A name as short as "maya" keeps to one line, so the card is as tall as it is for "m".
    func testAShortNameStaysOnOneLine() {
        for text in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            XCTAssertEqual(size(post(who: "maya"), text).height, size(post(who: "m"), text).height,
                           accuracy: 1, "\(text)")
        }
    }

    /// The title has the card's full width, so the score doesn't push "Friday dinner" onto two lines.
    func testAShortTitleStaysOnOneLine() {
        XCTAssertEqual(size(post(title: "Friday dinner"), .accessibility3).height,
                       size(post(title: "Friday"), .accessibility3).height, accuracy: 1)
    }

    /// "Save" keeps to one line in the room the row of buttons has.
    func testSaveStaysOnOneLineBesideTheOtherButtons() {
        let button = SaveToListButton(draft: .night(post()), title: "Save")
        for text in [DynamicTypeSize.accessibility3, .accessibility5] {
            // The card's width less its padding, the two round buttons and the gaps between them.
            let round = XLLayoutProbe.fittingSize(Color.clear.roundGlyph(), width: 300, size: text).width
            let room = cardWidth - 2 * Theme.spaceLG - 2 * round - 2 * 9
            XCTAssertEqual(XLLayoutProbe.fittingSize(button, width: room, size: text).height,
                           XLLayoutProbe.fittingSize(button, width: 600, size: text).height,
                           accuracy: 1, "\(text)")
        }
    }

    /// The number has room at both sides of its pill, and the pill is unchanged at standard text.
    func testScoreHasRoomInItsPill() {
        let pill = ScorePill(score: 8.1, band: bandForScore(8.1))
        let number = Text("8.1").font(Theme.score)
        XCTAssertGreaterThanOrEqual(
            XLLayoutProbe.fittingSize(pill, width: 300).width,
            XLLayoutProbe.fittingSize(number, width: 300).width + 2 * Theme.spaceSM - 1)
        XCTAssertEqual(XLLayoutProbe.fittingSize(pill, width: 300, size: .large).width, 50, accuracy: 1)
    }

    /// The share icon fits inside its circle.
    func testRoundButtonsHoldTheirIcon() {
        let icon = Image(systemName: "square.and.arrow.up").font(Theme.caption).fontWeight(.semibold)
        for text in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            let bare = XLLayoutProbe.fittingSize(icon, width: 300, size: text)
            let round = XLLayoutProbe.fittingSize(icon.roundGlyph(), width: 300, size: text)
            XCTAssertLessThan(bare.height, round.height, "\(text)")
            XCTAssertLessThan(bare.width, round.width, "\(text)")
        }
    }
}
