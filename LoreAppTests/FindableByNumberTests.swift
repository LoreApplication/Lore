import XCTest
import LoreCore
@testable import LoreApp

/// "People with my number can find me", and how often the Feed sends your contacts' numbers.
/// Offline: `TrendsStub` answers for the users table.
@MainActor
final class FindableByNumberTests: XCTestCase {
    private var session: TestSession!
    private let uid = "71717171-7171-4171-8171-717171717171"
    private let api = SupabaseAPI.shared
    private var server = TrendsStub.Server()
    private var folder: URL!

    override func setUp() async throws {
        session = .signedIn(uid, access: "test-access", refresh: "test-refresh", username: "tester")
        server = TrendsStub.Server()
        TrendsStub.start(server)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FindableByNumber-\(UUID().uuidString)")
        OfflineCopies.store = SavedCopies(root: folder)
    }

    override func tearDown() async throws {
        OfflineCopies.store?.clear()
        OfflineCopies.store = nil
        try? FileManager.default.removeItem(at: folder)
        TrendsStub.stop()
        session.end()
    }

    // MARK: The setting

    func testReadsAndChangesOnlyYourOwnRow() async throws {
        server.reply = #"[{"findable_by_number":false}]"#
        let on = try await api.fetchFindableByNumber()
        XCTAssertEqual(on, false)
        let saved = try await api.setFindableByNumber(false)
        XCTAssertFalse(saved)
        XCTAssertEqual(server.requests.map(\.method), ["GET", "PATCH"])
        XCTAssertTrue(server.requests.allSatisfy { $0.query["id"] == "eq.\(uid)" && $0.query["select"] == "findable_by_number" })
        XCTAssertEqual(server.requests.last?.body.count, 1, "nothing else is sent")
        XCTAssertEqual(server.requests.last?.body["findable_by_number"] as? Bool, false)
    }

    func testNoRowInSettingsUntilTheServerHasIt() async {
        server.status = 400
        server.reply = #"{"code":"42703","message":"column users.findable_by_number does not exist"}"#
        let model = FindableByNumberModel()
        await model.load()
        XCTAssertFalse(model.available)
        await model.set(false)
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(server.requests.count, 1, "nothing to change yet")
    }

    func testAChangeThatFailsGoesBackAndSaysSo() async {
        struct Offline: Error {}
        let model = FindableByNumberModel()
        model.fetch = { true }
        model.save = { _ in throw Offline() }
        await model.load()
        await model.set(false)
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(model.failure, FindableByNumberModel.saveFailed)
        model.save = { $0 }
        await model.set(false)
        XCTAssertFalse(model.isOn)
        XCTAssertNil(model.failure)
    }

    /// Turned off while the page was still reading the setting again: the late answer said On.
    func testAnAnswerFromBeforeTheChangeIsDropped() async {
        let model = FindableByNumberModel()
        model.fetch = { true }
        model.save = { $0 }
        await model.load()
        model.fetch = {
            await model.set(false)
            return true
        }
        await model.load()
        XCTAssertFalse(model.isOn)
    }

    // MARK: The Feed's contacts

    private final class Asked: @unchecked Sendable { var phones: [[String]] = [] }

    private func profile(_ id: String) -> SBProfile {
        SBProfile(id: id, username: "sam.k", phone: nil, displayName: "Sam", bio: nil, avatarUrl: nil, tasteTags: nil,
                  inviteCode: nil, matchedPhone: "+15552010003")
    }

    func testTheFeedAsksAboutYourContactsOnceNotAtEveryLaunch() async throws {
        let asked = Asked()
        let match: ContactsOnLore.Matcher = { asked.phones.append($0); return [self.profile("sam-id")] }
        let first = await ContactsOnLore.forFeed(phones: { ["+15552010003"] }, match: match)
        let again = await ContactsOnLore.forFeed(phones: { ["+15552010003"] }, match: match)
        XCTAssertEqual(first.map(\.id), ["sam-id"])
        XCTAssertEqual(again.map(\.id), ["sam-id"])
        XCTAssertEqual(asked.phones.count, 1)
        XCTAssertNil(again.first?.matchedPhone, "no number is kept")
    }

    func testAFailedCheckIsTriedAgainAndSetupsAnswerIsUsed() async {
        struct Offline: Error {}
        let none = await ContactsOnLore.forFeed(phones: { ["+15552010003"] }, match: { _ in throw Offline() })
        XCTAssertTrue(none.isEmpty)
        // Setup checked them, hashed: the Feed needn't send them again.
        ContactsOnLore.keepForFeed([profile("sam-id")], owner: uid)
        let kept = await ContactsOnLore.forFeed(phones: { XCTFail("not read"); return [] }, match: { _ in throw Offline() })
        XCTAssertEqual(kept.map(\.id), ["sam-id"])
        // Someone blocked leaves it at once.
        OfflineCopies.drop(["SAM-ID"])
        let after = await ContactsOnLore.forFeed(phones: { [] }, match: { _ in [] })
        XCTAssertTrue(after.isEmpty)
    }

    func testANumbersSpellingsAreSentTogether() {
        let sent = ContactSync.inOrder(["+12125550102", "2125550101", "12125550102", "+12125550101", "2125550102", "12125550101"])
        XCTAssertEqual(sent.map { String($0.suffix(1)) }, ["1", "1", "1", "2", "2", "2"],
                       "one batch, so the server counts each number once")
    }
}
