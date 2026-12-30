import SwiftUI
import LoreCore

/// The friend leaderboard sheet: the signed-in user and the people they follow, ranked by
/// nights logged or by average night score this month. Opened from Profile v2.
struct FriendLeaderboardView: View {
    @Binding var isPresented: Bool
    /// Whether the signed-in user's own night scores have unlocked. Until they have, no night
    /// score is shown anywhere in the app, so the "Avg night" board stays locked too.
    let scoresVisible: Bool
    /// Nights the signed-in user still has to rank before scores unlock.
    let nightsToUnlock: Int
    /// "Top x% in NYC" (`my_city_rank()`), shown above the board. Nil: no row.
    let cityRank: CityRankBucket?

    @StateObject private var board: LeaderboardModel
    @State private var metric: LeaderboardMetric = .nights
    @State private var showFindFriends = false

    /// `board` is for screenshots: a board already filled in, which isn't loaded again.
    init(isPresented: Binding<Bool>, scoresVisible: Bool, nightsToUnlock: Int,
         cityRank: CityRankBucket? = nil, board: LeaderboardModel? = nil) {
        _isPresented = isPresented
        self.scoresVisible = scoresVisible
        self.nightsToUnlock = nightsToUnlock
        self.cityRank = cityRank
        _board = StateObject(wrappedValue: board ?? LeaderboardModel())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !board.hasLoaded {
                        firstLoad
                    } else if board.hasNoFriends {
                        noFriends
                    } else {
                        standings
                    }
                }
                .padding(18)
            }
            .loaderFades(!board.hasLoaded && !board.failed)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Friend leaderboard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
            .navigationDestination(isPresented: $showFindFriends) {
                FindFriendsView()
                    .navigationTitle("Find friends")
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task { if !board.hasLoaded { await board.load() } }
        // Following or blocking someone in Find friends changes who belongs on the board.
        .onChange(of: showFindFriends) { _, showing in
            if !showing { Task { await board.load() } }
        }
    }

    // MARK: States

    @ViewBuilder
    private var firstLoad: some View {
        if board.failed {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Text("Couldn't load the leaderboard. Check your connection and try again.")
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
                retryLink
            }
        } else {
            ScreenLoading(screen: .leaderboard, padding: 50)
        }
    }

    /// Following nobody: no standings to show, so point at Find friends instead.
    private var noFriends: some View {
        VStack(spacing: Theme.spaceXL) {
            VStack(spacing: Theme.spaceSM) {
                ScreenStateMark(screen: .leaderboard)
                Text(StateScreen.leaderboard.emptyLine)
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.spaceXL).padding(.horizontal, Theme.spaceSM)
            // A follow made in Find friends only shows after the reload. If that reload fails,
            // say so, or this reads as if the follow didn't count.
            if board.failed { refreshFailed }
            PrimaryButton(title: "Find friends") { showFindFriends = true }
        }
    }

    @ViewBuilder
    private var standings: some View {
        if let cityRank {
            CityRankRow(bucket: cityRank).padding(.bottom, Theme.spaceMD)
        }
        LeaderboardMetricPicker(metric: $metric)

        Text(caption)
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Theme.spaceMD)

        if board.failed {
            refreshFailed.padding(.top, Theme.spaceMD)
        }

        if metric == .average && !scoresVisible {
            ScoreUnlockHint(remaining: nightsToUnlock, unit: "nights")
                .padding(.top, Theme.spaceLG)
        } else {
            let rows = board.standings(metric)
            if rows.allSatisfy({ $0.nights == 0 }) {
                Text("No nights logged in \(Leaderboard.monthName(for: Date())) yet.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceLG)
            }
            VStack(spacing: 0) {
                ForEach(rows) { entry in
                    LeaderboardRow(entry: entry, metric: metric)
                }
            }
            .padding(.top, Theme.spaceSM)
        }

        Button(action: { showFindFriends = true }) {
            Text("Find more friends")
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.spaceXL)
    }

    private var caption: String {
        let month = Leaderboard.monthName(for: Date())
        switch metric {
        case .nights:
            return "Nights logged in \(month). You and the people you follow."
        case .average:
            let needed = Leaderboard.scoredNightsToPlace()
            return "Average night score in \(month). It takes \(countLabel(needed, "ranked night")) to place."
        }
    }

    /// A refresh failed after a board had already loaded. What loaded before stays on screen.
    private var refreshFailed: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Text("Couldn't refresh the leaderboard. Showing the last one that loaded.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            retryLink
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var retryLink: some View {
        Button(action: { Task { await board.load() } }) {
            Text("Try again")
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                .minTapTarget(alignment: .leading)
        }
    }
}

/// "Nights logged" / "Avg night". Two pills side by side. At the accessibility sizes, or
/// whenever both don't fit on one line, they become a full-width list, one option per line,
/// every pill the same width, so it never stacks into pills of uneven sizes.
struct LeaderboardMetricPicker: View {
    @Binding var metric: LeaderboardMetric
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            list
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceSM) {
                    ForEach(LeaderboardMetric.allCases) { chip($0, fullWidth: false) }
                }
                list
            }
        }
    }

    private var list: some View {
        VStack(spacing: Theme.spaceSM) {
            ForEach(LeaderboardMetric.allCases) { chip($0, fullWidth: true) }
        }
        .frame(maxWidth: .infinity)
    }

    private func chip(_ option: LeaderboardMetric, fullWidth: Bool) -> some View {
        let on = metric == option
        return Button(action: { metric = option }) {
            Text(option.label)
                .font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(on ? Theme.onAccent : Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(on ? Theme.accent : Theme.surface)
                .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                .clipShape(Capsule())
                .minTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One person on the board: place, avatar, name, and the number they are ranked by.
struct LeaderboardRow: View {
    let entry: LeaderboardEntry
    let metric: LeaderboardMetric

    @Environment(\.dynamicTypeSize) private var typeSize
    /// The place column grows with "#12" so the avatars still line up.
    @ScaledMetric(relativeTo: .body) private var placeWidth: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var avatarSize: CGFloat = 38

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // Place and avatar on one line, then the name and the number under them at
                // full width, so neither is cut short.
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    HStack(spacing: Theme.spaceMD) {
                        place.frame(minWidth: placeWidth)
                        avatar
                    }
                    who(wraps: true)
                    value
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // One line when the name fits beside the number. When it doesn't, the name
                // wraps in the space left of the number, and the number stays trailing on the
                // name's first line, so a long name isn't cut to "Alexandra M…" and the count
                // doesn't drop under it.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.spaceMD) {
                        place.frame(minWidth: placeWidth)
                        avatar
                        who(wraps: false)
                        Spacer(minLength: Theme.spaceSM)
                        value
                    }
                    HStack(spacing: Theme.spaceMD) {
                        place.frame(minWidth: placeWidth)
                        avatar
                        HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                            who(wraps: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            value.fixedSize()
                        }
                    }
                }
            }
        }
        .padding(.vertical, Theme.spaceMD)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var avatar: some View {
        // Capped so it doesn't crowd the row at the largest sizes.
        AvatarView(url: entry.person.avatarUrl,
                   initial: String(entry.person.username.prefix(1)).uppercased(),
                   size: min(avatarSize, 56), bg: personFaceColor(entry.person.id))
    }

    /// Name, the "you" tag, and @username. `wraps` false: one line each, used only where that
    /// already fits. Otherwise the name wraps, and @username breaks at "_" and "." with no
    /// hyphen.
    private func who(wraps: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Theme.spaceSM) {
                Text(entry.person.name)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .lineLimit(wraps ? nil : 1)
                    .fixedSize(horizontal: false, vertical: wraps)
                if entry.person.isMe {
                    Text("you")
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                        .padding(.horizontal, Theme.spaceSM).padding(.vertical, 2)
                        .background(Theme.accentWash).clipShape(Capsule())
                        .fixedSize()
                }
            }
            if !entry.person.username.isEmpty {
                if wraps {
                    WrappingText("@\(entry.person.username)")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                } else {
                    Text("@\(entry.person.username)")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }

    /// The trophy ink for the top three: accent, then ink, then secondary ink, so each clears
    /// 3:1 against the page in light and dark. (Third place was `border`, about 1.2:1.)
    static func trophyColor(rank: Int) -> Color? {
        switch rank {
        case 1: return Theme.accent
        case 2: return Theme.text
        case 3: return Theme.textSecondary
        default: return nil
        }
    }

    /// A trophy for the top three, "#4" after that, and a dash for no place yet.
    @ViewBuilder
    private var place: some View {
        if let rank = entry.rank, let color = Self.trophyColor(rank: rank) {
            Image(systemName: "trophy.fill").font(Theme.body).foregroundColor(color)
        } else if let rank = entry.rank {
            Text("#\(rank)").font(Theme.body).foregroundColor(Theme.textSecondary)
        } else {
            Text("—").font(Theme.body).foregroundColor(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private var value: some View {
        switch metric {
        case .nights:
            Text(countLabel(entry.nights, "night"))
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        case .average:
            if let average = entry.average {
                ScorePill(score: average, band: bandForScore(average), small: true)
            } else {
                Text("—").font(Theme.body).foregroundColor(Theme.textSecondary)
            }
        }
    }

    private var spoken: String {
        let who = entry.person.isMe ? "\(entry.person.name), you" : entry.person.name
        let placed = entry.rank.map { "Number \($0)" } ?? "Not placed yet"
        let what: String
        switch metric {
        case .nights: what = countLabel(entry.nights, "night")
        case .average: what = entry.average.map { "average night \(scoreText($0))" } ?? "no average yet"
        }
        return "\(placed), \(who), \(what)"
    }
}

// MARK: - City rank row

/// Profile's "Top 5% in NYC" row (Ben's pick, Dec 14): a bucket by nights logged, only when
/// `my_city_rank()` sends one. Nothing shows below the top half; there is no "bottom".
struct CityRankRow: View {
    let bucket: CityRankBucket

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            Image(systemName: "trophy.fill").foregroundColor(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(cityRankLine(bucket))
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("By nights logged")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.spaceMD)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusMD)
        .accessibilityElement(children: .combine)
    }
}
