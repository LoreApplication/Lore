#if DEBUG
import Foundation
import UIKit
import LoreCore

// MARK: - Fake Supabase (DEBUG builds only)

/// An in-memory stand-in for Supabase, for simulator tests that use the app the way a person does.
///
/// Launch a Debug build with `-LoreFakeServer <scenario>` (scenarios: `FakeSeed.scenarios`) and
/// every request the app makes through `URLSession.shared` (PostgREST, RPCs, Auth, Storage,
/// AsyncImage) is answered by `FakeStore` in this process. `SupabaseAPI` talks to
/// `FakeServer.baseURL` (a `.invalid` host), and `FakeSupabaseProtocol` answers anything aimed at
/// any other host, the live project included, with a connection error. Nothing leaves the phone.
///
/// Each launch starts from a clean phone (this app's defaults and Application Support are wiped)
/// and the scenario's data. Writes (log a night, rank, tag, like, comment, follow) change the
/// in-memory tables for the rest of that launch only.
///
/// Launch environment, all optional:
/// - `LORE_FAKE_CONTROL_DIR`: a folder the test runner shares with the app. While a file named
///   `offline` is in it, every request fails as if the phone had no connection.
/// - `LORE_FAKE_LATENCY_MS`: delay before each answer (default 40 ms).
/// - `LORE_SIM_OUT`: a folder for `app-errors.jsonl` (rows the app sent to `app_errors`),
///   `hangs.log` (main thread blocked for more than 5 s) and `outbox.jsonl` (every invite text
///   the app was about to hand to Messages or the share sheet, `recordOutgoingText`).
/// - `LORE_FAKE_STATE_FILE`: the server's tables and accounts are kept in this file, so a later
///   launch (another person's fresh install, or the same person reopening the app) finds what
///   an earlier launch wrote. Read at launch when it exists, written after every write. Without
///   it each launch starts from the scenario alone.
///
/// Launch argument, optional: `-LoreFakeContacts "Sam Okafor:+12125550177;…"`: the phone's
/// address book, with Contacts access already on (`ContactSync`). Without it the real address
/// book and permission are used.
///
/// `-LoreFakeFriendsNewYearsEve YES`, with `-LoreNewYearsNow` on January 1: Maya's newest night, with the
/// signed-in account on it, is New Year's Eve.
///
/// `-LoreFakeBusyTouch 0.06`: the main thread is busy for that many seconds each time a finger lands, as
/// on a slow or loaded phone (`FakeBusyTouch`).
enum FakeServer {
    /// The launch argument (`-LoreFakeServer <scenario>`) and its UserDefaults key.
    static let argumentKey = "LoreFakeServer"
    static let host = "fake-supabase.lore.invalid"
    static let baseURL = "https://\(host)"
    /// The live project's host. Never contacted while the fake is on; `FakeServerTests` checks it.
    static let liveHost = "uuvmkntzriiwnrqbjdtg.supabase.co"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var current: FakeStore?
    nonisolated(unsafe) private static var refused: [String] = []
    nonisolated(unsafe) private static var forcedOffline = false
    nonisolated(unsafe) private static var controlDir: String?
    nonisolated(unsafe) private static var outputDir: String?
    nonisolated(unsafe) private static var delay: TimeInterval = 0.04
    nonisolated(unsafe) private static var stateFile: String?
    nonisolated(unsafe) private static var fakeContacts: [DeviceContact]?

    /// The launch argument for the fake address book.
    static let contactsArgumentKey = "LoreFakeContacts"

    /// The fake address book (`-LoreFakeContacts`), or nil to use the phone's own.
    static var contacts: [DeviceContact]? { lock.withLock { fakeContacts } }

    /// `"Sam Okafor:+12125550177;Jake:+12125550178"` as contacts, sorted by name as
    /// `ContactSync.fetchContacts` sorts them. Entries without a name and a number are dropped.
    static func parseContacts(_ raw: String) -> [DeviceContact] {
        raw.split(separator: ";").enumerated().compactMap { (item) -> DeviceContact? in
            let parts: [String] = item.element.split(separator: ":", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return DeviceContact(id: "fake-contact-\(item.offset)", name: parts[0], phone: parts[1],
                                 allPhones: [parts[1]])
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The invite text the app is about to hand to Messages or the share sheet, appended to
    /// `outbox.jsonl` in `LORE_SIM_OUT`: the simulator can't send texts, so this is how a test
    /// reads the link a friend would get. Does nothing unless the fake is on.
    static func recordOutgoingText(_ message: String, to phone: String?) {
        guard isActive else { return }
        let row: FakeRow = ["message": message, "to": phone.map { $0 as Any } ?? NSNull()]
        appendOutput(FakeStore.jsonLine(row), to: "outbox.jsonl")
    }

    /// Writes the server's state to `LORE_FAKE_STATE_FILE`, when set.
    static func saveState(_ store: FakeStore) {
        guard let path = lock.withLock({ stateFile }) else { return }
        store.saveState(to: URL(fileURLWithPath: path))
    }

    /// The running fake, or nil when the app talks to the real server.
    static var store: FakeStore? { lock.withLock { current } }
    static var isActive: Bool { store != nil }
    /// `SupabaseAPI`'s base URL while the fake is on.
    static var activeBaseURL: String? { isActive ? baseURL : nil }
    static var latency: TimeInterval { lock.withLock { delay } }

    /// Hosts of requests the fake refused because they weren't for it (the live project, an
    /// image CDN). Each refused request failed with "can't connect" and sent nothing.
    static var refusedHosts: [String] { lock.withLock { refused } }
    static func noteRefused(_ host: String) { lock.withLock { refused.append(host) } }

    /// True while the test runner says the phone is offline (the control folder's `offline`
    /// file), or a test set it in-process.
    static var isOffline: Bool {
        let (forced, dir) = lock.withLock { (forcedOffline, controlDir) }
        if forced { return true }
        guard let dir else { return false }
        return FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("offline"))
    }

    static func setOffline(_ on: Bool) { lock.withLock { forcedOffline = on } }

    /// Turns the fake on in this process with a scenario's data. Unit tests call this directly;
    /// the app calls it through `activateFromLaunchArguments`.
    @discardableResult
    static func install(scenario: String) -> FakeStore {
        let store = FakeStore(seed: FakeSeed.make(scenario))
        lock.withLock {
            current = store
            refused = []
            forcedOffline = false
        }
        URLProtocol.registerClass(FakeSupabaseProtocol.self)
        return store
    }

    /// Turns it off again (unit tests).
    static func uninstall() {
        URLProtocol.unregisterClass(FakeSupabaseProtocol.self)
        lock.withLock {
            current = nil
            refused = []
            forcedOffline = false
            controlDir = nil
            outputDir = nil
            stateFile = nil
            fakeContacts = nil
        }
    }

    /// App launch: does nothing unless `-LoreFakeServer <scenario>` was passed. Must run before
    /// anything reads the session (AuthModel, AppModel), so `LoreApp.init` calls it first.
    static func activateFromLaunchArguments() {
        let defaults = UserDefaults.standard
        guard let scenario = defaults.string(forKey: argumentKey), !scenario.isEmpty else { return }
        // A clean phone on every launch: no session, draft, queued photo or error report left
        // over from a real account or an earlier run. Launch arguments live in their own domain
        // and survive this.
        if let bundle = Bundle.main.bundleIdentifier {
            defaults.removePersistentDomain(forName: bundle)
        }
        clearLocalFiles()
        let env = ProcessInfo.processInfo.environment
        lock.withLock {
            controlDir = env["LORE_FAKE_CONTROL_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            outputDir = env["LORE_SIM_OUT"].flatMap { $0.isEmpty ? nil : $0 }
            if let ms = env["LORE_FAKE_LATENCY_MS"].flatMap(Double.init), ms >= 0 { delay = ms / 1000 }
        }
        let store = install(scenario: scenario)
        let keptState = env["LORE_FAKE_STATE_FILE"].flatMap { $0.isEmpty ? nil : $0 }
        let contactList = defaults.string(forKey: contactsArgumentKey).map(parseContacts)
        lock.withLock {
            stateFile = keptState
            fakeContacts = contactList
        }
        // What earlier launches wrote (another person's phone, or this one before it closed).
        if let keptState, store.loadState(from: URL(fileURLWithPath: keptState)) {
            print("[FakeServer] server state from \(keptState)")
        }
        store.applySession(to: defaults)
        if env["LORE_FAKE_OFFLINE"] == "1" { setOffline(true) }
        // Started once the app is up: a cold launch on a busy simulator is slow, not a hang.
        let watchdogDir = lock.withLock { outputDir }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            FakeHangWatchdog.start(outputDirectory: watchdogDir)
        }
        print("[FakeServer] on: scenario \(scenario), base \(baseURL)")
        let busy = defaults.double(forKey: FakeBusyTouch.argumentKey)
        if busy > 0 { FakeBusyTouch.start(seconds: busy) }
    }

    /// Appends one line to a file in `LORE_SIM_OUT`, when set.
    static func appendOutput(_ line: String, to file: String) {
        guard let dir = lock.withLock({ outputDir }) else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent(file)
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: url)
        }
    }

    private static func clearLocalFiles() {
        // The same phone opened again: what Lore keeps for opening offline stays (OfflineOpenTests).
        let keepsPhone = ProcessInfo.processInfo.environment["LORE_FAKE_KEEP_PHONE"] == "1"
        let fm = FileManager.default
        for dir in [fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
                    fm.urls(for: .cachesDirectory, in: .userDomainMask).first].compactMap({ $0 }) {
            for item in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            where !(keepsPhone && ["SavedCopies", "LorePhotos", "NightOutbox"].contains(item.lastPathComponent)) {
                try? fm.removeItem(at: item)
            }
        }
    }
}

// MARK: - Keeping tests and screenshots off the live project

/// Refuses every request to the live project, on the phone, while this process runs unit tests or
/// takes screenshots (`-LoreShotScreen`, `-LorePhotoShots`). On from the app's launch, before anything
/// can ask. A test that stubs the network registers its stub later, so the stub is asked first; so is
/// the fake server.
final class LiveServerBlock: URLProtocol {
    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    /// Read from the launch arguments, which don't change.
    static let isOn: Bool = isTesting || ["LoreShotScreen", "LorePhotoShots"].contains {
        UserDefaults.standard.string(forKey: $0) != nil
    }
    /// Not a connection error: nothing on screen says "offline" for it (`ConnectionWatch`).
    static let refusal = URLError(.resourceUnavailable)

    nonisolated(unsafe) private(set) static var isInstalled = false

    static func installIfNeeded() {
        if isOn, !isInstalled { isInstalled = URLProtocol.registerClass(LiveServerBlock.self) }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.lowercased() == FakeServer.liveHost
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: Self.refusal) }
    override func stopLoading() {}
}

// MARK: - URL protocol

/// Answers every `URLSession.shared` request while the fake is on: the fake host from
/// `FakeStore`, every other host with a connection error (so nothing can reach the network).
final class FakeSupabaseProtocol: URLProtocol {
    private let stateLock = NSLock()
    private var stopped = false
    private var reply: FakeReply?
    private var failure: Error?

    override class func canInit(with request: URLRequest) -> Bool { FakeServer.isActive }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = self.request
        guard let url = request.url else {
            finish(failure: URLError(.badURL))
            return
        }
        guard url.host?.lowercased() == FakeServer.host else {
            FakeServer.noteRefused(url.host ?? "")
            finish(failure: URLError(.cannotConnectToHost))
            return
        }
        if FakeServer.isOffline {
            finish(failure: URLError(.notConnectedToInternet))
            return
        }
        guard let store = FakeServer.store else {
            finish(failure: URLError(.cannotConnectToHost))
            return
        }
        let body = Self.bodyData(of: request)
        let headers = request.allHTTPHeaderFields ?? [:]
        let answer = store.handle(method: request.httpMethod ?? "GET", url: url, headers: headers, body: body)
        finish(reply: answer)
    }

    override func stopLoading() {
        stateLock.withLock { stopped = true }
    }

    /// Answers after `FakeServer.latency`, on the thread URLSession started this load on.
    private func finish(reply: FakeReply? = nil, failure: Error? = nil) {
        stateLock.withLock {
            self.reply = reply
            self.failure = failure
        }
        let thread = Thread.current
        var modes = [RunLoop.Mode.default.rawValue]
        if let mode = RunLoop.current.currentMode?.rawValue, mode != RunLoop.Mode.default.rawValue {
            modes.append(mode)
        }
        let wait = FakeServer.latency
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.perform(#selector(self.deliver), on: thread, with: nil, waitUntilDone: false, modes: modes)
        }
    }

    @objc private func deliver() {
        let (isStopped, reply, failure) = stateLock.withLock { (stopped, self.reply, self.failure) }
        guard !isStopped, let client = client else { return }
        if let failure {
            client.urlProtocol(self, didFailWithError: failure)
            return
        }
        guard let reply, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": reply.contentType,
                                                            "X-Lore-Fake": "1"]) else {
            client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !reply.body.isEmpty { client.urlProtocol(self, didLoad: reply.body) }
        client.urlProtocolDidFinishLoading(self)
    }

    /// A URLProtocol sees a JSON body as a stream, not `httpBody`. Upload tasks' bodies aren't
    /// visible at all; Storage then stores a placeholder.
    static func bodyData(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

// MARK: - Replies

struct FakeReply {
    var status: Int
    var body: Data
    var contentType: String = "application/json; charset=utf-8"

    static func json(_ status: Int, _ object: Any) -> FakeReply {
        // JSONSerialization raises (crashes) on objects it can't write, so check containers first.
        let data: Data
        if object is [Any] || object is [String: Any] {
            data = JSONSerialization.isValidJSONObject(object)
                ? ((try? JSONSerialization.data(withJSONObject: object)) ?? Data("[]".utf8))
                : Data("[]".utf8)
        } else if object is NSNull {
            data = Data("null".utf8)
        } else {
            data = (try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed]))
                ?? Data("null".utf8)
        }
        return FakeReply(status: status, body: data)
    }

    static func empty(_ status: Int) -> FakeReply { FakeReply(status: status, body: Data()) }

    /// A PostgREST-shaped error.
    static func error(_ status: Int, _ code: String, _ message: String) -> FakeReply {
        let body: [String: Any] = ["code": code, "message": message, "details": NSNull(), "hint": NSNull()]
        return .json(status, body)
    }

    /// A Supabase Auth-shaped error.
    static func authError(_ status: Int, _ code: String, _ message: String) -> FakeReply {
        let body: [String: Any] = ["code": status, "error_code": code, "msg": message]
        return .json(status, body)
    }
}

// MARK: - Store

typealias FakeRow = [String: Any]

struct FakeAuthUser {
    let id: String
    var email: String
    var password: String
}

/// Everything the fake server holds: tables, Auth users and Storage objects, behind one lock.
/// Requests are answered PostgREST-style (filters, order, limit/offset, embedded selects,
/// `Prefer`), with row level security close to the real policies.
final class FakeStore {
    private let lock = NSLock()
    private var tables: [String: [FakeRow]]
    private var authUsers: [FakeAuthUser]
    private var objects: [String: Data] = [:]
    private var imageCache: [String: Data] = [:]
    private let signedInUserId: String?
    private let showOnboarding: Bool
    /// Every request, as "METHOD /path", for tests.
    private(set) var log: [String] = []

    init(seed: FakeSeedData) {
        tables = seed.tables
        authUsers = seed.authUsers
        signedInUserId = seed.signedInUserId
        showOnboarding = seed.showOnboarding
    }

    // MARK: Session

    /// Puts the scenario's signed-in account (if any) on the phone, as a real sign-in would.
    func applySession(to defaults: UserDefaults) {
        guard let uid = signedInUserId,
              let user = lock.withLock({ tables["users"]?.first { str($0["id"]) == uid } }) else { return }
        // The tokens go where a real sign-in puts them: the session vault (the Keychain), which
        // also stores the account id in UserDefaults (`sb.uid`).
        SupabaseAPI.shared.vault.save(SessionVault.Tokens(access: Self.accessToken(uid),
                                                          refresh: Self.refreshToken(uid), userId: uid))
        defaults.set(uid, forKey: "sb.uid")
        defaults.set(str(user["username"]) ?? "", forKey: "sb.username")
        if let code = str(user["invite_code"]) { defaults.set(code, forKey: "sb.invite") }
        if !showOnboarding { defaults.set(true, forKey: "onboardingDone.\(uid)") }
        // The morning debrief already ran today, so it doesn't cover the screen under test.
        let f = DateFormatter()
        f.calendar = Calendar.current
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        defaults.set(f.string(from: Date()), forKey: "lastDebriefDate.\(uid)")
    }

    static func accessToken(_ uid: String) -> String { "fake-access-\(uid)" }
    static func refreshToken(_ uid: String) -> String { "fake-refresh-\(uid)" }

    // MARK: Reading state (tests)

    func rows(_ table: String) -> [FakeRow] { lock.withLock { tables[table] ?? [] } }
    func count(_ table: String) -> Int { rows(table).count }
    var requestLog: [String] { lock.withLock { log } }

    // MARK: Requests

    func handle(method: String, url: URL, headers: [String: String], body: Data) -> FakeReply {
        let reply = answer(method: method, url: url, headers: headers, body: body)
        // Kept for the next launch (LORE_FAKE_STATE_FILE), after anything that may have written.
        if method != "GET" && method != "HEAD" { FakeServer.saveState(self) }
        return reply
    }

    // MARK: State kept between launches

    /// Writes the tables and accounts as JSON (atomically, so a launch that is killed mid-write
    /// leaves the last good file). Storage objects aren't kept: photos come back as placeholders.
    func saveState(to url: URL) {
        let state: [String: Any] = lock.withLock {
            ["tables": tables,
             "authUsers": authUsers.map { ["id": $0.id, "email": $0.email, "password": $0.password] }]
        }
        guard JSONSerialization.isValidJSONObject(state),
              let data = try? JSONSerialization.data(withJSONObject: state) else {
            print("[FakeServer] couldn't write the server state: not JSON")
            return
        }
        try? data.write(to: url, options: .atomic)
    }

    /// Replaces the tables and accounts with a file `saveState` wrote. False when there is no
    /// such file (the first launch) or it can't be read; the scenario's data stays then.
    @discardableResult
    func loadState(from url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let saved = json["tables"] as? [String: [FakeRow]],
              let users = json["authUsers"] as? [[String: Any]] else { return false }
        let accounts = users.compactMap { u -> FakeAuthUser? in
            guard let id = str(u["id"]), let email = str(u["email"]), let password = str(u["password"]) else { return nil }
            return FakeAuthUser(id: id, email: email, password: password)
        }
        lock.withLock {
            tables = saved
            authUsers = accounts
        }
        return true
    }

    private func answer(method: String, url: URL, headers: [String: String], body: Data) -> FakeReply {
        lock.withLock {
            log.append("\(method) \(url.path)")
            let me = caller(headers)
            let path = url.path
            let query = Self.queryItems(url)
            if path.hasPrefix("/auth/v1/") {
                return auth(String(path.dropFirst("/auth/v1/".count)), method: method, query: query,
                            body: body, me: me)
            }
            if path.hasPrefix("/rest/v1/rpc/") {
                let args = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
                return rpc(String(path.dropFirst("/rest/v1/rpc/".count)), args, me: me)
            }
            if path.hasPrefix("/rest/v1/") {
                let table = String(path.dropFirst("/rest/v1/".count))
                return rest(table, method: method, query: query, headers: headers, body: body, me: me)
            }
            if path.hasPrefix("/storage/v1/") {
                return storage(String(path.dropFirst("/storage/v1/".count)), method: method, body: body,
                               me: me)
            }
            return .error(404, "PGRST125", "Invalid path \(path)")
        }
    }

    /// The signed-in user a request is from: its bearer token, if that names a fake account.
    private func caller(_ headers: [String: String]) -> String? {
        let auth = headers.first { $0.key.lowercased() == "authorization" }?.value ?? ""
        let prefix = "Bearer fake-access-"
        guard auth.hasPrefix(prefix) else { return nil }
        let uid = String(auth.dropFirst(prefix.count))
        return authUsers.contains { $0.id == uid } ? uid : nil
    }

    /// Query items, percent-decoded, in order. Repeated keys are kept (PostgREST allows them).
    static func queryItems(_ url: URL) -> [(String, String)] {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return [] }
        return items.map { ($0.name, $0.value ?? "") }
    }

    // MARK: Auth

    private func auth(_ endpoint: String, method: String, query: [(String, String)], body: Data,
                      me: String?) -> FakeReply {
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        switch endpoint {
        case "signup":
            let email = (str(json["email"]) ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            let password = str(json["password"]) ?? ""
            guard email.contains("@") else {
                return .authError(400, "email_address_invalid", "Unable to validate email address: invalid format")
            }
            guard password.count >= 6 else {
                return .authError(422, "weak_password", "Password should be at least 6 characters.")
            }
            if authUsers.contains(where: { $0.email == email }) {
                return .authError(422, "user_already_exists", "User already registered")
            }
            let user = FakeAuthUser(id: Self.newId(), email: email, password: password)
            authUsers.append(user)
            return .json(200, session(for: user))
        case "token":
            let grant = query.first { $0.0 == "grant_type" }?.1 ?? ""
            if grant == "refresh_token" {
                let token = str(json["refresh_token"]) ?? ""
                let prefix = "fake-refresh-"
                guard token.hasPrefix(prefix),
                      let user = authUsers.first(where: { $0.id == String(token.dropFirst(prefix.count)) }) else {
                    return .authError(400, "refresh_token_not_found", "Invalid Refresh Token")
                }
                return .json(200, session(for: user))
            }
            let email = (str(json["email"]) ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            let password = str(json["password"]) ?? ""
            guard let user = authUsers.first(where: { $0.email == email && $0.password == password }) else {
                return .authError(400, "invalid_credentials", "Invalid login credentials")
            }
            return .json(200, session(for: user))
        case "user":
            guard let me, let user = authUsers.first(where: { $0.id == me }) else {
                return .authError(401, "bad_jwt", "invalid JWT")
            }
            if method == "PUT", let password = str(json["password"]) {
                if let i = authUsers.firstIndex(where: { $0.id == me }) { authUsers[i].password = password }
            }
            // A new email waits for its link, which nobody opens here.
            if method == "PUT", let email = str(json["email"])?.lowercased(), email != user.email {
                if authUsers.contains(where: { $0.email == email }) {
                    return .authError(422, "email_exists", "A user with this email address has already been registered")
                }
                return .json(200, ["id": user.id, "email": user.email, "new_email": email,
                                   "email_change_sent_at": Self.now()])
            }
            return .json(200, ["id": user.id, "email": user.email])
        case "logout":
            return .empty(204)
        case "recover":
            return .json(200, [String: Any]())
        default:
            return .authError(404, "not_found", "Unknown auth endpoint")
        }
    }

    private func session(for user: FakeAuthUser) -> [String: Any] {
        ["access_token": Self.accessToken(user.id), "refresh_token": Self.refreshToken(user.id),
         "token_type": "bearer", "expires_in": 3600,
         "user": ["id": user.id, "email": user.email]]
    }

    // MARK: Storage

    private func storage(_ rest: String, method: String, body: Data, me: String?) -> FakeReply {
        let parts = rest.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        // object/public/<bucket>/<path>, object/sign/<bucket>/<path>, object/authenticated/...
        if parts.count >= 3, parts[0] == "object",
           ["public", "authenticated"].contains(parts[1]) || (parts[1] == "sign" && parts.count >= 4) {
            let key = parts[2...].joined(separator: "/")
            return image(for: key)
        }
        // POST object/sign/<bucket> {paths}
        if method == "POST", parts.count == 3, parts[0] == "object", parts[1] == "sign" {
            let bucket = parts[2]
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            let paths = json["paths"] as? [String] ?? []
            let rows: [[String: Any]] = paths.map { p in
                ["path": p, "signedURL": "/object/sign/\(bucket)/\(p)?token=fake", "error": NSNull()]
            }
            return .json(200, rows)
        }
        // POST/PUT object/<bucket>/<path>: upload
        if (method == "POST" || method == "PUT"), parts.count >= 3, parts[0] == "object" {
            guard let me else { return .json(403, ["statusCode": "403", "error": "Unauthorized", "message": "Not signed in"]) }
            let key = parts[1...].joined(separator: "/")
            // Policies: you may only write in your own folder.
            guard parts.count >= 4, parts[2].lowercased() == me.lowercased() else {
                return .json(403, ["statusCode": "403", "error": "Unauthorized",
                                   "message": "new row violates row-level security policy"])
            }
            objects[key] = body
            imageCache[key] = nil
            return .json(200, ["Key": key])
        }
        // DELETE object/<bucket> {prefixes}
        if method == "DELETE", parts.count == 2, parts[0] == "object" {
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            let names = json["prefixes"] as? [String] ?? []
            var removed: [[String: Any]] = []
            for name in names {
                let key = "\(parts[1])/\(name)"
                if objects.removeValue(forKey: key) != nil { removed.append(["name": name]) }
            }
            return .json(200, removed)
        }
        return .json(400, ["statusCode": "400", "error": "Bad request", "message": "Unknown storage call"])
    }

    /// The stored bytes when they are a real image, otherwise a drawn placeholder (colour from
    /// the path), so every photo and avatar URL in the scenarios shows something.
    private func image(for key: String) -> FakeReply {
        if let data = objects[key], data.count > 100, UIImage(data: data) != nil {
            return FakeReply(status: 200, body: data, contentType: "image/jpeg")
        }
        if let cached = imageCache[key] { return FakeReply(status: 200, body: cached, contentType: "image/jpeg") }
        let data = Self.placeholderJPEG(seed: key)
        imageCache[key] = data
        return FakeReply(status: 200, body: data, contentType: "image/jpeg")
    }

    static func placeholderJPEG(seed: String) -> Data {
        var hash: UInt64 = 1469598103934665603
        for b in seed.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
        let hue = CGFloat(hash % 360) / 360
        let size = CGSize(width: 480, height: 480)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(hue: hue, saturation: 0.7, brightness: 0.55, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: size.height * 0.62, width: size.width, height: size.height * 0.38))
            let symbols = ["sparkles", "wineglass", "fork.knife", "music.note", "moon.stars", "camera"]
            let config = UIImage.SymbolConfiguration(pointSize: 150, weight: .semibold)
            if let glyph = UIImage(systemName: symbols[Int(hash % UInt64(symbols.count))], withConfiguration: config)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                glyph.draw(at: CGPoint(x: (size.width - glyph.size.width) / 2,
                                       y: (size.height - glyph.size.height) / 2 - 30))
            }
        }
        return image.jpegData(compressionQuality: 0.7) ?? Data()
    }

    // MARK: Schema

    /// Columns per table. A select, filter or write naming any other column fails the way
    /// PostgREST does (42703 / PGRST204), so a typo in the app shows up here too.
    static let schema: [String: [String]] = [
        "users": ["id", "username", "phone", "display_name", "bio", "avatar_url", "taste_tags",
                  "invite_code", "is_private", "created_at"],
        "public_profiles": ["id", "username", "display_name", "avatar_url"],
        "nights": ["id", "user_id", "title", "person", "date", "score", "created_at", "bucket", "rank_index",
                   "tagged_from_night_id", "visibility", "card_url"],
        "stops": ["id", "night_id", "name", "category", "subtype", "area", "highlight", "sort_order",
                  "time_minutes", "left_minutes", "latitude", "longitude", "bucket", "category_rank", "created_at"],
        "night_photos": ["id", "night_id", "user_id", "url", "stop_id", "created_at"],
        "night_tags": ["id", "night_id", "tagged_user_id", "tagged_by", "stop_id", "created_at"],
        "follows": ["follower_id", "following_id", "created_at"],
        "follow_requests": ["requester_id", "target_id", "created_at"],
        "night_likes": ["night_id", "user_id", "created_at"],
        "night_comments": ["id", "night_id", "user_id", "body", "created_at"],
        "want_to_do": ["id", "user_id", "place_name", "place_id", "lat", "lng", "note", "source_night_id",
                       "created_at", "done_at"],
        "blocks": ["blocker_id", "blocked_id", "created_at"],
        "reports": ["id", "reporter_id", "target_type", "target_night_id", "target_comment_id",
                    "target_user_id", "reason", "note", "created_at"],
        "device_tokens": ["token", "user_id", "environment", "created_at"],
        // 20261213225931_pending_night_tags.sql
        "pending_night_tags": ["id", "night_id", "inviter_id", "display_name", "phone_hash", "token",
                               "created_at", "claimed_by", "claimed_at", "expires_at"],
    ]

    /// Tables the app may insert only some columns of (column-level INSERT grants). Every other
    /// column comes from its default: `pending_night_tags`' token, inviter, expiry and claim.
    static let insertableColumns: [String: Set<String>] = [
        "pending_night_tags": ["night_id", "display_name", "phone_hash"],
    ]

    static let pendingPerNightCap = 50

    /// `app_errors` takes any column: the reporter's row shape isn't the subject of these tests.
    private static let schemaless: Set<String> = ["app_errors"]

    private static let uniqueKeys: [String: [[String]]] = [
        "users": [["id"], ["username"]],
        "nights": [["id"]], "stops": [["id"]], "night_photos": [["id"]], "night_tags": [["id"]],
        "night_comments": [["id"]], "want_to_do": [["id"]], "reports": [["id"]],
        "follows": [["follower_id", "following_id"]],
        "follow_requests": [["requester_id", "target_id"]],
        "night_likes": [["night_id", "user_id"]],
        "blocks": [["blocker_id", "blocked_id"]],
        "device_tokens": [["token"]],
        "pending_night_tags": [["id"], ["token"]],
    ]

    /// Tables whose rows must name an existing night.
    private static let nightChildren: Set<String> = ["stops", "night_photos", "night_tags", "night_likes",
                                                     "night_comments", "pending_night_tags"]

    private func columns(_ table: String) -> [String]? { Self.schema[table] }

    // MARK: REST

    private func rest(_ table: String, method: String, query: [(String, String)], headers: [String: String],
                      body: Data, me: String?) -> FakeReply {
        guard Self.schema[table] != nil || Self.schemaless.contains(table) else {
            return .error(404, "PGRST205", "Could not find the table 'public.\(table)' in the schema cache")
        }
        let prefer = headers.first { $0.key.lowercased() == "prefer" }?.value ?? ""
        let returnRows = prefer.contains("return=representation")
        let parsed: FakeQuery
        do {
            parsed = try FakeQuery(table: table, items: query, columns: columns(table))
        } catch let e as FakeQueryError {
            return e.reply
        } catch {
            return .error(400, "PGRST100", "\(error)")
        }
        switch method {
        case "GET", "HEAD":
            if table == "app_errors" { return .json(200, [Any]()) }
            do {
                let rows = try select(table, parsed, me: me)
                return .json(200, rows)
            } catch let e as FakeQueryError {
                return e.reply
            } catch {
                return .error(400, "PGRST100", "\(error)")
            }
        case "POST":
            return insert(table, parsed, body: body, prefer: prefer, returnRows: returnRows, me: me)
        case "PATCH":
            return update(table, parsed, body: body, returnRows: returnRows, me: me)
        case "DELETE":
            return delete(table, parsed, returnRows: returnRows, me: me)
        default:
            return .error(405, "PGRST117", "Unsupported method \(method)")
        }
    }

    /// The rows of `table` the caller may read, before any filter.
    private func readable(_ table: String, me: String?) -> [FakeRow] {
        switch table {
        case "public_profiles":
            guard me != nil else { return [] }
            return (tables["users"] ?? []).filter { u in
                // Accounts that blocked you are left out (20261210220000).
                !blocked(by: str(u["id"]), of: me)
            }.map { (u: FakeRow) -> FakeRow in
                var row: FakeRow = [:]
                for c in Self.schema["public_profiles"] ?? [] { row[c] = u[c] ?? NSNull() }
                return row
            }
        default:
            return (tables[table] ?? []).filter { canRead(table, $0, me: me) }
        }
    }

    private func select(_ table: String, _ q: FakeQuery, me: String?) throws -> [Any] {
        var rows = readable(table, me: me).filter { q.matches($0) }
        rows = FakeQuery.sorted(rows, by: q.order)
        if q.offset > 0 { rows = Array(rows.dropFirst(q.offset)) }
        if let limit = q.limit { rows = Array(rows.prefix(limit)) }
        return try rows.map { try project($0, table: table, items: q.select, query: q, me: me) }
    }

    /// One row as the select asks for it, embeds included.
    private func project(_ row: FakeRow, table: String, items: [FakeSelectItem], query: FakeQuery,
                         me: String?) throws -> FakeRow {
        var out: FakeRow = [:]
        let cols = columns(table)
        for item in items {
            switch item {
            case .all:
                for c in cols ?? Array(row.keys) { out[c] = row[c] ?? NSNull() }
            case .column(let name, let alias):
                if let cols, !cols.contains(name) {
                    throw FakeQueryError.missingColumn(table: table, column: name)
                }
                out[alias ?? name] = row[name] ?? NSNull()
            case .embed(let alias, let target, let hint, let children):
                guard Self.schema[target] != nil else {
                    throw FakeQueryError.noRelationship(table, target)
                }
                let key = alias ?? target
                switch relation(from: table, to: target, hint: hint) {
                case .toOne(let column):
                    let id = str(row[column])
                    if let id, let hit = readable(target, me: me).first(where: { sameId(str($0["id"]), id) }) {
                        out[key] = try project(hit, table: target, items: children, query: query, me: me)
                    } else {
                        out[key] = NSNull()
                    }
                case .toMany(let column):
                    let id = str(row["id"])
                    var kids = readable(target, me: me).filter { sameId(str($0[column]), id) }
                    if let order = query.embedOrders[key] { kids = FakeQuery.sorted(kids, by: order) }
                    out[key] = try kids.map { try project($0, table: target, items: children, query: query, me: me) }
                case .none:
                    throw FakeQueryError.noRelationship(table, target)
                }
            }
        }
        return out
    }

    private enum Relation { case toOne(String), toMany(String), none }

    /// How `target` embeds in `table`: a hint (`users!night_tags_tagged_user_id_fkey`) names the
    /// column; otherwise `<target>_id` on this table (to-one) or `<table>_id` on the target (to-many).
    private func relation(from table: String, to target: String, hint: String?) -> Relation {
        let here = columns(table) ?? []
        let there = columns(target) ?? []
        if let hint, hint.hasPrefix("\(table)_"), hint.hasSuffix("_fkey") {
            let column = String(hint.dropFirst(table.count + 1).dropLast("_fkey".count))
            if here.contains(column) { return .toOne(column) }
        }
        let targetFK = "\(Self.singular(target))_id"
        if here.contains(targetFK) { return .toOne(targetFK) }
        let tableFK = "\(Self.singular(table))_id"
        if there.contains(tableFK) { return .toMany(tableFK) }
        return .none
    }

    private static func singular(_ table: String) -> String {
        table.hasSuffix("s") ? String(table.dropLast()) : table
    }

    // MARK: Writes

    private func insert(_ table: String, _ q: FakeQuery, body: Data, prefer: String, returnRows: Bool,
                        me: String?) -> FakeReply {
        let parsedBody = try? JSONSerialization.jsonObject(with: body)
        let incoming: [FakeRow]
        if let one = parsedBody as? FakeRow { incoming = [one] }
        else if let many = parsedBody as? [FakeRow] { incoming = many }
        else { return .error(400, "PGRST102", "Empty or invalid json") }
        guard me != nil || table == "app_errors" else {
            return .error(401, "42501", "permission denied for table \(table)")
        }
        let ignoreDuplicates = prefer.contains("resolution=ignore-duplicates")
        let mergeDuplicates = prefer.contains("resolution=merge-duplicates")
        var inserted: [FakeRow] = []
        var pending = tables[table] ?? []
        for raw in incoming {
            var row = raw
            if let cols = columns(table) {
                for key in row.keys where !cols.contains(key) {
                    return .error(400, "PGRST204", "Could not find the '\(key)' column of '\(table)' in the schema cache")
                }
                // Column grants: some tables take only some columns from the app.
                if let allowed = Self.insertableColumns[table], row.keys.contains(where: { !allowed.contains($0) }) {
                    return .error(403, "42501", "permission denied for table \(table)")
                }
                if cols.contains("id"), row["id"] == nil || row["id"] is NSNull { row["id"] = Self.newId() }
                if cols.contains("created_at"), row["created_at"] == nil { row["created_at"] = Self.now() }
                for c in cols where row[c] == nil { row[c] = defaultValue(table, c, me: me) }
            } else if row["created_at"] == nil {
                row["created_at"] = Self.now()
            }
            if table == "app_errors" {
                FakeServer.appendOutput(Self.jsonLine(row), to: "app-errors.jsonl")
            }
            if let refusal = insertRefusal(table, row, me: me) { return refusal }
            if let problem = checkViolation(table, row, pending: pending) { return problem }
            if Self.nightChildren.contains(table) {
                let nightId = str(row["night_id"])
                guard (tables["nights"] ?? []).contains(where: { sameId(str($0["id"]), nightId) }) else {
                    return .error(409, "23503", "insert or update on table \"\(table)\" violates foreign key constraint \"\(table)_night_id_fkey\"")
                }
            }
            if let clash = pending.firstIndex(where: { conflicts(table, $0, row) }) {
                if ignoreDuplicates { continue }
                if mergeDuplicates {
                    for (k, v) in row { pending[clash][k] = v }
                    inserted.append(pending[clash])
                    continue
                }
                return .error(409, "23505", "duplicate key value violates unique constraint \"\(table)_pkey\"")
            }
            pending.append(row)
            inserted.append(row)
        }
        tables[table] = pending
        guard returnRows else { return .empty(201) }
        do {
            return .json(201, try inserted.map { try project($0, table: table, items: q.select, query: q, me: me) })
        } catch let e as FakeQueryError {
            return e.reply
        } catch {
            return .error(400, "PGRST100", "\(error)")
        }
    }

    private func update(_ table: String, _ q: FakeQuery, body: Data, returnRows: Bool, me: String?) -> FakeReply {
        guard let patch = (try? JSONSerialization.jsonObject(with: body)) as? FakeRow else {
            return .error(400, "PGRST102", "Empty or invalid json")
        }
        if let cols = columns(table) {
            for key in patch.keys where !cols.contains(key) {
                return .error(400, "PGRST204", "Could not find the '\(key)' column of '\(table)' in the schema cache")
            }
        }
        guard table != "public_profiles" else { return .error(405, "PGRST116", "Read only") }
        // No UPDATE grant: only claim_pending_night_tag changes a row.
        if table == "pending_night_tags" { return .error(403, "42501", "permission denied for table \(table)") }
        var all = tables[table] ?? []
        var changed: [FakeRow] = []
        for i in all.indices where canRead(table, all[i], me: me) && canWrite(table, all[i], me: me)
            && q.matches(all[i]) {
            for (k, v) in patch { all[i][k] = v }
            changed.append(all[i])
        }
        tables[table] = all
        guard returnRows else { return .empty(204) }
        do {
            return .json(200, try changed.map { try project($0, table: table, items: q.select, query: q, me: me) })
        } catch let e as FakeQueryError {
            return e.reply
        } catch {
            return .error(400, "PGRST100", "\(error)")
        }
    }

    private func delete(_ table: String, _ q: FakeQuery, returnRows: Bool, me: String?) -> FakeReply {
        guard table != "public_profiles" else { return .error(405, "PGRST116", "Read only") }
        let all = tables[table] ?? []
        var keep: [FakeRow] = []
        var gone: [FakeRow] = []
        for row in all {
            let ownTokenRow = table == "device_tokens"   // deleted by token with the old session
            if (canWrite(table, row, me: me) || ownTokenRow) && q.matches(row) { gone.append(row) } else { keep.append(row) }
        }
        tables[table] = keep
        for row in gone { cascade(table, row) }
        guard returnRows else { return .empty(204) }
        do {
            return .json(200, try gone.map { try project($0, table: table, items: q.select, query: q, me: me) })
        } catch let e as FakeQueryError {
            return e.reply
        } catch {
            return .error(400, "PGRST100", "\(error)")
        }
    }

    /// ON DELETE CASCADE, as the migrations set it up.
    private func cascade(_ table: String, _ row: FakeRow) {
        let id = str(row["id"])
        switch table {
        case "nights":
            for child in Self.nightChildren {
                tables[child] = (tables[child] ?? []).filter { !sameId(str($0["night_id"]), id) }
            }
        case "stops":
            tables["night_photos"] = (tables["night_photos"] ?? []).filter { !sameId(str($0["stop_id"]), id) }
            tables["night_tags"] = (tables["night_tags"] ?? []).filter { !sameId(str($0["stop_id"]), id) }
        default:
            break
        }
    }

    private func defaultValue(_ table: String, _ column: String, me: String?) -> Any {
        switch (table, column) {
        case ("nights", "visibility"): return "public"
        case ("users", "is_private"): return false
        case ("stops", "highlight"): return false
        case ("reports", "reporter_id"), ("device_tokens", "user_id"), ("pending_night_tags", "inviter_id"):
            return me ?? NSNull()
        // encode(gen_random_bytes(16), 'hex'): 32 lowercase hex characters.
        case ("pending_night_tags", "token"): return Self.newClaimToken()
        case ("pending_night_tags", "expires_at"):
            return Self.isoTimestamp(Date().addingTimeInterval(30 * 24 * 60 * 60))
        default: return NSNull()
        }
    }

    private func conflicts(_ table: String, _ a: FakeRow, _ b: FakeRow) -> Bool {
        for key in Self.uniqueKeys[table] ?? [] {
            let left = key.map { (str(a[$0]) ?? "").lowercased() }
            let right = key.map { (str(b[$0]) ?? "").lowercased() }
            if !left.contains("") && left == right { return true }
        }
        return false
    }

    // MARK: Row level security

    private func owner(ofNight id: String?) -> String? {
        guard let id else { return nil }
        return (tables["nights"] ?? []).first { sameId(str($0["id"]), id) }.flatMap { str($0["user_id"]) }
    }

    private func night(_ id: String?) -> FakeRow? {
        guard let id else { return nil }
        return (tables["nights"] ?? []).first { sameId(str($0["id"]), id) }
    }

    private func follows(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        return (tables["follows"] ?? []).contains {
            sameId(str($0["follower_id"]), a) && sameId(str($0["following_id"]), b)
        }
    }

    private func isPrivateAccount(_ id: String?) -> Bool {
        guard let id else { return false }
        return (tables["users"] ?? []).first { sameId(str($0["id"]), id) }.map { bool($0["is_private"]) } ?? false
    }

    /// True when `blocker` blocked `other`.
    private func blocked(by blocker: String?, of other: String?) -> Bool {
        guard let blocker, let other else { return false }
        return (tables["blocks"] ?? []).contains {
            sameId(str($0["blocker_id"]), blocker) && sameId(str($0["blocked_id"]), other)
        }
    }

    private func nightReadable(_ row: FakeRow, me: String?) -> Bool {
        guard let me else { return false }
        let ownerId = str(row["user_id"])
        if sameId(ownerId, me) { return true }
        if blocked(by: ownerId, of: me) || blocked(by: me, of: ownerId) { return false }
        if str(row["visibility"]) == "private" { return false }
        if isPrivateAccount(ownerId) { return follows(me, ownerId) }
        return true
    }

    /// `own_people(p_user)` (supabase/migrations/20261217151000_own_people.sql), step for step:
    /// null unless `p_user` is the signed-in caller. "lore": everyone else on your nights (every
    /// night you own, and the ones you're tagged on that you can read): their owner and their
    /// tags, never a tag across a block and nobody with a block with you; one count per night out
    /// (a night and its "Rank it too" copies). "not_on_lore": the names typed on nights you own
    /// (`personNames`) and your live invites' names, minus a tagged account's name or a claimed
    /// invite's on that night, one entry per name across nights. Both: most nights first, then the
    /// latest night, then id / name. Profile v2's People tab reads it (`fetchOwnPeople`); without
    /// it the simulator's People tab was always empty.
    private func ownPeople(_ user: String?, me: String?) -> FakeReply {
        guard let me, let user, sameId(user, me) else { return .json(200, NSNull()) }
        let nights = tables["nights"] ?? []
        let tags = tables["night_tags"] ?? []
        let users = tables["users"] ?? []
        let invites = tables["pending_night_tags"] ?? []
        func blockBetween(_ a: String?, _ b: String?) -> Bool { blocked(by: a, of: b) || blocked(by: b, of: a) }
        func tagCounts(_ t: FakeRow) -> Bool { !blockBetween(str(t["tagged_user_id"]), str(t["tagged_by"])) }
        func outKey(_ n: FakeRow) -> String { (str(n["tagged_from_night_id"]) ?? str(n["id"]) ?? "").lowercased() }
        // lore_private.safe_date: "yyyy-MM-dd" at the start, else no date.
        func day(_ n: FakeRow) -> String? {
            guard let d = str(n["date"]), d.count >= 10 else { return nil }
            let head = String(d.prefix(10))
            return head.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil ? head : nil
        }
        // Newest first: date, then created_at (nulls last), then id.
        func newer(_ a: FakeRow, _ b: FakeRow) -> Bool {
            let (da, db) = (day(a) ?? "", day(b) ?? "")
            if da != db { return da > db }
            let (ca, cb) = (str(a["created_at"]) ?? "", str(b["created_at"]) ?? "")
            if ca != cb { return ca > cb }
            return (str(a["id"]) ?? "") < (str(b["id"]) ?? "")
        }
        func maxDay(_ a: String?, _ b: String?) -> String? {
            guard let a else { return b }
            guard let b else { return a }
            return max(a, b)
        }

        // Your nights.
        let owned = nights.filter { sameId(str($0["user_id"]), me) }
        var mine = owned
        for t in tags where sameId(str(t["tagged_user_id"]), me) && tagCounts(t) {
            guard let n = night(str(t["night_id"])), !sameId(str(n["user_id"]), me), nightReadable(n, me: me),
                  !mine.contains(where: { sameId(str($0["id"]), str(n["id"])) }) else { continue }
            mine.append(n)
        }

        // lore: everyone else on them.
        struct Someone { var id: String; var keys = Set<String>(); var last: String?; var newest: FakeRow? }
        var people: [String: Someone] = [:]
        func note(_ person: String?, on n: FakeRow) {
            guard let person, !person.isEmpty, !sameId(person, me) else { return }
            var p = people[person.lowercased()] ?? Someone(id: person)
            p.keys.insert(outKey(n))
            p.last = maxDay(p.last, day(n))
            if nightReadable(n, me: me), p.newest.map({ newer(n, $0) }) ?? true { p.newest = n }
            people[person.lowercased()] = p
        }
        for n in mine {
            note(str(n["user_id"]), on: n)
            for t in tags where sameId(str(t["night_id"]), str(n["id"])) && tagCounts(t) {
                note(str(t["tagged_user_id"]), on: n)
            }
        }
        var lore: [(row: [String: Any], nights: Int, last: String, id: String)] = []
        for p in people.values where !blockBetween(me, p.id) {
            guard let u = users.first(where: { sameId(str($0["id"]), p.id) }) else { continue }
            let title = (p.newest.flatMap { str($0["title"]) } ?? "").trimmingCharacters(in: .whitespaces)
            var lastTitle: Any = NSNull()
            if !title.isEmpty { lastTitle = title }
            let row: [String: Any] = [
                "user_id": str(u["id"]) ?? p.id, "username": u["username"] ?? "",
                "display_name": u["display_name"] ?? NSNull(), "avatar_url": u["avatar_url"] ?? NSNull(),
                "nights_together": p.keys.count, "last_night_at": p.last.map { $0 as Any } ?? NSNull(),
                "is_private": bool(u["is_private"]), "i_follow": follows(me, p.id),
                "last_night_title": lastTitle,
            ]
            lore.append((row, p.keys.count, p.last ?? "", p.id.lowercased()))
        }
        lore.sort { a, b in
            if a.nights != b.nights { return a.nights > b.nights }
            if a.last != b.last { return a.last > b.last }
            return a.id < b.id
        }

        // not_on_lore: names on nights you own.
        let now = Date()
        func expired(_ p: FakeRow) -> Bool {
            guard let raw = str(p["expires_at"]) else { return false }
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = f.date(from: raw) { return d <= now }
            f.formatOptions = [.withInternetDateTime]
            return f.date(from: raw).map { $0 <= now } ?? false
        }
        func live(_ p: FakeRow) -> Bool {
            sameId(str(p["inviter_id"]), me) && str(p["claimed_by"]) == nil && !expired(p)
        }
        func spaced(_ s: String) -> String {
            s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        // lore_private.is_person_name (LoreCore isPersonName): a letter, at most 40 characters,
        // and not "2 more".
        func readsAsPerson(_ name: String) -> Bool {
            name.rangeOfCharacter(from: .letters) != nil && name.count <= 40
                && name.lowercased().range(of: #"^[+-]?[0-9]+ more$"#, options: .regularExpression) == nil
        }
        struct Named { var name: String; var spelledOn: FakeRow; var keys = Set<String>(); var last: String? }
        var named: [String: Named] = [:]
        for n in owned {
            let id = str(n["id"])
            var taken = Set<String>()
            for t in tags where sameId(str(t["night_id"]), id) {
                guard let u = users.first(where: { sameId(str($0["id"]), str(t["tagged_user_id"])) }) else { continue }
                let shown = (str(u["display_name"]) ?? "").trimmingCharacters(in: .whitespaces)
                taken.insert(whoKey(shown.isEmpty ? (str(u["username"]) ?? "") : shown))
            }
            for p in invites where sameId(str(p["night_id"]), id) && str(p["claimed_by"]) != nil {
                taken.insert(whoKey(str(p["display_name"]) ?? ""))
            }
            // Typed names first, then live invites; each name once on the night.
            var onNight: [(key: String, name: String)] = []
            let typed = personNames(str(n["person"]) ?? "").filter(readsAsPerson)
            let invited = invites.filter { sameId(str($0["night_id"]), id) && live($0) }
                .map { spaced(str($0["display_name"]) ?? "") }
            for name in typed + invited {
                let key = whoKey(name)
                guard !key.isEmpty, !taken.contains(key), !onNight.contains(where: { $0.key == key }) else { continue }
                onNight.append((key, name))
            }
            for (key, name) in onNight {
                var e = named[key] ?? Named(name: name, spelledOn: n)
                e.keys.insert(outKey(n))
                e.last = maxDay(e.last, day(n))
                // Spelled as on its most recent night.
                if newer(n, e.spelledOn) { e.name = name; e.spelledOn = n }
                named[key] = e
            }
        }
        var notOnLore: [(row: [String: Any], nights: Int, last: String, key: String)] = []
        for (key, e) in named {
            let invite = invites.filter { p in
                live(p) && whoKey(str(p["display_name"]) ?? "") == key
                    && owned.contains(where: { n in sameId(str(n["id"]), str(p["night_id"])) })
            }
                .max { a, b in
                    let (ca, cb) = (str(a["created_at"]) ?? "", str(b["created_at"]) ?? "")
                    return ca != cb ? ca < cb : (str(a["id"]) ?? "") > (str(b["id"]) ?? "")
                }
            let row: [String: Any] = [
                "name": e.name, "nights_together": e.keys.count, "last_night_at": e.last.map { $0 as Any } ?? NSNull(),
                "can_resend": invite != nil,
                "invite_token": invite.flatMap { str($0["token"]) }.map { $0 as Any } ?? NSNull(),
                "invite_night_id": invite.flatMap { str($0["night_id"]) }.map { $0 as Any } ?? NSNull(),
            ]
            notOnLore.append((row, e.keys.count, e.last ?? "", key))
        }
        notOnLore.sort { a, b in
            if a.nights != b.nights { return a.nights > b.nights }
            if a.last != b.last { return a.last > b.last }
            return a.key < b.key
        }
        let result: [String: Any] = [
            "user_id": user,
            "lore": Array(lore.prefix(200).map { $0.row }),
            "not_on_lore": Array(notOnLore.prefix(200).map { $0.row }),
        ]
        return .json(200, result)
    }

    private func canRead(_ table: String, _ row: FakeRow, me: String?) -> Bool {
        guard let me else { return false }
        switch table {
        case "users": return sameId(str(row["id"]), me)
        case "nights": return nightReadable(row, me: me)
        case "stops", "night_photos", "night_tags", "night_likes", "night_comments":
            guard let parent = night(str(row["night_id"])) else { return false }
            return nightReadable(parent, me: me)
        case "follows": return true
        case "follow_requests":
            return sameId(str(row["requester_id"]), me) || sameId(str(row["target_id"]), me)
        case "want_to_do", "device_tokens": return sameId(str(row["user_id"]), me)
        case "blocks": return sameId(str(row["blocker_id"]), me)
        case "reports": return sameId(str(row["reporter_id"]), me)
        // Only the inviter reads their rows; the claimer never does (the RPC reads for them).
        case "pending_night_tags": return sameId(str(row["inviter_id"]), me)
        default: return false
        }
    }

    private func canWrite(_ table: String, _ row: FakeRow, me: String?) -> Bool {
        guard let me else { return false }
        switch table {
        case "users": return sameId(str(row["id"]), me)
        case "nights": return sameId(str(row["user_id"]), me)
        case "stops": return sameId(owner(ofNight: str(row["night_id"])), me)
        case "night_photos": return sameId(str(row["user_id"]), me)
        case "night_tags":
            return sameId(str(row["tagged_by"]), me) || sameId(str(row["tagged_user_id"]), me)
                || sameId(owner(ofNight: str(row["night_id"])), me)
        case "night_likes": return sameId(str(row["user_id"]), me)
        case "night_comments":
            return sameId(str(row["user_id"]), me) || sameId(owner(ofNight: str(row["night_id"])), me)
        case "follows": return sameId(str(row["follower_id"]), me) || sameId(str(row["following_id"]), me)
        case "follow_requests":
            return sameId(str(row["requester_id"]), me) || sameId(str(row["target_id"]), me)
        case "want_to_do", "device_tokens": return sameId(str(row["user_id"]), me)
        case "blocks": return sameId(str(row["blocker_id"]), me)
        case "pending_night_tags": return sameId(str(row["inviter_id"]), me)
        default: return false
        }
    }

    /// Nil when the insert is allowed; otherwise the 42501 reply.
    private func insertRefusal(_ table: String, _ row: FakeRow, me: String?) -> FakeReply? {
        let refused = FakeReply.error(403, "42501", "new row violates row-level security policy for table \"\(table)\"")
        guard let me else { return table == "app_errors" ? nil : refused }
        switch table {
        case "users": return sameId(str(row["id"]), me) ? nil : refused
        case "nights": return sameId(str(row["user_id"]), me) ? nil : refused
        case "stops": return sameId(owner(ofNight: str(row["night_id"])), me) ? nil : refused
        case "night_photos":
            return sameId(str(row["user_id"]), me) && sameId(owner(ofNight: str(row["night_id"])), me) ? nil : refused
        case "night_tags":
            guard sameId(str(row["tagged_by"]), me), sameId(owner(ofNight: str(row["night_id"])), me) else { return refused }
            // No tag across a block, in either direction.
            let tagged = str(row["tagged_user_id"])
            return blocked(by: me, of: tagged) || blocked(by: tagged, of: me) ? refused : nil
        case "night_likes", "night_comments":
            guard sameId(str(row["user_id"]), me), let parent = night(str(row["night_id"])),
                  nightReadable(parent, me: me) else { return refused }
            return nil
        case "follows":
            guard sameId(str(row["follower_id"]), me) else { return refused }
            let target = str(row["following_id"])
            return blocked(by: me, of: target) || blocked(by: target, of: me) ? refused : nil
        case "follow_requests": return sameId(str(row["requester_id"]), me) ? nil : refused
        case "want_to_do", "device_tokens": return sameId(str(row["user_id"]), me) ? nil : refused
        case "blocks": return sameId(str(row["blocker_id"]), me) ? nil : refused
        case "reports": return sameId(str(row["reporter_id"]), me) ? nil : refused
        // inviter_id = auth.uid() and night_tags_caller_owns_night(night_id, null).
        case "pending_night_tags":
            return sameId(str(row["inviter_id"]), me) && sameId(owner(ofNight: str(row["night_id"])), me) ? nil : refused
        default: return nil
        }
    }

    /// Check constraints and triggers that refuse a row, as Postgres does. Nil when it's fine.
    private func checkViolation(_ table: String, _ row: FakeRow, pending: [FakeRow]) -> FakeReply? {
        guard table == "pending_night_tags" else { return nil }
        let name = (str(row["display_name"]) ?? "").trimmingCharacters(in: .whitespaces)
        if name.isEmpty || name.count > 80 {
            return .error(400, "23514", "new row for relation \"pending_night_tags\" violates check constraint \"pending_night_tags_display_name_length\"")
        }
        if let hash = str(row["phone_hash"]), !Self.isLowerHex(hash, length: 64) {
            return .error(400, "23514", "new row for relation \"pending_night_tags\" violates check constraint \"pending_night_tags_phone_hash_format\"")
        }
        // lore_private.pending_night_tags_cap: at most 50 per night.
        let night = str(row["night_id"])
        if pending.filter({ sameId(str($0["night_id"]), night) }).count >= Self.pendingPerNightCap {
            return .error(400, "54000", "This night already has 50 people waiting to join.")
        }
        return nil
    }

    // MARK: RPCs

    private func rpc(_ name: String, _ args: [String: Any], me: String?) -> FakeReply {
        switch name {
        case "code_is_valid":
            return .json(200, inviter(forCode: str(args["code"])) != nil)
        case "username_is_available":
            let wanted = (str(args["name"]) ?? "").lowercased()
            let taken = (tables["users"] ?? []).contains { (str($0["username"]) ?? "").lowercased() == wanted }
            return .json(200, !taken && !wanted.isEmpty)
        case "redeem_invite":
            guard let me else { return .error(401, "42501", "Not signed in") }
            guard let inviterId = inviter(forCode: str(args["code"])) else { return .json(200, false) }
            // 20261228200000_invite_private_accounts.sql: a private account is asked; a block, neither.
            if inviterId == me || follows(me, inviterId) || blocked(by: me, of: inviterId) || blocked(by: inviterId, of: me) {
                return .json(200, true)
            }
            if isPrivateAccount(inviterId) {
                if !(tables["follow_requests"] ?? []).contains(where: {
                    sameId(str($0["requester_id"]), me) && sameId(str($0["target_id"]), inviterId)
                }) {
                    tables["follow_requests", default: []].append(["requester_id": me, "target_id": inviterId,
                                                                   "created_at": Self.now()])
                }
            } else {
                tables["follows", default: []].append(["follower_id": me, "following_id": inviterId,
                                                       "created_at": Self.now()])
            }
            return .json(200, true)
        case "request_follow":
            guard let me, let target = str(args["p_target"]) else { return .error(401, "42501", "Not signed in") }
            if blocked(by: me, of: target) || blocked(by: target, of: me) {
                return .error(403, "42501", "new row violates row-level security policy")
            }
            if follows(me, target) { return .json(200, "following") }
            if isPrivateAccount(target) {
                if !(tables["follow_requests"] ?? []).contains(where: {
                    sameId(str($0["requester_id"]), me) && sameId(str($0["target_id"]), target)
                }) {
                    tables["follow_requests", default: []].append(["requester_id": me, "target_id": target,
                                                                   "created_at": Self.now()])
                }
                return .json(200, "requested")
            }
            tables["follows", default: []].append(["follower_id": me, "following_id": target,
                                                   "created_at": Self.now()])
            return .json(200, "following")
        case "accept_follow_request":
            guard let me, let requester = str(args["p_requester"]) else { return .error(401, "42501", "Not signed in") }
            let before = (tables["follow_requests"] ?? []).count
            tables["follow_requests"] = (tables["follow_requests"] ?? []).filter {
                !(sameId(str($0["requester_id"]), requester) && sameId(str($0["target_id"]), me))
            }
            guard (tables["follow_requests"] ?? []).count < before else { return .json(200, false) }
            if !follows(requester, me) {
                tables["follows", default: []].append(["follower_id": requester, "following_id": me,
                                                       "created_at": Self.now()])
            }
            return .json(200, true)
        case "my_followers":
            guard let me else { return .json(200, [Any]()) }
            let mine = (tables["follows"] ?? []).filter { row in
                let who = str(row["follower_id"])
                return sameId(str(row["following_id"]), me) && !blocked(by: who, of: me) && !blocked(by: me, of: who)
            }
            let newest = mine.sorted { (str($0["created_at"]) ?? "") > (str($1["created_at"]) ?? "") }
            let rows: [[String: Any]] = newest.compactMap { (row: FakeRow) -> [String: Any]? in
                let who = str(row["follower_id"])
                guard let user = (tables["users"] ?? []).first(where: { sameId(str($0["id"]), who) }) else { return nil }
                return ["id": who ?? "", "username": user["username"] ?? "",
                        "display_name": user["display_name"] ?? NSNull(), "avatar_url": user["avatar_url"] ?? NSNull(),
                        "followed_at": row["created_at"] ?? NSNull(), "i_follow_back": follows(me, who)]
            }
            return .json(200, rows)
        case "remove_follower":
            guard let me, let who = str(args["p_follower"]) else { return .error(401, "42501", "Not signed in.") }
            let had = follows(who, me)
            tables["follows"] = (tables["follows"] ?? []).filter {
                !(sameId(str($0["follower_id"]), who) && sameId(str($0["following_id"]), me))
            }
            tables["follow_requests"] = (tables["follow_requests"] ?? []).filter {
                !(sameId(str($0["requester_id"]), who) && sameId(str($0["target_id"]), me))
            }
            return .json(200, had)
        case "my_username", "change_username":
            guard let me, let i = (tables["users"] ?? []).firstIndex(where: { sameId(str($0["id"]), me) }) else {
                return .error(401, "42501", "Not signed in.")
            }
            let current = str(tables["users"]?[i]["username"]) ?? ""
            guard name == "change_username" else {
                return .json(200, ["username": current, "changes_left": 2, "next_change_at": NSNull()] as [String: Any])
            }
            let wanted = (str(args["p_username"]) ?? "").lowercased()
            if wanted == current { return .json(200, "saved") }
            if FirstRunHandle.slug(wanted) != wanted || wanted.count < FirstRunHandle.minLength { return .json(200, "invalid") }
            if (tables["users"] ?? []).contains(where: { str($0["username"])?.lowercased() == wanted }) { return .json(200, "taken") }
            tables["users"]?[i]["username"] = wanted
            return .json(200, "saved")
        case "profile_for_old_username":
            return .json(200, [Any]())
        case "my_phone", "set_my_phone":
            guard let me, let i = (tables["users"] ?? []).firstIndex(where: { sameId(str($0["id"]), me) }) else {
                return .error(401, "42501", "Not signed in.")
            }
            guard name == "set_my_phone" else { return .json(200, tables["users"]?[i]["phone"] ?? NSNull()) }
            let number = str(args["p_phone"]).flatMap(PhoneNumber.e164)
            let taken = number != nil && (tables["users"] ?? []).contains {
                !sameId(str($0["id"]), me) && str($0["phone"]).flatMap(PhoneNumber.e164) == number
            }
            if taken { return .json(200, "taken") }
            tables["users"]?[i]["phone"] = number.map { $0 as Any } ?? NSNull()
            return .json(200, "saved")
        case "ambassador_status":
            guard let me, let id = str(args["p_user"]), !blocked(by: id, of: me) else { return .json(200, [Any]()) }
            let row = (tables["ambassadors"] ?? []).first { sameId(str($0["user_id"]), id) }
            let due: Any = sameId(id, me) ? (row != nil && !bool(row?["welcomed"])) : NSNull()
            return .json(200, [["ambassador": row != nil, "welcome_due": due] as [String: Any]])
        case "ambassador_welcomed":
            if let i = (tables["ambassadors"] ?? []).firstIndex(where: { sameId(str($0["user_id"]), me) }) {
                tables["ambassadors"]?[i]["welcomed"] = true
            }
            return .json(204, NSNull())
        case "set_account_private":
            guard let me else { return .error(401, "42501", "Not signed in") }
            let on = bool(args["p_private"])
            if let i = (tables["users"] ?? []).firstIndex(where: { sameId(str($0["id"]), me) }) {
                tables["users"]?[i]["is_private"] = on
            }
            if !on {
                // Going public accepts everyone who was waiting.
                let waiting = (tables["follow_requests"] ?? []).filter { sameId(str($0["target_id"]), me) }
                for r in waiting where !follows(str(r["requester_id"]), me) {
                    tables["follows", default: []].append(["follower_id": str(r["requester_id"]) ?? "",
                                                           "following_id": me, "created_at": Self.now()])
                }
                tables["follow_requests"] = (tables["follow_requests"] ?? []).filter { !sameId(str($0["target_id"]), me) }
            }
            return .json(200, on)
        case "friend_profile":
            guard let me, let id = str(args["p_user_id"]),
                  let user = (tables["users"] ?? []).first(where: { sameId(str($0["id"]), id) }),
                  !blocked(by: id, of: me) else { return .json(200, [Any]()) }
            let requests = tables["follow_requests"] ?? []
            let row: [String: Any] = [
                "id": str(user["id"]) ?? id, "username": user["username"] ?? "",
                "display_name": user["display_name"] ?? NSNull(), "avatar_url": user["avatar_url"] ?? NSNull(),
                "bio": user["bio"] ?? NSNull(), "taste_tags": user["taste_tags"] ?? [String](),
                "is_private": bool(user["is_private"]), "i_follow": follows(me, id),
                "i_requested": requests.contains { sameId(str($0["requester_id"]), me) && sameId(str($0["target_id"]), id) },
                "requested_me": requests.contains { sameId(str($0["requester_id"]), id) && sameId(str($0["target_id"]), me) },
            ]
            return .json(200, [row])
        case "night_social_summary":
            let ids = (args["p_night_ids"] as? [String]) ?? []
            let rows: [[String: Any]] = ids.compactMap { (id: String) -> [String: Any]? in
                guard let n = night(id), nightReadable(n, me: me) else { return nil }
                let likes = (tables["night_likes"] ?? []).filter { sameId(str($0["night_id"]), id) }
                let comments = (tables["night_comments"] ?? []).filter { sameId(str($0["night_id"]), id) }
                return ["night_id": id, "like_count": likes.count, "comment_count": comments.count,
                        "liked_by_me": likes.contains { sameId(str($0["user_id"]), me) }]
            }
            return .json(200, rows)
        case "own_people":
            return ownPeople(str(args["p_user"]), me: me)
        case "compare_night":
            guard let id = str(args["p_night_id"]), let source = night(id), nightReadable(source, me: me) else {
                return .json(200, [Any]())
            }
            return .json(200, compareRows(source))
        case "add_stop_with_rank":
            return addStopWithRank(args, me: me)
        case "match_contacts":
            guard me != nil else { return .json(200, [Any]()) }
            let phones = (args["phones"] as? [String]) ?? []
            var out: [[String: Any]] = []
            for user in tables["users"] ?? [] where !sameId(str(user["id"]), me) {
                guard let phone = str(user["phone"]) else { continue }
                let digits = Self.digits(phone)
                if let sent = phones.first(where: { Self.digits($0).hasSuffix(digits.suffix(10)) && digits.count >= 7 }) {
                    let match: [String: Any] = ["id": user["id"] ?? "", "username": user["username"] ?? "",
                                "display_name": user["display_name"] ?? NSNull(),
                                "avatar_url": user["avatar_url"] ?? NSNull(), "matched_phone": sent]
                    out.append(match)
                }
            }
            return .json(200, out)
        case "match_contact_hashes":
            // As 20261220050000: each user's number normalised to E.164 and hashed, compared with
            // the hashes sent. Nothing sent is kept.
            guard me != nil else { return .json(200, [Any]()) }
            let wanted = Set(((args["hashes"] as? [String]) ?? []).prefix(300).map { $0.lowercased() })
            var out: [[String: Any]] = []
            for user in tables["users"] ?? [] where !sameId(str(user["id"]), me) {
                guard let phone = str(user["phone"]), let e164 = PhoneNumber.e164(phone) else { continue }
                let hash = PhoneHash.sha256Hex(e164)
                guard wanted.contains(hash) else { continue }
                out.append(["id": user["id"] ?? "", "username": user["username"] ?? "",
                            "display_name": user["display_name"] ?? NSNull(),
                            "avatar_url": user["avatar_url"] ?? NSNull(), "matched_hash": hash])
            }
            return .json(200, out)
        case "register_device_token":
            guard let me, let token = str(args["p_token"]) else { return .empty(204) }
            tables["device_tokens"] = (tables["device_tokens"] ?? []).filter { str($0["token"]) != token }
            tables["device_tokens", default: []].append(["token": token, "user_id": me,
                                                         "environment": args["p_environment"] ?? NSNull(),
                                                         "created_at": Self.now()])
            return .empty(204)
        case "refresh_my_badges":
            return .empty(204)
        case "my_badge_progress":
            guard let me else { return .json(200, [Any]()) }
            let nights = (tables["nights"] ?? []).filter { sameId(str($0["user_id"]), me) }.count
            let progress: [[String: Any]] = [["kind": "nights_logged", "value": nights,
                                              "tier": nights >= 10 ? 2 : (nights >= 1 ? 1 : 0),
                                              "next_threshold": nights >= 10 ? 25 : 10]]
            return .json(200, progress)
        case "list_my_account_files":
            guard let me else { return .json(200, [Any]()) }
            let mine: [[String: Any]] = objects.keys.compactMap { (key: String) -> [String: Any]? in
                let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
                guard parts.count == 2, parts[1].lowercased().hasPrefix(me.lowercased() + "/") else { return nil }
                return ["bucket_id": parts[0], "name": parts[1]]
            }
            return .json(200, mine)
        case "delete_my_account":
            guard let me else { return .error(401, "42501", "Not signed in") }
            if bool(args["p_dry_run"]) { return .json(200, true) }
            for table in Array(tables.keys) {
                tables[table] = (tables[table] ?? []).filter { row in
                    !["id", "user_id", "follower_id", "following_id", "requester_id", "target_id",
                      "blocker_id", "blocked_id", "tagged_user_id", "inviter_id"].contains { sameId(str(row[$0]), me) }
                }
            }
            // pending_night_tags.claimed_by: on delete set null (claimed_at stays).
            var invites = tables["pending_night_tags"] ?? []
            for i in invites.indices where sameId(str(invites[i]["claimed_by"]), me) {
                invites[i]["claimed_by"] = NSNull()
            }
            tables["pending_night_tags"] = invites
            authUsers.removeAll { $0.id == me }
            return .json(200, true)
        case "claim_pending_night_tag":
            return claimPendingNightTag(str(args["token"]), me: me)
        default:
            return .error(404, "PGRST202", "Could not find the function public.\(name) in the schema cache")
        }
    }

    /// `claim_pending_night_tag(token)` (20261213225931_pending_night_tags.sql), step for step:
    /// one row, `status` 'claimed' | 'expired' | 'own' | 'invalid'. A claim tags the caller on
    /// the whole night as the inviter would have (tagged_by = the inviter) and marks the row
    /// claimed. Claiming again returns 'claimed' and writes nothing. Someone else's claim, an
    /// unknown token and a block either way all read 'invalid'. The title only when the night is
    /// public and the caller may read it.
    private func claimPendingNightTag(_ raw: String?, me: String?) -> FakeReply {
        guard let me else { return .error(401, "42501", "Sign in to claim this night.") }
        func claimRow(_ status: String, night: String? = nil, title: Any? = nil) -> FakeReply {
            let row: [String: Any] = ["status": status, "night_id": night.map { $0 as Any } ?? NSNull(),
                                      "night_title": title ?? NSNull()]
            return .json(200, [row])
        }
        let token = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isLowerHex(token, length: 32),
              let i = (tables["pending_night_tags"] ?? []).firstIndex(where: { str($0["token"]) == token }),
              let row = tables["pending_night_tags"]?[i] else { return claimRow("invalid") }
        let inviterId = str(row["inviter_id"])
        let nightId = str(row["night_id"])
        if blocked(by: inviterId, of: me) || blocked(by: me, of: inviterId) { return claimRow("invalid") }
        func claimed() -> FakeReply {
            guard let n = night(nightId), str(n["visibility"]) == "public", nightReadable(n, me: me) else {
                return claimRow("claimed", night: nightId)
            }
            return claimRow("claimed", night: nightId, title: str(n["title"]))
        }
        if str(row["claimed_at"]) != nil {
            return sameId(str(row["claimed_by"]), me) ? claimed() : claimRow("invalid")
        }
        if sameId(inviterId, me) { return claimRow("own") }
        if let expires = str(row["expires_at"]).flatMap(Self.parseTimestamp), expires <= Date() {
            return claimRow("expired")
        }
        // on conflict on constraint night_tags_one_per_person do nothing
        let tagged = (tables["night_tags"] ?? []).contains {
            sameId(str($0["night_id"]), nightId) && sameId(str($0["tagged_user_id"]), me) && str($0["stop_id"]) == nil
        }
        if !tagged {
            tables["night_tags", default: []].append(["id": Self.newId(), "night_id": nightId ?? "",
                                                      "tagged_user_id": me, "tagged_by": inviterId ?? "",
                                                      "stop_id": NSNull(), "created_at": Self.now()])
        }
        tables["pending_night_tags"]?[i]["claimed_by"] = me
        tables["pending_night_tags"]?[i]["claimed_at"] = Self.now()
        return claimed()
    }

    private func inviter(forCode code: String?) -> String? {
        let wanted = (code ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        guard !wanted.isEmpty else { return nil }
        return (tables["users"] ?? []).first { (str($0["invite_code"]) ?? "").uppercased() == wanted }
            .flatMap { str($0["id"]) }
    }

    private func compareRows(_ source: FakeRow) -> [[String: Any]] {
        let sourceId = str(source["id"])
        func profile(_ id: String?) -> FakeRow? {
            (tables["users"] ?? []).first { sameId(str($0["id"]), id) }
        }
        var out: [[String: Any]] = []
        let ownerId = str(source["user_id"])
        if let p = profile(ownerId) {
            out.append(["user_id": ownerId ?? "", "username": p["username"] ?? "", "display_name": p["display_name"] ?? NSNull(),
                        "avatar_url": p["avatar_url"] ?? NSNull(), "night_id": sourceId ?? "",
                        "bucket": source["bucket"] ?? NSNull(), "rank_index": source["rank_index"] ?? NSNull(),
                        "is_owner": true, "status": "ranked"])
        }
        let tagged = (tables["night_tags"] ?? []).filter { sameId(str($0["night_id"]), sourceId) }
            .compactMap { str($0["tagged_user_id"]) }
        for userId in Array(Set(tagged.map { $0.lowercased() })).sorted() {
            guard let p = profile(userId) else { continue }
            let copy = (tables["nights"] ?? []).first {
                sameId(str($0["user_id"]), userId) && sameId(str($0["tagged_from_night_id"]), sourceId)
            }
            out.append(["user_id": userId, "username": p["username"] ?? "", "display_name": p["display_name"] ?? NSNull(),
                        "avatar_url": p["avatar_url"] ?? NSNull(), "night_id": copy?["id"] ?? NSNull(),
                        "bucket": copy?["bucket"] ?? NSNull(), "rank_index": copy?["rank_index"] ?? NSNull(),
                        "is_owner": false, "status": copy == nil ? "pending" : "ranked"])
        }
        return out
    }

    private func addStopWithRank(_ a: [String: Any], me: String?) -> FakeReply {
        guard let me else { return .error(401, "42501", "Not signed in") }
        guard let nightId = str(a["p_night_id"]), sameId(owner(ofNight: nightId), me) else {
            return .error(403, "42501", "That night isn't yours.")
        }
        let id = str(a["p_stop_id"]) ?? Self.newId()
        if (tables["stops"] ?? []).contains(where: { sameId(str($0["id"]), id) }) {
            return .error(409, "23505", "duplicate key value violates unique constraint \"stops_pkey\"")
        }
        let row: FakeRow = [
            "id": id, "night_id": nightId, "name": a["p_name"] ?? "", "category": a["p_category"] ?? "Other",
            "subtype": a["p_subtype"] ?? NSNull(), "area": a["p_area"] ?? NSNull(),
            "highlight": bool(a["p_highlight"]), "sort_order": a["p_sort_order"] ?? NSNull(),
            "time_minutes": a["p_time_minutes"] ?? NSNull(), "latitude": a["p_latitude"] ?? NSNull(),
            "longitude": a["p_longitude"] ?? NSNull(), "bucket": a["p_bucket"] ?? NSNull(),
            "category_rank": a["p_category_rank"] ?? NSNull(), "created_at": Self.now(),
        ]
        tables["stops", default: []].append(row)
        let saved: [[String: Any]] = [["id": id, "night_id": nightId, "bucket": row["bucket"] ?? NSNull(),
                                       "category_rank": row["category_rank"] ?? NSNull(),
                                       "sort_order": row["sort_order"] ?? NSNull()]]
        return .json(200, saved)
    }

    // MARK: Helpers

    static func newId() -> String { UUID().uuidString.lowercased() }

    /// 128 random bits as 32 lowercase hex characters, as the migration's token default.
    static func newClaimToken() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    static func isLowerHex(_ s: String, length: Int) -> Bool {
        s.count == length && s.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    static func now() -> String { isoTimestamp(Date()) }

    /// A timestamp as `isoTimestamp` writes it (with or without fractional seconds).
    static func parseTimestamp(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static func isoTimestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    static func digits(_ s: String) -> String { s.filter(\.isNumber) }

    static func jsonLine(_ row: FakeRow) -> String {
        guard JSONSerialization.isValidJSONObject(row),
              let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Value helpers

/// A column value as text: strings as they are, numbers without a trailing ".0", booleans as
/// true/false, null as nil.
func fakeText(_ v: Any?) -> String? {
    guard let v, !(v is NSNull) else { return nil }
    if let s = v as? String { return s }
    if let n = v as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
        let d = n.doubleValue
        if d.rounded() == d && abs(d) < 1e15 { return String(Int64(d)) }
        return String(d)
    }
    return "\(v)"
}

private func str(_ v: Any?) -> String? { fakeText(v) }

private func bool(_ v: Any?) -> Bool {
    if let b = v as? Bool { return b }
    if let n = v as? NSNumber { return n.boolValue }
    if let s = v as? String { return s == "true" }
    return false
}

/// Ids compare without case: the app lowercases some and not others.
private func sameId(_ a: String?, _ b: String?) -> Bool {
    guard let a, let b else { return false }
    return a.caseInsensitiveCompare(b) == .orderedSame
}

// MARK: - Query parsing

indirect enum FakeSelectItem {
    case all
    case column(String, alias: String?)
    case embed(alias: String?, table: String, hint: String?, children: [FakeSelectItem])
}

enum FakeQueryError: Error {
    case missingColumn(table: String, column: String)
    case noRelationship(String, String)
    case badFilter(String)

    var reply: FakeReply {
        switch self {
        case .missingColumn(let table, let column):
            return .error(400, "42703", "column \(table).\(column) does not exist")
        case .noRelationship(let a, let b):
            return .error(400, "PGRST200", "Could not find a relationship between '\(a)' and '\(b)' in the schema cache")
        case .badFilter(let text):
            return .error(400, "PGRST100", "failed to parse filter (\(text))")
        }
    }
}

struct FakeOrderTerm {
    let column: String
    let descending: Bool
    let nullsFirst: Bool
}

struct FakeFilter {
    let column: String
    let negate: Bool
    let op: String
    let value: String

    /// `eq.5`, `in.(a,b)`, `not.is.null`, `ilike.*bar*`.
    init?(column: String, raw: String) {
        var rest = Substring(raw)
        var negate = false
        if rest.hasPrefix("not.") {
            negate = true
            rest = rest.dropFirst(4)
        }
        guard let dot = rest.firstIndex(of: ".") else { return nil }
        self.column = column
        self.negate = negate
        op = String(rest[..<dot])
        value = String(rest[rest.index(after: dot)...])
    }

    func matches(_ row: FakeRow) -> Bool {
        let result = test(row[column])
        return negate ? !result : result
    }

    private func test(_ raw: Any?) -> Bool {
        let text = fakeText(raw)
        switch op {
        case "eq":
            guard let text else { return false }
            return Self.same(text, value)
        case "neq":
            guard let text else { return false }
            return !Self.same(text, value)
        case "gt", "gte", "lt", "lte":
            guard let text else { return false }
            let c = Self.compare(text, value)
            switch op {
            case "gt": return c == .orderedDescending
            case "gte": return c != .orderedAscending
            case "lt": return c == .orderedAscending
            default: return c != .orderedDescending
            }
        case "in":
            guard let text else { return false }
            return Self.list(value).contains { Self.same(text, $0) }
        case "is":
            switch value.lowercased() {
            case "null": return text == nil
            case "true": return text == "true"
            case "false": return text == "false"
            default: return false
            }
        case "like", "ilike":
            guard let text else { return false }
            return Self.like(text, pattern: value, caseInsensitive: op == "ilike")
        case "cs":
            let wanted = Self.list(value.replacingOccurrences(of: "{", with: "(").replacingOccurrences(of: "}", with: ")"))
            let have = (raw as? [Any])?.compactMap { fakeText($0) } ?? []
            return wanted.allSatisfy { w in have.contains { Self.same($0, w) } }
        default:
            return false
        }
    }

    static func same(_ a: String, _ b: String) -> Bool {
        if let x = Double(a), let y = Double(b) { return x == y }
        return a.caseInsensitiveCompare(b) == .orderedSame
    }

    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        if let x = Double(a), let y = Double(b) { return x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame) }
        return a.lowercased().compare(b.lowercased())
    }

    /// `(a,b,"c d")` as ["a", "b", "c d"].
    static func list(_ raw: String) -> [String] {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("(") { s.removeFirst() }
        if s.hasSuffix(")") { s.removeLast() }
        guard !s.isEmpty else { return [] }
        return splitTopLevel(s).map { item in
            var t = item.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("\""), t.hasSuffix("\""), t.count >= 2 { t = String(t.dropFirst().dropLast()) }
            return t
        }
    }

    /// PostgREST LIKE: `*` (or `%`) is any run, `_` one character, `\x` a literal x.
    static func like(_ text: String, pattern: String, caseInsensitive: Bool) -> Bool {
        var regex = "^"
        var escaped = false
        for ch in pattern {
            if escaped {
                regex += NSRegularExpression.escapedPattern(for: String(ch))
                escaped = false
                continue
            }
            switch ch {
            case "\\": escaped = true
            case "*", "%": regex += ".*"
            case "_": regex += "."
            default: regex += NSRegularExpression.escapedPattern(for: String(ch))
            }
        }
        regex += "$"
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive, .dotMatchesLineSeparators]
                                                                   : [.dotMatchesLineSeparators]
        guard let re = try? NSRegularExpression(pattern: regex, options: options) else { return false }
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

/// Splits on commas outside parentheses and quotes.
func splitTopLevel(_ s: String) -> [String] {
    var parts: [String] = []
    var depth = 0
    var quoted = false
    var current = ""
    for ch in s {
        if ch == "\"" { quoted.toggle() }
        if !quoted {
            if ch == "(" { depth += 1 }
            if ch == ")" { depth -= 1 }
            if ch == "," && depth == 0 {
                parts.append(current)
                current = ""
                continue
            }
        }
        current.append(ch)
    }
    if !current.isEmpty { parts.append(current) }
    return parts
}

/// A PostgREST query string, parsed: select, filters (`and` of all, plus one `or=(…)`), order,
/// limit, offset and embedded orders (`night_photos.order=created_at.asc`).
struct FakeQuery {
    var select: [FakeSelectItem] = [.all]
    var filters: [FakeFilter] = []
    var anyOf: [[FakeFilter]] = []
    var order: [FakeOrderTerm] = []
    var embedOrders: [String: [FakeOrderTerm]] = [:]
    var limit: Int?
    var offset = 0

    init(table: String, items: [(String, String)], columns: [String]?) throws {
        for (key, value) in items {
            switch key {
            case "select":
                select = Self.parseSelect(value)
            case "order":
                order = Self.parseOrder(value)
            case "limit":
                limit = Int(value)
            case "offset":
                offset = Int(value) ?? 0
            case "on_conflict", "columns":
                continue
            case "or":
                var group: [FakeFilter] = []
                for part in FakeFilter.list(value) {
                    guard let dot = part.firstIndex(of: ".") else { throw FakeQueryError.badFilter(part) }
                    let column = String(part[..<dot])
                    if let columns, !columns.contains(column) {
                        throw FakeQueryError.missingColumn(table: table, column: column)
                    }
                    guard let f = FakeFilter(column: column, raw: String(part[part.index(after: dot)...])) else {
                        throw FakeQueryError.badFilter(part)
                    }
                    group.append(f)
                }
                anyOf.append(group)
            default:
                if key.hasSuffix(".order") {
                    embedOrders[String(key.dropLast(".order".count))] = Self.parseOrder(value)
                    continue
                }
                if key.contains(".") { continue }   // other embedded options (limit) aren't used
                if let columns, !columns.contains(key) {
                    throw FakeQueryError.missingColumn(table: table, column: key)
                }
                guard let f = FakeFilter(column: key, raw: value) else { throw FakeQueryError.badFilter("\(key)=\(value)") }
                filters.append(f)
            }
        }
        if let columns {
            for term in order where !columns.contains(term.column) {
                throw FakeQueryError.missingColumn(table: table, column: term.column)
            }
        }
    }

    func matches(_ row: FakeRow) -> Bool {
        filters.allSatisfy { $0.matches(row) } && anyOf.allSatisfy { group in group.contains { $0.matches(row) } }
    }

    static func parseOrder(_ raw: String) -> [FakeOrderTerm] {
        raw.split(separator: ",").map { (part: Substring) -> FakeOrderTerm in
            let bits = part.split(separator: ".").map(String.init)
            let descending = bits.contains("desc")
            let nullsFirst = bits.contains("nullsfirst") || (descending && !bits.contains("nullslast"))
            return FakeOrderTerm(column: bits.first ?? "", descending: descending, nullsFirst: nullsFirst)
        }
    }

    static func sorted(_ rows: [FakeRow], by terms: [FakeOrderTerm]) -> [FakeRow] {
        guard !terms.isEmpty else { return rows }
        return rows.enumerated().sorted { (a: (offset: Int, element: FakeRow), b: (offset: Int, element: FakeRow)) -> Bool in
            for t in terms {
                let x = fakeText(a.element[t.column])
                let y = fakeText(b.element[t.column])
                if x == nil && y == nil { continue }
                guard let x else { return t.nullsFirst }
                guard let y else { return !t.nullsFirst }
                let c = FakeFilter.compare(x, y)
                if c == .orderedSame { continue }
                return t.descending ? c == .orderedDescending : c == .orderedAscending
            }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// `*,stops(*),tagged:users!night_tags_tagged_user_id_fkey(id,username)`.
    static func parseSelect(_ raw: String) -> [FakeSelectItem] {
        splitTopLevel(raw).compactMap { (piece: String) -> FakeSelectItem? in
            let part = piece.trimmingCharacters(in: .whitespaces)
            if part.isEmpty { return nil }
            if part == "*" { return .all }
            if let open = part.firstIndex(of: "("), part.hasSuffix(")") {
                var head = String(part[..<open])
                let inner = String(part[part.index(after: open)..<part.index(before: part.endIndex)])
                var alias: String? = nil
                if let colon = head.firstIndex(of: ":") {
                    alias = String(head[..<colon])
                    head = String(head[head.index(after: colon)...])
                }
                var hint: String? = nil
                if let bang = head.firstIndex(of: "!") {
                    hint = String(head[head.index(after: bang)...])
                    head = String(head[..<bang])
                }
                return .embed(alias: alias, table: head, hint: hint, children: parseSelect(inner))
            }
            var name = part
            var alias: String? = nil
            if let colon = name.firstIndex(of: ":"), !name.contains("::") {
                alias = String(name[..<colon])
                name = String(name[name.index(after: colon)...])
            }
            if let cast = name.range(of: "::") { name = String(name[..<cast.lowerBound]) }
            return .column(name, alias: alias)
        }
    }
}

// MARK: - A busy phone

/// Fake mode only, with `-LoreFakeBusyTouch <seconds>`: holds up the main thread just as each touch
/// lands, so the finger is off again before the app gets on with it. iOS's switch lost those taps
/// (`SwitchTakesQuickTaps`). It only watches: it never takes a touch from the app.
final class FakeBusyTouch: UIGestureRecognizer {
    static let argumentKey = "LoreFakeBusyTouch"
    private let seconds: TimeInterval

    init(seconds: TimeInterval) {
        self.seconds = seconds
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    /// On every window as it comes up.
    static func start(seconds: TimeInterval) {
        NotificationCenter.default.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil,
                                               queue: .main) { note in
            guard let window = note.object as? UIWindow else { return }
            MainActor.assumeIsolated {
                guard !(window.gestureRecognizers ?? []).contains(where: { $0 is FakeBusyTouch }) else { return }
                window.addGestureRecognizer(FakeBusyTouch(seconds: seconds))
            }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        Thread.sleep(forTimeInterval: seconds)
        state = .failed
    }
}

// MARK: - Hang watchdog

/// Fake mode only, with `LORE_SIM_OUT` set: a background thread pings the main thread every
/// second and writes a line to `hangs.log` whenever it stayed blocked for more than 5 seconds.
/// The chaos test reads it.
enum FakeHangWatchdog {
    nonisolated(unsafe) private static var started = false

    static func start(outputDirectory: String?) {
        guard outputDirectory != nil, !started else { return }
        started = true
        let thread = Thread {
            while true {
                let answered = DispatchSemaphore(value: 0)
                let sent = Date()
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + 5) == .timedOut {
                    // Diagnostic (Launch 1.1, Pro Max tab.profile freeze): say the main thread is
                    // blocked now, while it still is, so scripts/sim-hang-sample.sh on the runner
                    // can sample the app's stacks. hangs.log is only written once it unblocks, so a
                    // hang that never ends leaves nothing there.
                    FakeServer.appendOutput(FakeStore.isoTimestamp(sent), to: "hang-active")
                    answered.wait()
                    if let dir = outputDirectory {
                        try? FileManager.default.removeItem(atPath: (dir as NSString).appendingPathComponent("hang-active"))
                    }
                    let blocked = Date().timeIntervalSince(sent)
                    FakeServer.appendOutput(String(format: "%@ main thread blocked %.1f s",
                                                   FakeStore.isoTimestamp(sent), blocked), to: "hangs.log")
                }
                Thread.sleep(forTimeInterval: 1)
            }
        }
        thread.name = "LoreFakeHangWatchdog"
        thread.qualityOfService = .utility
        thread.start()
    }
}
#endif
