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
    /// When the night's last stop ended.
    var leftMinutes: Int? = nil
}

/// A friend tagged on a night. `id` is the tagged user's id.
struct FeedTaggedFriend: Identifiable {
    let id: String
    let username: String
    let avatarURL: String?
}

/// A night's tagged friends with the signed-in user (`me`) taken out, or put back at the end.
/// Their avatar comes with the next feed load.
func taggedFriends(_ tagged: [FeedTaggedFriend], me: String, username: String?, on: Bool) -> [FeedTaggedFriend] {
    let others = tagged.filter { $0.id.lowercased() != me.lowercased() }
    guard on else { return others }
    guard others.count == tagged.count else { return tagged }
    return others + [FeedTaggedFriend(id: me, username: username ?? "you", avatarURL: nil)]
}

struct FeedPost: Identifiable {
    let id: String
    let who: String
    let initials: String
    var avatarURL: String? = nil
    /// How long ago the night was posted ("2h").
    let when: String
    /// The night's own date ("Dec 5", or "Dec 5, 2025" for another year).
    var dateLabel: String? = nil
    /// The same date with the year ("Dec 5, 2026"), for the share card.
    var shareDateLabel: String? = nil
    let title: String
    let person: String
    let score: Double
    var stops: [FeedStop]
    var photoURLs: [String] = []
    /// The others' photos of the same night (`SharedNightPhotos`), the ones friends added to it among
    /// them. Shown after the night's own,
    /// and never its cover, on its share card or counted as its owner's.
    var friendPhotoURLs: [String] = []
    var tagged: [FeedTaggedFriend] = []
    let rankContext: String
    /// The server's comment count.
    var comments: Int
    /// The user id of the night's owner. `SBNight.toFeedPost()` sets it.
    var ownerId: String? = nil
    /// The night's stored date ("yyyy-MM-dd"), for "Rank it too".
    var nightDate: String? = nil
    /// When it was posted: a night logged after midnight is the evening before (`nightOfDate`).
    var postedAt: Date? = nil
    /// The Supabase night id. `SBNight.toFeedPost()` sets it.
    var nightId: String? = nil
    /// The server said this night of yours is Only me. Never set on anyone else's: nobody else gets one.
    var onlyMe = false
    /// Likes from Supabase. Kept on the post, not in the card, so they outlive
    /// any one card view.
    var likes: Int = 0
    var likedByMe: Bool = false
    /// The night's cover photo (`NightCover`): the one its owner chose, else the starred stop's
    /// first photo, else the first photo. Nil with no photos.
    var coverURL: String? = nil
    /// The photos its owner picked for the top of the night (`NightCover.picked`). Empty: none.
    var topPicks: [String] = []
    /// Where the night sits among its owner's nights (1 is their best), when known. The cover's
    /// chip shows "#1 · 9.6" for 1 to 3 (`FeedCoverChips`), and only the score otherwise or
    /// when it isn't known. Only the screenshot fixtures set it here; live cards get their rank from
    /// #358's `rankPosition` (`FriendRank`, from `rank_index`), which Launch 1.1 combines with this.
    var ownerRank: Int? = nil
    /// The owner's place for this night among their own nights (1 = their best), from
    /// `rank_index`. The feed's rank chip shows it only inside their top 10 (`FriendRank`).
    var rankPosition: Int? = nil
    /// Who reacted and with which star, newest first (`night_likes.kind`). No count.
    var reactions: [NightReaction] = []
    /// Your own reaction, nil for none.
    var myReaction: ReactionKind? = nil
    /// The owner put this night in their Hall of Fame (`nights.hall_of_fame_at`).
    var hallOfFame: Bool = false
    /// People who put their own side of this night in their Hall of Fame (`night_hall_of_fame`).
    var hallOfFamePeople: [HallOfFamePerson] = []
    /// "How was the night?", answered in the App Clip before Lore was here. On the night being ranked only.
    var knownTake: Bucket? = nil
    /// Its owner hasn't ranked it, so it has no score (`score` is 0 then).
    var isUnranked = false

    /// The score to show: none for a night nobody has ranked, never "0.0" (Noah, Dec 30 2026).
    var shownScore: Double? { isUnranked ? nil : score }
    /// Loved, Fine or Meh from that score.
    var shownBandLabel: String? { shownScore.map { bandForScore($0).label } }

    /// The reactions that show, newest first: nobody blocked, and yours as "You".
    var stars: [NightReaction] {
        Reactions.shown(reactions, viewerId: SupabaseAPI.shared.userId, blockedIds: SupabaseAPI.shared.blockedIds)
    }

    /// A night that exists on the server, so likes and comments can be saved against it.
    var isServerNight: Bool { ownerId != nil && SupabaseAPI.isServerNightId(id) }

    /// The night's photos to show: its own, cover first, then the others' from the same shared night.
    var photosCoverFirst: [String] {
        let own = ownPhotosCoverFirst
        return own + friendPhotoURLs.filter { !own.contains($0) }
    }

    /// The ones that take turns at the top of the night.
    var topPhotos: [String] { NightTurns.photos(photosCoverFirst, picked: topPicks) }

    /// Every photo its owner put on the night, each stop's in stop order then the whole-night ones,
    /// with the cover first.
    var ownPhotosCoverFirst: [String] {
        var all: [String] = []
        for stop in stops { all += stop.photoURLs }
        all += photoURLs
        return NightCover.leading(coverURL, in: all)
    }

    /// Its photos with ones just added to it (`fresh`), each once however its link is signed.
    func photos(with fresh: [String]) -> [String] {
        let shown = photosCoverFirst
        let known = Set(shown.compactMap { StorageObjectRef.path($0, bucket: "night-photos") })
        return shown + fresh.filter { !known.contains(StorageObjectRef.path($0, bucket: "night-photos") ?? "") }
    }

    /// "Dec 5 · 2h": the night's date, then how long ago it was posted.
    var dateLine: String {
        [dateLabel ?? "", when].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension Array where Element == String {
    /// Night photo links or paths without the ones these people (lowercased ids) added: a photo's path
    /// starts with who added it.
    mutating func removeNightPhotos(addedBy people: Set<String>) {
        removeAll { Self.isNightPhoto($0, addedBy: people) }
    }

    /// Who added these night photos (lowercased ids), each once, in the photos' order.
    var nightPhotoAdders: [String] {
        var seen = Set<String>()
        return compactMap(StorageObjectRef.nightPhotoAdder).filter { seen.insert($0).inserted }
    }

    func hasNightPhotos(addedBy people: Set<String>) -> Bool {
        !people.isEmpty && contains { Self.isNightPhoto($0, addedBy: people) }
    }

    private static func isNightPhoto(_ url: String, addedBy people: Set<String>) -> Bool {
        StorageObjectRef.path(url, bucket: "night-photos")?.split(separator: "/").first
            .map { people.contains($0.lowercased()) } ?? false
    }
}

extension Array where Element == FeedPost {
    /// Every photo link on these cards, stop photos and friends' included.
    var allPhotoURLs: [String] { flatMap { $0.stops.flatMap(\.photoURLs) + $0.photoURLs + $0.friendPhotoURLs } }

    /// Takes blocked people's photos off the shared nights they were on, straight away.
    mutating func removeFriendPhotos(addedBy blocked: Set<String>) {
        for i in indices where self[i].friendPhotoURLs.hasNightPhotos(addedBy: blocked) {
            self[i].friendPhotoURLs.removeNightPhotos(addedBy: blocked)
        }
    }

    func hasFriendPhotos(addedBy people: Set<String>) -> Bool {
        contains { $0.friendPhotoURLs.hasNightPhotos(addedBy: people) }
    }

    /// Swaps photo links for newly signed ones, the cover's with them, and takes off photos
    /// Storage won't sign any more. Links it wasn't asked about stay, so cards that arrived while
    /// the links were being signed are left alone.
    mutating func replacePhotoURLs(_ links: SignedPhotoLinks) {
        for i in indices {
            self[i].photoURLs = links.links(for: self[i].photoURLs)
            self[i].friendPhotoURLs = links.links(for: self[i].friendPhotoURLs)
            // The cover is found among the photos by its link, so it has to move with them.
            self[i].coverURL = self[i].coverURL.flatMap { links.link(for: $0) }
            self[i].topPicks = links.links(for: self[i].topPicks)
            for s in self[i].stops.indices {
                self[i].stops[s].photoURLs = links.links(for: self[i].stops[s].photoURLs)
            }
        }
    }
}

let ACTIVITY_TYPES = ["Concert", "Sporting event", "Comedy", "Theater", "Movie", "Museum", "Arcade", "Outdoors"]

// MARK: - Supabase → FeedPost conversion

extension SBNight {
    func toFeedPost(now: Date = Date()) -> FeedPost {
        let sc = score ?? 0
        let sorted = (stops ?? []).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
        let photos = nightPhotos ?? []
        let feedStops = sorted.map { s in
            FeedStop(name: s.name,
                     category: Category(rawValue: s.category) ?? .other,
                     subtype: s.subtype, highlight: s.highlight, repeatCount: 1,
                     timeMinutes: s.timeMinutes,
                     photoURLs: photos.filter { $0.stopId != nil && $0.stopId == s.id }.map { $0.url },
                     area: s.area, latitude: s.latitude, longitude: s.longitude, leftMinutes: s.shownLeft)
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
        // Photos are oldest first (the feed orders the embed by created_at).
        let refs = photos.map { NightPhotoRef(id: $0.id, url: $0.url, stopId: $0.stopId) }
        let cover = NightCover.cover(in: refs, chosen: coverPhotoId,
                                     starredStopIds: sorted.filter(\.highlight).compactMap(\.id))
        var post = FeedPost(id: id, who: who, initials: initial,
                        avatarURL: users?.avatarUrl,
                        when: timeAgo(createdAt), dateLabel: formatNightDate(date, now: now), shareDateLabel: formatShareCardDate(date),
                        title: title, person: person,
                        score: sc, stops: feedStops, photoURLs: nightLevel,
                        tagged: tagged,
                        rankContext: rankCtx,
                        comments: 0, ownerId: userId, nightDate: date, nightId: id)
        post.isUnranked = score == nil
        post.coverURL = cover?.url
        post.topPicks = NightCover.picked(in: refs, chosen: coverPhotoId, picks: topPhotoIds).map(\.url)
        post.friendPhotoURLs = friendPhotoURLs
        post.postedAt = ActivityEvent.parseTimestamp(createdAt)
        post.rankPosition = FriendRank.position(rankIndex: rankIndex)
        post.onlyMe = visibility == "private"
        return post
    }
}
