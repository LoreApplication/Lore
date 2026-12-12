import SwiftUI
import LoreCore

struct FeedStop {
    let name: String
    let category: Category
    let subtype: String?
    let highlight: Bool
    let repeatCount: Int
    var timeMinutes: Int? = nil
    /// Photos tied to this stop (needs night_photos.stop_id; empty until that column exists).
    var photoURLs: [String] = []
    /// From the feed's `stops(*)`. Nil for old stops and names MapKit never resolved.
    /// "Rank it too" copies these, so the copy's stops show on your map.
    var area: String? = nil
    var latitude: Double? = nil
    var longitude: Double? = nil
}

/// A friend tagged on a night. `id` is the tagged user's id.
struct FeedTaggedFriend: Identifiable {
    let id: String
    let username: String
    let avatarURL: String?
}

struct FeedPost: Identifiable {
    let id: String
    let who: String
    let initials: String
    var avatarURL: String? = nil
    /// How long ago the night was posted ("2h").
    let when: String
    /// The night's own date ("Dec 5").
    var dateLabel: String? = nil
    /// The same date with the year ("Dec 5, 2026"), for the share card.
    var shareDateLabel: String? = nil
    let title: String
    let person: String
    let score: Double
    var stops: [FeedStop]
    var photoURLs: [String] = []
    var tagged: [FeedTaggedFriend] = []
    let rankContext: String
    /// The server's comment count.
    var comments: Int
    /// The user id of the night's owner. `SBNight.toFeedPost()` sets it.
    var ownerId: String? = nil
    /// The night's stored date ("yyyy-MM-dd"), for "Rank it too".
    var nightDate: String? = nil
    /// The Supabase night id. `SBNight.toFeedPost()` sets it.
    var nightId: String? = nil
    /// Likes from Supabase. Kept on the post, not in the card, so they outlive
    /// any one card view.
    var likes: Int = 0
    var likedByMe: Bool = false

    /// A night that exists on the server, so likes and comments can be saved against it.
    var isServerNight: Bool { ownerId != nil && SupabaseAPI.isServerNightId(id) }

    /// "Dec 5 · 2h": the night's date, then how long ago it was posted.
    var dateLine: String {
        [dateLabel ?? "", when].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension Array where Element == FeedPost {
    /// Every photo link on these cards, stop photos included.
    var allPhotoURLs: [String] { flatMap { $0.stops.flatMap(\.photoURLs) + $0.photoURLs } }

    /// Swaps photo links for newly signed ones (old link -> new link). Links not in `fresh` stay,
    /// so cards that arrived while the links were being signed are left alone.
    mutating func replacePhotoURLs(_ fresh: [String: String]) {
        for i in indices {
            self[i].photoURLs = self[i].photoURLs.map { fresh[$0] ?? $0 }
            for s in self[i].stops.indices {
                self[i].stops[s].photoURLs = self[i].stops[s].photoURLs.map { fresh[$0] ?? $0 }
            }
        }
    }
}

let ACTIVITY_TYPES = ["Concert", "Sporting event", "Comedy", "Theater", "Movie", "Museum", "Arcade", "Outdoors"]

// MARK: - Supabase → FeedPost conversion

extension SBNight {
    func toFeedPost() -> FeedPost {
        let sc = score ?? 0
        let sorted = (stops ?? []).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
        let photos = nightPhotos ?? []
        let feedStops = sorted.map { s in
            FeedStop(name: s.name,
                     category: Category(rawValue: s.category) ?? .other,
                     subtype: s.subtype, highlight: s.highlight, repeatCount: 1,
                     timeMinutes: s.timeMinutes,
                     photoURLs: photos.filter { $0.stopId != nil && $0.stopId == s.id }.map { $0.url },
                     area: s.area, latitude: s.latitude, longitude: s.longitude)
        }
        // The night strip keeps photos with no stop (old rows, or no stop_id in the select).
        let stopIds = Set(sorted.compactMap { $0.id })
        let nightLevel = photos.filter { p in p.stopId.map { !stopIds.contains($0) } ?? true }.map { $0.url }
        let who = users?.username ?? "someone"
        let initial = String(who.prefix(1)).uppercased()
        let rankCtx = sc >= 9 ? "a standout night" : sc >= 7 ? "a great night" : sc >= 5 ? "a solid night" : "a rough one"
        var seenTagged = Set<String>()
        let tagged: [FeedTaggedFriend] = (nightTags ?? []).compactMap { tag in
            guard let user = tag.tagged, let userId = tag.taggedUserId,
                  seenTagged.insert(userId).inserted else { return nil }
            return FeedTaggedFriend(id: userId, username: user.username, avatarURL: user.avatarUrl)
        }
        return FeedPost(id: id, who: who, initials: initial,
                        avatarURL: users?.avatarUrl,
                        when: timeAgo(createdAt), dateLabel: formatDateLabel(date), shareDateLabel: formatShareCardDate(date),
                        title: title, person: person,
                        score: sc, stops: feedStops, photoURLs: nightLevel,
                        tagged: tagged,
                        rankContext: rankCtx,
                        comments: 0, ownerId: userId, nightDate: date, nightId: id)
    }
}
