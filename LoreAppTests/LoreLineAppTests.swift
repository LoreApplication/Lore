import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The lore line in the app: reading it from the server (feed and your own nights), saving it
/// after the night is ranked or from Edit night, the request it sends, the share card's copy of
/// it, and the draft that keeps it. Offline: a fake server or `StubNetwork`.
final class LoreLineAppTests: XCTestCase {

    private let nightId = "5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01"
    private let ownerId = "a1b2c3d4-e5f6-4789-8abc-def012345678"

    /// 2:14 AM on Dec 13 on this machine's clock: the night of Dec 12.
    private var twoFourteen: Date {
        storedDayCalendar().date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 2, minute: 14))!
    }

    private func decodeNight(_ json: String) throws -> SBNight {
        try JSONDecoder().decode(SBNight.self, from: Data(json.utf8))
    }

    // MARK: Reading

    func testAFeedNightCarriesItsLoreLineAndByline() throws {
        let at = ISO8601DateFormatter().string(from: twoFourteen)
        let night = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"T","person":"","date":"2026-12-12",
         "score":8.0,"created_at":"2026-12-13T08:00:00Z","users":{"username":"maya"},
         "lore_line":"  Insa at midnight was unreal ","lore_line_at":"\(at)"}
        """)
        let post = night.toFeedPost()
        XCTAssertEqual(post.loreLine, "Insa at midnight was unreal")
        XCTAssertEqual(post.loreLineAt, twoFourteen)
        XCTAssertEqual(post.loreLineByline, "\u{2014} maya · 2:14 AM")
    }

    func testANightWithoutTheColumnHasNoLine() throws {
        // Before the migration is applied the feed's `*` select has no lore_line key.
        let night = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"T","person":"","date":"2026-12-12",
         "score":8.0,"created_at":"2026-12-13T08:00:00Z"}
        """)
        XCTAssertNil(night.loreLine)
        XCTAssertNil(night.toFeedPost().loreLine)
        let empty = try decodeNight("""
        {"id":"\(nightId)","user_id":"\(ownerId)","title":"T","person":"","date":"2026-12-12",
         "score":8.0,"created_at":"2026-12-13T08:00:00Z","lore_line":"   ","lore_line_at":null}
        """)
        XCTAssertNil(empty.toFeedPost().loreLine, "a line of spaces shows nothing")
    }

    func testYourNightsGetTheirLinesFromTheSeparateFetch() throws {
        let other = "6f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a02"
        let nights = try JSONDecoder().decode([SBNight].self, from: Data("""
        [{"id":"\(nightId)","user_id":"\(ownerId)","title":"A","person":"","date":"2026-12-12",
          "score":null,"created_at":"2026-12-13T08:00:00Z","stops":[]},
         {"id":"\(other)","user_id":"\(ownerId)","title":"B","person":"","date":"2026-12-05",
          "score":null,"created_at":"2026-12-06T08:00:00Z","stops":[]}]
        """.utf8))
        let rows = try JSONDecoder().decode([SBLoreLineRow].self, from: Data("""
        [{"id":"\(nightId.uppercased())","lore_line":"Insa at midnight was unreal",
          "lore_line_at":"2026-12-13T07:14:00+00:00"}]
        """.utf8))
        let db = buildLibraryDatabase(nightsWithLoreLines(nights, rows))
        XCTAssertEqual(db.evenings[nightId]?.loreLine, "Insa at midnight was unreal")
        XCTAssertEqual(db.evenings[nightId]?.loreLineAt, ISO8601DateFormatter().date(from: "2026-12-13T07:14:00Z"))
        XCTAssertNil(db.evenings[other]?.loreLine)
        XCTAssertEqual(buildLibraryDatabase(nightsWithLoreLines(nights, [])).evenings.count, 2)
    }

    // MARK: Saving (AppModel)

    private final class FakeLoreServer: LoreLineServer, @unchecked Sendable {
        var sent: [(nightId: String, line: String?, at: Date?)] = []
        var fails = false
        func setLoreLine(nightId: String, line: String?, at: Date?) async throws {
            sent.append((nightId, line, at))
            if fails { throw SupabaseAPI.Err.http(status: 400, code: "42703", message: "column nights.lore_line does not exist") }
        }
    }

    private func model(with id: String, line: String? = nil, at: Date? = nil) -> (AppModel, FakeLoreServer) {
        let m = AppModel()
        var db = emptyDatabase()
        db.evenings[id] = Evening(id: id, title: "Tacos", person: "", date: "2026-12-12", stopIds: [],
                                  loreLine: line, loreLineAt: at)
        db.eveningRank = [id]
        db.eveningBucket = [id: .loved]
        m.db = db
        let server = FakeLoreServer()
        m.loreLineServer = server
        return (m, server)
    }

    func testSettingALineChangesTheNightAndSendsTheCleanedLine() async {
        let (m, server) = model(with: nightId)
        m.setLoreLine(nightId: nightId, line: " Insa at\nmidnight was unreal ", at: twoFourteen)
        XCTAssertEqual(m.db.evenings[nightId]?.loreLine, "Insa at midnight was unreal")
        XCTAssertEqual(m.db.evenings[nightId]?.loreLineAt, twoFourteen)
        await m.serverWritesDone()
        XCTAssertEqual(server.sent.count, 1)
        XCTAssertEqual(server.sent.first?.line, "Insa at midnight was unreal")
        XCTAssertEqual(server.sent.first?.at, twoFourteen)
    }

    func testAnUnchangedLineSendsNothingAndKeepsItsTime() async {
        let (m, server) = model(with: nightId, line: "Insa at midnight was unreal", at: twoFourteen)
        m.setLoreLine(nightId: nightId, line: "Insa at midnight was unreal  ")
        await m.serverWritesDone()
        XCTAssertTrue(server.sent.isEmpty)
        XCTAssertEqual(m.db.evenings[nightId]?.loreLineAt, twoFourteen)
    }

    func testEmptyingTheFieldRemovesTheLine() async {
        let (m, server) = model(with: nightId, line: "Insa at midnight was unreal", at: twoFourteen)
        m.setLoreLine(nightId: nightId, line: "   ")
        XCTAssertNil(m.db.evenings[nightId]?.loreLine)
        XCTAssertNil(m.db.evenings[nightId]?.loreLineAt)
        await m.serverWritesDone()
        XCTAssertEqual(server.sent.count, 1)
        XCTAssertNil(server.sent.first?.line)
    }

    func testANightOnlyOnThisPhoneIsNotSent() async {
        let (m, server) = model(with: "e1")
        m.setLoreLine(nightId: "e1", line: "Seed night line")
        await m.serverWritesDone()
        XCTAssertEqual(m.db.evenings["e1"]?.loreLine, "Seed night line")
        XCTAssertTrue(server.sent.isEmpty)
    }

    func testAFailedSaveSaysSo() async {
        let (m, server) = model(with: nightId)
        server.fails = true
        m.setLoreLine(nightId: nightId, line: "Insa at midnight was unreal")
        await m.serverWritesDone()
        // `report` runs on the main actor after the write.
        await MainActor.run {}
        XCTAssertEqual(server.sent.count, 1)
        XCTAssertTrue((m.syncMessage ?? "").hasPrefix(AppModel.loreLineSaveLead), m.syncMessage ?? "nil")
    }

    func testAMissingNightIsIgnored() async {
        let (m, server) = model(with: nightId)
        m.setLoreLine(nightId: "6f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a09", line: "Nope")
        await m.serverWritesDone()
        XCTAssertTrue(server.sent.isEmpty)
    }

    // MARK: Share card

    func testTheShareCardGetsTheLineAndByline() {
        let data = ShareCardData(title: "T", person: "", score: nil, dateLabel: "Dec 12, 2026",
                                 venues: [], photoURLs: [])
        let withLine = data.withLoreLine("Insa at midnight was unreal", author: "ben",
                                         writtenAt: twoFourteen, nightDate: "2026-12-12")
        XCTAssertEqual(withLine.loreLine, "Insa at midnight was unreal")
        XCTAssertEqual(withLine.loreLineByline, "\u{2014} ben · 2:14 AM")
        XCTAssertNil(data.withLoreLine(nil, author: "ben", writtenAt: nil, nightDate: "2026-12-12").loreLine)
        XCTAssertNil(data.withLoreLine("  ", author: "ben", writtenAt: nil, nightDate: "2026-12-12").loreLine)
    }

    @MainActor
    func testTheShareCardWithALineStillRendersAtItsSize() {
        let data = ShareCardData(title: "A long night name that takes two lines on the card", person: "Leo",
                                 score: 9.1, dateLabel: "Dec 12, 2026", venues: [], photoURLs: [])
            .withLoreLine(String(repeating: "Insa at midnight ", count: 10), author: "maya",
                          writtenAt: twoFourteen, nightDate: "2026-12-12")
        XCTAssertEqual(data.loreLine?.count, LoreLine.maxLength, "a 169-character line is cut to the limit")
        let renderer = ImageRenderer(content: ShareCardView(data: data, theme: .light, images: [:]))
        renderer.scale = 1
        let image = renderer.uiImage
        XCTAssertEqual(image?.size.width, 360)
        XCTAssertEqual(image?.size.height, 640)
    }

    // MARK: Draft

    @MainActor
    func testTheDraftKeepsTheLine() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("LoreLineDraft-\(UUID().uuidString)", isDirectory: true)
        let store = LogDraftStore(folder: folder, ownerId: { "me" })
        addTeardownBlock { @MainActor in store.clear() }
        var flow = FlowState()
        flow.title = "Halloween"
        flow.loreLine = "Insa at midnight was unreal"
        flow.loreLineAt = twoFourteen
        XCTAssertTrue(store.save(flow))
        let back = try XCTUnwrap(store.load())
        XCTAssertEqual(back.loreLine, "Insa at midnight was unreal")
        XCTAssertEqual(back.loreLineAt, twoFourteen)
    }

    @MainActor
    func testALineAloneCountsAsSomethingEntered() {
        let session = LogDraftSession(store: nil)
        var flow = FlowState()
        session.begin(&flow, prefillDate: nil)
        XCTAssertEqual(session.closeAction(for: flow), .closeNow)
        flow.loreLine = "Insa at midnight was unreal"
        XCTAssertEqual(session.closeAction(for: flow), .confirmDiscard)
        flow.loreLine = "   "
        XCTAssertEqual(session.closeAction(for: flow), .closeNow)
    }

    func testAnOlderDraftWithoutALineStillRestores() throws {
        let json = """
        {"version":1,"ownerId":"me","title":"Old","date":"2026-12-12","stops":[],"savedAt":0}
        """
        let draft = try JSONDecoder().decode(LogDraft.self, from: Data(json.utf8))
        XCTAssertNil(draft.loreLine)
        XCTAssertEqual(draft.title, "Old")
    }

    // MARK: The request

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var bodies: [[String: Any]] = []
        func add(_ b: [String: Any]) { lock.withLock { bodies.append(b) } }
        var all: [[String: Any]] { lock.withLock { bodies } }
    }

    private static func body(of rq: URLRequest) -> [String: Any]? {
        var data = rq.httpBody
        if data == nil, let stream = rq.httpBodyStream {
            var out = Data()
            stream.open()
            defer { stream.close() }
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                out.append(buf, count: n)
            }
            data = out
        }
        guard let d = data else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    override func tearDown() {
        StubNetwork.stop()
        super.tearDown()
    }

    func testSetLoreLineSendsOneLineAndItsTime() async throws {
        let box = Box()
        let id = nightId
        StubNetwork.start { rq in
            if rq.url?.path == "/rest/v1/nights", let b = Self.body(of: rq) { box.add(b) }
            return (200, "[{\"id\":\"\(id)\"}]")
        }
        try await SupabaseAPI.shared.setLoreLine(nightId: nightId, line: "Insa at\nmidnight ", at: twoFourteen)
        let b = try XCTUnwrap(box.all.first)
        XCTAssertEqual(b["lore_line"] as? String, "Insa at midnight")
        let stamp = try XCTUnwrap(b["lore_line_at"] as? String)
        XCTAssertEqual(ISO8601DateFormatter().date(from: stamp), twoFourteen)
    }

    func testClearingSendsNulls() async throws {
        let box = Box()
        let id = nightId
        StubNetwork.start { rq in
            if rq.url?.path == "/rest/v1/nights", let b = Self.body(of: rq) { box.add(b) }
            return (200, "[{\"id\":\"\(id)\"}]")
        }
        try await SupabaseAPI.shared.setLoreLine(nightId: nightId, line: nil, at: nil)
        let b = try XCTUnwrap(box.all.first)
        XCTAssertTrue(b["lore_line"] is NSNull)
        XCTAssertTrue(b["lore_line_at"] is NSNull)
    }

    func testSetLoreLineThrowsWhenNoRowChanged() async {
        StubNetwork.start { _ in (200, "[]") }
        do {
            try await SupabaseAPI.shared.setLoreLine(nightId: nightId, line: "x", at: nil)
            XCTFail("expected a throw")
        } catch {}
    }

    func testReadingLinesBeforeTheMigrationGivesNone() async {
        StubNetwork.start { _ in (400, "{\"code\":\"42703\",\"message\":\"column nights.lore_line does not exist\"}") }
        let rows = await SupabaseAPI.shared.fetchMyLoreLines(uid: ownerId)
        XCTAssertTrue(rows.isEmpty)
    }
}
