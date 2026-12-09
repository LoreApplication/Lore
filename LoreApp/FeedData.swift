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

enum ReactionKind: String, CaseIterable {
    case tryIt = "Need to try this"
    case overrated = "Overrated"
    case saving = "Saving for date night"
    var icon: String {
        switch self {
        case .tryIt: return "bookmark"
        case .overrated: return "hand.thumbsdown"
        case .saving: return "heart"
        }
    }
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
    /// The night's own date ("Dec 5"). Sample posts don't have one.
    var dateLabel: String? = nil
    let title: String
    let person: String
    let score: Double
    let stops: [FeedStop]
    var photoURLs: [String] = []
    var tagged: [FeedTaggedFriend] = []
    let rankContext: String
    let streak: String?
    var reactions: [ReactionKind: Int]
    /// Which reactions this user has tapped. Kept on the post because feed cards are
    /// built lazily, and a card's own state doesn't survive scrolling out of view.
    var pickedReactions: Set<ReactionKind> = []
    /// Sample data on sample posts; the server's count on a real night.
    var comments: Int
    let isThrowback: Bool
    /// The user id of the night's owner. Only `SBNight.toFeedPost()` sets it;
    /// sample posts in `FEED` leave it nil.
    var ownerId: String? = nil
    /// The Supabase night id. Only `SBNight.toFeedPost()` sets it; sample cards in
    /// `FEED` leave it nil, so saving one never sends a night id.
    /// The night's stored date ("yyyy-MM-dd"), for "Rank it too". Only real nights have one.
    var nightDate: String? = nil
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

let FEED: [FeedPost] = [
    FeedPost(id: "f1", who: "Priya", initials: "P", when: "2h",
             title: "Tacos, then the Mission rooftop", person: "Devin", score: 8.6,
             stops: [FeedStop(name: "La Taqueria", category: .dinner, subtype: nil, highlight: false, repeatCount: 1),
                     FeedStop(name: "El Techo", category: .drinks, subtype: nil, highlight: true, repeatCount: 4)],
             rankContext: "her 3rd best night ever",
             streak: "4-night streak with Devin",
             reactions: [.tryIt: 4, .saving: 2], comments: 2, isThrowback: false),
    FeedPost(id: "f2", who: "Maya", initials: "M", when: "5h",
             title: "Warriors game & late noodles", person: "Alex", score: 9.1,
             stops: [FeedStop(name: "Chase Center", category: .activity, subtype: "Sporting event", highlight: true, repeatCount: 2),
                     FeedStop(name: "Mensho", category: .dinner, subtype: nil, highlight: false, repeatCount: 1)],
             rankContext: "just became her #2 of all time",
             streak: nil,
             reactions: [.tryIt: 9, .saving: 3], comments: 4, isThrowback: false),
    FeedPost(id: "f3", who: "Sam", initials: "S", when: "Yesterday",
             title: "Comedy night that fell flat", person: "Riley", score: 4.2,
             stops: [FeedStop(name: "Cobb's Comedy", category: .activity, subtype: "Comedy", highlight: false, repeatCount: 1),
                     FeedStop(name: "Rye", category: .drinks, subtype: nil, highlight: false, repeatCount: 1)],
             rankContext: "his 2nd worst night this year",
             streak: nil,
             reactions: [.overrated: 5], comments: 5, isThrowback: false),
    FeedPost(id: "f4", who: "Jordan", initials: "J", when: "2d",
             title: "Slow morning, long walk", person: "Casey", score: 7.4,
             stops: [FeedStop(name: "Reveille", category: .coffee, subtype: nil, highlight: false, repeatCount: 1),
                     FeedStop(name: "Lands End", category: .activity, subtype: "Outdoors", highlight: true, repeatCount: 3)],
             rankContext: "right in the middle of her pack",
             streak: "3rd night out this month",
             reactions: [.tryIt: 2], comments: 1, isThrowback: false),
    FeedPost(id: "f5", who: "Maya", initials: "M", when: "1 year ago",
             title: "Rooftop & ramen", person: "Sam", score: 9.4,
             stops: [FeedStop(name: "Ippudo", category: .dinner, subtype: "Ramen", highlight: false, repeatCount: 2),
                     FeedStop(name: "Westlight", category: .drinks, subtype: nil, highlight: true, repeatCount: 5)],
             rankContext: "still her #1 of all time",
             streak: nil,
             reactions: [.saving: 6], comments: 3, isThrowback: true),
]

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
                        when: timeAgo(createdAt), dateLabel: formatDateLabel(date),
                        title: title, person: person,
                        score: sc, stops: feedStops, photoURLs: nightLevel,
                        tagged: tagged,
                        rankContext: rankCtx,
                        streak: nil, reactions: [:], comments: 0, isThrowback: false,
                        ownerId: userId, nightDate: date, nightId: id)
    }
}
