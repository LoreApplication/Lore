import Foundation
import LoreCore

/// One night, several people: comparing, linked copies, share links, asks and takes.
protocol SharedNightsAPI: AnyObject {
    func compareNight(nightId: String) async throws -> [SBCompareRow]
    func fetchSharedNight(nightId: String) async throws -> SharedNightPayload?
    func addStopToMyNight(sourceStopId: String, myNightId: String?) async throws -> AddedToMyNight?
    func setStopPeople(stopId: String, people: [String]) async throws -> [String]?
    func placesOthersSay(nightId: String) async throws -> [PlaceSaid]
    func linkedStops(nightId: String) async throws -> [String: String]
    @discardableResult
    func linkMyNight(nightId: String) async -> Int
    func leaveSharedNight(nightId: String) async throws -> Int?
    func nightShareToken(nightId: String, via: NightShareLink.Via) async throws -> String?
    func askToJoinNight(shareToken: String) async throws -> NightAskRules.AskResult
    func fetchActivityNights(_ column: String, in ids: [String], since: Date) async throws -> [SBNight]
    func fetchAskableNights(_ nightIds: [String]) async throws -> Set<String>
    func askOnFriendsNight(_ nightId: String) async throws -> NightAskRules.AskResult
    func fetchMyNightAsks() async throws -> [NightAsk]
    func answerNightAsk(id: String, add: Bool) async throws -> NightAskRules.AnswerResult
    func fetchNightTakes(nightId: String) async throws -> NightTakesAnswer
    func fetchNightFavorite(nightId: String, withText: String?, rows known: [SBCompareRow]?) async -> NightFavorite?
    func addNightTake(nightId: String, gut: ClipGut, favoriteStop: String?) async throws -> ClipTakeResult
    func fetchTaggedNightRows() async throws -> [TaggedNightRow]
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension SharedNightsAPI {
    func addStopToMyNight(sourceStopId: String) async throws -> AddedToMyNight? {
        try await addStopToMyNight(sourceStopId: sourceStopId, myNightId: nil)
    }
    func fetchNightFavorite(nightId: String, withText: String?) async -> NightFavorite? {
        await fetchNightFavorite(nightId: nightId, withText: withText, rows: nil)
    }
}

extension SupabaseAPI: SharedNightsAPI {}

extension SupabaseAPI {
    /// Everyone who ranked a shared night: the owner's row and each tagged friend's linked copy.
    /// Pass the original night's id. Empty for local-only ids.
    func compareNight(nightId: String) async throws -> [SBCompareRow] {
        guard SupabaseAPI.isUUID(nightId) else { return [] }
        let data = try await call("/rest/v1/rpc/compare_night", method: "POST", body: ["p_night_id": nightId])
        return try decode([SBCompareRow].self, data)
    }
}

// MARK: - Overlapping nights
//
// supabase/migrations/20261212210000_overlapping_nights.sql (not applied yet; behind the
// overlapping-nights flag). Every wrapper answers nil while the server has no such function
// (Err.isMissingFunction), so the app keeps today's behaviour until Ben applies it.
extension SupabaseAPI {
    /// The shared view of a night (`shared_night`): people, link-group rows and lanes, as the
    /// signed-in user may see them. Nil when the function isn't on the server yet, and when the
    /// night is missing or not readable (the server answers null for both).
    func fetchSharedNight(nightId: String) async throws -> SharedNightPayload? {
        guard SupabaseAPI.isUUID(nightId) else { return nil }
        do {
            let data = try await call("/rest/v1/rpc/shared_night", method: "POST", body: ["p_night": nightId])
            if data.isEmpty || String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "null" {
                return nil
            }
            return try decode(SharedNightPayload.self, data)
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// "+ Add to my night": copies a friend's stop onto your night for that date (making the
    /// night if you have none) and links the two. Idempotent: a second call returns the same
    /// stop with `stopCreated == false`. Pass `myNightId` to choose the night. Throws
    /// `Err.isRefused` (42501) when you weren't tagged there or can't see it. Nil while the
    /// function isn't on the server. The new stop has no rank yet: rank it next.
    func addStopToMyNight(sourceStopId: String, myNightId: String? = nil) async throws -> AddedToMyNight? {
        guard SupabaseAPI.isUUID(sourceStopId) else { return nil }
        var body: [String: Any] = ["p_source_stop": sourceStopId]
        if let n = myNightId, SupabaseAPI.isUUID(n) { body["p_my_night"] = n }
        do {
            let data = try await call("/rest/v1/rpc/add_stop_to_my_night", method: "POST", body: body)
            return try decode(AddedToMyNight.self, data)
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// "Who was here" for one stop of your own night (`set_stop_people`): the whole list of
    /// people at that stop. Returns who is there afterwards (not you). Nil while the function
    /// isn't on the server; the caller then keeps writing `night_tags` as before.
    func setStopPeople(stopId: String, people: [String]) async throws -> [String]? {
        guard SupabaseAPI.isUUID(stopId) else { return nil }
        let ids = people.filter(SupabaseAPI.isUUID)
        do {
            let data = try await call("/rest/v1/rpc/set_stop_people", method: "POST",
                                      body: ["p_stop": stopId, "p_people": ids] as [String: Any])
            return try decode([String].self, data)
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// Your night's stops that are linked to others' (any, even a night you can't see), each with its link's id.
    func linkedStops(nightId: String) async throws -> [String: String] {
        guard SupabaseAPI.isUUID(nightId) else { return [:] }
        let rows = try decode([SBLinkedStop].self, try await call("/rest/v1/stops", params: [
            "night_id": "eq.\(nightId)", "linked_group_id": "not.is.null", "select": "id,night_id,linked_group_id"]))
        return Dictionary(rows.compactMap { s in s.linked_group_id.map { (s.id.lowercased(), $0) } }, uniquingKeysWith: { a, _ in a })
    }

    private struct SBLinkedStop: Decodable {
        struct Night: Decodable { let user_id: String? }
        let id: String
        let night_id: String
        let linked_group_id: String?
        let nights: Night?
    }

    /// Who friends' nights have at the places of yours they're linked to: the friend, and whoever they tagged
    /// there. Empty with no linked night.
    func placesOthersSay(nightId: String) async throws -> [PlaceSaid] {
        let groups = Dictionary(try await linkedStops(nightId: nightId).map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        guard !groups.isEmpty else { return [] }
        let theirs = try decode([SBLinkedStop].self, try await call("/rest/v1/stops", params: [
            "linked_group_id": "in.(\(groups.keys.sorted().joined(separator: ",")))", "night_id": "neq.\(nightId)",
            "select": "id,night_id,linked_group_id,nights(user_id)"]))
        guard !theirs.isEmpty else { return [] }
        let tags = try await fetchNightTags(nightIds: Array(Set(theirs.map(\.night_id))))
        let me = userId?.lowercased()
        return theirs.flatMap { stop -> [PlaceSaid] in
            guard let here = stop.linked_group_id.flatMap({ groups[$0] }), let owner = stop.nights?.user_id?.lowercased(),
                  owner != me else { return [] }
            let tagged = PlacePeople.at([stop.id], tags: Self.onlyPlaces(tags[stop.night_id] ?? [], besides: stop.id))[stop.id] ?? []
            return [PlaceSaid(stopId: here, who: owner, night: owner)]
                + tagged.filter { $0 != me && $0 != owner }.sorted().map { PlaceSaid(stopId: here, who: $0, night: owner) }
        }
    }

    /// Without anyone who is tagged at other places of that night and not at this one.
    private static func onlyPlaces(_ tags: [NightTag], besides stop: String) -> [NightTag] {
        let placed = Set(tags.filter { $0.stopId != nil }.map { $0.friend.id.lowercased() })
        return tags.filter { $0.stopId?.lowercased() == stop.lowercased() || ($0.stopId == nil && !placed.contains($0.friend.id.lowercased())) }
    }

    /// Links your night's stops to friends' stops at the same place and time (`link_my_night`).
    /// Call after saving a night. Best effort: returns how many stops linked, 0 on any failure
    /// or while the function isn't on the server.
    @discardableResult
    func linkMyNight(nightId: String) async -> Int {
        guard SupabaseAPI.isUUID(nightId),
              let data = try? await call("/rest/v1/rpc/link_my_night", method: "POST", body: ["p_night": nightId]),
              let n = try? JSONDecoder().decode(Int.self, from: data) else { return 0 }
        return n
    }

    /// Leave on the shared night page (Ben's pick, Dec 13): unlinks every stop of your night from
    /// friends' nights, and `link_my_night` never links it again. Returns how many stops it
    /// unlinked, or nil while the server has no `leave_shared_night` yet.
    func leaveSharedNight(nightId: String) async throws -> Int? {
        guard SupabaseAPI.isUUID(nightId) else { return 0 }
        do {
            let data = try await call("/rest/v1/rpc/leave_shared_night", method: "POST", body: ["p_night": nightId])
            return (try? JSONDecoder().decode(Int.self, from: data)) ?? 0
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }
}

/// One row of `compare_night(p_night_id)`.
struct SBCompareRow: Decodable, Equatable {
    /// Nil for someone whose own copy of the night is private (`status` "private"): the server
    /// sends no id, name, avatar, night, bucket or rank for them.
    let userId: String?
    let username: String?
    let displayName: String?
    let avatarUrl: String?
    /// The night this person ranked (the owner's, or their linked copy). Nil for a tagged
    /// friend who hasn't ranked it yet; `bucket` and `rankIndex` are nil then too.
    let nightId: String?
    let bucket: String?
    let rankIndex: Int?
    let isOwner: Bool
    /// "owner", "ranked", "not_ranked" or "private" (20261210150000). Nil from the server
    /// before that migration.
    let status: String?
    enum CodingKeys: String, CodingKey {
        case username, bucket, status
        case userId = "user_id"
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case nightId = "night_id"
        case rankIndex = "rank_index"
        case isOwner = "is_owner"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decodeIfPresent(String.self, forKey: .userId)
        username = try c.decodeIfPresent(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        nightId = try c.decodeIfPresent(String.self, forKey: .nightId)
        bucket = try c.decodeIfPresent(String.self, forKey: .bucket)
        rankIndex = try c.decodeIfPresent(Int.self, forKey: .rankIndex)
        isOwner = try c.decodeIfPresent(Bool.self, forKey: .isOwner) ?? false
        status = try c.decodeIfPresent(String.self, forKey: .status)
    }

    var shownName: String {
        if let d = displayName, !d.isEmpty { return d }
        return username ?? ""
    }

    /// Someone who was there whose own copy is private: shown as "Someone else who was there".
    var isAnonymous: Bool { status == "private" || (userId?.isEmpty ?? true) }

    /// False for a tagged friend who hasn't ranked the night yet (no night id), and for an
    /// anonymous row.
    var hasRanked: Bool { nightId != nil && !isAnonymous }
}

/// One person's row as `compareSides` takes it. A nil user id is an anonymous row.
typealias CompareSideRow = (userId: String?, name: String, rankIndex: Int?, bucket: String?)

/// `compare_night`'s rows for `compareSides`. A row that hasn't ranked yet has no place and no
/// bucket, whatever else it says. If one person has both kinds of row, the ranked one is used.
/// An anonymous row keeps nothing but its place in the list.
func compareSideRows(_ rows: [SBCompareRow]) -> [CompareSideRow] {
    let ranked = Set(rows.filter(\.hasRanked).compactMap { $0.userId?.lowercased() })
    return rows.compactMap { r -> CompareSideRow? in
        guard !r.isAnonymous, let userId = r.userId else {
            return (userId: nil, name: "", rankIndex: nil, bucket: nil)
        }
        guard r.hasRanked else {
            if ranked.contains(userId.lowercased()) { return nil }
            return (userId: userId, name: r.shownName, rankIndex: nil, bucket: nil)
        }
        return (userId: userId, name: r.shownName, rankIndex: r.rankIndex, bucket: r.bucket)
    }
}

/// Your own ranked copy of the night among `compare_night`'s rows, or nil. A row for you
/// with no night id means you were tagged but haven't ranked it yet: not a copy.
func myRankedCopyId(in rows: [SBCompareRow], me: String?) -> String? {
    guard let me = me?.lowercased() else { return nil }
    return rows.first { !$0.isOwner && $0.userId?.lowercased() == me && $0.hasRanked }?.nightId
}

/// For "Make yours public?" on your own copy: other tagged friends whose copies you can see
/// (not you, not the night's owner), and friends whose copies are private (anonymous rows).
func shareNudgeCounts(in rows: [SBCompareRow], me: String?) -> (othersShared: Int, othersPrivate: Int) {
    let me = me?.lowercased()
    let shared = Set(rows.filter { !$0.isOwner && $0.hasRanked }
        .compactMap { $0.userId?.lowercased() }
        .filter { $0 != me })
    return (shared.count, rows.filter(\.isAnonymous).count)
}

// MARK: - The invite loop: share tokens and asks
// (supabase/migrations/20261219200100_night_asks.sql, not applied yet: until it is, every call
// below throws `Err.isMissingFunction` and its caller falls back, as each says.)
extension SupabaseAPI {
    /// The owner's share token for a public night of theirs, for one kind of share (story,
    /// Messages, link). Nil for a private night or someone else's. Throws until the migration
    /// is applied; the link then goes out without a token, so nobody can ask from it.
    func nightShareToken(nightId: String, via: NightShareLink.Via) async throws -> String? {
        guard isLoggedIn, SupabaseAPI.isUUID(nightId) else { return nil }
        let data = try await call("/rest/v1/rpc/night_share_token", method: "POST",
                                  body: ["p_night_id": nightId.lowercased(), "p_via": via.rawValue])
        // `try?` flattens the decoded `String?`: a JSON null (private night) lands in the else.
        guard let raw = try? JSONDecoder().decode(String?.self, from: data) else { return nil }
        return Invite.normalizedClaimToken(raw)
    }

    /// "Ask Noah to add you": asks once from the owner's share link. Nothing about the asker
    /// shows anywhere until the owner adds them.
    func askToJoinNight(shareToken: String) async throws -> NightAskRules.AskResult {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        guard let t = Invite.normalizedClaimToken(shareToken) else { return .invalid }
        struct Row: Decodable { let status: String }
        let data = try await call("/rest/v1/rpc/ask_to_join_night", method: "POST", body: ["p_token": t])
        let status = try decode([Row].self, data).first?.status ?? ""
        return NightAskRules.AskResult(rawValue: status) ?? .invalid
    }

    /// Nights for Activity's own rows (`ActivityPromptsModel`), newest first: `column` in `ids`,
    /// posted since `since`. The same row level security as the feed, so only nights you can read.
    func fetchActivityNights(_ column: String, in ids: [String], since: Date) async throws -> [SBNight] {
        let wanted = ids.filter(SupabaseAPI.isUUID)
        guard isLoggedIn, !wanted.isEmpty else { return [] }
        let data = try await call("/rest/v1/nights", params: [
            column: "in.(\(wanted.joined(separator: ",")))",
            "created_at": "gte.\(ISO8601DateFormatter().string(from: since))",
            "select": "id,user_id,title,person,date,score,created_at,visibility,tagged_from_night_id,stops(*),night_tags(tagged_user_id)",
            "order": "created_at.desc,id.desc",
            "limit": "60",
        ])
        return try decode([SBNight].self, data).filter { !isBlocked($0.userId) && $0.visibility != "private" }
    }

    /// Which of these friends' nights you may ask to be added to: public, not on it, not asked
    /// before, and their owner knows you (`night_ask_openings`,
    /// supabase/migrations/20261223140000_ask_on_friends_night.sql). Throws until it is applied.
    func fetchAskableNights(_ nightIds: [String]) async throws -> Set<String> {
        let ids = nightIds.filter(SupabaseAPI.isUUID)
        guard isLoggedIn, !ids.isEmpty else { return [] }
        let data = try await call("/rest/v1/rpc/night_ask_openings", method: "POST", body: ["p_night_ids": ids])
        return Set(try decode([String].self, data).map { $0.lowercased() })
    }

    /// "I was there" on a friend's night you can see: the same ask a share link makes.
    func askOnFriendsNight(_ nightId: String) async throws -> NightAskRules.AskResult {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        guard SupabaseAPI.isUUID(nightId) else { return .invalid }
        let data = try await call("/rest/v1/rpc/ask_on_friends_night", method: "POST", body: ["p_night_id": nightId])
        return NightAskRules.AskResult(rawValue: try decode(String.self, data)) ?? .invalid
    }

    /// The signed-in owner's asks from the last 7 days, newest first. Throws until the migration
    /// is applied (Activity then shows none).
    func fetchMyNightAsks() async throws -> [NightAsk] {
        guard isLoggedIn else { return [] }
        let data = try await call("/rest/v1/rpc/my_night_asks", method: "POST", body: [String: String]())
        return try NightAsk.decodeList(data)
    }

    /// Add (tags them on the whole night) or Ignore (silent). `.gone` when it expired or was
    /// answered already.
    func answerNightAsk(id: String, add: Bool) async throws -> NightAskRules.AnswerResult {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        guard SupabaseAPI.isUUID(id) else { return .gone }
        let data = try await call("/rest/v1/rpc/answer_night_ask", method: "POST",
                                  body: ["p_ask_id": id.lowercased(), "p_add": add] as [String: Any])
        let raw = (try? JSONDecoder().decode(String.self, from: data)) ?? ""
        return NightAskRules.AnswerResult(rawValue: raw) ?? .gone
    }
}

// MARK: - Takes on a night
// (clip_takes and clip_add_take: 20261220150001_app_clip.sql. night_takes:
// 20261224100000_night_takes.sql, not applied yet: until it is, you see only your own take.)
extension SupabaseAPI {
    func fetchNightTakes(nightId: String) async throws -> NightTakesAnswer {
        guard isLoggedIn, let me = userId, SupabaseAPI.isUUID(nightId) else { return .unavailable }
        do {
            let data = try await call("/rest/v1/rpc/night_takes", method: "POST", body: ["p_night": nightId.lowercased()])
            return .everyone(try NightTake.decodeList(data))
        } catch let error as Err where error.isMissingFunction {
            // Your own, below.
        }
        do {
            let data = try await call("/rest/v1/clip_takes", params: [
                "night_id": "eq.\(nightId)", "user_id": "eq.\(me)", "select": "user_id,gut,favorite_stop"
            ])
            return .mineOnly(try NightTake.decodeList(data).first)
        } catch Err.missingTable(_) {
            return .unavailable
        }
    }

    /// The stop the people on a night agree on (`NightFavorite`), from what you can already read: who's
    /// on it (`compare_night`, which answers only the people on it), the stops they starred on their own
    /// nights (row security leaves out any you can't open) and the favorites on their takes. Nil when
    /// there's nothing to say, or any part of it can't be read. `rows`: `compareNight`'s, when the
    /// screen has them already.
    func fetchNightFavorite(nightId: String, withText: String?, rows known: [SBCompareRow]? = nil) async -> NightFavorite? {
        guard isLoggedIn, let me = userId?.lowercased(), SupabaseAPI.isUUID(nightId) else { return nil }
        var found = known
        if found == nil { found = try? await compareNight(nightId: nightId) }
        guard let rows = found, rows.contains(where: { $0.userId?.lowercased() == me }) else { return nil }
        let ids = Set(rows.compactMap { $0.userId?.lowercased() })
        let copies = rows.compactMap { row -> (userId: String, nightId: String)? in
            guard !row.isAnonymous, let user = row.userId, let night = row.nightId, !isBlocked(user) else { return nil }
            return (user, night)
        }
        // Only one person on it: nobody to agree with.
        guard ids.count > 1 else { return nil }
        let nights = Set(copies.map { $0.nightId.lowercased() } + [nightId.lowercased()]).sorted()
        struct Row: Decodable {
            let night_id: String
            let name: String
            let highlight: Bool
            let place_kind: String?
        }
        guard let data = try? await call("/rest/v1/stops", params: [
            "night_id": "in.(\(nights.joined(separator: ",")))",
            "select": "night_id,name,highlight,place_kind", "order": "sort_order.asc"
        ]), let stops = try? decode([Row].self, data) else { return nil }
        let open = stops.filter { $0.place_kind != "private" }
        var takes: [NightTake] = []
        switch try? await fetchNightTakes(nightId: nightId) {
        case .everyone(let all)?: takes = all
        case .mineOnly(let mine)?: takes = [mine].compactMap { $0 }
        default: break
        }
        let picks = NightFavorite.picks(
            copies: copies, stars: open.filter(\.highlight).map { NightFavorite.Star(nightId: $0.night_id, stop: $0.name) },
            takes: takes.filter { ids.contains($0.userId) && !isBlocked($0.userId) }.compactMap { take in
                take.favoriteStop.map { NightFavorite.Pick(userId: take.userId, stop: $0) }
            })
        // A server that doesn't list who hasn't ranked it (no `status`) can't say it's everyone.
        let allKnown = rows.allSatisfy { $0.status != nil && !$0.isAnonymous }
            && NightFavorite.namesOnlyAccounts(withText, others: ids.count - 1)
        return NightFavorite.of(stops: open.filter { $0.night_id.lowercased() == nightId.lowercased() }.map(\.name),
                                picks: picks, people: ids.count, allKnown: allKnown)
    }

    /// Adds or changes your take on a night you're tagged on. No link's token goes with it, so the
    /// server refuses anyone who isn't on the night.
    func addNightTake(nightId: String, gut: ClipGut, favoriteStop: String?) async throws -> ClipTakeResult {
        guard isLoggedIn, SupabaseAPI.isUUID(nightId) else { return .invalid }
        var body: [String: Any] = ["p_night": nightId.lowercased(), "p_gut": gut.rawValue, "p_ask": false,
                                   "p_favorite_stop": NSNull(), "p_claim": NSNull(), "p_share": NSNull()]
        if let favoriteStop { body["p_favorite_stop"] = favoriteStop }
        return ClipTakeResult.parse(try await call("/rest/v1/rpc/clip_add_take", method: "POST", body: body))
    }

    /// The nights you're tagged on that you can read now, newest tag first, for the morning check. A
    /// short timeout: the morning card waits for this.
    func fetchTaggedNightRows() async throws -> [TaggedNightRow] {
        guard isLoggedIn, let me = userId, SupabaseAPI.isUUID(me) else { return [] }
        struct Row: Decodable { let nights: TaggedNightRow? }
        let data = try await call("/rest/v1/night_tags", params: [
            "tagged_user_id": "eq.\(me)", "select": "nights(id,user_id,date,created_at)",
            "order": "created_at.desc", "limit": "20"
        ], timeout: 6)
        return try decode([Row].self, data).compactMap(\.nights)
    }
}
