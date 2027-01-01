import Foundation
import LoreCore

/// Want to Try and your lists.
protocol ListsAPI: AnyObject {
    func fetchWantToTry() async throws -> [SBWantToTry]
    func addWantToTry(placeName: String, placeId: String?, lat: Double?, lng: Double?, note: String?,
                      sourceNightId: String?) async throws -> (row: SBWantToTry, created: Bool)
    func updateWantToTryNote(id: String, note: String) async throws -> SBWantToTry
    func deleteWantToTry(id: String) async throws
    func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws
    func fetchUserLists() async throws -> [SBUserList]
    func fetchUserListItems() async throws -> [SBListItem]
    func createUserList(name: String) async throws -> SBUserList
    func deleteUserList(id: String) async throws
    func addToUserList(listId: String, placeName: String, placeId: String?, lat: Double?, lng: Double?,
                       sourceNightId: String?) async throws -> SBListItem
    func removeFromUserList(itemId: String) async throws
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension ListsAPI {
    func addWantToTry(placeName: String, lat: Double?,
                      lng: Double?) async throws -> (row: SBWantToTry, created: Bool) {
        try await addWantToTry(placeName: placeName, placeId: nil, lat: lat, lng: lng, note: nil,
                               sourceNightId: nil)
    }
}

extension SupabaseAPI: ListsAPI {}

/// One row of the signed-in user's want-to-try list. A saved place uses the venue
/// name; a saved whole night uses the night title and carries `sourceNightId`.
struct SBWantToTry: Codable, Identifiable {
    let id: String
    let userId: String
    let placeName: String
    let placeId: String?
    let lat: Double?
    let lng: Double?
    let note: String?
    let sourceNightId: String?
    let createdAt: String
    let doneAt: String?
    enum CodingKeys: String, CodingKey {
        case id, lat, lng, note
        case userId = "user_id"
        case placeName = "place_name"
        case placeId = "place_id"
        case sourceNightId = "source_night_id"
        case createdAt = "created_at"
        case doneAt = "done_at"
    }
    var isDone: Bool { doneAt != nil }
}

/// One of the signed-in user's own lists (Lists v2, `lists` table).
struct SBUserList: Codable, Identifiable, Equatable {
    let id: String
    let userId: String
    let name: String
    let createdAt: String
    enum CodingKeys: String, CodingKey {
        case id, name
        case userId = "user_id"
        case createdAt = "created_at"
    }
}

/// One place (or whole night) on a list (Lists v2, `list_items` table).
struct SBListItem: Codable, Identifiable, Equatable {
    let id: String
    let listId: String
    let userId: String
    let placeName: String
    let placeId: String?
    let lat: Double?
    let lng: Double?
    let sourceNightId: String?
    let createdAt: String
    enum CodingKeys: String, CodingKey {
        case id, lat, lng
        case listId = "list_id"
        case userId = "user_id"
        case placeName = "place_name"
        case placeId = "place_id"
        case sourceNightId = "source_night_id"
        case createdAt = "created_at"
    }
}

/// Want-to-try matching key: trimmed, lowercased, internal whitespace collapsed.
/// "  Trick   Dog " and "trick dog" are the same place.
func normalizedPlaceName(_ name: String) -> String {
    name.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}

/// A save's night id as it is sent: trimmed, and nil when empty, so a blank id
/// saves a place rather than a night.
func wantToTryNightId(_ id: String?) -> String? {
    guard let t = id?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t
}

/// The open row that a new save duplicates, if any (BB-31). A saved night matches
/// only a row for the same night (`sourceNightId`), whatever either title says. A
/// place matches only a place row (no `sourceNightId`) with the same normalized
/// name. So two different nights both titled "Date night", or a place and a night
/// that share a name, are separate rows. This mirrors the database's two unique
/// indexes from 20261211210000_want_to_do_dedupe.sql.
func wantToTryDuplicate(placeName: String, sourceNightId: String?,
                        in open: [SBWantToTry]) -> SBWantToTry? {
    if let night = wantToTryNightId(sourceNightId) {
        return open.first { $0.sourceNightId == night }
    }
    let key = normalizedPlaceName(placeName)
    return open.first { $0.sourceNightId == nil && normalizedPlaceName($0.placeName) == key }
}

/// The open rows that logged stops tick off: place rows only (a saved night is
/// never done because a stop shares its title), with the same normalized name and,
/// when both sides carry a place id, the same id.
func wantToTryRowsDone(by stops: [(name: String, placeId: String?)],
                       in open: [SBWantToTry]) -> [SBWantToTry] {
    let logged = stops.map { (key: normalizedPlaceName($0.name), placeId: $0.placeId) }
        .filter { !$0.key.isEmpty }
    guard !logged.isEmpty else { return [] }
    return open.filter { row in
        guard row.sourceNightId == nil, row.doneAt == nil else { return false }
        let key = normalizedPlaceName(row.placeName)
        return logged.contains { stop in
            guard stop.key == key else { return false }
            if let a = row.placeId, let b = stop.placeId { return a == b }
            return true
        }
    }
}

extension SupabaseAPI {
    // MARK: Want to try

    /// The signed-in user's want-to-try rows, newest first.
    func fetchWantToTry() async throws -> [SBWantToTry] {
        guard let uid = userId else { return [] }
        return try await callForAllRows(SBWantToTry.self, "/rest/v1/want_to_do", params: [
            "user_id": "eq.\(uid)",
            "select": "*"
        ], order: "created_at.desc,id.asc")
    }

    /// Adds a row for the signed-in user. `user_id` always comes from this session,
    /// never from a feed post's author. If an open row is already the same thing
    /// (`wantToTryDuplicate`: the same night for a night, the same normalized name
    /// for a place), nothing is inserted and that row comes back with
    /// `created == false`. Something that only matches done rows gets a new open row.
    func addWantToTry(placeName: String, placeId: String? = nil, lat: Double? = nil, lng: Double? = nil,
                     note: String? = nil, sourceNightId: String? = nil) async throws -> (row: SBWantToTry, created: Bool) {
        guard let uid = userId else { throw Err.api("Sign in to save places.") }
        let name = placeName.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !name.isEmpty else { throw Err.api("Add a place name first.") }
        let nightId = wantToTryNightId(sourceNightId)
        let openBefore = try await openWantToTry(uid: uid)
        if let existing = wantToTryDuplicate(placeName: name, sourceNightId: nightId, in: openBefore) {
            return (existing, false)
        }
        var body: [String: Any] = ["user_id": uid, "place_name": name]
        if let p = placeId { body["place_id"] = p }
        if let la = lat { body["lat"] = la }
        if let ln = lng { body["lng"] = ln }
        if let n = note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty { body["note"] = n }
        if let s = nightId { body["source_night_id"] = s }
        let data: Data
        do {
            data = try await call("/rest/v1/want_to_do", method: "POST", body: body,
                                  prefer: "return=representation")
        } catch {
            // Two saves of the same thing can both pass the check above. A unique
            // index rejects the second insert, so hand back the row that won.
            guard let open = try? await openWantToTry(uid: uid) else { throw error }
            if let existing = wantToTryDuplicate(placeName: name, sourceNightId: nightId, in: open) {
                return (existing, false)
            }
            // Until 20261211210000_want_to_do_dedupe.sql is applied, the old index
            // allows one open row per name, night or place. Say so rather than
            // handing back a different night or place as if it were this one.
            if (error as? Err)?.isUniqueViolation == true,
               open.contains(where: { normalizedPlaceName($0.placeName) == normalizedPlaceName(name) }) {
                throw Err.api("Something called \u{201C}\(name)\u{201D} is already on your list. Tick it off or remove it, then save this one.")
            }
            throw error
        }
        guard let row = try decode([SBWantToTry].self, data).first else {
            throw Err.api("The server didn't send the saved row back.")
        }
        return (row, true)
    }

    /// Sets a row's note. An empty note clears the column.
    func updateWantToTryNote(id: String, note: String) async throws -> SBWantToTry {
        guard let uid = userId else { throw Err.api("Sign in to edit notes.") }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = ["note": NSNull()]
        if !trimmed.isEmpty { body["note"] = trimmed }
        let data = try await call("/rest/v1/want_to_do", method: "PATCH",
                                  params: ["id": "eq.\(id)", "user_id": "eq.\(uid)"],
                                  body: body, prefer: "return=representation")
        guard let row = try decode([SBWantToTry].self, data).first else {
            throw Err.api("That item is no longer on your list.")
        }
        return row
    }

    func deleteWantToTry(id: String) async throws {
        guard let uid = userId else { throw Err.api("Sign in to edit your list.") }
        _ = try await call("/rest/v1/want_to_do", method: "DELETE",
                           params: ["id": "eq.\(id)", "user_id": "eq.\(uid)"])
    }

    /// Marks the signed-in user's open place rows done when a logged stop matches
    /// (`wantToTryRowsDone`). Saved nights (rows with `source_night_id`) are never
    /// ticked off by a stop that shares their title.
    func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {
        guard let uid = userId else { return }
        guard stops.contains(where: { !normalizedPlaceName($0.name).isEmpty }) else { return }
        let open = try await openWantToTry(uid: uid)
        let hits = wantToTryRowsDone(by: stops, in: open)
        guard !hits.isEmpty else { return }
        let ids = hits.map { $0.id }.joined(separator: ",")
        _ = try await call("/rest/v1/want_to_do", method: "PATCH",
                           params: ["id": "in.(\(ids))", "user_id": "eq.\(uid)", "done_at": "is.null",
                                    "source_night_id": "is.null"],
                           body: ["done_at": ISO8601DateFormatter().string(from: Date())],
                           prefer: "return=minimal")
    }

    /// Open rows only (`done_at` is null), for the duplicate check and done-marking.
    private func openWantToTry(uid: String) async throws -> [SBWantToTry] {
        try await callForAllRows(SBWantToTry.self, "/rest/v1/want_to_do", params: [
            "user_id": "eq.\(uid)",
            "done_at": "is.null",
            "select": "*"
        ], order: "created_at.desc,id.asc")
    }

    // MARK: Lists v2 (behind LaunchFlags.listsV2; needs 20261217150000_lists.sql)

    /// The signed-in user's lists, oldest first.
    func fetchUserLists() async throws -> [SBUserList] {
        guard let uid = userId else { return [] }
        let data = try await call("/rest/v1/lists", params: [
            "user_id": "eq.\(uid)", "select": "*", "order": "created_at.asc"
        ])
        return try decode([SBUserList].self, data)
    }

    /// Every item on the signed-in user's lists, newest first.
    func fetchUserListItems() async throws -> [SBListItem] {
        guard let uid = userId else { return [] }
        // Up to 50 lists of 500 places, and the server answers at most 1,000 rows a request
        // (Supabase's default max rows): one unpaged request silently left the rest out, so counts,
        // ticks and "Already on" were wrong. Pages in a stable order until a short one.
        let page = UserLists.itemsPageSize
        var out: [SBListItem] = []
        while true {
            let data = try await call("/rest/v1/list_items", params: [
                "user_id": "eq.\(uid)", "select": "*", "order": "created_at.desc,id.asc",
                "limit": "\(page)", "offset": "\(out.count)"
            ])
            let rows = try decode([SBListItem].self, data)
            out += rows
            guard UserLists.needsAnotherPage(lastPageCount: rows.count, loaded: out.count) else { break }
        }
        return out
    }

    /// Makes a list. `user_id` always comes from this session. The name should already have
    /// passed `UserLists.checkNewName`.
    func createUserList(name: String) async throws -> SBUserList {
        guard let uid = userId else { throw Err.api("Sign in to make a list.") }
        let data = try await call("/rest/v1/lists", method: "POST",
                                  body: ["user_id": uid, "name": name], prefer: "return=representation")
        guard let row = try decode([SBUserList].self, data).first else {
            throw Err.api("The server didn't send the new list back.")
        }
        return row
    }

    func deleteUserList(id: String) async throws {
        guard let uid = userId else { throw Err.api("Sign in to edit your lists.") }
        _ = try await call("/rest/v1/lists", method: "DELETE",
                           params: ["id": "eq.\(id)", "user_id": "eq.\(uid)"])
    }

    /// Puts a place (or a whole night, when `sourceNightId` is set) on a list.
    func addToUserList(listId: String, placeName: String, placeId: String? = nil, lat: Double? = nil,
                       lng: Double? = nil, sourceNightId: String? = nil) async throws -> SBListItem {
        guard let uid = userId else { throw Err.api("Sign in to save places.") }
        let name = UserLists.cleanName(placeName)
        guard !name.isEmpty else { throw Err.api("Add a place name first.") }
        var body: [String: Any] = ["list_id": listId, "user_id": uid, "place_name": name]
        if let p = placeId { body["place_id"] = p }
        if let la = lat { body["lat"] = la }
        if let ln = lng { body["lng"] = ln }
        if let n = UserLists.nightId(sourceNightId) { body["source_night_id"] = n }
        let data = try await call("/rest/v1/list_items", method: "POST", body: body,
                                  prefer: "return=representation")
        guard let row = try decode([SBListItem].self, data).first else {
            throw Err.api("The server didn't send the saved place back.")
        }
        return row
    }

    func removeFromUserList(itemId: String) async throws {
        guard let uid = userId else { throw Err.api("Sign in to edit your lists.") }
        _ = try await call("/rest/v1/list_items", method: "DELETE",
                           params: ["id": "eq.\(itemId)", "user_id": "eq.\(uid)"])
    }
}
