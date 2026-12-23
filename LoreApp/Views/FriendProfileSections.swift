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
    /// The list's largest rank, so the rank column is one width down the list.
    var widestRank: Int? = nil
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    @ObservedObject private var snapshot = MyNightsSnapshot.shared
    @Environment(\.closeFriendProfile) private var closeProfile
    @State private var showCompare = false

    var body: some View {
        let photos = post.photosCoverFirst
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
                        dateLabel: post.dateLabel ?? "", nightDate: post.nightDate, isPresented: $showCompare)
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
        .padding(.horizontal, nightCardPadding).padding(.top, Theme.spaceXS)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentWash)
        .padding(.horizontal, -nightCardPadding).padding(.bottom, -nightCardPadding)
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

// MARK: - Round 3: the simplified friend profile (Dec 13)

/// A friend's profile under the header: their #1 night as its card, "You & Sam · 3 nights
/// together" with the nights you were both on, then their nights as rows with "Best first ▾".
/// Never their list of people.
struct FriendSimpleNights: View {
    @ObservedObject var model: FriendProfileModel
    let showScores: Bool
    @ObservedObject private var snapshot = MyNightsSnapshot.shared
    @Environment(\.closeFriendProfile) private var closeProfile
    @State private var togetherIds: Set<String> = []
    @State private var order: ProfileNightsOrder = .best

    private var name: String { profileFirstName(model.shownName) }

    /// Scroll anchor on "You & …" (or their nights when there's none).
    static let togetherAnchor = "friend-together"

    /// Changes whenever the shared nights could: their nights loading, your library changing.
    private var togetherKey: String {
        "\(model.userId)|\(model.posts.count)|\(model.canSeeNights)|\(snapshot.db.evenings.count)|\(snapshot.db.nightTags.count)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let best = friendBestPost(model.posts) {
                let content = NightHeroContent.friend(best, scoresVisible: showScores,
                                                      total: model.moreToLoad ? nil : model.posts.count)
                HeroLabel(text: "\(name)'s #1 night")
                    .padding(.top, Theme.spaceXXL)
                HeroNightCard(data: content.cardData(categories: best.stops.map(\.category)),
                              cacheKey: content.cardCacheKey,
                              accessibilityText: content.accessibilityLabel)
                    .padding(.top, Theme.spaceSM)
            } else {
                HeroPlaceholder(kind: .friend(name: name)) {
                    let request = LogNightWithRouter.Request(friendId: model.userId, name: name)
                    afterClosingFriendProfile(closeProfile) { LogNightWithRouter.shared.request = request }
                }
                .padding(.top, Theme.spaceXXL)
            }
            if !model.isMe && !togetherRows.isEmpty {
                let heading = togetherHeading(friendFirstName: name, nights: togetherIds.count)
                SimpleSectionHeading(title: heading.title, detail: heading.detail)
                    .padding(.top, Theme.spaceXXL).padding(.bottom, Theme.spaceSM)
                    .id(Self.togetherAnchor)
                ForEach(togetherRows) { row in
                    SimpleNightRow(rank: nil, coverURL: row.coverURL, title: row.title,
                                   meta: togetherRowMeta(myRank: row.myRank, date: row.date), score: row.score)
                }
            }
            if !listed.isEmpty {
                SimpleSectionHeading(title: "\(name)'s nights", count: model.posts.count) {
                    NightsSortMenu(order: $order)
                }
                .padding(.top, Theme.spaceXXL).padding(.bottom, Theme.spaceSM)
                let widestRank = listed.map(\.rank).max()
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(listed) { item in
                        FriendNightRow(post: item.post, rank: item.rank, showScores: showScores,
                                       widestRank: widestRank)
                            .onAppear {
                                if item.post.id == listed.last?.post.id { model.loadMore() }
                            }
                    }
                    if model.loadingMore {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceSM)
                    } else if model.loadMoreFailed {
                        Button("Couldn't load more nights. Tap to retry.") { model.loadMore() }
                            .font(Theme.meta)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity).padding(.vertical, Theme.spaceSM)
                    }
                }
            }
        }
        .task(id: togetherKey) {
            guard !model.isMe else { return }
            togetherIds = localTogetherNightIds(TogetherRequest(
                friendId: model.userId, myId: snapshot.me, myLibrary: snapshot.db,
                rankedCopies: RankedCopies.all, theirNights: model.nights,
                canSeeTheirNights: model.canSeeNights))
        }
    }

    /// Their nights under the card, in the chosen order, without the #1.
    private var listed: [RankedFriendPost] {
        let best = friendBestPost(model.posts)?.id
        let ranked = friendRankedPosts(model.posts).filter { $0.post.id != best }
        switch order {
        case .best: return ranked
        case .newest:
            return ranked.enumerated().sorted { a, b in
                let da = a.element.post.nightDate ?? "", db = b.element.post.nightDate ?? ""
                return da != db ? da > db : a.offset < b.offset
            }.map { $0.element }
        }
    }

    /// One night you were both on.
    struct TogetherRow: Identifiable {
        let id: String
        let title: String
        let date: String
        let coverURL: String?
        let myRank: Int?
        let score: String?
    }

    /// The nights you were both on, newest first: theirs when it's loaded, else yours. Your rank
    /// is from your copy ("Rank it too") or your own night.
    private var togetherRows: [TogetherRow] {
        let db = snapshot.db
        let myRank = Dictionary(db.eveningRank.enumerated().map { ($1.lowercased(), $0 + 1) },
                                uniquingKeysWith: { a, _ in a })
        let copies = RankedCopies.all
        // Once, not per row: it scores every night you have.
        let myScores = eveningScoresFor(db)
        var rows: [TogetherRow] = []
        for id in togetherIds {
            if let post = model.posts.first(where: { $0.id.lowercased() == id }) {
                let copy = copies.first { $0.key.lowercased() == id }?.value
                rows.append(TogetherRow(id: id, title: post.title, date: post.nightDate ?? "",
                                        coverURL: post.photosCoverFirst.first,
                                        myRank: copy.flatMap { myRank[$0.lowercased()] },
                                        score: simpleRowScore(post.score, scoresVisible: showScores,
                                                              bandLabel: bandForScore(post.score).label)))
            } else if let key = db.evenings.keys.first(where: { $0.lowercased() == id }), let ev = db.evenings[key] {
                rows.append(TogetherRow(id: id, title: ev.title, date: ev.date, coverURL: nil,
                                        myRank: myRank[id],
                                        score: simpleRowScore(myScores[key], scoresVisible: showScores,
                                                              bandLabel: db.eveningBucket[key].map { band(for: $0).label })))
            }
        }
        return rows.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
    }
}

/// A friend's night as a row. On a night you were tagged on, a tap ranks it as your own, or
/// compares your ranks once you have.
struct FriendNightRow: View {
    let post: FeedPost
    let rank: Int
    let showScores: Bool
    /// The list's largest rank, so the rank column is one width down the list.
    var widestRank: Int? = nil
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    @ObservedObject private var snapshot = MyNightsSnapshot.shared
    @Environment(\.closeFriendProfile) private var closeProfile
    @State private var showCompare = false

    var body: some View {
        let row = SimpleNightRow(rank: rank, coverURL: post.photosCoverFirst.first, title: post.title,
                                 meta: nightRowMeta(person: post.person, date: post.nightDate ?? ""),
                                 score: simpleRowScore(post.score, scoresVisible: showScores,
                                                       bandLabel: bandForScore(post.score).label),
                                 widestRank: widestRank)
        if let source = taggedSourceId {
            let ranked = RankedCopies.copy(of: source) != nil
            row
                .onTapGesture { open(source) }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(ranked ? "Compares your ranks" : "You were there. Ranks it as your own night")
                .contextMenu {
                    tryButton
                    Button { open(source) } label: {
                        Label(ranked ? "Compare your ranks" : "Rank it too", systemImage: "arrow.up.arrow.down")
                    }
                }
                .accessibilityActions { tryButton }
                .sheet(isPresented: $showCompare) {
                    CompareView(sourceNightId: post.nightId ?? "", title: post.title,
                                dateLabel: post.dateLabel ?? "", nightDate: post.nightDate, isPresented: $showCompare)
                }
        } else if tryRoute != nil {
            // Their public night: a long press offers Try this night.
            row
                .contextMenu { tryButton }
                .accessibilityActions { tryButton }
        } else {
            row
        }
    }

    /// "Try this night" on their night (you can only see their public ones).
    private var tryRoute: TryThisNightRoute? {
        post.offersTryThisNight(me: snapshot.me, ownPrivate: nil) ? post.tryRoute : nil
    }

    @ViewBuilder
    private var tryButton: some View {
        if let route = tryRoute {
            Button { TryThisNightSharer.present(route) } label: {
                Label(TryThisNight.title, systemImage: "paperplane")
            }
        }
    }

    private func open(_ source: String) {
        if RankedCopies.copy(of: source) != nil {
            showCompare = true
        } else {
            let request = post
            afterClosingFriendProfile(closeProfile) { RankTooRouter.shared.request = request }
        }
    }

    /// The night's id when you were tagged on it.
    private var taggedSourceId: String? {
        guard let nightId = post.nightId, let me = snapshot.me?.lowercased(),
              post.ownerId?.lowercased() != me,
              post.tagged.contains(where: { $0.id.lowercased() == me }) else { return nil }
        return nightId
    }
}
