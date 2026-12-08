import SwiftUI
import UIKit

struct FeedView: View {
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
    @State private var inviteURL: String = "https://lore.app/invite"
    @State private var suggested: [SBProfile] = []
    @State private var followingSuggested: Set<String> = []

    var body: some View {
        VStack(spacing: 12) {
            if isRefreshing {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 4)
            }

            // Big invite button
            Button(action: { Task { await prepareInviteAndShare() } }) {
                HStack(spacing: 8) {
                    Image(systemName: "envelope.fill").font(.system(size: 15))
                    Text("Invite friends to Lore").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: "square.and.arrow.up").font(.system(size: 14))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(LinearGradient(colors: [Theme.wine, Theme.rose],
                                           startPoint: .leading, endPoint: .trailing))
                .cornerRadius(14)
            }

            // Find friends (secondary). The hint doubles as the feed's empty state.
            HStack {
                // Not after a failed load: nothing on screen then says the user follows nobody.
                if !isLoading && (showingSamples || (posts.isEmpty && loadError == nil)) {
                    Text("Follow friends to see their nights")
                        .font(.system(size: 12)).foregroundColor(Theme.muted)
                }
                Spacer()
                Button(action: { showFindFriends = true }) {
                    HStack(spacing: 5) {
                        Image(systemName: "person.badge.plus").font(.system(size: 12))
                        Text("Find Friends").font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundColor(Theme.rose)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Theme.blush).cornerRadius(20)
                }
            }

            // Suggested to follow (empty for now until contacts/graph populate)
            SuggestedRow(suggested: suggested, following: $followingSuggested)

            if !showingSamples && !posts.isEmpty {
                LeaderboardCard()
            }

            if isLoading {
                ProgressView().padding(.vertical, 50)
            } else {
                if let loadError {
                    Text(loadError)
                        .font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else if posts.isEmpty && !followedIds.isEmpty {
                    Text("No nights from the people you follow yet.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                // Lazy, so a card's onAppear means it is actually coming on screen.
                LazyVStack(spacing: 12) {
                    ForEach(posts) { p in
                        Group {
                            if p.isThrowback {
                                ThrowbackCard(post: p)
                            } else {
                                FeedPostCard(post: binding(for: p))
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
                            .font(.footnote)
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                }

                if showingSamples {
                    Text("Example content — follow friends to see real nights.")
                        .font(.system(size: 11.5)).foregroundColor(Theme.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }

                if !posts.isEmpty && !hasMore && !loadMoreFailed {
                    Text("You're all caught up.")
                        .font(.system(size: 12)).foregroundColor(Theme.muted)
                        .padding(.top, 6)
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 90)
        .background(alignment: .top) {
            PullToRefreshProbe(onPull: { Task { await refresh() } })
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .task { await loadFirstPage() }
        .task { await loadInviteCode(); await loadSuggested() }
        // Following from the suggested row changes the feed's audience too.
        .onChange(of: followingSuggested) { _, _ in
            Task { await reloadIfFollowsChanged() }
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: [inviteShareText()])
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
                                .foregroundColor(Theme.rose)
                        }
                    }
            }
        }
    }

    private func inviteShareText() -> String {
        "Join me on Lore — log your nights out and see your friends' too.\n\n\(inviteURL)"
    }

    private func loadInviteCode() async {
        if let code = await SupabaseAPI.shared.fetchMyInviteCode() {
            inviteURL = "https://lore.app/invite?code=\(code)"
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

    private func binding(for post: FeedPost) -> Binding<FeedPost> {
        Binding(
            // Falls back to the card's own copy: a refresh can drop this post or empty the list.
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
        generation += 1
        let gen = generation
        loadMoreTask?.cancel()
        isLoadingMore = false
        do {
            let ids = try await api.fetchFollowedIds()
            // Following nobody: `fetchFeed` returns no rows without asking the server for any.
            let nights = try await api.fetchFeed(followedIds: ids, offset: 0)
            guard gen == generation else { return }
            // Reactions only live on the device, so carry them across a refresh.
            let previous = Dictionary(posts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var seen = Set<String>()
            posts = nights.filter { seen.insert($0.id).inserted }.map { night in
                var post = night.toFeedPost()
                if let old = previous[post.id] {
                    post.reactions = old.reactions
                    post.pickedReactions = old.pickedReactions
                }
                return post
            }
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
        if gen == generation { isLoading = false }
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
                Image(systemName: "flame.fill").font(.system(size: 12)).foregroundColor(Theme.amber)
                Text("THIS MONTH").font(.system(size: 11, weight: .bold)).foregroundColor(Theme.muted)
            }
            HStack(spacing: 0) {
                LeaderboardSlot(name: "You", count: 3, color: Theme.rose, isYou: true)
                LeaderboardSlot(name: "Maya", count: 5, color: Theme.rose, isYou: false)
                LeaderboardSlot(name: "Sam", count: 2, color: Color(hex: "9A6A2E"), isYou: false)
            }
        }
        .padding(14)
        .background(Theme.cream)
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1))
    }
}

struct LeaderboardSlot: View {
    let name: String; let count: Int; let color: Color; let isYou: Bool
    var body: some View {
        VStack(spacing: 3) {
            Text("\(count)").font(.system(size: 22, weight: .semibold, design: .serif)).foregroundColor(color)
            Text(isYou ? "You" : name).font(.system(size: 11.5, weight: isYou ? .bold : .regular)).foregroundColor(Theme.ink)
            Text("9+ nights").font(.system(size: 9.5)).foregroundColor(Theme.muted)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Post card

struct FeedPostCard: View {
    @Binding var post: FeedPost
    @State private var showShareCard = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 9) {
                AvatarView(url: post.avatarURL, initial: post.initials, size: 34, bg: post.color)
                VStack(alignment: .leading, spacing: 1) {
                    (Text(post.who).fontWeight(.bold) +
                     Text(" · with \(post.person)").foregroundColor(Theme.muted))
                        .font(.system(size: 13.5)).foregroundColor(Theme.ink)
                    Text(post.dateLine).font(.system(size: 11.5)).foregroundColor(Theme.muted)
                    if !post.tagged.isEmpty {
                        TaggedFriendsRow(friends: post.tagged)
                            .foregroundStyle(.secondary)
                            .padding(.top, 3)
                    }
                }
                Spacer()
                Button(action: { showShareCard = true }) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.muted)
                        .frame(width: 30, height: 30)
                        .background(Theme.paper)
                        .clipShape(Circle())
                }
            }
            .padding(.bottom, 10)

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(post.title)
                    .font(.system(size: 22, weight: .semibold, design: .serif))
                    .foregroundColor(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                ScorePill(score: post.score, band: bandForScore(post.score))
            }

            HStack(spacing: 5) {
                Image(systemName: "sparkles").font(.system(size: 10.5)).foregroundColor(Theme.rose)
                Text(post.rankContext).font(.system(size: 12.5, weight: .medium)).foregroundColor(Theme.wine)
            }
            .padding(.top, 6)

            if let streak = post.streak {
                HStack(spacing: 5) {
                    Image(systemName: "flame.fill").font(.system(size: 10)).foregroundColor(Theme.amber)
                    Text(streak).font(.system(size: 11.5)).foregroundColor(Theme.muted)
                }
                .padding(.top, 3)
            }

            ItineraryLine(stops: post.stops).padding(.top, 11)

            if let first = post.photoURLs.first {
                FeedFirstPhoto(url: first).padding(.top, 11)
            }
            ReactionRow(reactions: $post.reactions, picked: $post.pickedReactions,
                        comments: post.comments).padding(.top, 12)
        }
        .padding(16)
        .background(Theme.cream)
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1))
        .sheet(isPresented: $showShareCard) {
            ShareCardEditor(nightId: nil, data: shareData, isPresented: $showShareCard)
        }
    }

    private var shareData: ShareCardData {
        ShareCardData(
            title: post.title, person: post.person, score: post.score,
            dateLabel: post.dateLabel ?? post.when,
            venues: post.stops.map { (name: $0.name, category: $0.category) },
            photoURLs: post.photoURLs
        )
    }
}

/// A night's first photo, in a fixed shape so a card keeps its height while the image loads.
struct FeedFirstPhoto: View {
    let url: String
    var body: some View {
        Theme.line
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
struct TaggedFriendsRow: View {
    let friends: [FeedTaggedFriend]
    private static let shown = 3
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "person.2.fill").imageScale(.small)
            ForEach(friends.prefix(Self.shown)) { friend in
                HStack(spacing: 3) {
                    AvatarView(url: friend.avatarURL,
                               initial: String(friend.username.prefix(1)).uppercased(),
                               size: 16, bg: Color(.systemGray2))
                    Text(friend.username).lineLimit(1)
                }
            }
            if friends.count > Self.shown {
                Text("+\(friends.count - Self.shown)")
            }
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tagged: " + friends.map { $0.username }.joined(separator: ", "))
    }
}

struct ItineraryLine: View {
    let stops: [FeedStop]
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                .font(.system(size: 10)).foregroundColor(Theme.muted)
            if let start = stops.first?.timeMinutes {
                Text(shortTime(start))
                    .font(.system(size: 11.5, weight: .semibold, design: .serif))
                    .foregroundColor(Theme.rose)
                    .monospacedDigit()
            }
            Text(stops.map { $0.name }.joined(separator: "  →  "))
                .font(.system(size: 12.5)).foregroundColor(Theme.muted)
                .lineLimit(1).truncationMode(.tail)
            if let star = stops.first(where: { $0.highlight }) {
                Text("· \(star.name) was the highlight")
                    .font(.system(size: 11.5)).foregroundColor(Theme.amber)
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
                    HStack(spacing: 4) {
                        Image(systemName: on ? kind.icon + ".fill" : kind.icon).font(.system(size: 10.5))
                        Text("\(reactions[kind] ?? 0)").font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundColor(on ? Theme.rose : Theme.muted)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(on ? Theme.blush : Theme.paper)
                    .overlay(Capsule().stroke(on ? Theme.rose : Theme.line, lineWidth: 1))
                    .clipShape(Capsule())
                }
            }
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "message")
                Text("\(comments)")
            }
            .foregroundColor(Theme.muted).font(.system(size: 12.5, weight: .semibold))
        }
        .padding(.top, 10)
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .top)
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
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 11)).foregroundColor(.white)
                Text("ON THIS DAY").font(.system(size: 10.5, weight: .bold)).foregroundColor(.white)
                Spacer()
                AvatarView(url: post.avatarURL, initial: post.initials, size: 18, bg: .white.opacity(0.25))
                Text(post.who).font(.system(size: 11.5, weight: .semibold)).foregroundColor(.white)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(post.title)
                    .font(.system(size: 21, weight: .semibold, design: .serif))
                    .foregroundColor(.white)
                Spacer()
                Text(String(format: "%.1f", post.score))
                    .font(.system(size: 22, weight: .semibold, design: .serif))
                    .foregroundColor(.white)
            }
            (Text("with ").foregroundColor(.white.opacity(0.75)) +
             Text(post.person).foregroundColor(.white).fontWeight(.semibold) +
             Text(" · \(post.rankContext)").foregroundColor(.white.opacity(0.75)))
                .font(.system(size: 12.5))
            if !post.dateLine.isEmpty {
                Text(post.dateLine)
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.75))
            }
            if !post.tagged.isEmpty {
                TaggedFriendsRow(friends: post.tagged)
                    .foregroundStyle(Color.white.opacity(0.85))
            }
            Text(post.stops.map { $0.name }.joined(separator: "  →  "))
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(1).padding(.top, 2)
            if let first = post.photoURLs.first {
                FeedFirstPhoto(url: first).padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LinearGradient(colors: [Theme.wine, Theme.rose],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .cornerRadius(16)
    }
}

// MARK: - Suggested to follow

struct SuggestedRow: View {
    let suggested: [SBProfile]
    @Binding var following: Set<String>

    var body: some View {
        if suggested.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("SUGGESTED FOR YOU")
                    .font(.system(size: 11, weight: .bold)).foregroundColor(Theme.muted)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(suggested) { user in
                            SuggestedCard(user: user, isFollowing: following.contains(user.id)) {
                                toggle(user)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(Theme.cream)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1))
        }
    }

    private func toggle(_ user: SBProfile) {
        Task {
            do {
                if following.contains(user.id) {
                    try await SupabaseAPI.shared.unfollow(user.id)
                    following.remove(user.id)
                } else {
                    try await SupabaseAPI.shared.follow(user.id)
                    following.insert(user.id)
                }
            } catch { /* ignore */ }
        }
    }
}

struct SuggestedCard: View {
    let user: SBProfile
    let isFollowing: Bool
    let onTap: () -> Void
    var body: some View {
        VStack(spacing: 8) {
            AvatarView(url: user.avatarUrl,
                       initial: String(user.username.prefix(1)).uppercased(),
                       size: 52, bg: Theme.wine)
            Text(user.displayName?.isEmpty == false ? user.displayName! : user.username)
                .font(.system(size: 12.5, weight: .semibold)).foregroundColor(Theme.ink)
                .lineLimit(1)
            Button(action: onTap) {
                Text(isFollowing ? "Following" : "Follow")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(isFollowing ? Theme.muted : .white)
                    .padding(.horizontal, 14).padding(.vertical, 5)
                    .background(isFollowing ? Theme.line : Theme.rose)
                    .cornerRadius(16)
            }
        }
        .frame(width: 92)
        .padding(.vertical, 4)
    }
}
