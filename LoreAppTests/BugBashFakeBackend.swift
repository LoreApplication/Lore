import Foundation
@testable import LoreApp

// Bug bash harness, part 1: an in-memory Supabase.
//
// The app talks to Supabase only through `URLSession.shared` (SupabaseAPI.sendOnce and two
// small direct calls), so the seam is the one `StubNetwork` in SessionExpiryTests already
// uses: a `URLProtocol` registered for the shared session. While the bug bash runs, every
// request the app makes is caught here and never leaves the simulator. Under tests the app's
// Supabase base is https://lore-test.invalid (TestHost); a request to any other host is failed
// and recorded by `BBNetGuard` (BugBashNetworkGuard.swift), which fails the test that made it.
//
// What it answers is a small PostgREST + GoTrue + Storage that follows the repo's migrations:
// row level security as written in supabase/migrations (users only returns your own row,
// nights are visible to the owner, followers and tagged people, private accounts and blocks
// hide nights), the RPCs the app calls (request_follow, accept_follow_request,
// set_account_private, friend_profile, redeem_invite, delete_my_account, ...), and GoTrue's
// error shape without the X-Supabase-Api-Version header ({"code":422,"error_code":...,"msg":...}).
// Anything it doesn't know is recorded in `unhandled` and answered 404, so a gap in the fake
// shows up in the report as a harness note instead of passing quietly.

typealias BBRow = [String: Any]

/// Answers every request from `BBFake.shared` while it is started.
final class BBFakeProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { BBFake.shared.isActive }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        BBNetGuard.record(request)
        guard let url = request.url, BBNetGuard.isFakeHost(url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let body = Self.bodyData(request)
        let reply = BBFake.shared.handle(request, body: body)
        if reply.status == 0 {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        var headers = ["Content-Type": "application/json"]
        if reply.status == 204 { headers = [:] }
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func bodyData(_ r: URLRequest) -> Data? {
        if let b = r.httpBody { return b }
        guard let s = r.httpBodyStream else { return nil }
        s.open()
        defer { s.close() }
        var d = Data()
        var buf = [UInt8](repeating: 0, count: 16_384)
        while s.hasBytesAvailable {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            d.append(buf, count: n)
        }
        return d
    }
}

final class BBFake {
    static let shared = BBFake()
    private init() {}

    private let lock = NSRecursiveLock()
    private var active = false
    var isActive: Bool { lock.lock(); defer { lock.unlock() }; return active }

    struct AuthUser { var id: String; var email: String; var password: String }
    struct Logged { let method: String; let path: String; let query: String; let uid: String?; let body: String; let status: Int; let reply: String }
    struct Injection { let method: String; let pathPrefix: String; var times: Int; let status: Int; let body: String }

    private(set) var tables: [String: [BBRow]] = [:]
    private var authUsers: [String: AuthUser] = [:]
    private var accessTokens: [String: String] = [:]
    private var refreshTokens: [String: String] = [:]
    private(set) var storage: [String: Set<String>] = [:]
    private(set) var log: [Logged] = []
    private(set) var unhandled: [String] = []
    private var injections: [Injection] = []
    private var clock = 0
    /// `friend_profiles_enforced()`: false makes set_account_private(true) answer LORE2.
    var privateEnforced = true

    // MARK: Lifecycle

    func start() {
        lock.lock(); active = true; lock.unlock()
        URLProtocol.registerClass(BBFakeProtocol.self)
    }

    func stop() {
        URLProtocol.unregisterClass(BBFakeProtocol.self)
        lock.lock(); active = false; lock.unlock()
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        tables = [:]; authUsers = [:]; accessTokens = [:]; refreshTokens = [:]
        storage = [:]; log = []; unhandled = []; injections = []; clock = 0
        privateEnforced = true
    }

    /// The next `times` requests whose method matches and whose path starts with `pathPrefix`
    /// get `status` and `body` instead of the normal answer. Status 0 drops the connection.
    func inject(_ method: String, _ pathPrefix: String, status: Int, body: String = "", times: Int = 1) {
        lock.lock(); defer { lock.unlock() }
        injections.append(Injection(method: method, pathPrefix: pathPrefix, times: times, status: status, body: body))
    }

    // MARK: Reading state (tests)

    func rows(_ table: String) -> [BBRow] { lock.lock(); defer { lock.unlock() }; return tables[table] ?? [] }
    func rows(_ table: String, where col: String, is value: String) -> [BBRow] {
        rows(table).filter { Self.str($0[col])?.lowercased() == value.lowercased() }
    }
    func authUserExists(email: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return authUsers.values.contains { $0.email == email.lowercased() }
    }
    func authUserExists(id: String) -> Bool { lock.lock(); defer { lock.unlock() }; return authUsers[id] != nil }
    func requests(_ method: String? = nil, pathContains: String) -> [Logged] {
        lock.lock(); defer { lock.unlock() }
        return log.filter { (method == nil || $0.method == method!) && $0.path.contains(pathContains) }
    }
    var logSnapshot: [Logged] { lock.lock(); defer { lock.unlock() }; return log }
    var unhandledSnapshot: [String] { lock.lock(); defer { lock.unlock() }; return unhandled }

    // MARK: Seeding (tests)

    @discardableResult
    func addUser(username: String, email: String, password: String = "password1", isPrivate: Bool = false,
                 inviteCode: String? = nil, phone: String? = nil, displayName: String? = nil,
                 invitedBy: String? = nil) -> String {
        lock.lock(); defer { lock.unlock() }
        let id = UUID().uuidString.lowercased()
        authUsers[id] = AuthUser(id: id, email: email.lowercased(), password: password)
        var row: BBRow = ["id": id, "username": username, "invite_code": inviteCode ?? Self.randomCode(),
                          "is_private": isPrivate, "created_at": nextTime(), "taste_tags": [String]()]
        row["phone"] = phone ?? NSNull()
        row["display_name"] = displayName ?? NSNull()
        row["bio"] = NSNull()
        row["avatar_url"] = NSNull()
        insertRaw("users", row)
        insertRaw("invites", ["invitee_id": id, "inviter_id": invitedBy ?? NSNull(), "code_used": "SEED"])
        return id
    }

    /// A stored session for `uid`, as sign-in would hand back.
    func session(for uid: String) -> (access: String, refresh: String) {
        lock.lock(); defer { lock.unlock() }
        let a = "bb-access-" + UUID().uuidString.lowercased()
        let r = "bb-refresh-" + UUID().uuidString.lowercased()
        accessTokens[a] = uid
        refreshTokens[r] = uid
        return (a, r)
    }

    struct SeedStop {
        var name: String
        var category: String
        var bucket: String? = nil
        var rank: Int? = nil
        var highlight = false
        var time: Int? = nil
        var area: String? = nil
        var id: String = UUID().uuidString.lowercased()
    }

    @discardableResult
    func addNight(owner: String, title: String, person: String, date: String, bucket: String? = nil,
                  rankIndex: Int? = nil, score: Double? = nil, stops: [SeedStop] = [],
                  id: String = UUID().uuidString.lowercased()) -> String {
        lock.lock(); defer { lock.unlock() }
        var n: BBRow = ["id": id, "user_id": owner, "title": title, "person": person, "date": date,
                        "created_at": nextTime()]
        n["bucket"] = bucket ?? NSNull()
        n["rank_index"] = rankIndex ?? NSNull()
        n["score"] = score ?? NSNull()
        n["card_url"] = NSNull()
        insertRaw("nights", n)
        for (i, s) in stops.enumerated() {
            var r: BBRow = ["id": s.id, "night_id": id, "name": s.name, "category": s.category,
                            "highlight": s.highlight, "sort_order": i, "created_at": nextTime()]
            r["bucket"] = s.bucket ?? NSNull()
            r["category_rank"] = s.rank ?? NSNull()
            r["time_minutes"] = s.time ?? NSNull()
            r["area"] = s.area ?? NSNull()
            r["subtype"] = NSNull()
            r["latitude"] = NSNull()
            r["longitude"] = NSNull()
            insertRaw("stops", r)
        }
        return id
    }

    func addFollow(_ follower: String, _ following: String) {
        lock.lock(); defer { lock.unlock() }
        insertRaw("follows", ["follower_id": follower, "following_id": following, "created_at": nextTime()])
    }

    func addRequest(_ requester: String, _ target: String) {
        lock.lock(); defer { lock.unlock() }
        insertRaw("follow_requests", ["requester_id": requester, "target_id": target, "created_at": nextTime()])
    }

    func addTag(night: String, tagged: String, by: String) {
        lock.lock(); defer { lock.unlock() }
        insertRaw("night_tags", ["id": UUID().uuidString.lowercased(), "night_id": night, "tagged_user_id": tagged,
                                 "tagged_by": by, "stop_id": NSNull(), "created_at": nextTime()])
    }

    func addStorageObject(bucket: String, name: String) {
        lock.lock(); defer { lock.unlock() }
        storage[bucket, default: []].insert(name)
    }

    // MARK: Helpers

    private func insertRaw(_ table: String, _ row: BBRow) { tables[table, default: []].append(row) }

    private func nextTime() -> String {
        clock += 1
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date().addingTimeInterval(Double(clock) * 0.001 - 60))
    }

    static func randomCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<10).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
    }

    static func str(_ v: Any?) -> String? {
        switch v {
        case nil: return nil
        case is NSNull: return nil
        case let s as String: return s
        case let n as NSNumber:
            // Before any `as Bool`: a JSON 0 or 1 also casts to Bool.
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return n.stringValue
        default: return "\(v!)"
        }
    }

    static func bool(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.boolValue }
        if let s = v as? String { return s == "true" }
        return false
    }

    private func same(_ a: Any?, _ b: String?) -> Bool {
        guard let x = Self.str(a), let y = b else { return false }
        return x.lowercased() == y.lowercased()
    }

    private func user(_ id: String?) -> BBRow? {
        guard let id else { return nil }
        return tables["users"]?.first { same($0["id"], id) }
    }

    private func isPrivate(_ id: String?) -> Bool { Self.bool(user(id)?["is_private"]) }

    private func follows(_ a: String?, _ b: String?) -> Bool {
        (tables["follows"] ?? []).contains { same($0["follower_id"], a) && same($0["following_id"], b) }
    }

    private func blockBetween(_ a: String?, _ b: String?) -> Bool {
        (tables["blocks"] ?? []).contains {
            (same($0["blocker_id"], a) && same($0["blocked_id"], b)) || (same($0["blocker_id"], b) && same($0["blocked_id"], a))
        }
    }

    private func night(_ id: String?) -> BBRow? {
        guard let id else { return nil }
        return tables["nights"]?.first { same($0["id"], id) }
    }

    /// nights_select (consolidated) + private_accounts_hide_nights + blocks_hide_nights.
    private func nightVisible(_ n: BBRow?, to uid: String?) -> Bool {
        guard let n, let uid else { return false }
        let owner = Self.str(n["user_id"])
        if same(owner, uid) { return true }
        let tagged = (tables["night_tags"] ?? []).contains { same($0["night_id"], Self.str(n["id"])) && same($0["tagged_user_id"], uid) }
        guard follows(uid, owner) || tagged else { return false }
        if isPrivate(owner) && !follows(uid, owner) { return false }
        if blockBetween(uid, owner) { return false }
        return true
    }

    /// Row level security for reads, per table.
    private func visible(_ table: String, _ row: BBRow, _ uid: String?) -> Bool {
        guard let uid else { return false }
        switch table {
        case "users": return same(row["id"], uid)
        case "public_profiles": return true
        case "nights": return nightVisible(row, to: uid)
        case "stops", "night_photos", "night_likes", "night_comments":
            return nightVisible(night(Self.str(row["night_id"])), to: uid)
        case "night_tags":
            if blockBetween(uid, Self.str(row["tagged_user_id"])) { return false }
            return nightVisible(night(Self.str(row["night_id"])), to: uid) || same(row["tagged_user_id"], uid)
        case "follows": return same(row["follower_id"], uid)
        case "follow_requests": return same(row["requester_id"], uid) || same(row["target_id"], uid)
        case "blocks": return same(row["blocker_id"], uid)
        case "want_to_do": return same(row["user_id"], uid)
        default: return false
        }
    }

    /// Row level security for updates and deletes.
    private func owns(_ table: String, _ row: BBRow, _ uid: String?) -> Bool {
        guard let uid else { return false }
        switch table {
        case "users": return same(row["id"], uid)
        case "nights": return same(row["user_id"], uid)
        case "stops", "night_photos": return same(night(Self.str(row["night_id"]))?["user_id"], uid)
        case "follows": return same(row["follower_id"], uid)
        case "follow_requests": return same(row["requester_id"], uid) || same(row["target_id"], uid)
        case "blocks": return same(row["blocker_id"], uid)
        case "want_to_do", "night_likes", "device_tokens": return same(row["user_id"], uid)
        case "night_comments":
            return same(row["user_id"], uid) || same(night(Self.str(row["night_id"]))?["user_id"], uid)
        case "night_tags": return same(row["tagged_by"], uid) || same(row["tagged_user_id"], uid)
        default: return false
        }
    }

    // MARK: Entry point

    struct Reply { let status: Int; let data: Data }

    func handle(_ rq: URLRequest, body: Data?) -> Reply {
        lock.lock(); defer { lock.unlock() }
        guard let url = rq.url else { return Reply(status: 400, data: Data()) }
        let method = rq.httpMethod ?? "GET"
        let path = url.path
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let auth = rq.value(forHTTPHeaderField: "Authorization") ?? ""
        let token = auth.hasPrefix("Bearer ") ? String(auth.dropFirst(7)) : auth
        let uid = accessTokens[token]
        let bodyText = body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let json: Any? = body.flatMap { try? JSONSerialization.jsonObject(with: $0, options: [.fragmentsAllowed]) }
        let prefer = rq.value(forHTTPHeaderField: "Prefer") ?? ""

        var status = 500
        var payload: Any? = nil
        if !BBNetGuard.isFakeHost(url) {
            unhandled.append("external \(method) \(url.host ?? "")\(path)")
            (status, payload) = (404, nil)
        } else if let i = injections.firstIndex(where: { $0.method == method && path.hasPrefix($0.pathPrefix) && $0.times > 0 }) {
            injections[i].times -= 1
            let inj = injections[i]
            status = inj.status
            payload = inj.body.isEmpty ? nil : (try? JSONSerialization.jsonObject(with: Data(inj.body.utf8), options: [.fragmentsAllowed]))
        } else if path.hasPrefix("/auth/v1/") {
            (status, payload) = authRoute(method, String(path.dropFirst("/auth/v1/".count)), items, json, uid)
        } else if path.hasPrefix("/rest/v1/rpc/") {
            (status, payload) = rpc(String(path.dropFirst("/rest/v1/rpc/".count)), json as? [String: Any] ?? [:], uid)
        } else if path.hasPrefix("/rest/v1/") {
            (status, payload) = rest(String(path.dropFirst("/rest/v1/".count)), method, items, json, uid, prefer)
        } else if path.hasPrefix("/storage/v1/") {
            (status, payload) = storageRoute(method, String(path.dropFirst("/storage/v1/".count)), json, uid)
        } else {
            unhandled.append("\(method) \(path)")
            (status, payload) = (404, ["message": "fake: no route"])
        }

        var data = Data()
        if let p = payload, status != 204 {
            data = (try? JSONSerialization.data(withJSONObject: p, options: [.fragmentsAllowed])) ?? Data()
        }
        let query = items.map { "\($0.name)=\($0.value ?? "")" }.sorted().joined(separator: "&")
        log.append(Logged(method: method, path: path, query: query, uid: uid, body: String(bodyText.prefix(2000)),
                          status: status, reply: String(String(data: data, encoding: .utf8)?.prefix(2000) ?? "")))
        return Reply(status: status, data: data)
    }

    // MARK: Errors

    private func pg(_ status: Int, _ code: String, _ message: String) -> (Int, Any?) {
        (status, ["code": code, "message": message, "details": NSNull(), "hint": NSNull()] as [String: Any])
    }

    /// GoTrue's error body when the request has no X-Supabase-Api-Version header (the app sends none).
    private func gotrue(_ status: Int, _ errorCode: String, _ msg: String) -> (Int, Any?) {
        (status, ["code": status, "error_code": errorCode, "msg": msg] as [String: Any])
    }

    // MARK: Auth

    private func sessionBody(_ uid: String) -> [String: Any] {
        let s = session(for: uid)
        return ["access_token": s.access, "token_type": "bearer", "expires_in": 3600,
                "refresh_token": s.refresh,
                "user": ["id": uid, "email": authUsers[uid]?.email ?? "", "aud": "authenticated"]]
    }

    private func authRoute(_ method: String, _ path: String, _ items: [URLQueryItem], _ json: Any?, _ uid: String?) -> (Int, Any?) {
        let body = json as? [String: Any] ?? [:]
        switch (method, path) {
        case ("POST", "signup"):
            let email = body["email"] as? String ?? ""
            let password = body["password"] as? String ?? ""
            if email.isEmpty { return gotrue(400, "validation_failed", "To signup, please provide your email") }
            // checkmail.ValidateFormat: no spaces anywhere, one @, a dot in the domain.
            if email.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) == nil {
                return gotrue(400, "validation_failed", "Unable to validate email address: invalid format")
            }
            if password.count < 6 { return gotrue(422, "weak_password", "Password should be at least 6 characters.") }
            if authUsers.values.contains(where: { $0.email == email.lowercased() }) {
                return gotrue(422, "user_already_exists", "User already registered")
            }
            let id = UUID().uuidString.lowercased()
            authUsers[id] = AuthUser(id: id, email: email.lowercased(), password: password)
            return (200, sessionBody(id))
        case ("POST", "token"):
            let grant = items.first { $0.name == "grant_type" }?.value ?? ""
            if grant == "password" {
                let email = (body["email"] as? String ?? "").lowercased()
                let password = body["password"] as? String ?? ""
                guard let u = authUsers.values.first(where: { $0.email == email && $0.password == password }) else {
                    return gotrue(400, "invalid_credentials", "Invalid login credentials")
                }
                return (200, sessionBody(u.id))
            }
            if grant == "refresh_token" {
                let r = body["refresh_token"] as? String ?? ""
                guard let id = refreshTokens[r], authUsers[id] != nil else {
                    return gotrue(400, "refresh_token_not_found", "Invalid Refresh Token: Refresh Token Not Found")
                }
                refreshTokens[r] = nil
                return (200, sessionBody(id))
            }
            return gotrue(400, "validation_failed", "unsupported_grant_type")
        case ("GET", "user"), ("PUT", "user"):
            guard let uid, let u = authUsers[uid] else { return gotrue(401, "no_authorization", "This endpoint requires a Bearer token") }
            if method == "PUT", let p = body["password"] as? String { authUsers[uid]?.password = p }
            return (200, ["id": u.id, "email": u.email, "aud": "authenticated"])
        case ("POST", "recover"):
            return (200, [String: Any]())
        case ("POST", "logout"):
            return (204, nil)
        default:
            unhandled.append("auth \(method) \(path)")
            return (404, ["message": "fake: no auth route"])
        }
    }

    // MARK: Storage

    private func storageRoute(_ method: String, _ path: String, _ json: Any?, _ uid: String?) -> (Int, Any?) {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.first == "object", parts.count >= 2 else {
            unhandled.append("storage \(method) \(path)")
            return (404, ["message": "fake: no storage route"])
        }
        if parts[1] == "sign", parts.count >= 3 {
            let bucket = parts[2]
            let paths = (json as? [String: Any])?["paths"] as? [String] ?? []
            return (200, paths.map { ["path": $0, "signedURL": "/object/sign/\(bucket)/\($0)?token=bb", "error": NSNull()] as [String: Any] })
        }
        if parts[1] == "public" || parts[1] == "authenticated" {
            return (404, ["message": "Object not found"])
        }
        let bucket = parts[1]
        let name = parts.dropFirst(2).joined(separator: "/")
        switch method {
        case "POST", "PUT":
            guard uid != nil else { return (403, ["message": "new row violates row-level security policy"]) }
            storage[bucket, default: []].insert(name)
            return (200, ["Key": "\(bucket)/\(name)"])
        case "DELETE":
            let names = (json as? [String: Any])?["prefixes"] as? [String] ?? []
            var removed: [[String: Any]] = []
            for n in names where storage[bucket]?.contains(n) == true {
                if let uid, n.hasPrefix(uid + "/") {
                    storage[bucket]?.remove(n)
                    removed.append(["name": n, "bucket_id": bucket])
                }
            }
            return (200, removed)
        default:
            unhandled.append("storage \(method) \(path)")
            return (404, ["message": "fake: no storage route"])
        }
    }

    // MARK: RPC

    private func rpc(_ name: String, _ a: [String: Any], _ uid: String?) -> (Int, Any?) {
        switch name {
        case "code_is_valid":
            let c = (a["code"] as? String ?? "").trimmingCharacters(in: .whitespaces).uppercased()
            return (200, !c.isEmpty && (tables["users"] ?? []).contains { Self.str($0["invite_code"]) == c })
        case "username_is_available":
            let n = a["name"] as? String ?? ""
            if n.trimmingCharacters(in: .whitespaces).isEmpty { return (200, false) }
            return (200, !(tables["users"] ?? []).contains { Self.str($0["username"]) == n })
        case "redeem_invite":
            guard let uid else { return (200, false) }
            let c = (a["code"] as? String ?? "").trimmingCharacters(in: .whitespaces).uppercased()
            if c.isEmpty { return (200, false) }
            if (tables["invites"] ?? []).contains(where: { same($0["invitee_id"], uid) }) { return (200, true) }
            guard let inviter = (tables["users"] ?? []).first(where: { Self.str($0["invite_code"]) == c && !same($0["id"], uid) }),
                  let inviterId = Self.str(inviter["id"]) else { return (200, false) }
            insertRaw("invites", ["invitee_id": uid, "inviter_id": inviterId, "code_used": c])
            if !follows(uid, inviterId) { insertRaw("follows", ["follower_id": uid, "following_id": inviterId, "created_at": nextTime()]) }
            return (200, true)
        case "request_follow":
            guard let uid else { return pg(401, "42501", "Not signed in.") }
            let target = a["p_target"] as? String ?? ""
            if same(target, uid) { return pg(400, "22023", "You can't follow this account.") }
            guard user(target) != nil else { return pg(400, "P0002", "That account is no longer there.") }
            if blockBetween(uid, target) { return pg(403, "42501", "You can't follow this account.") }
            if follows(uid, target) {
                tables["follow_requests"]?.removeAll { same($0["requester_id"], uid) && same($0["target_id"], target) }
                return (200, "following")
            }
            if isPrivate(target) {
                if !(tables["follow_requests"] ?? []).contains(where: { same($0["requester_id"], uid) && same($0["target_id"], target) }) {
                    insertRaw("follow_requests", ["requester_id": uid, "target_id": target, "created_at": nextTime()])
                }
                return (200, "requested")
            }
            insertRaw("follows", ["follower_id": uid, "following_id": target, "created_at": nextTime()])
            tables["follow_requests"]?.removeAll { same($0["requester_id"], uid) && same($0["target_id"], target) }
            return (200, "following")
        case "accept_follow_request":
            guard let uid else { return pg(401, "42501", "Not signed in.") }
            let req = a["p_requester"] as? String ?? ""
            let before = tables["follow_requests"]?.count ?? 0
            tables["follow_requests"]?.removeAll { same($0["requester_id"], req) && same($0["target_id"], uid) }
            if (tables["follow_requests"]?.count ?? 0) == before { return (200, false) }
            if blockBetween(req, uid) { return (200, false) }
            if !follows(req, uid) { insertRaw("follows", ["follower_id": req, "following_id": uid, "created_at": nextTime()]) }
            return (200, true)
        case "set_account_private":
            guard let uid else { return pg(401, "42501", "Not signed in.") }
            let on = Self.bool(a["p_private"])
            if on && !privateEnforced { return pg(400, "LORE2", "Private accounts aren't switched on yet.") }
            guard let i = tables["users"]?.firstIndex(where: { same($0["id"], uid) }) else {
                return pg(400, "P0002", "That account is no longer there.")
            }
            tables["users"]?[i]["is_private"] = on
            if !on {
                for r in (tables["follow_requests"] ?? []) where same(r["target_id"], uid) {
                    let req = Self.str(r["requester_id"])
                    if user(req) != nil, !blockBetween(req, uid), !follows(req, uid) {
                        insertRaw("follows", ["follower_id": req ?? "", "following_id": uid, "created_at": nextTime()])
                    }
                }
                tables["follow_requests"]?.removeAll { same($0["target_id"], uid) }
            }
            return (200, on)
        case "friend_profile":
            guard let uid else { return (200, [Any]()) }
            let id = a["p_user_id"] as? String ?? ""
            guard let u = user(id), !blockBetween(uid, id) else { return (200, [Any]()) }
            let row: [String: Any] = [
                "id": u["id"] ?? id, "username": u["username"] ?? "", "display_name": u["display_name"] ?? NSNull(),
                "avatar_url": u["avatar_url"] ?? NSNull(), "bio": u["bio"] ?? NSNull(),
                "taste_tags": u["taste_tags"] ?? [String](), "is_private": Self.bool(u["is_private"]),
                "i_follow": follows(uid, id),
                "i_requested": (tables["follow_requests"] ?? []).contains { same($0["requester_id"], uid) && same($0["target_id"], id) },
                "requested_me": (tables["follow_requests"] ?? []).contains { same($0["requester_id"], id) && same($0["target_id"], uid) },
            ]
            return (200, [row])
        case "night_social_summary":
            let ids = a["p_night_ids"] as? [String] ?? []
            let out: [[String: Any]] = ids.compactMap { id in
                guard nightVisible(night(id), to: uid) else { return nil }
                let likes = (tables["night_likes"] ?? []).filter { same($0["night_id"], id) }
                let comments = (tables["night_comments"] ?? []).filter { same($0["night_id"], id) }
                return ["night_id": id, "like_count": likes.count, "comment_count": comments.count,
                        "liked_by_me": likes.contains { same($0["user_id"], uid) }]
            }
            return (200, out)
        case "match_contacts":
            let phones = Set(a["phones"] as? [String] ?? [])
            let out = (tables["users"] ?? []).filter { !same($0["id"], uid) && phones.contains(Self.str($0["phone"]) ?? "-") }
                .map { ["id": $0["id"] ?? "", "username": $0["username"] ?? "", "display_name": $0["display_name"] ?? NSNull(),
                        "avatar_url": $0["avatar_url"] ?? NSNull()] as [String: Any] }
            return (200, out)
        case "register_device_token":
            return (204, nil)
        case "list_my_account_files":
            guard let uid else { return pg(401, "42501", "Not signed in.") }
            var out: [[String: Any]] = []
            for (bucket, names) in storage {
                for n in names.sorted() where n.hasPrefix(uid + "/") { out.append(["bucket_id": bucket, "name": n]) }
            }
            return (200, Array(out.prefix(100)))
        case "delete_my_account":
            guard let uid else { return pg(401, "PGRST301", "JWT expired") }
            let dry = Self.bool(a["p_dry_run"])
            let files = storage.values.contains { $0.contains { $0.hasPrefix(uid + "/") } }
            if !dry && files { return pg(400, "LORE1", "Storage still holds files for this account.") }
            if dry { return (204, nil) }
            deleteEverything(of: uid)
            return (204, nil)
        case "add_stop_with_rank":
            guard let uid else { return pg(401, "42501", "add_stop_with_rank: not signed in") }
            let nightId = a["p_night_id"] as? String ?? ""
            guard let n = night(nightId), same(n["user_id"], uid) else {
                return pg(403, "42501", "add_stop_with_rank: that night isn't yours")
            }
            let id = (a["p_stop_id"] as? String) ?? UUID().uuidString.lowercased()
            let sort = a["p_sort_order"] as? Int ?? (tables["stops"] ?? []).filter { same($0["night_id"], nightId) }.count
            let row: BBRow = ["id": id, "night_id": nightId, "name": a["p_name"] ?? "", "category": a["p_category"] ?? "Other",
                              "bucket": a["p_bucket"] ?? NSNull(), "category_rank": a["p_category_rank"] ?? NSNull(),
                              "sort_order": sort, "subtype": a["p_subtype"] ?? NSNull(), "area": a["p_area"] ?? NSNull(),
                              "highlight": a["p_highlight"] ?? false, "time_minutes": a["p_time_minutes"] ?? NSNull(),
                              "latitude": a["p_latitude"] ?? NSNull(), "longitude": a["p_longitude"] ?? NSNull(),
                              "created_at": nextTime()]
            insertRaw("stops", row)
            return (200, [["id": id, "night_id": nightId, "bucket": row["bucket"]!, "category_rank": row["category_rank"]!,
                           "sort_order": sort] as [String: Any]])
        default:
            unhandled.append("rpc \(name)")
            return pg(404, "PGRST202", "Could not find the function public.\(name) in the schema cache")
        }
    }

    private func deleteEverything(of uid: String) {
        let myNights = Set((tables["nights"] ?? []).filter { same($0["user_id"], uid) }.compactMap { Self.str($0["id"])?.lowercased() })
        func inMine(_ r: BBRow) -> Bool { myNights.contains(Self.str(r["night_id"])?.lowercased() ?? "-") }
        tables["stops"]?.removeAll(where: inMine)
        tables["night_photos"]?.removeAll(where: inMine)
        tables["night_likes"]?.removeAll { inMine($0) || same($0["user_id"], uid) }
        tables["night_comments"]?.removeAll { inMine($0) || same($0["user_id"], uid) }
        tables["night_tags"]?.removeAll { inMine($0) || same($0["tagged_user_id"], uid) || same($0["tagged_by"], uid) }
        tables["nights"]?.removeAll { same($0["user_id"], uid) }
        tables["follows"]?.removeAll { same($0["follower_id"], uid) || same($0["following_id"], uid) }
        tables["follow_requests"]?.removeAll { same($0["requester_id"], uid) || same($0["target_id"], uid) }
        tables["blocks"]?.removeAll { same($0["blocker_id"], uid) || same($0["blocked_id"], uid) }
        tables["want_to_do"]?.removeAll { same($0["user_id"], uid) }
        tables["device_tokens"]?.removeAll { same($0["user_id"], uid) }
        tables["invites"]?.removeAll { same($0["invitee_id"], uid) }
        tables["users"]?.removeAll { same($0["id"], uid) }
        authUsers[uid] = nil
        accessTokens = accessTokens.filter { $0.value != uid }
        refreshTokens = refreshTokens.filter { $0.value != uid }
    }

    // MARK: PostgREST

    private static let knownTables: Set<String> = [
        "users", "public_profiles", "nights", "stops", "night_photos", "night_tags", "follows", "follow_requests",
        "blocks", "reports", "want_to_do", "night_likes", "night_comments", "device_tokens", "app_errors", "invites",
    ]

    private func rest(_ table: String, _ method: String, _ items: [URLQueryItem], _ json: Any?, _ uid: String?,
                      _ prefer: String) -> (Int, Any?) {
        guard Self.knownTables.contains(table) else {
            unhandled.append("table \(method) \(table)")
            return pg(404, "PGRST205", "Could not find the table 'public.\(table)' in the schema cache")
        }
        let source = table == "public_profiles" ? "users" : table
        var select = "*"
        var order: String? = nil
        var limit: Int? = nil
        var offset = 0
        var filters: [(String, String)] = []
        var embedOrders: [String: String] = [:]
        for it in items {
            let v = it.value ?? ""
            switch it.name {
            case "select": select = v
            case "order": order = v
            case "limit": limit = Int(v)
            case "offset": offset = Int(v) ?? 0
            case "on_conflict", "columns": break
            default:
                if it.name.hasSuffix(".order") { embedOrders[String(it.name.dropLast(6))] = v } else { filters.append((it.name, v)) }
            }
        }
        let wantRows = prefer.contains("return=representation")

        switch method {
        case "GET":
            var rows = (tables[source] ?? []).filter { visible(table, $0, uid) }
            if table == "public_profiles" {
                rows = rows.map { ["id": $0["id"] ?? NSNull(), "username": $0["username"] ?? NSNull(),
                                   "display_name": $0["display_name"] ?? NSNull(), "avatar_url": $0["avatar_url"] ?? NSNull()] }
            }
            rows = rows.filter { r in filters.allSatisfy { matches(r, $0.0, $0.1) } }
            if let order { rows = sorted(rows, order) }
            rows = Array(rows.dropFirst(offset))
            if let limit { rows = Array(rows.prefix(limit)) }
            return (200, rows.map { project($0, parseSelect(select), table: source, uid: uid, embedOrders: embedOrders) })
        case "POST":
            let incoming: [BBRow] = (json as? [BBRow]) ?? ((json as? BBRow).map { [$0] } ?? [])
            var inserted: [BBRow] = []
            let ignoreDupes = prefer.contains("ignore-duplicates")
            for var r in incoming {
                if let err = checkInsert(source, &r, uid) {
                    if err.0 == -1 { continue }   // ignore-duplicate style skip
                    if ignoreDupes && (err.1 as? [String: Any])?["code"] as? String == "23505" { continue }
                    return err
                }
                if r["created_at"] == nil { r["created_at"] = nextTime() }
                insertRaw(source, r)
                inserted.append(r)
                afterInsert(source, r)
            }
            if wantRows { return (201, inserted.map { project($0, parseSelect(select), table: source, uid: uid, embedOrders: [:]) }) }
            return (201, nil)
        case "PATCH":
            let body = json as? BBRow ?? [:]
            var changed: [BBRow] = []
            for i in (tables[source] ?? []).indices {
                let r = tables[source]![i]
                guard owns(source, r, uid), filters.allSatisfy({ matches(r, $0.0, $0.1) }) else { continue }
                if source == "users", let p = body["is_private"], Self.bool(p) != Self.bool(r["is_private"]) {
                    return pg(403, "42501", "Use the Private account switch in the app to change this.")
                }
                for (k, v) in body { tables[source]![i][k] = v }
                changed.append(tables[source]![i])
            }
            if wantRows { return (200, changed.map { project($0, parseSelect(select), table: source, uid: uid, embedOrders: [:]) }) }
            return (204, nil)
        case "DELETE":
            // Decide first, then remove: `owns` reads `tables`, which removeAll is mutating.
            let current = tables[source] ?? []
            let hits = current.indices.filter { i in owns(source, current[i], uid) && filters.allSatisfy { matches(current[i], $0.0, $0.1) } }
            let removed = hits.map { current[$0] }
            let keep = Set(hits)
            tables[source] = current.indices.filter { !keep.contains($0) }.map { current[$0] }
            if wantRows { return (200, removed.map { project($0, parseSelect(select), table: source, uid: uid, embedOrders: [:]) }) }
            return (204, nil)
        default:
            unhandled.append("rest \(method) \(table)")
            return (405, nil)
        }
    }

    /// Insert policies and triggers. Nil when the row may go in.
    private func checkInsert(_ table: String, _ r: inout BBRow, _ uid: String?) -> (Int, Any?)? {
        guard let uid else { return pg(401, "42501", "new row violates row-level security policy for table \"\(table)\"") }
        func rls() -> (Int, Any?) { pg(403, "42501", "new row violates row-level security policy for table \"\(table)\"") }
        func dupe(_ c: String) -> (Int, Any?) { pg(409, "23505", "duplicate key value violates unique constraint \"\(c)\"") }
        switch table {
        case "users":
            guard same(r["id"], uid) else { return rls() }
            guard (tables["invites"] ?? []).contains(where: { same($0["invitee_id"], uid) }) else {
                return pg(403, "42501", "No invite found for this account. Sign up again with a friend's invite code.")
            }
            if (tables["users"] ?? []).contains(where: { same($0["id"], uid) }) { return dupe("users_pkey") }
            if (tables["users"] ?? []).contains(where: { Self.str($0["username"]) == Self.str(r["username"]) }) {
                return dupe("users_username_key")
            }
            r["invite_code"] = Self.randomCode()
            r["is_private"] = false
            for k in ["display_name", "bio", "avatar_url", "phone"] where r[k] == nil { r[k] = NSNull() }
            if r["taste_tags"] == nil { r["taste_tags"] = [String]() }
        case "nights":
            guard same(r["user_id"], uid) else { return rls() }
            if night(Self.str(r["id"])) != nil { return dupe("nights_pkey") }
            for k in ["bucket", "rank_index", "score", "card_url"] where r[k] == nil { r[k] = NSNull() }
        case "stops":
            guard let id = Self.str(r["id"]), UUID(uuidString: id) != nil else {
                return pg(400, "22P02", "invalid input syntax for type uuid: \"\(Self.str(r["id"]) ?? "")\"")
            }
            guard same(night(Self.str(r["night_id"]))?["user_id"], uid) else { return rls() }
            if (tables["stops"] ?? []).contains(where: { same($0["id"], id) }) { return dupe("stops_pkey") }
            for k in ["bucket", "category_rank", "subtype", "area", "time_minutes", "latitude", "longitude"] where r[k] == nil { r[k] = NSNull() }
        case "night_photos":
            guard same(r["user_id"], uid), same(night(Self.str(r["night_id"]))?["user_id"], uid) else { return rls() }
        case "night_tags":
            guard same(r["tagged_by"], uid), same(night(Self.str(r["night_id"]))?["user_id"], uid) else { return rls() }
            if blockBetween(uid, Self.str(r["tagged_user_id"])) { return (-1, nil) }
            if r["id"] == nil { r["id"] = UUID().uuidString.lowercased() }
        case "follows":
            let target = Self.str(r["following_id"])
            guard same(r["follower_id"], uid), !same(target, uid) else { return rls() }
            if blockBetween(uid, target) { return pg(403, "42501", "You can't follow this account.") }
            if privateEnforced && isPrivate(target) { return pg(403, "42501", "This account is private. Send a follow request instead.") }
            if follows(uid, target) { return dupe("follows_pkey") }
        case "blocks":
            guard same(r["blocker_id"], uid), !same(r["blocked_id"], uid) else { return rls() }
            if (tables["blocks"] ?? []).contains(where: { same($0["blocker_id"], uid) && same($0["blocked_id"], Self.str(r["blocked_id"])) }) {
                return dupe("blocks_pkey")
            }
        case "reports":
            r["reporter_id"] = uid
            if r["id"] == nil { r["id"] = UUID().uuidString.lowercased() }
        case "want_to_do":
            guard same(r["user_id"], uid) else { return rls() }
            let key = normalizedPlaceName(Self.str(r["place_name"]) ?? "")
            if (tables["want_to_do"] ?? []).contains(where: { same($0["user_id"], uid) && Self.str($0["done_at"]) == nil
                && normalizedPlaceName(Self.str($0["place_name"]) ?? "") == key }) { return dupe("want_to_do_open_name") }
            if r["id"] == nil { r["id"] = UUID().uuidString.lowercased() }
            for k in ["place_id", "lat", "lng", "note", "source_night_id", "done_at"] where r[k] == nil { r[k] = NSNull() }
        case "night_likes":
            guard same(r["user_id"], uid) else { return rls() }
            if (tables["night_likes"] ?? []).contains(where: { same($0["user_id"], uid) && same($0["night_id"], Self.str(r["night_id"])) }) {
                return dupe("night_likes_pkey")
            }
        case "night_comments":
            guard same(r["user_id"], uid) else { return rls() }
            if r["id"] == nil { r["id"] = UUID().uuidString.lowercased() }
        case "app_errors", "device_tokens":
            if r["user_id"] == nil { r["user_id"] = uid }
        default:
            return rls()
        }
        return nil
    }

    private func afterInsert(_ table: String, _ r: BBRow) {
        if table == "blocks" {
            let a = Self.str(r["blocker_id"]), b = Self.str(r["blocked_id"])
            tables["follows"]?.removeAll { (same($0["follower_id"], a) && same($0["following_id"], b)) || (same($0["follower_id"], b) && same($0["following_id"], a)) }
            tables["follow_requests"]?.removeAll { (same($0["requester_id"], a) && same($0["target_id"], b)) || (same($0["requester_id"], b) && same($0["target_id"], a)) }
        }
    }

    // MARK: Filters, order, select

    private func matches(_ row: BBRow, _ col: String, _ expr: String) -> Bool {
        if col == "or" {
            // (a.eq.x,b.eq.y)
            let inner = expr.trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            return inner.split(separator: ",").contains { part in
                let p = String(part)
                guard let dot = p.firstIndex(of: ".") else { return false }
                return matches(row, String(p[..<dot]), String(p[p.index(after: dot)...]))
            }
        }
        var e = expr
        var negate = false
        if e.hasPrefix("not.") { negate = true; e = String(e.dropFirst(4)) }
        guard let dot = e.firstIndex(of: ".") else { return true }
        let op = String(e[..<dot])
        let val = String(e[e.index(after: dot)...])
        let have = Self.str(row[col])
        var result: Bool
        switch op {
        case "eq": result = have != nil && compare(have!, val) == .orderedSame
        case "neq": result = have == nil || compare(have!, val) != .orderedSame
        case "in":
            let list = val.trimmingCharacters(in: CharacterSet(charactersIn: "()")).split(separator: ",")
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
            result = have != nil && list.contains { compare(have!, $0) == .orderedSame }
        case "is":
            switch val {
            case "null": result = have == nil
            case "true": result = have == "true"
            case "false": result = have == "false"
            default: result = false
            }
        case "gt": result = have != nil && compare(have!, val) == .orderedDescending
        case "gte": result = have != nil && compare(have!, val) != .orderedAscending
        case "lt": result = have != nil && compare(have!, val) == .orderedAscending
        case "lte": result = have != nil && compare(have!, val) != .orderedDescending
        case "like", "ilike":
            // LIKE semantics: * and % match anything, _ matches one character.
            var pattern = "^"
            for ch in val {
                switch ch {
                case "*", "%": pattern += ".*"
                case "_": pattern += "."
                default: pattern += NSRegularExpression.escapedPattern(for: String(ch))
                }
            }
            pattern += "$"
            let opts: String.CompareOptions = op == "ilike" ? [.regularExpression, .caseInsensitive] : [.regularExpression]
            result = have.map { $0.range(of: pattern, options: opts) != nil } ?? false
        default:
            unhandled.append("filter op \(op) on \(col)")
            result = true
        }
        return negate ? !result : result
    }

    private func compare(_ a: String, _ b: String) -> ComparisonResult {
        if let x = Double(a), let y = Double(b) { return x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame) }
        if UUID(uuidString: a) != nil || UUID(uuidString: b) != nil { return a.lowercased().compare(b.lowercased()) }
        return a.compare(b)
    }

    private func sorted(_ rows: [BBRow], _ order: String) -> [BBRow] {
        let keys = order.split(separator: ",").map { part -> (String, Bool) in
            let bits = part.split(separator: ".").map(String.init)
            return (bits.first ?? "", bits.contains("desc"))
        }
        return rows.enumerated().sorted { l, r in
            for (k, desc) in keys {
                let a = Self.str(l.element[k]), b = Self.str(r.element[k])
                if a == b { continue }
                guard let a else { return !desc ? false : true }   // nulls last asc, first desc
                guard let b else { return !desc ? true : false }
                let c = compare(a, b)
                if c == .orderedSame { continue }
                return desc ? c == .orderedDescending : c == .orderedAscending
            }
            return l.offset < r.offset
        }.map { $0.element }
    }

    indirect enum SelectItem {
        case all
        case column(String)
        case embed(alias: String, relation: String, hint: String?, items: [SelectItem])
    }

    func parseSelect(_ s: String) -> [SelectItem] {
        var parts: [String] = []
        var depth = 0
        var cur = ""
        for ch in s {
            if ch == "(" { depth += 1 }
            if ch == ")" { depth -= 1 }
            if ch == "," && depth == 0 { parts.append(cur); cur = "" } else { cur.append(ch) }
        }
        if !cur.isEmpty { parts.append(cur) }
        return parts.map { p in
            let t = p.trimmingCharacters(in: .whitespaces)
            if t == "*" { return .all }
            if let open = t.firstIndex(of: "("), t.hasSuffix(")") {
                let head = String(t[..<open])
                let inner = String(t[t.index(after: open)..<t.index(before: t.endIndex)])
                var alias: String? = nil
                var rel = head
                if let c = head.firstIndex(of: ":") { alias = String(head[..<c]); rel = String(head[head.index(after: c)...]) }
                var hint: String? = nil
                if let b = rel.firstIndex(of: "!") { hint = String(rel[rel.index(after: b)...]); rel = String(rel[..<b]) }
                return .embed(alias: alias ?? rel, relation: rel, hint: hint, items: parseSelect(inner))
            }
            if let c = t.firstIndex(of: ":") { return .column(String(t[t.index(after: c)...])) }
            return .column(t)
        }
    }

    private func project(_ row: BBRow, _ items: [SelectItem], table: String, uid: String?, embedOrders: [String: String]) -> BBRow {
        var out: BBRow = [:]
        for it in items {
            switch it {
            case .all:
                for (k, v) in row { out[k] = v }
            case .column(let c):
                out[c] = row[c] ?? NSNull()
            case .embed(let alias, let rel, _, let sub):
                out[alias] = embed(row, table: table, relation: rel, items: sub, uid: uid, order: embedOrders[rel])
            }
        }
        return out
    }

    private func embed(_ row: BBRow, table: String, relation: String, items: [SelectItem], uid: String?, order: String?) -> Any {
        switch (table, relation) {
        case ("nights", "stops"), ("nights", "night_photos"), ("nights", "night_tags"):
            var kids = (tables[relation] ?? []).filter { same($0["night_id"], Self.str(row["id"])) && visible(relation, $0, uid) }
            if let order { kids = sorted(kids, order) }
            return kids.map { project($0, items, table: relation, uid: uid, embedOrders: [:]) }
        case ("nights", "users"):
            guard let u = user(Self.str(row["user_id"])), visible("users", u, uid) else { return NSNull() }
            return project(u, items, table: "users", uid: uid, embedOrders: [:])
        case ("night_tags", "users"):
            guard let u = user(Self.str(row["tagged_user_id"])), visible("users", u, uid) else { return NSNull() }
            return project(u, items, table: "users", uid: uid, embedOrders: [:])
        default:
            unhandled.append("embed \(table).\(relation)")
            return NSNull()
        }
    }
}
