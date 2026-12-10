import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Ben's #134 review of the logging and ranking screens (#107): at accessibility XL text and at
/// normal text, the bottom button never covers content, the date pill stays one line, the
/// compare actions stay in view, and dates read "Dec 6, 2026" everywhere in the flow.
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
    /// normal text. It now follows the content whenever the content is taller than the screen.
    func testRankButtonNeverCoversContent() {
        for withStops in [true, false] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let elements = XLLayoutProbe.elements(logNight(stops: withStops), size: size)
                XCTAssertEqual(XLLayoutProbe.covered(by: "Rank this night", in: elements), [],
                               "stops: \(withStops), \(size)")
                XCTAssertEqual(XLLayoutProbe.offTheSides(elements), [], "stops: \(withStops), \(size)")
            }
        }
    }

    /// The date pill wrapped into a tall oval at XL. It is one line now, on its own row.
    func testDatePillIsOneLineAtXL() throws {
        let elements = XLLayoutProbe.elements(logNight(stops: false), size: .accessibility3)
        let pill = try XCTUnwrap(elements.first { $0.label == "Dec 6, 2026" },
                                 "labels: \(elements.map(\.label))")
        let line = UIFont.preferredFont(
            forTextStyle: .body,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraLarge)).lineHeight
        XCTAssertLessThan(pill.frame.height, line * 1.6, "the date pill wrapped: \(pill.frame)")
    }

    /// The compare actions were below the fold at XL. They stay under the cards, in view.
    func testCompareActionsStayInViewAtXL() throws {
        let new = CardData(title: "Tacos and a long walk", sub: "Dec 6, 2026 · with Sam", isNight: true,
                           stops: [("Los Tacos No. 1", .dinner, false), ("Dante", .drinks, true)])
        let old = CardData(title: "Rooftop Fridays", sub: "Nov 21, 2026", isNight: true,
                           stops: [("Westlight", .drinks, false)])
        let view = VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How did it stack up?", sub: "Now the night as a whole")
            CompareCardView(newCard: new, oppCard: old, canUndo: true, onChoose: { _ in })
        }
        let elements = XLLayoutProbe.elements(XLLayoutProbe.flowPage(view), size: .accessibility3)
        for action in ["Undo", "Skip", "Too tough"] {
            let e = try XCTUnwrap(XLLayoutProbe.find(action, in: elements), action)
            XCTAssertLessThanOrEqual(e.frame.maxY, XLLayoutProbe.phone.height, "\(action) is out of view")
        }
        XCTAssertEqual(XLLayoutProbe.offTheSides(elements), [])
    }

    /// The triage rows ("Loved it" with its "suggested" tag) fit the screen at XL.
    func testTriageRowsFitAtXL() throws {
        let view = TriageCardView(name: "Tacos and a long walk", isEvening: true, person: "Sam",
                                  hint: "You've ranked the stops — but a night is more than its parts.",
                                  seed: .loved, onPick: { _ in })
        let elements = XLLayoutProbe.elements(XLLayoutProbe.flowPage(view), size: .accessibility3, height: 2400)
        XCTAssertNotNil(XLLayoutProbe.find("Loved it", in: elements), "labels: \(elements.map(\.label))")
        XCTAssertEqual(XLLayoutProbe.offTheSides(elements), [])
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

    func testRevealShowsTheYear() {
        let result = RevealResult(
            nightScore: 9.4, position: 1, total: 12, aggregate: 8.8,
            stops: [], person: "Sam", title: "Tacos and a long walk", bucket: .loved,
            showNightScore: true, showStopScores: true, date: "2026-12-06")
        let elements = XLLayoutProbe.elements(XLLayoutProbe.flowPage(RevealStepView(result: result, onDone: {})),
                                              size: .large)
        XCTAssertTrue(elements.contains { $0.label.contains("Dec 6, 2026") }, "labels: \(elements.map(\.label))")
    }
}
