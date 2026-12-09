import SwiftUI
import UIKit
import LoreCore

struct FeedView: View {
    /// Feed cards show night scores, so they follow the signed-in user's ranked-night count
    /// (a friend's own count is private). False shows Loved / Fine / Meh instead of numbers.
    let showScores: Bool
    @State private var posts: [FeedPost] = []
    /// True only when logged out: `posts` is then the sample `FEED`, not real nights.
    @State private var showingSamples = false
    @State private var isLoading = true
    @State private var isRefreshing = false
    /// A refresh was asked for while one was running; it runs once more when that one ends.
    @State private var refreshQueued = false
    @State private var isLoadingMore = false
    @State private var loadMoreFailed = false
    @State private var loadError: String? = nil
    /// Who the loaded pages were filtered to. Later pages reuse it, so one pass through
    /// the feed pages over a single, fixed set of people.
    @State private var followedIds: [String] = []
    /// Rows the server has returned so far, which is the next page's `offset`.
    @State private var nextOffset = 0
    @State private var hasMore = false
    /// Bumped by every page-0 load, so a response that arrives after a newer load
    /// started can tell it is stale and drop itself.
    @State private var generation = 0
    @State private var loadMoreTask: Task<Void, Never>? = nil
    @State private var showFindFriends = false
    @State private var showShare = false
    @State private var inviteCode: String? = nil
    @State private var suggested: [SBProfile] = []
    @State private var followingSuggested: Set<String> = []
    /// Who the signed-in user has blocked. Their nights and tags leave the feed when this changes.
    @ObservedObject private var blocks = BlockList.shared

    init(showScores: Bool) {
        self.showScores = showScores
    }

    var body: some View {
        VStack(spacing: Theme.spaceMD) {
            if isRefreshing {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            // Big invite button
            Button(action: { Task { await prepareInviteAndShare() } }) {
                HStack(spacing: Theme.spaceSM) {
                    Image(systemName: "envelope.fill").font(Theme.body)
                    Text("Invite friends to Lore").font(Theme.body).fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "square.and.arrow.up").font(Theme.body)
                }
                .foregroundColor(Theme.onAccent)
                .padding(.horizontal, Theme.spaceLG).padding(.vertical, 14)
                .background(Theme.accent)
                .cornerRadius(Theme.radiusLG)
            }

            // Find friends (secondary). The hint doubles as the feed's empty state.
            HStack {
                // Not after a failed load: nothing on screen then says the user follows nobody.
                if !isLoading && (showingSamples || (posts.isEmpty && loadError == nil)) {
                    Text("Follow friends to see their nights")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                Spacer()
                Button(action: { showFindFriends = true }) {
                    HStack(spacing: 5) {
                        Image(systemName: "person.badge.plus").font(Theme.caption)
                        Text("Find Friends").font(Theme.caption).fontWeight(.semibold)
                    }
                    .foregroundColor(Theme.accent)
                    .padding(.horizontal, Theme.spaceMD).padding(.vertical, 7)
                    .background(Theme.accentWash).cornerRadius(Theme.radiusLG)
                }
            }

            // Offers push notifications; gone once iOS has an answer.
            NotificationPrompt()

            // Suggested to follow (empty for now until contacts/graph populate)
            SuggestedRow(suggested: suggested, following: $followingSuggested)

            // Leaderboard hidden until it's backed by real data — the card showed
            // hardcoded standings (fake people/counts) to real users.

            if isLoading {
                ProgressView().padding(.vertical, 50)
            } else {
                if let loadError {
                    Text(loadError)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                } else if posts.isEmpty && !followedIds.isEmpty {
                    Text("No nights from the people you follow yet.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }

                LazyVStack(spacing: Theme.spaceMD) {
                    ForEach(posts) { p in
                        Group {
                            if p.isThrowback {
                                ThrowbackCard(post: p, showScore: showScores, isSample: showingSamples)
                            } else {
                                FeedPostCard(post: binding(for: p), showScore: showScores, isSample: showingSamples)
                            }
                        }
                        .onAppear {
                            if p.id == posts.last?.id { loadMore() }
                        }
                    }

                    if isLoadingMore {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
                    } else if loadMoreFailed {
                        Button("Couldn't load more nights. Tap to retry.") { loadMore() }
                            .font(Theme.caption)
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                }

                if showingSamples {
                    Text("Example content — follow friends to see real nights.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.spaceSM)
                }

                if !posts.isEmpty && !hasMore && !loadMoreFailed && !showingSamples {
                    Text("You're all caught up.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .padding(.top, 6)
                }
            }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, 90)
        .background(alignment: .top) {
            PullToRefreshProbe(onPull: { Task { await refresh() } })
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .task { await loadFirstPage() }
        .task { await loadInviteCode(); await loadSuggested() }
        .task { await blocks.refresh() }
        // Following or unfollowing changes the feed's audience, wherever it happens: the
        // suggested row, Find Friends, or someone's profile page. Every one of them posts
        // this, so it is the only trigger. (Watching `followingSuggested` as well loaded
        // the feed twice for each follow made from the suggested row.)
        .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { _ in
            Task { await reloadIfFollowsChanged() }
        }
        // A block takes that person's nights and tags off the screen straight away, then
        // reloads: the server has dropped the follow, so the pages are counted differently.
        .onChange(of: blocks.ids) { _, _ in
            hideBlocked()
            Task { await reloadIfFollowsChanged() }
        }
        .sheet(isPresented: $showShare) {
            // Read the saved code here as well: `inviteCode` isn't used in `body`, so this
            // closure can still hold the nil from before the code loaded.
            ShareSheet(items: [Invite.message(code: SupabaseAPI.shared.myInviteCode ?? inviteCode)])
        }
        .sheet(isPresented: $showFindFriends, onDismiss: {
            Task { await reloadIfFollowsChanged() }
        }) {
            NavigationStack {
                FindFriendsView()
                    .navigationTitle("Find Friends")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showFindFriends = false }
                                .foregroundColor(Theme.accent)
                        }
                    }
            }
        }
        // Profiles opened from a card, a tag or a suggestion are presented from here, so a
        // feed reload underneath can't close one. They show that person's nights the way
        // this feed does: numbers once the signed-in user's scores unlock.
        .friendProfileHost()
        .environment(\.nightScoresVisible, showScores)
    }

    private func loadInviteCode() async {
        if let code = await SupabaseAPI.shared.fetchMyInviteCode() {
            inviteCode = code
        }
    }

    private func prepareInviteAndShare() async {
        await loadInviteCode()
        showShare = true
    }

    private func loadSuggested() async {
        // Contacts-based suggestions if already permitted; otherwise empty for now.
        guard ContactSync.permissionStatus() == .granted else { return }
        let phones = await ContactSync.fetchNormalizedPhones()
        if let matches = try? await SupabaseAPI.shared.matchContacts(phones: phones) {
            suggested = matches
            followingSuggested = (try? await SupabaseAPI.shared.followingAmong(matches.map { $0.id })) ?? []
        }
    }

    /// Drops what is already loaded from anyone on the block list. The queries leave the same
    /// people out, and the database hides them by itself; this is only for what is on screen.
    private func hideBlocked() {
        guard !showingSamples else { return }
        posts.removeAll { blocks.contains($0.ownerId) }
        for i in posts.indices where posts[i].tagged.contains(where: { blocks.contains($0.id) }) {
            posts[i].tagged.removeAll { blocks.contains($0.id) }
        }
        suggested.removeAll { blocks.contains($0.id) }
    }

    private func binding(for post: FeedPost) -> Binding<FeedPost> {
        Binding(
            get: { posts.first { $0.id == post.id } ?? post },
            set: { newVal in if let i = posts.firstIndex(where: { $0.id == post.id }) { posts[i] = newVal } }
        )
    }

    // MARK: Loading

    /// Page 0, from scratch. The first load, pull to refresh, and the reload after
    /// Find Friends all come through here.
    @MainActor
    private func loadFirstPage() async {
        let api = SupabaseAPI.shared
        guard api.isLoggedIn else {
            posts = FEED
            showingSamples = true
            isLoading = false
            return
        }
        // Follows, page 0 and the like/comment counts: until the feed is fully filled in.
        let perf = PerfSignpost.begin("feed.firstPage")
        defer { PerfSignpost.end(perf) }
        generation += 1
        let gen = generation
        loadMoreTask?.cancel()
        isLoadingMore = false
        do {
            let ids = try await api.fetchFollowedIds()
            let nights = try await api.fetchFeed(followedIds: ids, offset: 0)
            guard gen == generation else { return }
            let previous = Dictionary(posts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var seen = Set<String>()
            posts = nights.filter { seen.insert($0.id).inserted }.map { night in
                var post = night.toFeedPost()
                if let old = previous[post.id] {
                    post.reactions = old.reactions
                    post.pickedReactions = old.pickedReactions
                    post.likes = old.likes
                    post.likedByMe = old.likedByMe
                    post.comments = old.comments
                }
                return post
            }
            showingSamples = false
            followedIds = ids
            nextOffset = nights.count
            hasMore = nights.count == SupabaseAPI.feedPageSize
            loadError = nil
            loadMoreFailed = false
        } catch {
            // Whatever was already on screen stays. With nothing loaded that is the empty
            // state, never the sample cards.
            if gen == generation && !isCancellation(error) {
                loadError = "Couldn't load your feed. Pull down to try again."
            }
        }
        if gen == generation {
            isLoading = false
            await loadSocial()
        }
    }

    /// Like and comment counts arrive after the cards, in their own request, so a
    /// slow or failed one never holds up or empties the feed. On failure the
    /// counts stay as they are.
    @MainActor
    private func loadSocial() async {
        guard !showingSamples else { return }
        let ids = posts.filter { $0.isServerNight }.map { $0.id }
        let likedBefore = Dictionary(posts.map { ($0.id, $0.likedByMe) }, uniquingKeysWith: { first, _ in first })
        guard let rows = try? await SupabaseAPI.shared.fetchNightSocial(nightIds: ids) else { return }
        let byNight = Dictionary(rows.map { ($0.nightId.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        for i in posts.indices {
            guard let social = byNight[posts[i].id.lowercased()] else { continue }
            posts[i].comments = social.commentCount
            if posts[i].likedByMe == likedBefore[posts[i].id] {
                posts[i].likes = social.likeCount
                posts[i].likedByMe = social.likedByMe
            } else {
                // A like tapped while this was loading is newer than the answer, so the
                // pill stays as it is. The count is still the server's: everyone
                // else's likes, plus yours if the pill is on.
                let others = social.likeCount - (social.likedByMe ? 1 : 0)
                posts[i].likes = max(0, others + (posts[i].likedByMe ? 1 : 0))
            }
        }
    }

    @MainActor
    private func refresh() async {
        guard !isLoading, !showingSamples else { return }
        // Asked for while one is running: run once more afterwards. The running one may
        // have read the follow list before the follow that asked for this one landed.
        if isRefreshing { refreshQueued = true; return }
        isRefreshing = true
        repeat {
            refreshQueued = false
            await loadFirstPage()
        } while refreshQueued
        isRefreshing = false
    }

    /// Following or unfollowing in Find Friends changes whose nights belong here.
    @MainActor
    private func reloadIfFollowsChanged() async {
        guard !isLoading, !showingSamples,
              let ids = try? await SupabaseAPI.shared.fetchFollowedIds(),
              Set(ids) != Set(followedIds) else { return }
        await refresh()
    }

    /// Starts loading the next page, unless one is already loading or there isn't one.
    private func loadMore() {
        guard hasMore, !isLoadingMore, !isLoading, !isRefreshing else { return }
        isLoadingMore = true
        loadMoreFailed = false
        let gen = generation
        loadMoreTask = Task { await appendNextPage(generation: gen) }
    }

    @MainActor
    private func appendNextPage(generation gen: Int) async {
        do {
            var added = 0
            // A night posted since the last page pushes every later row down one, so the
            // next offset can return rows that are already on screen. Those are dropped.
            // A page of nothing but repeats adds no new last card to trigger the next
            // load, so keep going until something lands or the feed ends.
            repeat {
                let nights = try await SupabaseAPI.shared.fetchFeed(followedIds: followedIds, offset: nextOffset)
                guard gen == generation, !Task.isCancelled else { return }
                var seen = Set(posts.map { $0.id })
                let fresh = nights.filter { seen.insert($0.id).inserted }.map { $0.toFeedPost() }
                posts.append(contentsOf: fresh)
                added = fresh.count
                nextOffset += nights.count
                hasMore = nights.count == SupabaseAPI.feedPageSize
            } while added == 0 && hasMore
        } catch {
            // A refresh that replaced this load has already reset the paging state.
            guard gen == generation, !Task.isCancelled else { return }
            loadMoreFailed = true
        }
        if gen == generation { await loadSocial() }
        isLoadingMore = false
    }
}

private func isCancellation(_ error: Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
}

// MARK: - Pull to refresh

/// Reports a pull-down past the top of the feed.
///
/// `.refreshable` has to be applied to the ScrollView or above it, and the feed's
/// ScrollView belongs to RootView. So this sits inside the scroll content instead,
/// finds the enclosing UIScrollView, and listens to its pan gesture.
private struct PullToRefreshProbe: UIViewRepresentable {
    let onPull: () -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.onPull = onPull
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.onPull = onPull
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) {
        view.detach()
    }

    final class ProbeView: UIView {
        var onPull: (() -> Void)?
        private weak var scrollView: UIScrollView?
        /// One refresh per drag.
        private var fired = false
        /// How far past its resting top the content has to be dragged.
        private let threshold: CGFloat = 70

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let found = ancestor as? UIScrollView else { return }
            found.panGestureRecognizer.addTarget(self, action: #selector(panChanged(_:)))
            scrollView = found
        }

        func detach() {
            scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panChanged(_:)))
            scrollView = nil
        }

        @objc private func panChanged(_ pan: UIPanGestureRecognizer) {
            guard let scrollView else { return }
            switch pan.state {
            case .began:
                fired = false
            case .changed:
                let pull = -(scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
                if !fired && pull >= threshold {
                    fired = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onPull?()
                }
            default:
                break
            }
        }
    }
}

// MARK: - Leaderboard

struct LeaderboardCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "flame.fill").font(Theme.caption).foregroundColor(Theme.accent)
                Text("THIS MONTH").font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
            }
            HStack(spacing: 0) {
                LeaderboardSlot(name: "You", count: 3, isYou: true)
                LeaderboardSlot(name: "Maya", count: 5, isYou: false)
                LeaderboardSlot(name: "Sam", count: 2, isYou: false)
            }
        }
        .padding(14)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
    }
}

struct LeaderboardSlot: View {
    let name: String; let count: Int; let isYou: Bool
    var body: some View {
        VStack(spacing: 3) {
            Text("\(count)").font(Theme.title).foregroundColor(isYou ? Theme.accent : Theme.text)
            Text(isYou ? "You" : name).font(Theme.caption).fontWeight(isYou ? .bold : nil).foregroundColor(Theme.text)
            Text("9+ nights").font(Theme.caption).foregroundColor(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Post card

struct FeedPostCard: View {
    @Binding var post: FeedPost
    /// False until the signed-in user's night scores unlock.
    var showScore: Bool = true
    /// True for example content. Saving a sample night never sends a night id.
    var isSample = false
    @State private var showShareCard = false
    @State private var showCompare = false
    /// Redraws "Rank it too" / "Compare your ranks" when the copies cache changes.
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 9) {
                // The avatar and the byline open the author's profile. Sample cards have no author.
                ProfileLink(ref: authorRef) {
                    AvatarView(url: post.avatarURL, initial: post.initials, size: 34, bg: Theme.accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    ProfileLink(ref: authorRef) {
                        VStack(alignment: .leading, spacing: 1) {
                            (Text(post.who).fontWeight(.bold) +
                             Text(withLine(post.person).map { " · \($0)" } ?? "").foregroundColor(Theme.textSecondary))
                                .font(Theme.body).foregroundColor(Theme.text)
                                .multilineTextAlignment(.leading)
                            Text(post.dateLine).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        }
                    }
                    if !post.tagged.isEmpty {
                        FeedTaggedRow(friends: post.tagged)
                            .foregroundColor(Theme.textSecondary)
                            .padding(.top, 3)
                    }
                }
                Spacer()
                SaveToListButton(draft: .night(post, isSample: isSample), title: "Save")
                Button(action: { showShareCard = true }) {
                    Image(systemName: "square.and.arrow.up")
                        .font(Theme.caption).fontWeight(.semibold)
                        .foregroundColor(Theme.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(Theme.background)
                        .clipShape(Circle())
                }
                .accessibilityLabel("Share night")
                // Report or block. Shows nothing on your own nights and on sample cards.
                if let nightId = post.nightId, let ownerId = post.ownerId {
                    ModerationMenu(target: .night(id: nightId, ownerId: ownerId, ownerName: post.who))
                }
            }
            .padding(.bottom, 10)

            HStack(alignment: .firstTextBaseline, spacing: Theme.spaceMD) {
                Text(post.title)
                    .font(Theme.title)
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                ScorePill(score: post.score, band: bandForScore(post.score), hidden: !showScore)
            }

            HStack(spacing: 5) {
                Image(systemName: "sparkles").font(Theme.caption).foregroundColor(Theme.accent)
                Text(post.rankContext).font(Theme.caption).foregroundColor(Theme.accent)
            }
            .padding(.top, 6)

            if let streak = post.streak {
                HStack(spacing: 5) {
                    Image(systemName: "flame.fill").font(Theme.caption).foregroundColor(Theme.accent)
                    Text(streak).font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                .padding(.top, 3)
            }

            HStack(spacing: 6) {
                ItineraryLine(stops: post.stops)
                Spacer(minLength: 4)
                if !post.stops.isEmpty { SaveStopsMenu(stops: post.stops) }
            }
            .padding(.top, 11)

            // You were tagged: rank the night as your own, then compare ranks.
            if let source = taggedSourceId {
                let ranked = RankedCopies.copy(of: source) != nil
                Button {
                    if ranked { showCompare = true } else { RankTooRouter.shared.request = post }
                } label: {
                    Text(ranked ? "Compare your ranks →" : "You were there. Rank it too →")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                }
                .padding(.top, Theme.spaceMD)
            }

            ForEach(Array(post.stops.enumerated()), id: \.offset) { _, stop in
                if !stop.photoURLs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(stop.name, systemImage: stop.category.icon)
                            .font(Theme.caption).fontWeight(.semibold)
                            .foregroundColor(Theme.textSecondary)
                        PhotoStrip(urls: stop.photoURLs, size: 96)
                    }
                    .padding(.top, 11)
                }
            }

            if !post.photoURLs.isEmpty {
                PhotoStrip(urls: post.photoURLs, size: 130)
                    .padding(.top, 11)
            }
            if post.isServerNight {
                NightSocialRow(post: $post).padding(.top, Theme.spaceMD)
            } else {
                ReactionRow(reactions: $post.reactions, picked: $post.pickedReactions,
                            comments: post.comments).padding(.top, Theme.spaceMD)
            }
        }
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
        .sheet(isPresented: $showShareCard) {
            ShareCardEditor(nightId: nil, data: shareData, isPresented: $showShareCard)
        }
        .sheet(isPresented: $showCompare) {
            CompareView(sourceNightId: post.nightId ?? "", title: post.title,
                        dateLabel: post.dateLabel ?? "", isPresented: $showCompare)
        }
    }

    /// The night's id when the signed-in user is tagged on someone else's real night.
    private var taggedSourceId: String? {
        guard !isSample, let nightId = post.nightId,
              let me = SupabaseAPI.shared.userId?.lowercased(),
              post.ownerId?.lowercased() != me,
              post.tagged.contains(where: { $0.id.lowercased() == me }) else { return nil }
        return nightId
    }

    /// Who a tap on the byline opens. Nil for example content, which has no real author.
    private var authorRef: FriendRef? {
        guard !isSample, let ownerId = post.ownerId else { return nil }
        return FriendRef(id: ownerId, username: post.who == "someone" ? "" : post.who,
                         avatarURL: post.avatarURL)
    }

    private var shareData: ShareCardData {
        var urls: [String] = []
        var photoStops: [String: Int] = [:]
        for (i, stop) in post.stops.enumerated() {
            for url in stop.photoURLs where photoStops[url] == nil {
                urls.append(url)
                photoStops[url] = i
            }
        }
        urls += post.photoURLs.filter { photoStops[$0] == nil }
        return ShareCardData(
            title: post.title, person: post.person, score: showScore ? post.score : nil,
            dateLabel: post.dateLabel ?? post.when,
            venues: post.stops.map { (name: $0.name, category: $0.category) },
            photoURLs: urls, photoStops: photoStops,
            bandLabel: bandForScore(post.score).label
        )
    }
}

/// A night's first photo, in a fixed shape so a card keeps its height while the image loads.
struct FeedFirstPhoto: View {
    let url: String
    var body: some View {
        Theme.border
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .overlay {
                AsyncImage(url: URL(string: url)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Friends tagged on a night: small avatars and usernames. Takes its colour from the
/// caller's foreground style, so it reads on both the plain and the throwback card.
struct FeedTaggedRow: View {
    let friends: [FeedTaggedFriend]
    private static let shown = 3
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "person.2.fill").imageScale(.small)
            ForEach(friends.prefix(Self.shown)) { friend in
                // Each tagged friend opens their profile.
                ProfileLink(ref: FriendRef(id: friend.id, username: friend.username,
                                           avatarURL: friend.avatarURL)) {
                    HStack(spacing: 3) {
                        AvatarView(url: friend.avatarURL,
                                   initial: String(friend.username.prefix(1)).uppercased(),
                                   size: 16, bg: Color(.systemGray2))
                        Text(friend.username).lineLimit(1)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(friend.username)
                }
            }
            if friends.count > Self.shown {
                Text("+\(friends.count - Self.shown)")
            }
        }
        .font(.caption)
        // The names stay reachable one by one, now that each is a button.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tagged: " + friends.map { $0.username }.joined(separator: ", "))
    }
}

struct ItineraryLine: View {
    let stops: [FeedStop]
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
            if let start = stops.first?.timeMinutes {
                Text(shortTime(start))
                    .font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(Theme.accent)
                    .monospacedDigit()
            }
            Text(stops.map { $0.name }.joined(separator: "  →  "))
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .lineLimit(1).truncationMode(.tail)
            if let star = stops.first(where: { $0.highlight }) {
                Text("· \(star.name) was the highlight")
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .lineLimit(1).layoutPriority(-1)
            }
        }
    }
}

/// Short "9:00 PM" label from minutes-since-midnight.
func shortTime(_ minutes: Int) -> String {
    let h24 = (minutes / 60) % 24
    let m = minutes % 60
    let ampm = h24 < 12 ? "AM" : "PM"
    var h12 = h24 % 12
    if h12 == 0 { h12 = 12 }
    return m == 0 ? String(format: "%d %@", h12, ampm) : String(format: "%d:%02d %@", h12, m, ampm)
}

struct ReactionRow: View {
    @Binding var reactions: [ReactionKind: Int]
    @Binding var picked: Set<ReactionKind>
    let comments: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(ReactionKind.allCases, id: \.self) { kind in
                let on = picked.contains(kind)
                Button(action: { toggle(kind) }) {
                    HStack(spacing: Theme.spaceXS) {
                        Image(systemName: on ? kind.icon + ".fill" : kind.icon).font(Theme.caption)
                        Text("\(reactions[kind] ?? 0)").font(Theme.caption).fontWeight(.semibold)
                    }
                    .foregroundColor(on ? Theme.accent : Theme.textSecondary)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(on ? Theme.accentWash : Theme.background)
                    .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                    .clipShape(Capsule())
                }
            }
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "message")
                Text("\(comments)")
            }
            .foregroundColor(Theme.textSecondary).font(Theme.caption).fontWeight(.semibold)
        }
        .padding(.top, 10)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .top)
    }
    private func toggle(_ kind: ReactionKind) {
        if picked.contains(kind) {
            picked.remove(kind); reactions[kind] = max(0, (reactions[kind] ?? 1) - 1)
        } else {
            picked.insert(kind); reactions[kind] = (reactions[kind] ?? 0) + 1
        }
    }
}

// MARK: - Throwback

struct ThrowbackCard: View {
    let post: FeedPost
    /// False until the signed-in user's night scores unlock.
    var showScore: Bool = true
    /// True for example content. Saving a sample night never sends a night id.
    var isSample = false
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath").font(Theme.caption).foregroundColor(Theme.onAccent)
                Text("ON THIS DAY").font(Theme.caption).bold().foregroundColor(Theme.onAccent)
                Spacer()
                AvatarView(url: post.avatarURL, initial: post.initials, size: 18, bg: Theme.onAccent.opacity(0.25))
                Text(post.who).font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.onAccent)
                SaveToListButton(draft: .night(post, isSample: isSample), title: "Save", onDark: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(post.title)
                    .font(Theme.title)
                    .foregroundColor(Theme.onAccent)
                Spacer()
                if showScore {
                    Text(String(format: "%.1f", post.score))
                        .font(Theme.score)
                        .foregroundColor(Theme.onAccent)
                } else {
                    Text(bandForScore(post.score).label)
                        .font(Theme.caption).fontWeight(.semibold)
                        .foregroundColor(Theme.onAccent)
                }
            }
            (withLine(post.person) == nil
                ? Text(post.rankContext).foregroundColor(Theme.onAccent.opacity(0.75))
                : Text("with ").foregroundColor(Theme.onAccent.opacity(0.75)) +
                  Text(post.person).foregroundColor(Theme.onAccent).fontWeight(.semibold) +
                  Text(" · \(post.rankContext)").foregroundColor(Theme.onAccent.opacity(0.75)))
                .font(Theme.caption)
            if !post.dateLine.isEmpty {
                Text(post.dateLine)
                    .font(Theme.caption)
                    .foregroundColor(Theme.onAccent.opacity(0.75))
            }
            if !post.tagged.isEmpty {
                FeedTaggedRow(friends: post.tagged)
                    .foregroundColor(Theme.onAccent.opacity(0.85))
            }
            HStack(spacing: 6) {
                Text(post.stops.map { $0.name }.joined(separator: "  →  "))
                    .font(Theme.caption)
                    .foregroundColor(Theme.onAccent.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !post.stops.isEmpty { SaveStopsMenu(stops: post.stops, onDark: true) }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceLG)
        .background(Theme.accent)
        .cornerRadius(Theme.radiusLG)
    }
}

// MARK: - Suggested to follow

struct SuggestedRow: View {
    let suggested: [SBProfile]
    @Binding var following: Set<String>
    /// Private accounts asked but not answered yet.
    @State private var requested: Set<String> = []

    var body: some View {
        if suggested.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Text("SUGGESTED FOR YOU")
                    .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(suggested) { user in
                            SuggestedCard(user: user, state: state(for: user.id)) {
                                toggle(user)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusLG)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
            .task(id: suggested.map { $0.id }) {
                requested = (try? await SupabaseAPI.shared.requestedAmong(suggested.map { $0.id })) ?? []
            }
            // A follow made on someone's profile page shows on their card here too.
            .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { note in
                guard let change = followStateChange(note),
                      suggested.contains(where: { $0.id == change.userId }) else { return }
                setState(change.state, for: change.userId)
            }
        }
    }

    private func state(for userId: String) -> FollowState {
        if following.contains(userId) { return .following }
        return requested.contains(userId) ? .requested : .none
    }

    private func setState(_ state: FollowState, for userId: String) {
        if state == .following {
            if !following.contains(userId) { following.insert(userId) }
        } else if following.contains(userId) {
            following.remove(userId)
        }
        if state == .requested { requested.insert(userId) } else { requested.remove(userId) }
    }

    private func toggle(_ user: SBProfile) {
        Task {
            do {
                switch state(for: user.id) {
                case .following:
                    try await SupabaseAPI.shared.unfollow(user.id)
                    setState(.none, for: user.id)
                case .requested:
                    setState(try await SupabaseAPI.shared.cancelFollowRequest(to: user.id), for: user.id)
                case .none:
                    setState(try await SupabaseAPI.shared.follow(user.id), for: user.id)
                }
            } catch { /* ignore */ }
        }
    }
}

struct SuggestedCard: View {
    let user: SBProfile
    let state: FollowState
    let onTap: () -> Void
    var body: some View {
        VStack(spacing: Theme.spaceSM) {
            // The avatar and name open their profile.
            ProfileLink(ref: FriendRef(user)) {
                VStack(spacing: Theme.spaceSM) {
                    AvatarView(url: user.avatarUrl,
                               initial: String(user.username.prefix(1)).uppercased(),
                               size: 52, bg: Theme.accent)
                    Text(user.displayName?.isEmpty == false ? user.displayName! : user.username)
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        .lineLimit(1)
                }
            }
            Button(action: onTap) {
                Text(state == .following ? "Following" : (state == .requested ? "Requested" : "Follow"))
                    .font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(state == .none ? Theme.onAccent : Theme.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, state == .requested ? Theme.spaceSM : 14).padding(.vertical, 5)
                    .background(state == .none ? Theme.accent : Theme.border)
                    .cornerRadius(Theme.radiusLG)
            }
        }
        .frame(width: 92)
        .padding(.vertical, Theme.spaceXS)
    }
}
