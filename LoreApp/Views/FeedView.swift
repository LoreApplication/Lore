import SwiftUI

struct FeedView: View {
    @State private var posts: [FeedPost] = FEED
    @State private var isLoading = true
    @State private var usingMockData = true
    @State private var showFindFriends = false
    @State private var showShare = false
    @State private var inviteURL: String = "https://lore.app/invite"
    @State private var suggested: [SBProfile] = []
    @State private var followingSuggested: Set<String> = []

    var body: some View {
        VStack(spacing: 12) {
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

            // Find friends (secondary)
            HStack {
                if usingMockData && !isLoading {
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

            if !usingMockData {
                LeaderboardCard()
            }

            if isLoading {
                ProgressView().padding(.vertical, 50)
            } else {
                ForEach(posts) { p in
                    if p.isThrowback {
                        ThrowbackCard(post: p)
                    } else {
                        FeedPostCard(post: binding(for: p.id))
                    }
                }

                if usingMockData {
                    Text("Example content — follow friends to see real nights.")
                        .font(.system(size: 11.5)).foregroundColor(Theme.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }

                Text("You're all caught up.")
                    .font(.system(size: 12)).foregroundColor(Theme.muted)
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 90)
        .task { await loadFeed() }
        .task { await loadInviteCode(); await loadSuggested() }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: [inviteShareText()])
        }
        .sheet(isPresented: $showFindFriends) {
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

    private func binding(for id: String) -> Binding<FeedPost> {
        Binding(
            get: { posts.first { $0.id == id } ?? posts[0] },
            set: { newVal in if let i = posts.firstIndex(where: { $0.id == id }) { posts[i] = newVal } }
        )
    }

    private func loadFeed() async {
        isLoading = true
        do {
            let nights = try await SupabaseAPI.shared.fetchFeed()
            if !nights.isEmpty {
                posts = nights.map { $0.toFeedPost() }
                usingMockData = false
            }
        } catch { /* silent fallback to mock */ }
        isLoading = false
        await loadSocial()
    }

    /// Like and comment counts arrive after the cards, in their own request, so a
    /// slow or failed one never holds up or empties the feed. On failure the
    /// counts stay as they are.
    @MainActor
    private func loadSocial() async {
        guard !usingMockData else { return }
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
            HStack(spacing: 9) {
                Text(post.initials)
                    .font(.system(size: 14, weight: .bold, design: .serif))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(post.color).clipShape(Circle())
                VStack(alignment: .leading, spacing: 1) {
                    (Text(post.who).fontWeight(.bold) +
                     Text(" · with \(post.person)").foregroundColor(Theme.muted))
                        .font(.system(size: 13.5)).foregroundColor(Theme.ink)
                    Text(post.when).font(.system(size: 11.5)).foregroundColor(Theme.muted)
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

            if !post.photoURLs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(post.photoURLs, id: \.self) { url in
                            AsyncImage(url: URL(string: url)) { phase in
                                if let img = phase.image {
                                    img.resizable().scaledToFill()
                                } else {
                                    Theme.line
                                }
                            }
                            .frame(width: 130, height: 130)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .padding(.top, 11)
            }
            if post.isServerNight {
                // A real night: likes and comments saved to Supabase.
                NightSocialRow(post: $post).padding(.top, 12)
            } else {
                // Sample content keeps its local-only reactions.
                ReactionRow(reactions: $post.reactions, comments: post.comments).padding(.top, 12)
            }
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
            dateLabel: post.when,
            venues: post.stops.map { (name: $0.name, category: $0.category) },
            photoURLs: post.photoURLs
        )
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
    let comments: Int
    @State private var picked: Set<ReactionKind> = []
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
            Text(post.stops.map { $0.name }.joined(separator: "  →  "))
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(1).padding(.top, 2)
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
