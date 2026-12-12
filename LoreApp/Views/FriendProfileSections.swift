import SwiftUI
import MapKit
import LoreCore

// A friend's profile under its header (approved redesign, Dec 12): the Together card, their #1
// night, then Nights | Spots | Map. A private account you don't follow shows a frosted #1 and
// grey cards; someone with no nights shows the empty #1 frame and "Log a night with <name> →".

/// A friend profile's profile and nights, given up front (DEBUG screenshot screens). Nothing loads.
struct FriendProfileFixture {
    let profile: SBFriendProfile
    var nights: [SBNight] = []
    var moreToLoad: Bool = false
}

private struct CloseFriendProfileKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    /// Closes the friend profile sheet this view is in, so the add flow or a comparison can
    /// come up from the main screen (SwiftUI can't present those over the sheet).
    var closeFriendProfile: (() -> Void)? {
        get { self[CloseFriendProfileKey.self] }
        set { self[CloseFriendProfileKey.self] = newValue }
    }
}

/// "Lee" from "Lee Tran"; the username when there's no name.
func profileFirstName(_ shown: String) -> String {
    let first = shown.split(separator: " ").first.map(String.init) ?? shown
    return first.isEmpty ? shown : first
}

/// Runs `action` once the friend profile sheet has closed (or straight away outside one).
func afterClosingFriendProfile(_ close: (() -> Void)?, _ action: @escaping () -> Void) {
    guard let close else { action(); return }
    close()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: action)
}

// MARK: - Their best night

/// Their best loaded night: the hero.
func friendBestPost(_ posts: [FeedPost]) -> FeedPost? {
    // `max` keeps the last of equal scores; the list is newest first, so prefer the newest.
    posts.enumerated().max { a, b in
        a.element.score != b.element.score ? a.element.score < b.element.score : a.offset > b.offset
    }?.element
}

/// A friend's night with its place among their loaded nights.
struct RankedFriendPost: Identifiable {
    let rank: Int
    let post: FeedPost
    var id: String { post.id }
}

/// Their loaded nights, best first (newest first between equal scores), with each one's place.
func friendRankedPosts(_ posts: [FeedPost]) -> [RankedFriendPost] {
    let sorted = posts.enumerated().sorted { a, b in
        a.element.score != b.element.score ? a.element.score > b.element.score : a.offset < b.offset
    }
    return sorted.enumerated().map { i, item in RankedFriendPost(rank: i + 1, post: item.element) }
}

// MARK: - Top: Together and the #1

struct FriendProfileTop: View {
    @ObservedObject var model: FriendProfileModel
    let showScores: Bool
    @ObservedObject private var snapshot = MyNightsSnapshot.shared
    @Environment(\.togetherStats) private var provider
    @Environment(\.closeFriendProfile) private var closeProfile
    @State private var together: TogetherStats = .none

    private var name: String { profileFirstName(model.shownName) }

    /// Changes whenever the numbers could: their nights loading, your library changing, a follow.
    private var togetherKey: String {
        "\(model.userId)|\(model.posts.count)|\(model.canSeeNights)|\(snapshot.db.evenings.count)|\(snapshot.db.nightTags.count)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            if !model.isMe {
                togetherSection
            }
            if !model.canSeeNights {
                LockedHero(name: name, requested: model.state == .requested)
                SkeletonNightCard()
                SkeletonNightCard()
            } else if let best = friendBestPost(model.posts) {
                NightHero(content: .friend(best, scoresVisible: showScores,
                                           total: model.moreToLoad ? nil : model.posts.count))
            } else {
                HeroPlaceholder(kind: .friend(name: name)) {
                    let request = LogNightWithRouter.Request(friendId: model.userId, name: name)
                    afterClosingFriendProfile(closeProfile) { LogNightWithRouter.shared.request = request }
                }
                if together.nightsTogether == 0 && !model.isMe {
                    TagFriendCard(name: name)
                }
            }
        }
        .task(id: togetherKey) {
            guard !model.isMe else { return }
            let request = TogetherRequest(friendId: model.userId, myId: snapshot.me, myLibrary: snapshot.db,
                                          rankedCopies: RankedCopies.all, theirNights: model.nights,
                                          canSeeTheirNights: model.canSeeNights)
            let stats = await provider.stats(request)
            guard !Task.isCancelled else { return }
            together = stats
        }
    }

    @ViewBuilder private var togetherSection: some View {
        let locked = !model.canSeeNights
        if together.showsCard {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                TogetherCard(stats: together,
                             me: (initial: myInitial, avatarURL: nil),
                             them: (initial: model.initial, avatarURL: model.avatarURL),
                             tasteLocked: locked)
                if let caption = togetherCaption(locked: locked) {
                    Text(caption)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Your initial, for your half of the avatar pair.
    private var myInitial: String { snapshot.initial ?? "Y" }

    /// Under the card: what you both loved, or, behind a private account, the night you tagged
    /// them on and when the taste match shows.
    private func togetherCaption(locked: Bool) -> String? {
        if locked {
            let friend = model.userId.lowercased()
            let tagged = snapshot.db.eveningRank.compactMap { snapshot.db.evenings[$0] }.first { ev in
                (snapshot.db.nightTags[ev.id] ?? []).contains { $0.friend.id.lowercased() == friend }
            }
            guard let tagged else { return "Taste match shows once \(name) accepts." }
            return "You tagged \(name) in “\(tagged.title)”. Taste match shows once they accept."
        }
        return bothLovedLine(together.taste?.bothLoved ?? [])
    }
}

// MARK: - Tabs

struct FriendNightsTabContent: View {
    @ObservedObject var model: FriendProfileModel
    let tab: ProfileTab
    let showScores: Bool

    var body: some View {
        Group {
            switch tab {
            case .nights: nightsList
            case .spots: FriendSpotsList(spots: friendSpots(model.nights), showScores: showScores)
            case .map, .stats: FriendPlacesMap(nights: model.nights)
            }
        }
        .padding(.horizontal, 18).padding(.top, Theme.spaceMD).padding(.bottom, Theme.spaceXL)
    }

    private var nightsList: some View {
        let best = friendBestPost(model.posts)?.id
        let ranked = friendRankedPosts(model.posts).filter { $0.post.id != best }
        return LazyVStack(alignment: .leading, spacing: Theme.spaceMD) {
            ForEach(ranked) { item in
                FriendNightCard(post: model.binding(for: item.post), rank: item.rank, showScores: showScores)
                    .onAppear {
                        if item.post.id == ranked.last?.post.id { model.loadMore() }
                    }
            }
            if model.loadingMore {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceSM)
            } else if model.loadMoreFailed {
                Button("Couldn't load more nights. Tap to retry.") { model.loadMore() }
                    .font(Theme.caption)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, Theme.spaceSM)
            }
        }
    }
}

/// A friend's night, restyled like your own. A night you were tagged on ends with "You were
/// there · Rank it too →", or "You ranked it #2 · 9.1 · Compare your ranks →" once you have.
struct FriendNightCard: View {
    @Binding var post: FeedPost
    let rank: Int
    let showScores: Bool
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    @ObservedObject private var snapshot = MyNightsSnapshot.shared
    @Environment(\.closeFriendProfile) private var closeProfile
    @State private var showCompare = false

    var body: some View {
        var photos: [String] = []
        for stop in post.stops { photos += stop.photoURLs }
        photos += post.photoURLs
        return NightCardLayout(
            rank: rank, title: post.title, person: post.person, dateLabel: post.dateLabel ?? "",
            tagged: post.tagged.map { SBFriend(id: $0.id, username: $0.username, displayName: nil, avatarUrl: $0.avatarURL) },
            start: post.stops.first?.timeMinutes,
            stops: post.stops.map { RouteStop(name: keepingNumbersWithLabels($0.name), starred: $0.highlight) },
            stub: ScorePillContent(score: post.score, band: bandForScore(post.score), hidden: !showScores),
            photoURLs: photos
        ) {
            if let source = taggedSourceId {
                TaggedStripView(strip: strip(source: source)) {
                    if RankedCopies.copy(of: source) != nil {
                        showCompare = true
                    } else {
                        let request = post
                        afterClosingFriendProfile(closeProfile) { RankTooRouter.shared.request = request }
                    }
                }
            } else {
                NightCardFooter(rank: rank, likes: post.likes, comments: post.comments) {
                    SaveToListButton(draft: .night(post))
                }
            }
        }
        .sheet(isPresented: $showCompare) {
            CompareView(sourceNightId: post.nightId ?? "", title: post.title,
                        dateLabel: post.dateLabel ?? "", isPresented: $showCompare)
        }
    }

    /// The night's id when you were tagged on it.
    private var taggedSourceId: String? {
        guard let nightId = post.nightId, let me = snapshot.me?.lowercased(),
              post.ownerId?.lowercased() != me,
              post.tagged.contains(where: { $0.id.lowercased() == me }) else { return nil }
        return nightId
    }

    private func strip(source: String) -> TaggedNightStrip {
        let copy = RankedCopies.copy(of: source)
        let db = snapshot.db
        let score = copy.flatMap { id in
            db.evenings.keys.first { $0.lowercased() == id.lowercased() }.flatMap { eveningScoresFor(db)[$0] }
        }
        return taggedNightStrip(copyId: copy, rankedIds: db.eveningRank, score: score, scoresVisible: showScores)
    }
}

/// The wash-coloured strip at the bottom of a night you were tagged on.
struct TaggedStripView: View {
    let strip: TaggedNightStrip
    let action: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceSM) {
                lead
                Spacer(minLength: Theme.spaceSM)
                button
            }
            VStack(alignment: .leading, spacing: 0) {
                lead
                button
            }
        }
        .padding(.horizontal, Theme.spaceMD).padding(.top, Theme.spaceXS)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentWash)
        .padding(.horizontal, -Theme.spaceMD).padding(.bottom, -Theme.spaceMD)
        .padding(.top, Theme.spaceMD)
    }

    private var lead: some View {
        Text(strip.lead)
            .font(Theme.caption).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceXS) {
                Text(strip.action)
                Image(systemName: "arrow.right")
            }
            .font(Theme.caption.weight(.semibold))
            .foregroundColor(Theme.accent)
            .minTapTarget(alignment: .trailing)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(strip.action)
    }
}

// MARK: - Their spots

/// One of a friend's spots: every visit to a place with the same name and area.
struct FriendSpot: Identifiable, Equatable {
    let id: String
    let name: String
    let area: String?
    let category: Category
    let visits: Int
    /// Their best band for it, from the stops' own ranking, else the night's score.
    let bucket: Bucket
}

/// Their spots from the loaded nights: most visited first, then by name.
func friendSpots(_ nights: [SBNight]) -> [FriendSpot] {
    struct Tally {
        var name: String
        var area: String?
        var category: Category
        var nights: Set<String>
        var bucket: Bucket
    }
    var tallies: [String: Tally] = [:]
    for night in nights {
        let nightBucket = bandForScore(night.score).key
        for stop in night.stops ?? [] {
            let key = tasteKey(stop.name) + "|" + tasteKey(stop.area)
            guard !tasteKey(stop.name).isEmpty else { continue }
            let bucket = stop.bucket.flatMap(Bucket.init(rawValue:)) ?? nightBucket
            if var t = tallies[key] {
                t.nights.insert(night.id)
                if bucket.rank < t.bucket.rank { t.bucket = bucket }
                tallies[key] = t
            } else {
                tallies[key] = Tally(name: stop.name, area: stop.area,
                                     category: Category(rawValue: stop.category) ?? .other,
                                     nights: [night.id], bucket: bucket)
            }
        }
    }
    return tallies.map { key, t in
        FriendSpot(id: key, name: t.name, area: t.area, category: t.category, visits: t.nights.count, bucket: t.bucket)
    }
    .sorted { a, b in
        a.visits != b.visits ? a.visits > b.visits : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
}

struct FriendSpotsList: View {
    let spots: [FriendSpot]
    let showScores: Bool

    var body: some View {
        if spots.isEmpty {
            Text("No spots from their nights yet.")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .frame(maxWidth: .infinity).padding(.vertical, 40)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(spots) { spot in
                    HStack(spacing: Theme.spaceMD) {
                        Image(systemName: spot.category.icon)
                            .font(Theme.body).foregroundColor(Theme.accent)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(spot.name)
                                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Text([spot.area, spot.visits == 1 ? "1 visit" : "\(spot.visits) visits"]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: Theme.spaceSM)
                        ScorePill(score: 0, band: band(for: spot.bucket), small: true, hidden: true)
                    }
                    .padding(.vertical, Theme.spaceMD)
                    .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: - Their map

/// Their places from the loaded nights, pinned and colored by score.
struct FriendPlacesMap: View {
    let nights: [SBNight]

    var body: some View {
        let pins = placePins(from: nights)
        if pins.isEmpty {
            Text("None of their places have a location yet.")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.vertical, 40)
        } else {
            Map(initialPosition: .automatic) {
                ForEach(pins) { pin in
                    Marker(pin.name, systemImage: pin.category.icon, coordinate: pin.coordinate)
                        .tint(pinColor(forScore: pin.bestScore))
                }
            }
            .frame(height: 480)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        }
    }
}
