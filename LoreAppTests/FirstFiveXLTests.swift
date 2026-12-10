import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Ben's #134 review of the first-five-minutes screens (#126) at accessibility XL text: the
/// reveal's buttons cover nothing, and the example night, spot rows and feed card keep their
/// text at full width instead of one word per line.
@MainActor
final class FirstFiveXLTests: XCTestCase {

    // MARK: Reveal with the "Scores unlock" card

    private func reveal(_ result: RevealResult) -> some View {
        XLLayoutProbe.flowPage(RevealStepView(result: result, onDone: {}))
    }

    func testRevealButtonsCoverNothingWhileScoresAreLocked() {
        let locked = RevealResult(
            nightScore: 6.1, position: 3, total: 4, aggregate: 6.0,
            stops: [], person: "", title: "Noah's Friday night", bucket: .fine,
            showNightScore: false, showStopScores: false,
            climb: RevealClimb(title: "Karaoke on 2nd Ave", wasPosition: 3, nowPosition: 4),
            date: "2026-12-05", nightId: "n", rankedNights: 4)
        let first = RevealResult(
            nightScore: 7.0, position: 1, total: 1, aggregate: 7.0,
            stops: [], person: "Maya", title: "Tacos and a long walk", bucket: .loved,
            showNightScore: false, showStopScores: false,
            climb: nil, date: "2026-12-08", nightId: "n", rankedNights: 1)
        for r in [locked, first] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let elements = XLLayoutProbe.elements(reveal(r), size: size)
                XCTAssertTrue(elements.contains { $0.label.contains("Scores unlock at") },
                              "\(r.title) at \(size): \(elements.map(\.label))")
                XCTAssertEqual(XLLayoutProbe.covered(by: "Share the card", in: elements), [], "\(r.title) at \(size)")
                XCTAssertEqual(XLLayoutProbe.covered(by: "Done", in: elements), [], "\(r.title) at \(size)")
                XCTAssertEqual(XLLayoutProbe.offTheSides(elements), [], "\(r.title) at \(size)")
            }
        }
    }

    // MARK: Nights, Spots, Feed

    /// The example night's title went one word per line and its first chip was cut to "Los / Taco".
    func testNightCardKeepsFullWidthAtXL() {
        let db = FirstRunExamples.nightDatabase
        let id = db.eveningRank[0]
        let card = NightCard(ev: db.evenings[id]!, rank: 1, score: 0, db: db, fresh: false,
                             bucket: .loved, showScore: false)
        let elements = XLLayoutProbe.elements(XLLayoutProbe.flowPage(card), size: .accessibility3)
        XCTAssertNotNil(XLLayoutProbe.find(FirstRunExamples.nightTitle, in: elements),
                        "labels: \(elements.map(\.label))")
        XCTAssertEqual(XLLayoutProbe.wordStacks(elements), [])
        XCTAssertEqual(XLLayoutProbe.offTheSides(elements), [])
    }

    func testSpotRowKeepsFullWidthAtXL() {
        let rows = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(FirstRunExamples.spots.enumerated()), id: \.offset) { i, spot in
                SpotRow(index: i + 1, v: spot.venue(id: "example-spot-\(i)", eveningId: ""),
                        ev: nil, score: 0, showScore: false, canSave: false)
            }
        }
        let elements = XLLayoutProbe.elements(XLLayoutProbe.flowPage(rows), size: .accessibility3)
        XCTAssertTrue(elements.contains { $0.label.contains("$$$") }, "labels: \(elements.map(\.label))")
        XCTAssertEqual(XLLayoutProbe.wordStacks(elements), [])
        XCTAssertEqual(XLLayoutProbe.offTheSides(elements), [])
    }

    /// "Friends / already / on Lore" and "Matched / from your / contacts" stacked word by word.
    func testFeedFirstRunRowsKeepFullWidthAtXL() {
        let view = VStack(spacing: Theme.spaceMD) {
            FeedFirstRunCard(onSync: {}, onSearch: {})
            ExampleFeedPostCard()
        }
        let elements = XLLayoutProbe.elements(XLLayoutProbe.flowPage(view), size: .accessibility3, height: 2400)
        XCTAssertEqual(XLLayoutProbe.wordStacks(elements), [])
        XCTAssertEqual(XLLayoutProbe.offTheSides(elements), [])
    }
}
