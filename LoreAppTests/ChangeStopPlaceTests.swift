import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// "Change place" while logging and on a saved stop, and Edit night's unsaved changes.
@MainActor
final class ChangeStopPlaceTests: XCTestCase {

    private func stop(_ id: String, _ name: String, at minutes: Int) -> StopDraft {
        StopDraft(tmpId: id, name: name, category: .drinks, subtype: "Bar", area: "Bowery, NY", price: 2,
                  timeMinutes: minutes, latitude: 40.72, longitude: -73.99)
    }

    private func place(_ name: String, pending: Bool = true) -> StopDraft {
        StopDraft(tmpId: "new", name: name, category: .dinner, pending: pending, timeMinutes: 1)
    }

    func testTheStopKeepsItsTimePhotosAndTake() {
        var guess = stop("b", "Smalls", at: 22 * 60)
        guess.photos = [UIImage(), UIImage()]
        guess.photosInLibrary = 3
        guess.take = .loved
        guess.highlight = true
        guess.bestGuess = true
        guess.guessAlternatives = [DraftPlaceCandidate(name: "Mezzrow", category: .drinks, latitude: 1, longitude: 1)]
        guess.fill = LogStopFill(night: "2026-12-26")
        var stops = [stop("a", "Dante", at: 20 * 60), guess]

        XCTAssertEqual(stops.putPlace(place("Via Carota"), replacing: "b"), "b")

        XCTAssertEqual(stops.map(\.tmpId), ["a", "b"], "the same stop, not a new one")
        let s = stops[1]
        XCTAssertEqual(s.name, "Via Carota")
        XCTAssertEqual(s.category, .dinner)
        XCTAssertEqual(s.timeMinutes, 22 * 60)
        XCTAssertEqual(s.photos.count, 2)
        XCTAssertEqual(s.photosInLibrary, 3)
        XCTAssertEqual(s.take, .loved)
        XCTAssertTrue(s.highlight)
        // Nothing of the old place is left.
        XCTAssertNil(s.subtype)
        XCTAssertNil(s.area)
        XCTAssertNil(s.price)
        XCTAssertNil(s.latitude)
        XCTAssertNil(s.longitude)
        // Picked by hand: no longer a guess, or something a new date takes away.
        XCTAssertFalse(s.bestGuess)
        XCTAssertTrue(s.guessAlternatives.isEmpty)
        XCTAssertNil(s.fill)
    }

    /// Someone's place never keeps the map spot of the bar it replaces.
    func testChangingToSomeonesPlaceDropsTheMapSpot() {
        var stops = [stop("a", "Dante", at: 20 * 60)]
        var home = place("Sam's apartment", pending: false)
        home.subtype = PrivatePlace.subtype
        _ = stops.putPlace(home, replacing: "a")
        XCTAssertTrue(PrivatePlace.isPrivate(subtype: stops[0].subtype))
        XCTAssertNil(stops[0].latitude)
        XCTAssertNil(stops[0].area)
    }

    func testWithNothingToReplaceItIsANewStop() {
        var stops = [stop("a", "Dante", at: 20 * 60)]
        XCTAssertEqual(stops.putPlace(place("Smalls"), replacing: nil), "new")
        XCTAssertEqual(stops.map(\.name), ["Dante", "Smalls"])
    }

    /// The first place's details can come back after the stop was changed to another one.
    func testALateLookupDoesNotLandOnAnotherPlace() {
        var stops = [stop("a", "Dante", at: 20 * 60)]
        _ = stops.putPlace(place("Smalls"), replacing: "a")
        XCTAssertEqual(stops.lookingUp("Smalls", on: "a"), 0)
        _ = stops.putPlace(place("Mezzrow"), replacing: "a")
        XCTAssertNil(stops.lookingUp("Smalls", on: "a"))
        XCTAssertEqual(stops.lookingUp("Mezzrow", on: "a"), 0)
        stops[0].pending = false
        XCTAssertNil(stops.lookingUp("Mezzrow", on: "a"), "its details are in")
    }

    // MARK: Edit night

    func testEditNightNoticesEveryChange() {
        let stops = [stop("a", "Dante", at: 20 * 60)]
        func signature(_ stops: [StopDraft], title: String = "Friday", date: String = "2026-12-18") -> LogDraftSignature {
            EditNightView.signature(title: title, date: date, stops: stops)
        }
        let opened = signature(stops)
        XCTAssertEqual(signature(stops), opened, "nothing changed: it closes without asking")
        XCTAssertNotEqual(signature(stops, title: "Saturday"), opened)
        XCTAssertNotEqual(signature(stops, date: "2026-12-19"), opened)
        XCTAssertNotEqual(signature([]), opened, "a stop taken off")
        XCTAssertNotEqual(signature(stops + [place("Smalls")]), opened)
        var edited = stops
        edited[0].timeMinutes = 21 * 60
        XCTAssertNotEqual(signature(edited), opened)
        edited = stops
        edited[0].photos = [UIImage()]
        XCTAssertNotEqual(signature(edited), opened, "a picked photo")
    }

    func testAPlaceTypedButNotAddedIsSaid() {
        XCTAssertNil(EditNightView.notAddedLine(""))
        XCTAssertNil(EditNightView.notAddedLine("  "))
        XCTAssertEqual(EditNightView.notAddedLine("Dante "), "Tap + to add “Dante”, or clear it to save.")
    }

    // MARK: A saved stop

    private let night = "11111111-1111-4111-8111-111111111111"
    private let bar = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

    private final class FakeServer: EditNightServer {
        var edits: [[SyncStop]] = []
        var ranks: [StopRankRow] = []
        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] { [] }
        func updateNight(id: String, title: String, person: String, date: String) async throws {}
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws { edits.append(ordered) }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws { ranks = stops }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    /// The bar is #2 of three Loved bars, and there are two Loved dinners and a Fine one.
    private func savedNight() -> (AppModel, FakeServer) {
        var db = emptyDatabase()
        func add(_ id: String, _ category: LoreCore.Category, _ bucket: Bucket) {
            db.items[id] = Venue(id: id, name: id, category: category, eveningId: night, bucket: bucket,
                                 timeMinutes: 22 * 60, latitude: 40.72, longitude: -73.99)
            db.catRanks[category, default: []].append(id)
        }
        add("d1", .drinks, .loved); add(bar, .drinks, .loved); add("d2", .drinks, .loved)
        add("r1", .dinner, .loved); add("r2", .dinner, .loved); add("r3", .dinner, .fine)
        db.evenings[night] = Evening(id: night, title: "Friday", person: "", date: "2026-12-18", stopIds: [bar])
        let m = AppModel()
        m.db = db
        let server = FakeServer()
        m.editNightServer = server
        return (m, server)
    }

    private func save(_ m: AppModel, _ change: StopDraft) async {
        var stops = StopDraft.saved([m.db.items[bar]!], highlights: [])
        _ = stops.putPlace(change, replacing: bar)
        m.updateNight(eveningId: night, title: "Friday", person: "", date: "2026-12-18", stops: stops, opened: [bar])
        await m.serverWritesDone()
    }

    func testANewCategoryKeepsTheTakeAndGoesMidBand() async {
        let (m, server) = savedNight()
        var carota = place("Via Carota", pending: false)
        (carota.latitude, carota.longitude) = (40.7332, -74.0036)
        await save(m, carota)
        XCTAssertEqual(m.db.catRanks[.drinks], ["d1", "d2"])
        XCTAssertEqual(m.db.catRanks[.dinner], ["r1", bar, "r2", "r3"])
        XCTAssertEqual(m.db.items[bar]?.bucket, .loved)
        XCTAssertEqual(m.db.items[bar]?.timeMinutes, 22 * 60)
        XCTAssertEqual(m.db.items[bar]?.latitude, 40.7332)
        XCTAssertEqual(server.edits.last?.first?.name, "Via Carota")
        XCTAssertEqual(server.edits.last?.first?.longitude, -74.0036)
        XCTAssertEqual(server.ranks.first { $0.id == bar }?.categoryRank, 1)
    }

    func testTheSameCategoryKeepsTheRank() async {
        let (m, _) = savedNight()
        var mezzrow = place("Mezzrow", pending: false)
        mezzrow.category = .drinks
        await save(m, mezzrow)
        XCTAssertEqual(m.db.catRanks[.drinks], ["d1", bar, "d2"])
        XCTAssertNil(m.db.items[bar]?.latitude, "a place with no spot doesn't keep the old one's")
    }

    func testWhatCountsAsAnotherPlace() {
        func mine(_ name: String, subtype: String? = nil, _ lat: Double? = 40.72, _ lng: Double? = -73.99) -> SyncStop {
            SyncStop(id: bar, name: name, category: .drinks, subtype: subtype, area: nil, highlight: false, bucket: nil,
                     categoryRank: nil, timeMinutes: nil, latitude: lat, longitude: lng)
        }
        let saved = SBStopRef(id: bar, nightId: night, name: "Dante", sortOrder: 0, subtype: "Bar",
                              latitude: 40.72, longitude: -73.99)
        XCTAssertFalse(stopPlaceChanged(mine("Dante"), from: saved))
        XCTAssertFalse(stopPlaceChanged(mine("Dante", nil, nil), from: saved), "no spot here says nothing")
        XCTAssertTrue(stopPlaceChanged(mine("Smalls"), from: saved))
        XCTAssertTrue(stopPlaceChanged(mine("Dante", 40.73), from: saved), "the other Dante")
        XCTAssertTrue(stopPlaceChanged(mine("Dante", subtype: PrivatePlace.subtype, nil, nil), from: saved))
    }

    // MARK: The server, with and without the migration

    private let rpc = "/rest/v1/rpc/set_stop_place"
    private static let missing = (404, #"{"code":"PGRST202","message":"Could not find the function"}"#)

    private func withServer(_ live: Bool, _ body: () async throws -> Void) async rethrows {
        let session = TestSession.signedIn("88888888-8888-4888-8888-888888888888")
        SupabaseAPI.shared.stopPlaceIsLive = nil
        CoverStub.start()
        let row = #"[{"id":"\#(bar)","night_id":"\#(night)","name":"Dante","sort_order":0,"subtype":"Bar","latitude":40.72,"longitude":-73.99}]"#
        let rpc = self.rpc
        CoverStub.reply = { s in
            if s.path == rpc { return live ? (200, "true") : Self.missing }
            return (200, s.method == "GET" && s.path == "/rest/v1/stops" ? row : "[]")
        }
        defer {
            CoverStub.stop()
            SupabaseAPI.shared.stopPlaceIsLive = nil
            session.end()
        }
        try await body()
    }

    private func send(_ name: String, subtype: String? = nil, latitude: Double? = 40.73) async throws {
        try await SupabaseAPI.shared.saveEditedStops(nightId: night, ordered: [
            SyncStop(id: bar, name: name, category: .drinks, subtype: subtype, area: "New York, NY", highlight: false,
                     bucket: .loved, categoryRank: 0, timeMinutes: 60, latitude: latitude,
                     longitude: latitude == nil ? nil : -74),
        ])
    }
    private var placeCalls: [CoverStub.Seen] { CoverStub.requests.filter { $0.path == rpc } }
    private var patches: [CoverStub.Seen] { CoverStub.requests.filter { $0.method == "PATCH" && $0.path == "/rest/v1/stops" } }

    func testItIsOfferedOnlyOnceTheServerHasIt() async {
        await withServer(false) {
            let offered = await SupabaseAPI.shared.canChangeStopPlace()
            XCTAssertFalse(offered)
        }
        await withServer(true) {
            let offered = await SupabaseAPI.shared.canChangeStopPlace()
            XCTAssertTrue(offered)
            let asked = self.placeCalls.first?.body as? [String: Any]
            XCTAssertTrue(asked?["p_stop_id"] is NSNull, "asking changes nothing")
            XCTAssertEqual(asked?.count, 7)
        }
    }

    func testTheWholePlaceGoesInOneCallThenTheDetails() async throws {
        try await withServer(true) {
            try await self.send("Via Carota")
            let sent = try XCTUnwrap(self.placeCalls.first?.body as? [String: Any])
            XCTAssertEqual(sent["p_stop_id"] as? String, self.bar)
            XCTAssertEqual(sent["p_name"] as? String, "Via Carota")
            XCTAssertEqual(sent["p_latitude"] as? Double, 40.73)
            XCTAssertEqual(self.patches.count, 1)
        }
    }

    func testAnUnmovedStopIsOnlyPatched() async throws {
        try await withServer(true) {
            try await self.send("Dante", latitude: nil)
            XCTAssertTrue(self.placeCalls.isEmpty)
            XCTAssertEqual(self.patches.count, 1)
        }
    }

    /// Before the migration a save goes as it always did, but a name for someone's place is never
    /// put on a row that would stay public.
    func testWithoutTheMigration() async throws {
        try await withServer(false) {
            try await self.send("Via Carota")
            XCTAssertEqual(self.patches.count, 1)
            XCTAssertNil((self.patches.first?.body as? [String: Any])?["latitude"])
            do {
                try await self.send("Sam's apartment", subtype: PrivatePlace.subtype, latitude: nil)
                XCTFail("expected a throw")
            } catch {}
            XCTAssertEqual(self.patches.count, 1)
        }
    }
}
