import Foundation
import LoreCore

// What saving or editing a night sends, and how a save can fail.

/// One stop as sent by `syncNight`.
struct SyncStop {
    let id: String
    let name: String
    let category: Category
    let subtype: String?
    let area: String?
    let highlight: Bool
    let bucket: Bucket?
    let categoryRank: Int?
    let timeMinutes: Int?
    let latitude: Double?
    let longitude: Double?
    /// A stop on your night that you haven't ranked ("I was there" on a shared route): saved as it
    /// is. False for one just added on Edit night, which is held until it is ranked.
    var savesUnranked = false
    /// When the night's last stop ended. Saved on its own, or with an edit (`patchStops`).
    var leftMinutes: Int? = nil
}

/// One stop to insert or patch, with the `sort_order` it should have on the night.
struct StopWrite {
    let sortOrder: Int
    let stop: SyncStop
}

/// How an Edit Night save lines up with the stop rows already stored for that night.
struct EditedStopSync {
    /// Stops that are not on the server yet: ranked ones, with their rank in the same row, and
    /// ones on the night with no rank (`SyncStop.savesUnranked`).
    let insert: [StopWrite]
    /// Ids that already have a row. The row stays; time, highlight, and order are patched.
    let update: [StopWrite]
    /// Server ids the edit removed.
    let deleteIds: [String]
}

/// Splits an edited night's stops into inserts, updates, and deletes.
/// `ordered` is timeline order; its index is `sort_order`. A ranked stop is inserted when its
/// id is not already a row, so a failed insert is retried next save instead of patched into
/// nothing. A stop with no rank and no row is only inserted when it says so
/// (`SyncStop.savesUnranked`). The others are the stops just added in Edit Night, held on the phone until they are
/// ranked (`EditNightNewStops`); they keep their slot, so the others' `sort_order` leaves
/// room for them. Ids that are not uuids are ignored (they only exist on this phone).
/// Only a stop in `removed` is deleted: any other the server has and `ordered` doesn't was added
/// elsewhere (another phone) and stays. With `removed` nil, `ordered` is the whole night.
func planEditedStopSync(ordered: [SyncStop], serverStopIds: [String],
                        removed: Set<String>? = nil) -> EditedStopSync {
    let server = Set(serverStopIds.map { $0.lowercased() })
    var insert: [StopWrite] = []
    var update: [StopWrite] = []
    var wanted = Set<String>()
    for (index, stop) in ordered.enumerated() where isServerUUID(stop.id) {
        let key = stop.id.lowercased()
        wanted.insert(key)
        let write = StopWrite(sortOrder: index, stop: stop)
        if server.contains(key) {
            update.append(write)
        } else if (stop.bucket != nil && stop.categoryRank != nil) || stop.savesUnranked {
            insert.append(write)
        }
    }
    let gone = removed.map { Set($0.map { $0.lowercased() }) }
    let deleteIds = serverStopIds.filter {
        !wanted.contains($0.lowercased()) && gone?.contains($0.lowercased()) != false
    }
    return EditedStopSync(insert: insert, update: update, deleteIds: deleteIds)
}

/// JSON for one `stops` row. The same fields `syncNight` posts, so a stop added in Edit Night
/// lands as its own row the same way a stop on a new night does.
/// Ranking columns are added only when `includeRanking` is true and the stop has them,
/// so patching an already-ranked stop does not clear its bucket.
func stopRowBody(_ stop: SyncStop, nightId: String, sortOrder: Int, includeRanking: Bool) -> [String: Any] {
    var row: [String: Any] = [
        "id": stop.id,
        "night_id": nightId,
        "name": stop.name,
        "category": stop.category.rawValue,
        "highlight": stop.highlight,
        "sort_order": sortOrder,
        "subtype": stop.subtype.map { $0 as Any } ?? NSNull(),
        "area": stop.area.map { $0 as Any } ?? NSNull(),
        "time_minutes": stop.timeMinutes.map { $0 as Any } ?? NSNull()
    ]
    if PrivatePlace.isPrivate(subtype: stop.subtype) {
        // Someone's place: never a map spot (stops_place_kind_check), and only people who were
        // there see the row. Set on insert; an existing stop's place_kind isn't changed by an edit.
        if includeRanking { row["place_kind"] = "private" }
    } else if let lat = stop.latitude, let lng = stop.longitude {
        row["latitude"] = lat
        row["longitude"] = lng
    }
    if includeRanking {
        if let bucket = stop.bucket { row["bucket"] = bucket.rawValue }
        if let rank = stop.categoryRank { row["category_rank"] = rank }
    }
    return row
}

/// The `stops` rows `syncNight` inserts for a new night, in night order (index is `sort_order`).
/// Rank columns are always included, so a ranked stop is never sent without its rank.
func syncNightStopRows(_ stops: [SyncStop], nightId: String) -> [[String: Any]] {
    stops.enumerated().map { i, s in
        stopRowBody(s, nightId: nightId, sortOrder: i, includeRanking: true)
    }
}

/// The `stops` rows an Edit Night save inserts for its new stops, each with the `sort_order` of
/// its slot on the timeline. Rank columns are always included; `planEditedStopSync` only puts
/// stops that have both a bucket and a category_rank in `insert`, so every row carries its rank.
func editedStopInsertRows(_ inserts: [StopWrite], nightId: String) -> [[String: Any]] {
    inserts.map { stopRowBody($0.stop, nightId: nightId, sortOrder: $0.sortOrder, includeRanking: true) }
}

/// Whether a failed stops insert (`syncNight`, or new stops in `saveEditedStops`) is sent once
/// more without coordinates: only when a column other than a rank column is missing (the
/// stop_coordinates migration) and the rows have coordinates. A missing rank column is never
/// retried, so the insert fails instead of saving stops without their rank.
func retriesSyncStopsWithoutCoordinates(_ error: Error, rows: [[String: Any]]) -> Bool {
    guard (error as? SupabaseAPI.Err)?.isMissingColumn == true,
          !isMissingRankingColumn(error.localizedDescription) else { return false }
    return rows.contains { $0["latitude"] != nil }
}

/// The same rows without `latitude` and `longitude`. Every other column, rank included, stays.
func stopRowsWithoutCoordinates(_ rows: [[String: Any]]) -> [[String: Any]] {
    rows.map { row in
        var copy = row
        copy.removeValue(forKey: "latitude")
        copy.removeValue(forKey: "longitude")
        return copy
    }
}

/// Whether a saved stop is at another place than its row says ("Change place"): another name, someone's
/// place or no longer, or another map spot. A stop with no spot here says nothing about the row's.
func stopPlaceChanged(_ mine: SyncStop, from saved: SBStopRef) -> Bool {
    if let name = saved.name, !sameStopName(name, mine.name) { return true }
    let isPrivate = PrivatePlace.isPrivate(subtype: mine.subtype)
    if isPrivate != PrivatePlace.isPrivate(subtype: saved.subtype) { return true }
    guard !isPrivate, let lat = mine.latitude, let lng = mine.longitude else { return false }
    guard let savedLat = saved.latitude, let savedLng = saved.longitude else { return true }
    return abs(lat - savedLat) > 0.000_001 || abs(lng - savedLng) > 0.000_001
}

/// Fields an existing stop row can change in Edit Night. The id stays, and rank columns are left alone.
func stopDetailPatch(_ stop: SyncStop, sortOrder: Int) -> [String: Any] {
    var row = stopRowBody(stop, nightId: "", sortOrder: sortOrder, includeRanking: false)
    row.removeValue(forKey: "id")
    row.removeValue(forKey: "night_id")
    // The app may not update coordinates: "Change place" sends the whole place (`setStopPlace`).
    row.removeValue(forKey: "latitude")
    row.removeValue(forKey: "longitude")
    return row
}

/// The `stops` row `SupabaseAPI.saveRankedNewStop` inserts when the server doesn't have
/// `add_stop_with_rank` yet, and always for someone's place: the same columns `syncNight` posts, with the bucket and
/// category_rank in that one row, so the stop still can't land without its rank.
/// Nil without a stop id (the app always has one; a row needs it to match the phone's).
func rankedStopRow(_ p: AddStopWithRankParams) -> [String: Any]? {
    guard let id = p.stopId else { return nil }
    let stop = SyncStop(id: id, name: p.name, category: p.category, subtype: p.subtype, area: p.area,
                        highlight: p.highlight, bucket: p.bucket, categoryRank: p.categoryRank,
                        timeMinutes: p.timeMinutes, latitude: p.latitude, longitude: p.longitude)
    var row = stopRowBody(stop, nightId: p.nightId, sortOrder: p.sortOrder ?? 0, includeRanking: true)
    if p.sortOrder == nil { row.removeValue(forKey: "sort_order") }
    if let lat = p.latitude, let lng = p.longitude, !(lat.isFinite && lng.isFinite) {
        row.removeValue(forKey: "latitude")
        row.removeValue(forKey: "longitude")
    }
    return row
}

/// How `syncNight` writes a new night's stops. Index in `stops` is each stop's `sort_order`.
struct NewNightStopWrites {
    /// Ranked stops, in timeline order: each saved with its rank in one call,
    /// `add_stop_with_rank` (through `SupabaseAPI.saveRankedNewStop`).
    let ranked: [AddStopWithRankParams]
    /// Anything else (a stop with no bucket or no category rank), as plain `stops` rows with
    /// whatever rank columns the stop has.
    let rows: [[String: Any]]
}

/// Splits a new night's stops for `syncNight`. Every ranked stop goes through
/// `add_stop_with_rank`, whatever the night's insert found; a stop is never sent without its rank.
/// The rest are `syncNightStopRows` rows, each keeping its place on the night as `sort_order`.
func newNightStopWrites(_ stops: [SyncStop], nightId: String) -> NewNightStopWrites {
    var ranked: [AddStopWithRankParams] = []
    var rows: [[String: Any]] = []
    let allRows = syncNightStopRows(stops, nightId: nightId)
    for (i, s) in stops.enumerated() {
        if let bucket = s.bucket, let rank = s.categoryRank {
            ranked.append(AddStopWithRankParams(
                nightId: nightId, stopId: s.id, name: s.name, category: s.category,
                subtype: s.subtype, area: s.area, highlight: s.highlight,
                sortOrder: i, timeMinutes: s.timeMinutes,
                latitude: s.latitude, longitude: s.longitude,
                bucket: bucket, categoryRank: rank))
        } else {
            rows.append(allRows[i])
        }
    }
    return NewNightStopWrites(ranked: ranked, rows: rows)
}

extension AddStopWithRankParams {
    /// The same stop and rank with no coordinates, for a server without the
    /// stop_coordinates migration (as `syncNight`'s row insert has always retried).
    var withoutCoordinates: AddStopWithRankParams {
        AddStopWithRankParams(nightId: nightId, stopId: stopId, name: name, category: category,
                              subtype: subtype, area: area, highlight: highlight,
                              sortOrder: sortOrder, timeMinutes: timeMinutes,
                              latitude: nil, longitude: nil,
                              bucket: bucket, categoryRank: categoryRank)
    }
}

/// Splits a new night's staged stop photos for `syncNight` once its stops have been sent:
/// photos of stops that reached the server (`savedStopIds`, which counts a 23505 "already saved")
/// still upload; only photos of stops that didn't save are marked failed. A photo belongs to the
/// stop at its `sortOrder`, the same match `uploadStagedStopPhotos` makes, or to its `stopId`
/// when it already has one.
func stagedPhotosBySavedStop(_ staged: [PendingStopPhoto], stops: [SyncStop],
                             savedStopIds: Set<String>) -> (saved: [PendingStopPhoto], unsaved: [PendingStopPhoto]) {
    let saved = Set(savedStopIds.map { $0.lowercased() })
    var upload: [PendingStopPhoto] = []
    var failed: [PendingStopPhoto] = []
    for item in staged {
        let stopId = item.stopId ?? (stops.indices.contains(item.sortOrder) ? stops[item.sortOrder].id : nil)
        if let stopId, saved.contains(stopId.lowercased()) {
            upload.append(item)
        } else {
            failed.append(item)
        }
    }
    return (upload, failed)
}

/// Rank fields for a night that already exists on the server.
struct NightRankRow {
    let id: String
    let bucket: Bucket
    let rankIndex: Int
    let score: Double?
}

/// Rank fields for a stop that already exists on the server.
struct StopRankRow {
    let id: String
    let bucket: Bucket
    let categoryRank: Int
}

/// The night (or stop) saved, but the server has no ranking columns yet.
struct RankingColumnsMissingError: LocalizedError {
    /// Other things that didn't save alongside, e.g. tagged friends. Shown after the main line.
    var alsoFailed: [String] = []
    var errorDescription: String? {
        (["Your night saved, but rankings aren't stored on the server until the ranking migration is applied."]
         + alsoFailed).joined(separator: " ")
    }
}

/// The line shown when a new night's friend tags didn't reach the server. Pure, so it can be tested.
/// `reason` is a plain sentence (`plainMessage`); raw server text in it shows as "Try again."
func nightTagsFailedMessage(count: Int, reason: String) -> String {
    let who = count == 1 ? "1 tagged friend" : "\(count) tagged friends"
    return "Your night saved, but \(who) didn't. \(plainReason(reason))"
}

/// You already have your own copy of the friend's night this one was ranked from (a second phone, or
/// a save that landed before the app was closed). Nothing was saved: `copyId` is the one you have.
struct AlreadyRankedCopyError: LocalizedError {
    let copyId: String
    var errorDescription: String? { "You already ranked this night, so this copy wasn't kept." }
}

/// The night row saved, but inserting its stops failed.
struct NightSavedStopsFailedError: LocalizedError {
    let reason: String
    /// Other things that didn't save alongside, e.g. tagged friends. Shown after the main line.
    var alsoFailed: [String] = []
    /// How many of the night's `total` stops reached the server before the failure. Each
    /// ranked stop is its own call, so a dropped connection can leave some saved.
    var saved: Int = 0
    var total: Int = 0
    /// Whether the stops that didn't save can work on their own later (`sendFailureKind`).
    var kind: SendFailureKind = .refused
    var errorDescription: String? {
        ([nightSavedStopsMessage(saved: saved, total: total, reason: reason)] + alsoFailed)
            .joined(separator: " ")
    }
}

/// The banner line when a new night saved but not all of its stops did.
/// `reason` is a plain sentence (`plainMessage`); raw server text in it shows as "Try again."
func nightSavedStopsMessage(saved: Int, total: Int, reason: String) -> String {
    let why = plainReason(reason)
    // Every stop is there: only the last one's end is still to send.
    if total > 0, saved == total { return "Your night saved, but when you left didn't. \(why)" }
    guard saved > 0, total > saved else { return "Your night saved, but its stops didn't. \(why)" }
    return "Your night saved, but \(total - saved) of its \(total) stops didn't. \(why)"
}

/// True when a stop insert failed because a stop with that id is already saved: Postgres
/// 23505. On `stops` the primary key is the only unique constraint, so it can only mean that.
/// Re-sending a half-saved night hits it for the stops that made it the first time.
func isStopAlreadySaved(_ error: Error) -> Bool {
    if case .http(_, let code, _)? = error as? SupabaseAPI.Err { return code == "23505" }
    return false
}

/// Edit Night changed the stops, but writing those rows failed.
/// `reason` is a plain sentence (`plainMessage`); raw server text in it shows as "Try again."
struct EditedStopsFailedError: LocalizedError {
    let reason: String
    /// Whether the write can work on its own later (`sendFailureKind`).
    var kind: SendFailureKind = .refused
    var errorDescription: String? { "Your stop changes didn't save. \(plainReason(reason))" }
}
