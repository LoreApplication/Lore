import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Settings → Privacy → Who can see what → Anonymous trends: `SupabaseAPI`'s read and write of
/// `users.share_in_trends`, the switch's model, where it sits, and the page at XL text.
/// Offline: every request is answered from memory by this stub, never by Supabase.
final class TrendsStub: URLProtocol {
    struct Seen {
        let method: String
        let path: String
        let query: [String: String]
        let prefer: String?
        let body: [String: Any]
    }

    final class Server: @unchecked Sendable {
        var requests: [Seen] = []
        var status = 200
        var reply = "[]"
        /// The request arrives and its reply never does.
        var lost = false
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var server: Server?

    static func start(_ server: Server) {
        lock.withLock { self.server = server }
        NoNetwork.on
        URLProtocol.registerClass(TrendsStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(TrendsStub.self)
        lock.withLock { server = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var reply = "[]"
        var status = 200
        var lost = false
        let url = request.url
        let path = url?.path ?? ""
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let body = Self.bodyData(request)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        Self.lock.withLock {
            guard let s = Self.server else { return }
            // Only the users table is recorded and answered; anything else (error reports) gets [].
            if path == "/rest/v1/users" {
                s.requests.append(Seen(method: request.httpMethod ?? "GET", path: path, query: query,
                                       prefer: request.value(forHTTPHeaderField: "Prefer"), body: body))
                reply = s.reply
                status = s.status
                lost = s.lost
            }
        }
        if lost {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func bodyData(_ r: URLRequest) -> Data? {
        if let b = r.httpBody { return b }
        guard let s = r.httpBodyStream else { return nil }
        s.open()
        defer { s.close() }
        var d = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while s.hasBytesAvailable {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            d.append(buf, count: n)
        }
        return d
    }
}

@MainActor
final class AnonymousTrendsTests: XCTestCase {

    private var session: TestSession!
    private let uid = "61616161-6161-4161-8161-616161616161"
    private let api = SupabaseAPI.shared
    private var server = TrendsStub.Server()

    override func setUp() async throws {
        // Also clears sb.blocked (TestSession.keys); `end` puts it back.
        session = .signedIn(uid, access: "test-access", refresh: "test-refresh", username: "tester")
        if let k = TrendsPreference.key(userId: uid) { UserDefaults.standard.removeObject(forKey: k) }
        server = TrendsStub.Server()
        TrendsStub.start(server)
    }

    override func tearDown() async throws {
        TrendsStub.stop()
        // The phone's copy the model writes for the test user (`TrendsPreference`).
        if let k = TrendsPreference.key(userId: uid) { UserDefaults.standard.removeObject(forKey: k) }
        session.end()
    }

    // MARK: fetchShareInTrends

    func testFetchReadsYourOwnRow() async throws {
        server.reply = #"[{"share_in_trends":false}]"#
        let on = try await api.fetchShareInTrends()
        XCTAssertEqual(on, false)
        XCTAssertEqual(server.requests.count, 1)
        let rq = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(rq.method, "GET")
        XCTAssertEqual(rq.query["id"], "eq.\(uid)")
        XCTAssertEqual(rq.query["select"], "share_in_trends")
    }

    func testFetchOn() async throws {
        server.reply = #"[{"share_in_trends":true}]"#
        let on = try await api.fetchShareInTrends()
        XCTAssertEqual(on, true)
    }

    func testFetchMissingColumnIsNil() async throws {
        server.status = 400
        server.reply = #"{"code":"42703","message":"column users.share_in_trends does not exist"}"#
        let on = try await api.fetchShareInTrends()
        XCTAssertNil(on, "a server without the column reads as 'not available yet', not an error")
    }

    func testFetchNoRowIsNil() async throws {
        server.reply = "[]"
        let on = try await api.fetchShareInTrends()
        XCTAssertNil(on)
    }

    func testFetchOtherErrorsThrow() async {
        server.status = 500
        server.reply = #"{"code":"XX000","message":"boom"}"#
        do {
            _ = try await api.fetchShareInTrends()
            XCTFail("a server error must not read as on or off")
        } catch {}
    }

    func testFetchSignedOutMakesNoRequest() async throws {
        // Signed out: the session leaves the vault (the account id with it).
        api.vault.clear()
        let on = try await api.fetchShareInTrends()
        XCTAssertNil(on)
        XCTAssertTrue(server.requests.isEmpty)
    }

    // MARK: setShareInTrends

    func testSetPatchesOnlyYourRowWithTheOneColumn() async throws {
        server.reply = #"[{"share_in_trends":false}]"#
        let saved = try await api.setShareInTrends(false)
        XCTAssertFalse(saved)
        let rq = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(rq.method, "PATCH")
        XCTAssertEqual(rq.query["id"], "eq.\(uid)", "only your own row")
        XCTAssertEqual(rq.query["select"], "share_in_trends")
        XCTAssertEqual(rq.prefer, "return=representation")
        XCTAssertEqual(rq.body.count, 1, "nothing but share_in_trends is sent")
        XCTAssertEqual(rq.body["share_in_trends"] as? Bool, false)
    }

    func testSetBackOn() async throws {
        server.reply = #"[{"share_in_trends":true}]"#
        let saved = try await api.setShareInTrends(true)
        XCTAssertTrue(saved)
        XCTAssertEqual(server.requests.first?.body["share_in_trends"] as? Bool, true)
    }

    func testSetWithNoRowChangedThrows() async {
        server.reply = "[]"
        do {
            _ = try await api.setShareInTrends(false)
            XCTFail("no row back means nothing was saved")
        } catch {}
    }

    func testSetRefusedThrows() async {
        server.status = 403
        server.reply = #"{"code":"42501","message":"permission denied for table users"}"#
        do {
            _ = try await api.setShareInTrends(false)
            XCTFail("a refusal must throw")
        } catch let error as SupabaseAPI.Err {
            XCTAssertTrue(error.isRefused)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testSetSignedOutMakesNoRequest() async {
        // Signed out: the session leaves the vault (the account id with it).
        api.vault.clear()
        do {
            _ = try await api.setShareInTrends(false)
            XCTFail("signed out must throw")
        } catch {}
        XCTAssertTrue(server.requests.isEmpty)
    }

    // MARK: The model

    private struct Offline: Error {}

    private func model(_ value: Bool?, saves: @escaping (Bool) async throws -> Bool = { $0 }) -> AnonymousTrendsModel {
        let m = AnonymousTrendsModel()
        m.fetch = { value }
        m.save = saves
        return m
    }

    func testOnByDefaultBeforeLoading() {
        let m = AnonymousTrendsModel()
        XCTAssertTrue(m.isOn)
        XCTAssertFalse(m.available, "the switch waits for the server")
    }

    func testLoadShowsTheServersValue() async {
        let off = model(false)
        await off.load()
        XCTAssertFalse(off.isOn)
        XCTAssertTrue(off.available)
        XCTAssertNil(off.note)

        let on = model(true)
        await on.load()
        XCTAssertTrue(on.isOn)
    }

    func testNoSettingOnTheServerYet() async {
        var saves = 0
        let m = model(nil, saves: { saves += 1; return $0 })
        await m.load()
        XCTAssertFalse(m.available)
        XCTAssertEqual(m.note, AnonymousTrendsModel.unavailable)
        await m.set(false)
        XCTAssertEqual(saves, 0, "nothing is sent while the setting isn't there")
        XCTAssertTrue(m.isOn)
    }

    func testLoadFailureSaysSo() async {
        let m = AnonymousTrendsModel()
        m.fetch = { throw Offline() }
        await m.load()
        XCTAssertFalse(m.available)
        XCTAssertEqual(m.note, AnonymousTrendsModel.loadFailed)
    }

    func testTurningOffSavesAndKeepsTheServersAnswer() async {
        var sent: [Bool] = []
        let m = model(true, saves: { sent.append($0); return $0 })
        await m.load()
        await m.set(false)
        XCTAssertEqual(sent, [false])
        XCTAssertFalse(m.isOn)
        XCTAssertFalse(m.saving)
        XCTAssertNil(m.failure)
        await m.set(true)
        XCTAssertEqual(sent, [false, true])
        XCTAssertTrue(m.isOn)
    }

    func testAFailedSavePutsTheSwitchBack() async {
        let m = model(true, saves: { _ in throw Offline() })
        await m.load()
        await m.set(false)
        XCTAssertTrue(m.isOn, "the switch goes back to what the server still has")
        XCTAssertEqual(m.failure, AnonymousTrendsModel.saveFailed)
        XCTAssertFalse(m.saving)
    }

    /// The change landed and only the reply was lost: the switch must not go back to On.
    func testALostReplyShowsWhatTheServerHas() async {
        var server = true
        let m = AnonymousTrendsModel()
        m.fetch = { server }
        m.save = { server = $0; throw URLError(.networkConnectionLost) }
        await m.load()
        await m.set(false)
        XCTAssertFalse(m.isOn)
        XCTAssertNil(m.failure)
        XCTAssertTrue(m.available)
        XCTAssertFalse(TrendsPreference.isOn(userId: uid))
    }

    /// Nobody knows which it is: the switch says neither, as when the setting didn't load.
    func testALostReplyThatCantBeCheckedSaysSo() async {
        var online = true
        let m = AnonymousTrendsModel()
        m.fetch = { if online { return true }; throw URLError(.timedOut) }
        m.save = { _ in online = false; throw URLError(.timedOut) }
        await m.load()
        await m.set(false)
        XCTAssertFalse(m.available)
        XCTAssertEqual(m.note, AnonymousTrendsModel.loadFailed)
        XCTAssertFalse(m.saving)
        online = true
        await m.load()
        XCTAssertTrue(m.available)
        XCTAssertNil(m.note)
    }

    /// The server's own no is an answer: nothing more is asked.
    func testARefusedSaveGoesBackWithoutAsking() async {
        var reads = 0
        let m = AnonymousTrendsModel()
        m.fetch = { reads += 1; return true }
        m.save = { _ in throw SupabaseAPI.Err.http(status: 403, code: "42501", message: "no") }
        await m.load()
        await m.set(false)
        XCTAssertTrue(m.isOn)
        XCTAssertEqual(m.failure, AnonymousTrendsModel.saveFailed)
        XCTAssertEqual(reads, 1)
    }

    func testSettingTheSameValueSendsNothing() async {
        var saves = 0
        let m = model(true, saves: { saves += 1; return $0 })
        await m.load()
        await m.set(true)
        XCTAssertEqual(saves, 0)
    }

    /// The feed's trend hints read the phone's copy (#198's `TrendsPreference`), so it follows
    /// what the server says on load and after a save, and stays put when a save fails.
    func testThePhonesCopyFollowsTheServer() async {
        XCTAssertTrue(TrendsPreference.isOn(userId: uid), "on until told otherwise")
        let m = model(false, saves: { $0 })
        await m.load()
        XCTAssertFalse(TrendsPreference.isOn(userId: uid))
        await m.set(true)
        XCTAssertTrue(TrendsPreference.isOn(userId: uid))

        let failing = model(true, saves: { _ in throw Offline() })
        await failing.load()
        await failing.set(false)
        XCTAssertTrue(TrendsPreference.isOn(userId: uid), "a failed save leaves the phone's copy alone")
    }

    // MARK: Where it is, and what it says

    /// Launch (Dec 17): the switch is in the App Store build. Release runs with
    /// `FeatureFlags.shipped`, which shows Anonymous trends; the flag can still pull it.
    func testTheTrendsSwitchShipsInRelease() {
        XCTAssertTrue(WhoCanSeeView.showsTrends(.shipped))
        XCTAssertTrue(WhoCanSeeView.showsTrends(.allOn))
        XCTAssertTrue(WhoCanSeeView.showsTrends(), "tests run with the shipped flags")
        var pulled = FeatureFlags.shipped
        pulled.anonymousTrends = false
        XCTAssertFalse(WhoCanSeeView.showsTrends(pulled))
    }

    /// The profile's Top % sheet says where the switch is by this name.
    func testItsNameAndIcon() {
        XCTAssertEqual(AnonymousTrendsModel.title, "Anonymous trends")
        XCTAssertTrue(FriendCityRankCopy.explainer.contains(AnonymousTrendsModel.title))
        XCTAssertNotNil(UIImage(systemName: AnonymousTrendsModel.icon))
    }

    // MARK: XL text

    /// At AX3 the switch goes under its title, so nothing sits beside "Anonymous trends".
    func testSwitchTitleHasTheWholeWidthAtXL() {
        let title = AnonymousTrendsModel.title
        let label = XLLayoutProbe.fittingSize(SettingsRowLabel(title: title, icon: AnonymousTrendsModel.icon),
                                              width: .greatestFiniteMagnitude, size: .accessibility3)
        let text = XLLayoutProbe.fittingSize(Text(title), width: .greatestFiniteMagnitude, size: .accessibility3)
        XCTAssertEqual(label.width, text.width, accuracy: 1)
        XCTAssertTrue(SettingsView.toggleStacks(at: .accessibility3))
    }

    /// The pages scroll up and down only at XL: nothing runs off the side of the phone.
    func testScreensFitThePhoneWidthAtXL() {
        let fixed = model(true)
        let screens: [(String, AnyView)] = [
            ("Who can see what", AnyView(NavigationStack {
                WhoCanSeeView(privacy: AccountPrivacyModel(), trends: fixed, autoLink: AutoLinkNightsModel(), findable: FindableByNumberModel())
            })),
            ("Nights you're on", AnyView(NavigationStack {
                NightsYoureOnView(fetch: { [NightYoureOn(id: "a", title: nil, date: nil, owner: "Sam")] })
            })),
        ]
        for (name, screen) in screens {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let scrolls = XLLayoutProbe.scrollViews(screen, size: size)
                let main = scrolls.first
                XCTAssertNotNil(main, "\(name) at \(size): no list that fits the width")
                if let main {
                    XCTAssertLessThanOrEqual(main.frame.width, XLLayoutProbe.phone.width + 1, "\(name) at \(size)")
                }
            }
        }
    }
}
