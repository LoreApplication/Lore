import Foundation
import LoreCore

/// Night plans and their invites.
protocol PlansAPI: AnyObject {
    func createNightPlan(title: String, startsAt: Date?,
                         stopNames: [String]) async throws -> (id: String, token: String)
    func joinNightPlan(token: String) async throws -> String
    func fetchPlanByToken(token: String) async throws -> SBLinkedPlan?
    func fetchMyPlans() async throws -> [SentPlan]
    func fetchJoinedPlans() async throws -> [JoinedPlan]
    func leaveNightPlan(planId: String) async throws
    func removePlanJoiner(planId: String, userId joinerId: String) async throws
    func deleteNightPlan(planId: String) async throws
    func plansOpenToALink() async -> Bool
    func fetchPlanInvite(token: String?, planId: String?) async throws -> PlanInvite?
    func joinOpenPlan(token: String) async throws -> String
    func savePlan(_ draft: PlanDraft, planId: String?, calendar: Calendar) async throws -> PlanInvite
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension PlansAPI {
    func fetchPlanInvite() async throws -> PlanInvite? {
        try await fetchPlanInvite(token: nil, planId: nil)
    }
    func fetchPlanInvite(token: String?) async throws -> PlanInvite? {
        try await fetchPlanInvite(token: token, planId: nil)
    }
    func savePlan(_ draft: PlanDraft) async throws -> PlanInvite {
        try await savePlan(draft, planId: nil, calendar: .current)
    }
    func savePlan(_ draft: PlanDraft, planId: String?) async throws -> PlanInvite {
        try await savePlan(draft, planId: planId, calendar: .current)
    }
}

extension SupabaseAPI: PlansAPI {}

// MARK: - Send the plan
// (supabase/migrations/20261220120100_plan_joins.sql and 20261222120000_plan_expiry_cleanup.sql,
// not applied yet: until they are, every call below throws, the plan goes out as text with no link
// and Explore shows no plans.)

/// A plan behind a link, as `plan_by_token` shows it to its owner or someone who can join.
struct SBLinkedPlan: Decodable, Equatable {
    let id: String
    let title: String
    let ownerName: String?
    enum CodingKeys: String, CodingKey {
        case title
        case id = "plan_id"
        case ownerName = "owner_name"
    }
}

extension SupabaseAPI {
    /// Saves a plan for 3 days and returns its id and the share token the server made for its link.
    /// `user_id` always comes from this session. A short timeout: Messages waits for this.
    func createNightPlan(title: String, startsAt: Date?, stopNames: [String]) async throws -> (id: String, token: String) {
        guard let uid = userId else { throw Err.api("Sign in to send a plan.") }
        // The table's limits: a title of 1 to 80 characters, 1 to 12 stops.
        var body: [String: Any] = ["user_id": uid, "title": PlanJoinRules.title(title),
                                   "stops": PlanJoinRules.stopNames(stopNames).map { ["name": $0] }]
        if let startsAt { body["starts_at"] = ISO8601DateFormatter().string(from: startsAt) }
        let data = try await call("/rest/v1/night_plans", method: "POST", params: ["select": "id,share_token"],
                                  body: body, prefer: "return=representation", timeout: 6)
        struct Row: Decodable { let id: String; let share_token: String }
        guard let row = try decode([Row].self, data).first, PlanJoinRules.isToken(row.share_token) else {
            throw Err.api("The server didn't send the plan's link back.")
        }
        return (row.id, row.share_token)
    }

    /// Joins the plan behind a link: "joined", "already" or "unavailable" (`join_plan`).
    func joinNightPlan(token: String) async throws -> String {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        guard let link = PlanLink(token: token) else { return "unavailable" }
        let data = try await call("/rest/v1/rpc/join_plan", method: "POST", body: ["p_token": link.token])
        return try decode(String.self, data)
    }

    /// The plan behind a link, or nil when it isn't this person's to see (`plan_by_token`).
    func fetchPlanByToken(token: String) async throws -> SBLinkedPlan? {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        guard let link = PlanLink(token: token) else { return nil }
        let data = try await call("/rest/v1/rpc/plan_by_token", method: "POST", body: ["p_token": link.token])
        return try decode([SBLinkedPlan].self, data).first
    }

    /// The open plans you sent, soonest first, each with who joined it.
    func fetchMyPlans() async throws -> [SentPlan] {
        guard let uid = userId else { return [] }
        let data = try await call("/rest/v1/night_plans", params: [
            "user_id": "eq.\(uid)",
            "expires_at": "gt.\(ISO8601DateFormatter().string(from: Date()))",
            "select": "id,user_id,title,starts_at,expires_at,stops,share_token,plan_joins(user_id,joined_at)",
            "order": "starts_at.asc.nullslast,created_at.asc"
        ])
        let rows = try SentPlanRow.decodeList(data)
        let profiles = try await fetchPlanJoiners(ids: rows.flatMap(\.joinerIds))
        return rows.map { SentPlan(row: $0, profiles: profiles) }
    }

    /// The names and photos of people who joined your plans. Someone who has blocked you isn't in
    /// `public_profiles`, so they're missing here.
    func fetchPlanJoiners(ids: [String]) async throws -> [SBFriend] {
        let unique = Array(Set(ids.filter(SupabaseAPI.isUUID)))
        var found: [SBFriend] = []
        // In chunks, as in `fetchTaggableFriends`, so a long list can't overflow the URL.
        for start in stride(from: 0, to: unique.count, by: 100) {
            let chunk = unique[start..<min(start + 100, unique.count)]
            let data = try await call("/rest/v1/\(SupabaseAPI.taggableFriendsTable)", params: [
                "id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,username,display_name,avatar_url"
            ])
            found += try decode([SBFriend].self, data)
        }
        return found
    }

    /// The open plans you joined (`my_joined_plans`), soonest first.
    func fetchJoinedPlans() async throws -> [JoinedPlan] {
        guard isLoggedIn else { return [] }
        let data = try await call("/rest/v1/rpc/my_joined_plans", method: "POST", body: [String: String]())
        return try JoinedPlan.decodeList(data)
    }

    /// Takes you off a plan you joined. Already off it (or the plan is gone) counts as done.
    func leaveNightPlan(planId: String) async throws {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        try await deletePlanJoin(planId: planId, userId: uid)
    }

    /// Takes someone off a plan of yours. Row level security refuses it on anyone else's plan.
    func removePlanJoiner(planId: String, userId joinerId: String) async throws {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        try await deletePlanJoin(planId: planId, userId: joinerId)
    }

    private func deletePlanJoin(planId: String, userId joinerId: String) async throws {
        guard SupabaseAPI.isUUID(planId), SupabaseAPI.isUUID(joinerId) else { throw Err.api("That plan can't be changed.") }
        _ = try await call("/rest/v1/plan_joins", method: "DELETE",
                           params: ["plan_id": "eq.\(planId)", "user_id": "eq.\(joinerId)"])
    }

    /// Deletes a plan of yours, and with it who joined. Its link stops working.
    func deleteNightPlan(planId: String) async throws {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        guard SupabaseAPI.isUUID(planId) else { throw Err.api("That plan can't be changed.") }
        _ = try await call("/rest/v1/night_plans", method: "DELETE",
                           params: ["id": "eq.\(planId)", "user_id": "eq.\(uid)"])
    }
}

// MARK: - Nights people can join
// (supabase/migrations/20261228123000_nights_people_can_join.sql, not applied yet: until it is,
// `plansOpenToALink` is false and the app shows none of it.)
extension SupabaseAPI {
    /// Whether the server has `plan_invite`. Asked with no plan, it answers null and changes nothing.
    func plansOpenToALink() async -> Bool {
        guard isLoggedIn else { return false }
        return (try? await call("/rest/v1/rpc/plan_invite", method: "POST", body: [String: Any]())) != nil
    }

    /// The plan behind a link, or one of Your plans by its id. Nil when it isn't this person's to open.
    func fetchPlanInvite(token: String? = nil, planId: String? = nil) async throws -> PlanInvite? {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        var body: [String: Any] = [:]
        if let token { body["p_token"] = token }
        if let planId { body["p_plan"] = planId }
        return try PlanInvite.decode(try await call("/rest/v1/rpc/plan_invite", method: "POST", body: body))
    }

    /// "I'm in": "joined", "full" or "unavailable".
    func joinOpenPlan(token: String) async throws -> String {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        let data = try await call("/rest/v1/rpc/join_open_plan", method: "POST", body: ["p_token": token])
        return try decode(String.self, data)
    }

    /// Saves a plan open to whoever has its link, or changes one of yours (`planId`), and returns it.
    func savePlan(_ draft: PlanDraft, planId: String? = nil, calendar: Calendar = .current) async throws -> PlanInvite {
        guard let uid = userId else { throw Err.api("Sign in to send a plan.") }
        var body: [String: Any] = ["title": draft.title(calendar: calendar), "look": draft.look.rawValue,
                                   "starts_at": ISO8601DateFormatter().string(from: draft.startsAt),
                                   "stops": draft.stops.map(\.place.json)]
        var params = ["select": "id,share_token,title,starts_at,expires_at,stops,look,host_label"]
        if let planId {
            guard SupabaseAPI.isUUID(planId) else { throw Err.api("That plan can't be changed.") }
            params["id"] = "eq.\(planId)"
            params["user_id"] = "eq.\(uid)"
        } else {
            body["user_id"] = uid
            body["link_joins"] = true
        }
        let data = try await call("/rest/v1/night_plans", method: planId == nil ? "POST" : "PATCH", params: params,
                                  body: body, prefer: "return=representation", timeout: 12)
        guard let row = (try JSONSerialization.jsonObject(with: data) as? [[String: Any]])?.first,
              let id = row["id"] as? String, let token = row["share_token"] as? String, PlanJoinRules.isToken(token) else {
            throw Err.api("The server didn't send the plan back.")
        }
        return PlanInvite(id: id, token: token, title: row["title"] as? String ?? draft.title(calendar: calendar),
                          startsAt: draft.startsAt, stops: draft.stops.map(\.place), look: draft.look,
                          host: row["host_label"] as? String, isMine: true)
    }
}
