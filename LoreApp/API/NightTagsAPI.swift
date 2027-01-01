import Foundation
import LoreCore

/// Who was there: tags, people without Lore, claimed invites, leaving and rejoining.
protocol NightTagsAPI: AnyObject {
    func leaveNight(id: String) async throws
    func rejoinNight(id: String) async throws -> Bool
    func leftNights() async throws -> [LeftNightRow]
    func sendNightTags(_ tags: [PendingNightTag], nightId: String, taggedBy uid: String,
                       stopsOnServer known: Set<String>?) async -> NightTagSendResult
    func addStopTags(_ tags: [(userId: String, sortOrder: Int)], nightId: String) async -> String?
    func addNightTags(friendIds: [String], nightId: String) async -> String?
    func addNewNightTags(friendIds: [String], nightId: String) async -> String?
    func fetchWhoWasThereSuggestions(with ids: [String], limit: Int) async throws -> [WhoWasThereSuggestion]
    func fetchTaggableFriends() async throws -> [SBFriend]
    func fetchNightTags(nightIds: [String]) async throws -> [String: [NightTag]]
    func fetchMyNightTags() async throws -> [AddedNightTag]
    func fetchNightsYoureOn() async throws -> [NightYoureOn]
    func createPendingNightTag(nightId: String, displayName: String, phoneHash: String?) async throws -> String
    func deletePendingNightTag(token: String) async
    func fetchPendingNightTags(nightId: String) async -> [SBPendingNightTag]
    func claimPendingNightTag(token: String) async throws -> NightClaimStatus
    func claimPendingNightTagsByPhone() async throws -> [String?]
    func fetchClaimedNightInvites() async -> [ClaimedNightInvite]
    func removeNightTag(nightId: String, friendId: String) async throws
    func removeStopTag(nightId: String, stopId: String, friendId: String) async throws
    func removeNightTags(nightId: String, friendIds: [String]) async throws
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension NightTagsAPI {
    func sendNightTags(_ tags: [PendingNightTag], nightId: String,
                       taggedBy uid: String) async -> NightTagSendResult {
        await sendNightTags(tags, nightId: nightId, taggedBy: uid, stopsOnServer: nil)
    }
    func fetchWhoWasThereSuggestions(with ids: [String]) async throws -> [WhoWasThereSuggestion] {
        try await fetchWhoWasThereSuggestions(with: ids, limit: 12)
    }
}

extension SupabaseAPI: NightTagsAPI {}

extension SupabaseAPI {
    func leaveNight(id: String) async throws {
        _ = try await call("/rest/v1/rpc/leave_night", method: "POST", body: ["p_night_id": id])
    }

    func rejoinNight(id: String) async throws -> Bool {
        let data = try await call("/rest/v1/rpc/rejoin_night", method: "POST", body: ["p_night_id": id])
        return try decode(Bool.self, data)
    }

    private struct SBLeftNight: Decodable {
        let nightId: String
        let copyId: String?
        enum CodingKeys: String, CodingKey {
            case nightId = "night_id"
            case copyId = "copy_id"
        }
    }

    func leftNights() async throws -> [LeftNightRow] {
        guard isLoggedIn else { return [] }
        let data = try await call("/rest/v1/rpc/my_left_nights", method: "POST", body: [String: Any]())
        return try decode([SBLeftNight].self, data).map { LeftNightRow(nightId: $0.nightId, copyId: $0.copyId) }
    }

    // MARK: Nights + Stops

    /// Inserts friend tags on a night. Returns a line to show when they didn't reach the server
    /// (nil when they did, or there was nothing to send). Doesn't throw: the night itself already
    /// saved, so a tag failure mustn't read as a failed night.
    private func insertNightTags(_ tags: [PendingNightTag], nightId: String, taggedBy uid: String) async -> String? {
        await sendNightTags(tags, nightId: nightId, taggedBy: uid).failureLine
    }

    /// Sends friend tags on a night that is on the server, and says what is left of them.
    ///
    /// - A tag that names its stop by id goes to that stop, never to whatever sits at its old
    ///   place (#119), and only once the stop is on the server: `stopsOnServer` when the caller
    ///   knows (`syncNight` passes the stops it just saved), else the server's list. A tag whose
    ///   stop isn't there yet isn't sent, isn't a failure, and is in `left`, to follow the stop.
    /// - A tag that didn't save is in `left` too, with the banner line in `failureLine`. The
    ///   caller keeps `left` (the night outbox), so a failed tag is sent again, never lost.
    /// - A 23505 means the tag is already there (night, person and stop are unique): saved.
    func sendNightTags(_ tags: [PendingNightTag], nightId: String, taggedBy uid: String,
                       stopsOnServer known: Set<String>? = nil) async -> NightTagSendResult {
        guard !tags.isEmpty else { return NightTagSendResult() }
        // `night_tags.night_id` is a uuid. IDGen's "id1001" nights can't be
        // referenced, so their tags stay on the local night only.
        guard SupabaseAPI.isUUID(nightId) else { return NightTagSendResult() }
        var stopIds: [Int: String] = [:]
        var onServer = known.map { Set($0.map { $0.lowercased() }) }
        let needsPlaces = tags.contains { $0.stopIndex != nil && !Self.knowsStop($0) }
        let needsStops = onServer == nil && tags.contains(where: Self.knowsStop)
        if needsPlaces || needsStops {
            do {
                let serverStops = try await stopRows(nightId: nightId)
                for r in serverStops { if let i = r.sortOrder { stopIds[i] = r.id } }
                if onServer == nil { onServer = Set(serverStops.map { $0.id.lowercased() }) }
            } catch {
                return NightTagSendResult(failureLine: nightTagsFailedMessage(count: tags.count,
                                                                              reason: plainMessage(error, fallback: "Try again.")),
                                          left: tags)
            }
        }
        var seen = Set<String>()
        var rows: [[String: Any]] = []
        var rowTags: [PendingNightTag] = []
        var waiting: [PendingNightTag] = []
        // The server skips a tag across a block; not sending it keeps the request honest.
        for t in tags where !isBlocked(t.taggedUserId) {
            var stopId: String? = nil
            if let sid = t.stopId, Self.knowsStop(t) {
                // Its stop isn't on the server yet: it waits for it, and is no failure.
                guard onServer?.contains(sid.lowercased()) ?? false else { waiting.append(t); continue }
                // The stop's own id: never looked up by position, which may be older on the server.
                stopId = sid
            } else if let i = t.stopIndex {
                guard let sid = stopIds[i] else { continue }   // that stop never reached the server
                stopId = sid
            }
            guard seen.insert("\(t.taggedUserId)|\(stopId ?? "")").inserted else { continue }
            // Same keys on every row (stop_id null for the whole night): PostgREST
            // wants uniform objects in a bulk insert.
            var row: [String: Any] = ["night_id": nightId, "tagged_user_id": t.taggedUserId, "tagged_by": uid]
            if let sid = stopId { row["stop_id"] = sid } else { row["stop_id"] = NSNull() }
            rows.append(row)
            rowTags.append(t)
        }
        guard !rows.isEmpty else { return NightTagSendResult(left: waiting) }
        do {
            _ = try await call("/rest/v1/night_tags", method: "POST", body: rows, prefer: "return=minimal")
            return NightTagSendResult(left: waiting)
        } catch let error as Err where (error.isUniqueViolation || error.isMissingReference) && rows.count > 1 {
            // Sent again after a try whose reply was lost: some of these tags are already there
            // (night, person and stop are unique), and Postgres refuses the whole batch for them.
            // One at a time, a 23505 counts as saved. One person who deleted their account refuses
            // the batch the same way (23503), and kept everyone else's tag from ever saving.
            var failed: [PendingNightTag] = []
            var reason = ""
            for (row, t) in zip(rows, rowTags) {
                do {
                    _ = try await call("/rest/v1/night_tags", method: "POST", body: [row], prefer: "return=minimal")
                } catch let e as Err where e.isUniqueViolation || e.isTaggedAccountGone {
                    continue
                } catch {
                    failed.append(t)
                    reason = plainMessage(error, fallback: "Try again.")
                }
            }
            return NightTagSendResult(failureLine: failed.isEmpty ? nil : nightTagsFailedMessage(count: failed.count, reason: reason),
                                      left: failed + waiting)
        } catch let error as Err where error.isUniqueViolation || error.isTaggedAccountGone {
            return NightTagSendResult(left: waiting)   // the one tag is already there, or can't be
        } catch {
            return NightTagSendResult(failureLine: nightTagsFailedMessage(count: rows.count,
                                                                          reason: plainMessage(error, fallback: "Try again.")),
                                      left: rowTags + waiting)
        }
    }

    /// The tag names its stop by an id the server can have (a UUID made on the phone).
    static func knowsStop(_ t: PendingNightTag) -> Bool {
        t.stopId.map(isUUID) ?? false
    }

    /// Who was at which stop: `night_tags` rows with `stop_id` set, one per person per stop
    /// (`sortOrder` is the stop's place in the night). Someone with any stop-level tag on a night
    /// was at only those stops. Returns a line to show when they didn't reach the server.
    func addStopTags(_ tags: [(userId: String, sortOrder: Int)], nightId: String) async -> String? {
        guard !tags.isEmpty else { return nil }
        guard let uid = userId else { return nightTagsFailedMessage(count: tags.count, reason: "Not signed in.") }
        return await insertNightTags(tags.map { PendingNightTag(taggedUserId: $0.userId, stopIndex: $0.sortOrder) },
                                     nightId: nightId, taggedBy: uid)
    }

    /// Tags friends on the whole night after it's saved ("Who was there?" after the reveal).
    /// Returns a line to show when the tags didn't reach the server.
    func addNightTags(friendIds: [String], nightId: String) async -> String? {
        guard !friendIds.isEmpty else { return nil }
        guard let uid = userId else { return nightTagsFailedMessage(count: friendIds.count, reason: "Not signed in.") }
        return await insertNightTags(friendIds.map { PendingNightTag(taggedUserId: $0, stopIndex: nil) },
                                     nightId: nightId, taggedBy: uid)
    }

    /// Who was there on a night just logged: as `addNightTags`, but a tag that didn't save is
    /// kept (`NightTagQueue.keepLeft`) for `AppModel` to put in the night's outbox record, which
    /// sends it again with the backoff, so it is never lost.
    func addNewNightTags(friendIds: [String], nightId: String) async -> String? {
        guard !friendIds.isEmpty else { return nil }
        guard let uid = userId else { return nightTagsFailedMessage(count: friendIds.count, reason: "Not signed in.") }
        let sent = await sendNightTags(friendIds.map { PendingNightTag(taggedUserId: $0, stopIndex: nil) },
                                       nightId: nightId, taggedBy: uid)
        NightTagQueue.shared.keepLeft(sent.left, nightId: nightId)
        return sent.failureLine
    }

    /// "Who was there?" suggestions from `who_was_there_suggestions`: people you often go out
    /// with ("Out 6×"), then people usually out with anyone in `with` ("with Sam"), then mutual
    /// follows ("Mutual"). Only people you follow; never blocked; never anyone in `with`.
    /// Ids that aren't server ids (typed names) are not sent. Empty until the migration is
    /// applied.
    func fetchWhoWasThereSuggestions(with ids: [String], limit: Int = 12) async throws -> [WhoWasThereSuggestion] {
        guard isLoggedIn else { return [] }
        var seen = Set<String>()
        let withIds = ids.filter { SupabaseAPI.isUUID($0) && seen.insert($0.lowercased()).inserted }
        do {
            let data = try await call("/rest/v1/rpc/who_was_there_suggestions", method: "POST",
                                      body: ["p_with": withIds, "p_limit": min(max(limit, 1), 50)] as [String: Any])
            return try decode([WhoWasThereSuggestion].self, data)
                .filter { !isBlocked($0.userId) && !seen.contains($0.userId.lowercased()) }
        } catch let error as Err where error.isMissingFunction {
            return []
        }
    }

    // MARK: Friend tags

    /// Where the tag picker reads other people's names. Not `users`: its RLS only returns your
    /// own row, so reading friends from it gave the picker an empty list.
    static let taggableFriendsTable = "public_profiles"

    /// Accounts the signed-in user follows, for the tag picker: `follows`
    /// first, then those users. Never the whole users table.
    func fetchTaggableFriends() async throws -> [SBFriend] {
        let ids = try await fetchFollowedIds()
        var friends: [SBFriend] = []
        // In chunks so a long follow list can't overflow the URL. Other people's names come
        // from `public_profiles`: `users` only returns your own row since RLS is on.
        for start in stride(from: 0, to: ids.count, by: 100) {
            let chunk = ids[start..<min(start + 100, ids.count)]
            let data = try await call("/rest/v1/\(SupabaseAPI.taggableFriendsTable)", params: [
                "id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,username,display_name,avatar_url"
            ])
            friends += try decode([SBFriend].self, data)
        }
        friends = SupabaseAPI.removingBlocked(friends, blocked: blockedIds, id: { $0.id })
        return friends.sorted { $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending }
    }

    /// Friend tags on these nights, keyed by night id. A request of its own,
    /// never part of `fetchFeed`. Ids that aren't uuids can't have server tags
    /// and are skipped. Throws `Err.missingTable` until night_tags exists.
    func fetchNightTags(nightIds: [String]) async throws -> [String: [NightTag]] {
        let ids = nightIds.filter(SupabaseAPI.isUUID)
        guard !ids.isEmpty else { return [:] }
        var rows: [SBNightTagRow] = []
        // In chunks, as the friends above: a whole library's ids made a URL too long to send.
        for chunk in chunked(ids, size: 100) {
            rows += try await callForAllRows(SBNightTagRow.self, "/rest/v1/night_tags", params: [
                "night_id": "in.(\(chunk.joined(separator: ",")))",
                "select": "night_id,stop_id,tagged_user_id,tagged:users!night_tags_tagged_user_id_fkey(id,username,display_name,avatar_url)"
            ], order: "created_at.asc,id.asc")
        }
        // The `users` embed only names you (`users_select_own`), so everyone else tagged came
        // back without a name and was dropped: a friend tagged from another phone, or someone
        // who joined from your invite link, never showed on your night or in Your people.
        let unnamed = Array(Set(rows.filter { $0.tagged == nil }.compactMap { $0.taggedUserId?.lowercased() }))
        if !unnamed.isEmpty {
            let profiles = await publicProfiles(ids: unnamed)
            for i in rows.indices where rows[i].tagged == nil {
                guard let p = rows[i].taggedUserId.flatMap({ profiles[$0.lowercased()] }) else { continue }
                rows[i].tagged = SBFriend(id: p.id, username: p.username, displayName: p.displayName,
                                          avatarUrl: p.avatarUrl)
            }
        }
        var out: [String: [NightTag]] = [:]
        for row in rows {
            guard let friend = row.tagged, !isBlocked(friend.id) else { continue }
            out[row.nightId, default: []].append(NightTag(friend: friend, stopId: row.stopId))
        }
        return out
    }

    /// The nights you've been tagged on, newest tag first (at most 50), for "Noah added you to a
    /// night" (`AddedNightPresenter`). Your own tags on your own nights come back too; the caller
    /// skips them.
    func fetchMyNightTags() async throws -> [AddedNightTag] {
        guard isLoggedIn, let me = userId, SupabaseAPI.isUUID(me) else { return [] }
        let data = try await call("/rest/v1/night_tags", params: [
            "tagged_user_id": "eq.\(me)",
            "select": "night_id,tagged_by",
            "order": "created_at.desc",
            "limit": "50"
        ])
        return try decode([AddedNightTag].self, data)
    }

    /// Every night someone else has you on, newest tag first, for Settings' "Nights you're on". One you
    /// can't open (a private account you don't follow) comes with no title: only your tag is yours to
    /// read, and its owner made it.
    func fetchNightsYoureOn() async throws -> [NightYoureOn] {
        guard isLoggedIn, let me = userId, SupabaseAPI.isUUID(me) else { return [] }
        struct Row: Decodable {
            struct Night: Decodable { let title: String?; let date: String? }
            let night_id: String
            let tagged_by: String
            let nights: Night?
        }
        let rows = try await callForAllRows(Row.self, "/rest/v1/night_tags", params: [
            "tagged_user_id": "eq.\(me)", "tagged_by": "neq.\(me)", "select": "night_id,tagged_by,nights(title,date)"
        ], order: "created_at.desc,id.asc")
        // One row a night, however many stops you're on. No names is no reason to hide the way off.
        var seen = Set<String>()
        let nights = rows.filter { seen.insert($0.night_id).inserted }
        let owners = (try? await fetchPlanJoiners(ids: nights.map(\.tagged_by))) ?? []
        let names = Dictionary(owners.map { ($0.id.lowercased(), firstNameOrUsername($0)) }, uniquingKeysWith: { a, _ in a })
        return nights.map {
            NightYoureOn(id: $0.night_id, title: $0.nights?.title, date: $0.nights?.date,
                         owner: names[$0.tagged_by.lowercased()])
        }
    }
}

// MARK: - Pending night tags (20261212190000_pending_night_tags.sql)

/// One of your own `pending_night_tags` rows: someone you added to a night who hasn't joined yet.
struct SBPendingNightTag: Decodable, Equatable {
    let displayName: String
    let token: String
    var expiresAt: String? = nil
    enum CodingKeys: String, CodingKey {
        case token
        case displayName = "display_name"
        case expiresAt = "expires_at"
    }
}

/// `claim_pending_night_tag`'s one row.
struct SBNightClaim: Decodable, Equatable {
    let status: String
    let nightId: String?
    let nightTitle: String?
    enum CodingKeys: String, CodingKey {
        case status
        case nightId = "night_id"
        case nightTitle = "night_title"
    }
}

/// One night `claim_pending_night_tags_by_phone` claimed.
struct SBNightClaimedByPhone: Decodable, Equatable {
    let nightId: String?
    let nightTitle: String?
    enum CodingKeys: String, CodingKey {
        case nightId = "night_id"
        case nightTitle = "night_title"
    }
}

extension SupabaseAPI {
    /// Adds someone who isn't on Lore to one of your nights and returns their claim token. The
    /// server makes the token (the app can't choose one). `phoneHash` is `PhoneHash.sha256Hex`
    /// of their E.164 number, never the number. Throws `Err.missingTable` until the migration
    /// is applied; callers then send the plain invite link.
    func createPendingNightTag(nightId: String, displayName: String, phoneHash: String?) async throws -> String {
        // No invite is ever made for an Only me night, wherever it is asked for.
        let isHidden = await MainActor.run { OwnNightVisibility.shared.hidesSharing(nightId) }
        guard !isHidden else { throw Err.api("An Only me night can't invite anyone.") }
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        var body: [String: Any] = ["night_id": nightId, "display_name": displayName]
        if let phoneHash { body["phone_hash"] = phoneHash }
        let data = try await call("/rest/v1/pending_night_tags", method: "POST",
                                  params: ["select": "display_name,token"], body: body,
                                  prefer: "return=representation")
        guard let raw = try decode([SBPendingNightTag].self, data).first?.token,
              let token = Invite.normalizedClaimToken(raw) else {
            throw Err.api("Couldn't make an invite link. Try again.")
        }
        return token
    }

    /// Takes someone off a night before they joined. Best effort: a row left behind expires.
    func deletePendingNightTag(token: String) async {
        guard isLoggedIn, let t = Invite.normalizedClaimToken(token) else { return }
        _ = try? await call("/rest/v1/pending_night_tags", method: "DELETE",
                            params: ["token": "eq.\(t)"], prefer: "return=minimal")
    }

    /// People you added to this night who haven't joined yet (unclaimed), oldest first. Empty
    /// when there are none, on any error, or before the migration is applied.
    func fetchPendingNightTags(nightId: String) async -> [SBPendingNightTag] {
        guard isLoggedIn, SupabaseAPI.isUUID(nightId) else { return [] }
        do {
            let data = try await call("/rest/v1/pending_night_tags",
                                      params: ["night_id": "eq.\(nightId)", "claimed_at": "is.null",
                                               "select": "display_name,token,expires_at",
                                               "order": "created_at.asc"])
            let now = Date()
            return try decode([SBPendingNightTag].self, data).filter { row in
                guard let s = row.expiresAt, let d = Self.parseTimestamp(s) else { return true }
                return d > now
            }
        } catch {
            return []
        }
    }

    /// Claims an invite link's night for the signed-in user. Throws `Err.isMissingFunction`
    /// until the migration is applied (the caller keeps the token for later).
    func claimPendingNightTag(token: String) async throws -> NightClaimStatus {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        guard let t = Invite.normalizedClaimToken(token) else { return .refused }
        let data = try await call("/rest/v1/rpc/claim_pending_night_tag", method: "POST", body: ["token": t])
        guard let row = try decode([SBNightClaim].self, data).first else { return .refused }
        return nightClaimStatus(status: row.status, nightTitle: row.nightTitle, nightId: row.nightId)
    }

    /// Claims every night this account was added to by phone number, when its number is verified
    /// (`claim_pending_night_tags_by_phone`): the server reads the number itself, so nothing is
    /// sent. One title per night claimed (nil when the night isn't public); empty for none.
    /// Throws `Err.isMissingFunction` until the migration is applied.
    func claimPendingNightTagsByPhone() async throws -> [String?] {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        let data = try await call("/rest/v1/rpc/claim_pending_night_tags_by_phone", method: "POST",
                                  body: [String: String]())
        return try decode([SBNightClaimedByPhone].self, data).map(\.nightTitle)
    }

    /// Postgres timestamptz text ("2027-01-11T18:00:00.123456+00:00") as a Date.
    static func parseTimestamp(_ s: String) -> Date? {
        supabaseDate(s)
    }
}

// MARK: - Name-only people: joined from your links, and undoing a link

/// One of your own `pending_night_tags` rows that someone claimed (RLS: only the inviter reads
/// their rows).
struct SBClaimedPendingNightTag: Decodable, Equatable {
    let id: String
    let nightId: String
    let displayName: String
    let claimedBy: String?
    enum CodingKeys: String, CodingKey {
        case id
        case nightId = "night_id"
        case displayName = "display_name"
        case claimedBy = "claimed_by"
    }
}

extension SupabaseAPI {
    /// The people who joined from your night links: your own claimed rows, newest first. Read
    /// only from your own rows; nothing about anyone else's nights or contacts. Empty on any error.
    func fetchClaimedNightInvites() async -> [ClaimedNightInvite] {
        guard isLoggedIn else { return [] }
        do {
            let data = try await call("/rest/v1/pending_night_tags",
                                      params: ["claimed_at": "not.is.null",
                                               "select": "id,night_id,display_name,claimed_by",
                                               "order": "claimed_at.desc", "limit": "50"])
            return try decode([SBClaimedPendingNightTag].self, data).compactMap { row in
                guard let by = row.claimedBy, !isBlocked(by) else { return nil }
                return ClaimedNightInvite(id: row.id, nightId: row.nightId, displayName: row.displayName, claimedBy: by)
            }
        } catch {
            return []
        }
    }

    /// Takes one account's whole-night tag off one of your nights (Undo after a link).
    func removeNightTag(nightId: String, friendId: String) async throws {
        guard SupabaseAPI.isUUID(nightId) else { return }
        _ = try await call("/rest/v1/night_tags", method: "DELETE",
                           params: ["night_id": "eq.\(nightId)", "tagged_user_id": "eq.\(friendId)",
                                    "stop_id": "is.null"],
                           prefer: "return=minimal")
    }

    /// Takes a friend's tag off one stop. Their tags on the night's other stops stay.
    func removeStopTag(nightId: String, stopId: String, friendId: String) async throws {
        _ = try await call("/rest/v1/night_tags", method: "DELETE",
                           params: ["night_id": "eq.\(nightId)", "tagged_user_id": "eq.\(friendId)", "stop_id": "eq.\(stopId)"],
                           prefer: "return=minimal")
    }

    /// Takes these friends off one of your nights altogether, tags on its stops included ("Who was
    /// there?" saved them, then they were taken off). Fine to send twice: a tag already gone is no
    /// error. The server only lets you drop tags you made (`night_tags_delete`).
    func removeNightTags(nightId: String, friendIds: [String]) async throws {
        let ids = friendIds.filter(SupabaseAPI.isUUID)
        guard SupabaseAPI.isUUID(nightId), !ids.isEmpty else { return }
        _ = try await call("/rest/v1/night_tags", method: "DELETE",
                           params: ["night_id": "eq.\(nightId)",
                                    "tagged_user_id": "in.(\(ids.joined(separator: ",")))"],
                           prefer: "return=minimal")
    }
}
