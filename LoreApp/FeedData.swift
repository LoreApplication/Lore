import SwiftUI

struct FeedStop {
    let name: String
    let category: Category
    let subtype: String?
    let highlight: Bool
    let repeatCount: Int
    var timeMinutes: Int? = nil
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

struct FeedPost: Identifiable {
    let id: String
    let who: String
    let initials: String
    let color: Color
    let when: String
    let title: String
    let person: String
    let score: Double
    let stops: [FeedStop]
    var photoURLs: [String] = []
    let rankContext: String
    let streak: String?
    var reactions: [ReactionKind: Int]
    /// Sample data on sample posts; the server's count on a real night.
    var comments: Int
    let isThrowback: Bool
    /// The user id of the night's owner. Only `SBNight.toFeedPost()` sets it;
    /// sample posts in `FEED` leave it nil.
    var ownerId: String? = nil
    /// Likes from Supabase. Kept on the post, not in the card, so they outlive
    /// any one card view.
    var likes: Int = 0
    var likedByMe: Bool = false

    /// A night that exists on the server, so likes and comments can be saved against it.
    var isServerNight: Bool { ownerId != nil && SupabaseAPI.isServerNightId(id) }
}

let FEED: [FeedPost] = [
    FeedPost(id: "f1", who: "Priya", initials: "P", color: Color(hex: "3E6B89"), when: "2h",
             title: "Tacos, then the Mission rooftop", person: "Devin", score: 8.6,
             stops: [FeedStop(name: "La Taqueria", category: .dinner, subtype: nil, highlight: false, repeatCount: 1),
                     FeedStop(name: "El Techo", category: .drinks, subtype: nil, highlight: true, repeatCount: 4)],
             rankContext: "her 3rd best night ever",
             streak: "4-night streak with Devin",
             reactions: [.tryIt: 4, .saving: 2], comments: 2, isThrowback: false),
    FeedPost(id: "f2", who: "Maya", initials: "M", color: Theme.rose, when: "5h",
             title: "Warriors game & late noodles", person: "Alex", score: 9.1,
             stops: [FeedStop(name: "Chase Center", category: .activity, subtype: "Sporting event", highlight: true, repeatCount: 2),
                     FeedStop(name: "Mensho", category: .dinner, subtype: nil, highlight: false, repeatCount: 1)],
             rankContext: "just became her #2 of all time",
             streak: nil,
             reactions: [.tryIt: 9, .saving: 3], comments: 4, isThrowback: false),
    FeedPost(id: "f3", who: "Sam", initials: "S", color: Color(hex: "9A6A2E"), when: "Yesterday",
             title: "Comedy night that fell flat", person: "Riley", score: 4.2,
             stops: [FeedStop(name: "Cobb's Comedy", category: .activity, subtype: "Comedy", highlight: false, repeatCount: 1),
                     FeedStop(name: "Rye", category: .drinks, subtype: nil, highlight: false, repeatCount: 1)],
             rankContext: "his 2nd worst night this year",
             streak: nil,
             reactions: [.overrated: 5], comments: 5, isThrowback: false),
    FeedPost(id: "f4", who: "Jordan", initials: "J", color: Color(hex: "5B7A55"), when: "2d",
             title: "Slow morning, long walk", person: "Casey", score: 7.4,
             stops: [FeedStop(name: "Reveille", category: .coffee, subtype: nil, highlight: false, repeatCount: 1),
                     FeedStop(name: "Lands End", category: .activity, subtype: "Outdoors", highlight: true, repeatCount: 3)],
             rankContext: "right in the middle of her pack",
             streak: "3rd night out this month",
             reactions: [.tryIt: 2], comments: 1, isThrowback: false),
    FeedPost(id: "f5", who: "Maya", initials: "M", color: Theme.rose, when: "1 year ago",
             title: "Rooftop & ramen", person: "Sam", score: 9.4,
             stops: [FeedStop(name: "Ippudo", category: .dinner, subtype: "Ramen", highlight: false, repeatCount: 2),
                     FeedStop(name: "Westlight", category: .drinks, subtype: nil, highlight: true, repeatCount: 5)],
             rankContext: "still her #1 of all time",
             streak: nil,
             reactions: [.saving: 6], comments: 3, isThrowback: true),
]

let ACTIVITY_TYPES = ["Concert", "Sporting event", "Comedy", "Theater", "Movie", "Museum", "Arcade", "Outdoors"]

// MARK: - Supabase → FeedPost conversion

private let avatarColors: [Color] = [
    Color(hex: "3E6B89"), Color(hex: "9A6A2E"), Color(hex: "5B7A55"),
    Color(hex: "7A4F6D"), Color(hex: "2E6B5B"), Color(hex: "8B4513")
]

extension SBNight {
    func toFeedPost() -> FeedPost {
        let sc = score ?? 0
        let sorted = (stops ?? []).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
        let feedStops = sorted.map { s in
            FeedStop(name: s.name,
                     category: Category(rawValue: s.category) ?? .other,
                     subtype: s.subtype, highlight: s.highlight, repeatCount: 1,
                     timeMinutes: s.timeMinutes)
        }
        let who = users?.username ?? "someone"
        let initial = String(who.prefix(1)).uppercased()
        let color = avatarColors[abs(who.hashValue) % avatarColors.count]
        let rankCtx = sc >= 9 ? "a standout night" : sc >= 7 ? "a great night" : sc >= 5 ? "a solid night" : "a rough one"
        return FeedPost(id: id, who: who, initials: initial, color: color,
                        when: timeAgo(createdAt), title: title, person: person,
                        score: sc, stops: feedStops, photoURLs: (nightPhotos ?? []).map { $0.url },
                        rankContext: rankCtx,
                        streak: nil, reactions: [:], comments: 0, isThrowback: false,
                        ownerId: userId)
    }
}
