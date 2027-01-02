import Foundation
import LoreCore

/// Likes, reactions, comments and the Hall of Fame.
protocol SocialAPI: AnyObject {
    func fetchNightSocial(nightIds: [String]) async throws -> [SBNightSocial]
    func likeNight(_ nightId: String) async throws
    func fetchComments(nightId: String) async throws -> [SBNightComment]
    func commentWasPosted(nightId: String, body: String)
    func addComment(nightId: String, body: String) async throws -> SBNightComment
    func deleteComment(id: String) async throws
    func fetchMyHallOfFame() async -> [HallOfFameMark]?
    func fetchHallOfFame(userId id: String) async -> [SBHallOfFameNight]?
    func fetchHallOfFameFlags(nightIds: [String]) async -> Set<String>?
    func fetchHallOfFamePeople(nightIds: [String]) async -> [String: [HallOfFamePerson]]?
    func setHallOfFame(nightId: String, _ on: Bool) async throws -> HallOfFameWrite
    func fetchReactions(nightIds: [String]) async -> [String: [NightReaction]]?
    @discardableResult
    func setReaction(nightId: String, _ kind: ReactionKind?) async throws -> ReactionKind?
}

extension SupabaseAPI: SocialAPI {}

// MARK: - Likes + Comments
//
// Backed by `night_likes`, `night_comments` and the `night_social_summary` RPC from
// supabase/migrations/20261208080000_night_likes_comments.sql. Until that file is
// applied these calls throw, and callers leave the counts where they were.

/// Like and comment totals for one night, as `night_social_summary` returns them.
struct SBNightSocial: Decodable {
    let nightId: String
    let likeCount: Int
    let commentCount: Int
    let likedByMe: Bool
    enum CodingKeys: String, CodingKey {
        case nightId = "night_id"
        case likeCount = "like_count"
        case commentCount = "comment_count"
        case likedByMe = "liked_by_me"
    }
}

struct SBNightComment: Decodable, Identifiable {
    let id: String
    let nightId: String
    let userId: String
    let body: String
    let createdAt: String
    /// Not a column. Filled in after the fetch; nil when the author's profile can't be read.
    var username: String? = nil
    /// Not a column either: it comes with the name.
    var avatarURL: String? = nil
    enum CodingKeys: String, CodingKey {
        case id, body
        case nightId = "night_id"
        case userId = "user_id"
        case createdAt = "created_at"
    }
}

extension SupabaseAPI {
    /// The database allows 500 characters in a comment and counts them the way
    /// `unicodeScalars` does, so that is what gets counted here too.
    static let commentMaxLength = 500
    /// `fetchComments` returns at most this many, the newest ones.
    static let commentPageSize = 100
    private static let commentColumns = "id,night_id,user_id,body,created_at"

    /// Night ids on the server are UUIDs. Sample posts ("f1") and ids that only ever
    /// lived on the device ("id1001") are not, and are never sent to these endpoints.
    static func isServerNightId(_ id: String) -> Bool { UUID(uuidString: id) != nil }

    /// Trimmed, and cut to what the database accepts.
    static func clampedComment(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.unicodeScalars.count > commentMaxLength else { return trimmed }
        return String(String.UnicodeScalarView(trimmed.unicodeScalars.prefix(commentMaxLength)))
    }

    /// Like count, comment count and whether you liked it, for each night you can see.
    func fetchNightSocial(nightIds: [String]) async throws -> [SBNightSocial] {
        let ids = nightIds.filter { SupabaseAPI.isServerNightId($0) }
        guard isLoggedIn, !ids.isEmpty else { return [] }
        var out: [SBNightSocial] = []
        for part in chunked(ids, size: SupabaseAPI.maxNightsPerSocialRead) {
            let data = try await call("/rest/v1/rpc/night_social_summary", method: "POST",
                                      body: ["p_night_ids": part])
            out += try decode([SBNightSocial].self, data)
        }
        return out
    }

    /// `night_social_summary` reads the first 200 ids it is given and leaves out the rest.
    static let maxNightsPerSocialRead = 200

    /// Liking a night you already like is a no-op, not an error.
    func likeNight(_ nightId: String) async throws {
        guard let uid = userId, SupabaseAPI.isServerNightId(nightId) else {
            throw Err.api("Couldn't save your like.")
        }
        _ = try await call("/rest/v1/night_likes", method: "POST",
                           params: ["on_conflict": "night_id,user_id"],
                           body: ["night_id": nightId, "user_id": uid],
                           prefer: "resolution=ignore-duplicates,return=minimal")
    }

    /// A night's comments, oldest first, each with its author's username.
    func fetchComments(nightId: String) async throws -> [SBNightComment] {
        guard isLoggedIn, SupabaseAPI.isServerNightId(nightId) else { return [] }
        // Newest page from the server, then flipped so the thread reads top to bottom.
        let data = try await call("/rest/v1/night_comments", params: [
            "night_id": "eq.\(nightId)",
            "select": SupabaseAPI.commentColumns,
            "order": "created_at.desc,id.desc",
            "limit": "\(SupabaseAPI.commentPageSize)"
        ])
        let newestFirst = try decode([SBNightComment].self, data)
        // A block made a moment ago: the server already hides these, this covers the gap.
        var comments = SupabaseAPI.removingBlocked(Array(newestFirst.reversed()), blocked: blockedIds,
                                                   id: { $0.userId })
        let people = await commentAuthors(comments.map { $0.userId })
        for i in comments.indices {
            let author = people[comments[i].userId.lowercased()]
            comments[i].username = author?.name
            comments[i].avatarURL = author?.avatar
        }
        return comments
    }

    static let kCommentSendIds = "lore.commentSendIds"

    /// Reads and changes the ids comments are being sent with (`CommentSendIds`), kept on this phone
    /// so a comment sent again after the app was closed is still the same comment.
    private func withCommentIds<T>(_ change: (inout CommentSendIds) -> T) -> T {
        commentIdLock.withLock {
            let ud = UserDefaults.standard
            var ids = ud.data(forKey: SupabaseAPI.kCommentSendIds)
                .flatMap { try? JSONDecoder().decode(CommentSendIds.self, from: $0) } ?? CommentSendIds()
            let result = change(&ids)
            if ids.isEmpty {
                ud.removeObject(forKey: SupabaseAPI.kCommentSendIds)
            } else if let data = try? JSONEncoder().encode(ids) {
                ud.set(data, forKey: SupabaseAPI.kCommentSendIds)
            }
            return result
        }
    }

    /// The comment turned out to be in the thread already: the same words sent again are a new one.
    func commentWasPosted(nightId: String, body: String) {
        guard let uid = userId else { return }
        withCommentIds { ids in
            ids.posted(ids.id(userId: uid, nightId: nightId, body: SupabaseAPI.clampedComment(body), now: Date()))
        }
    }

    /// Posts a comment as the signed-in user and returns the saved row. Sent again after a lost
    /// reply it is still one comment: it goes with an id made on this phone, and the server skips an
    /// id it has (20261222160000_resilience_idempotency_rpcs.sql).
    func addComment(nightId: String, body: String) async throws -> SBNightComment {
        let text = SupabaseAPI.clampedComment(body)
        guard let uid = userId, SupabaseAPI.isServerNightId(nightId), !text.isEmpty else {
            throw Err.api("Couldn't send your comment.")
        }
        let clientId = withCommentIds { $0.id(userId: uid, nightId: nightId, body: text, now: Date()) }
        let row: [String: Any] = ["night_id": nightId, "user_id": uid, "body": text]
        var rows: [SBNightComment]
        do {
            let data = try await call("/rest/v1/night_comments", method: "POST",
                                      params: ["select": SupabaseAPI.commentColumns, "on_conflict": "user_id,client_id"],
                                      body: row.merging(["client_id": clientId]) { $1 },
                                      prefer: "resolution=ignore-duplicates,return=representation")
            rows = try decode([SBNightComment].self, data)
            if rows.isEmpty {
                // An earlier try posted it.
                let there = try await call("/rest/v1/night_comments",
                                           params: ["select": SupabaseAPI.commentColumns,
                                                    "user_id": "eq.\(uid)", "client_id": "eq.\(clientId)"])
                rows = try decode([SBNightComment].self, there)
            }
        } catch let error as Err where error.isMissingColumn {
            // Before that migration: posted as it always was.
            let data = try await call("/rest/v1/night_comments", method: "POST",
                                      params: ["select": SupabaseAPI.commentColumns], body: row,
                                      prefer: "return=representation")
            rows = try decode([SBNightComment].self, data)
        }
        guard var comment = rows.first else { throw Err.api("Couldn't send your comment.") }
        withCommentIds { $0.posted(clientId) }
        comment.username = storedUsername
        return comment
    }

    /// Deletes your own comment, or any comment on a night you own.
    func deleteComment(id: String) async throws {
        let data = try await call("/rest/v1/night_comments", method: "DELETE",
                                  params: ["id": "eq.\(id)", "select": "id"],
                                  prefer: "return=representation")
        struct IdOnly: Decodable { let id: String }
        // Row level security turns a delete you aren't allowed to make into
        // "no rows deleted" rather than an error, so check something came back.
        let deleted = try decode([IdOnly].self, data)
        guard deleted.isEmpty else { return }
        // Or it was already gone: an earlier try deleted it and only its reply was lost.
        let left = try await call("/rest/v1/night_comments", params: ["id": "eq.\(id)", "select": "id"])
        if try !decode([IdOnly].self, left).isEmpty { throw Err.api("Couldn't delete that comment.") }
    }

    /// Names and photos keyed by lowercased user id. Comments carry no embed of their author
    /// (see the migration for why), so they are a second lookup, one for the whole thread.
    private func commentAuthors(_ userIds: [String]) async -> [String: (name: String, avatar: String?)] {
        var people: [String: (name: String, avatar: String?)] = [:]
        var missing = Set(userIds.map { $0.lowercased() })
        if let me = userId?.lowercased(), let mine = storedUsername, missing.remove(me) != nil {
            people[me] = (mine, nil)
        }
        struct AuthorRow: Decodable {
            let id: String
            let username: String?
            let avatarUrl: String?
            enum CodingKeys: String, CodingKey {
                case id, username
                case avatarUrl = "avatar_url"
            }
        }
        // `users` answers for everyone today. Once ben/rls-policies is applied it only
        // returns your own row and other people come from the `public_profiles` view,
        // so ask each in turn for whoever is still missing.
        for table in ["users", "public_profiles"] where !missing.isEmpty {
            guard let data = try? await call("/rest/v1/\(table)", params: [
                      "id": "in.(\(missing.joined(separator: ",")))",
                      "select": "id,username,avatar_url"
                  ]),
                  let rows = try? decode([AuthorRow].self, data) else { continue }
            for row in rows {
                guard let name = row.username else { continue }
                people[row.id.lowercased()] = (name, row.avatarUrl)
                missing.remove(row.id.lowercased())
            }
        }
        return people
    }
}

// MARK: - Hall of Fame and reactions
//
// Backed by supabase/migrations/20261219200000_hall_of_fame_reactions.sql (NOT APPLIED yet):
// `nights.hall_of_fame_at`, `night_hall_of_fame(p_night_ids)` and `night_likes.kind`. Until it is
// applied every read here answers "nothing" and every write says so (`.notOnServer`), so the app
// keeps your marks on your phone and saves reactions as plain likes.

/// What a Hall of Fame write did.
enum HallOfFameWrite: Equatable {
    /// The server has it.
    case saved
    /// The server has no such column yet, or the night isn't on the server yet: keep it on the
    /// phone and try again later.
    case notOnServer
    /// That year is already full on the server (`hall_of_fame_full`).
    case full
}

/// One `night_hall_of_fame` row.
struct SBHallOfFameRow: Decodable, Equatable {
    let nightId: String
    let userId: String
    let username: String?
    let displayName: String?
    let avatarUrl: String?
    enum CodingKeys: String, CodingKey {
        case nightId = "night_id"
        case userId = "user_id"
        case username
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
    }

    /// First name, else username. Empty when neither can be read.
    var shownName: String {
        let display = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let first = display.split(separator: " ").first { return String(first) }
        return username ?? ""
    }
}

/// One of someone's Hall of Fame nights, as `fetchHallOfFame(userId:)` reads it.
struct SBHallOfFameNight: Decodable, Equatable {
    let id: String
    let date: String
    let title: String
    var mark: HallOfFameMark { HallOfFameMark(nightId: id, day: date) }
}

/// One `night_likes` row with its kind.
struct SBReactionRow: Decodable {
    let nightId: String
    let userId: String
    let kind: String?
    enum CodingKeys: String, CodingKey {
        case nightId = "night_id"
        case userId = "user_id"
        case kind
    }
}

extension SupabaseAPI {
    /// The signed-in user's marked nights: id and day. Nil while the column isn't on the server.
    func fetchMyHallOfFame() async -> [HallOfFameMark]? {
        guard let uid = userId else { return nil }
        return await fetchHallOfFame(userId: uid)?.map(\.mark)
    }

    /// Someone's marked nights that you can read (row level security on nights decides), newest
    /// night first. Nil while the column isn't on the server or the answer can't be read.
    func fetchHallOfFame(userId id: String) async -> [SBHallOfFameNight]? {
        guard isLoggedIn, SupabaseAPI.isUUID(id), !isBlocked(id) else { return nil }
        guard let data = try? await call("/rest/v1/nights", params: [
            "user_id": "eq.\(id)", "hall_of_fame_at": "not.is.null",
            "select": "id,date,title", "order": "date.desc,id.desc", "limit": "200",
        ]) else { return nil }
        return try? decode([SBHallOfFameNight].self, data)
    }

    /// Which of these nights their owners put in their Hall of Fame (lowercased ids). Nil when it
    /// couldn't be read (offline, or the column isn't on the server yet).
    func fetchHallOfFameFlags(nightIds: [String]) async -> Set<String>? {
        let ids = Array(Set(nightIds.filter { SupabaseAPI.isServerNightId($0) }.map { $0.lowercased() })).sorted()
        guard isLoggedIn, !ids.isEmpty else { return [] }
        struct Row: Decodable { let id: String }
        var out = Set<String>()
        for start in stride(from: 0, to: ids.count, by: 60) {
            let chunk = ids[start..<min(start + 60, ids.count)]
            guard let data = try? await call("/rest/v1/nights", params: [
                "id": "in.(\(chunk.joined(separator: ",")))", "hall_of_fame_at": "not.is.null", "select": "id",
            ]), let rows = try? decode([Row].self, data) else { return nil }
            for row in rows { out.insert(row.id.lowercased()) }
        }
        return out
    }

    /// Who put their side of each night in their Hall of Fame (`night_hall_of_fame`), keyed by
    /// lowercased night id. Nil when it couldn't be read (offline, or not on the server yet).
    func fetchHallOfFamePeople(nightIds: [String]) async -> [String: [HallOfFamePerson]]? {
        let ids = Array(Set(nightIds.filter { SupabaseAPI.isServerNightId($0) }.map { $0.lowercased() })).sorted()
        guard isLoggedIn, !ids.isEmpty else { return [:] }
        var out: [String: [HallOfFamePerson]] = [:]
        for start in stride(from: 0, to: ids.count, by: 60) {
            let chunk = Array(ids[start..<min(start + 60, ids.count)])
            guard let data = try? await call("/rest/v1/rpc/night_hall_of_fame", method: "POST",
                                             body: ["p_night_ids": chunk]),
                  let rows = try? decode([SBHallOfFameRow].self, data) else { return nil }
            for row in rows where !isBlocked(row.userId) {
                out[row.nightId.lowercased(), default: []].append(
                    HallOfFamePerson(userId: row.userId, name: row.shownName, avatarURL: row.avatarUrl))
            }
        }
        return out
    }

    /// Puts your night in your Hall of Fame, or takes it out. The server stamps the time and
    /// checks the yearly limit; row level security lets this touch only your own night.
    func setHallOfFame(nightId: String, _ on: Bool) async throws -> HallOfFameWrite {
        guard userId != nil else { throw Err.api("Not signed in.") }
        guard SupabaseAPI.isServerNightId(nightId) else { return .notOnServer }
        do {
            // The server ignores the time sent and stamps its own.
            let value: Any = on ? (ISO8601DateFormatter().string(from: Date()) as Any) : (NSNull() as Any)
            let data = try await call("/rest/v1/nights", method: "PATCH", params: ["id": "eq.\(nightId)", "select": "id"],
                                      body: ["hall_of_fame_at": value], prefer: "return=representation")
            struct Row: Decodable { let id: String }
            // No row: the night hasn't reached the server yet.
            return ((try? decode([Row].self, data)) ?? []).isEmpty ? .notOnServer : .saved
        } catch let error as Err where error.isMissingColumn {
            return .notOnServer
        } catch let error as Err {
            if case .http(_, let code, let message) = error,
               code == "P0001" || message.contains("hall_of_fame_full") { return .full }
            throw error
        }
    }

    /// Everyone's reaction to these nights that you can read, newest first. A server without
    /// `night_likes.kind` yet answers with plain likes, which are supernovas.
    /// Nil when the answer couldn't be read (the cards keep what they show).
    func fetchReactions(nightIds: [String]) async -> [String: [NightReaction]]? {
        let ids = Array(Set(nightIds.filter { SupabaseAPI.isServerNightId($0) }.map { $0.lowercased() })).sorted()
        guard isLoggedIn, !ids.isEmpty else { return nil }
        var rows: [SBReactionRow] = []
        for start in stride(from: 0, to: ids.count, by: 60) {
            let chunk = ids[start..<min(start + 60, ids.count)]
            var params = ["night_id": "in.(\(chunk.joined(separator: ",")))", "select": "night_id,user_id,kind",
                          "order": "created_at.desc", "limit": "600"]
            var data: Data?
            do {
                data = try await call("/rest/v1/night_likes", params: params)
            } catch let error as Err where error.isMissingColumn {
                // Only then: after a timeout or a busy server, everyone's star would turn into a supernova.
                params["select"] = "night_id,user_id"
                data = try? await call("/rest/v1/night_likes", params: params)
            } catch {}
            guard let data, let page = try? decode([SBReactionRow].self, data) else { return nil }
            rows += page.filter { !isBlocked($0.userId) }
        }
        let profiles = await reactionProfiles(Set(rows.map { $0.userId.lowercased() }))
        var out: [String: [NightReaction]] = [:]
        for row in rows {
            let p = profiles[row.userId.lowercased()]
            out[row.nightId.lowercased(), default: []].append(
                NightReaction(userId: row.userId, name: p?.name ?? "", avatarURL: p?.avatar,
                              kind: ReactionKind(server: row.kind)))
        }
        return out
    }

    /// First names (else usernames) and avatars from `public_profiles`.
    private func reactionProfiles(_ ids: Set<String>) async -> [String: (name: String, avatar: String?)] {
        var out: [String: (name: String, avatar: String?)] = [:]
        // In parts: a popular page's worth of people made a URL too long to send.
        for (_, row) in await publicProfiles(ids: Array(ids)) {
            let first = row.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: " ").first.map(String.init)
            out[row.id.lowercased()] = (first ?? row.username, row.avatarUrl)
        }
        return out
    }

    /// Saves your reaction (nil takes it back), and says which one the server has now. One that hasn't
    /// had 20261229172000_star_reactions.sql takes only the old kinds, so a new star is saved as
    /// `ReactionKind.standIn`.
    @discardableResult
    func setReaction(nightId: String, _ kind: ReactionKind?) async throws -> ReactionKind? {
        do {
            return try await saveReaction(nightId: nightId, kind)
        } catch let error as Err where error.isUnknownValue && kind != nil && kind != .standIn {
            return try await saveReaction(nightId: nightId, .standIn)
        }
    }

    /// One per person per night. `set_reaction` swaps the old one for the new one in one go, so a
    /// connection that drops never leaves you with neither
    /// (20261222160000_resilience_idempotency_rpcs.sql). A server without it takes two requests, the
    /// old row first, and one without `night_likes.kind` saves a plain like.
    private func saveReaction(nightId: String, _ kind: ReactionKind?) async throws -> ReactionKind? {
        guard let uid = userId, SupabaseAPI.isServerNightId(nightId) else {
            throw Err.api(Reactions.saveFailed)
        }
        var swap: [String: Any] = ["p_night_id": nightId, "p_kind": NSNull()]
        if let kind { swap["p_kind"] = kind.saved }
        do {
            _ = try await call("/rest/v1/rpc/set_reaction", method: "POST", body: swap)
            return kind
        } catch let error as Err where error.isMissingFunction {
            // The two requests, below.
        }
        _ = try await call("/rest/v1/night_likes", method: "DELETE",
                           params: ["night_id": "eq.\(nightId)", "user_id": "eq.\(uid)"])
        guard let kind else { return nil }
        do {
            _ = try await call("/rest/v1/night_likes", method: "POST",
                               params: ["on_conflict": "night_id,user_id"],
                               body: ["night_id": nightId, "user_id": uid, "kind": kind.saved],
                               prefer: "resolution=ignore-duplicates,return=minimal")
            return kind
        } catch let error as Err where error.isMissingColumn {
            try await likeNight(nightId)
            return .standIn
        }
    }
}
