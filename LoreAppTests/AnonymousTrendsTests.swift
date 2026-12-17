import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Settings → Privacy → Data and privacy → Anonymous trends: `SupabaseAPI`'s read and write of
/// `users.share_in_trends`, the screen's model, where the row sits, and the screens at XL text.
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
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var server: Server?

    static func start(_ server: Server) {
        lock.withLock { self.server = server }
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
            }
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

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.blocked"]
    private var saved: [String: Any] = [:]
    private let uid = "61616161-6161-4161-8161-616161616161"
    private let api = SupabaseAPI.shared
    private var server = TrendsStub.Server()

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.removeObject(forKey: "sb.blocked")
        if let k = TrendsPreference.key(userId: uid) { UserDefaults.standard.removeObject(forKey: k) }
        server = TrendsStub.Server()
        TrendsStub.start(server)
    }

    override func tearDown() async throws {
        TrendsStub.stop()
        // The phone's copy the model writes for the test user (`TrendsPreference`).
        if let k = TrendsPreference.key(userId: uid) { UserDefaults.standard.removeObject(forKey: k) }
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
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
        UserDefaults.standard.removeObject(forKey: "sb.uid")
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
        UserDefaults.standard.removeObject(forKey: "sb.uid")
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
    /// `FeatureFlags.shipped`, which shows the Anonymous trends row; the flag can still pull it.
    func testTheTrendsRowShipsInRelease() {
        XCTAssertTrue(DataPrivacyView.showsTrends(.shipped))
        XCTAssertTrue(DataPrivacyView.showsTrends(.allOn))
        XCTAssertTrue(DataPrivacyView.showsTrends(), "tests run with the shipped flags")
        var pulled = FeatureFlags.shipped
        pulled.anonymousTrends = false
        XCTAssertFalse(DataPrivacyView.showsTrends(pulled))
    }

    func testAnonymousTrendsIsTheLastRowOfDataAndPrivacy() {
        XCTAssertEqual(DataPrivacyView.rows.last, "Anonymous trends")
        XCTAssertEqual(DataPrivacyView.rows.first, "Privacy Policy")
    }

    /// Ben (Dec 16): the rows look like every other Settings row. Each has an icon, and Anonymous
    /// trends uses the same one as its switch.
    func testEveryDataAndPrivacyRowHasAnIcon() {
        XCTAssertEqual(DataPrivacyView.rowIcons.count, DataPrivacyView.rows.count)
        for (title, icon) in zip(DataPrivacyView.rows, DataPrivacyView.rowIcons) {
            XCTAssertFalse(icon.isEmpty, "\(title) has no icon")
            XCTAssertNotNil(UIImage(systemName: icon), "\(title): \(icon) isn't an SF Symbol")
        }
        XCTAssertEqual(DataPrivacyView.rowIcons.last, AnonymousTrendsView.icon)
    }

    /// Each Data and privacy row is sized like a one-line sibling row on Settings ("Blocked
    /// people") with the same icon: same font, same icon, nothing smaller or quieter. At standard
    /// text both are one line, so they're the same height. At XL the icon sits above the title and a
    /// longer title wraps (as "Anonymous trends" does), so the row is at least the sibling's height,
    /// never less. (The sibling has the row's own icon because at XL each SF Symbol has its own
    /// height.) And it fits the phone's width, so nothing is cut short.
    func testDataAndPrivacyRowsMatchSettingsRows() {
        let rowWidth = XLLayoutProbe.phone.width - 2 * 36
        for size in [DynamicTypeSize.large, .accessibility3] {
            for index in DataPrivacyView.rows.indices {
                let title = DataPrivacyView.rows[index]
                let sibling = XLLayoutProbe.fittingSize(
                    SettingsNavLabel(title: "Blocked people", icon: DataPrivacyView.rowIcons[index]),
                    width: rowWidth, size: size)
                let row = XLLayoutProbe.fittingSize(DataPrivacyView.rowLabel(index), width: rowWidth, size: size)
                if size.isAccessibilitySize {
                    XCTAssertGreaterThanOrEqual(row.height, sibling.height - 1, "\(title) at \(size)")
                } else {
                    XCTAssertEqual(row.height, sibling.height, accuracy: 1, "\(title) at \(size)")
                }
                XCTAssertLessThanOrEqual(row.width, rowWidth + 1, "\(title) at \(size)")
            }
        }
    }

    func testCopyIsShortAndPlain() {
        XCTAssertEqual(AnonymousTrendsView.rowTitle, "Anonymous trends")
        XCTAssertEqual(AnonymousTrendsView.toggleTitle, "Include my nights")
        XCTAssertTrue(AnonymousTrendsView.explanation.contains("never names anyone"))
        XCTAssertLessThanOrEqual(AnonymousTrendsView.explanation.count, 200, "a short explanation, not a page")
    }

    // MARK: XL text

    /// At AX3 the switch goes under its title, so nothing sits beside "Include my nights".
    func testSwitchTitleHasTheWholeWidthAtXL() {
        let title = AnonymousTrendsView.toggleTitle
        let label = XLLayoutProbe.fittingSize(SettingsRowLabel(title: title, icon: "chart.line.uptrend.xyaxis"),
                                              width: .greatestFiniteMagnitude, size: .accessibility3)
        let text = XLLayoutProbe.fittingSize(Text(title), width: .greatestFiniteMagnitude, size: .accessibility3)
        XCTAssertEqual(label.width, text.width, accuracy: 1)
        XCTAssertTrue(SettingsView.toggleStacks(at: .accessibility3))
    }

    /// Both screens scroll up and down only at XL: nothing runs off the side of the phone.
    func testScreensFitThePhoneWidthAtXL() {
        let fixed = model(true)
        let screens: [(String, AnyView)] = [
            ("Data and privacy", AnyView(NavigationStack { DataPrivacyView() })),
            ("Anonymous trends", AnyView(NavigationStack { AnonymousTrendsView(model: fixed) })),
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
