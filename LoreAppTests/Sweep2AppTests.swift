import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// The second bug sweep of December 23: logging, ranking and the morning draft. Offline: fakes and
/// `StubNetwork` only.
@MainActor
final class Sweep2AppTests: XCTestCase {
    private var session: TestSession!
    private var folder: URL!
    private let uid = "77777777-7777-4777-8777-7777777777e1"

    override func setUp() async throws {
        session = .signedIn(uid, access: "access", refresh: "refresh")
        StubNetwork.start { _ in (200, "[]") }
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Sweep2AppTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    // MARK: Two nights logged offline

    /// No connection, ever.
    private final class OfflineServer: EditNightServer, @unchecked Sendable {
        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] { throw URLError(.notConnectedToInternet) }
        func updateNight(id: String, title: String, person: String, date: String) async throws {}
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            throw URLError(.notConnectedToInternet)
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    /// The second one beat the first. After Lore was closed and opened again, the first was under a
    /// night it had been ranked above, and that order went to the server.
    func testNightsLoggedOfflineKeepTheirOrderAfterARelaunch() async {
        let old = "11111111-1111-4111-8111-1111111111e1"
        let first = "33333333-3333-4333-8333-3333333333e1", second = "33333333-3333-4333-8333-3333333333e2"
        var db = emptyDatabase()
        db.evenings[old] = Evening(id: old, title: "Older night", person: "", date: "2026-12-01", stopIds: [])
        db.eveningRank = [old]
        db.eveningBucket = [old: .loved]
        let library = MyLibrary(db: db, rankingColumnsAvailable: true)
        let store = NightOutbox(root: folder)

        func launch() -> AppModel {
            let m = AppModel(outbox: store)
            m.editNightServer = OfflineServer()
            m.finishLoad(library, editsAtStart: 0)
            return m
        }
        func log(_ id: String, on m: AppModel) {
            var next = m.db
            next.evenings[id] = Evening(id: id, title: "Night", person: "", date: "2026-12-12", stopIds: [])
            next.eveningRank.insert(id, at: 0)
            next.eveningBucket[id] = .loved
            m.commit(next, addedId: id)
        }

        let m = launch()
        log(first, on: m)
        log(second, on: m)
        XCTAssertEqual(store.night(first, ownerId: uid)?.rankIndex, 1, "the night above it moved it down")
        await waitUntil { store.nights(for: uid).allSatisfy { $0.attempts > 0 } }
        XCTAssertEqual(m.db.eveningRank, [second, first, old])

        XCTAssertEqual(launch().db.eveningRank, [second, first, old])
    }

    // MARK: Ranking finished

    /// The night is saved when the last answer is in, but the last stop's climb is still up. The X on
    /// it went back to the night's details, and "Rank this night" saved the night a second time.
    func testAFinishedRankingCantBeLeftOrUndone() {
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "Smalls", person: "", date: "2026-12-06", stopIds: ["d1"])
        db.items["d1"] = Venue(id: "d1", name: "Dante", category: .drinks, eveningId: "n1", bucket: .fine)
        db.catRanks[.drinks] = ["d1"]
        db.eveningRank = ["n1"]
        db.eveningBucket["n1"] = .fine
        var flow = FlowState()
        flow.title = "Employees Only"
        flow.date = "2026-12-12"
        flow.stops = [StopDraft(tmpId: "t1", name: "Employees Only", category: .drinks, timeMinutes: 22 * 60)]
        let s = RankSession(flow: flow, db: db)
        XCTAssertTrue(s.canLeave)

        s.beginSearch(.loved)   // no other Loved bar, and no other Loved night: nothing to compare
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.climbs.count, 1, "its climb is still on screen")
        XCTAssertFalse(s.canLeave)
        XCTAssertFalse(s.canUndo)
        s.undoCompare()
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.climbs.count, 1)
    }

    // MARK: The morning draft

    private func reviewStop(_ id: String, _ name: String, at arrival: Date = Date(timeIntervalSince1970: 1_797_130_800),
                            photos: [String] = []) -> AutoDraftModel.ReviewStop {
        AutoDraftModel.ReviewStop(id: id, name: name, category: .drinks, area: nil, latitude: 40.7337,
                                  longitude: -74.0059, arrival: arrival, departure: arrival.addingTimeInterval(3600),
                                  fromVisit: true, photoIds: photos, isSure: true)
    }

    /// "Yes" to a stop on a street with no place on it (often a friend's home), then Allow photos: the
    /// draft made again gave the stop that street's map spot, and it was saved on the night.
    func testAHomeKeepsNoMapSpotWhenTheDraftIsMadeAgain() throws {
        var home = reviewStop("old", "W 13th St")
        home.isUnplaced = true
        home.confirmed = true
        let bar = reviewStop("new", "Bar Pisellino")

        let matched = try XCTUnwrap(AutoDraftModel.keepingAnswers([home], takenOff: [], in: [bar], build: 2).first)
        XCTAssertEqual(matched.name, "W 13th St")
        XCTAssertNil(matched.savedSpot.latitude)

        let kept = try XCTUnwrap(AutoDraftModel.keepingAnswers([home], takenOff: [], in: [], build: 2).first)
        XCTAssertNil(kept.savedSpot.latitude)

        // The other way round: a place picked by hand keeps its spot.
        var picked = reviewStop("old", "Dante")
        picked.confirmed = true
        var street = reviewStop("new", "W 13th St")
        street.isUnplaced = true
        let dante = try XCTUnwrap(AutoDraftModel.keepingAnswers([picked], takenOff: [], in: [street], build: 2).first)
        XCTAssertEqual(dante.savedSpot.latitude, 40.7337)
    }

    /// New night out filled itself in on the phone's clock: a night in Los Angeles read as three hours
    /// later in New York, and 4 AM became 7 AM, the start of the night.
    func testTheStopsReadOnTheNightsOwnClock() {
        var la = Calendar(identifier: .gregorian)
        la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var newYork = la
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let late = la.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 4))!
        let visit = DraftVisit(arrival: late, departure: late.addingTimeInterval(3600), latitude: 34.05, longitude: -118.24,
                               timeZoneId: "America/Los_Angeles")
        let model = AutoDraftModel(nightDate: "2026-12-12", sources: FixtureNightDraftSources(visits: [visit]),
                                   calendar: newYork)
        XCTAssertEqual(model.timelineMinutes(of: reviewStop("a", "Dante", at: late)), 4 * 60)
    }

    /// Photos only in iCloud, on a connection that doesn't bring them.
    private final class StuckPhotos: NightDraftSources {
        var photoAccess: DraftPhotoAccess { .allowed }
        func visits() -> [DraftVisit] { [] }
        func photos(in window: DateInterval) -> [DraftPhoto] { [] }
        func requestPhotoAccess() async -> DraftPhotoAccess { .allowed }
        func places(near latitude: Double, _ longitude: Double) async -> [DraftPlaceCandidate] { [] }
        func streetName(near latitude: Double, _ longitude: Double) async -> String? { nil }
        func thumbnail(for photoId: String) async -> UIImage? { nil }
        func image(for photoId: String) async -> UIImage? {
            guard photoId != "here" else { return UIImage() }
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            return nil
        }
    }

    /// "Rank it" waited for every photo, however long iCloud took.
    func testPhotosThatDontArriveNeverHoldUpTheNight() async throws {
        let draft = AutoDraftModel(nightDate: "2026-12-12",
                                   readyStops: [reviewStop("a", "Dante", photos: ["here", "away1", "away2"]),
                                                reviewStop("b", "Smalls", photos: ["away3"])],
                                   sources: StuckPhotos())
        let made = await draft.makeFlow(photosWithin: 0.5)
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.stops.map(\.photos.count), [1, 0])
        XCTAssertEqual(flow.stops.map(\.photosInLibrary), [2, 1], "still in the library")
    }

    // MARK: Rankings on a dead connection

    /// Every night and stop waited out its own timeout, and the next night waited behind them all.
    func testRankWritesStopWhenTheConnectionIsGone() async {
        let nights = (1...3).map {
            NightRankRow(id: "33333333-3333-4333-8333-33333333330\($0)", bucket: .loved, rankIndex: $0 - 1, score: nil)
        }
        let stops = [StopRankRow(id: "44444444-4444-4444-8444-444444444401", bucket: .loved, categoryRank: 0)]
        StubNetwork.start { _ in (-2, "") }
        do {
            try await SupabaseAPI.shared.syncRankPositions(nights: nights, stops: stops)
            XCTFail("nothing was saved")
        } catch {
            XCTAssertEqual(sendFailureKind(error), .passing, "sent again later")
        }
        XCTAssertEqual(StubNetwork.requests.filter { ["/rest/v1/nights", "/rest/v1/stops"].contains($0.path) }.count, 1)

        // A row the server refuses doesn't stop the others.
        StubNetwork.start { _ in (400, "{}") }
        try? await SupabaseAPI.shared.syncRankPositions(nights: nights, stops: stops)
        XCTAssertEqual(StubNetwork.requests.filter { ["/rest/v1/nights", "/rest/v1/stops"].contains($0.path) }.count, 4)
    }

    // MARK: Hall of Fame

    func testAMarkFollowsItsNightsDate() async {
        let suite = "Sweep2AppTests"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = HallOfFameStore(defaults: UserDefaults(suiteName: suite)!)
        store.currentUser = { "0de00000-0000-4000-8000-0000000000d4" }
        store.write = { _, _ in .notOnServer }
        let id = "0de00000-0000-4000-8000-0000000000e4"
        _ = await store.mark(nightId: id, day: "2027-01-01")
        store.dateChanged(nightId: id.uppercased(), day: "2026-12-31")
        XCTAssertEqual(HallOfFame.marks(store.marks, in: 2026).map(\.nightId), [id])
        XCTAssertTrue(HallOfFame.marks(store.marks, in: 2027).isEmpty)
        store.dateChanged(nightId: "0de00000-0000-4000-8000-0000000000e5", day: "2026-12-31")
        XCTAssertEqual(store.marks.count, 1, "a night that isn't marked stays unmarked")
    }

    /// 14 stops: the last ones weren't on the draft at all. Those past the lookups have no place yet.
    func testALongCrawlIsAllOnTheDraft() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 19))!
        let visits = (0..<14).map { i -> DraftVisit in
            let from = start.addingTimeInterval(Double(i) * 2400)
            return DraftVisit(arrival: from, departure: from.addingTimeInterval(1800 + Double(i)),
                              latitude: 40.70 + Double(i) * 0.004, longitude: -74.0)
        }
        let places = visits.enumerated().map {
            DraftPlaceCandidate(name: "Bar \($0.offset)", category: .drinks, latitude: $0.element.latitude, longitude: -74.0)
        }
        let model = AutoDraftModel(nightDate: "2026-12-12", sources: FixtureNightDraftSources(visits: visits, places: places),
                                   calendar: calendar, now: { start.addingTimeInterval(15 * 3600) })
        await model.build()
        XCTAssertEqual(model.stops.count, 14)
        XCTAssertEqual(model.stops.filter { $0.name.hasPrefix("Bar ") }.count, NightDraftRules.maxLookups)
        let unnamed = model.stops.filter { !$0.name.hasPrefix("Bar ") }
        XCTAssertTrue(unnamed.allSatisfy { $0.asking && $0.savedSpot.latitude == nil }, "asked about, with no map spot")
    }

    // MARK: Photos in memory

    /// Every photo of the night was held at upload size: up to 48 of them, about 8 MB each.
    func testANightKeepsSmallPhotosAndUploadsTheFullOnes() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let camera = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 1800), format: format).image { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2400, height: 1800))
        }
        let kept = await UploadJPEGs.screenCopyInBackground(of: camera)
        XCTAssertEqual(kept.size, CGSize(width: 800, height: 600))
        XCTAssertTrue(UploadJPEGs.missing([kept]).isEmpty, "nothing left to encode")
        let sent = try XCTUnwrap(kept.uploadJPEG().flatMap(UIImage.init(data:)))
        XCTAssertEqual(sent.size, CGSize(width: 1600, height: 1200))
        XCTAssertEqual(kept.uploadSized.size, CGSize(width: 1600, height: 1200), "the share card's")
        XCTAssertTrue(camera.uploadSized === camera, "a photo that isn't a copy is itself")

        // Closed and opened again, the draft sends the same bytes.
        let store = LogDraftStore(folder: folder, ownerId: { "a" })
        var flow = FlowState()
        flow.title = "Smalls"
        flow.stops = [StopDraft(tmpId: "t1", name: "Smalls", category: .drinks, photos: [kept])]
        XCTAssertTrue(store.save(flow))
        let back = try XCTUnwrap(LogDraftStore(folder: folder, ownerId: { "a" }).load()?.stops.first?.photos.first)
        XCTAssertEqual(back.uploadJPEG(), kept.uploadJPEG())
    }
}
