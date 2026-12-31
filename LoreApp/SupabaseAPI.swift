import Foundation
import Combine
import UIKit
import LoreCore

// MARK: - Response models

struct SBAuthResponse: Codable {
    let accessToken: String
    let refreshToken: String
    let user: SBUser
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case user
    }
}
struct SBUser: Codable { let id: String }

struct SBProfile: Codable, Identifiable {
    let id: String
    let username: String
    let phone: String?
    let displayName: String?
    let bio: String?
    let avatarUrl: String?
    let tasteTags: [String]?
    let inviteCode: String?
    /// Only from `match_contacts`: which of *your own* numbers sent for matching found this
    /// person, exactly as you sent it. Never their stored phone. Nil from servers that
    /// predate the column (BB-16) and from every other endpoint.
    var matchedPhone: String? = nil
    /// Only from `match_contact_hashes`: which of the hashes you sent found this person, as you
    /// sent it (lowercase hex). Never anything stored about them.
    var matchedHash: String? = nil
    enum CodingKeys: String, CodingKey {
        case id, username, phone, bio
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case tasteTags = "taste_tags"
        case inviteCode = "invite_code"
        case matchedPhone = "matched_phone"
        case matchedHash = "matched_hash"
    }
}

struct SBProfileSlim: Codable {
    let username: String
    let avatarUrl: String?
    enum CodingKeys: String, CodingKey {
        case username
        case avatarUrl = "avatar_url"
    }
}

/// One page of `SupabaseAPI.fetchRankedFeed(offset:)`.
struct RankedFeedPage {
    let nights: [SBNight]
    /// `feed_score` by night id (lowercased). Empty when `isRanked` is false.
    let scores: [String: Double]
    /// False when the server has no `ranked_feed` yet and this is the chronological page.
    let isRanked: Bool
    /// Ranked pages: how many rows the server sent, before blocked people's nights were dropped.
    /// The next page's offset and "was that the last ranked page?" go by this, not `nights.count`.
    var serverCount: Int? = nil
}

/// One `night_tags` row as embedded on a feed night. `tagged` is the tagged user's
/// profile, and is nil when the reader isn't allowed to see that user.
struct SBNightTag: Codable {
    let taggedUserId: String?
    var tagged: SBProfileSlim?
    enum CodingKeys: String, CodingKey {
        case taggedUserId = "tagged_user_id"
        case tagged
    }
}

struct SBStopRow: Codable {
    let id: String?
    let name: String
    let category: String
    let subtype: String?
    let area: String?
    let highlight: Bool
    let sortOrder: Int?
    let timeMinutes: Int?
    /// Null for stops saved before the stop_coordinates migration, and for names MapKit never resolved.
    let latitude: Double?
    let longitude: Double?
    var bucket: String? = nil
    var categoryRank: Int? = nil
    /// "venue" or "private" (a house party). Nil when the select didn't ask for it.
    var placeKind: String? = nil
    /// `stops.left_minutes`: when the night's last stop ended. Nil until its migration is applied.
    var leftMinutes: Int? = nil

    /// The end shown on a night other people open. Not someone's place: when a home emptied isn't theirs
    /// to see.
    var shownLeft: Int? {
        placeKind == "private" || PrivatePlace.isPrivate(subtype: subtype) ? nil : leftMinutes
    }
    enum CodingKeys: String, CodingKey {
        case id, name, category, subtype, area, highlight, latitude, longitude, bucket
        case placeKind = "place_kind"
        case sortOrder = "sort_order"
        case timeMinutes = "time_minutes"
        case categoryRank = "category_rank"
        case leftMinutes = "left_minutes"
    }
}

/// What `public_night` returns: the public version of a night, for someone signed in who isn't
/// tagged on it and doesn't follow its owner (docs/night-link.md). Only what the public page
/// shows: no score, ratings, takes, photos, areas or coordinates.
struct SBPublicNight: Decodable, Equatable {
    struct Stop: Decodable, Equatable {
        let name: String
        /// Only for the stop's icon.
        let category: String?
        let sortOrder: Int?
        let timeMinutes: Int?
        /// "private" for a house party and the like.
        let placeKind: String?
        enum CodingKeys: String, CodingKey {
            case name, category
            case sortOrder = "sort_order"
            case timeMinutes = "time_minutes"
            case placeKind = "place_kind"
        }
    }

    /// Everyone who was there, the owner included.
    struct Person: Decodable, Equatable {
        let id: String
        let username: String?
        let displayName: String?
        /// True when the server doesn't say.
        let isPrivate: Bool
        enum CodingKeys: String, CodingKey {
            case id, username
            case displayName = "display_name"
            case isPrivate = "is_private"
        }

        init(id: String, username: String?, displayName: String?, isPrivate: Bool) {
            self.id = id
            self.username = username
            self.displayName = displayName
            self.isPrivate = isPrivate
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            username = try? c.decodeIfPresent(String.self, forKey: .username)
            displayName = try? c.decodeIfPresent(String.self, forKey: .displayName)
            isPrivate = (try? c.decodeIfPresent(Bool.self, forKey: .isPrivate)) ?? true
        }
    }

    let id: String
    let userId: String
    let title: String
    let date: String
    let stops: [Stop]
    let people: [Person]

    enum CodingKeys: String, CodingKey {
        case id, title, date, stops, people
        case userId = "user_id"
    }

    init(id: String, userId: String, title: String, date: String, stops: [Stop], people: [Person]) {
        self.id = id
        self.userId = userId
        self.title = title
        self.date = date
        self.stops = stops
        self.people = people
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userId = try c.decode(String.self, forKey: .userId)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        date = (try? c.decodeIfPresent(String.self, forKey: .date)) ?? ""
        stops = (try? c.decodeIfPresent([Stop].self, forKey: .stops)) ?? []
        people = (try? c.decodeIfPresent([Person].self, forKey: .people)) ?? []
    }
}

/// A `night_photos` row embedded in a night. `stopId` is nil for night-level photos, and always nil
/// when the select didn't ask for `stop_id` (that column only exists after its migration).
struct SBPhotoRow: Codable {
    let url: String
    let stopId: String?
    /// `night_photos.id`, for the night's cover photo. Nil when the select didn't ask for it.
    var id: String? = nil
    enum CodingKeys: String, CodingKey {
        case url, id
        case stopId = "stop_id"
    }
}

/// The parts of a `stops` row that photo matching needs.
struct SBStopRef: Codable {
    let id: String
    let nightId: String?
    let name: String?
    let sortOrder: Int?
    /// The starred stop. Its first photo is the night's cover until one is chosen.
    var highlight: Bool? = nil
    /// With the name, which place it is (`stopPlaceChanged`).
    var subtype: String? = nil
    var latitude: Double? = nil
    var longitude: Double? = nil
    enum CodingKeys: String, CodingKey {
        case id, name, highlight, subtype, latitude, longitude
        case nightId = "night_id"
        case sortOrder = "sort_order"
    }
}

/// A `night_photos` row fetched on its own rather than embedded in a night.
struct SBNightPhotoRow: Codable {
    let nightId: String
    let url: String
    let stopId: String?
    /// `night_photos.id`, for the night's cover photo.
    var id: String? = nil
    enum CodingKeys: String, CodingKey {
        case url, id
        case nightId = "night_id"
        case stopId = "stop_id"
    }
}

/// A night as `fetchEditedNight` asks for it.
struct EditedNightRow: Decodable {
    struct Stop: Decodable {
        let id: String
        let name: String
        let category: String
        let subtype: String?
        let area: String?
        let highlight: Bool?
        let sort_order: Int?
        let time_minutes: Int?
        let left_minutes: Int?
    }
    let title: String
    let person: String
    let date: String
    let stops: [Stop]?

    var snapshot: NightEditSnapshot {
        let ordered = (stops ?? []).enumerated().sorted { a, b in
            let sa = a.element.sort_order ?? Int.max, sb = b.element.sort_order ?? Int.max
            return sa != sb ? sa < sb : a.offset < b.offset
        }.map(\.element)
        return NightEditSnapshot(title: title, person: person, date: date, stops: ordered.enumerated().map { i, s in
            // An unknown category reads as `.other`, as in `buildLibraryDatabase`.
            NightEditSnapshot.Stop(id: s.id, name: s.name, category: (Category(rawValue: s.category) ?? .other).rawValue,
                                   subtype: s.subtype, area: s.area, highlight: s.highlight ?? false,
                                   timeMinutes: s.time_minutes,
                                   leftMinutes: i == ordered.count - 1 ? NightEnd.kept(s.left_minutes, after: s.time_minutes) : nil)
        })
    }
}

struct SBNight: Codable, Identifiable {
    let id: String
    let userId: String
    let title: String
    let person: String
    let date: String
    let score: Double?
    let createdAt: String
    let stops: [SBStopRow]?
    /// Filled from `public_profiles` after the fetch; the users table only returns your own row.
    var users: SBProfileSlim?
    /// URLs are replaced with signed URLs after the fetch when signing succeeds.
    var nightPhotos: [SBPhotoRow]?
    /// Absent when the feed had to be fetched without the `night_tags` embed.
    var nightTags: [SBNightTag]?
    var bucket: String? = nil
    var rankIndex: Int? = nil
    /// The friend's night this one was ranked from ("Rank it too"). Null on your own nights,
    /// on rows saved before the column existed, and when the original was deleted.
    /// Only `fetchMyLibrary`'s richest select asks for it.
    var taggedFromNightId: String? = nil
    /// `nights.cover_photo_id`: the photo its owner chose as the cover. Never in a nights select
    /// (the column may not exist yet); `fetchCoverPhotoIds` fills it in afterwards.
    var coverPhotoId: String? = nil
    /// `nights.top_photo_ids`: the photos its owner picked for the top. Never in a nights select either
    /// (`fetchTopPhotoIds`).
    var topPhotoIds: [String] = []
    /// "public" or "private" ("Only me"). Nil when the select didn't ask for it.
    var visibility: String? = nil
    /// The others' photos of the same night, signed (`SharedNightPhotos`): the ones friends added to it,
    /// and those of its copies. Never in `nightPhotos` once `fillFeed` has run: they aren't its owner's.
    var friendPhotoURLs: [String] = []
    enum CodingKeys: String, CodingKey {
        case id, title, person, date, score, stops, users, bucket, visibility
        case userId = "user_id"
        case createdAt = "created_at"
        case nightPhotos = "night_photos"
        case nightTags = "night_tags"
        case rankIndex = "rank_index"
        case taggedFromNightId = "tagged_from_night_id"
    }
}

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

/// The server writes Edit Night makes, and the first save of a newly logged night (`syncNight`),
/// which runs in the same queue. `SupabaseAPI` in the app; tests swap in a fake
/// (`AppModel.editNightServer`) so nothing goes over the network.
protocol EditNightServer {
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String?) async throws -> [String]
    /// The same, saved as "Only me" from its first write when `onlyMe`: never public, even for a
    /// moment. Throws, and the night waits on the phone, when the server can't take it that way.
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String?, onlyMe: Bool) async throws -> [String]
    /// Switches a saved night. Returns only once the server has said the row changed.
    func setNightPrivate(nightId: String, _ isPrivate: Bool) async throws
    /// Nil when it can't tell.
    func nightIsPrivate(nightId: String) async -> Bool?
    func updateNight(id: String, title: String, person: String, date: String) async throws
    func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws
    /// The same, deleting only the stops in `removed`: one the server has that is in neither was
    /// added elsewhere, and stays.
    func saveEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>) async throws
    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws
    func saveRankedNewStop(_ params: AddStopWithRankParams) async throws
    /// Marks matching open Want to Try rows done, as every other stop insert does.
    func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws
    /// After a night's save was sent again: brings the stops an earlier try left on the server up
    /// to date (`syncNight` adds stops, and never changes one already there). Never removes a stop.
    func refreshSavedStops(nightId: String, ordered: [SyncStop]) async throws
    /// What the server has for a night, to check a queued edit against (`EditConflict`). Nil when
    /// the night isn't there.
    func fetchEditedNight(nightId: String) async throws -> NightEditSnapshot?
}

extension SupabaseAPI: EditNightServer {}

extension EditNightServer {
    /// Tests' stand-ins that know nothing of Only me: a shared night saves as ever, an Only me one is
    /// refused, never saved shared.
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String?, onlyMe: Bool) async throws -> [String] {
        guard !onlyMe else { throw SupabaseAPI.Err.api("This server can't keep a night to Only me.") }
        return try await syncNight(id: id, title: title, person: person, date: date, score: score, bucket: bucket,
                                   rankIndex: rankIndex, stops: stops, taggedFromNightId: taggedFromNightId)
    }
    func setNightPrivate(nightId: String, _ isPrivate: Bool) async throws {
        throw SupabaseAPI.Err.api("This server can't switch a night to Only me.")
    }
    func nightIsPrivate(nightId: String) async -> Bool? { nil }
    /// Tests' stand-ins that don't look at what was removed.
    func saveEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>) async throws {
        try await saveEditedStops(nightId: nightId, ordered: ordered)
    }
    /// Tests' stand-ins hold no stops from an earlier try.
    func refreshSavedStops(nightId: String, ordered: [SyncStop]) async throws {}
    /// Tests' stand-ins have no other device.
    func fetchEditedNight(nightId: String) async throws -> NightEditSnapshot? { nil }
}

/// Delete night and Leave this night (supabase/migrations/20261215171341_leave_delete_night.sql).
/// `SupabaseAPI` in the app; tests swap in a fake.
protocol NightExitServer {
    /// Deletes the signed-in user's own night and everything on it. Its files are removed by
    /// `removeDeletedNightFiles`, which the caller runs next.
    func deleteNight(id: String) async throws
    /// Removes the files of nights already deleted. Never throws: what is left is tried again.
    func removeDeletedNightFiles() async
    /// A night deleted here that the server couldn't be asked about: `removeDeletedNightFiles`
    /// deletes it, if it is there, on its next run.
    func deleteNightLater(id: String)
    /// Takes the signed-in user off someone else's night: their tags go, and their own night there
    /// stays but is no longer linked. Nothing but `rejoinNight` puts them back.
    func leaveNight(id: String) async throws
    /// Puts the signed-in user back on a night they left, with their tags and links as they were.
    /// False when they can't be: it is gone, private or blocked, or they were never on it. The
    /// server doesn't say which.
    func rejoinNight(id: String) async throws -> Bool
    /// The nights the signed-in user left and could rejoin now.
    func leftNights() async throws -> [LeftNightRow]
}

extension SupabaseAPI: NightExitServer {}

extension NightExitServer {
    /// Tests' stand-ins keep no list.
    func deleteNightLater(id: String) {}
}

enum NightExit: String {
    case delete, leave, rejoin

    /// Until the migration is applied.
    var notYet: String {
        switch self {
        case .delete: return "Deleting nights isn't switched on yet."
        case .leave: return "Leaving nights isn't switched on yet."
        case .rejoin: return "Rejoining nights isn't switched on yet."
        }
    }
}

/// The line shown when a night couldn't be deleted, left or rejoined. Pure, so it can be tested.
func nightExitFailureMessage(_ error: Error, _ exit: NightExit) -> String {
    if let e = error as? SupabaseAPI.Err, e.isMissingFunction { return exit.notYet }
    return plainMessage(error, fallback: "Couldn't \(exit.rawValue) this night. Try again.")
}

/// The friends' nights you left and could rejoin, for the screens that still show one.
@MainActor
final class LeftNightsStore: ObservableObject {
    static let shared = LeftNightsStore()

    @Published private(set) var nights = LeftNights()
    /// Goes up with every change made here, so a list asked for before one can't undo it.
    private var changes = 0

    /// Loads the list. Keeps what is here if the server can't say (offline, or the migration
    /// isn't applied yet).
    func refresh(server: NightExitServer = SupabaseAPI.shared) async {
        let before = changes
        guard let rows = try? await server.leftNights(), changes == before else { return }
        nights = LeftNights(rows: rows)
    }

    func left(_ nightId: String, copy: String?) {
        changes += 1
        nights.leave(nightId, copy: copy)
    }

    @discardableResult
    func rejoined(_ nightId: String) -> LeftNight? {
        changes += 1
        return nights.rejoin(nightId)
    }

    /// Log out and delete account: the next account to sign in here has left other nights.
    func removeAll() {
        changes += 1
        nights = LeftNights()
    }
}

/// Leaves a friend's night. Returns nil once the server has done it, or the line to show.
@MainActor
func leaveFriendsNight(id: String, server: NightExitServer = SupabaseAPI.shared) async -> String? {
    do {
        try await server.leaveNight(id: id)
    } catch {
        return nightExitFailureMessage(error, .leave)
    }
    // Your copy is an ordinary night of yours now, so nothing offers to compare it.
    let copy = RankedCopies.copy(of: id)
    LeftNightsStore.shared.left(id, copy: copy)
    if let copy { RankedCopies.forget(source: id, copy: copy) }
    return nil
}

/// Puts you back on a friend's night you left: Undo right after, Rejoin later. Returns nil once
/// the server has done it, or the line to show.
@MainActor
func rejoinFriendsNight(id: String, server: NightExitServer = SupabaseAPI.shared) async -> String? {
    do {
        guard try await server.rejoinNight(id: id) else { return "You can't rejoin this night right now." }
    } catch {
        return nightExitFailureMessage(error, .rejoin)
    }
    // Your own night is a copy of it again, so the two can be compared.
    if let copy = LeftNightsStore.shared.rejoined(id)?.copyIds.first {
        RankedCopies.record(source: id, copy: copy)
    }
    return nil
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

/// The signed-in user's nights, rebuilt into the app's local database.
struct MyLibrary {
    let db: AppDatabase
    /// False when the server has not had the rank migration applied yet.
    let rankingColumnsAvailable: Bool
    /// Every night loaded, oldest first, with the friend's night it was ranked from.
    /// Nil when the select couldn't ask for `tagged_from_night_id`: the links are unknown,
    /// so `RankedCopies` keeps its cache as is.
    var copyLinks: [RankedCopyLink]? = nil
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

/// Why `SupabaseAPI.deleteAccount` stopped. `errorDescription` is the sentence the confirm screen
/// shows, so each one says whether anything is gone yet.
enum DeleteAccountError: LocalizedError, Equatable {
    /// No session, or the server no longer accepts it.
    case sessionExpired
    /// The server has no `delete_my_account` yet (the delete-account migration isn't applied).
    case notAvailable
    /// Storage still holds some of the account's files, so the server would refuse the delete.
    case filesRemain
    /// A request never reached the server.
    case offline(filesRemoved: Bool)
    /// Anything else the server said no to.
    case failed(filesRemoved: Bool)
    /// The reply to the final call was lost and the server couldn't be asked whether it went through.
    case unconfirmed
    /// A request before the final delete was cancelled (log out stopped it), so nothing was deleted.
    /// Never read as success, and not an error to show. A cancel during the final delete is
    /// `unconfirmed` instead: that delete may already have gone through.
    case stopped

    var errorDescription: String? {
        switch self {
        case .stopped:
            return "The delete was stopped. If you're still signed in, try again."
        case .unconfirmed:
            return "Lost the connection at the last step, so Lore can't tell yet whether your account was deleted. Try again when you're back online."
        case .sessionExpired:
            return "Your session has expired. Log out, log back in, then try again."
        case .notAvailable:
            return "Deleting accounts isn't switched on yet. Nothing was deleted."
        case .filesRemain:
            return "Couldn't delete all your photos, so your account is still here. Try again."
        case .offline(let filesRemoved):
            return filesRemoved
                ? "Lost the connection partway. Some photos are gone, but your account is still here. Try again to finish."
                : "No connection. Nothing was deleted. Try again."
        case .failed(let filesRemoved):
            return filesRemoved
                ? "Couldn't finish deleting your account. Some photos are gone, but your account is still here. Try again."
                : "Couldn't delete your account, so nothing was deleted. Try again."
        }
    }
}

/// Builds the local database from the server's nights and nested stops.
/// Nights sort by `rank_index` (missing last, then `created_at`). Stops in each
/// category sort by `category_rank` (missing last, then `sort_order`, then id).
/// Each loaded night with the friend's night it was ranked from (nil on old rows and own nights).
func libraryCopyLinks(_ nights: [SBNight]) -> [RankedCopyLink] {
    nights.map { RankedCopyLink(nightId: $0.id, taggedFromNightId: $0.taggedFromNightId) }
}

func buildLibraryDatabase(_ nights: [SBNight]) -> AppDatabase {
    var db = emptyDatabase()

    let sortedNights = nights.enumerated().sorted { a, b in
        switch (a.element.rankIndex, b.element.rankIndex) {
        case let (x?, y?) where x != y: return x < y
        case (.some, .none): return true
        case (.none, .some): return false
        default:
            if a.element.createdAt != b.element.createdAt { return a.element.createdAt < b.element.createdAt }
            return a.offset < b.offset
        }
    }.map { $0.element }

    struct StopKey { let id: String; let rank: Int?; let sort: Int }
    var perCategory: [Category: [StopKey]] = [:]

    for n in sortedNights {
        let bucket = n.bucket.flatMap { Bucket(rawValue: $0.lowercased()) }
        let stops = (n.stops ?? []).enumerated().sorted { a, b in
            let sa = a.element.sortOrder ?? Int.max, sb = b.element.sortOrder ?? Int.max
            return sa != sb ? sa < sb : a.offset < b.offset
        }.map { $0.element }

        var stopIds: [String] = []
        for (i, s) in stops.enumerated() {
            let sid = (s.id?.isEmpty == false ? s.id! : IDGen.next())
            let category = Category(rawValue: s.category) ?? .other
            let sBucket = s.bucket.flatMap { Bucket(rawValue: $0.lowercased()) }
            db.items[sid] = Venue(id: sid, name: s.name, category: category, eveningId: n.id,
                                  bucket: sBucket, subtype: s.subtype, area: s.area, price: nil,
                                  timeMinutes: s.timeMinutes,
                                  latitude: s.latitude, longitude: s.longitude,
                                  leftMinutes: i == stops.count - 1 ? NightEnd.kept(s.leftMinutes, after: s.timeMinutes) : nil)
            if s.highlight { db.highlights.insert(sid) }
            perCategory[category, default: []].append(
                StopKey(id: sid, rank: s.categoryRank, sort: s.sortOrder ?? i))
            stopIds.append(sid)
        }

        db.evenings[n.id] = Evening(id: n.id, title: n.title, person: n.person, date: n.date,
                                    stopIds: stopIds, serverScore: bucket == nil ? n.score : nil,
                                    loggedAt: supabaseDate(n.createdAt),
                                    privacy: n.visibility == "private" ? .onlyMe : nil)
        if let b = bucket { db.eveningBucket[n.id] = b }
    }

    // The saved order is the order. Do not regroup by bucket here: a Fine night
    // saved between two Loved nights must load between them.
    db.eveningRank = sortedNights.map { $0.id }

    for c in Category.allCases {
        let keys = (perCategory[c] ?? []).sorted { a, b in
            switch (a.rank, b.rank) {
            case let (x?, y?) where x != y: return x < y
            case (.some, .none): return true
            case (.none, .some): return false
            default: return a.sort != b.sort ? a.sort < b.sort : a.id < b.id
            }
        }
        db.catRanks[c] = keys.map { $0.id }
    }
    return db
}

struct SBFollowRow: Codable {
    let followingId: String
    enum CodingKeys: String, CodingKey { case followingId = "following_id" }
}

// `SBFriend` (a followed account) lives in LoreCore (Models.swift), next to `NightTag`.

/// A `night_tags` row with the tagged account embedded.
struct SBNightTagRow: Decodable {
    let nightId: String
    let stopId: String?
    /// Who is tagged, always there. `tagged` (the `users` embed) is null for anyone but you:
    /// `users` RLS returns only your own row, so the name comes from `public_profiles`.
    var taggedUserId: String? = nil
    var tagged: SBFriend?
    enum CodingKeys: String, CodingKey {
        case tagged
        case nightId = "night_id"
        case stopId = "stop_id"
        case taggedUserId = "tagged_user_id"
    }
}

/// A friend tag waiting for its night to reach the server. `stopIndex` is the
/// stop's position in the night (its `sort_order`), nil for the whole night.
/// `stopId`, when known, is the stop's own id (made on the phone, the same as `stops.id`): the tag
/// goes to that stop even if the server still has the stops in an older order (#119).
struct PendingNightTag: Codable, Equatable {
    let taggedUserId: String
    let stopIndex: Int?
    var stopId: String? = nil

    /// On one stop rather than the whole night. Sent only after the night's stops.
    var isStopTag: Bool { stopIndex != nil || stopId != nil }
}

/// What `SupabaseAPI.sendNightTags` did with a batch of tags.
struct NightTagSendResult {
    /// The banner line when some didn't save (nil when none failed). A tag waiting for its stop
    /// to reach the server is not a failure and has no line.
    var failureLine: String? = nil
    /// Tags still to send: ones that failed, and ones whose stop isn't on the server yet.
    var left: [PendingNightTag] = []
}

/// Tags the add flow stages for a night just before `AppModel.commit`.
/// `syncNight` takes them once it has inserted that night.
final class NightTagQueue {
    static let shared = NightTagQueue()
    private init() {}

    private let lock = NSLock()
    private var pending: [String: [PendingNightTag]] = [:]

    func stage(_ tags: [PendingNightTag], nightId: String) {
        lock.lock(); defer { lock.unlock() }
        pending[nightId] = tags.isEmpty ? nil : tags
    }

    func take(nightId: String) -> [PendingNightTag] {
        lock.lock(); defer { lock.unlock() }
        return pending.removeValue(forKey: nightId) ?? []
    }

    /// Puts back the tags of a night whose own row didn't save, keeping any staged since, for the
    /// night's next try to take.
    func requeue(_ tags: [PendingNightTag], nightId: String) {
        guard !tags.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var all = pending[nightId] ?? []
        for t in tags where !all.contains(t) { all.append(t) }
        pending[nightId] = all
    }

    /// Tags of a night that did save which didn't land with it (a failed write, or a stop not on
    /// the server yet). `syncNight` leaves them here; `AppModel` takes them (`takeLeft`) into the
    /// night's outbox record, which sends them again with the backoff.
    private var left: [String: [PendingNightTag]] = [:]

    func keepLeft(_ tags: [PendingNightTag], nightId: String) {
        guard !tags.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var all = left[nightId] ?? []
        for t in tags where !all.contains(t) { all.append(t) }
        left[nightId] = all
    }

    func takeLeft(nightId: String) -> [PendingNightTag] {
        lock.lock(); defer { lock.unlock() }
        return left.removeValue(forKey: nightId) ?? []
    }

    /// Someone taken off the night: their tags waiting here are never sent.
    func drop(friendIds: [String], nightId: String) {
        let gone = Set(friendIds.map { $0.lowercased() })
        lock.lock(); defer { lock.unlock() }
        pending[nightId]?.removeAll { gone.contains($0.taggedUserId.lowercased()) }
        left[nightId]?.removeAll { gone.contains($0.taggedUserId.lowercased()) }
    }

    /// The night's staged tags, left in place (kept with a night that hasn't reached the server).
    func peek(nightId: String) -> [PendingNightTag] {
        lock.lock(); defer { lock.unlock() }
        return pending[nightId] ?? []
    }
}

/// One entry from Storage's batch sign endpoint.
private struct SBSignedURL: Decodable {
    let path: String?
    let signedURL: String?
}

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

/// An error reply's text. PostgREST and Storage use `message` (Storage also `error`). Supabase
/// Auth answers in one of two shapes: without an `X-Supabase-Api-Version` header (how the app
/// calls it) it sends `{"code":422,"error_code":"weak_password","msg":"..."}`; older and OAuth
/// replies send `{"error":"invalid_grant","error_description":"..."}`. Each field is read on its
/// own, so one with an unexpected type (Auth's numeric `code`) doesn't lose the others.
private struct SBErrorBody: Decodable {
    let message: String?
    let msg: String?
    let error: String?
    let error_description: String?
    let error_code: String?
    /// Only when it is a string: Auth with the version header puts its error code here.
    let code: String?

    private enum Keys: String, CodingKey { case message, msg, error, error_description, error_code, code }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func text(_ k: Keys) -> String? {
            guard let v = try? c.decodeIfPresent(String.self, forKey: k) else { return nil }
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        message = text(.message); msg = text(.msg); error = text(.error)
        error_description = text(.error_description); error_code = text(.error_code); code = text(.code)
    }

    /// The server's own words, or nil when the body had none.
    var serverText: String? { error_description ?? msg ?? message ?? error }
    var display: String { serverText ?? Self.somethingWentWrong }
    static let somethingWentWrong = "Something went wrong. Try again."

    /// A short plain sentence for a Supabase Auth error, from its error code or, when the reply
    /// has none, its text. Falls back to the server's text, then "Something went wrong. Try again."
    /// When the server itself failed (5xx) its text ("Database error saving new user") is for us,
    /// not the person signing up.
    func authDisplay(status: Int) -> String {
        let codeText = (error_code ?? code ?? "").lowercased()
        let text = (serverText ?? "").lowercased()
        func has(_ parts: String...) -> Bool { parts.contains { text.contains($0) } }

        if codeText == "weak_password" || has("password should be at least", "password should contain",
                                                "password is too short", "password is known to be weak") {
            if has("easy to guess", "known to be weak", "pwned") {
                return "That password is too easy to guess. Choose a different one."
            }
            if has("should contain") {
                return "Use a stronger password with a mix of letters, numbers and symbols."
            }
            return "Use at least 6 characters for your password."
        }
        if codeText == "invalid_credentials" || has("invalid login credentials") {
            return "That email and password don't match."
        }
        if codeText == "user_already_exists" || codeText == "email_exists"
            || has("user already registered", "already been registered") {
            return "There's already an account with that email. Try logging in."
        }
        if codeText == "email_address_invalid" || has("unable to validate email address", "invalid format",
                                                       "email address is invalid") {
            return "That email address doesn't look right. Check it and try again."
        }
        if codeText == "email_not_confirmed" || has("email not confirmed") {
            return "Confirm your email first. Open the link we sent you, then log in."
        }
        if codeText == "over_email_send_rate_limit" || has("email rate limit") {
            return "We've sent a lot of emails to that address. Wait a few minutes and try again."
        }
        if status == 429 || codeText.hasPrefix("over_") || codeText.hasSuffix("rate_limit")
            || has("rate limit", "too many requests", "for security purposes, you can only request this") {
            return "Too many tries. Wait a minute and try again."
        }
        return status >= 500 ? Self.somethingWentWrong : display
    }
}

/// PostgREST puts the Postgres error code (e.g. "42703") in `code`. Auth errors can put a number
/// there, so this is decoded on its own and just comes back nil for those.
private struct SBErrorCode: Codable { let code: String? }

/// Supabase Auth's error shape without an API version header puts its named code in
/// `error_code` (`{"code":422,"error_code":"user_already_exists","msg":"User already registered"}`).
private struct SBAuthErrorCode: Codable { let error_code: String? }

/// OAuth-style Auth replies (`{"error":"invalid_grant"}`) carry the reason here instead. Decoded
/// on its own, so an `error` that isn't a string can't hide a valid `error_code`.
private struct SBOAuthError: Codable { let error: String? }

/// The OAuth-style reply's description, decoded on its own for the same reason.
private struct SBOAuthDescription: Codable { let error_description: String? }

extension Notification.Name {
    /// The server refused this phone's refresh token. `AuthModel` signs out and shows sign-in.
    static let loreSessionRejected = Notification.Name("lore.sessionRejected")
    /// The signed-in account's username is a new one: changed here, or on another phone.
    static let loreUsernameChanged = Notification.Name("lore.usernameChanged")
}

// MARK: - Helpers

func timeAgo(_ iso: String) -> String {
    guard let date = supabaseDate(iso) else { return "" }
    let s = Date().timeIntervalSince(date)
    if s < 3600 { return "\(max(1, Int(s / 60)))m" }
    if s < 86400 { return "\(Int(s / 3600))h" }
    if s < 172800 { return "Yesterday" }
    return "\(Int(s / 86400))d"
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

/// How to read the JSON body of `username_is_available`.
/// Only a JSON boolean is an answer. A missing function or any other body must not
/// be reported as "already taken", or every name looks taken and sign-up never proceeds.
enum UsernameAvailability: Equatable {
    case available
    case taken
    case unreadable
}

func usernameAvailability(fromRPCBody data: Data) -> UsernameAvailability {
    guard let available = try? JSONDecoder().decode(Bool.self, from: data) else {
        return .unreadable
    }
    return available ? .available : .taken
}

/// Shown when the username RPC itself is missing. Sign-up stops; no account is created.
let usernameCheckUnavailableMessage =
    "Sign-up can't check usernames right now. Nothing was created. Try again in a few minutes."

/// Sign-up created the login but a later step (invite, profile) failed. Nothing is stored on
/// the phone, and tapping Sign up again with the same details finishes the account.
let signUpUnfinishedMessage =
    "Couldn't finish creating your account. Nothing was saved on this phone. Check your connection and tap Sign up again."

/// Sign-up found a login for this email, and the password didn't sign in to it.
let accountAlreadyExistsMessage =
    "That email already has an account. Log in instead, or reset your password."

/// A stored session (or a sign-in) whose account has no profile row: an earlier sign-up
/// stopped partway. Signing up again with the same email and password finishes it.
let unfinishedSignUpNotice =
    "Your sign-up didn't finish. Enter the same email and password and tap Sign up to finish it."

/// Log in (or a new password) was accepted, but reading the account's profile afterwards failed
/// on the server. The stored session is cleared, so the person is on the login screen again.
let signInUnfinishedMessage = "Couldn't finish logging in. Try again."
/// Apple's sheet, or Supabase's check of its token, didn't work.
let appleSignInFailedMessage = "Couldn't sign in with Apple. Try again."
/// Signed in with Apple, but the profile didn't save. The next try starts at Apple's button.
let appleSignUpUnfinishedMessage =
    "Couldn't finish creating your account. Nothing was saved on this phone. Tap Continue with Apple to try again."
/// A reset link's new password went through, and then the sign-in with it didn't.
let passwordChangedMessage = "Your password was changed. Log in with it."

/// Wording from docs/copy-review-empty-states-errors.md.
let usernameTakenMessage = "That username's taken. Try another."

/// `nil` only when the name is free. Otherwise the sentence to show, and sign-up stops.
func usernameAvailabilityMessage(_ availability: UsernameAvailability, username: String) -> String? {
    switch availability {
    case .available:
        return nil
    case .taken:
        return usernameTakenMessage
    case .unreadable:
        return "We couldn't check that username. Nothing was created. Try again."
    }
}

// MARK: - Plain error messages

/// A Storage upload (avatar, night photo, stop photo, share card) that the server refused.
/// Storage answers with a JSON body (`{"statusCode":"403","error":"Unauthorized",...}`); that
/// body is never shown. `status` is kept for logic and logs; the description is a plain sentence.
struct StorageUploadError: LocalizedError, Equatable {
    let status: Int
    var errorDescription: String? {
        status == 413 ? "That image is too big to upload." : "The upload didn't go through. Try again."
    }
}

/// The one plain sentence a screen shows for a failed request. Pure, so it can be tested.
/// - No connection or a timeout (`URLError`): "No connection. Try again."
/// - `SupabaseAPI.Err.api` that is already a plain sentence: that sentence.
/// - Anything else (an `HTTP 500`, a raw Postgres or Storage reply, a decode error): `fallback`.
/// Auth screens keep their own messages (`SupabaseAPI.errorMessage`); this is for the rest.
func plainMessage(_ error: Error, fallback: String) -> String {
    if let e = error as? URLError {
        return e.code == .cancelled ? fallback : "No connection. Try again."
    }
    if case .api(let message)? = error as? SupabaseAPI.Err, isPlainSentence(message) {
        return message
    }
    return fallback
}

/// Whether a failed write is worth sending again on its own (`SendFailureKind`): a dropped
/// connection, a timeout or a busy server is; a write the server read and refused isn't. The
/// night outbox only gives up on refusals.
func sendFailureKind(_ error: Error) -> SendFailureKind {
    switch error {
    case is URLError, is CancellationError: return .connection
    case let e as NightSavedStopsFailedError: return e.kind
    case let e as EditedStopsFailedError: return e.kind
    case let e as StorageUploadError: return .http(status: e.status)
    default: break
    }
    if case .http(let status, let code, _)? = error as? SupabaseAPI.Err { return .http(status: status, code: code) }
    return .refused
}

/// The reason shown after a save banner's first sentence: a plain sentence as it is, anything
/// raw (an "HTTP 503", a Postgres or Storage reply) as "Try again."
func plainReason(_ reason: String) -> String {
    isPlainSentence(reason) ? reason : "Try again."
}

/// The banner line for a failed write in the night-save queue (`AppModel`). Pure, so it can be tested.
/// The app's own save sentences (rank columns missing, stops that didn't save) show as they are.
/// Anything else is `lead` followed by `plainMessage`: "No connection. Try again." offline, a plain
/// server sentence as is, otherwise "Try again."
func saveFailureMessage(_ error: Error, lead: String) -> String {
    switch error {
    case let e as RankingColumnsMissingError: return e.localizedDescription
    case let e as NightSavedStopsFailedError: return e.localizedDescription
    case let e as EditedStopsFailedError: return e.localizedDescription
    default: return "\(lead) \(plainMessage(error, fallback: "Try again."))"
    }
}

/// False for text that is plainly the server's raw reply rather than a sentence for a person:
/// JSON, "HTTP 500", or a Postgres / PostgREST / Storage error.
func isPlainSentence(_ text: String) -> Bool {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, !t.hasPrefix("HTTP ") else { return false }
    let lower = t.lowercased()
    let raw = ["{", "}", "violates", "row-level", "row level security", "pgrst", "statuscode",
               "schema cache", "duplicate key", "jwt", "upload failed ("]
    return !raw.contains { lower.contains($0) }
}

/// One `beginBackgroundTask` hold: iOS keeps the app running (about 30 s at most) until `end`,
/// or until its time runs out, whichever comes first. `SupabaseAPI.holdAppAwake` uses it so a
/// session refresh gets its reply even if the app goes to the background meanwhile.
@MainActor
final class BackgroundHold {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // iOS calls this on the main thread when the time is up.
            MainActor.assumeIsolated { () -> Void in self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

// MARK: - API Client

final class SupabaseAPI {
    static let shared = SupabaseAPI()
    private init() {}

    /// The live project. Debug builds launched with `-LoreFakeServer <scenario>` use
    /// `FakeServer.baseURL` instead (see FakeServer.swift), so simulator tests never reach it.
    static let liveBase = SupabaseProject.url
    var base: String {
        #if DEBUG
        if let fake = FakeServer.activeBaseURL { return fake }
        #endif
        return SupabaseAPI.liveBase
    }
    private let anon = SupabaseProject.anonKey

    private let kUsername = "sb.username"

    /// The tokens (in the Keychain) and the signed-in account's id.
    private(set) var vault = SessionVault(store: KeychainStore())
    /// The password reset asked for on this phone, if its link hasn't been opened yet.
    private(set) var resetVerifiers = ResetVerifierStore(store: KeychainStore())

    /// Tests swap the Keychain for an in-memory fake. The app never calls this.
    func useSecretStore(_ store: SecretStore) {
        vault = SessionVault(store: store)
        resetVerifiers = ResetVerifierStore(store: store)
        // Another session store: nothing remembered from the last one carries over.
        contactMatchLock.withLock { contactMatchMemo.clear() }
    }

    var accessToken: String? { vault.tokens?.access }
    var userId: String? { vault.userId }
    var storedUsername: String? { UserDefaults.standard.string(forKey: kUsername) }
    var isLoggedIn: Bool { accessToken != nil }

    private func save(_ auth: SBAuthResponse, username: String) {
        let ud = UserDefaults.standard
        // Another account's invite code and block list, when it wasn't logged out first (a reset
        // link for another account, or a phone restored from a backup without its tokens).
        if let last = userId, last.caseInsensitiveCompare(auth.user.id) != .orderedSame {
            ud.removeObject(forKey: kInviteCode)
            ud.removeObject(forKey: SupabaseAPI.kBlocked)
            ud.removeObject(forKey: SupabaseAPI.kCommentSendIds)
        }
        ud.set(username, forKey: kUsername)
        vault.save(Self.tokens(auth))
        // A session is stored again: a refused one held for log out no longer applies.
        refusedSessionLock.withLock { refusedSession = nil }
    }

    /// The App Clip's session (docs/app-clip.md): someone who added their take in the clip and then
    /// installed Lore is signed in already. Only called at launch with no session of its own.
    func adoptClipSession(accessToken: String, refreshToken: String, userId: String, username: String) {
        guard !isLoggedIn else { return }
        save(SBAuthResponse(accessToken: accessToken, refreshToken: refreshToken, user: SBUser(id: userId)),
             username: username)
    }

    /// The App Clip's hand-off (`ClipHandoff`): read once from the App Group container the clip and
    /// the app share, then deleted, used or not. Without the App Group capability there's no
    /// container and nothing happens.
    func importClipHandoff(now: Date = Date(), from folder: URL? = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: ClipHandoff.appGroup)) {
        guard !isLoggedIn, let folder else { return }
        let file = folder.appendingPathComponent(ClipHandoff.fileName)
        guard let data = try? Data(contentsOf: file) else { return }
        try? FileManager.default.removeItem(at: file)
        guard let handoff = ClipHandoff.decode(data, now: now) else { return }
        // First run ends on the night their take is on (`AuthModel.restoreHeldNight`, `firstRunFinished`).
        if let night = handoff.nightId, Self.isUUID(night) { HeldNight().keep(night) }
        adoptClipSession(accessToken: handoff.accessToken, refreshToken: handoff.refreshToken,
                         userId: handoff.userId, username: handoff.username)
    }

    private static func tokens(_ auth: SBAuthResponse) -> SessionVault.Tokens {
        SessionVault.Tokens(access: auth.accessToken, refresh: auth.refreshToken, userId: auth.user.id)
    }

    func clearSession() {
        // "Link my nights with friends automatically", as this phone kept it for this account.
        // Before `vault.clear()`: `userId` reads the vault.
        AutoLinkNightsModel.forget(userId: userId)
        forgetWeekendNames(userId: userId)
        vault.clear()
        [kUsername, kInviteCode, SupabaseAPI.kBlocked, SupabaseAPI.kCommentSendIds]
            .forEach { UserDefaults.standard.removeObject(forKey: $0) }
        clearSignedURLCache()
        contactMatchLock.withLock { contactMatchMemo.clear() }
    }

    /// The session log out has taken off this phone, held in memory only for the push-token
    /// delete and the server log out. A refresh while it ends updates it here, never in storage.
    final class EndingSession: @unchecked Sendable {
        let userId: String?
        /// The app's own refresh that was in flight when log out took the session. Its reply
        /// isn't stored (the session is gone), so log out uses it rather than refresh again.
        let inFlightRefresh: Task<RefreshOutcome, Never>?
        private let lock = NSLock()
        private var access: String
        private var refresh: String?

        init(accessToken: String, refreshToken: String?, userId: String? = nil,
             inFlightRefresh: Task<RefreshOutcome, Never>? = nil) {
            access = accessToken
            refresh = refreshToken
            self.userId = userId
            self.inFlightRefresh = inFlightRefresh
        }

        /// The newest access token: the one taken off the phone, or a refreshed one.
        var accessToken: String { lock.withLock { access } }
        var refreshToken: String? { lock.withLock { refresh } }

        func renewed(_ auth: SBAuthResponse) {
            lock.withLock { access = auth.accessToken; refresh = auth.refreshToken }
        }
    }

    /// A session the server refused, already taken off the phone by `endRefusedSession`, held in
    /// memory only for the sign-out that follows (`AuthModel.signOutAfterRejectedSession`, for
    /// its push-token delete). Without a refresh token.
    private var refusedSession: EndingSession?
    private let refusedSessionLock = NSLock()

    /// The refused session `endRefusedSession` held, handed over once. Nil if there is none.
    func takeRefusedSession() -> EndingSession? {
        refusedSessionLock.withLock {
            defer { refusedSession = nil }
            return refusedSession
        }
    }

    /// Log out's first step, before anything goes over the network: clears the stored session
    /// and writes that through at once, so the app killed at any point after this opens signed
    /// out. Returns what was stored, for the push-token delete. Nil when nobody was signed in.
    func takeSessionForLogOut() -> EndingSession? {
        // One read of the vault, so the access and refresh tokens are from the same session.
        let stored = vault.tokens
        let access = stored?.access
        // Empty when an older build stored no refresh token: then there is none to renew with.
        let refresh = stored?.refresh.isEmpty == false ? stored?.refresh : nil
        let uid = userId
        let inFlight = refreshLock.withLock { refreshTask }
        clearSession()
        // Not left for UserDefaults to write later: a force-quit right after must find no session
        // (the Keychain copy is deleted at once by `vault.clear()`).
        UserDefaults.standard.synchronize()
        return access.map { EndingSession(accessToken: $0, refreshToken: refresh, userId: uid,
                                          inFlightRefresh: inFlight) }
    }

    /// Swaps the ending session's refresh token once and returns the new access token, storing
    /// nothing. If the app's own refresh was in flight when log out took the session, this waits
    /// for it and uses its reply (which log out kept from being stored) instead of spending the
    /// single-use token a second time (#298 review, finding 13).
    private func renewEndingSession(_ session: EndingSession) async -> String? {
        guard let refresh = session.refreshToken else { return nil }
        if let running = session.inFlightRefresh {
            _ = await running.value
            if let last = refreshLock.withLock({ lastRefreshReply }), last.sent == refresh {
                session.renewed(last.auth)
                return last.auth.accessToken
            }
        }
        guard let data = try? await call("/auth/v1/token?grant_type=refresh_token", method: "POST",
                                         body: ["refresh_token": refresh], authd: false),
              let auth = try? decode(SBAuthResponse.self, data) else { return nil }
        session.renewed(auth)
        return auth.accessToken
    }

    /// Best effort, after log out has cleared this phone: ends the session on the server too
    /// (`scope=local`, so the account's other phones stay signed in; #298 review, finding 14).
    /// An access token that has run out is renewed first (in memory only), or the server would
    /// refuse the log out.
    func endServerSession(_ session: EndingSession) async {
        var access = session.accessToken
        if let exp = Self.tokenExpiry(access), exp <= Date().addingTimeInterval(30),
           let fresh = await renewEndingSession(session) {
            access = fresh
        }
        guard !Task.isCancelled else { return }
        await revokeSession(access)
    }

    // MARK: Errors

    enum Err: LocalizedError {
        case api(String)
        /// PostgREST couldn't find the table (PGRST205), e.g. a migration that
        /// hasn't been applied yet.
        case missingTable(String)
        /// An HTTP error reply, with the PostgREST / Postgres error code when the body had one.
        case http(status: Int, code: String?, message: String)
        var errorDescription: String? {
            switch self {
            case .api(let m), .missingTable(let m): return m
            case .http(_, _, let m): return m
            }
        }
        /// The request named a column the table doesn't have: 42703 on a select, PGRST204 on an
        /// insert. That is what `night_photos.stop_id` returns until its migration is applied.
        var isMissingColumn: Bool {
            if case .http(_, let code, _) = self { return code == "42703" || code == "PGRST204" }
            return false
        }
        /// A value the table's own check doesn't take (23514), such as a kind it doesn't know yet.
        var isUnknownValue: Bool {
            if case .http(_, let code, _) = self { return code == "23514" }
            return false
        }
        /// The database said no to a write (42501): a row level security policy, or the
        /// trigger that stops a follow across a block.
        var isRefused: Bool {
            if case .http(_, let code, _) = self { return code == "42501" }
            return false
        }
        /// A row names something the database doesn't have (23503).
        var isMissingReference: Bool {
            if case .http(_, let code, _) = self { return code == "23503" }
            return false
        }
        /// The tag names someone whose account is gone: no later try can save it.
        var isTaggedAccountGone: Bool {
            guard isMissingReference, case .http(_, _, let message) = self else { return false }
            return message.contains("night_tags_tagged_user_id_fkey")
        }
        /// PostgREST has no function with this name and argument (PGRST202), or Postgres
        /// reports the function itself is undefined (42883).
        var isMissingUsernameCheck: Bool {
            guard case .http(let status, let code, let message) = self else { return false }
            if code == "PGRST202" || code == "42883" { return true }
            return status == 404 && message.localizedCaseInsensitiveContains("username_is_available")
        }
        /// The server has no function with this name and arguments (PGRST202 from PostgREST,
        /// 42883 from Postgres): the migration that adds it hasn't been applied.
        var isMissingFunction: Bool {
            guard case .http(_, let code, _) = self else { return false }
            return code == "PGRST202" || code == "42883"
        }
        /// Sign-up was refused because a login with this email already exists. Supabase Auth
        /// names it `user_already_exists` (or `email_exists`), in `code` or `error_code`
        /// depending on the API version; older servers only say "User already registered".
        var isUserAlreadyRegistered: Bool {
            guard case .http(_, let code, let message) = self else { return false }
            if code == "user_already_exists" || code == "email_exists" { return true }
            return message.localizedCaseInsensitiveContains("already registered")
                || message.localizedCaseInsensitiveContains("already been registered")
                // `errorMessage` rewrites Auth's "User already registered" into this sentence
                // before it gets here, so servers that send no code are still recognised.
                || message.localizedCaseInsensitiveContains("already an account with that email")
        }
        /// Auth refused a new password because it is the one the account already has.
        var isSamePassword: Bool {
            if case .http(_, let code, _) = self { return code == "same_password" }
            return false
        }
        /// A unique constraint said no (23505): on the users insert, the username was taken
        /// between the availability check and the insert.
        var isUniqueViolation: Bool {
            if case .http(_, let code, _) = self { return code == "23505" }
            return false
        }
    }

    /// True for ids a Postgres uuid column accepts. IDGen's "id1001" is not one.
    static func isUUID(_ id: String) -> Bool { UUID(uuidString: id) != nil }

    // MARK: HTTP

    /// Internal, not private, so tests can check the query strings it builds.
    func makeURL(_ path: String, params: [String: String] = [:]) -> URL {
        var c = URLComponents(string: base + path)!
        var items = c.queryItems ?? []
        items += params.map { URLQueryItem(name: $0.key, value: $0.value) }
        if !items.isEmpty {
            c.percentEncodedQueryItems = items.map {
                URLQueryItem(name: Self.queryEncoded($0.name), value: $0.value.map(Self.queryEncoded))
            }
        }
        return c.url!
    }

    /// The bytes a query name or value may carry as they are: `CharacterSet.urlQueryAllowed`
    /// without "&", "=", "+" and ";". Compared with the `URLComponents.queryItems` setter used
    /// before, which already encoded "&", "=" and "#", only "+" and ";" change: PostgREST and
    /// GoTrue read a bare "+" as a space and split on a bare ";", so they go as %2B and %3B.
    /// PostgREST's own punctuation (`.`, `*`, `,`, `(`, `)`, `:`, `!`) stays readable.
    private static let queryValueAllowed = Set(
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$'()*,/:?@".utf8)

    /// Percent-encodes every UTF-8 byte outside `queryValueAllowed` (uppercase hex, as
    /// `addingPercentEncoding` does). Total: there is no unencoded fallback.
    static func queryEncoded(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            if queryValueAllowed.contains(byte) {
                out.unicodeScalars.append(Unicode.Scalar(byte))
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    /// `bearer` sends that token instead of the stored session's (the password-reset session).
    /// A request sent with it is never refresh-and-retried by `send`, which only does that for the
    /// stored session's own token. `timeout` replaces URLSession's default 60 s wait. Without one, a
    /// read made as the signed-in account gives up in ten seconds (`ReadLimits`).
    private func call(_ path: String, method: String = "GET", params: [String: String] = [:],
                      body: Any? = nil, prefer: String? = nil, authd: Bool = true,
                      bearer: String? = nil, timeout: TimeInterval? = nil) async throws -> Data {
        var rq = URLRequest(url: makeURL(path, params: params))
        rq.httpMethod = method
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        rq.setValue("application/json", forHTTPHeaderField: "Accept")
        // The stored session's own token is put on by `send`, which also has to know which one it was.
        let asSession = bearer == nil && authd
        if let wait = timeout ?? (asSession ? ReadLimits.limit(method: method, path: path) : nil) {
            rq.timeoutInterval = wait
        }
        if !asSession { rq.setValue("Bearer \(bearer ?? anon)", forHTTPHeaderField: "Authorization") }
        if let p = prefer { rq.setValue(p, forHTTPHeaderField: "Prefer") }
        if let b = body {
            // JSONSerialization raises (crashes) on NaN or infinity instead of throwing.
            guard JSONSerialization.isValidJSONObject(b) else {
                throw Err.api("Couldn't send this change: it contains a value the server can't store.")
            }
            rq.httpBody = try JSONSerialization.data(withJSONObject: b)
        }
        let (data, resp) = try await send(rq, label: "\(method) \(path)", asSession: asSession)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            let msg = Self.errorMessage(path: path, status: h.statusCode, body: data)
            let code = Self.errorCode(path: path, body: data)
            if code == "PGRST205" || code == "42P01" { throw Err.missingTable(msg) }
            throw Err.http(status: h.statusCode, code: code, message: msg)
        }
        return data
    }

    /// The named code in an error reply: PostgREST and Postgres put it in `code`, Auth in
    /// `error_code`. The OAuth-style `error` field is read only for Auth paths: a gateway's
    /// `{"error":"Bad Gateway"}` on a database call must not look like a database error (account
    /// deletion treats a coded error as a rolled-back transaction and skips its "did it go
    /// through?" check).
    static func errorCode(path: String, body: Data) -> String? {
        let decoder = JSONDecoder()
        if let code = (try? decoder.decode(SBErrorCode.self, from: body))?.code { return code }
        if let code = (try? decoder.decode(SBAuthErrorCode.self, from: body))?.error_code { return code }
        guard path.hasPrefix("/auth/v1/") else { return nil }
        let oauth = (try? decoder.decode(SBOAuthError.self, from: body))?.error
        // Older Auth says "already used" only in the description of an `invalid_grant`. Read from
        // the raw reply, so it never depends on the sentence the app would show (finding 18).
        if oauth == "invalid_grant",
           let text = (try? decoder.decode(SBOAuthDescription.self, from: body))?.error_description,
           text.lowercased().contains("already used") {
            return "refresh_token_already_used"
        }
        return oauth
    }

    /// The sentence an error reply becomes. Auth replies (`/auth/v1/...`) get short plain
    /// sentences for the common cases; other replies keep the server's text.
    static func errorMessage(path: String, status: Int, body: Data) -> String {
        guard let parsed = try? JSONDecoder().decode(SBErrorBody.self, from: body) else {
            return path.hasPrefix("/auth/v1/") ? (status == 429 ? "Too many tries. Wait a minute and try again."
                                                                 : SBErrorBody.somethingWentWrong)
                                               : "HTTP \(status)"
        }
        return path.hasPrefix("/auth/v1/") ? parsed.authDisplay(status: status) : parsed.display
    }

    /// Emails are sent trimmed: QuickType adds a trailing space after a suggested address, and
    /// Auth rejects " you@example.com " as an invalid email.
    static func cleanEmail(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Runs a request and tells `ErrorReporter` about a failure on the way
    /// past: no answer at all, or an error status. The caller still gets the
    /// result or the thrown error and handles it as before. `label` is the
    /// method and path only, never a query string or an id.
    ///
    /// `asSession`: sent as the signed-in account (with the anon key when nobody is). The token goes on
    /// here, from the same read the 401 path below compares with: put on earlier, one renewed in
    /// between made the request look like someone else's, and it lost its retry.
    private func send(_ rq: URLRequest, upload: Data? = nil, label: String,
                      asSession: Bool = false) async throws -> (Data, URLResponse) {
        var rq = rq
        // The account and token this request goes out with. Only a request sent with the user's own
        // token is ever renewed or sent again, so the refresh call itself (sent with the anon key)
        // can never loop. The token is noted here, not read back after the reply: by then another
        // request may have renewed the session.
        let sentUser = userId
        let stored = accessToken
        if asSession { rq.setValue("Bearer \(stored ?? anon)", forHTTPHeaderField: "Authorization") }
        guard var sentToken = stored,
              rq.value(forHTTPHeaderField: "Authorization") == "Bearer \(sentToken)" else {
            return try await sendOnce(rq, upload: upload, label: label)
        }
        // Renew a token that is about to run out before using it, so the request doesn't have to
        // fail first. If the renewal fails, the request goes out as it was and the 401 path below
        // still gets its one refresh and retry, unless the renewal was already tried and failed:
        // one refresh try per request, so a refused token isn't sent twice.
        var mayRefresh = true
        if Self.isExpiringSoon(sentToken) {
            mayRefresh = false
            _ = await refreshSessionShared(replacing: sentToken)
            // A request cancelled while it waited (log out gave up on it), or whose account signed
            // out or switched while it waited, isn't sent. Neither is one whose renewal the server
            // refused: that took the session off the phone, so the revoked access token never
            // goes out again.
            switch EarlyRenewal.step(isCancelled: Task.isCancelled, sentUser: sentUser,
                                     storedToken: accessToken, storedUser: userId) {
            case .stop:
                throw CancellationError()
            case .send(let bearer):
                rq.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
                sentToken = bearer
            }
        }
        // An access token lasts about an hour. When the server says it has expired, swap the
        // refresh token for a new session and try again with the new token. When another request
        // renewed it while this one was out, there is nothing to swap: it goes again with that
        // token (`ExpiredReply`). Twice at most, so a server that refuses every token ends it.
        var resends = 0
        while true {
            let reply = try await sendOnce(rq, upload: upload, label: label)
            guard Self.isExpiredSession(reply), resends < 2 else { return reply }
            var step = ExpiredReply.step(sentToken: sentToken, sentUser: sentUser,
                                         storedToken: accessToken, storedUser: userId, mayRefresh: mayRefresh)
            // Another account signed in while it was out: its own reply is all it gets.
            if step == .stop { return reply }
            if step == .refresh {
                mayRefresh = false
                guard await refreshSessionShared(replacing: sentToken) == .renewed else { return reply }
                step = ExpiredReply.step(sentToken: sentToken, sentUser: sentUser,
                                         storedToken: accessToken, storedUser: userId, mayRefresh: false)
            }
            switch step {
            case .giveUp, .refresh:
                return reply
            case .stop:
                // Its account was replaced by another while it waited: it would go out with the
                // other account's token (#298 review, finding 15).
                throw CancellationError()
            case .resend(let bearer):
                // A request cancelled while it waited for the refresh (log out gave up on it) isn't
                // sent again: a push-token upload retried after log out's delete would put the row
                // back (BB-38).
                try Task.checkCancellation()
                rq.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
                sentToken = bearer
                resends += 1
            }
        }
    }

    /// When an access token (a JWT) stops working, read from its `exp` claim. Nil if it can't be read.
    static func tokenExpiry(_ jwt: String) -> Date? {
        (tokenClaims(jwt)?["exp"] as? Double).map { Date(timeIntervalSince1970: $0) }
    }

    /// What a token says, unverified: only for what the phone itself decides. Nil when it can't be read.
    private static func tokenClaims(_ jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// How this session's account signs in: Supabase lists an account's providers in its access token.
    static func providers(_ jwt: String) -> [String] {
        let account = tokenClaims(jwt)?["app_metadata"] as? [String: Any]
        return account?["providers"] as? [String] ?? []
    }

    /// Whether it signs in with Apple (on its own, or besides an email and password).
    static func usesApple(_ jwt: String) -> Bool { providers(jwt).contains("apple") }

    var usesApple: Bool { accessToken.map(Self.usesApple) ?? false }

    /// True when the token has expired or will within `leeway` seconds. An unreadable token is
    /// not treated as expiring: the 401 refresh-and-retry still covers it.
    static func isExpiringSoon(_ jwt: String, now: Date = Date(), leeway: TimeInterval = 300) -> Bool {
        guard let exp = tokenExpiry(jwt) else { return false }
        return exp.timeIntervalSince(now) <= leeway
    }

    /// Renews the session in the background when the access token is close to expiring. Called
    /// when the app comes to the front. Quiet on failure: the next request's 401 path retries.
    func refreshSessionIfExpiring() async {
        guard isLoggedIn, let token = accessToken, Self.isExpiringSoon(token) else { return }
        _ = await refreshSessionShared(replacing: token)
    }

    /// True when a reply means the access token was rejected as expired or invalid. PostgREST
    /// answers 401 (PGRST301/PGRST303); Storage answers 400/403 with "jwt expired" in the body.
    static func isExpiredSession(_ result: (Data, URLResponse)) -> Bool {
        guard let h = result.1 as? HTTPURLResponse, h.statusCode >= 400 else { return false }
        if h.statusCode == 401 { return true }
        let body = (String(data: result.0, encoding: .utf8) ?? "").lowercased()
        return body.contains("jwt expired") || body.contains("pgrst301") || body.contains("pgrst303")
            // Storage's message is `"exp" claim timestamp check failed`, JSON-escaped in the body
            // (\"exp\"), so match the part after the quotes.
            || body.contains("claim timestamp check failed")
    }

    /// Several requests can hit an expired token at once (a screen loads nights, tags, photos and
    /// stops together). They all wait on one refresh instead of each spending the refresh token,
    /// which is single-use: a second swap with the same token would fail and sign the user out.
    private let refreshLock = NSLock()
    private var refreshTask: Task<RefreshOutcome, Never>?

    /// Loads of the block list, and blocks and unblocks on their way (see `freshBlockedIds`).
    private let blockLock = NSLock()
    private var blockLoads = FreshLoads()

    /// Follows, unfollows and cancels on their way, from every screen (see `followStates`).
    private let followLock = NSLock()
    private var followWrites = FollowWrites()

    private let commentIdLock = NSLock()

    /// What `match_contacts` said about each number lately (see `matchContacts`).
    private let contactMatchLock = NSLock()
    private var contactMatchMemo = ContactMatchMemo<SBProfile>()

    #if DEBUG
    /// Tests only: waits for a refresh an earlier test left out and forgets it, so a test's first
    /// refresh is its own and never joins (and reads the outcome of) another test's.
    func settleRefreshForTesting() async {
        let running = refreshLock.withLock { refreshTask }
        _ = await running?.value
        refreshLock.withLock {
            if refreshTask == running { refreshTask = nil }
        }
    }
    #endif

    /// Asks iOS to keep the app running while a refresh is out, and returns the call that lets
    /// it go. A refresh started just before the app went to the background otherwise lost its
    /// reply when iOS suspended the app; the next try came after Auth's reuse window and got
    /// `refresh_token_already_used`, which signs out (#298 review, finding 3). Tests swap it.
    static var holdAppAwake: (String) async -> (() async -> Void) = { name in
        let hold = await MainActor.run { BackgroundHold(name: name) }
        return { await MainActor.run { hold.end() } }
    }

    /// `stale` is the token the caller found expired or expiring. If the stored token has already
    /// changed by the time this runs, someone else renewed it, so there is nothing to do and no
    /// second refresh is spent (`.renewed`).
    private func refreshSessionShared(replacing stale: String? = nil) async -> RefreshOutcome {
        var alreadyRenewed = false
        let started: Task<RefreshOutcome, Never>? = refreshLock.withLock {
            if let running = refreshTask { return running }
            if let stale, let current = accessToken, current != stale {
                alreadyRenewed = true
                return nil
            }
            // Only this refresh's own reply may be read after it (`renewEndingSession`).
            lastRefreshReply = nil
            let new = Task { [weak self] () -> RefreshOutcome in
                guard let self else { return .unavailable }
                let release = await SupabaseAPI.holdAppAwake("Lore session refresh")
                // `.renewed` only when this refresh's own result was stored (or the same
                // account's newer session is), not "is there a different token now": that could
                // be another account's, signed in while the refresh was out, and `send` would
                // repeat this account's request as them.
                let outcome = await self.refreshSession()
                // The server refused the refresh token, and it was still this phone's session
                // (now taken off it): the person has to sign in again. Posted once, however many
                // requests waited. The hold stays until that sign-out has cleared this account's
                // data and push token (`releaseRefusalHold`; #298 re-review, N1).
                if outcome == .rejected {
                    self.keepHoldForSignOut(release)
                    NotificationCenter.default.post(name: .loreSessionRejected, object: nil)
                } else {
                    await release()
                }
                return outcome
            }
            refreshTask = new
            return new
        }
        guard let task = started else { return alreadyRenewed ? .renewed : .unavailable }
        let outcome = await task.value
        refreshLock.withLock {
            if refreshTask == task { refreshTask = nil }
        }
        return outcome
    }

    private let nightWritesLock = NSLock()
    private var nightWritesDone = 0
    /// How many requests that may have changed your nights have ended, whichever way: one with no
    /// answer may still have landed.
    var nightWrites: Int { nightWritesLock.withLock { nightWritesDone } }

    /// A read of your nights made now, to compare with the last one (`OwnNightsRead`).
    func ownNightsRead(now: Date = Date(), calendar: Calendar = .current) -> OwnNightsRead {
        OwnNightsRead(account: userId, writes: nightWrites, now: now, calendar: calendar)
    }

    private func sendOnce(_ rq: URLRequest, upload: Data? = nil, label: String) async throws -> (Data, URLResponse) {
        defer {
            if OwnNightsRead.mayChange(method: rq.httpMethod ?? "GET", path: rq.url?.path ?? "") {
                nightWritesLock.withLock { nightWritesDone += 1 }
            }
        }
        let result: (Data, URLResponse)
        do {
            if let body = upload {
                result = try await URLSession.shared.upload(for: rq, from: body)
            } else {
                result = try await URLSession.shared.data(for: rq)
            }
        } catch {
            ErrorReporter.shared.reportTransport(error, request: label)
            ConnectionWatch.shared.requestFailed(error)
            throw error
        }
        // Any answer means the server can be reached: nights kept on the phone can go now.
        ConnectionWatch.shared.requestAnswered()
        if let h = result.1 as? HTTPURLResponse, h.statusCode >= 400 {
            ErrorReporter.shared.reportHTTP(status: h.statusCode, body: result.0, request: label)
        }
        return result
    }

    private func decode<T: Decodable>(_ t: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(t, from: data)
        } catch {
            // The server sent a shape the app doesn't expect. Callers often
            // swallow this with `try?`, so report it here.
            ErrorReporter.shared.report(error, source: "decode \(T.self)")
            throw error
        }
    }

    // MARK: Error reports

    enum ReportOutcome { case stored, rejected, retryLater }

    /// Inserts one row into `app_errors` as the logged-in user. Only
    /// `ErrorReporter` calls this. It does not go through `call` or `send`,
    /// so a report that fails to send is never itself reported.
    func postErrorReport(_ row: [String: Any]) async -> ReportOutcome {
        guard let token = accessToken else { return .retryLater }
        guard JSONSerialization.isValidJSONObject(row),
              let body = try? JSONSerialization.data(withJSONObject: row) else { return .rejected }
        var rq = URLRequest(url: makeURL("/rest/v1/app_errors"))
        rq.httpMethod = "POST"
        rq.timeoutInterval = 20
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        rq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        // The app may insert but not read this table, so ask for nothing back.
        rq.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        rq.httpBody = body
        guard let (_, resp) = try? await URLSession.shared.data(for: rq),
              let http = resp as? HTTPURLResponse else { return .retryLater }
        switch http.statusCode {
        case 200..<300: return .stored
        case 409: return .stored                         // this id is already there from an earlier try
        case 401, 403, 404, 408, 429: return .retryLater // expired session, table or grant not there yet, slow down
        case 400..<500: return .rejected                 // the row itself is the problem; trying again can't help
        default: return .retryLater                      // server trouble
        }
    }

    // MARK: Auth

    private func generateInviteCode(_ username: String) -> String {
        let clean = username.uppercased().filter { $0.isLetter || $0.isNumber }
        let prefix = String(clean.prefix(5))
        let suffix = String(format: "%04d", Int.random(in: 0...9999))
        return "\(prefix.isEmpty ? "LORE" : prefix)\(suffix)"
    }

    /// Your username and whether you can change it. Nil when the server has no such function yet
    /// (20261229110000_change_username.sql): then Edit profile only shows it.
    func fetchMyUsername() async throws -> UsernameChange.Status? {
        guard let uid = userId else { return nil }
        do {
            let data = try await call("/rest/v1/rpc/my_username", method: "POST", body: [String: Any]())
            let status = try decode(UsernameChange.Status?.self, data)
            if let status { keepUsername(status.username, of: uid) }
            return status
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// Changes your own username. Throws a line to show when the server says no. Sending the same one
    /// again after a lost reply is a success.
    func changeUsername(to name: String) async throws {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        guard PostFilter.allows(name) else { throw Err.api(PostFilter.refusal) }
        let data = try await call("/rest/v1/rpc/change_username", method: "POST", body: ["p_username": name])
        guard let answer = UsernameChange.Answer(rawValue: try decode(String.self, data)) else {
            throw Err.api(UsernameChange.failed)
        }
        if let problem = answer.problem { throw Err.api(problem) }
        keepUsername(name, of: uid)
    }

    /// The one copy of your username this phone keeps for itself (your invite links, "you" on a night,
    /// a new night's name).
    private func keepUsername(_ name: String, of uid: String) {
        guard userId == uid, !name.isEmpty, name != storedUsername else { return }
        UserDefaults.standard.set(name, forKey: kUsername)
        NotificationCenter.default.post(name: .loreUsernameChanged, object: nil)
    }

    /// Someone waits for the username check: on a dead connection it gives up in seconds, not a minute.
    static let usernameCheckTimeout: TimeInterval = 6

    /// Whether `name` is free, for the username that fills itself in. Nil when it couldn't ask;
    /// `signUp` asks again before anything is made. `asMe`: signed in, so a username you had before
    /// is free to you.
    func usernameIsFree(_ name: String, asMe: Bool = false) async -> Bool? {
        guard let data = try? await call("/rest/v1/rpc/username_is_available", method: "POST",
                                         body: ["name": name], authd: asMe, timeout: Self.usernameCheckTimeout) else { return nil }
        switch usernameAvailability(fromRPCBody: data) {
        case .available: return true
        case .taken: return false
        default: return nil
        }
    }

    /// Open sign-up (20261220050000_open_signup.sql): anyone can make an account. `inviteCode` is
    /// the code a friend's invite link brought, or "" for someone who came on their own. It only
    /// credits that friend (`redeem_invite`); it is never a gate.
    func signUp(email: String, password: String, username: String, phone: String?,
                inviteCode: String) async throws {
        let email = Self.cleanEmail(email)
        let codeUsed = inviteCode.trimmingCharacters(in: .whitespaces).uppercased()

        // The users table is closed to anonymous reads; ask the server instead.
        // No answer in time stops here, before anything is made: trying again starts clean.
        // Argument name is `name` and the body is a JSON boolean. A missing function
        // used to surface as a raw server error, and a non-boolean body was reported
        // as "already taken", so no username could get through.
        let availData: Data
        do {
            availData = try await call("/rest/v1/rpc/username_is_available", method: "POST",
                                       body: ["name": username], authd: false, timeout: Self.usernameCheckTimeout)
        } catch let error as Err {
            if error.isMissingUsernameCheck {
                throw Err.api(usernameCheckUnavailableMessage)
            }
            throw error
        }
        let availability = usernameAvailability(fromRPCBody: availData)
        // Taken by you: an earlier try made the whole account and every reply after it was lost.
        if availability == .taken,
           try await signInIfAlreadyWhole(email: email, password: password) { return }
        if let message = usernameAvailabilityMessage(availability, username: username) {
            throw Err.api(message)
        }

        // The new session is held in memory until the account is whole (invite redeemed and
        // profile row inserted). Only then is it stored, so a sign-up that fails partway never
        // leaves this phone signed in to a login with no profile.
        let auth: SBAuthResponse
        do {
            let data = try await call("/auth/v1/signup", method: "POST",
                                      body: ["email": email, "password": password], authd: false)
            auth = try decode(SBAuthResponse.self, data)
        } catch let error as Err where error.isUserAlreadyRegistered {
            // An earlier try created the login and then failed. Sign in with the same email
            // and password and finish the steps it missed.
            try await resumeSignUp(email: email, password: password, username: username,
                                   phone: phone, codeUsed: codeUsed)
            return
        }
        try await finishSignUp(auth, username: username, phone: phone, codeUsed: codeUsed)
    }

    /// Redeems the invite (when there is a code) and inserts the profile with the new login's
    /// token, then stores the session. If either request fails nothing is stored and the new
    /// session is signed out. `keepsSessionIfTaken`: not when only the username was taken, for a
    /// caller that tries another one with the same `auth`.
    private func finishSignUp(_ auth: SBAuthResponse, username: String, phone: String?,
                              codeUsed: String, keepsSessionIfTaken: Bool = false) async throws {
        let token = auth.accessToken
        let created: Data
        var insertSent = false
        do {
            // With a code, the server looks up the inviter, records who brought whom, and makes
            // us follow the inviter (or ask to, when their account is private). It runs before the profile insert, as it always has, so the
            // switch back to invite-only (app_config.signup_requires_invite) still works for
            // link sign-ups. A code it can't use (an old link) answers false: the sign-up goes
            // on without the credit. A failed request still stops here, so a retry can redeem.
            if !codeUsed.isEmpty {
                _ = try await call("/rest/v1/rpc/redeem_invite", method: "POST",
                                   body: ["code": codeUsed], bearer: token)
            }

            // The server replaces invite_code with its own long random code; cache that one.
            var profile: [String: Any] = ["id": auth.user.id, "username": username,
                                          "invite_code": generateInviteCode(username)]
            if let ph = phone, !ph.trimmingCharacters(in: .whitespaces).isEmpty { profile["phone"] = ph }
            insertSent = true
            created = try await call("/rest/v1/users", method: "POST", params: ["select": "invite_code"],
                                     body: profile, prefer: "return=representation", bearer: token)
        } catch {
            // The profile can be there with only the reply lost (or be there from an earlier try):
            // the account is whole, so it signs in. Told "unfinished", the person tried again and
            // was told their own username was taken.
            if insertSent, let existing = try? await profileUsername(userId: auth.user.id, bearer: token) {
                save(auth, username: existing)
                return
            }
            if keepsSessionIfTaken, (error as? Err)?.isUniqueViolation == true { throw Err.api(usernameTakenMessage) }
            await revokeSession(token)
            if let e = error as? Err {
                if case .api = e { throw e }
                if e.isUniqueViolation { throw Err.api(usernameTakenMessage) }
            }
            throw Err.api(signUpUnfinishedMessage)
        }

        save(auth, username: username)
        OfflineCopies.startEmptyLibrary(owner: auth.user.id)
        struct CodeOnly: Codable { let invite_code: String? }
        if let code = (try? decode([CodeOnly].self, created))?.first?.invite_code {
            UserDefaults.standard.set(code, forKey: kInviteCode)
        }
    }

    /// Sign-up said this email already has a login. If the password signs in and the account
    /// has no profile row (an earlier sign-up failed partway), finish it. If the account is
    /// already complete, this is a normal sign-in.
    private func resumeSignUp(email: String, password: String, username: String, phone: String?,
                              codeUsed: String) async throws {
        let auth: SBAuthResponse
        do {
            let data = try await call("/auth/v1/token?grant_type=password", method: "POST",
                                      body: ["email": email, "password": password], authd: false)
            auth = try decode(SBAuthResponse.self, data)
        } catch let error as Err {
            if case .http = error { throw Err.api(accountAlreadyExistsMessage) }
            throw Err.api(signUpUnfinishedMessage)
        } catch {
            throw Err.api(signUpUnfinishedMessage)
        }

        let existing: String?
        do {
            existing = try await profileUsername(userId: auth.user.id, bearer: auth.accessToken)
        } catch {
            await revokeSession(auth.accessToken)
            throw Err.api(signUpUnfinishedMessage)
        }
        if let existing {
            save(auth, username: existing)
            return
        }
        try await finishSignUp(auth, username: username, phone: phone, codeUsed: codeUsed)
    }

    /// Whether this email and password already have a whole account (a login and a profile), and if
    /// so signs in to it. False when they don't sign in, or the login has no profile yet: then the
    /// username is someone else's. Throws `signUpUnfinishedMessage` when the server couldn't be asked,
    /// so nobody is told their own name is taken.
    private func signInIfAlreadyWhole(email: String, password: String) async throws -> Bool {
        let auth: SBAuthResponse
        do {
            let data = try await call("/auth/v1/token?grant_type=password", method: "POST",
                                      body: ["email": email, "password": password], authd: false)
            auth = try decode(SBAuthResponse.self, data)
        } catch let error as Err {
            if case .http(let status, _, _) = error, status < 500, status != 429 { return false }
            throw Err.api(signUpUnfinishedMessage)
        } catch {
            throw Err.api(signUpUnfinishedMessage)
        }
        let existing: String?
        do {
            existing = try await profileUsername(userId: auth.user.id, bearer: auth.accessToken)
        } catch {
            await revokeSession(auth.accessToken)
            throw Err.api(signUpUnfinishedMessage)
        }
        guard let existing else {
            await revokeSession(auth.accessToken)
            return false
        }
        save(auth, username: existing)
        return true
    }

    /// The account's username, or nil when it has no `users` row. Throws when it can't tell.
    private func profileUsername(userId: String, bearer: String? = nil) async throws -> String? {
        let data = try await call("/rest/v1/users", params: ["id": "eq.\(userId)", "select": "username"],
                                  bearer: bearer)
        struct UsernameOnly: Codable { let username: String }
        return try decode([UsernameOnly].self, data).first?.username
    }

    /// Best effort: ends one session on the server (`scope=local`, so the account's other
    /// sessions are left alone). Never throws; nothing on this phone changes.
    func revokeSession(_ token: String) async {
        _ = try? await call("/auth/v1/logout", method: "POST", params: ["scope": "local"], bearer: token)
    }

    /// Whether the stored session's account has a `users` row. Nil when it couldn't tell
    /// (offline, server trouble, no session): callers must then leave the session alone.
    func storedSessionHasProfile() async -> Bool? {
        guard isLoggedIn, let uid = userId else { return nil }
        guard let data = try? await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "id"]) else {
            return nil
        }
        struct IdOnly: Codable { let id: String }
        guard let rows = try? JSONDecoder().decode([IdOnly].self, from: data) else { return nil }
        return !rows.isEmpty
    }

    private let kInviteCode = "sb.invite"
    var myInviteCode: String? { UserDefaults.standard.string(forKey: kInviteCode) }

    /// Always asks the server; falls back to the cached code only if that request fails.
    func fetchMyInviteCode() async -> String? {
        guard let uid = userId else { return nil }
        struct CodeOnly: Codable { let invite_code: String? }
        do {
            let data = try await call("/rest/v1/users",
                                      params: ["id": "eq.\(uid)", "select": "invite_code"])
            let code = try decode([CodeOnly].self, data).first?.invite_code
            if let c = code {
                UserDefaults.standard.set(c, forKey: kInviteCode)
            } else {
                UserDefaults.standard.removeObject(forKey: kInviteCode)
            }
            return code
        } catch {
            return myInviteCode
        }
    }

    func signIn(email: String, password: String) async throws {
        let email = Self.cleanEmail(email)
        let data = try await call("/auth/v1/token?grant_type=password", method: "POST",
                                  body: ["email": email, "password": password], authd: false)
        let auth = try decode(SBAuthResponse.self, data)
        try await finishSignIn(auth)
    }

    // MARK: Sign in with Apple

    /// Signed in with Apple with no profile yet: someone new, or a sign-up that stopped partway.
    /// Held in memory until `finishAppleSignUp`, never stored, so the phone is never signed in to an
    /// account with no profile.
    struct AppleSignUp {
        fileprivate let auth: SBAuthResponse
        #if DEBUG
        /// ScreenshotHarness and tests: a login with no profile yet, with made-up tokens.
        static var madeUp: AppleSignUp {
            AppleSignUp(auth: SBAuthResponse(accessToken: "new-access", refreshToken: "new-refresh",
                                             user: SBUser(id: "55555555-5555-4555-8555-555555555555")))
        }
        #endif
    }

    /// Swaps Apple's identity token for a session, as the App Clip does (`ClipAPI`). Nil: signed in to
    /// an account that was already there, from the clip or the app. Otherwise it still needs a username.
    func signInWithApple(idToken: String, nonce: String) async throws -> AppleSignUp? {
        let auth: SBAuthResponse
        do {
            let data = try await call("/auth/v1/token?grant_type=id_token", method: "POST",
                                      body: ["provider": "apple", "id_token": idToken, "nonce": nonce],
                                      authd: false)
            auth = try decode(SBAuthResponse.self, data)
        } catch let error as Err {
            // "Too many tries" helps. The rest ("Provider is not enabled") is for us.
            if case .http(let status, _, _) = error, status == 429 { throw error }
            throw Err.api(appleSignInFailedMessage)
        }
        let existing: String?
        do {
            existing = try await profileUsername(userId: auth.user.id, bearer: auth.accessToken)
        } catch {
            await revokeSession(auth.accessToken)
            if error is URLError { throw error }
            throw Err.api(signInUnfinishedMessage)
        }
        guard let existing else { return AppleSignUp(auth: auth) }
        save(auth, username: existing)
        return nil
    }

    /// The rest of a new Apple account: the invite and the profile, as in `signUp`. After
    /// `usernameTakenMessage` the same `held` works with another name. After any other failure its
    /// session is over, and Apple is asked again.
    func finishAppleSignUp(_ held: AppleSignUp, username: String, phone: String?, inviteCode: String) async throws {
        if await usernameIsFree(username) == false { throw Err.api(usernameTakenMessage) }
        do {
            try await finishSignUp(held.auth, username: username, phone: phone,
                                   codeUsed: inviteCode.trimmingCharacters(in: .whitespaces).uppercased(),
                                   keepsSessionIfTaken: true)
        } catch Err.api(let message) where message == signUpUnfinishedMessage {
            throw Err.api(appleSignUpUnfinishedMessage)
        }
    }

    /// They went back to log in another way.
    func dropAppleSignUp(_ held: AppleSignUp) async { await revokeSession(held.auth.accessToken) }

    /// Takes Lore off the person's Apple Account, with the one-time code Apple's sheet just gave
    /// (`supabase/functions/apple-revoke`). False when it didn't work for any reason but being
    /// offline, which throws: the delete that follows couldn't work either.
    func revokeApple(code: String) async throws -> Bool {
        do {
            _ = try await call("/functions/v1/apple-revoke", method: "POST", body: ["code": code], timeout: 25)
            return true
        } catch let error as URLError where error.code == .notConnectedToInternet || error.code == .dataNotAllowed {
            throw DeleteAccountError.offline(filesRemoved: false)
        } catch {
            return false
        }
    }

    // MARK: Password reset

    /// Where the reset email's link sends people: a Universal Link, which iOS opens in the app.
    /// Must be listed under Supabase → Authentication → URL Configuration → Redirect URLs, and
    /// needs the site file and page described in docs/password-reset.md.
    static let passwordResetRedirect = PasswordResetLink.webLink

    /// Emails a password-reset link. Supabase answers the same way whether or not the address
    /// has an account, so this never reveals who is signed up.
    ///
    /// PKCE: only the verifier's hash goes to the server, so the link only works in this app on
    /// this phone. The verifier is kept before the request is sent: if the reply gets lost, the
    /// email may still arrive, and its link has to work.
    func sendPasswordResetEmail(email: String) async throws {
        let email = Self.cleanEmail(email)
        let previous = resetVerifiers.pending
        let request = resetVerifiers.begin()
        do {
            _ = try await call("/auth/v1/recover", method: "POST",
                               params: ["redirect_to": Self.passwordResetRedirect],
                               body: ["email": email,
                                      "code_challenge": PKCE.challenge(for: request.verifier),
                                      "code_challenge_method": "s256"],
                               authd: false)
        } catch {
            // Refused ("wait a minute") or never sent: no new email, so the last one's link is
            // still the one.
            if Self.sentNoResetEmail(error) { resetVerifiers.undo(request, restoring: previous) }
            throw error
        }
    }

    /// True when a failed reset request certainly sent no email: the server said no, or the phone
    /// never reached it. A timeout, a dropped connection or server trouble can come after the
    /// email went out, so those are false.
    private static func sentNoResetEmail(_ error: Error) -> Bool {
        if case .http(let status, _, _)? = error as? Err { return (400..<500).contains(status) }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
             .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: return true
        default: return false
        }
    }

    /// The session a reset link carried, held in memory only until the new password is set.
    /// It is kept apart from the stored session on purpose: someone already signed in who opens a
    /// reset link and then cancels (or whose link fails) stays signed in exactly as before.
    private struct RecoverySession { let access: String; let refresh: String; let uid: String }
    private let recoveryLock = NSLock()
    private var recoverySession: RecoverySession?
    private var recovery: RecoverySession? {
        get { recoveryLock.withLock { recoverySession } }
        set { recoveryLock.withLock { recoverySession = newValue } }
    }

    /// Why a reset link's code couldn't be turned into a session.
    enum PasswordRecoveryError: Error {
        /// No reset is waiting on this phone: asked for elsewhere, too long ago, or already used.
        case notRequestedHere
        /// The server said no to the code.
        case refused
        /// No answer about the code (offline, server trouble). Sending the same code again can work.
        case offline, serverTrouble
    }

    /// The reset link opened the app with a one-time code. Swaps it, with the verifier this phone
    /// kept, for a short-lived session and holds that so `setNewPassword` can use it. The stored
    /// session is not touched: nothing in the app treats the reset session as signed in until the
    /// new password is set. Throws `PasswordRecoveryError`, leaving any reset already under way.
    func beginPasswordRecovery(code: String) async throws {
        guard let request = resetVerifiers.take() else { throw PasswordRecoveryError.notRequestedHere }
        let data: Data
        do {
            data = try await call("/auth/v1/token?grant_type=pkce", method: "POST",
                                  body: ["auth_code": code, "code_verifier": request.verifier], authd: false)
        } catch {
            if case .http(let status, _, _)? = error as? Err, status < 500, status != 429 {
                throw PasswordRecoveryError.refused
            }
            // The code was never judged, so it may still be good.
            resetVerifiers.putBack(request)
            throw error is URLError ? PasswordRecoveryError.offline : .serverTrouble
        }
        guard let auth = try? decode(SBAuthResponse.self, data) else { throw PasswordRecoveryError.refused }
        recovery = RecoverySession(access: auth.accessToken, refresh: auth.refreshToken, uid: auth.user.id)
        passwordSetByReset = false
    }

    /// Drops the reset session (Cancel, or a link that didn't work). The stored session, if any,
    /// is left as it was.
    func discardPasswordRecovery() {
        recovery = nil
        passwordSetByReset = false
    }

    /// How the signed-in account logs in, for Settings to show. Read-only: it reads Supabase Auth's
    /// user record and stores nothing. Nil when there is no session.
    func fetchAccountLogIn() async throws -> AccountLogIn? {
        guard isLoggedIn else { return nil }
        return try accountLogIn(try await call("/auth/v1/user"))
    }

    private func accountLogIn(_ data: Data) throws -> AccountLogIn {
        struct AuthUser: Decodable {
            let email: String?
            /// Asked for, and its link not opened yet.
            let new_email: String?
            let email_change_sent_at: String?
        }
        func filled(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        let user = try decode(AuthUser.self, data)
        return AccountLogIn(email: filled(user.email), pendingEmail: AccountLogIn.pending(newEmail: filled(user.new_email),
                                                              sentAt: user.email_change_sent_at),
                            onlyApple: AccountLogIn.onlyApple(providers: accessToken.map(Self.providers) ?? []))
    }

    // MARK: Changing the email and password (docs/password-reset.md)

    /// Where the email's link goes: the reset page, with a word that says what it's for. Its own entry
    /// under Supabase's Redirect URLs.
    static let emailChangeRedirect = PasswordResetLink.webLink + "?for=email"

    /// Asks Supabase Auth to move the account to `email`. It sends the link; the email stays as it is
    /// until that's opened. The password first: an unlocked phone alone mustn't be enough to take an
    /// account. Returns how the account logs in now.
    ///
    /// The link comes back with a one-time code that could be swapped for a session. Nobody needs it
    /// (this phone is signed in already), so its verifier is thrown away here and the code is worth nothing.
    func changeEmail(to email: String, password: String) async throws -> AccountLogIn {
        try await signInAgain(password: password)
        do {
            let data = try await call("/auth/v1/user", method: "PUT", params: ["redirect_to": Self.emailChangeRedirect],
                                      body: ["email": Self.cleanEmail(email),
                                             "code_challenge": PKCE.challenge(for: PKCE.makeVerifier()),
                                             "code_challenge_method": "s256"])
            return try accountLogIn(data)
        } catch let error as Err where error.isUserAlreadyRegistered {
            throw Err.api(EmailChange.taken)
        }
    }

    /// Sets a new password for the signed-in account, once the current one is right. Supabase ends the
    /// account's other sessions; this phone stays signed in.
    func changePassword(from current: String, to new: String) async throws {
        do {
            try await signInAgain(password: current)
        } catch Err.api(PasswordChange.wrongCurrent) where unansweredPassword == new {
            // The last try did set it; only its reply was lost.
            try await signInAgain(password: new)
            unansweredPassword = nil
            return
        }
        do {
            _ = try await call("/auth/v1/user", method: "PUT", body: ["password": new, "current_password": current])
        } catch let error as Err where error.isSamePassword {
            throw Err.api(PasswordChange.same)
        } catch {
            if error is URLError { unansweredPassword = new }
            throw error
        }
        unansweredPassword = nil
    }

    /// Checks the password by signing in with it, and goes on with that session. Works whatever the
    /// project's settings are: Supabase only checks a current password itself with one switch on, and
    /// with another it wants a session less than a day old. Nothing changes when the password is wrong.
    private func signInAgain(password: String) async throws {
        guard let uid = userId, let email = try await fetchAccountLogIn()?.email else { throw Err.api("Not signed in.") }
        let auth: SBAuthResponse
        do {
            let data = try await call("/auth/v1/token?grant_type=password", method: "POST",
                                      body: ["email": email, "password": password], authd: false)
            auth = try decode(SBAuthResponse.self, data)
        } catch Err.http(_, let code, _) where code == "invalid_credentials" || code == "invalid_grant" {
            throw Err.api(PasswordChange.wrongCurrent)
        }
        // Only over this account's own session: a log out meanwhile stays a log out.
        let before = vault.tokens
        guard auth.user.id.caseInsensitiveCompare(uid) == .orderedSame, let before,
              vault.replace(refreshToken: before.refresh, with: Self.tokens(auth)) else {
            await revokeSession(auth.accessToken)
            throw CancellationError()
        }
        await revokeSession(before.access)
    }

    /// A new password sent with no answer back, so the server may have it already. In memory only.
    private var unansweredPassword: String?

    /// Sets the new password with the reset session, then signs in with it, replacing any
    /// stored session. If the password can't be set, the stored session is left as it was.
    /// `willSignIn` runs once the password is set, with the reset account's id, while the stored
    /// session is still the old one: AuthModel ends the old account there when the link was for
    /// another account (removing this phone's push token needs the old session).
    func setNewPassword(_ password: String,
                        willSignIn: @MainActor (_ userId: String) async -> Void = { _ in }) async throws {
        guard let r = recovery else {
            // The password did change, and only the sign-in after it failed: the link isn't to blame.
            throw Err.api(passwordSetByReset ? passwordChangedMessage
                                             : "That reset link has expired. Ask for a new one.")
        }
        do {
            _ = try await call("/auth/v1/user", method: "PUT", body: ["password": password], bearer: r.access)
        } catch let error as Err where error.isSamePassword && unansweredPassword == password {
            // The last try with this password did set it; only its reply was lost.
        } catch {
            if error is URLError { unansweredPassword = password }
            throw error
        }
        unansweredPassword = nil
        recovery = nil
        passwordSetByReset = true
        await willSignIn(r.uid)
        do {
            try await finishSignIn(SBAuthResponse(accessToken: r.access, refreshToken: r.refresh,
                                                  user: SBUser(id: r.uid)))
        } catch let error as Err where error.errorDescription == unfinishedSignUpNotice {
            throw error
        } catch {
            throw Err.api(passwordChangedMessage)
        }
    }

    /// The last reset set its password, whether or not the sign-in after it worked. In memory only.
    private var passwordSetByReset = false

    /// Stores the session, then looks up the username for it.
    private func finishSignIn(_ auth: SBAuthResponse) async throws {
        // Read with the new token, before anything is kept: the email used to be saved as the
        // username meanwhile, and it stayed when iOS closed Lore before the answer.
        let username: String?
        do {
            username = try await profileUsername(userId: auth.user.id, bearer: auth.accessToken)
        } catch {
            // After a password reset someone can still be signed in here: not any more.
            clearSession()
            // Offline stays a URLError ("No connection. Try again."). The users table's own reply
            // ("HTTP 503", a PostgREST body) is not a sentence for the login screen.
            if error is URLError { throw error }
            throw Err.api(signInUnfinishedMessage)
        }
        guard let username else {
            // The login exists but its sign-up stopped before the profile row: don't open a
            // signed-in app with no profile. Signing up again with the same details finishes it.
            clearSession()
            await revokeSession(auth.accessToken)
            throw Err.api(unfinishedSignUpNotice)
        }
        save(auth, username: username)
    }

    // MARK: Delete account

    /// One Storage file in the signed-in account's own folder.
    private struct SBAccountFile: Decodable, Equatable {
        let bucketId: String
        let name: String
        enum CodingKeys: String, CodingKey {
            case name
            case bucketId = "bucket_id"
        }
    }

    /// Permanently deletes the signed-in account on the server. The `delete_my_account` database
    /// function does the deleting, and can only ever touch the caller's own account; the app has no
    /// key that could delete anyone. See docs/delete-account.md.
    ///
    /// 1. Dry run. The function runs every delete and undoes it. An account that can't be deleted
    ///    (expired session, migration not applied, a table still pointing at it) stops here with
    ///    nothing touched.
    /// 2. Files. SQL can't remove Storage objects, so the account's own files (avatars, night and
    ///    stop photos, saved cards) go through the Storage API, as this user.
    /// 3. The real call. Every row and then the login, in one transaction. It refuses while any
    ///    file is left, so an account is never deleted with photos left behind.
    ///
    /// Throws `DeleteAccountError`. The stored session is left alone: the caller clears this phone
    /// once this returns.
    func deleteAccount() async throws {
        guard isLoggedIn, let startedUser = userId else { throw DeleteAccountError.sessionExpired }
        // A fresh session for the steps below. If the server refused it (`refresh_token_already_used`
        // means Auth revoked the session, though its access token may have most of an hour left),
        // or the session went away meanwhile, nothing is deleted (#298 review, finding 7).
        let refresh = await refreshSessionShared()
        guard SessionRefreshRecovery.mayGoAhead(refreshRefused: refresh == .rejected, startedUser: startedUser,
                                                storedRefresh: vault.tokens?.refresh,
                                                storedUser: userId) else {
            throw DeleteAccountError.sessionExpired
        }
        var filesRemoved = false
        do {
            _ = try await call("/rest/v1/rpc/delete_my_account", method: "POST", body: ["p_dry_run": true])

            // The list is capped per reply, so ask again until it comes back empty.
            var previous: [SBAccountFile]? = nil
            var passes = 0
            while true {
                let data = try await call("/rest/v1/rpc/list_my_account_files", method: "POST",
                                          body: [String: Any]())
                let files = try decode([SBAccountFile].self, data)
                if let before = previous, before != files { filesRemoved = true }
                if files.isEmpty { break }
                // A whole pass that changed nothing means Storage is refusing. Stop instead of looping.
                passes += 1
                guard files != previous, passes <= 200 else { throw DeleteAccountError.filesRemain }
                for (bucket, group) in Dictionary(grouping: files, by: { $0.bucketId }) {
                    let path = bucket.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? bucket
                    for names in chunked(group.map { $0.name }, size: 100) {
                        // "prefixes" are whole object names here, not prefixes.
                        let reply: Data
                        do {
                            reply = try await call("/storage/v1/object/\(path)", method: "DELETE",
                                                   body: ["prefixes": names])
                        } catch {
                            // No reply, or a server error partway, is not "nothing happened":
                            // Storage may already have removed some of these. Only a plain refusal
                            // (4xx) is sure to have removed none, so only then can the message
                            // still say nothing was deleted.
                            var unclear = error is URLError
                            if case .http(let status, _, _)? = error as? Err, status >= 500 { unclear = true }
                            if unclear { filesRemoved = true }
                            throw error
                        }
                        if let removed = (try? JSONSerialization.jsonObject(with: reply)) as? [Any],
                           !removed.isEmpty {
                            filesRemoved = true
                        }
                    }
                }
                previous = files
            }

            do {
                _ = try await call("/rest/v1/rpc/delete_my_account", method: "POST", body: ["p_dry_run": false])
            } catch {
                // An error the database itself sent back means the transaction rolled back.
                if case .http(_, .some(_), _)? = error as? Err { throw error }
                // Anything else (dropped connection, timeout, gateway error) can arrive after the
                // delete already went through. Ask before telling anyone their account is still here.
                switch await accountStillExists() {
                case .some(false): return
                case .some(true): throw error
                case .none: throw DeleteAccountError.unconfirmed
                }
            }
        } catch let error as DeleteAccountError {
            throw error
        } catch {
            throw deleteAccountError(error, filesRemoved: filesRemoved)
        }
    }

    /// Whether the signed-in account's profile row is still there. Nil when the server can't be
    /// asked. A person can always read their own row, so an empty answer means it is gone.
    private func accountStillExists() async -> Bool? {
        guard let uid = userId,
              // iOS's own wait: "is the account gone?" is worth a minute.
              let data = try? await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "id"], timeout: 60),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return nil }
        return !rows.isEmpty
    }

    private func deleteAccountError(_ error: Error, filesRemoved: Bool) -> DeleteAccountError {
        // Stopped, not "offline" (#298-16): a cancelled request must not read as a lost connection.
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return .stopped }
        if error is URLError { return .offline(filesRemoved: filesRemoved) }
        if case .http(let status, let code, _)? = error as? Err {
            // PGRST301/303: the token is expired or not accepted.
            if status == 401 || code == "PGRST301" || code == "PGRST303" { return .sessionExpired }
            // PGRST202: no such function, so the migration hasn't been applied.
            if code == "PGRST202" { return .notAvailable }
            // LORE1 is raised by delete_my_account while Storage still has this account's files.
            if code == "LORE1" { return .filesRemain }
        }
        return .failed(filesRemoved: filesRemoved)
    }

    /// How a refresh attempt ended.
    enum RefreshOutcome: Equatable {
        /// A new session was stored.
        case renewed
        /// The server refused the refresh token (revoked, unknown, or already used, which means
        /// Auth revoked the session: see `SessionRefreshRecovery`). The session has already been
        /// taken off the phone; signing in again is the only way forward.
        case rejected
        /// No answer, or trouble that may pass (offline, timeout, 429, 5xx, an unreadable reply).
        /// The stored session is kept: being offline never signs anyone out.
        case unavailable
        /// The session changed while the refresh was running (log out, or another account signed
        /// in), so the result was dropped.
        case superseded
    }

    /// The Auth reasons that mean the refresh token itself is dead. Read from the reply's
    /// `error_code` (or the OAuth-style `error`).
    static let refusedRefreshCodes: Set<String> = [
        "refresh_token_not_found", "refresh_token_already_used", "session_not_found",
        "session_expired", "user_banned", "invalid_grant",
    ]

    /// Tells a refused refresh token from a network or server problem. Only a 400, 401 or 403
    /// whose body names one of `refusedRefreshCodes` is a verdict on the token. Everything else
    /// is temporary and keeps the session: a 409 (concurrent refresh, retried later), a 402, a
    /// 404 or any 4xx from a gateway or a misconfigured key, 408, 429, 5xx, and no answer at all.
    static func refreshOutcome(forFailure error: Error) -> RefreshOutcome {
        guard case let Err.http(status, code, _) = error,
              [400, 401, 403].contains(status),
              let code, refusedRefreshCodes.contains(code) else { return .unavailable }
        return .rejected
    }

    /// True while the stored session is still the one a refresh started with: the same refresh
    /// token and the same account.
    static func isSameSession(startedRefresh: String, startedUser: String,
                              currentRefresh: String?, currentUser: String?) -> Bool {
        currentRefresh == startedRefresh
            && currentUser?.caseInsensitiveCompare(startedUser) == .orderedSame
    }

    // MARK: Delete night, leave a night

    /// Deleted nights whose files may still be in Storage, for the signed-in account. Kept on this
    /// phone so a cleanup that was cut short is finished later: the photo bucket's links are public.
    private var nightsWithFilesLeft: [String] {
        get {
            guard let uid = userId else { return [] }
            return UserDefaults.standard.stringArray(forKey: "lore.deletedNightFiles.\(uid)") ?? []
        }
        set {
            guard let uid = userId else { return }
            let key = "lore.deletedNightFiles.\(uid)"
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: key) }
            else { UserDefaults.standard.set(newValue, forKey: key) }
        }
    }

    /// The `delete_night` call: deletes the night if it is there and yours, and answers with your
    /// files for it that are still in Storage.
    private func deleteNightRow(_ id: String) async throws -> [SBAccountFile] {
        let data = try await call("/rest/v1/rpc/delete_night", method: "POST", body: ["p_night_id": id])
        return try decode([SBAccountFile].self, data)
    }

    func deleteNight(id: String) async throws {
        guard userId != nil else { throw Err.api("Not signed in.") }
        let files = try await deleteNightRow(id)
        if !files.isEmpty, !nightsWithFilesLeft.contains(id) { nightsWithFilesLeft.append(id) }
    }

    func deleteNightLater(id: String) {
        guard isServerUUID(id), !nightsWithFilesLeft.contains(id) else { return }
        nightsWithFilesLeft.append(id)
    }

    /// Only nights you deleted are in the list, so asking `delete_night` again deletes nothing you
    /// kept: it lists the files left, and deletes a night that couldn't be asked about at the time
    /// (`deleteNightLater`). A night comes off the list once nothing is left.
    func removeDeletedNightFiles() async {
        let uid = userId
        for id in nightsWithFilesLeft {
            do {
                var previous: [SBAccountFile]? = nil
                while true {
                    let files = try await deleteNightRow(id)
                    // Signed out meanwhile: the list now belongs to the next account.
                    guard isStillSignedIn(as: uid) else { return }
                    if files.isEmpty {
                        nightsWithFilesLeft.removeAll { $0 == id }
                        break
                    }
                    // A pass that changed nothing means Storage is refusing. Stop instead of looping.
                    guard files != previous else {
                        throw Err.api("A deleted night's files are still in Storage.")
                    }
                    for (bucket, group) in Dictionary(grouping: files, by: { $0.bucketId }) {
                        for names in chunked(group.map { $0.name }, size: 100) {
                            // "prefixes" are whole object names here, as in deleteAccount.
                            _ = try await call("/storage/v1/object/\(bucket)", method: "DELETE",
                                               body: ["prefixes": names])
                        }
                    }
                    previous = files
                }
            } catch {
                ErrorReporter.shared.report(error, source: "deleteNight.files")
            }
        }
    }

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

    /// Swaps the stored refresh token for a new session, if it can. `send` calls this (through
    /// `refreshSessionShared`) whenever the server rejects an expired token; account deletion also
    /// calls it up front. If the swap fails for a passing reason, the stored token is left alone
    /// and the caller sees the original expired-session error. A reply that arrives after the
    /// person logged out or switched accounts is dropped, never saved. Tokens that can't be read
    /// right now (the Keychain before the first unlock) count as `.unavailable`: nobody is signed
    /// out for that.
    ///
    /// What a failure does is `SessionRefreshRecovery`'s call: a lost reply is retried (twice at
    /// most, `lostReplyRetryPause` apart) while still inside the server's reuse window; a newer
    /// stored session is used. A refused token, `refresh_token_already_used` included (Auth has
    /// revoked the whole session), takes the session off the phone right here, before any waiting
    /// request can go out with its access token (`endRefusedSession`).
    private func refreshSession() async -> RefreshOutcome {
        var retries = 0
        // Uptime, not the wall clock: setting the phone's time mustn't stretch or shrink the window.
        let firstTry = ProcessInfo.processInfo.systemUptime
        func sinceFirstTry() -> TimeInterval { ProcessInfo.processInfo.systemUptime - firstTry }
        while true {
            guard let token = vault.tokens?.refresh, !token.isEmpty, let uid = userId else {
                // Gone during a retry's pause (log out): the same answer as a session gone mid-try.
                return retries > 0 ? .superseded : .unavailable
            }
            let data: Data
            do {
                // A retry only waits for what is left of the reuse window (#298 review, finding 12);
                // the first try finishes inside the background hold (re-review, N3).
                let timeout = retries > 0
                    ? SessionRefreshRecovery.retryTimeout(sinceFirstTry: sinceFirstTry())
                    : SessionRefreshRecovery.firstTryTimeout
                data = try await call("/auth/v1/token?grant_type=refresh_token", method: "POST",
                                      body: ["refresh_token": token], authd: false, timeout: timeout)
            } catch {
                let step = SessionRefreshRecovery.step(
                    after: Self.refreshFailure(error), sentRefresh: token, sentUser: uid,
                    storedRefresh: vault.tokens?.refresh, storedUser: userId,
                    retries: retries, sinceFirstTry: sinceFirstTry())
                switch step {
                case .useStoredSession: return .renewed
                case .retryNow:
                    retries += 1
                    try? await Task.sleep(nanoseconds: UInt64(max(0, Self.lostReplyRetryPause) * 1_000_000_000))
                    continue
                case .keepSession: return .unavailable
                case .signOut:
                    // Not announced if the session changed in between: that would sign out the
                    // new one.
                    return endRefusedSession(refresh: token) ? .rejected : .superseded
                case .sessionGone: return .superseded
                }
            }
            guard let auth = try? decode(SBAuthResponse.self, data) else { return .unavailable }
            // Kept, stored or not, so log out's own refresh of this token can use it rather than
            // spend the token a second time (`renewEndingSession`).
            refreshLock.withLock { lastRefreshReply = (token, auth) }
            guard auth.user.id.caseInsensitiveCompare(uid) == .orderedSame else { return .unavailable }
            // Stored only while the same session is still signed in (checked and written under the
            // vault's lock): the person may have logged out, or someone else logged in, while the
            // request was out, and this late reply must not bring that session back.
            return vault.replace(refreshToken: token, with: Self.tokens(auth)) ? .renewed : .superseded
        }
    }

    /// The reply of the latest refresh (cleared when one starts), with the refresh token it was
    /// sent with. In memory only. Guarded by `refreshLock`.
    private var lastRefreshReply: (sent: String, auth: SBAuthResponse)?

    /// The pause before each retry of a lost refresh reply. Tests shorten it.
    static var lostReplyRetryPause: TimeInterval = SessionRefreshRecovery.retryPause

    /// The server refused this session's refresh token (`refresh_token_already_used` means Auth
    /// revoked the whole session). Its access token can still pass PostgREST and Storage until it
    /// expires, so the session comes off the phone now, written through, instead of waiting for
    /// `AuthModel` to hear about it: no request goes out with it again, and a force-quit can't
    /// bring it back. The sign-out that follows still gets the access token once, for the
    /// push-token delete (`takeRefusedSession`), with no refresh token: that one is dead. False,
    /// and nothing touched, when the stored session is no longer the refused one.
    ///
    /// `signOutUnfinishedKey` is written with it, and cleared once log out has cleared this
    /// account's data: if the app is killed in between, the next launch finishes the job
    /// (`AuthModel.finishInterruptedSignOut`). The push-token row is noted for that account's next
    /// sign-in too (`PendingPushTokenDelete`).
    private func endRefusedSession(refresh: String) -> Bool {
        guard let stored = vault.tokens, stored.refresh == refresh else { return false }
        let access: String? = stored.access
        let uid = userId
        clearSession()
        UserDefaults.standard.set(true, forKey: Self.signOutUnfinishedKey)
        // Whose data is still on the phone: a kill before log out must not cost that account the
        // stop photos of its unsaved nights.
        if let uid { UserDefaults.standard.set(uid, forKey: Self.signOutUnfinishedUserKey) }
        if let uid, let device = UserDefaults.standard.string(forKey: "push.deviceToken") {
            PendingPushTokenDelete(token: device, userId: uid).save()   // writes through
        }
        UserDefaults.standard.synchronize()
        let held = access.map { EndingSession(accessToken: $0, refreshToken: nil, userId: uid) }
        refusedSessionLock.withLock { refusedSession = held }
        if let held {
            // Not kept in memory if no signed-in `AuthModel` takes it (#298 re-review, N4).
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0, SupabaseAPI.refusalHoldLimit) * 1_000_000_000))
                guard let self else { return }
                self.refusedSessionLock.withLock {
                    if self.refusedSession === held { self.refusedSession = nil }
                }
            }
        }
        return true
    }

    /// True while a refused session is held for the sign-out that follows. Tests read it.
    var holdsRefusedSession: Bool { refusedSessionLock.withLock { refusedSession != nil } }

    /// Set while a refused session is off the phone but its account's data may not be yet.
    static let signOutUnfinishedKey = "lore.signOutUnfinished"
    /// The account that sign-out is for. Cleared with `signOutUnfinishedKey`.
    static let signOutUnfinishedUserKey = "lore.signOutUnfinishedUser"

    /// How long the refresh's background hold may wait for the sign-out after a refusal, at most,
    /// and how long the refused session is held for it. Under iOS's ~30 s. Tests shorten it.
    static var refusalHoldLimit: TimeInterval = 20

    /// The refresh's background hold, kept after a refusal until `AuthModel` has signed out.
    /// Guarded by `refusedSessionLock`.
    private var refusalHold: (() async -> Void)?

    private func keepHoldForSignOut(_ release: @escaping () async -> Void) {
        let previous = refusedSessionLock.withLock { () -> (() async -> Void)? in
            defer { refusalHold = release }
            return refusalHold
        }
        Task {
            await previous?()
            // Never longer than the limit, even if no sign-out comes to release it. Ending a hold
            // twice is harmless (`BackgroundHold.end`).
            try? await Task.sleep(nanoseconds: UInt64(max(0, SupabaseAPI.refusalHoldLimit) * 1_000_000_000))
            await release()
        }
    }

    /// Lets the app be suspended again once the sign-out after a refusal is done.
    func releaseRefusalHold() async {
        let release = refusedSessionLock.withLock { () -> (() async -> Void)? in
            defer { refusalHold = nil }
            return refusalHold
        }
        await release?()
    }

    /// Reads a failed refresh for `SessionRefreshRecovery`. A dropped connection or a timeout may
    /// have lost a reply the server already sent; `refresh_token_already_used` comes as an
    /// `error_code` or, from older Auth, as `invalid_grant` with "Already Used" in its raw text.
    /// Both refusals sign out, so if that text ever changes it is still read as a refusal.
    static func refreshFailure(_ error: Error) -> SessionRefreshFailure {
        if let e = error as? URLError, e.code == .networkConnectionLost || e.code == .timedOut {
            return .replyLost
        }
        guard refreshOutcome(forFailure: error) == .rejected else { return .temporary }
        // The code only: `errorCode` gives older Auth's `invalid_grant` + "Already Used" reply
        // this code from the raw body.
        if case let Err.http(_, code, _) = error, code == "refresh_token_already_used" {
            return .alreadyUsed
        }
        return .refused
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

    // MARK: Overlapping nights (behind `LaunchFlags.overlappingNights`)

    /// Server ids of a night's stops by `sort_order`, for per-stop people (`set_stop_people`).
    func serverStopIds(nightId: String) async throws -> [Int: String] {
        guard SupabaseAPI.isUUID(nightId) else { return [:] }
        return try await stopIdsBySortOrder(nightId: nightId)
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

    /// Everyone who ranked a shared night: the owner's row and each tagged friend's linked copy.
    /// Pass the original night's id. Empty for local-only ids.
    func compareNight(nightId: String) async throws -> [SBCompareRow] {
        guard SupabaseAPI.isUUID(nightId) else { return [] }
        let data = try await call("/rest/v1/rpc/compare_night", method: "POST", body: ["p_night_id": nightId])
        return try decode([SBCompareRow].self, data)
    }

    /// Whether your night is "Only me" (#132's `nights.visibility`). Nil when it can't tell:
    /// a local-only id, no answer, or a database without the column yet (before #132).
    func nightIsPrivate(nightId: String) async -> Bool? {
        guard SupabaseAPI.isUUID(nightId),
              let data = try? await call("/rest/v1/nights", params: ["id": "eq.\(nightId)", "select": "visibility"]),
              let rows = try? decode([SBNightVisibility].self, data),
              let row = rows.first else { return nil }
        return row.isPrivate
    }

    /// How many photos of yours are on your night, for the text that invites someone to it. Nil when it
    /// can't tell.
    func myPhotoCount(nightId: String) async -> Int? {
        struct Row: Decodable { let id: String }
        guard let uid = userId, isServerUUID(nightId),
              let data = try? await call("/rest/v1/night_photos", params: [
                  "night_id": "eq.\(nightId)", "user_id": "eq.\(uid)", "select": "id",
              ]) else { return nil }
        return (try? decode([Row].self, data))?.count
    }

    /// Whether anyone but you added photos to your night. False when it can't tell.
    func friendsAddedPhotos(nightId: String) async -> Bool {
        struct Row: Decodable { let id: String }
        guard let uid = userId, isServerUUID(nightId),
              let data = try? await call("/rest/v1/night_photos", params: [
                  "night_id": "eq.\(nightId)", "user_id": "neq.\(uid)", "select": "id", "limit": "1",
              ]),
              let rows = try? decode([Row].self, data) else { return false }
        return !rows.isEmpty
    }

    /// Switches your night between "Only me" and public: `PATCH nights?id=eq.<id>` with
    /// `{"visibility": ...}`, the switch #132 documents. Only the owner's row changes; if none
    /// did (not yours, or gone), it throws.
    ///
    /// Making a night private also removes its saved share card: the link in `card_url` and the
    /// file in Storage (`removePrivateNightCards`). The card is read first, because once
    /// 20261216210000 is applied the server clears `card_url` as the night goes private.
    func setNightPrivate(nightId: String, _ isPrivate: Bool) async throws {
        let card = isPrivate ? (try? await nightCardState(nightId))?.cardUrl : nil
        let data = try await call("/rest/v1/nights", method: "PATCH",
                                  params: ["id": "eq.\(nightId)", "select": "visibility"],
                                  body: ["visibility": isPrivate ? "private" : "public"],
                                  prefer: "return=representation")
        let rows = try decode([SBNightVisibility].self, data)
        guard rows.first?.isPrivate == isPrivate else {
            throw Err.api("Couldn't change who can see this night. Try again.")
        }
        guard isPrivate else { return }
        await removePrivateNightCards(nightId: nightId, knownCard: card)
        // Before 20261216210000 the row still names the card; it is gone now.
        if card != nil {
            _ = try? await call("/rest/v1/nights", method: "PATCH",
                                params: ["id": "eq.\(nightId)", "card_url": "not.is.null"],
                                body: ["card_url": NSNull()], prefer: "return=minimal")
        }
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

    /// Server ids of a night's stops, keyed by `sort_order` (their position in the night).
    private func stopIdsBySortOrder(nightId: String) async throws -> [Int: String] {
        var out: [Int: String] = [:]
        for r in try await stopRows(nightId: nightId) {
            if let i = r.sortOrder { out[i] = r.id }
        }
        return out
    }

    /// Every stop of the night on the server: its id and `sort_order`.
    private func stopRows(nightId: String) async throws -> [(id: String, sortOrder: Int?)] {
        let data = try await call("/rest/v1/stops",
                                  params: ["night_id": "eq.\(nightId)", "select": "id,sort_order"])
        struct StopIdRow: Decodable { let id: String; let sort_order: Int? }
        return try decode([StopIdRow].self, data).map { ($0.id, $0.sort_order) }
    }

    private static let rankingKeys = ["bucket", "rank_index", "category_rank"]

    private func stripRankingKeys(_ body: Any) -> Any {
        if let d = body as? [String: Any] {
            return d.filter { !Self.rankingKeys.contains($0.key) }
        }
        if let rows = body as? [[String: Any]] {
            return rows.map { $0.filter { !Self.rankingKeys.contains($0.key) } }
        }
        return body
    }

    /// Sends a write. If it fails only because the ranking columns are missing,
    /// retries once without them and returns true ("columns missing").
    private func writeWithRankingFallback(_ path: String, method: String, params: [String: String] = [:],
                                          body: Any) async throws -> Bool {
        do {
            _ = try await call(path, method: method, params: params, body: body, prefer: "return=minimal")
            return false
        } catch let err where isMissingRankingColumn(err.localizedDescription) {
            let stripped = stripRankingKeys(body)
            if let d = stripped as? [String: Any], d.isEmpty { return true }
            _ = try await call(path, method: method, params: params, body: stripped, prefer: "return=minimal")
            return true
        }
    }

    /// Saves a new night and its stops, including bucket and rank order, then uploads
    /// any staged stop photos and ticks matching want-to-try places. Each ranked stop is saved
    /// with its rank in one call, `add_stop_with_rank` (see `newNightStopWrites`).
    /// Throws `RankingColumnsMissingError` after saving if the nights table lacks the rank columns.
    /// Stops are never saved without their rank: a failed stop write throws `NightSavedStopsFailedError`,
    /// which says how many of the night's stops did save. The staged photos of the stops that did
    /// save still upload; only those of stops that didn't are marked failed (`stagedPhotosBySavedStop`).
    /// Returns lines for things that didn't save even though the night did (tagged friends).
    @discardableResult
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String? = nil) async throws -> [String] {
        try await syncNight(id: id, title: title, person: person, date: date, score: score, bucket: bucket,
                            rankIndex: rankIndex, stops: stops, taggedFromNightId: taggedFromNightId, onlyMe: false)
    }

    /// `onlyMe`: the night's first write already says "visibility":"private", so no push, no feed row
    /// and no friend ever sees it. Nothing here falls back to a shared save.
    @discardableResult
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String?, onlyMe: Bool) async throws -> [String] {
        let staged = await StopPhotoUploads.shared.claim(nightId: id)
        let tags = NightTagQueue.shared.take(nightId: id)
        let ownsPass = !staged.isEmpty
        guard let uid = userId else {
            await StopPhotoUploads.shared.fail(staged, reason: "Sign in again to upload these photos.")
            if ownsPass { await StopPhotoUploads.shared.release(nightId: id) }
            NightTagQueue.shared.stage(tags, nightId: id)
            throw Err.api("Not signed in, so this night was not saved to the server.")
        }
        var missing = false
        var nightSaved = false
        // Stops that reached the server (or already had), so a partial failure only fails the
        // photos of the stops that didn't save.
        var savedStopIds = Set<String>()
        var warnings: [String] = []
        let stopIdBySort = Dictionary(uniqueKeysWithValues: stops.enumerated().map { ($0.offset, $0.element.id) })
        // A stop tag staged by its place gets that stop's own id (the place is in `stops`, the
        // order this save sends), so it can wait for and follow its stop like any other.
        let nightWideTags = tags.filter { !$0.isStopTag }
        let stopTags = tags.filter(\.isStopTag).map { t -> PendingNightTag in
            guard t.stopId == nil, let i = t.stopIndex, let sid = stopIdBySort[i], SupabaseAPI.isUUID(sid) else { return t }
            var tagged = t
            tagged.stopId = sid
            return tagged
        }
        // Every tag not on the server yet. Whatever is left when this returns or throws goes back
        // in `NightTagQueue`, and from there into the night outbox, to be sent again.
        var tagsLeft = tags
        do {
            // Title and person are one-line values: never send a newline (see `singleLineText`).
            var nb: [String: Any] = ["id": id, "user_id": uid, "title": singleLineText(title),
                                     "person": singleLineText(person), "date": date]
            if let s = score, s.isFinite { nb["score"] = s }
            if let b = bucket { nb["bucket"] = b.rawValue }
            if let r = rankIndex { nb["rank_index"] = r }
            // Your own ranking of a night a friend tagged you in; compare_night() joins on it.
            let source = taggedFromNightId.flatMap { SupabaseAPI.isUUID($0) ? $0 : nil }
            if let source { nb["tagged_from_night_id"] = source }
            if onlyMe { nb["visibility"] = "private" }
            do {
                var copy: RankedCopyRow? = nil
                // `save_ranked_copy` has no way to say Only me and would save it shared: an Only me
                // copy goes in as a row of its own (its insert trigger still allows one link a night).
                if let source, !onlyMe { copy = try await saveRankedCopy(nb, source: source) }
                if let copy, copy.nightId.lowercased() == id.lowercased() {
                    // There from an earlier try: bring it up to date, as below.
                    if !copy.created { try await updateNight(id: id, title: title, person: person, date: date) }
                } else {
                    // You have a copy of that night already. This one isn't saved over it or beside
                    // it, unless stop photos came with it: those are kept, on a night of its own.
                    if let copy {
                        guard !staged.isEmpty else { throw AlreadyRankedCopyError(copyId: copy.nightId) }
                        nb["tagged_from_night_id"] = nil
                    }
                    missing = try await writeWithRankingFallback("/rest/v1/nights", method: "POST", body: nb)
                }
            } catch let error as Err where error.isUniqueViolation {
                // Sent again after a try whose reply never arrived: the night made it last time.
                // Its id is a UUID made on this phone, so it can't be someone else's night. The row
                // there is as it was then, so bring it up to date with edits made since.
                // Only me first: that earlier try may have saved it shared, and nothing more goes
                // on it until the server has it private.
                if onlyMe { try await setNightPrivate(nightId: id, true) }
                try await updateNight(id: id, title: title, person: person, date: date)
            }
            nightSaved = true
            let nightWide = await sendNightTags(nightWideTags, nightId: id, taggedBy: uid)
            if let w = nightWide.failureLine { warnings.append(w) }
            // Stop tags wait for their stops, below.
            tagsLeft = nightWide.left + stopTags

            if !stops.isEmpty {
                let writes = newNightStopWrites(stops, nightId: id)
                // Stops that reached the server, for the banner if a later one fails.
                var savedStops = 0
                // A ranked stop is saved with its rank in one call (add_stop_with_rank), so it
                // never lands unranked. One call per stop, in timeline order; the first failure
                // stops the rest and surfaces as NightSavedStopsFailedError.
                for p in writes.ranked {
                    do {
                        do {
                            try await saveRankedNewStop(p)
                        } catch let err as Err where err.isMissingColumn && p.latitude != nil
                                                   && !isMissingRankingColumn(err.localizedDescription) {
                            // Only before the stop_coordinates migration: same stop and rank, no coordinates.
                            try await saveRankedNewStop(p.withoutCoordinates)
                        }
                    } catch let error where isStopAlreadySaved(error) {
                        // Re-sending a half-saved night: this stop made it last time.
                    } catch {
                        throw NightSavedStopsFailedError(reason: plainMessage(error, fallback: "Try again."), alsoFailed: warnings,
                                                         saved: savedStops, total: stops.count,
                                                         kind: sendFailureKind(error))
                    }
                    savedStops += 1
                    if let sid = p.stopId { savedStopIds.insert(sid) }
                }
                // Stops without a full rank, as rows. Never retried without their rank columns.
                let sb = writes.rows
                let groups = Dictionary(grouping: sb) { $0.keys.sorted().joined(separator: ",") }
                for key in groups.keys.sorted() {
                    let rows = groups[key] ?? []
                    let post: ([[String: Any]]) async throws -> Void = { rows in
                        do {
                            _ = try await self.call("/rest/v1/stops", method: "POST", body: rows,
                                                    prefer: "return=minimal")
                        } catch let err where retriesSyncStopsWithoutCoordinates(err, rows: rows) {
                            _ = try await self.call("/rest/v1/stops", method: "POST",
                                                    body: stopRowsWithoutCoordinates(rows),
                                                    prefer: "return=minimal")
                        }
                    }
                    do {
                        do {
                            try await post(rows)
                        } catch let error where isStopAlreadySaved(error) && rows.count > 1 {
                            // Re-sending a half-saved night: some of these stops made it last
                            // time, and Postgres refuses the whole batch for them. One at a time,
                            // a 23505 counts as saved, as it does for a ranked stop.
                            for row in rows {
                                do { try await post([row]) } catch let e where isStopAlreadySaved(e) {}
                            }
                        } catch let error where isStopAlreadySaved(error) {
                            // The one stop is already there.
                        }
                    } catch {
                        throw NightSavedStopsFailedError(reason: plainMessage(error, fallback: "Try again."), alsoFailed: warnings,
                                                         saved: savedStops, total: stops.count,
                                                         kind: sendFailureKind(error))
                    }
                    savedStops += rows.count
                    savedStopIds.formUnion(rows.compactMap { $0["id"] as? String })
                }
            }
            // Once every stop is there, and before the photos: a try that stops here has sent none twice.
            if let last = stops.last, last.leftMinutes != nil {
                do {
                    try await saveStopEnd(last.leftMinutes, stopId: last.id, nightId: id)
                } catch {
                    throw NightSavedStopsFailedError(reason: plainMessage(error, fallback: "Try again."), alsoFailed: warnings,
                                                     saved: stops.count, total: stops.count,
                                                     kind: sendFailureKind(error))
                }
            }
            // Only to stops that are on the server now (saved, or already there): a tag on any
            // other stop is never sent, so it can't fail. One on a stop of this night waits for
            // it; one on a stop no longer in the night has nothing to go to and is dropped.
            let onStops = await sendNightTags(stopTags, nightId: id, taggedBy: uid, stopsOnServer: savedStopIds)
            if let w = onStops.failureLine { warnings.append(w) }
            let nightStops = Set(stops.map { $0.id.lowercased() })
            tagsLeft = nightWide.left + onStops.left.filter { t in t.stopId.map { nightStops.contains($0.lowercased()) } ?? true }
            await uploadStagedStopPhotos(staged, nightId: id, uid: uid, stopIdBySort: stopIdBySort,
                                         stopNames: stops.map { $0.name })
            let logged = stops.map { s -> (name: String, placeId: String?) in (s.name, nil) }
            do { try await markWantToTryDone(matching: logged) } catch { /* best effort */ }
        } catch {
            // No night to tag yet: the tags wait in the queue for the night's next try. A stop
            // that didn't save: its tags wait (in the night outbox) to follow it.
            if nightSaved {
                NightTagQueue.shared.keepLeft(tagsLeft, nightId: id)
            } else {
                NightTagQueue.shared.requeue(tagsLeft, nightId: id)
            }
            let reason = !isServerUUID(id) ? Self.notOnServer
                : nightSaved ? "This stop didn't save, so its photos have nothing to attach to."
                : "This night didn't save to the server, so its photos can't attach."
            let split = stagedPhotosBySavedStop(staged, stops: stops, savedStopIds: savedStopIds)
            await uploadStagedStopPhotos(split.saved, nightId: id, uid: uid, stopIdBySort: stopIdBySort,
                                         stopNames: stops.map { $0.name })
            await StopPhotoUploads.shared.fail(split.unsaved, reason: reason)
            if ownsPass { await StopPhotoUploads.shared.release(nightId: id) }
            throw error
        }
        if ownsPass { await StopPhotoUploads.shared.release(nightId: id) }
        // Tags that didn't land (a failed write): left for `AppModel` to keep in the outbox.
        NightTagQueue.shared.keepLeft(tagsLeft, nightId: id)
        if missing { throw RankingColumnsMissingError(alsoFailed: warnings) }
        return warnings
    }

    /// What `save_ranked_copy` answered: your copy of the friend's night, and whether this call made it.
    private struct RankedCopyRow: Decodable {
        let nightId: String
        let created: Bool
        enum CodingKeys: String, CodingKey { case created; case nightId = "night_id" }
    }

    /// Saves your own ranking of a friend's night, once per person and night, with the values of its
    /// `nights` row (20261222160000_resilience_idempotency_rpcs.sql). When you already have one it
    /// comes back and nothing is written. Nil when the server doesn't have the function yet: the row
    /// is then inserted as any other night's.
    private func saveRankedCopy(_ row: [String: Any], source: String) async throws -> RankedCopyRow? {
        var body: [String: Any] = ["p_source": source]
        for key in ["id", "title", "person", "date", "score", "bucket", "rank_index"] {
            if let value = row[key] { body["p_\(key)"] = value }
        }
        do {
            let data = try await call("/rest/v1/rpc/save_ranked_copy", method: "POST", body: body)
            guard let copy = try decode([RankedCopyRow].self, data).first else {
                throw Err.api("The server didn't send the saved night back.")
            }
            return copy
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// PATCHes rank fields on nights and stops that already exist, so an insert
    /// that shifts neighbors keeps the server in step.
    /// Every row is attempted even if an earlier one fails, unless the connection is gone: then it
    /// stops there. Each row would wait out its own timeout, a minute apiece, and every later write
    /// (the next night included) waits behind this one; the whole order is sent again later anyway.
    /// Afterwards it throws one error: the first unexpected failure, or else `RankingColumnsMissingError`.
    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
        guard userId != nil else { return }
        var missing = false
        var firstError: Error? = nil
        for n in nights {
            var body: [String: Any] = [:]
            if let s = n.score, s.isFinite { body["score"] = s }
            if !missing {
                body["bucket"] = n.bucket.rawValue
                body["rank_index"] = n.rankIndex
            }
            guard !body.isEmpty else { continue }
            do {
                if try await writeWithRankingFallback("/rest/v1/nights", method: "PATCH",
                                                      params: ["id": "eq.\(n.id)"], body: body) {
                    missing = true
                }
            } catch {
                if ConnectionWatch.isConnectionError(error) { throw error }
                if firstError == nil { firstError = error }
            }
        }
        if !missing {
            for s in stops {
                let body: [String: Any] = ["bucket": s.bucket.rawValue, "category_rank": s.categoryRank]
                do {
                    if try await writeWithRankingFallback("/rest/v1/stops", method: "PATCH",
                                                          params: ["id": "eq.\(s.id)"], body: body) {
                        missing = true
                        break
                    }
                } catch {
                    if ConnectionWatch.isConnectionError(error) { throw error }
                    if firstError == nil { firstError = error }
                }
            }
        }
        if let e = firstError { throw e }
        if missing { throw RankingColumnsMissingError() }
    }

    /// The most rows the server answers with at once.
    private static let libraryPageSize = 1000
    /// Longer than other reads (`ReadLimits`): it is the biggest, editing waits for it, and last time's
    /// nights are on screen meanwhile.
    static let libraryTimeout: TimeInterval = 30

    /// Loads the signed-in user's nights and stops, oldest first, and rebuilds the local database.
    func fetchMyLibrary() async throws -> MyLibrary {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let withRanks = "id,user_id,title,person,date,score,created_at,bucket,rank_index,"
            + "stops(id,name,category,subtype,area,highlight,sort_order,time_minutes,latitude,longitude,bucket,category_rank)"
        // "Rank it too" links. Asked for on top of everything else, so a database without the
        // column steps down to `withRanks` and loses only the links.
        let withLinks = "id,user_id,title,person,date,score,created_at,bucket,rank_index,tagged_from_night_id,"
            + "stops(id,name,category,subtype,area,highlight,sort_order,time_minutes,latitude,longitude,bucket,category_rank)"
        let ranksOnly = "id,user_id,title,person,date,score,created_at,bucket,rank_index,"
            + "stops(id,name,category,subtype,area,highlight,sort_order,time_minutes,bucket,category_rank)"
        let withoutRanks = "id,user_id,title,person,date,score,created_at,"
            + "stops(id,name,category,subtype,area,highlight,sort_order,time_minutes)"
        func params(_ select: String) -> [String: String] {
            // By id too, so nights made in the same moment keep their order from page to page.
            ["user_id": "eq.\(uid)", "select": select, "order": "created_at.asc,id.asc"]
        }
        func missingColumn(_ error: Error) -> Bool {
            (error as? Err)?.isMissingColumn == true || isMissingRankingColumn(error.localizedDescription)
        }
        /// Richest first; each step leaves out columns an older database doesn't have.
        let steps = [withLinks, withRanks, ranksOnly, withoutRanks]
        var step = 0
        // Who can see each night (#132), asked for on its own, so a database without it loses only that.
        var asksVisibility = true
        // When the last stop ended, the same way.
        var asksEnds = stopEndsLive != false
        /// The columns this database has, for the pages after the first.
        var settled = ""
        var answer: Data?
        while answer == nil {
            settled = asksVisibility ? "visibility," + steps[step] : steps[step]
            if asksEnds { settled = settled.replacingOccurrences(of: "time_minutes", with: "time_minutes," + Self.stopEnd) }
            do {
                answer = try await call("/rest/v1/nights", params: params(settled), timeout: Self.libraryTimeout)
            } catch let error where missingColumn(error) {
                if asksEnds, Self.isMissingStopEnd(error) {
                    asksEnds = false
                    stopEndsLive = false
                } else if asksVisibility, error.localizedDescription.lowercased().contains("visibility") {
                    asksVisibility = false
                } else if step + 1 < steps.count {
                    step += 1
                } else {
                    throw error
                }
            }
        }
        if asksEnds { stopEndsLive = true }
        let available = step < steps.count - 1
        let linksAsked = step == 0
        let data = answer ?? Data()
        var nights = try decode([SBNight].self, data)
        // The server hands out at most `libraryPageSize` rows at a time, oldest first, so a longer
        // library was missing its newest nights. A full page means there may be more.
        let select = settled
        var known = Set(nights.map(\.id))
        var pageCount = nights.count
        var asked = nights.count
        while pageCount >= Self.libraryPageSize {
            var next = params(select)
            next["offset"] = String(asked)
            next["limit"] = String(Self.libraryPageSize)
            let page = try decode([SBNight].self, try await call("/rest/v1/nights", params: next, timeout: Self.libraryTimeout))
            pageCount = page.count
            asked += page.count
            nights += page.filter { known.insert($0.id).inserted }
        }
        return MyLibrary(db: buildLibraryDatabase(nights), rankingColumnsAvailable: available,
                         copyLinks: linksAsked ? libraryCopyLinks(nights) : nil)
    }

    // MARK: Feed

    static let feedPageSize = 20

    /// Richest select first. A page steps down when PostgREST rejects one, so a database
    /// without `night_tags` or `night_photos.stop_id` still serves the feed. Author names
    /// are not embedded: `users` only returns the caller's own row, so they are filled
    /// from `public_profiles` afterwards.
    private static let feedSelects: [String] = [
        "*,stops(*),night_photos(id,url,stop_id),night_tags(tagged_user_id)",
        "*,stops(*),night_photos(id,url),night_tags(tagged_user_id)",
        "*,stops(*),night_photos(id,url,stop_id)",
        "*,stops(*),night_photos(id,url)",
    ]

    /// Index into `feedSelects` that page 0 settled on. Later pages start there.
    private var feedSelectIndex = 0

    /// The most rows the server answers in one request (Supabase's default max rows).
    static let maxRowsPerRequest = 1000

    /// Every row of a read that can pass `maxRowsPerRequest`. One unpaged request silently left the
    /// rest out. `order` has to end in something unique, so no row falls between two pages.
    private func callForAllRows<T: Decodable>(_ type: T.Type, _ path: String, params: [String: String],
                                              order: String) async throws -> [T] {
        var out: [T] = []
        while true {
            var page = params
            page["order"] = order
            page["limit"] = "\(SupabaseAPI.maxRowsPerRequest)"
            if !out.isEmpty { page["offset"] = "\(out.count)" }
            let rows = try decode([T].self, try await call(path, params: page))
            out += rows
            guard rows.count >= SupabaseAPI.maxRowsPerRequest else { return out }
        }
    }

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

    /// One page of nights posted by `followedIds`, newest first. The server filters on those ids.
    /// Blocked accounts are taken out of the filter, and their tags out of other people's nights.
    func fetchFeed(followedIds: [String], offset: Int) async throws -> [SBNight] {
        let authors = followedIds.filter { !isBlocked($0) }
        guard isLoggedIn, !authors.isEmpty else { return [] }
        let perf = PerfSignpost.begin("feed.fetch")
        defer { PerfSignpost.end(perf) }
        var params = [
            "order": "created_at.desc,id.desc",
            "limit": "\(SupabaseAPI.feedPageSize)",
            "night_photos.order": "created_at.asc",
        ]
        if authors.count > SupabaseAPI.maxAuthorsPerRequest {
            let ids = try await newestNightIds(by: authors, offset: offset, limit: SupabaseAPI.feedPageSize)
            guard !ids.isEmpty else { return [] }
            params["id"] = "in.(\(ids.joined(separator: ",")))"
        } else {
            params["user_id"] = "in.(\(authors.joined(separator: ",")))"
            params["offset"] = "\(offset)"
        }
        var index = offset == 0 ? 0 : feedSelectIndex
        var nights: [SBNight] = []
        while true {
            params["select"] = SupabaseAPI.feedSelects[index]
            do {
                let data = try await call("/rest/v1/nights", params: params)
                feedSelectIndex = index
                nights = try decode([SBNight].self, data)
                for i in nights.indices {
                    nights[i].nightTags = nights[i].nightTags?.filter { !isBlocked($0.taggedUserId) }
                }
                break
            } catch let error where isFeedSchemaError(error) && index + 1 < SupabaseAPI.feedSelects.count {
                index += 1
            }
        }
        await enrichFeed(&nights)
        return nights
    }

    /// One night as the feed reads it, with its photos, places and people: what the full night page
    /// shows. Nil when you can't read it (the public version is `fetchLinkedNight`'s) or its owner is
    /// blocked.
    func fetchFeedNight(id: String) async throws -> SBNight? {
        try await fetchFeedNights(ids: [id], asksForEverySide: true).first
    }

    /// Several of them at once, in no set order. `asksForEverySide` is `enrichFeed`'s.
    func fetchFeedNights(ids: [String], asksForEverySide: Bool = false) async throws -> [SBNight] {
        let wanted = ids.filter(SupabaseAPI.isUUID)
        guard isLoggedIn, !wanted.isEmpty else { return [] }
        var params = ["id": wanted.count == 1 ? "eq.\(wanted[0])" : "in.(\(wanted.joined(separator: ",")))",
                      "limit": "\(wanted.count)", "night_photos.order": "created_at.asc"]
        var index = feedSelectIndex
        while true {
            params["select"] = SupabaseAPI.feedSelects[index]
            do {
                let data = try await call("/rest/v1/nights", params: params)
                var nights = try decode([SBNight].self, data).filter { !isBlocked($0.userId) }
                for i in nights.indices {
                    nights[i].nightTags = nights[i].nightTags?.filter { !isBlocked($0.taggedUserId) }
                }
                await enrichFeed(&nights, asksForEverySide: asksForEverySide)
                return nights
            } catch let error where isFeedSchemaError(error) && index + 1 < SupabaseAPI.feedSelects.count {
                index += 1
            }
        }
    }

    /// The most people one `user_id=in.(…)` filter names. Someone who follows several hundred (first
    /// run can follow 300 at once) made a URL too long to send, so the feed's older nights and
    /// friends' places didn't load.
    static let maxAuthorsPerRequest = 100

    /// A night's place in a newest-first list. The server writes every time in UTC and trims trailing
    /// zeros, so comparing the text compares the times.
    struct NightStamp: Decodable, Equatable {
        let id: String
        let createdAt: String
        enum CodingKeys: String, CodingKey { case id; case createdAt = "created_at" }
    }

    /// `offset` then `limit` of several newest-first lists read as one. Each list has to hold its
    /// first `offset + limit` rows. Pure, for tests.
    static func newest(_ lists: [[NightStamp]], offset: Int, limit: Int) -> [String] {
        let merged: [NightStamp] = Array(lists.joined())
        let all: [NightStamp] = merged.sorted { (a: NightStamp, b: NightStamp) -> Bool in
            if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            return a.id > b.id
        }
        let page: ArraySlice<NightStamp> = all.dropFirst(max(0, offset)).prefix(max(0, limit))
        return page.map { $0.id }
    }

    /// Ids of the newest nights by a long list of people, asked for in parts: ids and times only,
    /// then the caller reads the page's own nights in full.
    private func newestNightIds(by authors: [String], offset: Int, limit: Int) async throws -> [String] {
        var lists: [[NightStamp]] = []
        for chunk in chunked(authors, size: SupabaseAPI.maxAuthorsPerRequest) {
            let data = try await call("/rest/v1/nights", params: [
                "user_id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,created_at",
                "order": "created_at.desc,id.desc",
                "limit": "\(offset + limit)",
            ])
            lists.append(try decode([NightStamp].self, data))
        }
        return Self.newest(lists, offset: offset, limit: limit)
    }

    /// A select failed because a table, column, relationship, or grant is missing.
    private func isFeedSchemaError(_ error: Error) -> Bool {
        guard let e = error as? Err else { return false }
        if case .missingTable = e { return true }
        if case .http(_, let code, _) = e {
            return ["PGRST200", "PGRST205", "PGRST204", "42P01", "42703", "42501"].contains(code ?? "")
        }
        return false
    }

    /// Author and tagged-friend names, chosen covers and signed photo links: asked for together, as
    /// none needs another's answer, then filled in (`fillFeed`). One that fails is left out.
    ///
    /// The others' photos of a shared night come from the nights on the page, and from one more request
    /// beside these when a copy on it has none of its own. `asksForEverySide`: also when it has some, or
    /// is the original (a night opened on its own page). A page with no shared night asks for nothing more.
    private func enrichFeed(_ nights: inout [SBNight], asksForEverySide: Bool = false) async {
        guard !nights.isEmpty else { return }
        let asked = nights
        let sides = asked.map {
            SharedNight(id: $0.id, ownerId: $0.userId, sourceId: $0.taggedFromNightId, isPrivate: $0.visibility == "private",
                        stored: ($0.nightPhotos ?? []).map(\.url))
        }
        let originals = asksForEverySide ? sides.map { $0.sourceId ?? $0.id }
                                         : SharedNightPhotos.originalsToLoad(for: sides)
        async let profiles = feedProfiles(asked)
        async let covers = chosenCovers(asked)
        async let links = resolveNightPhotoURLs(sides.flatMap(\.photos))
        async let more = fetchSharedSides(originals: originals)
        let own = await links
        // Signed after the page's own, so one that is on the page too keeps the same link.
        let known = await more + sides
        let friendPhotos = await signedFriendPhotos(for: sides, known: known)
        let added = await signedPhotos(SharedNightPhotos.addedByOwner(for: sides.map(byPath), known: known.map(byPath)))
        Self.fillFeed(&nights, profiles: await profiles, covers: await covers, links: own, friendPhotos: friendPhotos,
                      addedPhotos: added)
    }

    /// A night and its copies, as far as you can read them: the feed's own read of `nights` with their
    /// photos, so row level security decides (Only me, blocks, private accounts). `originals` are the
    /// ids of the nights the copies were made from. Empty when it couldn't be read: the nights then
    /// show their own photos, as before.
    private func fetchSharedSides(originals: [String]) async -> [SharedNight] {
        let ids = originals.filter(SupabaseAPI.isUUID)
        guard isLoggedIn, !ids.isEmpty else { return [] }
        struct Row: Decodable {
            struct Photo: Decodable { let url: String }
            let id: String
            let user_id: String
            let visibility: String?
            let tagged_from_night_id: String?
            let night_photos: [Photo]?
        }
        let list = ids.joined(separator: ",")
        guard let data = try? await call("/rest/v1/nights", params: [
            "or": "(id.in.(\(list)),tagged_from_night_id.in.(\(list)))",
            "select": "id,user_id,visibility,tagged_from_night_id,night_photos(url)",
            "order": "created_at.asc,id.asc",
            "night_photos.order": "created_at.asc",
        ]), let rows = try? decode([Row].self, data) else { return [] }
        return rows.filter { !isBlocked($0.user_id) }.map {
            SharedNight(id: $0.id, ownerId: $0.user_id, sourceId: $0.tagged_from_night_id, isPrivate: $0.visibility == "private",
                        stored: ($0.night_photos ?? []).map(\.url))
        }
    }

    /// The others' photos for your own night's page, signed, or nil when they couldn't be read (the
    /// page keeps what it shows). `originalId` is the night yours was made from, nil when it's yours.
    func fetchFriendPhotos(nightId: String, originalId: String?) async -> [String]? {
        let sides = await fetchSharedSides(originals: [originalId ?? nightId])
        guard let mine = sides.first(where: { $0.id.lowercased() == nightId.lowercased() }) else { return nil }
        return await signedFriendPhotos(for: [mine], known: sides)[nightId.lowercased()] ?? []
    }

    /// `storedFriendPhotos` with their links. One that can't be shown is left out.
    private func signedFriendPhotos(for nights: [SharedNight], known: [SharedNight]) async -> [String: [String]] {
        await signedPhotos(storedFriendPhotos(for: nights, known: known))
    }

    /// By lowercased night id.
    private func signedPhotos(_ stored: [String: [String]]) async -> [String: [String]] {
        guard !stored.isEmpty else { return [:] }
        let links = await resolveNightPhotoURLs(stored.values.flatMap { $0 })
        return stored.mapValues { $0.compactMap { links[$0] } }
    }

    private func byPath(_ night: SharedNight) -> SharedNight {
        func paths(_ stored: [String]) -> [String] {
            stored.compactMap { StorageObjectRef.ownedPath($0, bucket: nightPhotoBucket, base: base) }
        }
        return SharedNight(id: night.id, ownerId: night.ownerId, sourceId: night.sourceId, isPrivate: night.isPrivate,
                           photos: paths(night.photos), guests: paths(night.guests))
    }

    /// `SharedNightPhotos.others`, on each photo's path in our bucket (an older row holds the whole
    /// address), without photos added by someone you've blocked (a path starts with who added it).
    private func storedFriendPhotos(for nights: [SharedNight], known: [SharedNight]) -> [String: [String]] {
        SharedNightPhotos.others(for: nights.map(byPath), known: known.map(byPath)).mapValues { paths in
            paths.filter { !isBlocked($0.split(separator: "/").first.map(String.init)) }
        }
    }

    /// By lowercased id.
    private func feedProfiles(_ nights: [SBNight]) async -> [String: SBProfile] {
        var ids = Set(nights.map { $0.userId })
        for night in nights {
            for tag in night.nightTags ?? [] where tag.tagged == nil {
                if let id = tag.taggedUserId { ids.insert(id) }
            }
        }
        guard let data = try? await call("/rest/v1/public_profiles", params: [
            "id": "in.(\(ids.joined(separator: ",")))",
            "select": "id,username,display_name,avatar_url"
        ]), let rows = try? decode([SBProfile].self, data) else { return [:] }
        return Dictionary(rows.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { _, last in last })
    }

    /// The covers people chose, by lowercased night id, and those photos' stored URLs by photo id. Asked
    /// for on their own so a database without the column still serves the feed. `chosen` is nil when
    /// it couldn't tell.
    struct ChosenCovers {
        var chosen: [String: String]?
        /// The picks for the top, by lowercased night id. The first pick is the cover, so only a night
        /// with one is asked about.
        var picks: [String: [String]] = [:]
        var urlById: [String: String] = [:]
    }

    private func chosenCovers(_ nights: [SBNight]) async -> ChosenCovers {
        // Nights with no photos can't have one.
        let withPhotos = nights.filter { !($0.nightPhotos ?? []).isEmpty }
        guard !withPhotos.isEmpty, let chosen = await fetchCoverPhotoIds(nightIds: withPhotos.map(\.id)) else {
            return ChosenCovers()
        }
        let picks = await fetchTopPhotoIds(nightIds: Array(chosen.keys)) ?? [:]
        let marked = withPhotos.map { night in
            var night = night
            night.coverPhotoId = chosen[night.id.lowercased()]
            night.topPhotoIds = picks[night.id.lowercased()] ?? []
            return night
        }
        return ChosenCovers(chosen: chosen, picks: picks, urlById: await coverPhotoURLs(for: marked))
    }

    /// Covers are matched on the stored URLs, so before the signed links take their place. `friendPhotos`:
    /// the others' photos by lowercased night id, signed. `addedPhotos`: the ones a copy's owner added to
    /// the original, which are theirs but on another night, so with no id: never a chosen cover. Pure, for tests.
    static func fillFeed(_ nights: inout [SBNight], profiles: [String: SBProfile], covers: ChosenCovers,
                         links: [String: String], friendPhotos: [String: [String]] = [:],
                         addedPhotos: [String: [String]] = [:]) {
        for i in nights.indices {
            if let profile = profiles[nights[i].userId.lowercased()] {
                nights[i].users = SBProfileSlim(username: profile.username, avatarUrl: profile.avatarUrl)
            }
            if var tags = nights[i].nightTags {
                for t in tags.indices where tags[t].tagged == nil {
                    if let id = tags[t].taggedUserId, let profile = profiles[id.lowercased()] {
                        tags[t].tagged = SBProfileSlim(username: profile.username, avatarUrl: profile.avatarUrl)
                    }
                }
                nights[i].nightTags = tags
            }
            if let chosen = covers.chosen { nights[i].coverPhotoId = chosen[nights[i].id.lowercased()] }
            nights[i].topPhotoIds = covers.picks[nights[i].id.lowercased()] ?? []
        }
        applyCoverPhotoIds(&nights, urlById: covers.urlById)
        for i in nights.indices {
            // A row that doesn't point into our own bucket (security audit L4) isn't shown. One a friend
            // added is among `friendPhotos`.
            let owner = nights[i].userId
            nights[i].nightPhotos = nights[i].nightPhotos?.filter { StorageObjectRef.isNightPhoto($0.url, of: owner) }.compactMap { row in
                links[row.url].map { SBPhotoRow(url: $0, stopId: row.stopId, id: row.id) }
            }
            if let added = addedPhotos[nights[i].id.lowercased()] {
                nights[i].nightPhotos = (nights[i].nightPhotos ?? []) + added.map { SBPhotoRow(url: $0, stopId: nil) }
            }
            nights[i].friendPhotoURLs = friendPhotos[nights[i].id.lowercased()] ?? []
        }
    }

    // MARK: Engagement core (ranked feed, suggested follows, who was there)

    /// One page of the relevance-ranked feed from `ranked_feed`
    /// (supabase/migrations/20261212200000_engagement_core.sql), as the same `SBNight`s the
    /// chronological feed gives (author names and signed photo URLs filled the same way).
    ///
    /// - Ranked (`isRanked`): nights by people you follow from the last 30 days, at most 300,
    ///   best first; once 20261216165822_ranked_feed_own_nights.sql is applied, your own nights
    ///   are ranked in with them (#270). `scores` holds each night's `feed_score` (keys lowercased). The server
    ///   applies the same RLS as today's feed. A page shorter than `feedPageSize` means the
    ///   ranked nights are used up: to keep scrolling, page on with
    ///   `fetchFeed(followedIds:offset:)` and drop nights already shown (by id).
    /// - Not ranked: until the migration is applied (`Err.isMissingFunction`), this is exactly
    ///   today's chronological page, `fetchFeed(followedIds: fetchFollowedIds(), offset:)`.
    func fetchRankedFeed(offset: Int) async throws -> RankedFeedPage {
        guard isLoggedIn else { return RankedFeedPage(nights: [], scores: [:], isRanked: false) }
        do {
            let data = try await call("/rest/v1/rpc/ranked_feed", method: "POST",
                                      body: ["p_offset": max(offset, 0), "p_limit": SupabaseAPI.feedPageSize])
            var nights = try decode([SBNight].self, data).filter { !isBlocked($0.userId) }
            for i in nights.indices {
                nights[i].nightTags = nights[i].nightTags?.filter { !isBlocked($0.taggedUserId) }
            }
            let rows = (try? JSONDecoder().decode([RankedFeedScore].self, from: data)) ?? []
            var scores: [String: Double] = [:]
            for row in rows where scores[row.id.lowercased()] == nil { scores[row.id.lowercased()] = row.feedScore }
            await enrichFeed(&nights)
            return RankedFeedPage(nights: nights, scores: scores, isRanked: true,
                                  serverCount: rows.isEmpty ? nil : rows.count)
        } catch let error as Err where error.isMissingFunction {
            let followed = try await fetchFollowedIds()
            return RankedFeedPage(nights: try await fetchFeed(followedIds: followed, offset: offset),
                                  scores: [:], isRanked: false)
        }
    }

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

    // MARK: Night photo and share card URLs

    // Both buckets are being made private (security audit H1), so nothing on screen may load a
    // night photo or a share card by its public URL. Rows store the object path (older rows a
    // full public URL; `StorageObjectRef.path` reads both), and every display path turns that
    // into a signed link here first.

    private let nightPhotoBucket = "night-photos"
    private let nightCardBucket = "night-cards"

    /// How long a signed link works.
    static let signedURLLifetime: TimeInterval = 3600
    /// A signed link made earlier is handed out again only while it has at least this long
    /// left. Reusing it keeps the same URL across reloads, so images come from the cache
    /// instead of downloading again.
    static let signedURLMinRemaining: TimeInterval = 35 * 60
    /// Screens that stay open reload their signed links this often (`signedPhotoReload`).
    /// Shorter than `signedURLMinRemaining`, so a link on screen always has at least 15 minutes
    /// left.
    static let signedURLRefreshInterval: TimeInterval = 20 * 60

    private let signedCacheLock = NSLock()
    /// "<uid>|<bucket>|<path>" -> signed link and when it stops working. Keyed by account and
    /// emptied on sign-out, so one account never gets a link signed for another.
    private var signedCache: [String: (url: String, expires: Date)] = [:]
    /// The clock the signed-link cache reads. Only tests change it.
    var signedURLNow: () -> Date = { Date() }

    /// The object path in night-photos, whatever host the stored URL names. Only for deleting the
    /// user's own files through our Storage API, which checks the folder itself. Anything that
    /// loads or writes a photo uses `StorageObjectRef.ownedPath` / `isStorableRef` instead.
    private func nightPhotoPath(_ stored: String) -> String? {
        StorageObjectRef.path(stored, bucket: nightPhotoBucket)
    }

    /// Maps each stored night-photo value (a path, or an older row's full URL) to a signed URL.
    /// When the sign call fails, a link signed earlier that still works is used; anything else
    /// that can't be signed falls back to its public URL. Two kinds get no entry at all, and
    /// callers drop them: a value that isn't in our own night-photos bucket (another host, an odd
    /// path), and a photo Storage answered it won't sign (gone, or not this person's to see).
    func resolveNightPhotoURLs(_ stored: [String]) async -> [String: String] {
        await resolveSignedURLs(stored, bucket: nightPhotoBucket)
    }

    /// Signs the night photo links a screen is showing again, before they run out or after one
    /// didn't load.
    func refreshedPhotoLinks(_ shown: [String]) async -> SignedPhotoLinks {
        SignedPhotoLinks(asked: shown, fresh: await resolveNightPhotoURLs(shown), base: base)
    }

    /// Maps each stored `nights.card_url` value (a path, or an older row's full URL) to a signed
    /// URL, the same way as night photos.
    func resolveNightCardURLs(_ stored: [String]) async -> [String: String] {
        await resolveSignedURLs(stored, bucket: nightCardBucket)
    }

    /// How many sign calls have failed outright (no answer, a server error) since launch.
    var signFailureCount: Int { signedCacheLock.withLock { signFailures } }
    private var signFailures = 0

    /// Sign calls that failed inside one `signingFailed(during:)`.
    private final class SignFailureTally: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.withLock { count += 1 } }
        var any: Bool { lock.withLock { count > 0 } }
    }
    @TaskLocal private static var signFailureTally: SignFailureTally?

    /// Runs `body` and says whether a sign call it made (itself, or in a child task) failed
    /// outright, so the screen tries again soon (`SignedLinkRefresh`). Only its own calls count:
    /// another screen's sign call failing at the same time (one still open, or closing with a
    /// request in flight) doesn't, as the global `signFailureCount` would.
    func signingFailed(during body: () async -> Void) async -> Bool {
        let tally = SignFailureTally()
        await Self.$signFailureTally.withValue(tally) { await body() }
        return tally.any
    }

    /// A night photo or card on screen didn't load from `url`. If it is one of our signed links,
    /// it is dropped from the cache, so the next load signs that photo again instead of handing
    /// the same dead link back. True when `url` is a night photo or card link (signed or public)
    /// that signing again could fix.
    @discardableResult
    func signedImageFailed(_ url: String) -> Bool {
        guard SignedLinkRefresh.isResignable(url, base: base) else { return false }
        signedCacheLock.withLock {
            signedCache = signedCache.filter { $0.value.url != url }
        }
        return true
    }

    /// One sign call for every path not already signed recently (in batches of 100).
    private func resolveSignedURLs(_ stored: [String], bucket: String) async -> [String: String] {
        let owner = (userId ?? "").lowercased()
        func cacheKey(_ path: String) -> String { "\(owner)|\(bucket)|\(path)" }
        func ownedPath(_ s: String) -> String? { StorageObjectRef.ownedPath(s, bucket: bucket, base: base) }
        var seen = Set<String>()
        let paths = stored.compactMap(ownedPath).filter { seen.insert($0).inserted }
        var signed: [String: String] = [:]
        // Paths Storage answered it won't sign.
        var refused = Set<String>()
        // Cached links that still work but have too little time left to hand out again. Used
        // only if the sign call itself fails.
        var stillWorking: [String: String] = [:]
        let now = signedURLNow()
        signedCacheLock.withLock {
            for p in paths {
                guard let hit = signedCache[cacheKey(p)], hit.expires > now else { continue }
                if hit.expires.timeIntervalSince(now) >= Self.signedURLMinRemaining {
                    signed[p] = hit.url
                } else {
                    stillWorking[p] = hit.url
                }
            }
        }
        let missing = paths.filter { signed[$0] == nil }
        for chunk in chunked(missing, size: 100) {
            // Counted from before the request, so the cached expiry is never later than the real one.
            let expires = signedURLNow().addingTimeInterval(Self.signedURLLifetime)
            guard let data = try? await call("/storage/v1/object/sign/\(bucket)", method: "POST",
                                             body: ["expiresIn": Int(Self.signedURLLifetime),
                                                    "paths": chunk] as [String: Any]),
                  let rows = try? decode([SBSignedURL].self, data) else {
                // No answer (offline, a server error). A link signed earlier that still works
                // beats the public URL, which stops loading once the bucket is private. A path
                // Storage does answer without a link (gone, or no longer yours to see) never
                // gets here, so it never gets an old link back.
                for p in chunk { if let old = stillWorking[p] { signed[p] = old } }
                signedCacheLock.withLock { signFailures += 1 }
                Self.signFailureTally?.add()
                continue
            }
            var fresh: [String: String] = [:]
            for (i, row) in rows.enumerated() {
                let key: String? = rows.count == chunk.count ? chunk[i] : row.path
                guard let k = key else { continue }
                if let url = row.signedURL {
                    fresh[k] = StorageObjectRef.absoluteURL(url, base: base)
                } else {
                    refused.insert(k)
                }
            }
            signed.merge(fresh) { _, new in new }
            signedCacheLock.withLock {
                let cutoff = signedURLNow()
                signedCache = signedCache.filter { $0.value.expires > cutoff }
                // A path that came back without a link is dropped too, or its old link would
                // return as `stillWorking` the next time signing fails.
                for p in chunk { signedCache[cacheKey(p)] = fresh[p].map { (url: $0, expires: expires) } }
            }
        }
        // Gone, or no longer this person's to see: off this phone too.
        if !refused.isEmpty { PhotoLoader.forget(refused.compactMap { PhotoCacheKey(bucket: bucket, path: $0) }) }
        var out: [String: String] = [:]
        for s in stored {
            // Refused: no public URL either. It doesn't load from a private bucket, and it would
            // show a photo this person may not see while the bucket is public.
            guard let p = ownedPath(s), !refused.contains(p) else { continue }
            // Not signed this time: a link already in hand (a card left open keeps its signed
            // link when signing fails) stays as it is; it is on our own host, or `ownedPath`
            // would have refused it. A bare path gets its public URL.
            out[s] = signed[p] ?? (s.contains("://") ? s : "\(base)/storage/v1/object/public/\(bucket)/\(p)")
        }
        return out
    }

    /// Forgets every signed link (sign-out, and tests).
    func clearSignedURLCache() {
        signedCacheLock.withLock { signedCache = [:] }
    }

    // MARK: Map

    /// Nights for the places map, each with its stops and their coordinates.
    /// `friends == false` is nights whose `user_id` is the signed-in user; `true` is nights
    /// of the people they follow (`follows.follower_id = me`). Scoped by owner, newest 300
    /// nights, never the whole `stops` table.
    /// Throws an HTTP error whose `isMissingColumn` is true while the stop_coordinates migration is unapplied.
    /// `named` fills in each friend's username, from `public_profiles`.
    func fetchMapNights(friends: Bool, named: Bool = true) async throws -> [SBNight] {
        guard let uid = userId else { return [] }
        let most = 300
        let owners: [String]
        if friends {
            let ids = try await fetchFollowedIds()
            guard !ids.isEmpty else { return [] }
            owners = chunked(ids, size: SupabaseAPI.maxAuthorsPerRequest).map { "in.(\($0.joined(separator: ",")))" }
        } else {
            owners = ["eq.\(uid)"]
        }
        var nights: [SBNight] = []
        for owner in owners {
            let data = try await call("/rest/v1/nights", params: [
                "user_id": owner,
                // No `users(username)` here: `clip_takes` links nights to users a second way, so the
                // server can't tell which one is meant (PGRST201) and refuses the whole read.
                "select": "id,user_id,title,person,date,score,created_at,"
                    + "stops(name,category,subtype,area,highlight,sort_order,time_minutes,latitude,longitude)",
                "order": "created_at.desc",
                "limit": "\(most)"
            ])
            nights += try decode([SBNight].self, data)
        }
        if owners.count > 1 {
            nights = Array(nights.sorted { $0.createdAt > $1.createdAt }.prefix(most))
        }
        guard friends, named, !nights.isEmpty else { return nights }
        let names = await publicProfiles(ids: nights.map(\.userId))
        for i in nights.indices {
            guard let p = names[nights[i].userId.lowercased()] else { continue }
            nights[i].users = SBProfileSlim(username: p.username, avatarUrl: p.avatarUrl)
        }
        return nights
    }

    // MARK: One night (lore://night/<id>)

    /// One night by id, for the screen a night link opens (docs/night-link.md). Its owner, their
    /// followers and the people tagged get the whole night: the same read as a feed card's, so row
    /// level security decides (followers, tags, private nights and accounts, blocks either way).
    /// Anyone else signed in gets the public version from `public_night`. Nil for a private,
    /// blocked or deleted night, and for every night that isn't theirs to see while the server
    /// has no `public_night` function: it doesn't say why, and neither does the app.
    func fetchLinkedNight(id: String) async throws -> LinkedNight? {
        guard isLoggedIn, SupabaseAPI.isUUID(id) else { return nil }
        let data = try await call("/rest/v1/nights", params: [
            "id": "eq.\(id)",
            "select": "*,stops(*),night_tags(tagged_user_id)"
        ])
        guard let night = try decode([SBNight].self, data).first else {
            return try await fetchPublicNight(id: id)
        }
        guard !isBlocked(night.userId) else { return nil }
        let tagged = (night.nightTags ?? []).compactMap(\.taggedUserId).filter { !isBlocked($0) }
        let profiles = await publicProfiles(ids: [night.userId] + tagged)
        // Only the owner shares, and the link names only people with public accounts, so only
        // the owner needs to know who is private.
        var publicIds: Set<String> = []
        if night.userId.lowercased() == userId?.lowercased() {
            publicIds = await publicAccountIds([night.userId] + tagged)
        }
        return LinkedNight(night: night, taggedIds: tagged, profiles: profiles, publicIds: publicIds)
    }

    /// The public version of a night, for someone signed in who isn't tagged on it and doesn't
    /// follow its owner: what the public page shows, and nothing more (no ratings, takes or
    /// photos). Nil when the server returns nothing, or has no `public_night` function yet.
    private func fetchPublicNight(id: String) async throws -> LinkedNight? {
        let data: Data
        do {
            data = try await call("/rest/v1/rpc/public_night", method: "POST", body: ["p_night": id])
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
        // One object, or null. A set of rows ([] or [{…}]) is read too.
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != "null" else { return nil }
        let found: SBPublicNight?
        if text.hasPrefix("[") {
            found = try decode([SBPublicNight].self, data).first
        } else {
            found = try decode(SBPublicNight.self, data)
        }
        guard let night = found, !isBlocked(night.userId),
              night.id.lowercased() == id.lowercased() else { return nil }
        return LinkedNight(publicNight: night, blockedIds: blockedIds)
    }

    /// Which of these accounts (lowercased ids) are public, from `friend_profile`. An account
    /// it can't vouch for (no answer, no such function, blocked, no `is_private`) is left out,
    /// so it is treated as private.
    private func publicAccountIds(_ ids: [String]) async -> Set<String> {
        struct Row: Decodable { let is_private: Bool? }
        var out: Set<String> = []
        for id in Set(ids.map { $0.lowercased() }) {
            guard let data = try? await call("/rest/v1/rpc/friend_profile", method: "POST",
                                             body: ["p_user_id": id]),
                  let row = (try? JSONDecoder().decode([Row].self, from: data))?.first,
                  row.is_private == false else { continue }
            out.insert(id)
        }
        return out
    }

    // MARK: Stats

    /// Every night the signed-in user has logged, newest first, with its stops.
    /// Feeds profile stats and the year in review; no photos, no author join.
    func fetchMyNights() async throws -> [SBNight] {
        guard let uid = userId else { return [] }
        return try await callForAllRows(SBNight.self, "/rest/v1/nights",
                                        params: ["user_id": "eq.\(uid)", "select": "*,stops(*)"],
                                        order: "date.desc,id.desc")
    }

    /// A few of your own nights (`fetchMyNights`) with what a feed card shows too: your name, the
    /// photos, signed, and the cover. A part that can't be read is left out.
    func withCardDetails(_ nights: [SBNight]) async -> [SBNight] {
        guard !nights.isEmpty else { return [] }
        var out = nights
        if let rows = try? await fetchNightPhotoRows(nightIds: out.map(\.id), withStops: true) {
            for i in out.indices {
                let id = out[i].id.lowercased()
                out[i].nightPhotos = rows.filter { $0.nightId.lowercased() == id }
                    .map { SBPhotoRow(url: $0.url, stopId: $0.stopId, id: $0.id) }
            }
        }
        await enrichFeed(&out)
        return out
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

    /// The photos the night's owner added (not friends' contributions), oldest first, signed.
    func fetchOwnerNightPhotos(nightId: String, ownerId: String) async throws -> [String] {
        guard SupabaseAPI.isUUID(nightId), SupabaseAPI.isUUID(ownerId) else { return [] }
        let data = try await call("/rest/v1/night_photos", params: [
            "night_id": "eq.\(nightId)", "user_id": "eq.\(ownerId)",
            "select": "url", "order": "created_at.asc"
        ])
        struct UrlRow: Codable { let url: String }
        let stored = try decode([UrlRow].self, data).map(\.url)
        guard !stored.isEmpty else { return [] }
        let resolved = await resolveNightPhotoURLs(stored)
        return stored.compactMap { resolved[$0] }
    }

    /// Sets only who a night was with ("Who was there?"), leaving title and date as they are.
    func updateNightPerson(id: String, person: String) async throws {
        _ = try await call("/rest/v1/nights", method: "PATCH",
                           params: ["id": "eq.\(id)"],
                           body: ["person": singleLineText(person)],
                           prefer: "return=minimal")
    }

    func fetchEditedNight(nightId: String) async throws -> NightEditSnapshot? {
        guard isServerUUID(nightId) else { return nil }
        func read(_ columns: String) async throws -> Data {
            try await call("/rest/v1/nights", params: [
                "id": "eq.\(nightId)",
                "select": "title,person,date,stops(id,name,category,subtype,area,highlight,sort_order,\(columns))"
            ])
        }
        let data: Data
        do {
            data = try await read(stopEndsLive == true ? "time_minutes," + Self.stopEnd : "time_minutes")
        } catch let error where Self.isMissingStopEnd(error) {
            stopEndsLive = false
            data = try await read("time_minutes")
        }
        return try decode([EditedNightRow].self, data).first?.snapshot
    }

    func updateNight(id: String, title: String, person: String, date: String) async throws {
        _ = try await call("/rest/v1/nights", method: "PATCH",
                           params: ["id": "eq.\(id)"],
                           body: ["title": singleLineText(title), "person": singleLineText(person), "date": date],
                           prefer: "return=minimal")
    }

    /// Writes the stops from an Edit Night save.
    /// Stops that don't have a row yet are inserted with the same columns as `syncNight`,
    /// bucket and category_rank included. They are never saved without their rank: a failed
    /// insert throws `EditedStopsFailedError`.
    /// Stops that already have a row keep that id (so photos stay attached) and get their
    /// time, highlight, name, and order patched. Stops the edit removed are deleted only
    /// after the inserts land, so a failed insert never leaves the night with fewer stops.
    func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {
        try await writeEditedStops(nightId: nightId, ordered: ordered, removed: nil)
    }

    func saveEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>) async throws {
        try await writeEditedStops(nightId: nightId, ordered: ordered, removed: removed)
    }

    private func writeEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>?) async throws {
        guard isServerUUID(nightId) else { return }
        guard userId != nil else {
            throw Err.api("Not signed in, so these stops were not saved to the server.")
        }
        let refs = try await fetchStopRefs(nightIds: [nightId])
        let plan = planEditedStopSync(ordered: ordered, serverStopIds: refs.map { $0.id }, removed: removed)

        if !plan.insert.isEmpty {
            // New stops always go with the rank they have. If the insert fails (rank columns included),
            // it surfaces as EditedStopsFailedError; it is never retried without rank.
            let rows = editedStopInsertRows(plan.insert, nightId: nightId)
            let groups = Dictionary(grouping: rows) { $0.keys.sorted().joined(separator: ",") }
            for key in groups.keys.sorted() {
                let rows = groups[key] ?? []
                do {
                    do {
                        _ = try await call("/rest/v1/stops", method: "POST", body: rows,
                                           prefer: "return=minimal")
                    } catch let err where retriesSyncStopsWithoutCoordinates(err, rows: rows) {
                        // Before the stop_coordinates migration runs: once more without
                        // latitude/longitude only. The rank columns stay in the rows.
                        _ = try await call("/rest/v1/stops", method: "POST",
                                           body: stopRowsWithoutCoordinates(rows),
                                           prefer: "return=minimal")
                    }
                } catch {
                    throw EditedStopsFailedError(reason: plainMessage(error, fallback: "Try again."),
                                                 kind: sendFailureKind(error))
                }
            }
            for write in plan.insert {
                do {
                    try await saveStopEnd(write.stop.leftMinutes, stopId: write.stop.id, nightId: nightId)
                } catch {
                    throw EditedStopsFailedError(reason: plainMessage(error, fallback: "Try again."),
                                                 kind: sendFailureKind(error))
                }
            }
            let logged = plan.insert.map { (name: $0.stop.name, placeId: nil as String?) }
            do { try await markWantToTryDone(matching: logged) } catch { /* best effort */ }
        }

        try await patchStops(plan.update, saved: refs, nightId: nightId)

        if !plan.deleteIds.isEmpty {
            // BB-36: read the removed stops' photos while their rows still name the stop. Once
            // the stop is deleted, stop_id is cleared (ON DELETE SET NULL) or the row is gone
            // (ON DELETE CASCADE, 20261212170000_night_photos_stop_delete.sql).
            let removedPhotos = await photoURLs(ofStops: plan.deleteIds, nightId: nightId)
            do {
                _ = try await call("/rest/v1/stops", method: "DELETE", params: [
                    "night_id": "eq.\(nightId)",
                    "id": "in.(\(plan.deleteIds.joined(separator: ",")))"
                ])
            } catch {
                throw EditedStopsFailedError(reason: plainMessage(error, fallback: "Try again."),
                                                 kind: sendFailureKind(error))
            }
            await deleteFiles(ofRemovedStops: plan.deleteIds, urls: removedPhotos, nightId: nightId)
        }
    }

    /// The details (time, highlight, name, place in the night) of stops that have a row already, after
    /// the place of any that moved. `saved` is what the server had.
    private func patchStops(_ writes: [StopWrite], saved: [SBStopRef], nightId: String) async throws {
        let before = Dictionary(saved.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        for write in writes {
            do {
                if let old = before[write.stop.id.lowercased()], stopPlaceChanged(write.stop, from: old) {
                    try await setStopPlace(write.stop, from: old)
                }
                var body = stopDetailPatch(write.stop, sortOrder: write.sortOrder)
                // Also when there's none, so one taken off goes: once the server is known to keep it.
                if stopEndsLive == true || (stopEndsLive == nil && write.stop.leftMinutes != nil) {
                    body[Self.stopEnd] = write.stop.leftMinutes.map { $0 as Any } ?? NSNull()
                }
                do {
                    try await patchStop(write.stop.id, nightId: nightId, body)
                } catch let error where body[Self.stopEnd] != nil && Self.isMissingStopEnd(error) {
                    stopEndsLive = false
                    body[Self.stopEnd] = nil
                    try await patchStop(write.stop.id, nightId: nightId, body)
                }
            } catch {
                throw EditedStopsFailedError(reason: plainMessage(error, fallback: "Try again."),
                                             kind: sendFailureKind(error))
            }
        }
    }

    private func patchStop(_ id: String, nightId: String, _ body: [String: Any]) async throws {
        _ = try await call("/rest/v1/stops", method: "PATCH",
                           params: ["id": "eq.\(id)", "night_id": "eq.\(nightId)"],
                           body: body, prefer: "return=minimal")
    }

    // MARK: When the night's last stop ended

    static let stopEnd = "left_minutes"

    /// Whether the server has `stops.left_minutes` (20261229125000_stop_left_minutes.sql). Nil until it
    /// has answered. False: nights save and load without it, and nothing offers it. A fresh launch asks
    /// again. Internal so tests can put it back.
    var stopEndsLive: Bool? = nil

    static func isMissingStopEnd(_ error: Error) -> Bool {
        (error as? Err)?.isMissingColumn == true && error.localizedDescription.contains(stopEnd)
    }

    /// The end of a stop whose row has just been saved: `add_stop_with_rank` has no input for it. Throws
    /// only what a later try can fix. A server that refuses it doesn't make the stop look unsaved.
    private func saveStopEnd(_ left: Int?, stopId: String, nightId: String) async throws {
        guard let left, stopEndsLive != false, isServerUUID(stopId) else { return }
        do {
            try await patchStop(stopId, nightId: nightId, [Self.stopEnd: left])
        } catch let error where Self.isMissingStopEnd(error) {
            stopEndsLive = false
        } catch {
            guard sendFailureKind(error) != .passing else { throw error }
            ErrorReporter.shared.report(error, source: "stop.left")
        }
    }

    /// A stop the server has that isn't in `ordered` was added elsewhere, and stays.
    func refreshSavedStops(nightId: String, ordered: [SyncStop]) async throws {
        guard isServerUUID(nightId), !ordered.isEmpty else { return }
        let refs = try await fetchStopRefs(nightIds: [nightId])
        try await patchStops(planEditedStopSync(ordered: ordered, serverStopIds: refs.map { $0.id }).update,
                             saved: refs, nightId: nightId)
    }

    // MARK: Changing a saved stop's place

    /// Whether the server has `set_stop_place` (supabase/migrations/20261227230000_change_stop_place.sql).
    /// Nil until it has answered. Internal so tests can put it back.
    var stopPlaceIsLive: Bool? = nil

    /// Asks with no stop, which changes nothing. False when it isn't there, or couldn't be asked: Edit
    /// night then has no "Change place".
    func canChangeStopPlace() async -> Bool {
        if stopPlaceIsLive == true { return true }
        guard isLoggedIn else { return false }
        do {
            _ = try await call("/rest/v1/rpc/set_stop_place", method: "POST", body: Self.stopPlaceBody(id: nil, nil))
            stopPlaceIsLive = true
        } catch let error as Err where error.isMissingFunction {
            stopPlaceIsLive = false
        } catch {}
        return stopPlaceIsLive == true
    }

    /// Every argument is always there: PostgREST finds the function by their names.
    static func stopPlaceBody(id: String?, _ stop: SyncStop?) -> [String: Any] {
        let spot = PrivatePlace.coordinates(subtype: stop?.subtype, latitude: stop?.latitude, longitude: stop?.longitude)
        let values: [String: Any?] = [
            "p_stop_id": id, "p_name": stop?.name, "p_category": stop?.category.rawValue, "p_subtype": stop?.subtype,
            "p_area": stop?.area, "p_latitude": spot.latitude, "p_longitude": spot.longitude,
        ]
        return values.mapValues { $0 ?? NSNull() }
    }

    /// Before the function is there, the stop's details are patched as they always were. Except a
    /// stop that became someone's place: its row would stay public, on the map, under that name.
    private func setStopPlace(_ stop: SyncStop, from saved: SBStopRef) async throws {
        let becamePrivate = PrivatePlace.isPrivate(subtype: stop.subtype) && !PrivatePlace.isPrivate(subtype: saved.subtype)
        if stopPlaceIsLive == false, !becamePrivate { return }
        do {
            _ = try await call("/rest/v1/rpc/set_stop_place", method: "POST",
                               body: Self.stopPlaceBody(id: stop.id, stop))
            stopPlaceIsLive = true
        } catch let error as Err where error.isMissingFunction {
            stopPlaceIsLive = false
            if becamePrivate { throw error }
        }
    }

    // MARK: Removed stops' photos (BB-36)

    /// The `night_photos` urls tied to these stops of this night. Best effort: an error (no
    /// connection, or 42703 before the stop_id column exists) is logged and gives no urls, so the
    /// save goes on and no file is touched.
    private func photoURLs(ofStops stopIds: [String], nightId: String) async -> [String] {
        var urls: [String] = []
        for chunk in chunked(stopIds) {
            do {
                let data = try await call("/rest/v1/night_photos", params: [
                    "night_id": "eq.\(nightId)",
                    "stop_id": "in.(\(chunk.joined(separator: ",")))",
                    "select": "url"
                ])
                urls += try decode([SBPhotoRow].self, data).map { $0.url }
            } catch {
                ErrorReporter.shared.report(error, source: "editNight.removedStopPhotos.read")
                return []
            }
        }
        return urls
    }

    /// The Storage objects a save may delete for stops it removed: only
    /// `<uid>/<nightId>/<stopId>/<file>` for one of `stopIds`, in the signed-in user's own folder.
    /// That is where `uploadStopPhoto` puts stop photos, and the first folder is the one the
    /// night-photos Storage delete policies check against `auth.uid()`. Night-level photos
    /// (`<uid>/<nightId>/<file>`), other people's folders and urls outside the bucket are never
    /// returned.
    func removedStopPhotoPaths(urls: [String], uid: String, nightId: String, stopIds: [String]) -> [String] {
        let owner = uid.lowercased()
        let night = nightId.lowercased()
        let stops = Set(stopIds.map { $0.lowercased() })
        var seen = Set<String>()
        var out: [String] = []
        for url in urls {
            guard let path = nightPhotoPath(url) else { continue }
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4,
                  parts[0] == owner,
                  parts[1].lowercased() == night,
                  stops.contains(parts[2].lowercased()),
                  !parts[3].isEmpty, parts[3] != ".", parts[3] != "..",
                  seen.insert(path).inserted else { continue }
            out.append(path)
        }
        return out
    }

    /// After the stops are deleted: removes their photo files from Storage, but only files whose
    /// `night_photos` row is gone too. Before the cascade migration the rows stay (their stop_id
    /// is set to null and the app has no delete on that table); deleting their files then would
    /// leave broken photos on the night, so those are kept and the case is logged. Never throws:
    /// the stops are already saved, and a failure here is logged and doesn't fail the save.
    private func deleteFiles(ofRemovedStops stopIds: [String], urls: [String], nightId: String) async {
        guard !urls.isEmpty, let uid = userId else { return }
        let left: Set<String>
        do {
            let data = try await call("/rest/v1/night_photos", params: [
                "night_id": "eq.\(nightId)",
                "select": "url"
            ])
            left = Set(try decode([SBPhotoRow].self, data).map { $0.url })
        } catch {
            ErrorReporter.shared.report(error, source: "editNight.removedStopPhotos.check")
            return
        }
        let gone = urls.filter { !left.contains($0) }
        if gone.count < urls.count {
            ErrorReporter.shared.report(
                message: "Removed stops' photo rows are still on the night (night_photos stop_id cascade not applied); their files were kept.",
                source: "editNight.removedStopPhotos.rowsKept")
        }
        PhotoLoader.delete(nightPhotos: gone)
        let paths = removedStopPhotoPaths(urls: gone, uid: uid, nightId: nightId, stopIds: stopIds)
        for names in chunked(paths, size: 100) {
            do {
                // "prefixes" are whole object names here, as in deleteAccount.
                _ = try await call("/storage/v1/object/\(nightPhotoBucket)", method: "DELETE",
                                   body: ["prefixes": names])
            } catch {
                ErrorReporter.shared.report(error, source: "editNight.removedStopPhotos.files")
            }
        }
    }

    // MARK: Deleting one photo

    static let photoNotDeleted = "Couldn't delete this photo. Try again."

    /// Deletes one photo of your own night: its `night_photos` row, then its file, as a removed
    /// stop's photos go. Row level security (`night_photos_delete_own_night`) lets only the person
    /// who added it to their own night do this, and the server clears the night's cover if this was
    /// it. A photo that's already gone counts as deleted. Throws when the row is still there; a file
    /// that couldn't be removed is only logged, as nothing shows it any more.
    func deleteNightPhoto(nightId: String, photoId: String) async throws {
        guard let uid = userId, isServerUUID(nightId), isServerUUID(photoId) else {
            throw Err.api(Self.photoNotDeleted)
        }
        let row = ["id": "eq.\(photoId.lowercased())", "night_id": "eq.\(nightId.lowercased())", "select": "url"]
        let found = try decode([SBPhotoRow].self, try await call("/rest/v1/night_photos", params: row))
        guard let url = found.first?.url else { return }
        let deleted = try await call("/rest/v1/night_photos", method: "DELETE", params: row,
                                     prefer: "return=representation")
        guard !(try decode([SBPhotoRow].self, deleted)).isEmpty else { throw Err.api(Self.photoNotDeleted) }
        await deleteNightPhotoFile(url, uid: uid, nightId: nightId)
    }

    /// The file of a photo whose row is gone, from here and from Storage. Only ever one of yours.
    private func deleteNightPhotoFile(_ url: String, uid: String, nightId: String) async {
        PhotoLoader.delete(nightPhotos: [url])
        guard let path = Self.ownNightPhotoPath(url, uid: uid, nightId: nightId) else { return }
        dropSignedLink(path)
        do {
            // Only once no row shows the file.
            guard !(try await photoRowExists(url)) else { return }
            _ = try await call("/storage/v1/object/\(nightPhotoBucket)", method: "DELETE",
                               body: ["prefixes": [path]])
        } catch {
            ErrorReporter.shared.report(error, source: "nightPhoto.delete.file")
        }
    }

    /// A link signed earlier would go on showing it.
    private func dropSignedLink(_ path: String) {
        signedCacheLock.withLock {
            signedCache = signedCache.filter { !$0.key.hasSuffix("|\(nightPhotoBucket)|\(path)") }
        }
    }

    /// Takes a photo a friend added off your own night (`remove_shared_night_contribution`: the night's
    /// owner may). One that's already gone counts. The file stays in their folder: only they can delete it.
    func removeFriendsPhoto(_ url: String, fromMyNight nightId: String) async throws {
        guard let me = userId, let path = Self.friendsPhotoPath(url, me: me, nightId: nightId) else {
            throw Err.api(Self.photoNotDeleted)
        }
        try await removeContributedPhotos([
            "url": Self.photoRowURLFilter(path, base: base), "night_id": "eq.\(nightId.lowercased())", "select": "id"])
        PhotoLoader.delete(nightPhotos: [path])
        dropSignedLink(path)
    }

    /// The path of a photo someone else added to this very night. Nil for yours, and for one from their
    /// own copy of the night, which isn't on this one.
    static func friendsPhotoPath(_ url: String, me: String, nightId: String) -> String? {
        guard let adder = StorageObjectRef.nightPhotoAdder(url), adder != me.lowercased() else { return nil }
        return ownNightPhotoPath(url, uid: adder, nightId: nightId)
    }

    private func removeContributedPhotos(_ filter: [String: String]) async throws {
        struct Row: Decodable { let id: String }
        for row in try decode([Row].self, try await call("/rest/v1/night_photos", params: filter)) {
            let removed = try await call("/rest/v1/rpc/remove_shared_night_contribution", method: "POST",
                                         body: ["p_kind": "photo", "p_id": row.id])
            guard try decode(Bool.self, removed) else { throw Err.api(Self.photoNotDeleted) }
        }
    }

    // MARK: Your photos on a friend's night

    /// Adds a photo to a friend's night you're tagged on, in your name (`add_shared_night_photo`), and
    /// returns its link. `photoId` names the file, so trying again never adds it twice.
    func addPhotoToFriendsNight(_ jpeg: Data, nightId: String, photoId: String, isRetry: Bool) async throws -> String {
        guard isServerUUID(nightId), let path = friendsNightPhotoPath(nightId: nightId, photoId: photoId) else {
            throw Err.api("Not signed in.")
        }
        let me = userId
        // Its row may have gone in last time even though the reply never arrived.
        let isIn = isRetry ? try await photoRowExists(path) : false
        if !isIn {
            // Never with another account's session.
            guard isStillSignedIn(as: me) else { throw CancellationError() }
            _ = try await putStopPhotoObject(jpeg, path: path)
            guard isStillSignedIn(as: me) else { throw CancellationError() }
            // The server takes only the file's full address in Lore's own Storage.
            let url = StorageObjectRef.publicURL(path, bucket: nightPhotoBucket, base: base)
            _ = try await call("/rest/v1/rpc/add_shared_night_photo", method: "POST",
                               body: ["p_night_id": nightId.lowercased(), "p_url": url])
        }
        return await resolveNightPhotoURLs([path])[path] ?? StorageObjectRef.publicURL(path, bucket: nightPhotoBucket, base: base)
    }

    /// Whether photos of yours are on a friend's night, or on your copy of it, and when it was posted.
    func fetchMyPhotosOn(nightId: String, copyId: String?) async throws -> (hasMine: Bool, postedAt: Date?) {
        struct Row: Decodable {
            struct Photo: Decodable { let user_id: String? }
            let id: String
            let created_at: String?
            let night_photos: [Photo]?
        }
        guard let me = userId?.lowercased(), isServerUUID(nightId) else { return (false, nil) }
        let ids = [nightId, copyId].compactMap { $0?.lowercased() }.filter(isServerUUID)
        let rows = try decode([Row].self, try await call("/rest/v1/nights", params: [
            "id": "in.(\(ids.joined(separator: ",")))", "select": "id,created_at,night_photos(user_id)"]))
        return (rows.contains { ($0.night_photos ?? []).contains { $0.user_id?.lowercased() == me } },
                rows.first { $0.id.lowercased() == ids[0] }?.created_at.flatMap(ActivityEvent.parseTimestamp))
    }

    /// Lowercased: the server compares these letter for letter.
    func friendsNightPhotoPath(nightId: String, photoId: String) -> String? {
        userId.map { "\($0)/\(nightId)/\(photoId).jpg".lowercased() }
    }

    /// Takes a photo you added off a friend's night (`remove_shared_night_contribution`), then its file.
    /// One that's already gone counts as removed. Never anyone else's: only one in your own folder.
    func removePhotoFromFriendsNight(_ url: String, nightId: String) async throws {
        guard let uid = userId, let path = Self.ownNightPhotoPath(url, uid: uid, nightId: nightId) else {
            throw Err.api(Self.photoNotDeleted)
        }
        try await removeContributedPhotos([
            "url": Self.photoRowURLFilter(path, base: base), "user_id": "eq.\(uid)", "select": "id"])
        await deleteNightPhotoFile(path, uid: uid, nightId: nightId)
    }

    /// Why a photo couldn't go on a friend's night.
    static func addPhotoProblem(_ error: Error) -> NightAddPhotos.Problem {
        if error is URLError { return .offline }
        guard case .http(_, let code, _)? = error as? Err else { return .failed }
        switch code {
        case "42501": return .refused
        case "54000": return .full
        default: return .failed
        }
    }

    /// The Storage object of a photo in this user's own folder for this night
    /// (`<uid>/<nightId>/<file>`, or with the stop's folder before the file). Nil for any other.
    static func ownNightPhotoPath(_ stored: String, uid: String, nightId: String) -> String? {
        guard let path = StorageObjectRef.path(stored, bucket: "night-photos") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 || parts.count == 4, parts[0] == uid.lowercased(),
              parts[1].lowercased() == nightId.lowercased(),
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return path
    }

    /// Saves one stop together with its rank in a single database call,
    /// `add_stop_with_rank` (supabase/migrations/20261209191500_add_stop_with_rank.sql):
    /// both land, or neither does. The night must already be on the server and be the
    /// signed-in user's. Moving the user's other stops in that category is not part of it;
    /// send those with `syncRankPositions` afterwards, as for any rank.
    /// Throws `Err.isMissingFunction` until that migration is applied.
    @discardableResult
    func addStopWithRank(_ params: AddStopWithRankParams) async throws -> AddedStopWithRank {
        guard userId != nil else {
            throw Err.api("Not signed in, so this stop was not saved to the server.")
        }
        let data = try await call("/rest/v1/rpc/add_stop_with_rank", method: "POST", body: params.rpcBody)
        guard let saved = addedStopWithRank(fromRPCBody: data) else {
            throw Err.api("The server didn't confirm this stop was saved.")
        }
        return saved
    }

    /// Edit Night's save for a stop that was just ranked: `addStopWithRank`. Until that
    /// function is on the server (its migration not applied yet), one plain insert of the stop
    /// row with its bucket and category_rank in it instead. That is also a single write, and it
    /// is never retried without the rank columns, so neither path saves the stop unranked.
    ///
    /// Someone's place always goes as that plain row: the function has no `place_kind` input, so a
    /// stop it saves is a public venue whatever its subtype says.
    func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {
        do {
            try await insertRankedNewStop(params)
        } catch let error where isStopAlreadySaved(error) {
            // An earlier try saved it. That one may not have got as far as its end.
            if let id = params.stopId { try await saveStopEnd(params.leftMinutes, stopId: id, nightId: params.nightId) }
            throw error
        }
        if let id = params.stopId { try await saveStopEnd(params.leftMinutes, stopId: id, nightId: params.nightId) }
    }

    private func insertRankedNewStop(_ params: AddStopWithRankParams) async throws {
        if PrivatePlace.isPrivate(subtype: params.subtype), let row = rankedStopRow(params) {
            _ = try await call("/rest/v1/stops", method: "POST", body: row, prefer: "return=minimal")
            return
        }
        do {
            try await addStopWithRank(params)
        } catch let err as Err where err.isMissingFunction {
            guard let row = rankedStopRow(params) else { throw err }
            _ = try await call("/rest/v1/stops", method: "POST", body: row, prefer: "return=minimal")
        }
    }

    // MARK: Push notifications

    /// Stores this device's APNs token for the signed-in user. Goes through a
    /// database function so a token last used by another account on this
    /// device moves to this one. Throws until the device_tokens migration is applied.
    func registerDeviceToken(_ token: String, environment: String) async throws {
        _ = try await call("/rest/v1/rpc/register_device_token", method: "POST",
                           body: ["p_token": token, "p_environment": environment])
    }

    /// Removes this device's token when a session ends without log out's held session (account
    /// deletion, which clears the session after this, and a log out cut short, finished at the
    /// next sign-in). It goes through `call` with the stored session: an expired access token is refreshed and the delete retried once, as for any
    /// other request. `bearer` is only for when the stored session is already gone (a sign-in
    /// after a password reset that failed); that token is sent as it is, with no refresh. Log out
    /// uses `deleteDeviceToken(_:endingSession:)` instead (BB-38). True when the server took it.
    @discardableResult
    func deleteDeviceToken(_ token: String, bearer: String? = nil) async -> Bool {
        // Best effort: the person is logging out either way. `send` reports a failure to
        // ErrorReporter, since a token left behind means this phone may still get pushes for
        // the old account.
        (try? await call("/rest/v1/device_tokens", method: "DELETE", params: ["token": "eq.\(token)"],
                         prefer: "return=minimal", bearer: bearer)) != nil
    }

    /// Deletes a push-token row by the token alone, with no session: for a log out that was cut short
    /// and left the row behind, found at the next launch with nobody signed in (#298-10). The server
    /// function (`release_device_token`) only deletes, and only for someone who holds the token.
    /// `.released` when the server took it. Before the migration is applied the server answers
    /// PGRST202 (`.refused`) and the record stays.
    ///
    /// `.unknown` when no reply settles it (no answer, timed out, cancelled while out, a 5xx): the
    /// server may still run it later, and it deletes by token alone, so the caller must make sure
    /// a register sent meanwhile is sent again once it can no longer land (#298 B1). It waits
    /// `tokenReleaseTimeout` at most, not URLSession's 60 s, so that window stays short.
    @discardableResult
    func releaseDeviceToken(_ token: String) async -> TokenReleaseOutcome {
        guard !Task.isCancelled else { return .notSent }
        do {
            _ = try await call("/rest/v1/rpc/release_device_token", method: "POST",
                               body: ["p_token": token], authd: false, timeout: Self.tokenReleaseTimeout)
            return .released
        } catch Err.http(let status, _, _) {
            return TokenReleaseOutcome(replyStatus: status)
        } catch Err.missingTable(_) {
            // Only thrown for an error reply naming a missing table: the server ran nothing.
            return .refused
        } catch {
            // No reply: offline, timed out, or cancelled while it was out.
            return .unknown
        }
    }

    /// How long the launch release waits for its reply. Short, because until it is settled a
    /// sign-in's register has to be sent again later (#298 B1).
    static let tokenReleaseTimeout: TimeInterval = 10

    /// Log out's delete, sent with the session log out already took off this phone. If its access
    /// token has lapsed, the held refresh token is swapped once and the delete retried with the new
    /// access token (BB-38); a refused session has no refresh token, so its access token is sent
    /// once and that's all. Nothing is stored: the phone stays signed out whatever happens here,
    /// and a cancelled delete (log out stopped waiting) isn't retried. True when the server took it.
    @discardableResult
    func deleteDeviceToken(_ token: String, endingSession session: EndingSession) async -> Bool {
        func delete(_ bearer: String) async throws {
            _ = try await call("/rest/v1/device_tokens", method: "DELETE", params: ["token": "eq.\(token)"],
                               prefer: "return=minimal", bearer: bearer)
        }
        do {
            try await delete(session.accessToken)
            return true
        } catch {
            guard Self.isExpiredSessionError(error), !Task.isCancelled,
                  let fresh = await renewEndingSession(session), !Task.isCancelled else { return false }
            return (try? await delete(fresh)) != nil
        }
    }

    /// True for an error reply that says the access token expired or wasn't accepted.
    static func isExpiredSessionError(_ error: Error) -> Bool {
        guard case let Err.http(status, code, message) = error else { return false }
        return status == 401 || code == "PGRST301" || code == "PGRST303"
            || message.lowercased().contains("jwt expired")
    }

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

    // MARK: Profile

    func fetchMyProfile() async throws -> SBProfile? {
        guard let uid = userId else { return nil }
        let data = try await call("/rest/v1/users", params: [
            "id": "eq.\(uid)",
            "select": "id,username,phone,display_name,bio,avatar_url,taste_tags"
        ])
        let mine = try decode([SBProfile].self, data).first
        // Changed on another phone, or since the App Clip handed this one its session.
        if let mine { keepUsername(mine.username, of: uid) }
        return mine
    }

    /// `avatarUrl` nil leaves the photo as it is; `removesAvatar` takes it off.
    func updateProfile(displayName: String?, bio: String?, tasteTags: [String],
                       avatarUrl: String?, removesAvatar: Bool = false) async throws {
        guard let uid = userId else { return }
        guard PostFilter.allows(displayName, bio) else { throw Err.api(PostFilter.refusal) }
        var body: [String: Any] = ["taste_tags": tasteTags]
        body["display_name"] = displayName ?? NSNull()
        body["bio"] = bio ?? NSNull()
        if let a = avatarUrl { body["avatar_url"] = a } else if removesAvatar { body["avatar_url"] = NSNull() }
        _ = try await call("/rest/v1/users", method: "PATCH",
                           params: ["id": "eq.\(uid)"], body: body, prefer: "return=minimal")
    }

    /// Deletes a profile photo that was taken off, so its public link stops working. Best effort: the
    /// profile no longer points to it either way. Only ever a file in your own folder.
    func deleteAvatarFile(_ url: String) async {
        let folder = "\(base)/storage/v1/object/public/avatars/"
        guard let uid = userId, url.lowercased().hasPrefix((folder + uid + "/").lowercased()) else { return }
        do {
            _ = try await call("/storage/v1/object/avatars", method: "DELETE",
                               body: ["prefixes": [String(url.dropFirst(folder.count))]])
        } catch {
            ErrorReporter.shared.report(error, source: "profile.avatar_delete")
        }
    }

    /// `number` is nil when you have none.
    struct SBMyPhone { let number: String? }

    /// Your own phone number, from `my_phone()` (supabase/migrations/20261227200000_my_phone.sql). Nil
    /// until that's on the server.
    func fetchMyPhone() async throws -> SBMyPhone? {
        guard isLoggedIn else { return nil }
        do {
            let data = try await call("/rest/v1/rpc/my_phone", method: "POST", body: [String: Any]())
            return SBMyPhone(number: try decode(String?.self, data))
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// Whether a profile carries the ambassador seal, from `ambassador_status`
    /// (supabase/migrations/20261229120000_ambassador_seal.sql). No for everyone until that's on the server.
    func fetchAmbassador(_ id: String) async throws -> SBAmbassador? {
        guard isLoggedIn else { return nil }
        do {
            let data = try await call("/rest/v1/rpc/ambassador_status", method: "POST", body: ["p_user": id])
            return try decode([SBAmbassador].self, data).first ?? .no
        } catch let error as Err where error.isMissingFunction {
            return .no
        }
    }

    /// The welcome was on screen, so it isn't due on any phone again.
    func ambassadorWelcomed() async throws {
        guard isLoggedIn else { return }
        _ = try await call("/rest/v1/rpc/ambassador_welcomed", method: "POST", body: [String: Any]())
    }

    /// Changes your own number, or removes it (nil). Throws a line to show when the server says no.
    func setMyPhone(_ number: String?) async throws {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        let data = try await call("/rest/v1/rpc/set_my_phone", method: "POST",
                                  body: ["p_phone": number.map { $0 as Any } ?? NSNull()])
        guard let answer = MyPhone.Answer(rawValue: try decode(String.self, data)) else { throw Err.api(MyPhone.failed) }
        if let problem = answer.problem { throw Err.api(problem) }
    }

    /// Sign-up's name, only when the account has none: a sign-up can end in an account that was
    /// already there, whose own name, bio and tags stay as they are.
    func setDisplayNameIfNone(_ name: String) async throws {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        _ = try await call("/rest/v1/users", method: "PATCH",
                           params: ["id": "eq.\(uid)", "display_name": "is.null"],
                           body: ["display_name": name], prefer: "return=minimal")
    }

    /// Saves a new avatar URL and nothing else, for Change photo outside Edit profile.
    func updateAvatarUrl(_ url: String) async throws {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        _ = try await call("/rest/v1/users", method: "PATCH",
                           params: ["id": "eq.\(uid)"], body: ["avatar_url": url], prefer: "return=minimal")
    }

    /// The photo picked at sign-up, only when the profile has none: one added another way meanwhile
    /// stays. Returns the one the profile has now.
    func setAvatarUrlIfNone(_ url: String) async throws -> String {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        _ = try await call("/rest/v1/users", method: "PATCH",
                           params: ["id": "eq.\(uid)", "avatar_url": "is.null"],
                           body: ["avatar_url": url], prefer: "return=minimal")
        return (try? await fetchMyProfile())?.avatarUrl ?? url
    }

    /// Uploads JPEG data to the public `avatars` bucket, returns the public URL.
    /// Longest side, in pixels, of an uploaded avatar.
    static let avatarMaxPixels: CGFloat = 1024

    func uploadAvatar(_ jpeg: Data) async throws -> String {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let path = "\(uid)/avatar_\(Int(Date().timeIntervalSince1970)).jpg"
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/avatars/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        rq.setValue("true", forHTTPHeaderField: "x-upsert")
        rq.httpBody = jpeg
        let (_, resp) = try await send(rq, upload: jpeg, label: "POST /storage/v1/object/avatars", asSession: true)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            throw StorageUploadError(status: h.statusCode)
        }
        return "\(base)/storage/v1/object/public/avatars/\(path)"
    }

    /// Uploads a night photo to the `night-photos` bucket and adds its row. The row (and the
    /// return value) is the object path, not a URL: screens sign it before showing it.
    func uploadNightPhoto(_ jpeg: Data, nightId: String) async throws -> String {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        // A random name, so the link can't be guessed from the night id and upload time.
        let path = "\(uid)/\(nightId)/\(UUID().uuidString.lowercased()).jpg"
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/night-photos/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        rq.httpBody = jpeg
        let (_, resp) = try await send(rq, upload: jpeg, label: "POST /storage/v1/object/night-photos", asSession: true)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            throw StorageUploadError(status: h.statusCode)
        }
        _ = try await call("/rest/v1/night_photos", method: "POST",
                           body: ["night_id": nightId, "user_id": uid, "url": path],
                           prefer: "return=minimal")
        return path
    }

    /// The photos you added to a night, signed (`resolveNightPhotoURLs`): not the ones friends added.
    func fetchNightPhotos(nightId: String) async throws -> [String] {
        let data = try await call("/rest/v1/night_photos",
                                  params: ["night_id": "eq.\(nightId)", "select": "url",
                                           "order": "created_at.asc"])
        struct UrlRow: Codable { let url: String }
        let stored = (try decode([UrlRow].self, data)).map { $0.url }
            .filter { StorageObjectRef.isNightPhoto($0, of: userId) }
        guard !stored.isEmpty else { return [] }
        let resolved = await resolveNightPhotoURLs(stored)
        // A row that doesn't point into our own bucket (security audit L4), or that Storage won't
        // sign for this person, isn't shown.
        return stored.compactMap { resolved[$0] }
    }

    /// Uploads several photos for a night. Returns one message per failed photo. `landed` is
    /// called with each photo's index as soon as that photo is on the server.
    @discardableResult
    func uploadNightPhotos(_ images: [Data], nightId: String,
                           landed: @Sendable (Int) -> Void = { _ in }) async -> [String] {
        var errors: [String] = []
        for (i, data) in images.enumerated() {
            do {
                _ = try await uploadNightPhoto(data, nightId: nightId)
                landed(i)
            } catch {
                errors.append("Photo \(i + 1) didn't upload. \(plainMessage(error, fallback: "Try again."))")
            }
        }
        return errors
    }

    /// Uploads one photo of a new night kept in the night outbox, so that sending it again never
    /// stores it twice: the object is named by the photo's own id (made on the phone), so a second
    /// upload lands on the same object, and once the bytes are up `noteURL` records where (the
    /// outbox keeps it) before the photo's row is added. A try that already has `landedAt` only
    /// adds the row, and only if the earlier try didn't.
    func uploadKeptNightPhoto(_ jpeg: Data, nightId: String, photoId: String, landedAt known: String?,
                              noteURL: (String) -> Void) async throws {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let url: String
        if let known {
            url = known
            if try await photoRowExists(url) { return }
        } else {
            let path = "\(uid)/\(nightId.lowercased())/\(photoId.lowercased()).jpg"
            url = try await putStopPhotoObject(jpeg, path: path)
            noteURL(url)
        }
        _ = try await call("/rest/v1/night_photos", method: "POST",
                           body: ["night_id": nightId, "user_id": uid, "url": url],
                           prefer: "return=minimal")
    }

    // MARK: Stop photos

    static let notOnServer = "This night only exists on this phone, so its photos can't attach."

    /// Set once a select naming `night_photos.stop_id` comes back 42703, so later loads in this run
    /// go straight to the select that works. A fresh launch tries again.
    private var stopColumnMissing = false

    /// Short reason for a failed stop photo, shown next to Retry.
    static func photoProblem(_ error: Error) -> String {
        if let e = error as? Err, e.isMissingColumn {
            return "The photo uploaded, but the server can't link photos to stops until the night_photos.stop_id migration is applied."
        }
        if error is URLError { return "No connection. The photos are kept on this phone for a retry." }
        return plainMessage(error, fallback: "The photo didn't upload. Try again.")
    }

    /// Right after `syncNight` inserted the stops: ties each staged photo to the stop row made for
    /// it (by sort_order, and only if the name there still matches) and uploads it on its own.
    private func uploadStagedStopPhotos(_ staged: [PendingStopPhoto], nightId: String, uid: String,
                                        stopIdBySort: [Int: String], stopNames: [String]) async {
        for var item in staged where item.belongs(to: uid) {
            if item.stopId == nil, let sid = stopIdBySort[item.sortOrder],
               stopNames.indices.contains(item.sortOrder),
               sameStopName(stopNames[item.sortOrder], item.stopName) {
                item.stopId = sid
            }
            guard let stopId = item.stopId else {
                item.problem = "Couldn't find this stop on the server yet."
                await StopPhotoUploads.shared.update(item)
                continue
            }
            await uploadStopPhoto(item, stopId: stopId, nightId: nightId, uid: uid)
        }
    }

    /// One pass over a night's waiting stop photos (the Retry button, or photos added in Edit night).
    /// Looks up stop ids it doesn't have yet, uploads each photo on its own, and writes every failure
    /// back to `StopPhotoUploads`. Never inserts the night or its stops.
    func uploadPendingStopPhotos(_ batch: [PendingStopPhoto], nightId: String) async {
        guard !batch.isEmpty else { return }
        guard let uid = userId else {
            await StopPhotoUploads.shared.fail(batch, reason: "Sign in again to upload these photos.")
            return
        }
        guard isServerUUID(nightId) else {
            await StopPhotoUploads.shared.fail(batch, reason: Self.notOnServer)
            return
        }
        // Photos dropped since the batch was taken (log out clears the queue) are not sent.
        var work: [PendingStopPhoto] = []
        for photo in batch where photo.belongs(to: uid) {
            if await StopPhotoUploads.shared.isQueued(photo.id) { work.append(photo) }
        }
        guard !work.isEmpty else { return }
        // Another photo of the same stop may already carry its stops.id (Edit night stages photos
        // with it). Reuse it first. Otherwise that id counts as "claimed" below and this stop's other
        // photos fail, or land on a different stop that has the same name.
        var known: [String: String] = [:]   // local stop id -> stops.id
        for photo in work {
            if let sid = photo.stopId { known[photo.localStopId] = sid }
        }
        for i in work.indices where work[i].stopId == nil {
            work[i].stopId = known[work[i].localStopId]
        }
        if work.contains(where: { $0.stopId == nil }) {
            do {
                let refs = try await fetchStopRefs(nightIds: [nightId])
                var seen = Set<String>()
                let unresolved = work.filter { $0.stopId == nil && seen.insert($0.localStopId).inserted }
                let local: [(key: String, sortOrder: Int, name: String)] = unresolved.map { photo in
                    (key: photo.localStopId, sortOrder: photo.sortOrder, name: photo.stopName)
                }
                // Rows already tied to other local stops can't be matched again.
                let matched = matchStops(local, to: refs, claimed: Set(known.values))
                for i in work.indices where work[i].stopId == nil {
                    work[i].stopId = matched[work[i].localStopId]
                }
                let lost = work.filter { $0.stopId == nil }
                if !lost.isEmpty {
                    var nightThere = true
                    if refs.isEmpty { nightThere = try await nightExists(nightId) }
                    await StopPhotoUploads.shared.fail(lost, reason: nightThere
                        ? "This stop isn't on the server, so its photos can't attach."
                        : "This night never reached the server, so its photos can't attach.")
                }
            } catch {
                await StopPhotoUploads.shared.fail(work.filter { $0.stopId == nil },
                                                   reason: Self.photoProblem(error))
            }
        }
        for item in work {
            guard let stopId = item.stopId else { continue }
            await uploadStopPhoto(item, stopId: stopId, nightId: nightId, uid: uid)
        }
    }

    /// One photo: the bucket object (unless an earlier try already put it there), then its row.
    /// Checks the photo is still queued before each request: after log out (`StopPhotoUploads.removeAll`)
    /// a pass that was already running sends nothing more, so the last account's photos never go out
    /// with the next account's session.
    private func uploadStopPhoto(_ item: PendingStopPhoto, stopId: String, nightId: String, uid: String) async {
        guard await StopPhotoUploads.shared.isQueued(item.id) else { return }
        var item = item
        item.stopId = stopId
        do {
            let stored: String
            // Only a value the database accepts for this night (security audit L4) is reused.
            // Anything else in the queue is dropped and the photo uploaded again from the phone.
            if let uploaded = item.url, let path = nightPhotoPath(uploaded),
               StorageObjectRef.isStorableRef(path, bucket: nightPhotoBucket, uid: uid, nightId: nightId, base: base) {
                // Queued by an older build, this is the object's full public URL; the row gets
                // the path either way.
                stored = path
                // The row may have gone in last time even though the reply never arrived.
                if try await photoRowExists(stored) {
                    await StopPhotoUploads.shared.finish(item)
                    return
                }
            } else {
                guard let jpeg = await StopPhotoUploads.shared.jpeg(for: item.id) else {
                    item.problem = "This photo isn't on the phone any more. Discard it."
                    await StopPhotoUploads.shared.update(item)
                    return
                }
                let path = "\(uid)/\(nightId.lowercased())/\(stopId.lowercased())/\(item.id).jpg"
                stored = try await putStopPhotoObject(jpeg, path: path)
                item.url = stored
                await StopPhotoUploads.shared.update(item)
            }
            guard await StopPhotoUploads.shared.isQueued(item.id) else { return }
            _ = try await call("/rest/v1/night_photos", method: "POST",
                               body: ["night_id": nightId, "user_id": uid, "url": stored, "stop_id": stopId],
                               prefer: "return=minimal")
            await StopPhotoUploads.shared.finish(item)
        } catch {
            item.problem = Self.photoProblem(error)
            await StopPhotoUploads.shared.update(item)
        }
    }

    /// Puts JPEG bytes in the `night-photos` bucket and returns the object path (what the row
    /// stores). Object names are one uuid per photo, so "already exists" means an earlier try of
    /// this same photo landed.
    private func putStopPhotoObject(_ jpeg: Data, path: String) async throws -> String {
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/night-photos/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        // Goes through `send` like the other uploads, so an expired login is refreshed and the
        // upload retried once with the new token (#50, #60).
        let (data, resp) = try await send(rq, upload: jpeg, label: "POST /storage/v1/object/night-photos", asSession: true)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            let body = String(data: data, encoding: .utf8) ?? ""
            if h.statusCode == 409 || body.contains("Duplicate") || body.contains("already exists") { return path }
            throw StorageUploadError(status: h.statusCode)
        }
        return path
    }

    /// Whether a `night_photos` row already points at this object. A row from an older build
    /// holds the full public URL and a newer one the path, so both forms are asked for.
    private func photoRowExists(_ stored: String) async throws -> Bool {
        let data = try await call("/rest/v1/night_photos",
                                  params: ["url": Self.photoRowURLFilter(stored, base: base),
                                           "select": "url", "limit": "1"])
        return !((try? decode([SBPhotoRow].self, data)) ?? []).isEmpty
    }

    /// PostgREST filter matching a night photo row by its object, stored either way:
    /// `in.("<path>","<public URL>")`.
    static func photoRowURLFilter(_ stored: String, base: String) -> String {
        var forms: [String] = []
        if let path = StorageObjectRef.path(stored, bucket: "night-photos") {
            forms = [path, StorageObjectRef.publicURL(path, bucket: "night-photos", base: base)]
        }
        if !forms.contains(stored) { forms.append(stored) }
        let quoted = forms.map { "\"" + $0.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        return "in.(\(quoted.joined(separator: ",")))"
    }

    private func nightExists(_ id: String) async throws -> Bool {
        let data = try await call("/rest/v1/nights", params: ["id": "eq.\(id)", "select": "id"])
        struct IdOnly: Codable { let id: String }
        return !((try? decode([IdOnly].self, data)) ?? []).isEmpty
    }

    /// Splits ids so an `in.(...)` filter never makes an over-long URL.
    private func chunked(_ ids: [String], size: Int = 50) -> [[String]] {
        stride(from: 0, to: ids.count, by: size).map { Array(ids[$0..<min($0 + size, ids.count)]) }
    }

    /// Server stops for these nights (only uuid ids can have any).
    func fetchStopRefs(nightIds: [String]) async throws -> [SBStopRef] {
        let ids = nightIds.filter { isServerUUID($0) }.map { $0.lowercased() }
        var out: [SBStopRef] = []
        for chunk in chunked(ids) {
            let data = try await call("/rest/v1/stops", params: [
                "night_id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,night_id,name,sort_order,highlight,subtype,latitude,longitude",
                "order": "sort_order.asc"
            ])
            out += try decode([SBStopRef].self, data)
        }
        return out
    }

    /// Photo rows for these nights, oldest first. `withStops` also asks for `stop_id`; while that column
    /// is missing (42703) it falls back to `night_id,url`, and every `stopId` comes back nil. Any other
    /// failure is thrown: the rows are kept on the phone, and would lose their stops there too. `url` is
    /// the stored value (a path, or an older row's public URL): never show it as-is; `photoIndex` signs it.
    func fetchNightPhotoRows(nightIds: [String], withStops: Bool) async throws -> [SBNightPhotoRow] {
        let ids = nightIds.filter { isServerUUID($0) }.map { $0.lowercased() }
        var out: [SBNightPhotoRow] = []
        for chunk in chunked(ids) {
            func rows(_ select: String) async throws -> [SBNightPhotoRow] {
                try await callForAllRows(SBNightPhotoRow.self, "/rest/v1/night_photos", params: [
                    "night_id": "in.(\(chunk.joined(separator: ",")))",
                    "select": select
                ], order: "created_at.asc,id.asc")
            }
            if withStops && !stopColumnMissing {
                do {
                    out += try await rows("id,night_id,url,stop_id")
                    continue
                } catch let e as Err where e.isMissingColumn {
                    stopColumnMissing = true
                }
            }
            out += try await rows("id,night_id,url")
        }
        return out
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

    // MARK: Cover photo

    /// `ranked_feed` returns photos without `night_photos.id`, so a chosen cover can't be matched
    /// and the card falls back to the default cover. For each night with a chosen cover whose
    /// photos have no ids, look the cover photo up by id and give the matching photo (same stored
    /// url) its id (`applyCoverPhotoIds`). One request, only when needed; on failure the
    /// card keeps the default cover, as before. Stored URLs by lowercased photo id.
    private func coverPhotoURLs(for nights: [SBNight]) async -> [String: String] {
        var wanted: [String] = []
        for night in nights {
            guard let photos = night.nightPhotos, !photos.isEmpty else { continue }
            wanted += ([night.coverPhotoId].compactMap { $0 } + night.topPhotoIds).filter { id in
                isServerUUID(id) && !photos.contains { $0.id?.lowercased() == id }
            }
        }
        guard !wanted.isEmpty else { return [:] }
        struct Row: Decodable { let id: String; let url: String }
        var urlById: [String: String] = [:]
        for chunk in chunked(Array(Set(wanted)).sorted()) {
            guard let data = try? await call("/rest/v1/night_photos", params: [
                "id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,url",
            ]), let rows = try? decode([Row].self, data) else { return [:] }
            for row in rows { urlById[row.id.lowercased()] = row.url }
        }
        return urlById
    }

    /// Gives each night's chosen cover photo, and its picks for the top, their ids, matching by stored
    /// url. Pure, for tests.
    static func applyCoverPhotoIds(_ nights: inout [SBNight], urlById: [String: String]) {
        for i in nights.indices {
            for id in Set([nights[i].coverPhotoId].compactMap { $0 } + nights[i].topPhotoIds) {
                guard let url = urlById[id], var photos = nights[i].nightPhotos,
                      let j = photos.firstIndex(where: { $0.url == url && $0.id == nil }) else { continue }
                photos[j].id = id
                nights[i].nightPhotos = photos
            }
        }
    }

    /// Set once `nights.cover_photo_id` comes back as a missing column, so this run stops asking
    /// and every night uses the default cover. A fresh launch tries again.
    /// Internal so tests can put it back.
    var coverColumnMissing = false

    /// The chosen cover of each night that has one, keyed by lowercased night id. Asked for in its
    /// own select, never in a nights select, so nights load the same before
    /// 20261213225937_night_cover_photo.sql is applied. Nil when it couldn't tell (the column
    /// isn't there yet, or the request failed): callers keep the default cover.
    func fetchCoverPhotoIds(nightIds: [String]) async -> [String: String]? {
        guard !coverColumnMissing else { return nil }
        let ids = Array(Set(nightIds.filter { isServerUUID($0) }.map { $0.lowercased() })).sorted()
        guard !ids.isEmpty else { return [:] }
        struct Row: Decodable {
            let id: String
            let coverPhotoId: String?
            enum CodingKeys: String, CodingKey {
                case id
                case coverPhotoId = "cover_photo_id"
            }
        }
        var out: [String: String] = [:]
        for chunk in chunked(ids) {
            do {
                let data = try await call("/rest/v1/nights", params: [
                    "id": "in.(\(chunk.joined(separator: ",")))",
                    "cover_photo_id": "not.is.null",
                    "select": "id,cover_photo_id",
                ])
                for row in try decode([Row].self, data) {
                    if let photo = row.coverPhotoId { out[row.id.lowercased()] = photo.lowercased() }
                }
            } catch {
                if (error as? Err)?.isMissingColumn == true { coverColumnMissing = true }
                return nil
            }
        }
        return out
    }

    /// Whether each of your nights is "Only me", keyed by lowercased night id ("Try this night"
    /// hides itself on a private night). A read-only select of its own:
    /// `nights?id=in.(…)&select=id,visibility`, in chunks. Before #132 (no `visibility` column)
    /// there are no private nights, so every night comes back public. Nil when it couldn't tell
    /// (signed out, offline, any other error): the caller then treats them as unknown.
    func fetchNightVisibility(nightIds: [String]) async -> [String: Bool]? {
        guard isLoggedIn else { return nil }
        let ids = Array(Set(nightIds.filter { isServerUUID($0) }.map { $0.lowercased() })).sorted()
        guard !ids.isEmpty else { return [:] }
        struct Row: Decodable {
            let id: String
            let visibility: String?
        }
        var out: [String: Bool] = [:]
        for chunk in chunked(ids) {
            do {
                let data = try await call("/rest/v1/nights", params: [
                    "id": "in.(\(chunk.joined(separator: ",")))",
                    "select": "id,visibility",
                ])
                for row in try decode([Row].self, data) {
                    out[row.id.lowercased()] = row.visibility == "private"
                }
            } catch {
                guard (error as? Err)?.isMissingColumn == true else { return nil }
                for id in chunk { out[id] = false }
            }
        }
        return out
    }

    /// Makes `photoId` the night's cover: `PATCH nights?id=eq.<id>` with `{"cover_photo_id": ...}`.
    /// Row level security lets only the owner change the row, and the server checks the photo is
    /// one of this night's. If no row changed (not yours, or gone) it throws.
    func setCoverPhoto(nightId: String, photoId: String) async throws {
        guard isServerUUID(nightId), isServerUUID(photoId) else {
            throw Err.api(Self.coverNotSaved)
        }
        if coverColumnMissing { throw Err.api(Self.coverUnavailable) }
        do {
            let data = try await call("/rest/v1/nights", method: "PATCH",
                                      params: ["id": "eq.\(nightId.lowercased())", "select": "id"],
                                      body: ["cover_photo_id": photoId.lowercased()],
                                      prefer: "return=representation")
            struct IdOnly: Decodable { let id: String }
            guard !(try decode([IdOnly].self, data)).isEmpty else { throw Err.api(Self.coverNotSaved) }
        } catch let error as Err where error.isMissingColumn {
            coverColumnMissing = true
            throw Err.api(Self.coverUnavailable)
        }
    }

    /// Set once `nights.top_photo_ids` comes back as a missing column, as `coverColumnMissing` is.
    var topPhotosColumnMissing = false

    /// The photos picked for the top of each night that has some, in order, keyed by lowercased night id.
    /// In a select of its own, so nothing else changes before 20261229150000_night_top_photos.sql is
    /// applied. Nil when it couldn't tell.
    func fetchTopPhotoIds(nightIds: [String]) async -> [String: [String]]? {
        guard !topPhotosColumnMissing else { return nil }
        let ids = Array(Set(nightIds.filter { isServerUUID($0) }.map { $0.lowercased() })).sorted()
        struct Row: Decodable {
            let id: String
            let top_photo_ids: [String]?
        }
        var out: [String: [String]] = [:]
        for chunk in chunked(ids) {
            do {
                let data = try await call("/rest/v1/nights", params: [
                    "id": "in.(\(chunk.joined(separator: ",")))",
                    "top_photo_ids": "not.is.null",
                    "select": "id,top_photo_ids",
                ])
                for row in try decode([Row].self, data) {
                    out[row.id.lowercased()] = (row.top_photo_ids ?? []).map { $0.lowercased() }
                }
            } catch {
                if (error as? Err)?.isMissingColumn == true { topPhotosColumnMissing = true }
                return nil
            }
        }
        return out
    }

    /// Saves the picks for the top of your night, the first of them as its cover, in one write.
    func setTopPhotos(nightId: String, photoIds: [String]) async throws {
        guard isServerUUID(nightId), let cover = photoIds.first, photoIds.allSatisfy(isServerUUID),
              !topPhotosColumnMissing else { throw Err.api(Self.topPhotosNotSaved) }
        do {
            let data = try await call("/rest/v1/nights", method: "PATCH",
                                      params: ["id": "eq.\(nightId.lowercased())", "select": "id"],
                                      body: ["cover_photo_id": cover.lowercased(),
                                             "top_photo_ids": photoIds.map { $0.lowercased() }],
                                      prefer: "return=representation")
            struct IdOnly: Decodable { let id: String }
            guard !(try decode([IdOnly].self, data)).isEmpty else { throw Err.api(Self.topPhotosNotSaved) }
        } catch let error as Err where error.isMissingColumn {
            topPhotosColumnMissing = true
            throw Err.api(Self.topPhotosNotSaved)
        }
    }

    static let topPhotosNotSaved = "Couldn't save your picks. Try again."
    static let coverNotSaved = "Couldn't set the cover. Try again."
    static let coverUnavailable = "Covers aren't available yet."

    /// Signed photo URLs for this phone's nights that exist on the server (uuid ids). `perStop` also
    /// loads those nights' stops and ties them to local stops by sort_order, then name. Any error
    /// just leaves part of the index empty, so a strip doesn't show.
    /// `covers` also loads what the cover rule needs: each photo's id and stop, and the starred
    /// stops (`refsByNight`, `starredStopIds`). The chosen covers come from `NightCoverStore`.
    ///
    /// All the rows are signed in one batch (`resolveNightPhotoURLs`), falling back to the public
    /// URL for any that can't be. Each stored value maps to one URL, so the same photo has the same
    /// URL in `byNight`, `byStop`, `unattached` and `refsByNight`, and views can still de-duplicate
    /// by URL.
    ///
    /// On your copy of a friend's night, the photos you added to theirs are in too, after the copy's own.
    /// Only your own photos: one a friend added to your night can't be its cover or go on your share
    /// card (`fetchFriendPhotos` has those).
    ///
    /// `orSaved`: when the server can't be reached, what it said last (`SavedNightPhotos`).
    func photoIndex(for nights: [Evening], db: AppDatabase, perStop: Bool,
                    covers: Bool = false, orSaved: Bool = false) async -> NightPhotoIndex {
        var index = NightPhotoIndex()
        var localNightId: [String: String] = [:]   // lowercased server id -> local id
        for ev in nights where isServerUUID(ev.id) { localNightId[ev.id.lowercased()] = ev.id }
        guard !localNightId.isEmpty else {
            // Nothing to ask for: no server nights, so no photos and no server stops either.
            index.photosLoaded = true
            index.stopsLoaded = true
            return index
        }
        let ids = Array(localNightId.keys)
        let owner = userId
        var freshStops: [SBStopRef]?

        var venueForStop: [String: String] = [:]   // lowercased stops.id -> local venue id
        // Asked for together: neither needs the other's answer.
        // The nights your copies were made from, for the photos you added there.
        let copyOf = Dictionary(ids.compactMap { id in
            RankedCopies.source(of: id).flatMap { source -> (String, String)? in
                isServerUUID(source) && localNightId[source.lowercased()] == nil ? (source.lowercased(), id) : nil
            }
        }, uniquingKeysWith: { first, _ in first })
        let asked = ids + copyOf.keys
        async let askedRows = try? fetchNightPhotoRows(nightIds: asked, withStops: perStop || covers)
        if perStop || covers { freshStops = try? await fetchStopRefs(nightIds: ids) }
        if perStop || covers, let refs = freshStops ?? (orSaved ? SavedNightPhotos.stops(for: ids) : nil) {
            index.stopsLoaded = true
            let refsByNight = Dictionary(grouping: refs) { ($0.nightId ?? "").lowercased() }
            for (serverId, localId) in localNightId {
                // Already in sort_order; the first starred stop leads.
                let starred = (refsByNight[serverId] ?? []).filter { $0.highlight == true }.map(\.id)
                if !starred.isEmpty { index.starredStopIds[localId] = starred }
            }
            for ev in nights where isServerUUID(ev.id) {
                // Same list commit sent to syncNight, so the offset is the stop's sort_order.
                let named: [(id: String, name: String)] = ev.stopIds.compactMap { sid in
                    guard let venue = db.items[sid] else { return nil }
                    return (id: sid, name: venue.name)
                }
                let local: [(key: String, sortOrder: Int, name: String)] = named.enumerated().map { offset, stop in
                    (key: stop.id, sortOrder: offset, name: stop.name)
                }
                for (venueId, stopId) in matchStops(local, to: refsByNight[ev.id.lowercased()] ?? []) {
                    index.serverStopIds[venueId] = stopId
                    venueForStop[stopId.lowercased()] = venueId
                }
            }
        }

        let freshRows = (await askedRows).map { Self.withPhotosAdded($0, copyOf: copyOf, by: owner) }
        if let freshRows, perStop || covers, !Task.isCancelled {
            SavedNightPhotos.keep(rows: freshRows, stops: freshStops, for: ids, owner: owner)
        }
        guard let everyones = freshRows ?? (orSaved && !Task.isCancelled ? SavedNightPhotos.rows(for: ids) : nil) else { return index }
        let rows = everyones.filter { StorageObjectRef.isNightPhoto($0.url, of: owner) }
        index.photosLoaded = true
        let shown = await resolveNightPhotoURLs(rows.map { $0.url })
        for row in rows {
            // A row that doesn't point into our own bucket (security audit L4) isn't shown.
            guard let nightId = localNightId[row.nightId.lowercased()], let url = shown[row.url] else { continue }
            index.byNight[nightId, default: []].append(url)
            index.refsByNight[nightId, default: []].append(NightPhotoRef(id: row.id, url: url, stopId: row.stopId))
            if let sid = row.stopId, let venueId = venueForStop[sid.lowercased()] {
                index.byStop[venueId, default: []].append(url)
            } else {
                index.unattached[nightId, default: []].append(url)
            }
        }
        return index
    }

    /// Photo rows with the ones `owner` added to a friend's night moved to their own copy of it (`copyOf`:
    /// friend's night id → copy's id), last and with no id, and the rest of that night's left out.
    static func withPhotosAdded(_ rows: [SBNightPhotoRow], copyOf: [String: String], by owner: String?) -> [SBNightPhotoRow] {
        guard !copyOf.isEmpty else { return rows }
        let added = rows.compactMap { row -> SBNightPhotoRow? in
            guard let copy = copyOf[row.nightId.lowercased()], let owner,
                  StorageObjectRef.nightPhotoAdder(row.url) == owner.lowercased() else { return nil }
            return SBNightPhotoRow(nightId: copy, url: row.url, stopId: nil)
        }
        return rows.filter { copyOf[$0.nightId.lowercased()] == nil } + added
    }

    // MARK: Share cards

    /// What `saveNightCard` did.
    enum NightCardSave: Equatable {
        /// Uploaded, and `nights.card_url` now holds this object path.
        case saved(path: String)
        /// The night is private ("Only me"), so nothing was uploaded. Sharing the image itself
        /// through the share sheet still works.
        case skippedPrivate
    }

    /// A night that only exists on this phone (no server id), so trying again won't help.
    static let cardNightNotOnServer =
        "This night isn't saved to your account yet, so the card can't be saved to it. You can still share it."
    /// No row for this night on the server yet (its own insert hasn't landed): nothing was saved.
    static let cardNotSavedMessage = "This night isn't on the server yet, so the card wasn't saved. Try again in a moment."

    /// The parts of a night `saveNightCard` checks first.
    private struct SBNightCardState: Decodable {
        let visibility: String?
        let cardUrl: String?
        enum CodingKeys: String, CodingKey {
            case visibility
            case cardUrl = "card_url"
        }
        /// Private nights (#132) say so in `visibility`. Like the server's own check, anything
        /// other than "public" counts as private. No value at all means the column doesn't
        /// exist yet, so no night can be private.
        var isPrivate: Bool { visibility.map { $0 != "public" } ?? false }
    }

    /// The night's visibility and current card. nil when the night isn't there (or isn't yours).
    /// While `nights.visibility` doesn't exist yet (the private nights migration isn't applied),
    /// asks for the card alone.
    private func nightCardState(_ nightId: String) async throws -> SBNightCardState? {
        let data: Data
        do {
            data = try await call("/rest/v1/nights", params: ["id": "eq.\(nightId)",
                                                              "select": "visibility,card_url"])
        } catch let e as Err where e.isMissingColumn {
            data = try await call("/rest/v1/nights", params: ["id": "eq.\(nightId)",
                                                              "select": "card_url"])
        }
        return try decode([SBNightCardState].self, data).first
    }

    /// Saves the finished share card on the night: uploads it to the `night-cards` bucket under a
    /// random name (`<uid>/<nightId>/card_<uuid>.jpg`), stores that object path (not a URL) in
    /// `nights.card_url`, then deletes the night's previous card.
    ///
    /// A private night gets no upload at all (`.skippedPrivate`). The old card is deleted only
    /// after the upload and the row update both worked, and a failed delete doesn't fail the save
    /// (the old file is just left behind).
    @discardableResult
    func saveNightCard(_ jpeg: Data, nightId: String) async throws -> NightCardSave {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        guard isServerUUID(nightId) else { throw Err.api(Self.cardNightNotOnServer) }
        guard let night = try await nightCardState(nightId) else { throw Err.api(Self.cardNotSavedMessage) }
        if night.isPrivate {
            // A card saved before the night went private: it goes now.
            if night.cardUrl != nil { await removePrivateNightCards(nightId: nightId, knownCard: night.cardUrl) }
            return .skippedPrivate
        }

        let path = StorageObjectRef.newCardPath(uid: uid, nightId: nightId)
        // The database refuses anything else in card_url (security audit L4); so does the app.
        guard StorageObjectRef.isStorableRef(path, bucket: nightCardBucket, uid: uid, nightId: nightId, base: base) else {
            throw Err.api(Self.cardNotSavedMessage)
        }
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/\(nightCardBucket)/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        rq.httpBody = jpeg
        let (_, resp) = try await send(rq, upload: jpeg, label: "POST /storage/v1/object/night-cards", asSession: true)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            throw StorageUploadError(status: h.statusCode)
        }

        // `return=minimal` reported success even when the filter matched no row, so the editor said
        // "Saved to your night." for nothing (BB-18). Ask for the row back.
        struct IdOnly: Decodable { let id: String }
        let reply: Data
        do {
            reply = try await call("/rest/v1/nights", method: "PATCH",
                                   params: ["id": "eq.\(nightId)", "select": "id"],
                                   body: ["card_url": path], prefer: "return=representation")
        } catch {
            // A plain refusal (4xx) left the night pointing at its old card, so the new file is
            // the one to drop. No reply, or a server error, is unclear: the update may have
            // landed, so both files stay.
            if case .http(let status, _, _)? = error as? Err, status < 500 {
                await deleteNightCardObject(path)
            }
            throw error
        }
        // A reply that can't be read leaves it unknown whether the night points at the new card, so
        // this throws (not "saved") and deletes neither file. Saving again is safe.
        let updated = try decode([IdOnly].self, reply)
        guard !updated.isEmpty else {
            // No row matched: the night still has its old card (if any).
            await deleteNightCardObject(path)
            throw Err.api(Self.cardNotSavedMessage)
        }

        if let old = StorageObjectRef.replacedCardPath(old: night.cardUrl, new: path,
                                                      uid: uid, nightId: nightId) {
            await deleteNightCardObject(old)
        }
        return .saved(path: path)
    }

    /// Best effort: removes one of the user's own share card files. Errors are reported by `call`
    /// and otherwise ignored.
    private func deleteNightCardObject(_ path: String) async {
        _ = try? await call("/storage/v1/object/\(nightCardBucket)", method: "DELETE",
                            body: ["prefixes": [path]])
    }

    /// Deletes the share card files of the signed-in user's nights that aren't public. A private
    /// night keeps no card on the server: Storage already hides it from everyone else, and this
    /// removes the file, so even a link signed before the night went private stops working.
    ///
    /// - `knownCard` is the `card_url` of `nightId` read before it went private (the server
    ///   clears the column once 20261216210000 is applied). It is deleted only when it is in this
    ///   user's folder for that night (`StorageObjectRef.replacedCardPath`).
    /// - Then `my_private_night_card_files` (20261216210000) lists every card file of the user's
    ///   nights that aren't public, including ones made private elsewhere or before this build.
    ///   Until that migration is applied the call is missing and only `knownCard` goes.
    ///
    /// Best effort: a failure is reported and otherwise ignored; the next launch tries again.
    func removePrivateNightCards(nightId: String? = nil, knownCard: String? = nil) async {
        guard let uid = userId else { return }
        var names: [String] = []
        if let nightId, let known = StorageObjectRef.replacedCardPath(old: knownCard, new: "",
                                                                     uid: uid, nightId: nightId) {
            names.append(known)
        }
        do {
            let data = try await call("/rest/v1/rpc/my_private_night_card_files", method: "POST",
                                      body: [String: Any]())
            struct Row: Decodable { let name: String }
            for row in try decode([Row].self, data) {
                // Only the user's own folder, whatever comes back.
                let parts = row.name.split(separator: "/", omittingEmptySubsequences: false)
                guard parts.count >= 3, parts[0].lowercased() == uid.lowercased(),
                      !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { continue }
                names.append(row.name)
            }
        } catch let e as Err where e.isMissingFunction {
            // Before 20261216210000: only the card read from the row.
        } catch {
            ErrorReporter.shared.report(error, source: "privateNightCards.list")
        }
        // Signed out meanwhile: these were the last account's files.
        guard isStillSignedIn(as: uid) else { return }
        var seen = Set<String>()
        for chunk in chunked(names.filter { seen.insert($0).inserted }, size: 100) {
            // "prefixes" are whole object names here, as in removeDeletedNightFiles.
            _ = try? await call("/storage/v1/object/\(nightCardBucket)", method: "DELETE",
                                body: ["prefixes": chunk])
        }
    }

    /// The night's saved share card as a signed URL, or nil when it has none. The only way the app
    /// reads `nights.card_url`, so nothing depends on a public card link.
    func nightCardURL(nightId: String) async throws -> String? {
        guard isServerUUID(nightId) else { return nil }
        let data = try await call("/rest/v1/nights", params: ["id": "eq.\(nightId)", "select": "card_url"])
        guard let stored = try decode([SBNightCardState].self, data).first?.cardUrl,
              !stored.isEmpty else { return nil }
        return await resolveNightCardURLs([stored])[stored]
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
        let names = await usernames(for: comments.map { $0.userId })
        for i in comments.indices {
            comments[i].username = names[comments[i].userId.lowercased()]
        }
        return comments
    }

    fileprivate static let kCommentSendIds = "lore.commentSendIds"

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

    /// Usernames keyed by lowercased user id. Comments carry no embed of their author
    /// (see the migration for why), so names are a second lookup.
    private func usernames(for userIds: [String]) async -> [String: String] {
        var names: [String: String] = [:]
        var missing = Set(userIds.map { $0.lowercased() })
        if let me = userId?.lowercased(), let mine = storedUsername, missing.remove(me) != nil {
            names[me] = mine
        }
        struct NameRow: Decodable { let id: String; let username: String? }
        // `users` answers for everyone today. Once ben/rls-policies is applied it only
        // returns your own row and other people come from the `public_profiles` view,
        // so ask each in turn for whoever is still missing.
        for table in ["users", "public_profiles"] where !missing.isEmpty {
            guard let data = try? await call("/rest/v1/\(table)", params: [
                      "id": "in.(\(missing.joined(separator: ",")))",
                      "select": "id,username"
                  ]),
                  let rows = try? decode([NameRow].self, data) else { continue }
            for row in rows {
                guard let name = row.username else { continue }
                names[row.id.lowercased()] = name
                missing.remove(row.id.lowercased())
            }
        }
        return names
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

/// Someone else's account, as `friend_profile` returns it.
struct SBFriendProfile: Decodable, Equatable {
    let id: String
    let username: String
    let displayName: String?
    let avatarUrl: String?
    let bio: String?
    let tasteTags: [String]
    let isPrivate: Bool
    /// The signed-in user follows this account.
    let iFollow: Bool
    /// The signed-in user has asked to follow this account and is still waiting.
    let iRequested: Bool
    /// This account has asked to follow the signed-in user.
    let requestedMe: Bool

    enum CodingKeys: String, CodingKey {
        case id, username, bio
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case tasteTags = "taste_tags"
        case isPrivate = "is_private"
        case iFollow = "i_follow"
        case iRequested = "i_requested"
        case requestedMe = "requested_me"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        bio = try c.decodeIfPresent(String.self, forKey: .bio)
        // Taste tags are decoration: a shape this build doesn't expect must not lose the profile.
        tasteTags = (try? c.decodeIfPresent([String].self, forKey: .tasteTags)) ?? []
        isPrivate = (try? c.decodeIfPresent(Bool.self, forKey: .isPrivate)) ?? false
        iFollow = (try? c.decodeIfPresent(Bool.self, forKey: .iFollow)) ?? false
        iRequested = (try? c.decodeIfPresent(Bool.self, forKey: .iRequested)) ?? false
        requestedMe = (try? c.decodeIfPresent(Bool.self, forKey: .requestedMe)) ?? false
    }

    /// What can be shown before `friend_profile` exists: the public name and photo, and
    /// whether the signed-in user follows them. Nobody is private yet in that world.
    init(basic: SBProfile, iFollow: Bool) {
        id = basic.id
        username = basic.username
        displayName = basic.displayName
        avatarUrl = basic.avatarUrl
        bio = nil
        tasteTags = []
        isPrivate = false
        self.iFollow = iFollow
        iRequested = false
        requestedMe = false
    }

    var state: FollowState { iFollow ? .following : (iRequested ? .requested : .none) }
}

/// `ambassador_status`: `welcome_due` comes only for your own account.
struct SBAmbassador: Decodable, Equatable {
    var ambassador = false
    var welcomeDue = false
    static let no = SBAmbassador()

    enum CodingKeys: String, CodingKey {
        case ambassador
        case welcomeDue = "welcome_due"
    }

    init(ambassador: Bool = false, welcomeDue: Bool = false) {
        self.ambassador = ambassador
        self.welcomeDue = welcomeDue
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ambassador = try c.decode(Bool.self, forKey: .ambassador)
        welcomeDue = try c.decodeIfPresent(Bool.self, forKey: .welcomeDue) ?? false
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

    private func announceRequestsChanged() async {
        await MainActor.run {
            NotificationCenter.default.post(name: SupabaseAPI.followRequestsChanged, object: nil)
        }
    }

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

    /// Someone's profile page data. Falls back to their public name and photo while the
    /// server has no `friend_profile` function.
    func fetchFriendProfile(userId id: String) async throws -> SBFriendProfile {
        guard isLoggedIn else { throw Err.api("Log in to see profiles.") }
        do {
            let data = try await call("/rest/v1/rpc/friend_profile", method: "POST",
                                      body: ["p_user_id": id])
            guard let profile = try decode([SBFriendProfile].self, data).first else {
                throw Err.api("That account is no longer there.")
            }
            return profile
        } catch let error as Err where error.isMissingFunction {
            guard let basic = await publicProfiles(ids: [id])[id.lowercased()] else {
                throw Err.api("Couldn't load this profile. Try again.")
            }
            let following = ((try? await followingAmong([id])) ?? []).contains(id)
            return SBFriendProfile(basic: basic, iFollow: following)
        }
    }

    /// One page of someone's nights, newest first, shaped like a feed page. The server
    /// returns only the nights the signed-in user may see, so a private account they don't
    /// follow comes back empty.
    func fetchNights(of userId: String, offset: Int) async throws -> [SBNight] {
        try await fetchFeed(followedIds: [userId], offset: offset)
    }

    /// The friend profile's "Together" numbers with this person, from `together_stats`
    /// (supabase/migrations/20261212180000_together_stats.sql). The server applies the privacy
    /// rules: a private account you don't follow only counts your own nights that tag them, and
    /// a block either way gives zeros. An id that isn't a server account id (a sample profile)
    /// is `.empty` without a request. Throws `Err.isMissingFunction` until that migration is
    /// applied.
    func fetchTogetherStats(otherUser id: String) async throws -> TogetherStatsRow {
        guard isLoggedIn else { throw Err.api("Log in to see profiles.") }
        guard UUID(uuidString: id) != nil else { return .empty }
        let data = try await call("/rest/v1/rpc/together_stats", method: "POST",
                                  body: ["other_user": id])
        guard let stats = togetherStats(fromRPCBody: data) else {
            throw Err.api("Couldn't load what you've done together. Try again.")
        }
        return stats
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

    /// Whether the signed-in account is private. Nil when nobody is signed in or the server has no
    /// `is_private` column (the live one does): the switch then says the setting couldn't load.
    func fetchAccountPrivate() async throws -> Bool? {
        guard let uid = userId else { return nil }
        let asked = await MyAccountPrivacy.shared.changes
        do {
            let data = try await call("/rest/v1/users",
                                      params: ["id": "eq.\(uid)", "select": "is_private"])
            struct Row: Decodable { let is_private: Bool? }
            let row = try decode([Row].self, data).first
            // The words about who can see your nights go by it too.
            if let row { await MyAccountPrivacy.shared.read(row.is_private ?? false, for: uid, asked: asked) }
            return row?.is_private ?? false
        } catch let error as Err where error.isMissingColumn {
            return nil
        }
    }

    /// Switches the signed-in account between private and public, and returns the setting
    /// the server ended on. Going public accepts every request still waiting. A refusal is an
    /// `Err.http`, which the switch shows as `AccountPrivacyModel.saveFailed`.
    func setAccountPrivate(_ isPrivate: Bool) async throws -> Bool {
        let uid = userId
        await MyAccountPrivacy.shared.changing()
        let data = try await call("/rest/v1/rpc/set_account_private", method: "POST",
                                  body: ["p_private": isPrivate])
        await announceRequestsChanged()
        let ended = (try? decode(Bool.self, data)) ?? isPrivate
        if let uid { await MyAccountPrivacy.shared.changed(to: ended, for: uid) }
        return ended
    }

    // MARK: Anonymous trends (`users.share_in_trends`)

    /// Whether the signed-in person's nights count toward Explore's anonymous trends (popular
    /// spots, heat, crowd routes, trend lines). On unless they turned it off. Nil when nobody is
    /// signed in, there's no row, or the server has no `share_in_trends` column yet
    /// (20261214045056_explore_v2_data.sql adds it).
    func fetchShareInTrends() async throws -> Bool? {
        guard let uid = userId else { return nil }
        do {
            let data = try await call("/rest/v1/users",
                                      params: ["id": "eq.\(uid)", "select": "share_in_trends"])
            struct Row: Decodable { let share_in_trends: Bool? }
            guard let row = try decode([Row].self, data).first else { return nil }
            return row.share_in_trends ?? true
        } catch let error as Err where error.isMissingColumn {
            return nil
        }
    }

    /// Turns anonymous trends on or off for the signed-in person (`PATCH users?id=eq.<me>`), and
    /// returns what the server saved. Row level security lets this touch only your own row; the
    /// column grant is 20261215190000_share_in_trends_opt_out.sql. Throws when nothing was saved.
    func setShareInTrends(_ on: Bool) async throws -> Bool {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let data = try await call("/rest/v1/users", method: "PATCH",
                                  params: ["id": "eq.\(uid)", "select": "share_in_trends"],
                                  body: ["share_in_trends": on],
                                  prefer: "return=representation")
        struct Row: Decodable { let share_in_trends: Bool }
        guard let saved = try decode([Row].self, data).first?.share_in_trends else {
            throw Err.api(AnonymousTrendsModel.saveFailed)
        }
        return saved
    }

    // MARK: People with my number can find me (`users.findable_by_number`)

    /// Whether people with your number find your account from their contacts. On unless you turned it
    /// off. Nil when signed out, or before 20261228201000_numbers_and_homes.sql is applied.
    func fetchFindableByNumber() async throws -> Bool? {
        guard let uid = userId else { return nil }
        do {
            let data = try await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "findable_by_number"])
            struct Row: Decodable { let findable_by_number: Bool }
            return try decode([Row].self, data).first?.findable_by_number
        } catch let error as Err where error.isMissingColumn {
            return nil
        }
    }

    /// Changes it for the signed-in person only, and returns what the server saved.
    func setFindableByNumber(_ on: Bool) async throws -> Bool {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let data = try await call("/rest/v1/users", method: "PATCH",
                                  params: ["id": "eq.\(uid)", "select": "findable_by_number"],
                                  body: ["findable_by_number": on], prefer: "return=representation")
        struct Row: Decodable { let findable_by_number: Bool }
        guard let saved = try decode([Row].self, data).first?.findable_by_number else {
            throw Err.api(FindableByNumberModel.saveFailed)
        }
        return saved
    }
}

// MARK: - Stop photo matching

/// True for ids a uuid column accepts. Seed nights ("e1") and IDGen ids ("id1001") only exist on
/// this phone and never have server rows.
func isServerUUID(_ id: String) -> Bool { UUID(uuidString: id) != nil }

private func sameServerId(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

func sameStopName(_ a: String?, _ b: String?) -> Bool {
    func norm(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    return norm(a) == norm(b)
}

/// Pairs this phone's stops with server `stops` rows: the same id first (a stop whose place was just
/// changed has another name there), then the same sort_order and name, then the first unclaimed row
/// with the same name. A stop with no server row is left out. `claimed` are
/// server ids already taken by other photos.
func matchStops(_ local: [(key: String, sortOrder: Int, name: String)], to server: [SBStopRef],
                claimed: Set<String> = []) -> [String: String] {
    let rows = server.sorted { ($0.sortOrder ?? Int.max) < ($1.sortOrder ?? Int.max) }
    var taken = claimed
    var out: [String: String] = [:]
    for l in local {
        if let row = rows.first(where: { sameServerId($0.id, l.key) && !taken.contains($0.id) }) {
            out[l.key] = row.id
            taken.insert(row.id)
        }
    }
    for l in local where out[l.key] == nil {
        if let row = rows.first(where: { $0.sortOrder == l.sortOrder && sameStopName($0.name, l.name) && !taken.contains($0.id) }) {
            out[l.key] = row.id
            taken.insert(row.id)
        }
    }
    for l in local where out[l.key] == nil {
        if let row = rows.first(where: { sameStopName($0.name, l.name) && !taken.contains($0.id) }) {
            out[l.key] = row.id
            taken.insert(row.id)
        }
    }
    return out
}

/// Photo URLs for the photo strips, keyed by this phone's night and venue ids.
struct NightPhotoIndex {
    /// Every photo of a night, oldest first.
    var byNight: [String: [String]] = [:]
    /// A night's photos that aren't tied to one of its stops: old night-level photos, or all of
    /// them while `night_photos.stop_id` doesn't exist yet.
    var unattached: [String: [String]] = [:]
    /// Photos of one stop, keyed by local venue id.
    var byStop: [String: [String]] = [:]
    /// Local venue id -> `stops.id`.
    var serverStopIds: [String: String] = [:]
    /// The stops fetch worked (or there was nothing to ask for), so a stop missing from
    /// `serverStopIds` really has no server row.
    var stopsLoaded = false
    /// The photo rows came back (or there was nothing to ask for). False after a failed load, so
    /// a screen reloading its signed links can keep the photos it already shows.
    var photosLoaded = false

    /// For a per-stop screen: whether this reload should replace `shown`, the index already on
    /// screen. Not when the reload failed at something `shown` got. A failed stops fetch puts
    /// every photo under `unattached` and empties `byStop` and `serverStopIds`, which would
    /// blank the stop strips until the next reload.
    func shouldReplace(_ shown: NightPhotoIndex) -> Bool {
        (photosLoaded || !shown.photosLoaded) && (stopsLoaded || !shown.stopsLoaded)
    }

    /// Every photo of a night with its id and stop, oldest first: what the cover rule reads.
    var refsByNight: [String: [NightPhotoRef]] = [:]
    /// `stops.id` of each night's starred stops, in night order. Filled when stops were loaded.
    var starredStopIds: [String: [String]] = [:]

    /// A night's photos for the share card: each stop's photos in `stopIds` order, then the
    /// night's other photos, each once. A photo's stop is its index in `stopIds`, the card's list.
    func shareCardPhotos(nightId: String, stopIds: [String]) -> (urls: [String], stops: [String: Int]) {
        var urls: [String] = []
        var stops: [String: Int] = [:]
        for (i, id) in stopIds.enumerated() {
            for url in byStop[id] ?? [] where stops[url] == nil {
                urls.append(url)
                stops[url] = i
            }
        }
        var seen = Set(urls)
        urls += (unattached[nightId] ?? []).filter { seen.insert($0).inserted }
        return (urls, stops)
    }
}

// MARK: - Stop photo uploads (queue + retry)

/// One stop photo that still has to reach the server. Its JPEG sits on disk beside the queue file.
struct PendingStopPhoto: Codable, Identifiable, Equatable {
    /// Local uuid. Names the JPEG on disk and the object in the bucket.
    let id: String
    let nightId: String
    /// Venue id on this phone.
    let localStopId: String
    let stopName: String
    /// Where the stop sat in the night when the photo was added; compared with `stops.sort_order`.
    let sortOrder: Int
    /// `stops.id`, once known.
    var stopId: String?
    /// The object path once the bucket upload worked, so a retry only redoes the row. Items queued
    /// by older builds hold the object's full public URL here; `uploadStopPhoto` reads both.
    var url: String?
    /// Why the last try failed. nil means it hasn't been tried yet.
    var problem: String?
    /// The account that added it. Only that account ever sends it. Nil in a queue written before this
    /// was kept, which was always the signed-in account's.
    var ownerId: String? = nil

    func belongs(to userId: String?) -> Bool {
        guard let ownerId else { return true }
        return ownerId.caseInsensitiveCompare(userId ?? "") == .orderedSame
    }
}

extension Notification.Name {
    /// `StopPhotoUploads.finish`: a stop photo reached the server (`userInfo`: "id", "nightId").
    static let stopPhotoLanded = Notification.Name("LoreStopPhotoLanded")
}

/// Photos picked for one stop, ready to stage.
struct StopPhotoGroup {
    let localStopId: String
    let stopName: String
    let sortOrder: Int
    var stopId: String? = nil
    let jpegs: [Data]
}

/// Stop photos on their way to Supabase, kept on disk until they land.
///
/// RevealStep stages a new night's JPEGs here before `AppModel.commit`, and `syncNight` claims them
/// once the stop rows come back with ids. Edit night stages photos for stops that already have
/// rows. Whatever fails stays here (JPEG bytes, night id, stop id, local stop id) so Nights and Edit
/// night can offer a retry after the reveal screen is gone. A retry never inserts the night again.
@MainActor
final class StopPhotoUploads: ObservableObject {
    static let shared = StopPhotoUploads()

    @Published private(set) var items: [PendingStopPhoto] = []
    /// Nights with an upload pass running right now.
    @Published private(set) var busyNights: Set<String> = []
    /// Goes up each time a photo lands, so photo strips know to reload.
    @Published private(set) var landed = 0

    private let folder: URL
    /// Photos of accounts signed out on this phone, a folder each (`setAside`).
    private let keptFolder: URL
    /// Bytes staged during this run, so the first upload doesn't read them back from disk.
    private var fresh: [String: Data] = [:]
    /// Nights that asked for another pass while one was running.
    private var again: Set<String> = []

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        folder = base.appendingPathComponent("StopPhotoUploads", isDirectory: true)
        keptFolder = base.appendingPathComponent("StopPhotosKept", isDirectory: true)
        readQueue()
    }

    /// True while queue.json is there but couldn't be read (the phone hasn't been unlocked since it
    /// restarted, a brief disk error). That isn't "no photos", so nothing is written over it.
    private var queueUnread = false

    /// Adds the photos an earlier run left in queue.json.
    private func readQueue() {
        let url = folder.appendingPathComponent("queue.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            queueUnread = false
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            queueUnread = true
            return
        }
        queueUnread = false
        let saved = (try? JSONDecoder().decode([PendingStopPhoto].self, from: data)) ?? []
        let here = Set(items.map { $0.id })
        // Nothing from an earlier run is still uploading.
        var earlier = saved.filter { !here.contains($0.id) }
        for i in earlier.indices where earlier[i].problem == nil {
            earlier[i].problem = "The upload was interrupted."
        }
        items = earlier + items
    }

    /// Sends every photo that didn't upload again, on its own: on reconnect and on coming to the
    /// foreground. Not for `waiting` nights, whose own save sends theirs.
    func retryFailed(except waiting: Set<String>) {
        if queueUnread { readQueue() }
        let skip = Set(waiting.map { $0.lowercased() })
        for id in Set(items.filter { $0.problem != nil }.map { $0.nightId })
        where !skip.contains(id.lowercased()) && !busyNights.contains(id) {
            retry(nightId: id)
        }
    }

    func pending(for nightId: String) -> [PendingStopPhoto] { items.filter { $0.nightId == nightId } }
    func isBusy(_ nightId: String) -> Bool { busyNights.contains(nightId) }

    /// Keeps each JPEG (in memory and on disk) and queues it for the night.
    func stage(_ groups: [StopPhotoGroup], nightId: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var added: [PendingStopPhoto] = []
        for group in groups {
            for jpeg in group.jpegs {
                let id = UUID().uuidString.lowercased()
                fresh[id] = jpeg
                // Kept in memory for this run either way; the disk copy is what survives a relaunch.
                do { try jpeg.write(to: file(id), options: .atomic) } catch {
                    ErrorReporter.shared.report(error, source: "StopPhotoUploads.stage write")
                }
                added.append(PendingStopPhoto(id: id, nightId: nightId, localStopId: group.localStopId,
                                              stopName: group.stopName, sortOrder: group.sortOrder,
                                              stopId: group.stopId, url: nil, problem: nil,
                                              ownerId: SupabaseAPI.shared.userId))
            }
        }
        guard !added.isEmpty else { return }
        items += added
        save()
    }

    /// The night's photos that haven't been tried yet. Marks the night busy until `release`.
    /// While another pass runs for the night it takes nothing and has that pass run once more when it
    /// ends, so the same photo is never uploaded by two passes at once.
    func claim(nightId: String) -> [PendingStopPhoto] {
        guard !busyNights.contains(nightId) else {
            again.insert(nightId)
            return []
        }
        let batch = items.filter { $0.nightId == nightId && $0.problem == nil }
        if !batch.isEmpty { busyNights.insert(nightId) }
        return batch
    }

    func release(nightId: String) {
        busyNights.remove(nightId)
        if again.remove(nightId) != nil { retry(nightId: nightId) }
    }

    /// Runs an upload pass over every waiting photo of the night. Never re-inserts the night.
    func retry(nightId: String) {
        guard !busyNights.contains(nightId) else {
            again.insert(nightId)
            return
        }
        let batch = pending(for: nightId)
        guard !batch.isEmpty else { return }
        busyNights.insert(nightId)
        Task {
            await SupabaseAPI.shared.uploadPendingStopPhotos(batch, nightId: nightId)
            self.release(nightId: nightId)
        }
    }

    /// Saves progress (the uploaded URL) or a failure for one photo.
    func update(_ item: PendingStopPhoto) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i] = item
        save()
    }

    /// Marks these photos failed for the same reason.
    func fail(_ batch: [PendingStopPhoto], reason: String) {
        let ids = Set(batch.map { $0.id })
        guard !ids.isEmpty else { return }
        var next = items
        for i in next.indices where ids.contains(next[i].id) { next[i].problem = reason }
        items = next
        save()
    }

    /// The photo and its row are on the server: forget it. Posts `photoLanded`, so the night
    /// outbox drops its copy and never puts it back here.
    func finish(_ item: PendingStopPhoto) {
        forget([item.id])
        landed += 1
        NotificationCenter.default.post(name: .stopPhotoLanded, object: nil,
                                        userInfo: ["id": item.id, "nightId": item.nightId])
    }

    /// Puts back a photo the night outbox kept (same id), when this queue no longer has it (log
    /// out empties it). Not tried yet, so the night's save uploads it.
    func restage(_ item: PendingStopPhoto, jpeg: Data) {
        guard !isQueued(item.id) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fresh[item.id] = jpeg
        do { try jpeg.write(to: file(item.id), options: .atomic) } catch {
            ErrorReporter.shared.report(error, source: "StopPhotoUploads.restage write")
        }
        items.append(item)
        save()
    }

    /// Throws away a night's waiting photos and their files.
    func discard(nightId: String) {
        guard !busyNights.contains(nightId) else { return }
        forget(Set(pending(for: nightId).map { $0.id }))
    }

    /// Sign-out, chosen or not: the queue is emptied (`removeAll`), and the photos that hadn't
    /// uploaded wait in their own account's folder until it signs in again (`bringBack`). Nothing
    /// shows or sends them meanwhile. `fallbackOwner` is whose the queue is, for a photo that doesn't
    /// say; with neither, it is dropped.
    func setAside(fallbackOwner: String?) {
        // Written before the phone was unlocked: read now, or it would be deleted unseen.
        if queueUnread { readQueue() }
        for (owner, photos) in Dictionary(grouping: items, by: { Self.folderName($0.ownerId ?? fallbackOwner) }) {
            guard let owner else { continue }
            let home = keptFolder.appendingPathComponent(owner, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
                var kept = keptPhotos(in: home)
                for photo in photos where !kept.contains(where: { $0.id == photo.id }) {
                    let copy = home.appendingPathComponent("\(photo.id).jpg")
                    // Moved, so a full phone can keep them too. Written only when its file never was.
                    let moved = (try? FileManager.default.moveItem(at: file(photo.id), to: copy)) != nil
                    let written = moved || (fresh[photo.id].map { (try? $0.write(to: copy, options: .atomic)) != nil } ?? false)
                    if written { kept.append(photo) }
                }
                try JSONEncoder().encode(kept).write(to: home.appendingPathComponent("queue.json"), options: .atomic)
            } catch {
                ErrorReporter.shared.report(error, source: "StopPhotoUploads.setAside")
            }
        }
        removeAll()
    }

    /// The account signed in again: its photos go back in the queue, to be sent like any that failed.
    /// Only `ownerId`'s own folder is read. True when there were any.
    @discardableResult
    func bringBack(ownerId: String?) -> Bool {
        guard let name = Self.folderName(ownerId), let ownerId else { return false }
        let home = keptFolder.appendingPathComponent(name, isDirectory: true)
        let kept = keptPhotos(in: home)
        guard !kept.isEmpty else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var back: [PendingStopPhoto] = []
        for var photo in kept where !isQueued(photo.id) {
            guard let jpeg = try? Data(contentsOf: home.appendingPathComponent("\(photo.id).jpg")),
                  (try? jpeg.write(to: file(photo.id), options: .atomic)) != nil else { continue }
            photo.ownerId = ownerId
            photo.problem = photo.problem ?? "The upload was interrupted."
            back.append(photo)
        }
        items += back
        guard save() else {
            // Not on disk: they stay where they are for the next load, never in both places.
            let ids = Set(back.map(\.id))
            items.removeAll { ids.contains($0.id) }
            return false
        }
        // One whose file couldn't be read now stays for next time; one with no file is gone.
        let unread = kept.filter { photo in
            !isQueued(photo.id)
                && FileManager.default.fileExists(atPath: home.appendingPathComponent("\(photo.id).jpg").path)
        }
        if !unread.isEmpty, let data = try? JSONEncoder().encode(unread) {
            try? data.write(to: home.appendingPathComponent("queue.json"), options: .atomic)
            for photo in back { try? FileManager.default.removeItem(at: home.appendingPathComponent("\(photo.id).jpg")) }
        } else {
            try? FileManager.default.removeItem(at: home)
        }
        return !back.isEmpty
    }

    /// Delete account: what waited for it here goes too.
    func forgetKept(ownerId: String) {
        guard let name = Self.folderName(ownerId) else { return }
        try? FileManager.default.removeItem(at: keptFolder.appendingPathComponent(name, isDirectory: true))
    }

    private func keptPhotos(in home: URL) -> [PendingStopPhoto] {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("queue.json")) else { return [] }
        return (try? JSONDecoder().decode([PendingStopPhoto].self, from: data)) ?? []
    }

    /// An account's folder, or nil without one.
    private static func folderName(_ ownerId: String?) -> String? {
        let name = NightOutbox.safeName(ownerId ?? "")
        return name.isEmpty ? nil : name
    }

    /// Delete account (and `setAside`): drops every waiting photo and its file, busy or not. A pass
    /// that is still running checks `isQueued` before each request, so it stops at its next step
    /// instead of sending this account's photos with whatever session is stored next, and its
    /// later `update`/`fail`/`finish`/`release` calls find nothing to change.
    func removeAll() {
        items = []
        fresh = [:]
        busyNights = []
        again = []
        queueUnread = false
        try? FileManager.default.removeItem(at: folder)
    }

    /// False once the photo has left the queue: landed, discarded, or dropped by `removeAll`.
    func isQueued(_ id: String) -> Bool { items.contains { $0.id == id } }

    /// JPEG bytes for a photo, from this run's memory or from disk.
    func jpeg(for id: String) -> Data? { fresh[id] ?? (try? Data(contentsOf: file(id))) }

    private func forget(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        for id in ids {
            fresh[id] = nil
            try? FileManager.default.removeItem(at: file(id))
        }
        items.removeAll { ids.contains($0.id) }
        save()
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent("\(id).jpg") }

    /// False when the queue isn't on disk as it is now.
    @discardableResult
    private func save() -> Bool {
        if queueUnread { readQueue() }
        // Still can't be read: the photos stay in memory for this run, and the next change tries again.
        guard !queueUnread else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let data = try JSONEncoder().encode(items)
            try data.write(to: folder.appendingPathComponent("queue.json"), options: .atomic)
            return true
        } catch {
            ErrorReporter.shared.report(error, source: "StopPhotoUploads.save queue")
            return false
        }
    }
}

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

    fileprivate static let kBlocked = "sb.blocked"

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

    /// Settings > Privacy > "Link my nights with friends automatically" (`users.auto_link_nights`,
    /// default on) for account `uid`. Nil while the server has no such column yet.
    /// #292 N4: only sent while `uid` is the account signed in, and it asks for that account's
    /// own row by id, so an answer is never another account's. No row back (not this session's
    /// to read) is a failure, not the default.
    func fetchAutoLinkNights(for uid: String) async throws -> Bool? {
        guard !uid.isEmpty, isStillSignedIn(as: uid) else { throw Err.api("Signed in as someone else.") }
        do {
            let data = try await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "auto_link_nights"])
            struct Row: Decodable { let auto_link_nights: Bool? }
            guard let row = try decode([Row].self, data).first else { throw Err.api("Couldn't load that.") }
            return row.auto_link_nights ?? true
        } catch let error as Err where error.isMissingColumn {
            return nil
        }
    }

    /// Switches automatic linking for account `uid`, and returns the value the server ended on.
    /// Only sent while `uid` is the account signed in (#292 N4); only your own row can change (RLS).
    func setAutoLinkNights(_ on: Bool, for uid: String) async throws -> Bool {
        guard !uid.isEmpty, isStillSignedIn(as: uid) else { throw Err.api("Signed in as someone else.") }
        let data = try await call("/rest/v1/users", method: "PATCH",
                                  params: ["id": "eq.\(uid)", "select": "auto_link_nights"],
                                  body: ["auto_link_nights": on], prefer: "return=representation")
        struct Row: Decodable { let auto_link_nights: Bool? }
        guard let saved = try decode([Row].self, data).first?.auto_link_nights else {
            throw Err.api("Couldn't save that. Try again.")
        }
        return saved
    }
}

// MARK: - Friend leaderboard
//
// Reads only: the people the signed-in user follows, and those people's nights. Both are
// rows the feed already reads, so there is no SQL for this. See docs/leaderboards.md.

// `SBLeaderboardNight` (the parts of a `nights` row the leaderboard counts) lives in
// LoreCore (Leaderboard.swift).

extension SupabaseAPI {
    /// Rows asked for per request. The server may hand back fewer than this even when there
    /// are more, so paging stops on an empty page and never on a short one.
    static let leaderboardPageSize = 1000
    /// Stops a loop if the server keeps answering. Far more nights than a circle of friends has.
    private static let leaderboardMaxPages = 100

    /// Names and avatars for these accounts. An id with no readable account is left out.
    func fetchLeaderboardProfiles(ids: [String]) async throws -> [SBFriend] {
        var out: [SBFriend] = []
        for chunk in chunked(ids, size: 100) {
            let params = ["id": "in.(\(chunk.joined(separator: ",")))",
                          "select": "id,username,display_name,avatar_url"]
            do {
                out += try decode([SBFriend].self, try await call("/rest/v1/public_profiles", params: params))
            } catch let error where isFeedSchemaError(error) {
                // No `public_profiles` view: a database from before the RLS migration, where
                // `users` still answers for everyone.
                out += try decode([SBFriend].self, try await call("/rest/v1/users", params: params))
            }
        }
        return SupabaseAPI.removingBlocked(out, blocked: blockedIds, id: { $0.id })
    }

    /// Every night logged by `userIds`, as owner, score and date. Callers pass the signed-in
    /// user and the people they follow; the filter names those ids, so no one else's night
    /// can come back even on a database with no row level security. The board then keeps
    /// this month's nights (`Leaderboard.nights(_:inMonthOf:)`).
    func fetchLeaderboardNights(userIds: [String]) async throws -> [SBLeaderboardNight] {
        guard isLoggedIn else { return [] }
        var rows: [SBLeaderboardNight] = []
        // Counted across every chunk, so the cap is on the whole load, not per 100 people.
        var pages = 0
        for chunk in chunked(userIds, size: 100) {
            // Pages by id, not by offset, so a night logged mid-load can't shift a row
            // onto two pages or off both.
            var after: String? = nil
            while true {
                var params = [
                    "user_id": "in.(\(chunk.joined(separator: ",")))",
                    "select": "id,user_id,score,date",
                    "order": "id.asc",
                    "limit": "\(SupabaseAPI.leaderboardPageSize)",
                ]
                if let after { params["id"] = "gt.\(after)" }
                let page = try decode([SBLeaderboardNight].self,
                                      try await call("/rest/v1/nights", params: params))
                guard let last = page.last?.id, last != after else { break }
                // Better no board than one that quietly stopped counting. This is only reached
                // with a non-empty page in hand, so a load of exactly the cap still finishes.
                guard pages < SupabaseAPI.leaderboardMaxPages else {
                    throw Err.api("Couldn't load the leaderboard. Try again.")
                }
                rows += page
                after = last
                pages += 1
            }
        }
        return rows
    }
}

/// `nights?select=visibility`: "public" or "private" (#132).
struct SBNightVisibility: Decodable, Equatable {
    let visibility: String
    var isPrivate: Bool { visibility == "private" }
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

// MARK: - Badges

/// One `my_badge_progress()` row. The server sends `tier` 0 below Bronze and
/// `next_threshold` null at Diamond.
struct SBBadgeProgress: Decodable, Equatable {
    let kind: String
    let value: Int?
    let tier: Int?
    let nextThreshold: Int?
    enum CodingKeys: String, CodingKey {
        case kind, value, tier
        case nextThreshold = "next_threshold"
    }

    /// Nil for a kind this build doesn't know yet.
    var progress: BadgeProgress? {
        BadgeProgress(serverKind: kind, value: value ?? 0, tier: tier, nextThreshold: nextThreshold)
    }
}

extension SupabaseAPI {
    /// Recomputes the signed-in user's badges on the server. Cheap and idempotent: it catches
    /// anything the save triggers missed. Does nothing while the server has no badges function.
    func refreshMyBadges() async throws {
        guard isLoggedIn else { return }
        do {
            _ = try await call("/rest/v1/rpc/refresh_my_badges", method: "POST", body: [String: Any]())
        } catch let error as Err where error.isMissingFunction {
            return
        }
    }

    /// Live progress on every badge kind for the signed-in user. Kinds this build doesn't know
    /// are dropped. Empty while the server has no badges function.
    func fetchMyBadgeProgress() async throws -> [BadgeProgress] {
        guard isLoggedIn else { return [] }
        do {
            let data = try await call("/rest/v1/rpc/my_badge_progress", method: "POST", body: [String: Any]())
            return try decode([SBBadgeProgress].self, data).compactMap { $0.progress }
        } catch let error as Err where error.isMissingFunction {
            return []
        }
    }
}

// MARK: - Explore v1 (behind `LaunchFlags.exploreTab`)

/// Your people's public posted nights for the Explore map, with who posted each.
struct ExploreNightsPage {
    let nights: [SBNight]
    /// `public_profiles` rows of the nights' owners, by lowercased id.
    let owners: [String: SBProfile]
}

extension SupabaseAPI {
    /// The most nights the map asks for at once (your people's newest).
    static let exploreNightsLimit = 200

    /// Public nights posted by people you follow, dated on or after `since` ("yyyy-MM-dd"),
    /// newest first, with their stops' places. Only `visibility = public`: RLS already hides
    /// private nights and private accounts you don't follow, and this asks for public ones on
    /// top. Blocked accounts are left out. Never anything live: only posted nights.
    func fetchExploreNights(since: String) async throws -> ExploreNightsPage {
        guard isLoggedIn else { return ExploreNightsPage(nights: [], owners: [:]) }
        let authors = try await fetchFollowedIds().filter { !isBlocked($0) }
        guard !authors.isEmpty else { return ExploreNightsPage(nights: [], owners: [:]) }
        let perf = PerfSignpost.begin("explore.nights")
        defer { PerfSignpost.end(perf) }
        var nights: [SBNight] = []
        // In parts, as the feed: several hundred people's ids made an address too long to send.
        let parts = chunked(authors, size: SupabaseAPI.maxAuthorsPerRequest)
        for part in parts {
            let data = try await call("/rest/v1/nights", params: [
                "user_id": "in.(\(part.joined(separator: ",")))",
                "visibility": "eq.public",
                "date": "gte.\(since)",
                "order": "date.desc,created_at.desc",
                "limit": "\(SupabaseAPI.exploreNightsLimit)",
                // `stops(*)` says which stops are someone's place (`place_kind`); the tags, who was there.
                "select": "id,user_id,title,person,date,score,created_at,rank_index,stops(*),night_tags(tagged_user_id)",
            ])
            nights += try decode([SBNight].self, data).filter { !isBlocked($0.userId) }
        }
        if parts.count > 1 {
            nights.sort { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }
            nights = Array(nights.prefix(SupabaseAPI.exploreNightsLimit))
        }
        // Without the names it isn't an answer: it would go over the nights the phone has kept.
        let owners = try await publicProfilesOrThrow(ids: nights.map { $0.userId.lowercased() })
        return ExploreNightsPage(nights: nights, owners: owners)
    }

    /// One page of the Activity inbox from `my_activity` (supabase/migrations/
    /// 20261214120000_my_activity.sql), newest first, older than `before` when given. Nil until
    /// that migration is applied (`Err.isMissingFunction`): Activity then shows its empty state.
    func fetchMyActivity(before: Date? = nil, limit: Int = ActivityInbox.pageSize) async throws -> ActivityPage? {
        guard isLoggedIn else { return ActivityPage(events: []) }
        var body: [String: Any] = ["p_limit": min(max(limit, 1), 100)]
        if let before {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            body["p_before"] = f.string(from: before)
        }
        do {
            let data = try await call("/rest/v1/rpc/my_activity", method: "POST", body: body)
            return try ActivityPage.decode(data).leavingOut { isBlocked($0.actorId) }
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// Explore's v2 layers (#240, docs/explore-v2-data.md): `popular_spots`, `heat_cells` and
    /// `hot_routes` around `center`, over the last month. Each returns no rows until its threshold
    /// is met, and any failure (offline, the function missing) is treated the same: an empty layer.
    func fetchExploreModules(center: ExploreCoordinate) async -> ExploreServerModules {
        guard isLoggedIn else { return .none }
        let c = ExploreServerRequest.coordinate(center)
        let w = ExploreServerRequest.window
        async let spots = rpcRows("popular_spots", ["p_lat": c.lat, "p_lng": c.lng, "p_limit": 12, "p_window": w],
                                  as: PopularSpotRow.self)
        async let heat = rpcRows("heat_cells", ["p_lat": c.lat, "p_lng": c.lng, "p_window": w,
                                                "p_radius_km": 10, "p_limit": 300], as: HeatCellRow.self)
        async let routes = rpcRows("hot_routes", ["p_lat": c.lat, "p_lng": c.lng, "p_window": w,
                                                  "p_radius_km": 10, "p_limit": 10], as: HotRouteRow.self)
        async let loved = fetchCityPulse(near: center)
        var modules = ExploreServerData.modules(spots: await spots, heat: await heat, routes: await routes)
        modules.loved = await loved
        return modules
    }

    /// "Loved this week" (`city_pulse`, supabase/migrations/20261228121000_venue_pages.sql). Asked with
    /// the middle of a neighborhood, rounded, never with where you are. Nil until there's enough behind
    /// it, and on any failure (offline, the function not on the server yet).
    private func fetchCityPulse(near center: ExploreCoordinate) async -> CityPulse? {
        guard let hood = CityPulse.neighborhood(near: center) else { return nil }
        let c = ExploreServerRequest.coordinate(hood.center)
        return CityPulse.make(await rpcRows("city_pulse", ["p_lat": c.lat, "p_lng": c.lng], as: PopularSpotRow.self), in: hood)
    }

    // MARK: Venue pages (supabase/migrations/20261228121000_venue_pages.sql)

    /// Every active venue. The phone finds the one a place is, so opening a place tells nobody which.
    /// None while the table isn't on the server.
    func fetchVenues() async throws -> [VenueInfo] {
        guard isLoggedIn else { return [] }
        do {
            let data = try await call("/rest/v1/venues", params: ["select": VenueInfo.columns, "order": "id", "limit": "500"])
            return ExploreServerData.rows(VenueInfo.self, from: data)
        } catch Err.missingTable {
            return []
        }
    }

    /// Where people go right before or after a venue. None until enough different people did.
    func fetchVenueGoesWith(_ venueId: String) async -> [PopularSpotRow] {
        guard isLoggedIn else { return [] }
        return await rpcRows("venue_goes_with", ["p_venue_id": venueId], as: PopularSpotRow.self)
    }

    /// Links that open a venue's own files, by their stored path.
    func resolveVenueFiles(_ paths: [String]) async -> [String: String] {
        await resolveSignedURLs(paths, bucket: VenueInfo.bucket)
    }

    /// The crowd's routes alone, for the feed's trending night: the same question, rounded the same way.
    func fetchCrowdRoutes(center: ExploreCoordinate) async -> [ExploreRoute] {
        guard isLoggedIn else { return [] }
        let c = ExploreServerRequest.coordinate(center)
        let rows = await rpcRows("hot_routes", ["p_lat": c.lat, "p_lng": c.lng, "p_window": ExploreServerRequest.window,
                                                "p_radius_km": 10, "p_limit": 10], as: HotRouteRow.self)
        return ExploreServerData.modules(spots: [], heat: [], routes: rows).crowdMapRoutes()
    }

    /// Deepvision's crowd and friends hints for a night's stops, by each stop's key: one call to
    /// `deepvision_signals` (supabase/migrations/20261219140000_deepvision_signals.sql) for the
    /// whole night. Asked while `LaunchFlags.deepvisionCrowd` is on (it is); off, nothing, without
    /// asking: the question carries where each stop was. Any failure (offline, slow, the function
    /// not on the server yet) is the same as no hints, so a guess never waits on it for long or
    /// fails for it.
    func fetchDeepvisionSignals(_ query: DeepvisionCrowdQuery) async -> [String: DeepvisionCrowd] {
        guard LaunchFlags.deepvisionCrowd, isLoggedIn, !query.stops.isEmpty else { return [:] }
        guard let data = try? await call("/rest/v1/rpc/deepvision_signals", method: "POST", body: query.body,
                                         timeout: 2) else { return [:] }
        return DeepvisionCrowd.decodingBatch(data)
    }

    /// Tells Lore's crowd data what the stops of a kept night turned out to be, when the person
    /// settled it: one call to `deepvision_feedback`
    /// (supabase/migrations/20261220120000_deepvision_feedback.sql), after the night is saved.
    /// Sent only while `LaunchFlags.deepvisionFeedback` is on (it is): it is a new kind of data
    /// on the server. Fire and forget: the answer isn't read, and any failure (offline, slow, the
    /// function not on the server yet) loses the feedback and nothing else.
    func sendDeepvisionFeedback(_ batch: DeepvisionFeedbackBatch) async {
        guard LaunchFlags.deepvisionFeedback, isLoggedIn, !batch.stops.isEmpty else { return }
        _ = try? await call("/rest/v1/rpc/deepvision_feedback", method: "POST", body: batch.body, timeout: 5)
    }

    /// Deepvision's closer look at one stop: the listed opening hours of its top places (three at
    /// most), from the deepvision-place-enrich Edge Function
    /// (supabase/functions/deepvision-place-enrich), which answers from a shared cache and asks
    /// Google Places only for what isn't in it, inside a monthly and a per-account daily budget.
    /// Returns the reply's bytes for `PlaceEnrichmentAnswer.decoding`. Throws when it isn't asked
    /// (`LaunchFlags.deepvisionPlaces` off, logged out: the question carries the places' names and
    /// pins) and on any failure (offline, slow, the function not deployed yet).
    ///
    /// Never call this directly: `DeepvisionPlaces.shared` (`SupabasePlaceEnrichmentProvider`) is
    /// the only caller. It decides whether a stop is worth asking about at all, asks once per stop,
    /// and stops asking once the server says the budget is spent. Waits `timeout` at most.
    func fetchPlaceEnrichment(_ query: PlaceEnrichmentQuery) async throws -> Data {
        guard LaunchFlags.deepvisionPlaces, isLoggedIn, !query.candidates.isEmpty else {
            throw Err.api("Place lookup isn't on.")
        }
        return try await call("/functions/v1/deepvision-place-enrich", method: "POST", body: query.body,
                              timeout: SupabasePlaceEnrichmentProvider.timeout)
    }

    /// One read-only RPC's rows, or none on any failure.
    private func rpcRows<T: Decodable>(_ name: String, _ body: [String: Any], as type: T.Type) async -> [T] {
        guard let data = try? await call("/rest/v1/rpc/\(name)", method: "POST", body: body) else { return [] }
        return ExploreServerData.rows(T.self, from: data)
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

// MARK: - City rank

extension SupabaseAPI {
    /// "Top x% in NYC" by nights logged (`my_city_rank()`). `.answered(nil)` when the server
    /// sends no bucket (under its minimum-users floor, or below the top half) or when signed out.
    /// `.failed` when there was no answer (offline, a timeout, an error reply, the function
    /// missing, or a body that isn't the RPC's JSON, like a captive portal's page), so Profile
    /// keeps the rank it last showed (`cityRankAfterLoad`).
    func fetchMyCityRank() async -> CityRankFetch {
        guard isLoggedIn else { return .answered(nil) }
        do {
            let data = try await call("/rest/v1/rpc/my_city_rank", method: "POST",
                                      body: [String: String]())
            return cityRankFetch(fromRPCBody: data)
        } catch {
            return .failed
        }
    }
}

// MARK: - A friend's profile: mutuals line and their Top x%
// (supabase/migrations/20261217231500_profile_mutuals_friend_city_rank.sql)

extension SupabaseAPI {
    /// Someone else's "Top x% in NYC" (`friend_city_rank(p_user)`): the tier `my_city_rank()`
    /// gives them. `.answered(nil)` when the server has none to show (they turned Anonymous trends
    /// off, you can open fewer than its minimum of their NYC nights, they are private and not
    /// followed, a block, or no tier), or when signed out. `.failed` when there was no answer
    /// (offline, an error, the function not on the server yet, or a body that isn't its JSON).
    func fetchFriendCityRank(userId id: String) async -> CityRankFetch {
        guard isLoggedIn, SupabaseAPI.isUUID(id) else { return .answered(nil) }
        do {
            let data = try await call("/rest/v1/rpc/friend_city_rank", method: "POST", body: ["p_user": id])
            return cityRankFetch(fromRPCBody: data)
        } catch {
            return .failed
        }
    }

    /// "You and Ben both go out with Jake": `profile_mutuals(p_user, p_limit)`. The server names
    /// only people you can see and counts only nights you can open. Nil when it returns null (your
    /// own profile, or one you can't see) or something that isn't the answer. Throws when the
    /// call fails (offline, or the function isn't on the server yet).
    func fetchProfileMutuals(userId id: String, limit: Int = 3) async throws -> ProfileMutuals? {
        guard isLoggedIn, SupabaseAPI.isUUID(id) else { return nil }
        if let me = userId, me.caseInsensitiveCompare(id) == .orderedSame { return nil }
        let body: [String: Any] = ["p_user": id, "p_limit": min(max(limit, 1), 10)]
        let data = try await call("/rest/v1/rpc/profile_mutuals", method: "POST", body: body)
        guard let answer = profileMutuals(fromRPCBody: data) else { return nil }
        // A block made on this phone may not have reached the server's answer yet.
        return answer.shown(me: userId, owner: id, excluded: { self.isBlocked($0) })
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

// MARK: - Profile v2 (behind `LaunchFlags.profileV2`)

/// A night's id, owner, title and date: the rows a tap on a circle line lists, and the dates
/// "You and Ben · 3 weekends in a row" counts. Row level security decides which come back.
struct SBNightBrief: Decodable, Identifiable, Equatable {
    let id: String
    let userId: String?
    let title: String
    /// Stored "yyyy-MM-dd".
    let date: String

    init(id: String, userId: String?, title: String, date: String) {
        self.id = id
        self.userId = userId
        self.title = title
        self.date = date
    }

    enum CodingKeys: String, CodingKey {
        case id, title, date
        case userId = "user_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userId = (try? c.decodeIfPresent(String.self, forKey: .userId)) ?? nil
        title = ((try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil) ?? ""
        date = ((try? c.decodeIfPresent(String.self, forKey: .date)) ?? nil) ?? ""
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

    /// Title and date of each of these nights, in the order asked for. Nights the caller can't
    /// read, and nights by someone they blocked, are left out.
    func fetchNightBriefs(ids: [String]) async throws -> [SBNightBrief] {
        let wanted = ids.filter(SupabaseAPI.isUUID)
        guard isLoggedIn, !wanted.isEmpty else { return [] }
        var out: [SBNightBrief] = []
        for chunk in chunked(wanted) {
            let data = try await call("/rest/v1/nights", params: [
                "id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,user_id,title,date"
            ])
            out += try decode([SBNightBrief].self, data)
        }
        var place: [String: Int] = [:]
        for (i, id) in wanted.enumerated() where place[id.lowercased()] == nil { place[id.lowercased()] = i }
        return out.filter { !isBlocked($0.userId) }
            .sorted { (place[$0.id.lowercased()] ?? .max) < (place[$1.id.lowercased()] ?? .max) }
    }
}

// MARK: - Profile v2 shelf (your #1 night and Lately)

extension SupabaseAPI {
    /// Whether your #1 night shows on your profile (`users.show_top_night`). Nil while the column
    /// isn't on the server (supabase/migrations/20261217160000_profile_shelf.sql not applied).
    func fetchTopNightShown() async throws -> Bool? {
        guard let uid = userId else { return nil }
        do {
            let data = try await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "show_top_night"])
            struct Row: Decodable { let show_top_night: Bool? }
            return try decode([Row].self, data).first?.show_top_night ?? true
        } catch let error as Err where error.isMissingColumn {
            return nil
        }
    }

    /// Shows or hides your #1 night (`PATCH users?id=eq.<me>`; row level security lets it touch
    /// only your own row). False when the server doesn't have the column yet: the phone keeps
    /// the choice, and nobody else sees a #1 card until the migration is applied.
    func setTopNightShown(_ shown: Bool) async throws -> Bool {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        do {
            _ = try await call("/rest/v1/users", method: "PATCH", params: ["id": "eq.\(uid)"],
                               body: ["show_top_night": shown], prefer: "return=minimal")
            return true
        } catch let error as Err where error.isMissingColumn {
            return false
        }
    }

    /// Someone's #1 night for their profile, from `profile_shelf(p_user)`: nil when they hide it,
    /// you can't see it, the server has no such function yet, or the answer can't be read. A
    /// friend's card only ever shows what the server vouched for.
    func fetchProfileTopNight(userId id: String) async -> ShelfTopNight? {
        guard isLoggedIn, SupabaseAPI.isUUID(id), !isBlocked(id),
              let data = try? await call("/rest/v1/rpc/profile_shelf", method: "POST", body: ["p_user": id])
        else { return nil }
        return shelfTopNight(fromRPCBody: data)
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
    private func fetchPlanJoiners(ids: [String]) async throws -> [SBFriend] {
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
