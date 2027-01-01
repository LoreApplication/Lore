import Foundation
import LoreCore

/// Following, follow requests and followers.
protocol FollowsAPI: AnyObject {
    func fetchFollowedIds() async throws -> [String]
    @discardableResult
    func follow(_ targetId: String) async throws -> FollowState
    func unfollow(_ targetId: String) async throws
    func followStates(among ids: [String]) async -> FollowAnswer
    func followingAmong(_ ids: [String]) async throws -> Set<String>
    func requestedAmong(_ ids: [String]) async throws -> Set<String>
    func fetchFollowRequests() async throws -> FollowRequests
    @discardableResult
    func cancelFollowRequest(to targetId: String) async throws -> FollowState?
    func declineFollowRequest(from requesterId: String) async throws
    func acceptFollowRequest(from requesterId: String) async throws
    func fetchFollowers() async throws -> [SBFriend]?
    func removeFollower(_ followerId: String) async throws
}

extension SupabaseAPI: FollowsAPI {}

struct SBFollowRow: Codable {
    let followingId: String
    enum CodingKeys: String, CodingKey { case followingId = "following_id" }
}

extension SupabaseAPI {
    /// Ids of the people the signed-in user follows. The user's own id is never included,
    /// and neither is anyone they have blocked (a block removes the follow on the server;
    /// this covers the moment before that is known here).
    func fetchFollowedIds() async throws -> [String] {
        guard let uid = userId else { return [] }
        let rows = try await callForAllRows(SBFollowRow.self, "/rest/v1/follows",
                                            params: ["follower_id": "eq.\(uid)", "select": "following_id"],
                                            order: "following_id.asc")
        var seen: Set<String> = [uid]
        return rows
            .map { $0.followingId }
            .filter { !isBlocked($0) && seen.insert($0).inserted }
    }

    // MARK: Follows

    /// Follows a public account straight away, or asks a private one, and returns which
    /// happened. The server decides, in `request_follow`. While that function doesn't exist
    /// (the friend-profiles migration isn't applied) this is the plain insert it always was.
    /// Throws one plain line when the server refuses: it refuses when there is a block between
    /// the two accounts, in either direction, and the line doesn't say which.
    @discardableResult
    func follow(_ targetId: String) async throws -> FollowState {
        guard let uid = userId else { throw Err.api("Log in to follow people.") }
        guard !isBlocked(targetId) else { throw Err.api("Unblock this account to follow it.") }
        followLock.withLock { followWrites.begin(targetId) }
        defer { followLock.withLock { followWrites.end(targetId) } }
        var state = FollowState.following
        do {
            do {
                let data = try await call("/rest/v1/rpc/request_follow", method: "POST",
                                          body: ["p_target": targetId])
                guard let answer = followState(fromRPCBody: data) else {
                    throw Err.api("Couldn't follow. Try again.")
                }
                state = answer
            } catch let error as Err where error.isMissingFunction {
                _ = try await call("/rest/v1/follows", method: "POST",
                                   body: ["follower_id": uid, "following_id": targetId], prefer: "return=minimal")
            }
        } catch let error as Err where error.isRefused {
            throw Err.api("Couldn't follow that account.")
        }
        await announceFollowState(state, for: targetId)
        return state
    }

    func unfollow(_ targetId: String) async throws {
        guard let uid = userId else { return }
        followLock.withLock { followWrites.begin(targetId) }
        defer { followLock.withLock { followWrites.end(targetId) } }
        _ = try await call("/rest/v1/follows", method: "DELETE",
                           params: ["follower_id": "eq.\(uid)", "following_id": "eq.\(targetId)"])
        await announceFollowState(.none, for: targetId)
    }

    /// Where you stand with each of these people, for screens with Follow buttons. Only about the
    /// people with no follow, unfollow or cancel since it was asked: for them the button is newer
    /// than the answer. Apply it with `FollowAnswer.apply`, which replaces what was there.
    func followStates(among ids: [String]) async -> FollowAnswer {
        let stamps = followLock.withLock { followWrites.stamps(ids) }
        async let following = try? followingAmong(ids)
        async let requested = try? requestedAmong(ids)
        let (now, asked) = await (following, requested)
        let current = followLock.withLock { followWrites.current(ids, since: stamps) }
        return FollowAnswer(asked: current, following: now, requested: asked)
    }

    func followingAmong(_ ids: [String]) async throws -> Set<String> {
        guard let uid = userId, !ids.isEmpty else { return [] }
        var out: Set<String> = []
        // In parts: matching a whole contact list asked about hundreds of people at once.
        for part in chunked(ids, size: SupabaseAPI.maxAuthorsPerRequest) {
            let data = try await call("/rest/v1/follows", params: [
                "follower_id": "eq.\(uid)",
                "following_id": "in.(\(part.joined(separator: ",")))",
                "select": "following_id"
            ])
            out.formUnion(try decode([SBFollowRow].self, data).map(\.followingId))
        }
        return out
    }
}

// MARK: - Friend profiles + follow requests
//
// Backed by `users.is_private`, `follow_requests`, and the `request_follow`,
// `accept_follow_request`, `set_account_private` and `friend_profile` functions from
// supabase/migrations/20261208120000_friend_profiles.sql. Until that file is applied
// follows stay immediate (see `follow`), a profile shows name and photo only, nobody has
// any requests, and the Private account switch says its setting couldn't load.

/// How the signed-in user stands with another account.
enum FollowState: String, Equatable {
    case none, requested, following
}

/// Reads the JSON string `request_follow` returns. Anything else is nil, never a guess.
func followState(fromRPCBody data: Data) -> FollowState? {
    guard let raw = try? JSONDecoder().decode(String.self, from: data) else { return nil }
    switch raw {
    case "following": return .following
    case "requested": return .requested
    default: return nil
    }
}

/// One `follow_requests` row.
private struct SBFollowRequestRow: Decodable {
    let requesterId: String
    let targetId: String
    let createdAt: String
    enum CodingKeys: String, CodingKey {
        case requesterId = "requester_id"
        case targetId = "target_id"
        case createdAt = "created_at"
    }
}

/// A waiting follow request, with the other person's public profile.
struct FollowRequest: Identifiable {
    let profile: SBProfile
    let createdAt: String
    var id: String { profile.id }
}

/// The signed-in user's waiting requests, newest first on both lists.
struct FollowRequests {
    /// People asking to follow the signed-in user.
    var incoming: [FollowRequest] = []
    /// Private accounts the signed-in user has asked to follow.
    var sent: [FollowRequest] = []
}

extension SupabaseAPI {
    /// Posted on the main thread after a follow, an unfollow or a cancelled request, so every
    /// Follow button showing that person can catch up. `userInfo` holds "userId" and "state"
    /// (a `FollowState` raw value).
    static let followStateChanged = Notification.Name("lore.followStateChanged")
    /// Posted on the main thread when the signed-in user's waiting requests change.
    static let followRequestsChanged = Notification.Name("lore.followRequestsChanged")

    fileprivate func announceFollowState(_ state: FollowState, for userId: String) async {
        // Someone unfollowed leaves the copies on this phone; someone followed may come back.
        if state == .none { OfflineCopies.forget(person: userId) } else { OfflineCopies.welcome(person: userId) }
        await MainActor.run {
            NotificationCenter.default.post(name: SupabaseAPI.followStateChanged, object: nil,
                                            userInfo: ["userId": userId, "state": state.rawValue])
            NotificationCenter.default.post(name: SupabaseAPI.followRequestsChanged, object: nil)
        }
    }

    func announceRequestsChanged() async {
        await MainActor.run {
            NotificationCenter.default.post(name: SupabaseAPI.followRequestsChanged, object: nil)
        }
    }

    /// Which of these accounts the signed-in user has asked to follow and is still waiting
    /// on. Empty while `follow_requests` doesn't exist.
    func requestedAmong(_ ids: [String]) async throws -> Set<String> {
        guard let uid = userId, !ids.isEmpty else { return [] }
        do {
            var out: Set<String> = []
            for part in chunked(ids, size: SupabaseAPI.maxAuthorsPerRequest) {
                let data = try await call("/rest/v1/follow_requests", params: [
                    "requester_id": "eq.\(uid)",
                    "target_id": "in.(\(part.joined(separator: ",")))",
                    "select": "requester_id,target_id,created_at"
                ])
                out.formUnion(try decode([SBFollowRequestRow].self, data).map(\.targetId))
            }
            return out
        } catch Err.missingTable(_) {
            return []
        }
    }

    /// Requests sent to the signed-in user and requests they have sent, with names and photos.
    /// Both lists are empty while `follow_requests` doesn't exist.
    func fetchFollowRequests() async throws -> FollowRequests {
        guard let uid = userId else { return FollowRequests() }
        let rows: [SBFollowRequestRow]
        do {
            let data = try await call("/rest/v1/follow_requests", params: [
                "or": "(requester_id.eq.\(uid),target_id.eq.\(uid))",
                "select": "requester_id,target_id,created_at",
                "order": "created_at.desc",
                "limit": "200"
            ])
            rows = try decode([SBFollowRequestRow].self, data)
        } catch Err.missingTable(_) {
            return FollowRequests()
        }
        let me = uid.lowercased()
        let profiles = await publicProfiles(ids: rows.flatMap { [$0.requesterId, $0.targetId] }
            .filter { $0.lowercased() != me })
        var out = FollowRequests()
        for row in rows {
            let mine = row.targetId.lowercased() == me
            let otherId = mine ? row.requesterId : row.targetId
            // A request still has to be answerable when the name can't be loaded.
            let profile = profiles[otherId.lowercased()]
                ?? SBProfile(id: otherId, username: "someone", phone: nil, displayName: nil,
                             bio: nil, avatarUrl: nil, tasteTags: nil, inviteCode: nil)
            let request = FollowRequest(profile: profile, createdAt: row.createdAt)
            if mine { out.incoming.append(request) } else { out.sent.append(request) }
        }
        return out
    }

    /// Takes back a request the signed-in user sent. Returns where things stand afterwards:
    /// `FollowState.following` when the other person had already accepted it, otherwise
    /// `FollowState.none`. Nil when the request is gone but the check after it failed: they may have
    /// accepted first, so the button stays as it is rather than say Follow about someone you follow.
    @discardableResult
    func cancelFollowRequest(to targetId: String) async throws -> FollowState? {
        guard let uid = userId else { return FollowState.none }
        followLock.withLock { followWrites.begin(targetId) }
        defer { followLock.withLock { followWrites.end(targetId) } }
        _ = try await call("/rest/v1/follow_requests", method: "DELETE",
                           params: ["requester_id": "eq.\(uid)", "target_id": "eq.\(targetId)"])
        guard let following = try? await followingAmong([targetId]) else {
            await announceRequestsChanged()
            return nil
        }
        let accepted = following.contains { $0.caseInsensitiveCompare(targetId) == .orderedSame }
        let state: FollowState = accepted ? .following : .none
        await announceFollowState(state, for: targetId)
        return state
    }

    /// Turns down a request sent to the signed-in user. The other person isn't told.
    func declineFollowRequest(from requesterId: String) async throws {
        guard let uid = userId else { return }
        _ = try await call("/rest/v1/follow_requests", method: "DELETE",
                           params: ["requester_id": "eq.\(requesterId)", "target_id": "eq.\(uid)"])
        await announceRequestsChanged()
    }

    /// Accepts a request sent to the signed-in user: the server turns it into a real follow. Accepting
    /// one again (its reply was lost) is fine: they follow you already.
    func acceptFollowRequest(from requesterId: String) async throws {
        var accepted: Bool
        do {
            let data = try await call("/rest/v1/rpc/accept_follow", method: "POST",
                                      body: ["p_requester": requesterId])
            accepted = (try? decode(Bool.self, data)) == true
        } catch let error as Err where error.isMissingFunction {
            // Before 20261222160000_resilience_idempotency_rpcs.sql.
            let data = try await call("/rest/v1/rpc/accept_follow_request", method: "POST",
                                      body: ["p_requester": requesterId])
            accepted = (try? decode(Bool.self, data)) == true
            if !accepted { accepted = (try? await followsMe(requesterId)) == true }
        }
        await announceRequestsChanged()
        guard accepted else { throw Err.api("That request is no longer there.") }
    }

    private func followsMe(_ otherId: String) async throws -> Bool {
        guard let uid = userId else { return false }
        let data = try await call("/rest/v1/follows", params: [
            "follower_id": "eq.\(otherId)", "following_id": "eq.\(uid)", "select": "following_id"
        ])
        return try !decode([SBFollowRow].self, data).isEmpty
    }
}

extension SupabaseAPI {
    /// The people who follow you, newest first (500 at most), from `my_followers()`
    /// (supabase/migrations/20261224190000_remove_follower.sql). Nil until that's on the server.
    func fetchFollowers() async throws -> [SBFriend]? {
        guard isLoggedIn else { return nil }
        do {
            let data = try await call("/rest/v1/rpc/my_followers", method: "POST", body: [:])
            return SupabaseAPI.removingBlocked(try decode([SBFriend].self, data), blocked: blockedIds, id: { $0.id })
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// Takes away one person's follow of you, and any request of theirs still waiting. Your own
    /// follow of them stays, and they aren't told. Fine to send twice.
    func removeFollower(_ followerId: String) async throws {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        _ = try await call("/rest/v1/rpc/remove_follower", method: "POST", body: ["p_follower": followerId])
        await MainActor.run {
            NotificationCenter.default.post(name: SupabaseAPI.followRequestsChanged, object: nil)
        }
    }
}
