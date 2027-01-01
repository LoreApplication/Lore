import Foundation
import LoreCore

/// Settings the server holds for the app, and error reports.
protocol AppConfigAPI: AnyObject {
    func postErrorReport(_ row: [String: Any]) async -> SupabaseAPI.ReportOutcome
    func fetchMinimumIOSVersion() async -> String?
    func fetchPeopleWebDensity() async -> PeopleWebDensity
    func fetchWebTierThresholds() async -> WebTierThresholds
    func fetchWebTierSeen() async -> Int?
    @discardableResult
    func setWebTierSeen(_ tier: Int) async -> Bool
}

extension SupabaseAPI: AppConfigAPI {}

extension SupabaseAPI {
    // MARK: Error reports

    enum ReportOutcome { case stored, rejected, retryLater }

    /// Inserts one row into `app_errors` as the logged-in user. Only
    /// `ErrorReporter` calls this. It goes through `send` for the session's
    /// renewal (a token about to run out, or a 401), with `reportsFailures`
    /// off, so a report that fails to send is never itself reported.
    func postErrorReport(_ row: [String: Any]) async -> ReportOutcome {
        guard isLoggedIn else { return .retryLater }
        guard JSONSerialization.isValidJSONObject(row),
              let body = try? JSONSerialization.data(withJSONObject: row) else { return .rejected }
        var rq = URLRequest(url: makeURL("/rest/v1/app_errors"))
        rq.httpMethod = "POST"
        rq.timeoutInterval = 20
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The app may insert but not read this table, so ask for nothing back.
        rq.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        rq.httpBody = body
        let sent = try? await Self.$reportsFailures.withValue(false) {
            try await send(rq, label: "POST /rest/v1/app_errors", asSession: true)
        }
        guard let (_, resp) = sent, let http = resp as? HTTPURLResponse else { return .retryLater }
        switch http.statusCode {
        case 200..<300: return .stored
        case 409: return .stored                         // this id is already there from an earlier try
        case 401, 403, 404, 408, 429: return .retryLater // session not renewed, table or grant not there yet, slow down
        case 400..<500: return .rejected                 // the row itself is the problem; trying again can't help
        default: return .retryLater                      // server trouble
        }
    }

    // MARK: App config

    /// `app_config.min_ios_version`, the oldest app version still allowed (AppVersionGate). Sent
    /// with the anon key so it works signed out and with an expired session. Nil on any failure:
    /// the caller then never blocks.
    func fetchMinimumIOSVersion() async -> String? {
        guard let data = try? await call("/rest/v1/app_config", params: [
            "key": "eq.\(AppVersionGate.minimumKey)",
            "select": "value",
        ], authd: false) else { return nil }
        return AppVersionGate.minimum(fromResponse: data)
    }

    /// The People web's density (`algo_params.people_web_*`, PeopleWebPicks.swift): how many faces
    /// and how one-night people fade. `standard` on any failure, or before those rows exist
    /// (supabase/migrations/20261219120000_people_web_density.sql).
    func fetchPeopleWebDensity() async -> PeopleWebDensity {
        guard isLoggedIn, let data = try? await call("/rest/v1/algo_params", params: [
            "key": "in.(\(PeopleWebDensity.keys.joined(separator: ",")))",
            "select": "key,value",
        ]) else { return .standard }
        return PeopleWebDensity.from(algoParamsResponse: data)
    }

    /// Where the People web's tiers start (`algo_params.web_tier_*`, PeopleWebTiers.swift).
    /// `standard` on any failure, or before those rows exist
    /// (supabase/migrations/20261220120001_web_tiers.sql).
    func fetchWebTierThresholds() async -> WebTierThresholds {
        guard isLoggedIn, let data = try? await call("/rest/v1/algo_params", params: [
            "key": "in.(\(WebTierThresholds.keys.joined(separator: ",")))",
            "select": "key,value",
        ]) else { return .standard }
        return WebTierThresholds.from(algoParamsResponse: data)
    }

    /// The highest web tier you've seen (`users.web_tier_seen`). Nil when nothing is kept yet,
    /// the column isn't on the server (the migration isn't applied), or it can't be read.
    func fetchWebTierSeen() async -> Int? {
        guard let uid = userId,
              let data = try? await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "web_tier_seen"])
        else { return nil }
        struct Row: Decodable { let web_tier_seen: Int? }
        return (try? decode([Row].self, data))?.first?.web_tier_seen
    }

    /// Keeps the highest web tier you've seen. The server never lets it go down. False when it
    /// didn't save (no column yet, offline): the phone's copy still holds it.
    @discardableResult
    func setWebTierSeen(_ tier: Int) async -> Bool {
        guard let uid = userId else { return false }
        do {
            _ = try await call("/rest/v1/users", method: "PATCH", params: ["id": "eq.\(uid)"],
                               body: ["web_tier_seen": tier], prefer: "return=minimal")
            return true
        } catch {
            return false
        }
    }
}
