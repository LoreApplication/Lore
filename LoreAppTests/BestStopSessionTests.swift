import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Showdown B (Noah, Dec 14): after a new night is ranked, "Which stop made the night?" picks the
/// best stop across categories. It is stored as the stop's highlight and changes no rank; it can
/// be skipped; a night with fewer than 2 stops never sees it. Offline: a local library and a fake
/// server only.
@MainActor
final class BestStopSessionTests: XCTestCase {

    // MARK: Made-up data

    /// Drinks: Attaboy (Loved), Old Town Bar (Good). Dinner: Via Carota (Loved), Joe's Pizza
    /// (Good). Two nights: a Great one and a Good one.
    private func library() -> AppDatabase {
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "Oysters, then a secret disco", person: "", date: "2026-11-27",
                                    stopIds: ["d1", "c1"])
        db.evenings["n2"] = Evening(id: "n2", title: "Karaoke for Kemi", person: "", date: "2026-12-01",
                                    stopIds: ["d2", "c2"])
        db.items["d1"] = Venue(id: "d1", name: "Attaboy", category: .drinks, eveningId: "n1", bucket: .loved)
        db.items["c1"] = Venue(id: "c1", name: "Via Carota", category: .dinner, eveningId: "n1", bucket: .loved)
        db.items["d2"] = Venue(id: "d2", name: "Old Town Bar", category: .drinks, eveningId: "n2", bucket: .fine)
        db.items["c2"] = Venue(id: "c2", name: "Joe's Pizza", category: .dinner, eveningId: "n2", bucket: .fine)
        db.catRanks[.drinks] = ["d1", "d2"]
        db.catRanks[.dinner] = ["c1", "c2"]
        db.eveningRank = ["n1", "n2"]
        db.eveningBucket = ["n1": .loved, "n2": .fine]
        return db
    }

    /// A mixed night: drinks, then dinner, so no same-category showdown happens.
    private func mixedNight() -> FlowState {
        var f = FlowState()
        f.title = "Rooftop at Westlight → late dumplings in Chinatown"
        f.date = "2026-12-12"
        f.stops = [StopDraft(tmpId: "t1", name: "Westlight", category: .drinks, area: "Williamsburg",
                             timeMinutes: 21 * 60),
                   StopDraft(tmpId: "t2", name: "Nom Wah Tea Parlor", category: .dinner, area: "Chinatown",
                             timeMinutes: 30)]
        return f
    }

    private func id(_ s: RankSession, _ name: String) -> String {
        (s.work.evenings[s.eveningId]?.stopIds ?? []).first { s.work.items[$0]?.name == name } ?? "missing"
    }

    /// Answers the whole ranking (Loved it, and the new one wins every face-off).
    private func rankAll(_ s: RankSession) {
        for _ in 0..<40 where !s.bestStopOpen && !s.finished {
            guard let r = s.ranker else { return XCTFail("the capped flow") }
            switch r.step {
            case .gut, .nightGut: s.beginSearch(.loved)
            default: s.answerCompare(newIsBetter: true)
            }
        }
    }

    /// Every rank the ranking wrote: the lists, the buckets, the nights and their bands.
    private struct Ranks: Equatable {
        let lists: [String: [String]]
        let buckets: [String: String]
        let nights: [String]
        let nightBands: [String: String]
    }

    private func ranks(_ db: AppDatabase) -> Ranks {
        Ranks(lists: Dictionary(uniqueKeysWithValues: db.catRanks.map { ($0.key.rawValue, $0.value) }),
              buckets: db.items.compactMapValues { $0.bucket?.rawValue },
              nights: db.eveningRank,
              nightBands: db.eveningBucket.mapValues(\.rawValue))
    }

    // MARK: No rank changes

    func testPickingTheBestStopChangesNoRank() throws {
        let s = RankSession(flow: mixedNight(), db: library())
        rankAll(s)
        XCTAssertTrue(s.bestStopOpen, "after the ranking, before Saved")
        XCTAssertFalse(s.finished, "nothing is saved until it's answered")

        // The same night, skipped: what the ranking alone writes.
        let skipped = RankSession(flow: mixedNight(), db: library())
        rankAll(skipped)
        skipped.skipBestStop()

        // Pick the dinner over the drinks: a cross-category pick.
        let nomWah = id(s, "Nom Wah Tea Parlor")
        s.pickBestStop(nomWah)
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.work.highlights, [nomWah], "the pick is the night's highlight")
        XCTAssertEqual(s.result?.bestStopId, nomWah)
        let nomWahRow = s.result?.stops.first(where: { $0.name == "Nom Wah Tea Parlor" })
        XCTAssertEqual(nomWahRow?.highlight, true)

        // Same lists, buckets, night order and bands as skipping, name for name.
        func named(_ s: RankSession) -> Ranks {
            let r = ranks(s.work)
            let name: (String) -> String = { $0 == s.eveningId ? "tonight" : (s.work.items[$0]?.name ?? $0) }
            return Ranks(lists: r.lists.mapValues { $0.map(name) },
                         buckets: Dictionary(uniqueKeysWithValues: r.buckets.map { (name($0.key), $0.value) }),
                         nights: r.nights.map(name),
                         nightBands: Dictionary(uniqueKeysWithValues: r.nightBands.map { (name($0.key), $0.value) }))
        }
        XCTAssertEqual(named(s), named(skipped))
        let picked = try XCTUnwrap(s.result), plain = try XCTUnwrap(skipped.result)
        XCTAssertEqual(picked.position, plain.position)
        XCTAssertEqual(picked.nightScore, plain.nightScore)
        XCTAssertEqual(picked.taps, plain.taps, "the pick is not a ranking tap")
        XCTAssertEqual(picked.spots.map(\.name), plain.spots.map(\.name))
        // Each session makes its own stop ids, so placements are compared without them.
        let where_: (SpotPlacement) -> String = {
            "\($0.category.rawValue) #\($0.position) of \($0.total), \($0.bucket.rawValue), est \($0.estimated), \($0.faceOffs)"
        }
        XCTAssertEqual(picked.spots.map { where_($0.placement) }, plain.spots.map { where_($0.placement) })
    }

    // MARK: Skip

    func testSkipSavesTheNightWithNoBestStop() throws {
        let s = RankSession(flow: mixedNight(), db: library())
        rankAll(s)
        XCTAssertTrue(s.bestStopOpen)
        s.skipBestStop()
        XCTAssertTrue(s.finished)
        XCTAssertFalse(s.bestStopOpen)
        XCTAssertTrue(s.work.highlights.isEmpty)
        let result = try XCTUnwrap(s.result)
        XCTAssertNil(result.bestStopId)
        XCTAssertTrue(result.stops.allSatisfy { !$0.highlight })
        XCTAssertEqual(result.spots.count, 2)
        // Nothing after saving changes it.
        s.pickBestStop(id(s, "Westlight"))
        XCTAssertTrue(s.work.highlights.isEmpty)
        s.skipBestStop()
        XCTAssertNil(s.result?.bestStopId)
    }

    /// Undo on the moment takes back the ranking's last tap; a pick that isn't tonight's does nothing.
    func testUndoFromTheMomentAndStrayPicks() {
        let s = RankSession(flow: mixedNight(), db: library())
        rankAll(s)
        s.pickBestStop("d1")
        XCTAssertTrue(s.bestStopOpen, "Attaboy isn't on tonight's night")
        XCTAssertTrue(s.work.highlights.isEmpty)
        XCTAssertTrue(s.canUndo)
        s.undoCompare()
        XCTAssertFalse(s.bestStopOpen)
        XCTAssertFalse(s.finished)
        XCTAssertNotEqual(s.ranker?.step, .done)
        rankAll(s)
        XCTAssertTrue(s.bestStopOpen, "back after answering again")
    }

    // MARK: Single-stop nights

    func testASingleStopNightSkipsTheMoment() throws {
        var f = mixedNight()
        f.stops = [f.stops[0]]
        let s = RankSession(flow: f, db: library())
        var sawMoment = false
        for _ in 0..<20 where !s.finished {
            sawMoment = sawMoment || s.bestStopOpen
            guard let r = s.ranker else { return XCTFail("the capped flow") }
            if case .gut = r.step { s.beginSearch(.loved) } else { s.answerCompare(newIsBetter: true) }
        }
        XCTAssertTrue(s.finished, "saved straight after the ranking")
        XCTAssertFalse(sawMoment || s.bestStopOpen)
        XCTAssertTrue(s.work.highlights.isEmpty)
        XCTAssertNil(s.result?.bestStopId)
        s.pickBestStop(id(s, "Westlight"))
        XCTAssertTrue(s.work.highlights.isEmpty, "no moment, so no pick")
    }

    func testANightWithNoStopsSkipsTheMoment() {
        var f = FlowState()
        f.title = "Rooftop at Westlight → late dumplings in Chinatown"
        let s = RankSession(flow: f, db: emptyDatabase())
        s.beginSearch(.loved)
        XCTAssertTrue(s.finished)
        XCTAssertFalse(s.bestStopOpen)
    }

    // MARK: Saved, through the existing highlight column

    private final class FakeServer: EditNightServer {
        private(set) var inserted: [SyncStop] = []
        func syncNight(id: String, title: String, person: String, date: String, score: Double?, bucket: Bucket?,
                       rankIndex: Int?, stops: [SyncStop], taggedFromNightId: String?) async throws -> [String] {
            inserted = stops
            return []
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws {}
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {}
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    func testThePickIsSavedAsTheStopsHighlight() async {
        let model = AppModel(), server = FakeServer()
        model.editNightServer = server
        model.db = library()
        let s = RankSession(flow: mixedNight(), db: model.db)
        rankAll(s)
        s.pickBestStop(id(s, "Nom Wah Tea Parlor"))
        model.commit(s.work, addedId: s.eveningId)
        await model.serverWritesDone()
        XCTAssertEqual(server.inserted.map(\.name), ["Westlight", "Nom Wah Tea Parlor"])
        XCTAssertEqual(server.inserted.map(\.highlight), [false, true])
        XCTAssertTrue(server.inserted.allSatisfy { $0.bucket != nil && $0.categoryRank != nil }, "ranked as usual")
    }

    // MARK: The screen

    func testTheMomentHasACardPerStopAndSkip() throws {
        let s = RankSession(flow: mixedNight(), db: library())
        rankAll(s)
        s.climbs = []   // the climb screens come first; this reads the moment after them
        let screen = RankFunFlowView(session: s, loadsPhotos: false).padding(18)
        let westlight = "Westlight, " + RankFunCopy.meta(["Drinks", "Williamsburg"])
        let nomWah = "Nom Wah Tea Parlor, " + RankFunCopy.meta(["Dinner", "Chinatown"])
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(screen, size: size, height: 2_400) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains(RankFunCopy.bestStopTitle), "\(labels)")
                XCTAssertNotNil(ScreenElements.button(westlight, in: elements), "\(labels)")
                XCTAssertNotNil(ScreenElements.button(nomWah, in: elements), "\(labels)")
                let skip = try XCTUnwrap(ScreenElements.button("Skip", in: elements), "\(labels)")
                XCTAssertGreaterThanOrEqual(skip.accessibilityFrame.height, 44)
                XCTAssertNil(ScreenElements.button("Too tough", in: elements), "nothing to tie")
            }
        }
        try ScreenElements.read(screen) { elements in
            XCTAssertTrue(try XCTUnwrap(ScreenElements.button("Skip", in: elements)).accessibilityActivate())
        }
        XCTAssertTrue(s.finished, "Skip saves the night")
        XCTAssertNil(s.result?.bestStopId)
    }
}
