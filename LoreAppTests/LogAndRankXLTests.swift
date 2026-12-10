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
            flow.title = "Tacos and a long walk"
            flow.stops = [stop("Los Tacos No. 1", .dinner, 19 * 60 + 40, area: "Chelsea"),
                          stop("High Line", .activity, 21 * 60 + 15, area: "Chelsea"),
                          stop("Dante", .drinks, 22 * 60 + 30, area: "West Village", highlight: true)]
        }
        return XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {}))
    }

    /// "Rank this night" covered the helper text at XL and the second stop's photo tile at
    /// normal text. The form now scrolls in a view that stops above the button.
    func testRankButtonNeverCoversContent() {
        for withStops in [true, false] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                XLLayoutProbe.assertButtonsBelowScroll(logNight(stops: withStops), size: size,
                                                       "stops: \(withStops), \(size)")
            }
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
        let new = CardData(title: "Tacos and a long walk", sub: "Dec 6, 2026 · with Sam", isNight: true,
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

    // MARK: One date format

    func testCompareCardsShowTheYear() throws {
        var db = emptyDatabase()
        db.evenings["old"] = Evening(id: "old", title: "Rooftop Fridays", person: "", date: "2026-11-21",
                                     stopIds: [])
        db.eveningRank = ["old"]
        db.eveningBucket["old"] = .loved
        var flow = FlowState()
        flow.title = "Tacos and a long walk"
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
