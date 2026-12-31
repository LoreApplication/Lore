import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// When the night's last place ended, from the draft to the server and back, with and without the
/// `stops.left_minutes` migration. Every request goes to a stub or the fake server.
@MainActor
final class NightEndAppTests: XCTestCase {
    private let night = "11111111-1111-4111-8111-111111111111"
    private let bar = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

    override func tearDown() async throws { SupabaseAPI.shared.stopEndsLive = nil }

    private func draft(_ id: String, _ minutes: Int, left: Int? = nil) -> StopDraft {
        StopDraft(tmpId: id, name: id, category: .drinks, timeMinutes: minutes, leftMinutes: left)
    }

    // MARK: Only the last stop

    func testOnlyTheNightsLastStopSavesItsEnd() {
        var stops = [draft("smalls", 23 * 60, left: 90), draft("dante", 21 * 60, left: 22 * 60)]
        XCTAssertEqual(stops.lastStopId, "smalls")
        XCTAssertEqual(stops.leftToSave("smalls"), 90)
        XCTAssertNil(stops.leftToSave("dante"))
        stops.append(draft("eo", 120))
        XCTAssertNil(stops.leftToSave("smalls"), "somewhere came after it")
        stops.removeLast()
        XCTAssertEqual(stops.leftToSave("smalls"), 90, "and it's back when that goes")
        stops[0].timeMinutes = 120
        XCTAssertNil(stops.leftToSave("smalls"), "it can't end before it starts")
    }

    /// The log said "to 1:30 AM" on a server that can't keep it, and the saved night lost it later.
    func testNoEndIsShownWhenTheServerCantKeepIt() {
        SupabaseAPI.shared.stopEndsLive = false
        var flow = FlowState()
        flow.stops = [draft("smalls", 23 * 60, left: 90)]
        XCTAssertNil(flow.stops.leftToSave("smalls"))
        let session = RankSession(flow: flow, db: emptyDatabase())
        XCTAssertEqual(session.work.items.values.map(\.leftMinutes), [nil])
    }

    func testANewNightKeepsIt() {
        var flow = FlowState()
        flow.stops = [draft("smalls", 23 * 60, left: 90), draft("dante", 21 * 60, left: 22 * 60)]
        let session = RankSession(flow: flow, db: emptyDatabase())
        let saved = session.work.evenings[session.eveningId]?.stopIds.compactMap { session.work.items[$0] } ?? []
        XCTAssertEqual(saved.map(\.name), ["dante", "smalls"])
        XCTAssertEqual(saved.map(\.leftMinutes), [nil, 90])
    }

    func testAnUnfinishedDraftKeepsIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LogDraftStore(folder: folder, ownerId: { "me" })
        var flow = FlowState()
        flow.stops = [draft("smalls", 23 * 60)]
        let before = LogDraftSignature(flow)
        flow.stops[0].leftMinutes = 90
        XCTAssertNotEqual(LogDraftSignature(flow), before, "it's a change to save")
        XCTAssertTrue(store.save(flow))
        XCTAssertEqual(store.load()?.stops.first?.leftMinutes, 90)
    }

    // MARK: The past-night card

    func testTheCardsChangesComeBack() {
        let newYork = TimeZone(identifier: "America/New_York")!
        func at(_ day: Int, _ hour: Int) -> Date {
            storedDayCalendar(timeZone: newYork).date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
        }
        let dante = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7288, longitude: -74.0018)
        var first = MatchedStop(id: "a", place: dante, alternatives: [], arrivedAt: at(5, 23), photoCount: 2,
                                eventTitle: nil, timeZone: newYork)
        first.leftAt = at(6, 1)
        let original = ImportCard(date: "2026-12-05", stops: [first])
        XCTAssertTrue(original.edits(since: original).isEmpty)
        XCTAssertEqual(StopDraft(original.stops[0], tmpId: "t").leftMinutes, 60)
        XCTAssertEqual(ImportCardView.stopLine(original.stops[0], ends: true), "11 PM to 1 AM · 2 photos")

        var changed = original
        changed.setLeft("a", 150)
        var back = original
        back.apply(changed.edits(since: original))
        XCTAssertEqual(back.stops[0].leftMinutes(), 150)

        changed.setLeft("a", nil)
        back = original
        back.apply(changed.edits(since: original))
        XCTAssertNil(back.stops[0].leftAt, "taken off stays off")
    }

    // MARK: The row

    func testTheRowSaysItOrOffersIt() throws {
        try ScreenElements.read(StopLeftRow(left: .constant(90), start: 23 * 60, stopName: "Smalls")) { elements in
            XCTAssertEqual(ScreenElements.labels(elements), ["Left around 1:30 AM, Smalls"])
        }
        try ScreenElements.read(StopLeftRow(left: .constant(nil), start: 23 * 60, stopName: "Smalls")) { elements in
            XCTAssertEqual(ScreenElements.labels(elements), ["Add when you left, Smalls"])
        }
    }

    // MARK: The server

    private static let missing = (400, #"{"code":"PGRST204","message":"Could not find the 'left_minutes' column of 'stops' in the schema cache"}"#)

    private func withServer(keeps: Bool, _ body: () async throws -> Void) async rethrows {
        let session = TestSession.signedIn("88888888-8888-4888-8888-888888888888")
        SupabaseAPI.shared.stopEndsLive = nil
        CoverStub.start()
        let row = #"[{"id":"\#(bar)","night_id":"\#(night)","name":"Smalls","sort_order":0}]"#
        CoverStub.reply = { s in
            if !keeps, (s.body as? [String: Any])?["left_minutes"] != nil { return Self.missing }
            return (200, s.method == "GET" && s.path == "/rest/v1/stops" ? row : "[]")
        }
        defer { CoverStub.stop(); session.end() }
        try await body()
    }
    private func save(_ left: Int?) async throws {
        try await SupabaseAPI.shared.saveEditedStops(nightId: night, ordered: [
            SyncStop(id: bar, name: "Smalls", category: .drinks, subtype: nil, area: nil, highlight: false, bucket: .loved,
                     categoryRank: 0, timeMinutes: 23 * 60, latitude: nil, longitude: nil, leftMinutes: left)])
    }
    private var patches: [[String: Any]] {
        CoverStub.requests.filter { $0.method == "PATCH" && $0.path == "/rest/v1/stops" }.compactMap { $0.body as? [String: Any] }
    }

    func testAnEditSetsItAndTakesItOff() async throws {
        try await withServer(keeps: true) {
            try await self.save(90)
            XCTAssertEqual(self.patches.last?["left_minutes"] as? Int, 90)
            SupabaseAPI.shared.stopEndsLive = true
            try await self.save(nil)
            XCTAssertTrue(self.patches.last?["left_minutes"] is NSNull)
        }
    }

    /// Before the migration the rest of the stop saves, and it isn't asked for again.
    func testWithoutTheColumnTheStopStillSaves() async throws {
        try await withServer(keeps: false) {
            try await self.save(90)
            XCTAssertEqual(self.patches.count, 2)
            XCTAssertNil(self.patches.last?["left_minutes"])
            XCTAssertEqual(self.patches.last?["time_minutes"] as? Int, 23 * 60)
            XCTAssertEqual(SupabaseAPI.shared.stopEndsLive, false)
            try await self.save(90)
            XCTAssertEqual(self.patches.count, 3)
        }
    }

    func testTheLibraryLoadsWithoutTheColumn() async throws {
        let session = TestSession.signedIn("88888888-8888-4888-8888-888888888888")
        SupabaseAPI.shared.stopEndsLive = nil
        CoverStub.start()
        defer { CoverStub.stop(); session.end() }
        CoverStub.reply = { s in
            s.query["select"]?.contains("left_minutes") == true
                ? (400, #"{"code":"42703","message":"column stops_1.left_minutes does not exist"}"#) : (200, "[]")
        }
        let library = try await SupabaseAPI.shared.fetchMyLibrary()
        XCTAssertTrue(library.rankingColumnsAvailable, "only the end is left out")
        XCTAssertEqual(SupabaseAPI.shared.stopEndsLive, false)
        let asked = CoverStub.requests.count
        _ = try await SupabaseAPI.shared.fetchMyLibrary()
        XCTAssertEqual(CoverStub.requests.count, asked + 1, "asked once a run")
    }

    func testANewNightIsSavedWithItAndLoadsBack() async throws {
        let session = TestSession.begin()
        let store = FakeServer.install(scenario: "regular")
        store.applySession(to: .standard)
        defer { FakeServer.uninstall(); session.end() }
        let id = UUID().uuidString.lowercased(), stopId = UUID().uuidString.lowercased()
        try await SupabaseAPI.shared.syncNight(
            id: id, title: "WV Holiday Bar Crawl", person: "", date: "2026-12-01", score: 8, bucket: .loved, rankIndex: 0,
            stops: [SyncStop(id: stopId, name: "Smalls", category: .club, subtype: nil, area: nil, highlight: false,
                             bucket: .loved, categoryRank: 0, timeMinutes: 23 * 60, latitude: 40.73, longitude: -74,
                             leftMinutes: 90)])
        let library = try await SupabaseAPI.shared.fetchMyLibrary()
        XCTAssertEqual(library.db.items[stopId]?.leftMinutes, 90)
    }

    // MARK: Other people

    /// Someone's place never says when it emptied on a night other people open.
    func testAHomesEndIsntShownToOthers() {
        func row(_ kind: String?, _ subtype: String?) -> SBStopRow {
            var s = SBStopRow(id: "1", name: "Sam's place", category: "Other", subtype: subtype, area: nil, highlight: false,
                              sortOrder: 0, timeMinutes: 60, latitude: nil, longitude: nil)
            s.placeKind = kind
            s.leftMinutes = 180
            return s
        }
        XCTAssertNil(row("private", nil).shownLeft)
        XCTAssertNil(row(nil, PrivatePlace.subtype).shownLeft)
        XCTAssertEqual(row("venue", nil).shownLeft, 180)
    }

    func testWhatDidntSaveIsSaidPlainly() {
        XCTAssertEqual(nightSavedStopsMessage(saved: 2, total: 2, reason: "No connection."),
                       "Your night saved, but when you left didn't. No connection.")
    }
}
