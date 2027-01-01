import Foundation
import LoreCore

/// Finding people: contacts, search, suggestions, your People and circles.
protocol PeopleAPI: AnyObject {
    func fetchSuggestedFollows(limit: Int) async throws -> [LoreCore.SuggestedFollow]
    @discardableResult
    func dismissSuggestedFollow(_ userId: String) async throws -> Bool
    func matchContacts(phones: [String]) async throws -> [SBProfile]
    func matchContactHashes(_ batches: [[String]]) async throws -> [SBProfile]
    func searchUsers(_ query: String) async throws -> [SBProfile]
    func fetchProfile(username: String) async throws -> SBProfile?
    func publicProfiles(ids: [String]) async -> [String: SBProfile]
    func fetchOwnPeople() async throws -> OwnPeople?
    func fetchCircle(userId id: String) async throws -> CirclePayload?
    func fetchPeopleOrCircle(userId id: String) async throws -> CirclePayload?
    func fetchNightsTogether(_ a: String, _ b: String) async throws -> [String]
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension PeopleAPI {
    func fetchSuggestedFollows() async throws -> [LoreCore.SuggestedFollow] {
        try await fetchSuggestedFollows(limit: 30)
    }
}

extension SupabaseAPI: PeopleAPI {}

extension SupabaseAPI {
    /// Suggested follows from `suggested_follows` (tiers 1-3; the server re-checks follows,
    /// blocks, pending requests and dismissals). Merge contact matches with LoreCore
    /// `mergingContactMatches`. Empty until the migration is applied.
    func fetchSuggestedFollows(limit: Int = 30) async throws -> [LoreCore.SuggestedFollow] {
        guard isLoggedIn else { return [] }
        do {
            let data = try await call("/rest/v1/rpc/suggested_follows", method: "POST",
                                      body: ["p_limit": min(max(limit, 1), 50)])
            return try decode([LoreCore.SuggestedFollow].self, data).filter { !isBlocked($0.userId) }
        } catch let error as Err where error.isMissingFunction {
            return []
        }
    }

    /// Hides a suggested follow (the × on its card) for 90 days. False while the server has no
    /// dismissals table (the card can still be hidden for the session).
    @discardableResult
    func dismissSuggestedFollow(_ userId: String) async throws -> Bool {
        guard isLoggedIn, SupabaseAPI.isUUID(userId) else { return false }
        do {
            // Delete first, so dismissing again after the 90 days restarts them.
            _ = try await call("/rest/v1/follow_suggestion_dismissals", method: "DELETE",
                               params: ["candidate_id": "eq.\(userId)"])
            _ = try await call("/rest/v1/follow_suggestion_dismissals", method: "POST",
                               body: ["candidate_id": userId], prefer: "return=minimal")
            return true
        } catch Err.missingTable(_) {
            return false
        }
    }

    /// Given normalized phone numbers from the device's contacts, returns
    /// registered users whose phone matches — the basis for suggested friends.
    /// The server matches exact numbers, excludes you, and never returns anyone's
    /// stored phone. Results carry id, username, display_name and avatar_url, plus
    /// matched_phone: the number from `phones` that matched, so the invite list can
    /// leave that contact out (nil on servers without the BB-16 migration).
    func matchContacts(phones: [String]) async throws -> [SBProfile] {
        guard let me = userId, !phones.isEmpty else { return [] }
        // match_contacts counts every number sent toward a daily cap, repeats included, and Feed
        // re-checks the whole address book each time it appears. Numbers answered in the last
        // few hours come from the memo (`ContactMatchMemo`), so the cap isn't spent on repeats.
        let (known, unknown) = contactMatchLock.withLock {
            contactMatchMemo.lookup(phones, owner: me, now: Date())
        }
        var found: [SBProfile] = []
        var seen = Set<String>()
        for user in SupabaseAPI.removingBlocked(known, blocked: blockedIds, id: { $0.id })
        where seen.insert(user.id).inserted {
            found.append(user)
        }
        // match_contacts only reads the first 300 numbers. A long address book goes
        // in batches so a friend who is already on Lore is not left looking like
        // someone to invite.
        let batchSize = 300
        for start in stride(from: 0, to: unknown.count, by: batchSize) {
            let batch = Array(unknown[start..<min(start + batchSize, unknown.count)])
            let data = try await call("/rest/v1/rpc/match_contacts", method: "POST",
                                      body: ["phones": batch])
            let answered = try decode([SBProfile].self, data)
            contactMatchLock.withLock {
                contactMatchMemo.record(asked: batch, found: answered.map { ($0.matchedPhone, $0) },
                                        owner: me, now: Date())
            }
            let batchUsers = SupabaseAPI.removingBlocked(answered,
                                                         blocked: blockedIds, id: { $0.id })
            for user in batchUsers where seen.insert(user.id).inserted {
                found.append(user)
            }
        }
        return found
    }

    /// First run's "Already on Lore": who is on Lore among hashed contact numbers
    /// (`ContactHashRequest`; 20261220050100_match_contact_hashes.sql). Only SHA-256 hashes of
    /// E.164 numbers leave the phone, in calls of at most 300. The server shares
    /// match_contacts' daily cap and stores nothing it was sent. You and anyone blocked are left
    /// out. An empty answer when the function isn't on the server yet.
    func matchContactHashes(_ batches: [[String]]) async throws -> [SBProfile] {
        guard let me = userId else { return [] }
        var found: [SBProfile] = []
        var seen = Set<String>()
        for batch in batches where !batch.isEmpty {
            let data: Data
            do {
                data = try await call("/rest/v1/rpc/match_contact_hashes", method: "POST",
                                      body: ["hashes": batch], timeout: 20)
            } catch let error as Err where error.isMissingFunction {
                return found
            }
            let answered = try decode([SBProfile].self, data)
            for user in SupabaseAPI.removingBlocked(answered, blocked: blockedIds, id: { $0.id })
            where user.id.lowercased() != me.lowercased() && seen.insert(user.id.lowercased()).inserted {
                found.append(user)
            }
        }
        return found
    }

    /// The PostgREST filter for usernames containing `query`, as typed. ILIKE treats `%` and `_`
    /// as wildcards and `\` as its escape character, so each is escaped to match itself
    /// ("a_b" must not find "axb"). PostgREST turns every `*` into `%`, and there is no way to
    /// escape one, so a `*` is dropped rather than left to match anything. Nil when nothing is
    /// left to search for. URL encoding is `makeURL`'s job.
    static func usernameSearchFilter(_ query: String) -> String? {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines).filter { $0 != "*" }
        guard !typed.isEmpty else { return nil }
        var escaped = ""
        for ch in typed {
            if ch == "\\" || ch == "%" || ch == "_" { escaped.append("\\") }
            escaped.append(ch)
        }
        return "ilike.*\(escaped)*"
    }

    /// People whose username or real name (display name) contains `query`: "okafor" finds
    /// Jérémy Okafor (@jbot). Escaping and quoting are `PeopleSearch.serverFilter`'s. You and
    /// anyone you blocked are left out.
    func searchUsers(_ query: String) async throws -> [SBProfile] {
        guard let uid = userId, let filter = PeopleSearch.serverFilter(query) else { return [] }
        let perf = PerfSignpost.begin("search.users")
        defer { PerfSignpost.end(perf) }
        let data = try await call("/rest/v1/public_profiles", params: [
            "or": filter,
            "id": "neq.\(uid)",
            "select": "id,username,display_name,avatar_url",
            "limit": "20"
        ])
        return SupabaseAPI.removingBlocked(try decode([SBProfile].self, data),
                                           blocked: blockedIds, id: { $0.id })
    }

    /// The person with exactly this username, for an invite link that says who sent it, or who had it
    /// before they changed it. Nil for nobody, and for someone you blocked.
    func fetchProfile(username: String) async throws -> SBProfile? {
        let data = try await call("/rest/v1/public_profiles", params: [
            "username": "eq.\(username)",
            "select": "id,username,display_name,avatar_url",
            "limit": "1"
        ])
        var found = try decode([SBProfile].self, data)
        if found.isEmpty {
            do {
                found = try decode([SBProfile].self, try await call("/rest/v1/rpc/profile_for_old_username", method: "POST",
                                                                    body: ["p_username": username]))
            } catch let error as Err where error.isMissingFunction {}
        }
        return SupabaseAPI.removingBlocked(found, blocked: blockedIds, id: { $0.id }).first
    }
}

extension SupabaseAPI {
    /// Public profiles keyed by lowercased id. Ids the view doesn't return are just absent.
    func publicProfiles(ids: [String]) async -> [String: SBProfile] {
        var out: [String: SBProfile] = [:]
        for chunk in chunked(Array(Set(ids))) {
            guard let data = try? await call("/rest/v1/public_profiles", params: [
                      "id": "in.(\(chunk.joined(separator: ",")))",
                      "select": "id,username,display_name,avatar_url"
                  ]),
                  let rows = try? decode([SBProfile].self, data) else { continue }
            for row in rows { out[row.id.lowercased()] = row }
        }
        return out
    }

    /// `publicProfiles`, for a list that is kept on the phone: names that couldn't be read are a failed
    /// load, not nights without names.
    func publicProfilesOrThrow(ids: [String]) async throws -> [String: SBProfile] {
        var out: [String: SBProfile] = [:]
        for chunk in chunked(Array(Set(ids))) {
            let data = try await call("/rest/v1/public_profiles", params: [
                "id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,username,display_name,avatar_url"
            ])
            for row in try decode([SBProfile].self, data) { out[row.id.lowercased()] = row }
        }
        return out
    }
}

// MARK: - Your own People (`own_people`; no view reads it yet)
extension SupabaseAPI {
    /// Everyone from your own nights (`own_people(p_user)` for yourself): people on Lore with
    /// how many nights you share, and the names you typed or invited who aren't on Lore yet. Only
    /// ever yours: the server returns null for anyone else. Nil when signed out or when the reply
    /// isn't the answer. Throws when the call fails (offline, or the function isn't on the server).
    func fetchOwnPeople() async throws -> OwnPeople? {
        guard isLoggedIn, let me = userId, SupabaseAPI.isUUID(me) else { return nil }
        let data = try await call("/rest/v1/rpc/own_people", method: "POST", body: ["p_user": me])
        guard let people = ownPeople(fromRPCBody: data) else { return nil }
        return people.normalized(me: me, excluded: { self.isBlocked($0) })
    }
}

extension SupabaseAPI {
    /// Someone's circle from `circle(p_user)`: the people shown (never more than 8, never them),
    /// the lines between those people, and how many more keep their profile private. The server
    /// applies every privacy rule. Nil when it returns null (the caller can't see that profile)
    /// or something that isn't a circle. Throws while the function isn't on the server; the
    /// People tab then just shows its empty state.
    func fetchCircle(userId id: String) async throws -> CirclePayload? {
        guard isLoggedIn, SupabaseAPI.isUUID(id) else { return nil }
        let data = try await call("/rest/v1/rpc/circle", method: "POST", body: ["p_user": id])
        guard let payload = circlePayload(fromRPCBody: data) else { return nil }
        // A block made on this phone may not have reached the server's answer yet.
        let unblocked = payload.members.filter { !isBlocked($0.userId) }
        return CirclePayload(userId: payload.userId, members: unblocked, edges: payload.edges,
                             privateCount: payload.privateCount).normalized(owner: id)
    }

    /// Everyone someone has a night with that you can read, from `profile_people(p_user)`
    /// (supabase/migrations/20261224180000_profile_people.sql): `circle`'s members without its
    /// limits, most nights first. Nil and the errors mean what they mean for `fetchCircle`.
    func fetchProfilePeople(userId id: String) async throws -> CirclePayload? {
        guard isLoggedIn, SupabaseAPI.isUUID(id) else { return nil }
        let data = try await call("/rest/v1/rpc/profile_people", method: "POST", body: ["p_user": id])
        guard let payload = circlePayload(fromRPCBody: data) else { return nil }
        let unblocked = payload.members.filter { !isBlocked($0.userId) }
        return CirclePayload(userId: payload.userId, members: unblocked, edges: [],
                             privateCount: payload.privateCount).everyone(owner: id)
    }

    /// Someone's People tab: everyone, or, while `profile_people` isn't on the server or when it
    /// fails, their `circle` as before.
    func fetchPeopleOrCircle(userId id: String) async throws -> CirclePayload? {
        do {
            return try await fetchProfilePeople(userId: id)
        } catch {
            try Task.checkCancellation()
            return try await fetchCircle(userId: id)
        }
    }

    /// The ids of the nights both people are on, newest first, from `nights_together(p_a, p_b)`:
    /// only nights the caller can see.
    func fetchNightsTogether(_ a: String, _ b: String) async throws -> [String] {
        guard isLoggedIn, SupabaseAPI.isUUID(a), SupabaseAPI.isUUID(b) else { return [] }
        let data = try await call("/rest/v1/rpc/nights_together", method: "POST", body: ["p_a": a, "p_b": b])
        guard let ids = nightsTogetherIds(fromRPCBody: data) else {
            throw Err.api("Couldn't load those nights. Try again.")
        }
        return ids
    }
}
