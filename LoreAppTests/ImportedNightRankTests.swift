import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Ranking a suggested past night (Ben, Dec 13): one gut take for the night, up to two "Which was
/// better?" comparisons, and stops that copy the take. "Rank every stop" opens the full ranking,
/// and Re-rank works on these nights like on any other. The cap and where things land are tested
/// in LoreCore's ImportedNightRankingTests. Offline: the server is a fake.
@MainActor
final class ImportedNightRankTests: XCTestCase {

    // MARK: Made-up data

    /// Friday dinner: Dante and Westlight (Drinks), then Smalls (Activity).
    private func flow(takes: [Bucket?] = [nil, nil, nil], isImport: Bool = true) -> FlowState {
        var flow = FlowState()
        flow.isImport = isImport
        flow.phase = "rank"
        flow.title = "Friday dinner"
        flow.date = "2026-12-04"
        let stops: [(String, LoreCore.Category)] = [("Dante", .drinks), ("Westlight", .drinks), ("Smalls", .activity)]
        flow.stops = zip(stops, takes).enumerated().map { i, s in
            StopDraft(tmpId: "t\(i)", name: s.0.0, category: s.0.1, timeMinutes: (19 + i) * 60, take: s.1)
        }
        return flow
    }

    /// `nights` nights of one bucket, best first, each with one Drinks stop of the same bucket.
    private func library(_ nights: Int, _ bucket: Bucket = .loved) -> AppDatabase {
        var db = emptyDatabase()
        for i in 0..<nights {
            db.evenings["n\(i)"] = Evening(id: "n\(i)", title: "Night \(i)", person: "", date: "2026-11-01", stopIds: ["s\(i)"])
            db.items["s\(i)"] = Venue(id: "s\(i)", name: "Bar \(i)", category: .drinks, eveningId: "n\(i)", bucket: bucket)
            db.eveningRank.append("n\(i)")
            db.eveningBucket["n\(i)"] = bucket
            db.catRanks[.drinks, default: []].append("s\(i)")
        }
        return db
    }

    private func bucketsByName(_ s: RankSession) -> [String: Bucket] {
        let ids = s.work.evenings[s.eveningId]?.stopIds ?? []
        return Dictionary(uniqueKeysWithValues: ids.compactMap { id in
            s.work.items[id].flatMap { v in v.bucket.map { (v.name, $0) } }
        })
    }

    /// Answers until the session is done, and says how many comparisons it took.
    @discardableResult
    private func answer(_ s: RankSession, newIsBetter: Bool = true) -> Int {
        var asked = 0
        while !s.finished {
            XCTAssertEqual(s.mode, "compare")
            s.answerCompare(newIsBetter: newIsBetter)
            asked += 1
            if asked > 50 { XCTFail("never finishes"); break }
        }
        return asked
    }

    // MARK: One take

    /// Nothing to compare with, so one tap is the whole ranking.
    func testOneTakeRanksTheNightAndItsStops() throws {
        for take in [Bucket.loved, .fine, .meh] {
            let s = RankSession(flow: flow(), db: emptyDatabase())
            XCTAssertTrue(s.oneTake)
            XCTAssertEqual(s.stage, "evening", "starts on the night, not on a stop")
            XCTAssertEqual(s.mode, "eveningTriage")
            s.beginSearch(take)
            // Two loved bars and nothing else: only which of the two was better.
            if take == .loved {
                XCTAssertEqual(s.stage, "venue")
                XCTAssertNotNil(s.faceOff())
                s.answerCompare(newIsBetter: false)
            }
            XCTAssertTrue(s.finished)
            XCTAssertEqual(s.work.eveningRank, [s.eveningId])
            XCTAssertEqual(s.work.eveningBucket, [s.eveningId: take])
            XCTAssertEqual(bucketsByName(s), ["Dante": take, "Westlight": take, "Smalls": take])
            let ids = try XCTUnwrap(s.work.evenings[s.eveningId]?.stopIds)
            XCTAssertEqual(s.work.catRanks[.drinks], [ids[0], ids[1]])
            XCTAssertEqual(s.work.catRanks[.activity], [ids[2]])
            XCTAssertEqual(s.result?.position, 1)
            XCTAssertEqual(s.result?.stops.map(\.bucket), [take, take, take])
        }
    }

    func testAtMostFiveComparisonsForTheNightAndAFewForItsStops() {
        for nights in [0, 1, 2, 3, 10, 30] {
            let s = RankSession(flow: flow(), db: library(nights))
            s.beginSearch(.loved)
            var night = 0
            while !s.finished, s.stage == "evening" { s.answerCompare(newIsBetter: false); night += 1 }
            XCTAssertLessThanOrEqual(night, 5, "\(nights) nights")
            XCTAssertEqual(night == 0, nights == 0)
            XCTAssertLessThanOrEqual(answer(s, newIsBetter: false), 8, "\(nights) nights")
        }
        let other = RankSession(flow: flow(), db: library(30, .fine))
        other.beginSearch(.loved)
        XCTAssertTrue(other.finished || other.stage == "venue", "no Loved night to compare with")
    }

    /// A night you log yourself is ranked in full, every stop and the night, through #213's capped
    /// flow (rank-fun R3): a gut take per stop, the night's take pre-filled from its stops, and a
    /// capped number of taps. (Before #213 it asked every comparison it took, 9 or more here; R3 caps that.)
    func testANightYouLogYourselfIsStillRankedInFull() throws {
        let s = RankSession(flow: flow(isImport: false), db: library(30))
        XCTAssertFalse(s.oneTake)
        XCTAssertNil(s.sameTakeNote)
        XCTAssertFalse(s.canRankEveryStop)
        XCTAssertNotNil(s.ranker, "a night you log yourself uses the capped flow")
        var takes = 0, asked = 0
        while !s.finished && takes + asked < 30 {
            if s.mode == "compare" { s.answerCompare(newIsBetter: true); asked += 1 } else { s.beginSearch(.loved); takes += 1 }
        }
        XCTAssertTrue(s.finished)
        XCTAssertEqual(takes, 3, "a gut take per stop; the night's is pre-filled")
        XCTAssertGreaterThan(asked, 2)
        XCTAssertLessThanOrEqual(takes + asked, LogRankCaps.standard.perLog + 5)
        XCTAssertTrue(s.work.eveningRank.contains(s.eveningId))
        let ids = try XCTUnwrap(s.work.evenings[s.eveningId]?.stopIds)
        XCTAssertTrue(ids.allSatisfy { s.work.items[$0]?.bucket == .loved }, "every stop is ranked")
    }

    /// The bar you like best is #1, not somewhere in the middle (Noah, Dec 28 2026).
    func testALovedStopLandsWhereItsAnswersPutIt() throws {
        for better in [true, false] {
            let s = RankSession(flow: flow(takes: [nil, .fine, nil]), db: library(4))
            s.beginSearch(.loved)
            answer(s, newIsBetter: better)
            let ids = try XCTUnwrap(s.work.evenings[s.eveningId]?.stopIds)
            let loved = s.work.catRanks[.drinks]?.filter { s.work.items[$0]?.bucket == .loved }
            XCTAssertEqual(loved, better ? [ids[0], "s0", "s1", "s2", "s3"] : ["s0", "s1", "s2", "s3", ids[0]])
        }
    }

    /// Backing out of a stop's first question asks for its take again, and the night stays placed.
    func testBackingOutOfAStopsFirstQuestion() {
        let s = RankSession(flow: flow(takes: [nil, .meh, nil]), db: library(3))
        s.beginSearch(.loved)
        while s.stage == "evening" { s.answerCompare(newIsBetter: true) }
        XCTAssertEqual(s.curName, "Dante")
        s.undoCompare()
        XCTAssertEqual(s.mode, "triage")
        s.beginSearch(.fine)
        XCTAssertTrue(s.finished, "a Fine stop isn't asked about")
        XCTAssertEqual(bucketsByName(s), ["Dante": .fine, "Westlight": .meh, "Smalls": .loved])
        XCTAssertEqual(s.work.eveningRank.first, s.eveningId)
    }

    /// The one bad bar on a great night.
    func testAStopWithItsOwnTakeKeepsIt() throws {
        let s = RankSession(flow: flow(takes: [nil, .meh, nil]), db: library(2))
        s.beginSearch(.loved)
        answer(s)
        XCTAssertEqual(bucketsByName(s), ["Dante": .loved, "Westlight": .meh, "Smalls": .loved])
        let ids = try XCTUnwrap(s.work.evenings[s.eveningId]?.stopIds)
        XCTAssertEqual(s.work.catRanks[.drinks], [ids[0], "s0", "s1", ids[1]])
        XCTAssertEqual(s.work.eveningBucket[s.eveningId], .loved, "the night's take is its own")
    }

    /// Nothing is placed until the night is, so undoing leaves the library as it was.
    func testUndoingGoesBackToTheTakeAndPlacesNothing() {
        let db = library(5)
        let s = RankSession(flow: flow(), db: db)
        s.beginSearch(.loved)
        s.answerCompare(newIsBetter: true)
        s.undoCompare()
        s.undoCompare()
        XCTAssertEqual(s.mode, "eveningTriage")
        XCTAssertTrue(s.oneTake)
        XCTAssertTrue(bucketsByName(s).isEmpty)
        XCTAssertEqual(s.work.catRanks, db.catRanks)
        XCTAssertEqual(s.work.eveningRank, db.eveningRank)
        s.beginSearch(.meh)
        XCTAssertTrue(s.finished)
        XCTAssertEqual(Set(bucketsByName(s).values), [.meh], "the take that counts is the last one")
    }

    func testTheNoteSaysWhatTheTakeDoesToTheStops() {
        func note(_ takes: [Bucket?]) -> String? {
            var f = flow(takes: takes + Array(repeating: nil, count: 3 - takes.count))
            f.stops = Array(f.stops.prefix(takes.count))
            return RankSession(flow: f, db: emptyDatabase()).sameTakeNote
        }
        XCTAssertEqual(note([nil]), "Its stop gets the same take.")
        XCTAssertEqual(note([.meh]), "Its stop keeps its own take: Dante (Not great).")
        XCTAssertEqual(note([nil, nil, nil]), "Its stops get the same take.")
        XCTAssertEqual(note([nil, .meh, nil]), "Its stops get the same take, except Westlight (Not great).")
        XCTAssertEqual(note([.fine, .meh, nil]),
                       "Its stops get the same take, except Dante (It was fine) and Westlight (Not great).")
        XCTAssertEqual(note([.fine, .meh, .loved]),
                       "Its stops keep their own takes: Dante (It was fine), Westlight (Not great) and Smalls (Loved it).")
    }

    // MARK: Rank every stop

    /// The full ranking: a take on every stop and the night, and as many comparisons as it takes.
    /// (It used to be compared with a night you log yourself, question for question; since #213 a
    /// night you log runs the capped rank-fun flow, while "Rank every stop" stays this full ranking.)
    func testRankEveryStopIsTheFullRanking() {
        func run(_ s: RankSession) -> (log: [String], ranks: [Int]) {
            var log: [String] = []
            while !s.finished, log.count < 100 {
                if s.mode == "compare" {
                    log.append("\(s.curName) or \(s.compareCards()?.oppCard.title ?? "")")
                    s.answerCompare(newIsBetter: log.count.isMultiple(of: 2))
                } else {
                    log.append("take on \(s.curName)")
                    s.beginSearch(.loved)
                }
            }
            let ids = s.work.evenings[s.eveningId]?.stopIds ?? []
            let stops = ids.map { id in s.work.items[id].flatMap { s.work.catRanks[$0.category]?.firstIndex(of: id) } ?? -1 }
            return (log, stops + [s.work.eveningRank.firstIndex(of: s.eveningId) ?? -1])
        }
        let past = RankSession(flow: flow(), db: library(20))
        past.rankEveryStop()
        XCTAssertFalse(past.oneTake)
        XCTAssertEqual(past.stage, "venue")
        let a = run(past)
        XCTAssertEqual(a.log.filter { $0.hasPrefix("take on ") },
                       ["take on Dante", "take on Westlight", "take on Smalls", "take on Friday dinner"])
        XCTAssertTrue(a.ranks.allSatisfy { $0 >= 0 }, "every stop and the night are ranked")
        XCTAssertGreaterThan(a.log.filter { $0.hasPrefix("Friday dinner or") }.count, 2, "no cap in the full ranking")
    }

    /// A take picked on the card isn't thrown away: it's marked on its stop.
    func testRankEveryStopMarksATakePickedOnTheCard() {
        let s = RankSession(flow: flow(takes: [nil, .meh, nil]), db: emptyDatabase())
        XCTAssertNil(s.curStopTake)
        s.rankEveryStop()
        XCTAssertNil(s.curStopTake)
        s.beginSearch(.loved)
        XCTAssertEqual(s.curName, "Westlight")
        XCTAssertEqual(s.curStopTake, .meh)
    }

    func testRankEveryStopIsOfferedOnlyBeforeATake() {
        let s = RankSession(flow: flow(), db: library(5))
        XCTAssertTrue(s.canRankEveryStop)
        s.beginSearch(.loved)
        XCTAssertFalse(s.canRankEveryStop)
        s.rankEveryStop()
        XCTAssertEqual(s.mode, "compare", "does nothing halfway through a comparison")
        s.undoCompare()
        XCTAssertTrue(s.canRankEveryStop)
    }

    // MARK: Saving, then re-ranking

    private final class FakeServer: EditNightServer {
        private(set) var inserted: [SyncStop] = []
        private(set) var nightRanks: [NightRankRow] = []
        private(set) var stopRanks: [StopRankRow] = []
        func syncNight(id: String, title: String, person: String, date: String, score: Double?, bucket: Bucket?,
                       rankIndex: Int?, stops: [SyncStop], taggedFromNightId: String?) async throws -> [String] {
            inserted = stops
            return []
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws {}
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            nightRanks = nights
            stopRanks = stops
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    /// A model with three Loved nights and one kept past night, saved to a fake server.
    private func saved(take: Bucket = .loved) async -> (model: AppModel, server: FakeServer, night: String) {
        let model = AppModel(), server = FakeServer()
        model.editNightServer = server
        model.db = library(3)
        let s = RankSession(flow: flow(takes: [nil, .meh, nil]), db: model.db)
        s.beginSearch(take)
        answer(s, newIsBetter: false)
        model.commit(s.work, addedId: s.eveningId)
        await model.serverWritesDone()
        return (model, server, s.eveningId)
    }

    /// A stop is never saved without its rank, copied takes included.
    func testEveryStopIsSavedWithItsTakeAndRank() async {
        let (model, server, _) = await saved()
        XCTAssertEqual(server.inserted.map(\.name), ["Dante", "Westlight", "Smalls"])
        XCTAssertEqual(server.inserted.map(\.bucket), [.loved, .meh, .loved])
        for stop in server.inserted {
            XCTAssertEqual(stop.categoryRank, model.db.catRanks[stop.category]?.firstIndex(of: stop.id), stop.name)
        }
    }

    /// Press and hold on Nights, then Re-rank (and Re-rank night in Edit night): the full
    /// comparisons against every other night. The stops keep the takes they copied.
    func testReRankingTheNightLater() async throws {
        let (model, server, night) = await saved()
        XCTAssertEqual(model.db.eveningRank.last, night)
        let before = model.db.items.mapValues(\.bucket)
        let s = RankSession(rerank: .night(night), db: model.db)
        XCTAssertTrue(s.isValid)
        XCTAssertFalse(s.oneTake, "a re-rank is never capped")
        XCTAssertEqual(s.originalBucket, .loved)
        XCTAssertEqual(s.currentPositionText, "#4 of 4")
        s.beginSearch(.loved)
        answer(s)
        model.applyRerank(s.work)
        await model.serverWritesDone()
        XCTAssertEqual(model.db.eveningRank, [night, "n0", "n1", "n2"])
        XCTAssertEqual(server.nightRanks.map(\.id), [night, "n0", "n1", "n2"])
        XCTAssertEqual(model.db.items.mapValues(\.bucket), before)
    }

    /// Re-rank on a stop in Edit night, for a copied take and for one picked on the card.
    func testReRankingEachStopLater() async throws {
        let (model, server, night) = await saved()
        let ids = try XCTUnwrap(model.db.evenings[night]?.stopIds)
        XCTAssertEqual(ids.count, 3)
        for (id, was) in zip(ids, [Bucket.loved, .meh, .loved]) {
            let s = RankSession(rerank: .stop(id), db: model.db)
            XCTAssertTrue(s.isValid)
            XCTAssertEqual(s.originalBucket, was, "its copied take is its current one")
            XCTAssertNotNil(s.currentPositionText)
            s.beginSearch(.fine)
            answer(s)
            model.applyRerank(s.work)
            XCTAssertEqual(model.db.items[id]?.bucket, .fine)
        }
        await model.serverWritesDone()
        XCTAssertEqual(model.db.catRanks[.drinks], ["s0", "s1", "s2", ids[1], ids[0]], "Fine is below the Loved stops")
        XCTAssertEqual(Set(server.stopRanks.filter { ids.contains($0.id) }.map(\.bucket)), [.fine])
        XCTAssertEqual(model.db.eveningBucket[night], .loved, "the night stays where it was")
    }

    /// Edit night offers Re-rank for the night and for each stop, with the rank each has now.
    func testEditNightOffersReRankForTheNightAndEachStop() async throws {
        let (model, _, night) = await saved()
        try ScreenElements.read(EditNightView(eveningId: night, model: model, isPresented: .constant(true)),
                                height: 2_400) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertNotNil(ScreenElements.button("Re-rank night", in: elements), "\(labels)")
            XCTAssertEqual(elements.filter { $0.accessibilityLabel == "Re-rank" && $0.accessibilityTraits.contains(.button) }.count,
                           3, "\(labels)")
            XCTAssertFalse(labels.contains("Not ranked yet"), "every stop has a rank: \(labels)")
        }
    }

    /// At XL text each Re-rank button goes under its rank. Beside it, the night's was cut by its
    /// pill and a stop's was shortened to "Re…".
    func testEditNightReRankButtonsGoUnderTheRankAtLargeText() async throws {
        let (model, _, night) = await saved()
        for (size, under) in [(DynamicTypeSize.large, false), (.accessibility3, true)] {
            try ScreenElements.read(EditNightView(eveningId: night, model: model, isPresented: .constant(true)),
                                    size: size, height: 4_000) { elements in
                let labels = ScreenElements.labels(elements)
                for (rank, button) in [("#4 of 4 nights", "Re-rank night"), ("#4 in Drinks, Loved it", "Re-rank"),
                                       ("#1 in Activity, Loved it", "Re-rank")] {
                    let line = try XCTUnwrap(elements.first { $0.accessibilityLabel == rank }, "\(rank): \(labels)").accessibilityFrame
                    let nearest = elements.filter { $0.accessibilityLabel == button && $0.accessibilityTraits.contains(.button) }
                        .map(\.accessibilityFrame).min { abs($0.midY - line.midY) < abs($1.midY - line.midY) }
                    let frame = try XCTUnwrap(nearest, "\(button): \(labels)")
                    XCTAssertEqual(frame.minY >= line.maxY, under, "\(rank) at \(size)")
                }
            }
        }
    }

    // MARK: Screens

    private func rankStep(_ session: RankSession) -> some View {
        RankStepView(flow: .constant(flow()), session: session, model: AppModel(), onClose: {}).padding(18)
    }

    func testTheRankStepHasTheLinkAndItOpensTheFullRanking() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let s = RankSession(flow: flow(), db: library(3))
            try ScreenElements.read(rankStep(s), size: size, height: 2_400) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("Its stops get the same take."), "\(labels)")
                let link = try XCTUnwrap(ScreenElements.button("Rank every stop", in: elements), "\(labels)")
                XCTAssertGreaterThanOrEqual(link.accessibilityFrame.height, 44)
                XCTAssertTrue(link.accessibilityActivate())
                XCTAssertEqual(s.stage, "venue")
                XCTAssertEqual(s.curName, "Dante")
            }
        }
        let mine = RankSession(flow: flow(isImport: false), db: library(3))
        try ScreenElements.read(rankStep(mine)) { XCTAssertNil(ScreenElements.button("Rank every stop", in: $0)) }
    }

    func testTheCardSaysEachStopsTake() throws {
        let place = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7288, longitude: -74.0018)
        let bar = ImportPlace(name: "Westlight", category: .drinks, latitude: 40.7222, longitude: -73.9569)
        var card = ImportCard(date: "2026-12-04", stops: [place, bar].map {
            MatchedStop(id: $0.name, place: $0, alternatives: [], arrivedAt: Date(timeIntervalSince1970: 1_796_432_400),
                        photoCount: 2, eventTitle: nil)
        })
        card.setTake("Westlight", .meh)
        // The take menu is inside a stop opened with "Change"; a closed stop says its own take
        // on its line.
        func view(open: String?) -> ImportCardView {
            ImportCardView(card: card, title: .constant(""),
                           onChangeStop: { _, _ in }, onRemoveStop: { _ in }, onTake: { _, _ in }, onKeep: {},
                           onSkip: {}, onClose: {}, expandedStop: open)
        }
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view(open: "Dante"), size: size, height: 3_000) { elements in
                @MainActor func take(_ name: String) -> NSObject? {
                    for e in elements where e.accessibilityLabel == "Your take on \(name)" { return e }
                    return nil
                }
                XCTAssertEqual(take("Dante")?.accessibilityValue, "Same take as the night", "\(ScreenElements.labels(elements))")
                XCTAssertNil(take("Westlight"), "closed")
                XCTAssertTrue(ScreenElements.labels(elements).contains { $0.hasPrefix("Westlight") && $0.hasSuffix("Not great") },
                              "\(ScreenElements.labels(elements))")
                XCTAssertGreaterThanOrEqual(take("Dante")?.accessibilityFrame.height ?? 0, 44)
            }
            try ScreenElements.read(view(open: "Westlight"), size: size, height: 3_000) { elements in
                let take = elements.first { $0.accessibilityLabel == "Your take on Westlight" }
                XCTAssertEqual(take?.accessibilityValue, "Not great", "\(ScreenElements.labels(elements))")
            }
        }
    }

    // MARK: The last screen

    private struct Photos: ImportPhotoReading {
        let found: [ImportPhoto]
        var access: ImportAccess { .allowed }
        func requestAccess() async -> ImportAccess { .allowed }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] { found }
    }
    private struct NoCalendar: ImportEventReading {
        var access: ImportAccess { .denied }
        func requestAccess() async -> ImportAccess { .denied }
        func events(from start: Date, to end: Date) async -> [ImportEvent] { [] }
    }
    private struct Places: ImportPlaceSearching {
        let place: ImportPlace
        func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] { [place] }
        func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] { [place] }
    }

    /// The words are Ben's.
    func testTheLastScreenSaysWhereToReRank() async throws {
        XCTAssertEqual(ImportNightsView.rerankNote, "You can re-rank any night from Nights.")
        let dante = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7288, longitude: -74.0018)
        let now = Date(timeIntervalSince1970: 1_797_181_200)   // noon on Dec 13, 2026, in New York
        let taken = (0..<3).map { ImportPhoto(id: "\($0)", takenAt: now.addingTimeInterval(-87 * 3600 + Double($0) * 900),
                                              latitude: 40.7288, longitude: -74.0018, accuracy: 10) }
        let suite = "ImportedNightRankTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func labels(_ photos: [ImportPhoto]) async throws -> [String] {
            let imports = NightImportModel(calendar: NoCalendar(), photos: Photos(found: photos), places: Places(place: dante),
                                           skipped: SkippedNightStore(defaults: defaults, userId: { "user-a" }),
                                           now: { now }, timeZone: TimeZone(identifier: "America/New_York")!)
            await imports.scan()
            await imports.kept()
            XCTAssertEqual(imports.phase, .done)
            var found: [String] = []
            try ScreenElements.read(ImportNightsView(model: AppModel(), auth: AuthModel(), isPresented: .constant(true),
                                                     imports: imports)) { found = ScreenElements.labels($0) }
            return found
        }
        let after = try await labels(taken)
        XCTAssertTrue(after.contains(ImportNightsView.rerankNote), "\(after)")
        let nothing = try await labels([])
        XCTAssertTrue(nothing.contains("Nothing to suggest"), "\(nothing)")
        XCTAssertFalse(nothing.contains(ImportNightsView.rerankNote), "no card, so no night to re-rank: \(nothing)")
    }
}
