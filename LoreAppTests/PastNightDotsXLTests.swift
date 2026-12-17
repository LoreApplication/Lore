import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Lines joined with " · " on the past nights screens. As plain text they wrapped after the dot at
/// XL: "From Friday dinner ·", then "2 photos". `ChoiceCardView.MetaLine` breaks them between parts
/// and leaves the dot off there (its rows are tested in CompareCardMetaFlowTests), and VoiceOver
/// reads its parts with commas. So a label that still has " · " is a line that can leave one hanging.
@MainActor
final class PastNightDotsXLTests: XCTestCase {

    private func assertNoPlainDots<V: View>(_ view: V, has expected: [String], _ message: String,
                                            file: StaticString = #filePath, line: UInt = #line) throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view, size: size, height: 5_000) { elements in
                let labels = ScreenElements.labels(elements)
                for part in expected {
                    XCTAssertTrue(labels.contains { $0.contains(part) }, "\(message) at \(size): no \"\(part)\" in \(labels)",
                                  file: file, line: line)
                }
                XCTAssertEqual(labels.filter { $0.contains(" · ") }, [], "\(message) at \(size)", file: file, line: line)
            }
        }
    }

    private let dante = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7288, longitude: -74.0018)

    /// Twelve Loved nights with one Drinks stop each, enough for scores to show.
    private var library: AppDatabase {
        var db = emptyDatabase()
        for i in 0..<12 {
            db.evenings["n\(i)"] = Evening(id: "n\(i)", title: "Night \(i)", person: "Maya", date: "2026-11-01", stopIds: ["s\(i)"])
            db.items["s\(i)"] = Venue(id: "s\(i)", name: "Bar \(i)", category: .drinks, eveningId: "n\(i)", bucket: .loved)
            db.eveningRank.append("n\(i)")
            db.eveningBucket["n\(i)"] = .loved
            db.catRanks[.drinks, default: []].append("s\(i)")
        }
        return db
    }

    func testTheSuggestionCard() throws {
        let card = ImportCard(date: "2026-12-04", stops: [
            MatchedStop(id: "a", place: dante, alternatives: [], arrivedAt: Date(timeIntervalSince1970: 1_796_432_400),
                        photoCount: 3, eventTitle: "Friday dinner", photoIds: ["a1", "a2", "a3"]),
        ])
        let view = ImportCardView(card: card, defaultTitle: "", title: .constant(""), onChangeStop: { _, _ in },
                                  onRemoveStop: { _ in }, onTake: { _, _ in }, onKeep: {}, onEdit: {}, onSkip: {}, onClose: {},
                                  photos: NoImages())
        let time = shortTime(card.stops[0].timeMinutes())
        // The reason is on the date line now: "Friday, Dec 4, 2026 · Friday dinner · 3 photos".
        try assertNoPlainDots(view, has: ["Friday dinner, 3 photos", "\(time), 3 photos"], "card")
    }

    private struct NoImages: ImportPhotoImages {
        func thumbnail(_ id: String) async -> UIImage? { nil }
        func image(_ id: String) async -> UIImage? { nil }
    }

    func testEditNight() throws {
        let model = AppModel()
        model.db = library
        XCTAssertTrue(model.nightScoresVisible, "so the night's line has a score in it")
        try assertNoPlainDots(EditNightView(eveningId: "n1", model: model, isPresented: .constant(true)),
                              has: ["Loved it, ", "#2 in Drinks, Loved it"], "Edit night")
    }

    func testRankEveryStopAndTheReveal() throws {
        var flow = FlowState()
        flow.isImport = true
        flow.title = "Friday dinner"
        flow.person = "Sam"
        flow.date = "2026-12-04"
        flow.stops = [StopDraft(tmpId: "t", name: "Dante", category: .drinks)]
        let full = RankSession(flow: flow, db: library)
        full.rankEveryStop()
        try assertNoPlainDots(RankStepView(flow: .constant(flow), session: full, model: AppModel()),
                              has: ["Stop 1 of 1, Drinks"], "Rank every stop")

        let quick = RankSession(flow: flow, db: emptyDatabase())
        quick.beginSearch(.loved)
        let result = try XCTUnwrap(quick.result)
        try assertNoPlainDots(RevealStepView(result: result, onDone: {}), has: ["Dec 4, 2026, with Sam"], "reveal")
    }

    /// Re-rank, from Nights and from a stop in Edit night.
    func testNightsAndTheReRankSheet() throws {
        let model = AppModel()
        model.db = library
        let night = try XCTUnwrap(model.db.evenings["n1"])
        try assertNoPlainDots(NightCard(ev: night, rank: 2, score: 9, db: model.db, fresh: false),
                              has: ["with Maya, "], "Nights")
        try assertNoPlainDots(RerankView(target: .stop("s1"), model: model, isPresented: .constant(true)),
                              has: ["Now #2 of 12 in Drinks, from Night 1"], "re-rank sheet")
    }

    /// A past night's date in the feed can carry a year, which makes its line long.
    func testTheFeedCard() throws {
        var post = FeedPost(id: "p", who: "maya", initials: "M", when: "10h", title: "Holiday drinks", person: "", score: 8,
                            stops: [FeedStop(name: "Dante", category: .drinks, subtype: "Bar", highlight: false, repeatCount: 1)],
                            rankContext: "a great night", comments: 0)
        post.dateLabel = "Dec 19, 2025"
        try assertNoPlainDots(FeedPostCard(post: .constant(post)), has: ["Dec 19, 2025, 10h"], "feed card")
        try assertNoPlainDots(ExampleFeedPostCard(), has: [], "example feed card")
    }

    /// The reveal's header is centered, so each row of its date line is too.
    func testACenteredLineCentersEachRow() throws {
        let line = ChoiceCardView.MetaFlow(gap: 4, centered: true) {
            Text("Dec 4, 2026")
            Text("·")
            Text("with a lot of old friends")
        }
        .frame(width: 220)
        try ScreenElements.read(line) { elements in
            let labels = ScreenElements.labels(elements)
            func frame(_ label: String) throws -> CGRect {
                try XCTUnwrap(elements.first { $0.accessibilityLabel == label }, "\(labels)").accessibilityFrame
            }
            let date = try frame("Dec 4, 2026"), who = try frame("with a lot of old friends")
            XCTAssertGreaterThanOrEqual(who.minY, date.maxY - 1, "on its own row")
            XCTAssertEqual(date.midX, who.midX, accuracy: 1)
        }
    }
}
