import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Ben's #134 review of the first-five-minutes screens (#126) at accessibility XL text: the
/// reveal's buttons never cover the "Scores unlock" card (at XL they scroll after it), the "Example" tag never wraps, and
/// the example night, spot rows and feed card fit the phone's width.
@MainActor
final class FirstFiveXLTests: XCTestCase {

    /// The page width the flow screens give their content (393 minus 18pt each side).
    private let pageWidth: CGFloat = 357

    // MARK: Reveal with the "Scores unlock" card

    func testRevealButtonsCoverNothingWhileScoresAreLocked() {
        let locked = RevealResult(
            nightScore: 6.1, position: 3, total: 4, aggregate: 6.0,
            stops: [], person: "", title: "Noah's Friday night", bucket: .fine,
            showNightScore: false, showStopScores: false,
            climb: RevealClimb(title: "Karaoke on 2nd Ave", wasPosition: 3, nowPosition: 4),
            date: "2026-12-05", nightId: "n", rankedNights: 4)
        let first = RevealResult(
            nightScore: 7.0, position: 1, total: 1, aggregate: 7.0,
            stops: [], person: "Maya", title: "WV Holiday Bar Crawl", bucket: .loved,
            showNightScore: false, showStopScores: false,
            climb: nil, date: "2026-12-08", nightId: "n", rankedNights: 1)
        for r in [locked, first] {
            XCTAssertTrue(revealShowsScoreUnlock(total: r.total, scoresVisible: r.showNightScore))
            // Standard text: Share and Done sit in a bar under the scroll view.
            XLLayoutProbe.assertButtonsBelowScroll(
                XLLayoutProbe.flowPage(RevealStepView(result: r, onDone: {})), size: .large, buttonArea: 80,
                "\(r.title) at large")
            // XL text (review round 4): no pinned bar; Share and Done scroll after the card.
            RevealLayoutProbe.assertButtonsScrollWithContent(
                XLLayoutProbe.flowPage(RevealStepView(result: r, onDone: {})), size: .accessibility3,
                "\(r.title) at accessibility3")
        }
    }

    /// The largest text size too: the first night's reveal keeps Share and Done after the card.
    func testFirstRevealButtonsFollowTheCardAtLargestText() {
        let first = RevealResult(
            nightScore: 7.0, position: 1, total: 1, aggregate: 7.0,
            stops: [], person: "Maya", title: "WV Holiday Bar Crawl", bucket: .loved,
            showNightScore: false, showStopScores: false,
            climb: nil, date: "2026-12-08", nightId: "n", rankedNights: 1)
        RevealLayoutProbe.assertButtonsScrollWithContent(
            XLLayoutProbe.flowPage(RevealStepView(result: first, onDone: {})), size: .accessibility5,
            "first night at accessibility5")
    }

    // MARK: "Example" tag

    /// The tag hyphenated to "Exam-ple" when squeezed. It stays one line at its own width.
    func testExampleTagNeverWraps() {
        let caption = UIFont.preferredFont(
            forTextStyle: .caption1,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraLarge)).lineHeight
        let roomy = XLLayoutProbe.fittingSize(ExampleTag(), width: pageWidth)
        let squeezed = XLLayoutProbe.fittingSize(ExampleTag(), width: 40)
        XCTAssertLessThan(squeezed.height, caption * 1.5 + 8, "the tag wrapped: \(squeezed)")
        XCTAssertEqual(squeezed.height, roomy.height, accuracy: 1)
    }

    // MARK: Nights, Spots, Feed fit the width

    func testNightCardFitsTheWidthAtXL() {
        let db = FirstRunExamples.nightDatabase
        let id = db.eveningRank[0]
        let card = NightCard(ev: db.evenings[id]!, rank: 1, score: 0, db: db, fresh: false,
                             bucket: .loved, showScore: false)
        let size = XLLayoutProbe.fittingSize(card, width: pageWidth)
        XCTAssertLessThanOrEqual(size.width, pageWidth + 1)
    }

    func testSpotRowsFitTheWidthAtXL() {
        for (i, spot) in FirstRunExamples.spots.enumerated() {
            let row = SpotRow(index: i + 1, v: spot.venue(id: "example-spot-\(i)", eveningId: ""),
                              ev: nil, score: 0, showScore: false, canSave: false)
            XCTAssertLessThanOrEqual(XLLayoutProbe.fittingSize(row, width: pageWidth).width, pageWidth + 1)
        }
    }

    func testFeedFirstRunFitsTheWidthAtXL() {
        XCTAssertLessThanOrEqual(
            XLLayoutProbe.fittingSize(FeedFirstRunCard(onSync: {}, onSearch: {}), width: pageWidth).width,
            pageWidth + 1)
        XCTAssertLessThanOrEqual(XLLayoutProbe.fittingSize(FeedIntroCards(stage: .two, person: .riley), width: pageWidth).width,
                                 pageWidth + 1)
    }
}
