import Foundation
import LoreCore

// Rows of nights, stops and photos as the server sends them.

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
