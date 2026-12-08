import SwiftUI

struct FeedView: View {
    /// Feed cards show night scores, so they follow the signed-in user's ranked-night count
    /// (a friend's own count is private). False shows Loved / Fine / Meh instead of numbers.
    let showScores: Bool
    @State private var posts: [FeedPost] = FEED
    @State private var isLoading = true
    @State private var usingMockData = true
    @State private var showFindFriends = false
    @State private var showShare = false
    @State private var inviteURL: String = "https://lore.app/invite"
    @State private var suggested: [SBProfile] = []
    @State private var followingSuggested: Set<String> = []

    init(showScores: Bool) {
        self.showScores = showScores
    }

    var body: some View {
        VStack(spacing: Theme.spaceMD) {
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

            // Find friends (secondary)
            HStack {
                if usingMockData && !isLoading {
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

            // Suggested to follow (empty for now until contacts/graph populate)
            SuggestedRow(suggested: suggested, following: $followingSuggested)

            if !usingMockData {
                LeaderboardCard()
            }

            if isLoading {
                ProgressView().padding(.vertical, 50)
            } else {
                ForEach(posts) { p in
                    // Sample cards (usingMockData) never send a night id when saved.
                    if p.isThrowback {
                        ThrowbackCard(post: p, showScore: showScores, isSample: usingMockData)
                    } else {
                        FeedPostCard(post: binding(for: p.id), showScore: showScores, isSample: usingMockData)
                    }
                }

                if usingMockData {
                    Text("Example content — follow friends to see real nights.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.spaceSM)
                }

                Text("You're all caught up.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, 90)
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
                                .foregroundColor(Theme.accent)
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
            get: { posts.first { $0.id == id } ?? posts.first ?? FEED[0] },
            set: { newVal in if let i = posts.firstIndex(where: { $0.id == id }) { posts[i] = newVal } }
        )
    }

    private func loadFeed() async {
        isLoading = true
        do {
            // Asks for stop_id for the per-stop strips; falls back to night_photos(url) without it.
            let nights = try await SupabaseAPI.shared.fetchFeed(stopPhotos: true)
            if !nights.isEmpty {
                posts = nights.map { $0.toFeedPost() }
                usingMockData = false
            }
        } catch { /* silent fallback to mock */ }
        isLoading = false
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
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Text(post.initials)
                    .font(Theme.display)
                    .minimumScaleFactor(0.3)
                    .lineLimit(1)
                    .padding(Theme.spaceSM)
                    .foregroundColor(Theme.onAccent)
                    .frame(width: 34, height: 34)
                    .background(Theme.accent).clipShape(Circle())
                VStack(alignment: .leading, spacing: 1) {
                    (Text(post.who).fontWeight(.bold) +
                     Text(" · with \(post.person)").foregroundColor(Theme.textSecondary))
                        .font(Theme.body).foregroundColor(Theme.text)
                    Text(post.when).font(Theme.caption).foregroundColor(Theme.textSecondary)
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

            // Each stop's photos, under the stop's name.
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

            // Photos on the night itself. Tap to open the pager.
            if !post.photoURLs.isEmpty {
                PhotoStrip(urls: post.photoURLs, size: 130)
                    .padding(.top, 11)
            }
            ReactionRow(reactions: $post.reactions, comments: post.comments).padding(.top, Theme.spaceMD)
        }
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
        .sheet(isPresented: $showShareCard) {
            ShareCardEditor(nightId: nil, data: shareData, isPresented: $showShareCard)
        }
    }

    private var shareData: ShareCardData {
        // Each stop's photos in stop order, then the night's own photos. A photo's stop is its
        // index in `venues`, which follows post.stops.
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
            dateLabel: post.when,
            venues: post.stops.map { (name: $0.name, category: $0.category) },
            photoURLs: urls, photoStops: photoStops,
            bandLabel: bandForScore(post.score).label
        )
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
    let comments: Int
    @State private var picked: Set<ReactionKind> = []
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
            (Text("with ").foregroundColor(Theme.onAccent.opacity(0.75)) +
             Text(post.person).foregroundColor(Theme.onAccent).fontWeight(.semibold) +
             Text(" · \(post.rankContext)").foregroundColor(Theme.onAccent.opacity(0.75)))
                .font(Theme.caption)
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
                            SuggestedCard(user: user, isFollowing: following.contains(user.id)) {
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
        VStack(spacing: Theme.spaceSM) {
            AvatarView(url: user.avatarUrl,
                       initial: String(user.username.prefix(1)).uppercased(),
                       size: 52, bg: Theme.accent)
            Text(user.displayName?.isEmpty == false ? user.displayName! : user.username)
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .lineLimit(1)
            Button(action: onTap) {
                Text(isFollowing ? "Following" : "Follow")
                    .font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(isFollowing ? Theme.textSecondary : Theme.onAccent)
                    .padding(.horizontal, 14).padding(.vertical, 5)
                    .background(isFollowing ? Theme.border : Theme.accent)
                    .cornerRadius(Theme.radiusLG)
            }
        }
        .frame(width: 92)
        .padding(.vertical, Theme.spaceXS)
    }
}
