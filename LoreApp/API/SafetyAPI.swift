import Foundation
import LoreCore

/// Blocking and reporting.
protocol SafetyAPI: AnyObject {
    var blockedIds: Set<String> { get }
    func isBlocked(_ id: String?) -> Bool
    @discardableResult
    func fetchBlockedIds() async throws -> Set<String>
    func fetchBlockedUsers() async throws -> [SBProfile]
    func blockUser(_ targetId: String) async throws
    func unblockUser(_ targetId: String) async throws
    func submitReport(_ target: ReportTarget, reason: ReportReason, note: String) async throws
}

extension SupabaseAPI: SafetyAPI {}

// MARK: - Reports + Blocks
//
// Backed by `reports`, `blocks` and the rules in
// supabase/migrations/20261208091000_report_block.sql. Until that file is applied these
// calls throw "… isn't switched on yet." and nothing else in the app changes.

/// Why something is being reported. The raw values are what the `reports.reason` check allows.
enum ReportReason: String, CaseIterable, Identifiable {
    case spam, harassment, inappropriate, other
    var id: String { rawValue }
    var label: String {
        switch self {
        case .spam: return "Spam"
        case .harassment: return "Harassment"
        case .inappropriate: return "Inappropriate content"
        case .other: return "Something else"
        }
    }
}

/// What a report is about, and the account behind it (who Block would block).
enum ReportTarget {
    case night(id: String, ownerId: String, ownerName: String)
    case comment(id: String, authorId: String, authorName: String)
    case user(id: String, name: String)

    /// The account that posted the night, wrote the comment, or is being reported.
    var userId: String {
        switch self {
        case .night(_, let id, _), .comment(_, let id, _), .user(let id, _): return id
        }
    }

    /// "@maya", or "this account" when the username isn't known.
    var handle: String {
        let name: String
        switch self {
        case .night(_, _, let n), .comment(_, _, let n), .user(_, let n): name = n
        }
        return name.isEmpty ? "this account" : "@\(name)"
    }

    /// Menu item and sheet title.
    var reportLabel: String {
        switch self {
        case .night: return "Report night"
        case .comment: return "Report comment"
        case .user: return "Report account"
        }
    }

    /// False for your own things, for sample content, and when logged out: there is nothing
    /// to report or block, so the menu doesn't show.
    var isActionable: Bool {
        let api = SupabaseAPI.shared
        guard api.isLoggedIn, let me = api.userId, SupabaseAPI.isUUID(userId),
              userId.lowercased() != me.lowercased() else { return false }
        switch self {
        case .night(let id, _, _), .comment(let id, _, _): return SupabaseAPI.isUUID(id)
        case .user: return true
        }
    }
}

extension SupabaseAPI {
    /// `reports.note` allows 1000 characters, counted the way `unicodeScalars` does.
    static let reportNoteMaxLength = 1000

    static let kBlocked = "sb.blocked"

    /// Ids (lowercased) of the accounts the signed-in user has blocked, as last heard from the
    /// server. Kept in UserDefaults so every query can check it without a request, and cleared
    /// with the session. The server enforces blocks on its own; this is for what's on screen.
    var blockedIds: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: SupabaseAPI.kBlocked) ?? [])
    }

    func isBlocked(_ id: String?) -> Bool {
        guard let id = id else { return false }
        return blockedIds.contains(id.lowercased())
    }

    /// `items` without anyone in `blocked` (lowercased ids, as `blockedIds` stores them),
    /// in the same order. Every list of people built from search, contacts or follows goes
    /// through this, so a blocked account never shows up as someone to find, follow or tag.
    /// The server hides blocked accounts too; this covers what's already on the phone.
    static func removingBlocked<T>(_ items: [T], blocked: Set<String>, id: (T) -> String) -> [T] {
        guard !blocked.isEmpty else { return items }
        return items.filter { !blocked.contains(id($0).lowercased()) }
    }

    private func rememberBlocked(_ ids: Set<String>) {
        UserDefaults.standard.set(ids.sorted(), forKey: SupabaseAPI.kBlocked)
    }

    private struct BlockRow: Decodable {
        let blockedId: String
        enum CodingKeys: String, CodingKey { case blockedId = "blocked_id" }
    }

    /// The signed-in user's blocks, newest first. Only ever their own: nobody can read who
    /// has blocked them.
    private func fetchBlockRows(uid: String) async throws -> [BlockRow] {
        do {
            let data = try await call("/rest/v1/blocks", params: [
                "blocker_id": "eq.\(uid)",
                "select": "blocked_id",
                "order": "created_at.desc"
            ])
            return try decode([BlockRow].self, data)
        } catch Err.missingTable(_) {
            throw Err.api("Blocking isn't switched on yet.")
        } catch is Err {
            throw Err.api("Couldn't load the people you've blocked. Try again.")
        }
    }

    /// Who the signed-in user has blocked, newest first, remembered on this phone. An answer read
    /// before a block or unblock made here is never remembered: it would put the person back
    /// (`FreshLoads`).
    private func freshBlockedIds(uid: String) async throws -> [String] {
        while true {
            let ticket = blockLock.withLock { blockLoads.startLoad() }
            let ids = try await fetchBlockRows(uid: uid).map { $0.blockedId }
            let answer = blockLock.withLock { () -> FreshLoads.Answer in
                let answer = blockLoads.answer(ticket)
                // A log out while this was in flight has already cleared the list. Leave it cleared.
                if answer == .apply, userId == uid { rememberBlocked(Set(ids.map { $0.lowercased() })) }
                return answer
            }
            switch answer {
            case .apply:
                return ids
            case .askAgain:
                continue
            case .drop:
                // The list on this phone is newer: these, without anyone it doesn't have, and with
                // anyone it has that isn't here yet.
                let now = blockedIds
                let known = Set(ids.map { $0.lowercased() })
                return now.subtracting(known).sorted() + ids.filter { now.contains($0.lowercased()) }
            }
        }
    }

    /// A block or unblock ended. `change` is made to the remembered list when it saved. A load that
    /// came back meanwhile was dropped, so the list is loaded again.
    private func blockChangeEnded(uid: String, _ change: ((Set<String>) -> Set<String>)?) {
        let reload = blockLock.withLock { () -> Bool in
            if let change, userId == uid { rememberBlocked(change(blockedIds)) }
            return blockLoads.endChange()
        }
        if reload { Task { await BlockList.shared.refresh() } }
    }

    /// Asks the server who the signed-in user has blocked and remembers the answer.
    @discardableResult
    func fetchBlockedIds() async throws -> Set<String> {
        guard let uid = userId else { return [] }
        return Set(try await freshBlockedIds(uid: uid).map { $0.lowercased() })
    }

    /// The accounts the signed-in user has blocked, newest block first, for the Blocked people
    /// list. An account whose profile can't be read still gets a row, so it can be unblocked.
    func fetchBlockedUsers() async throws -> [SBProfile] {
        guard let uid = userId else { return [] }
        let ids = try await freshBlockedIds(uid: uid)
        var profiles: [String: SBProfile] = [:]
        for chunk in chunked(ids) {
            let data = try await call("/rest/v1/public_profiles", params: [
                "id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,username,display_name,avatar_url"
            ])
            for row in try decode([SBProfile].self, data) { profiles[row.id.lowercased()] = row }
        }
        return ids.map { id in
            profiles[id.lowercased()] ?? SBProfile(id: id, username: "", phone: nil, displayName: nil,
                                                   bio: nil, avatarUrl: nil, tasteTags: nil, inviteCode: nil)
        }
    }

    /// Blocks an account. Blocking someone who is already blocked is a no-op, not an error.
    /// The server removes the follows between the two accounts and hides each one's nights,
    /// tags, likes and comments from the other.
    func blockUser(_ targetId: String) async throws {
        guard let uid = userId, SupabaseAPI.isUUID(targetId),
              targetId.lowercased() != uid.lowercased() else {
            throw Err.api("Couldn't block that account.")
        }
        blockLock.withLock { blockLoads.beginChange() }
        var saved: ((Set<String>) -> Set<String>)? = nil
        defer { blockChangeEnded(uid: uid, saved) }
        do {
            _ = try await call("/rest/v1/blocks", method: "POST",
                               params: ["on_conflict": "blocker_id,blocked_id"],
                               body: ["blocker_id": uid, "blocked_id": targetId],
                               prefer: "resolution=ignore-duplicates,return=minimal")
        } catch Err.missingTable(_) {
            throw Err.api("Blocking isn't switched on yet.")
        } catch is Err {
            throw Err.api("Couldn't block that account. Try again.")
        }
        saved = { $0.union([targetId.lowercased()]) }
        OfflineCopies.forget(person: targetId)
    }

    /// Removes a block. Hidden nights and comments can be seen again; the follows that the
    /// block removed do not come back.
    func unblockUser(_ targetId: String) async throws {
        guard let uid = userId, SupabaseAPI.isUUID(targetId) else {
            throw Err.api("Couldn't unblock that account.")
        }
        blockLock.withLock { blockLoads.beginChange() }
        var saved: ((Set<String>) -> Set<String>)? = nil
        defer { blockChangeEnded(uid: uid, saved) }
        do {
            _ = try await call("/rest/v1/blocks", method: "DELETE",
                               params: ["blocker_id": "eq.\(uid)", "blocked_id": "eq.\(targetId)"])
        } catch Err.missingTable(_) {
            throw Err.api("Blocking isn't switched on yet.")
        } catch is Err {
            throw Err.api("Couldn't unblock that account. Try again.")
        }
        saved = { $0.subtracting([targetId.lowercased()]) }
    }

    /// Trimmed, and cut to what the database accepts.
    static func clampedReportNote(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.unicodeScalars.count > reportNoteMaxLength else { return trimmed }
        return String(String.UnicodeScalarView(trimmed.unicodeScalars.prefix(reportNoteMaxLength)))
    }

    /// Sends a report. Reports are write-only: nothing here, or anywhere else in the app, can
    /// read one back. The server works out whose night or comment it is and who sent the report,
    /// so neither is sent from here. Reporting the same thing twice is a no-op, not an error.
    func submitReport(_ target: ReportTarget, reason: ReportReason, note: String) async throws {
        guard isLoggedIn, target.isActionable else {
            throw Err.api("Couldn't send your report.")
        }
        var body: [String: Any] = ["reason": reason.rawValue]
        switch target {
        case .night(let id, _, _):
            body["target_type"] = "night"
            body["target_night_id"] = id
        case .comment(let id, _, _):
            body["target_type"] = "comment"
            body["target_comment_id"] = id
        case .user(let id, _):
            body["target_type"] = "user"
            body["target_user_id"] = id
        }
        let text = SupabaseAPI.clampedReportNote(note)
        if !text.isEmpty { body["note"] = text }
        do {
            _ = try await call("/rest/v1/reports", method: "POST", body: body, prefer: "return=minimal")
        } catch Err.missingTable(_) {
            throw Err.api("Reporting isn't switched on yet.")
        } catch Err.http(_, let code, let message) {
            // 23505: this person already has an open report on this thing.
            if code == "23505" { return }
            // P0001: the database's own one-line reason ("That night is no longer there.").
            throw Err.api(code == "P0001" ? message : "Couldn't send your report. Try again.")
        }
    }
}
