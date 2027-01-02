import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Ben's #134 review of the logging and ranking screens (#107): at accessibility XL text and at
/// normal text, the bottom button never covers content, the date pill stays one line, the
/// compare actions stay in view, and dates read "Dec 6, 2026" in the flow.
@MainActor
final class LogAndRankXLTests: XCTestCase {

    private func stop(_ name: String, _ category: LoreCore.Category, _ minutes: Int, area: String? = nil,
                      highlight: Bool = false) -> StopDraft {
        StopDraft(tmpId: IDGen.next(), name: name, category: category, highlight: highlight,
                  area: area, timeMinutes: minutes)
    }

    private func logNight(stops: Bool) -> some View {
        var flow = FlowState()
        flow.date = "2026-12-06"
        if stops {
            flow.title = "WV Holiday Bar Crawl"
            flow.stops = [stop("Los Tacos No. 1", .dinner, 19 * 60 + 40, area: "Chelsea"),
                          stop("High Line", .activity, 21 * 60 + 15, area: "Chelsea"),
                          stop("Dante", .drinks, 22 * 60 + 30, area: "West Village", highlight: true)]
        }
        return XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {}, inSteps: false))
    }

    /// "Rank this night" covered the second stop's photo tile at normal text. At standard sizes
    /// the form scrolls in a view that stops above the button's bar.
    func testRankButtonNeverCoversContent() {
        for withStops in [true, false] {
            XLLayoutProbe.assertButtonsBelowScroll(logNight(stops: withStops), size: .large,
                                                   "stops: \(withStops), large")
        }
    }

    /// At XL a pinned "Rank this night" bar cut the helper line. At accessibility sizes the
    /// button now follows the form inside the scroll view (ScreenWithActions), so nothing is
    /// pinned: the scroll view runs to the bottom of the page.
    func testRankButtonScrollsWithTheFormAtXL() {
        for withStops in [true, false] {
            guard let main = XLLayoutProbe.scrollViews(logNight(stops: withStops), size: .accessibility3).first else {
                XCTFail("stops: \(withStops): no scroll view")
                continue
            }
            let pageBottom = XLLayoutProbe.phone.height - XLLayoutProbe.pagePadding
            XCTAssertEqual(main.frame.maxY, pageBottom, accuracy: 1,
                           "stops: \(withStops): something is pinned under the form (\(main.frame))")
        }
    }

    /// The date pill wrapped into a tall oval at XL. Its label is one line, even when squeezed.
    func testDatePillIsOneLineAtXL() {
        let line = UIFont.preferredFont(
            forTextStyle: .body,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraLarge)).lineHeight
        for width in [CGFloat(357), 180] {
            let size = XLLayoutProbe.fittingSize(DatePillLabel(text: "Dec 6, 2026"), width: width)
            // One line plus the pill's 8pt top and bottom padding.
            XCTAssertLessThan(size.height, line * 1.5 + 16, "the date pill wrapped at width \(width): \(size)")
        }
    }

    /// The compare actions were below the fold at XL. The cards scroll in a view that stops
    /// above Undo / Skip / Too tough, so they are always in view.
    func testCompareActionsStayInViewAtXL() {
        let new = CardData(title: "WV Holiday Bar Crawl", sub: "Dec 6, 2026 · with Sam", isNight: true,
                           stops: [("Los Tacos No. 1", .dinner, false), ("Dante", .drinks, true)])
        let old = CardData(title: "Rooftop Fridays", sub: "Nov 21, 2026", isNight: true,
                           stops: [("Westlight", .drinks, false)])
        let view = VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How did it stack up?", sub: "Now the night as a whole")
            CompareCardView(newCard: new, oppCard: old, canUndo: true, onChoose: { _ in })
        }
        XLLayoutProbe.assertButtonsBelowScroll(XLLayoutProbe.flowPage(view), size: .accessibility3,
                                               buttonArea: 30, "rank-compare at XL")
    }

    /// Round 4: at XL only one card showed; the second was off screen. At accessibility sizes the
    /// cards are compact (title and date line), so on a 393x852 phone at AX3 both fit with the
    /// header and Undo / Skip / Too tough, with no scrolling.
    func testBothCompareCardsFitOnOneScreenAtXL() {
        XCTAssertTrue(CompareCardView.compactCards(at: .accessibility3))
        XCTAssertFalse(CompareCardView.compactCards(at: .large))

        let new = CardData(title: "WV Holiday Bar Crawl", sub: "Dec 6, 2026 · with Sam", isNight: true,
                           stops: [("Los Tacos No. 1", .dinner, false), ("Dante", .drinks, true)])
        let old = CardData(title: "Rooftop Fridays", sub: "Nov 21, 2026", isNight: true,
                           stops: [("Westlight", .drinks, false)])
        let screen = VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How did it stack up?", sub: "Now the night as a whole", onClose: {})
            ProgressDots(done: 2, total: 3).padding(.bottom, Theme.spaceLG)
            CompareCardView(newCard: new, oppCard: old, canUndo: true, onChoose: { _ in })
        }
        // The phone's safe areas (59pt status bar, 34pt home indicator), which a test window lacks.
        let page = XLLayoutProbe.flowPage(screen).padding(.top, 59).padding(.bottom, 34)
        guard let cards = XLLayoutProbe.scrollViews(page, size: .accessibility3).first else {
            return XCTFail("no scroll view around the compare cards")
        }
        XCTAssertLessThanOrEqual(cards.contentHeight, cards.frame.height + 1,
                                 "the two cards don't both fit on screen at AX3 (\(cards))")
    }

    /// Round 4: at XL the "…a night is more than its parts." tip pushed the first option below
    /// the fold. At accessibility sizes it goes under the options; at standard sizes it stays above.
    func testTriageTipMovesBelowOptionsAtXL() {
        XCTAssertTrue(TriageCardView.hintBelowOptions(at: .accessibility1))
        XCTAssertTrue(TriageCardView.hintBelowOptions(at: .accessibility3))
        XCTAssertFalse(TriageCardView.hintBelowOptions(at: .large))
        XCTAssertFalse(TriageCardView.hintBelowOptions(at: .xxxLarge))
    }

    // MARK: One date format

    func testCompareCardsShowTheYear() throws {
        var db = emptyDatabase()
        db.evenings["old"] = Evening(id: "old", title: "Rooftop Fridays", person: "", date: "2026-11-21",
                                     stopIds: [])
        db.eveningRank = ["old"]
        db.eveningBucket["old"] = .loved
        var flow = FlowState()
        flow.title = "WV Holiday Bar Crawl"
        flow.person = "Sam"
        flow.date = "2026-12-06"
        flow.stops = [StopDraft(tmpId: "t1", name: "Los Tacos No. 1", category: .dinner)]
        let s = RankSession(flow: flow, db: db)
        s.beginSearch(.loved)   // the stop: nothing else in Dinner, placed without a comparison
        s.beginSearch(.loved)   // the night: compared with "Rooftop Fridays"
        let cards = try XCTUnwrap(s.compareCards())
        XCTAssertEqual(cards.newCard.sub, "Dec 6, 2026 · with Sam")
        XCTAssertEqual(cards.oppCard.sub, "Nov 21, 2026")
    }
}
