import SwiftUI
import LoreCore

struct ProfileView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    /// Goes up each time Profile is switched to. The tab stays built between visits (so it keeps
    /// its scroll position), and its profile, history and badges reload where they are.
    var visit: Int = 0
    @StateObject private var profile = ProfileModel()
    @StateObject private var history = ProfileStatsModel()
    @StateObject private var privacy = AccountPrivacyModel()
    @StateObject private var badges = ProfileBadgesModel()
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showEdit = false
    @State private var showSettings = false
    @State private var showYear = false
    @State private var showMap = false
    @State private var showWantToTry = false
    @State private var showLeaderboard = false
    /// "Top x% in NYC" (`my_city_rank()`). Nil hides the row: no bucket, or not loaded.
    @State private var cityRank: CityRankBucket? = nil
    /// How many people the user follows. Nil until loaded (or if it couldn't load), which
    /// keeps the friend leaderboard entry hidden.
    @State private var followingCount: Int? = nil
    /// The "Get started" card was hidden with its Hide control, or every step was done once.
    /// Stored per user so the card never comes back.
    @State private var getStartedDismissed = GetStartedStore.isDismissed()
    /// Bumped on every follow, unfollow or cancelled request, so the count reloads even
    /// when the follow happened in a sheet over Profile (which doesn't make it reappear).
    @State private var followChanges = 0

    var body: some View {
        let nights = history.nights(with: model)
        let st = NightStats(nights: nights)
        // Year in review and the friend leaderboard show once they're earned; until then they're hidden.
        let unlocks = profileUnlocks(nightsThisYear: nightsInReviewYear(nights), followingCount: followingCount)
        let steps = getStartedSteps(nights: max(st.nightCount, model.db.evenings.count),
                                    rankedNights: rankedNightCount(model.db),
                                    following: followingCount,
                                    unlockAt: RankingConfig.standard.minRankedBeforeScores)
        let stepsDone = getStartedAllDone(steps)
        // Wait for the first history load and the library load so an existing user doesn't see
        // the card flash in, and an offline one doesn't see it with the wrong counts.
        let showGetStarted = !history.isFirstLoad
            && getStartedCardVisible(steps, following: followingCount, libraryLoaded: model.libraryLoaded,
                                     dismissed: getStartedDismissed)
        VStack(alignment: .leading, spacing: 0) {
            ProfileHeader(avatarUrl: profile.avatarUrl,
                          initial: String(auth.currentUsername.prefix(1)).uppercased(),
                          name: profile.displayName.isEmpty ? auth.currentUsername : profile.displayName,
                          username: auth.currentUsername,
                          // With no nights the empty stat tiles say it; "0 nights · 0 spots" adds nothing.
                          statsLine: st.nightCount > 0
                            ? "\(countLabel(st.nightCount, "night")) · \(countLabel(st.spotCount, "spot")) ranked"
                            : nil,
                          onEdit: { showEdit = true },
                          onSettings: { showSettings = true })
            .padding(.bottom, profile.bio.isEmpty && profile.tasteTags.isEmpty ? 20 : 12)

            if !profile.bio.isEmpty {
                Text(profile.bio)
                    .font(Theme.caption).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, profile.tasteTags.isEmpty ? 20 : 10)
            }

            if !profile.tasteTags.isEmpty {
                WrapHStack(spacing: 6) {
                    ForEach(profile.tasteTags, id: \.self) { tag in
                        Text(tag)
                            .font(Theme.caption).foregroundColor(Theme.accent)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.accentWash).clipShape(Capsule())
                    }
                }
                .padding(.bottom, 20)
            }

            if showGetStarted {
                getStartedCard(steps)
            }

            if st.nightCount == 0 {
                emptyStatTiles
            } else {
                statTiles(st)
                if let cityRank {
                    CityRankRow(bucket: cityRank).padding(.top, 10)
                }
            }
            if unlocks.yearInReview {
                yearCard(nights)
            }
            badgesSection

            Button(action: { showWantToTry = true }) {
                HStack(spacing: 9) {
                    ProfileRowIcon(name: "bookmark")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Want to try").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        Text("Places and nights you've saved to try")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                }
                .padding(12)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 10)

            Button(action: { showMap = true }) {
                HStack(spacing: 9) {
                    ProfileRowIcon(name: "map")
                    Text("Map of places")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                }
                .padding(12)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 10)

            if unlocks.leaderboard {
                leaderboardCard
            }
            // Follow requests and the Private account switch.
            AccountPrivacySection(privacy: privacy)
                .padding(.top, 10)

            if history.phase == .failed {
                HistoryStatusLine(history: history).padding(.top, 12)
            }

            // With no nights, the empty tiles and their caption above stand in for these sections.
            if st.nightCount > 0 {
                peopleSection(st)
                placesSection(st)
                bandsSection(st)
                categoriesSection(st)
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 90)
        // Once every step is done the card is gone for good, even if a count drops later.
        .onChange(of: stepsDone, initial: true) { _, done in
            if done { dismissGetStarted() }
        }
        .task(id: visit) { await profile.load() }
        .task(id: visit) { await history.load() }
        .task(id: visit) { await privacy.load() }
        .task(id: followChanges) { await loadFollowingCount() }
        .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { _ in
            followChanges += 1
        }
        .task(id: visit) { await badges.load() }
        .task(id: visit) {
            #if DEBUG
            // PR screenshots only (`ProfileShotScreen`); nil on every other run.
            if let shot = ProfileShotData.current { cityRank = shot.cityRank; return }
            #endif
            cityRank = await SupabaseAPI.shared.fetchMyCityRank()
        }
        .sheet(isPresented: $showEdit) {
            EditProfileView(profile: profile, auth: auth, isPresented: $showEdit)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model, auth: auth, profile: profile, privacy: privacy, isPresented: $showSettings)
        }
        // The year card above is the only way in, and it shows only once unlocked.
        .sheet(isPresented: $showYear) {
            YearInReviewView(model: model, history: history, isPresented: $showYear)
        }
        .sheet(isPresented: $showMap) {
            PlacesMapView(model: model, isPresented: $showMap)
        }
        .sheet(isPresented: $showWantToTry) {
            WantToTryView(isPresented: $showWantToTry)
        }
        .sheet(isPresented: $showLeaderboard) {
            FriendLeaderboardView(isPresented: $showLeaderboard,
                                  scoresVisible: model.nightScoresVisible,
                                  nightsToUnlock: model.nightsToUnlockScores,
                                  cityRank: cityRank)
        }
    }

    // MARK: Tiles

    @ViewBuilder
    private func statTiles(_ st: NightStats) -> some View {
        StatRow {
            NavigationLink(value: ProfileDestination.nights) {
                StatCard(icon: "heart", label: "Nights logged", value: "\(st.nightCount)")
            }
            .buttonStyle(.plain)
            NavigationLink(value: ProfileDestination.spots) {
                StatCard(icon: "mappin", label: "Spots ranked", value: "\(st.spotCount)")
            }
            .buttonStyle(.plain)
        }
        StatRow {
            StatCard(icon: "chart.line.uptrend.xyaxis", label: "Avg night",
                     value: model.nightScoresVisible ? scoreText(st.avg) : "—", accent: true)
            StatCard(icon: "trophy", label: "Top night",
                     value: model.nightScoresVisible ? scoreText(st.best?.score) : (st.best == nil ? "—" : "#1"),
                     sub: st.best?.title)
        }
        .padding(.top, 10)
        StatRow {
            StatCard(icon: "flame", label: "Weeks in a row", value: st.currentStreak.map { "\($0)" } ?? "—")
            StatCard(icon: "flame", label: "Longest weekly streak", value: st.longestStreak.map { "\($0)" } ?? "—")
        }
        .padding(.top, 10)
    }

    /// Zero nights: three tiles with an em dash and one line on what fills them in,
    /// instead of six tiles of zeros.
    private var emptyStatTiles: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            StatRow {
                NavigationLink(value: ProfileDestination.nights) {
                    StatCard(icon: "heart", label: "Nights logged", value: "—")
                }
                .buttonStyle(.plain)
                NavigationLink(value: ProfileDestination.spots) {
                    StatCard(icon: "mappin", label: "Spots ranked", value: "—")
                }
                .buttonStyle(.plain)
                StatCard(icon: "trophy", label: "Top night", value: "—")
            }
            Text("Your stats, top spots and streaks fill in as you log.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Get started

    private func getStartedCard(_ steps: [GetStartedStep]) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            GetStartedHeader(done: getStartedDoneCount(steps), total: steps.count) {
                withAnimation { dismissGetStarted() }
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                GetStartedRow(step: step)
                if i < steps.count - 1 {
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
            }
        }
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .padding(.bottom, Theme.spaceMD)
    }

    private func dismissGetStarted() {
        GetStartedStore.markDismissed()
        getStartedDismissed = true
    }

    // MARK: Unlocks

    /// The most nights dated in any one year. Counting only the year the review opens on hid
    /// the entry (the only way into Year in review) as soon as January's first night was
    /// logged, taking last year's review away with it.
    private func nightsInReviewYear(_ nights: [StatNight]) -> Int {
        let calendar = Calendar.current
        return yearInReviewUnlockNights(nightYears: nights.compactMap { n in
            n.day.map { calendar.component(.year, from: $0) }
        })
    }

    /// One lightweight request for the follow count. Following someone happens on other
    /// screens, so this reloads each time Profile appears and after each follow change.
    private func loadFollowingCount() async {
        #if DEBUG
        if let shot = ProfileShotData.current { followingCount = shot.following; return }
        #endif
        if let ids = try? await SupabaseAPI.shared.fetchFollowedIds() {
            followingCount = ids.count
        }
    }

    // MARK: Friend leaderboard entry

    private var leaderboardCard: some View {
        Button(action: { showLeaderboard = true }) {
            HStack(spacing: 9) {
                ProfileRowIcon(name: "trophy")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Friend leaderboard")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    Text("See who's logged the most nights")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
            }
            .padding(Theme.spaceMD)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusMD)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.top, Theme.spaceMD)
    }

    // MARK: Badges

    /// Earned launch badges, two to a row (one at accessibility text sizes). The whole section
    /// is hidden until the first tier, so a new account sees nothing here.
    @ViewBuilder
    private var badgesSection: some View {
        let earned = badges.earned
        if !earned.isEmpty {
            let perRow = typeSize.isAccessibilitySize ? 1 : 2
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Text("BADGES")
                    .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                Grid(horizontalSpacing: Theme.spaceSM, verticalSpacing: Theme.spaceSM) {
                    ForEach(Array(stride(from: 0, to: earned.count, by: perRow)), id: \.self) { start in
                        GridRow {
                            ForEach(earned[start..<min(start + perRow, earned.count)], id: \.kind) { badge in
                                BadgeTile(badge: badge)
                            }
                        }
                    }
                }
            }
            .padding(.top, Theme.spaceXL)
        }
    }

    // MARK: Year in review entry

    private func yearCard(_ nights: [StatNight]) -> some View {
        let calendar = Calendar.current
        let now = Date()
        let year = YearReview.defaultYear(for: nights, now: now, calendar: calendar)
        let review = YearReview(year: year, nights: nights, now: now, calendar: calendar)
        let isCurrent = year == calendar.component(.year, from: now)
        let summary = review.stats.nightCount == 0
            ? "No nights logged yet this year."
            : "\(countLabel(review.stats.nightCount, "night")) · \(countLabel(review.stats.spotCount, "spot"))"
                + (isCurrent ? " so far" : "")
        let showsSpinner = yearCardShowsSpinner(isFirstLoad: history.isFirstLoad, nightCount: review.stats.nightCount)
        return Button(action: { showYear = true }) {
            YearCardLabel(title: "\(String(year)) in review", summary: summary, showsSpinner: showsSpinner)
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
    }

    // MARK: Sections

    /// Rows bring 10 pt of their own padding, so a title above a row list passes a smaller `bottom`.
    private func sectionTitle(_ text: String, bottom: CGFloat = 12) -> some View {
        Text(text)
            .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            .padding(.top, 24).padding(.bottom, bottom)
    }

    @ViewBuilder
    private func peopleSection(_ st: NightStats) -> some View {
        if !st.people.isEmpty {
            sectionTitle("WHO YOU GO WITH", bottom: 2)
            ForEach(Array(st.people.prefix(3).enumerated()), id: \.element.id) { i, p in
                RankedStatRow(index: i + 1, title: p.name,
                              sub: model.nightScoresVisible ? p.avg.map { "Nights average \(scoreText($0))" } : nil,
                              count: p.nights)
            }
        }
    }

    @ViewBuilder
    private func placesSection(_ st: NightStats) -> some View {
        if !st.places.isEmpty {
            sectionTitle("YOUR TOP SPOTS", bottom: 2)
            ForEach(Array(st.places.prefix(5).enumerated()), id: \.element.id) { i, p in
                RankedStatRow(index: i + 1, title: p.name, detail: p.subtype, sub: p.area,
                              starred: p.highlights > 0, count: p.visits)
            }
        }
    }

    @ViewBuilder
    private func bandsSection(_ st: NightStats) -> some View {
        if st.scoredCount > 0 {
            sectionTitle("HOW YOUR NIGHTS LAND")
            ScoreBandBars(counts: st.bandCounts)
        }
    }

    @ViewBuilder
    private func categoriesSection(_ st: NightStats) -> some View {
        if !st.catCounts.isEmpty {
            sectionTitle("WHERE YOU GO")
            CategoryBars(counts: st.catCounts)
        }
    }
}

// MARK: - Get started

/// Remembers, per signed-in user, that the "Get started" card was hidden or finished.
private enum GetStartedStore {
    private static var key: String? {
        guard let uid = SupabaseAPI.shared.userId, !uid.isEmpty else { return nil }
        return "profile.getStartedDismissed.\(uid)"
    }

    static func isDismissed() -> Bool {
        guard let key else { return false }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func markDismissed() {
        guard let key else { return }
        UserDefaults.standard.set(true, forKey: key)
    }
}

/// The top of the Get started card: one line, or two when the text is too large for one. On one
/// line at the largest sizes, "Hide" was drawn over the end of "3 of 4".
struct GetStartedHeader: View {
    let done: Int
    let total: Int
    let onHide: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceMD) {
                title
                Spacer(minLength: 0)
                count
                GetStartedHideButton(action: onHide)
            }
            VStack(alignment: .leading, spacing: 0) {
                title
                HStack(spacing: Theme.spaceMD) {
                    count
                    Spacer(minLength: 0)
                    GetStartedHideButton(action: onHide)
                }
            }
        }
    }

    private var title: some View {
        Text("GET STARTED")
            .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            .lineLimit(1).minimumScaleFactor(0.6)
    }

    private var count: some View {
        Text("\(done) of \(total)")
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .lineLimit(1).fixedSize()
            .accessibilityLabel("\(done) of \(total) done")
    }
}

/// "Hide" on the Get started card: caption text, with a tap area at least 44 x 44pt. The word
/// stays on the card's trailing edge; the extra width is to its left.
struct GetStartedHideButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Hide")
                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                .lineLimit(1).fixedSize()
                .padding(.vertical, Theme.spaceXS)
                .minTapTarget(alignment: .trailing)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hide get started")
    }
}

/// One checklist row: an accent check when done, an empty ring when not, the step, and
/// "N of M" on the trailing edge while a counted step is unfinished.
struct GetStartedRow: View {
    let step: GetStartedStep
    @ScaledMetric(relativeTo: .body) private var mark: CGFloat = 22

    var body: some View {
        HStack(spacing: Theme.spaceMD) {
            Group {
                if step.done {
                    Image(systemName: "checkmark")
                        .font(Theme.caption).fontWeight(.bold)
                        .foregroundColor(Theme.onAccent)
                        .frame(width: mark, height: mark)
                        .background(Theme.accent).clipShape(Circle())
                } else {
                    Circle().stroke(Theme.border, lineWidth: 1)
                        .frame(width: mark, height: mark)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.title)
                    .font(Theme.body).fontWeight(step.done ? Font.Weight.regular : Font.Weight.semibold)
                    .foregroundColor(step.done ? Theme.textSecondary : Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !step.done, let detail = step.detail {
                    Text(detail)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if let progress = step.progressLabel {
                Text(progress).font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .padding(.vertical, Theme.spaceXS)
        .accessibilityElement(children: .combine)
        .accessibilityValue(step.done ? "Done" : "Not done")
    }
}

// MARK: - Header

/// The top of your own Profile: avatar, name, handle, the nights line, Edit and Settings.
/// At accessibility text sizes the avatar and the two buttons share the first line and the name
/// block gets the full width under them. Side by side, the 64pt avatar and the two 36pt buttons
/// squeezed the nights line to one word per line ("19 nights · / 10 spots / ranked") and left an
/// empty block beside the avatar.
struct ProfileHeader: View {
    let avatarUrl: String?
    let initial: String
    let name: String
    let username: String
    let statsLine: String?
    let onEdit: () -> Void
    let onSettings: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                HStack(spacing: 13) {
                    avatar
                    Spacer(minLength: 0)
                    buttons
                }
                nameBlock
            }
        } else {
            HStack(spacing: 13) {
                avatar
                nameBlock
                Spacer()
                buttons
            }
        }
    }

    private var avatar: some View {
        AvatarView(url: avatarUrl, initial: initial, size: 64)
    }

    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(Theme.score).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text("@\(username)")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
            if let statsLine {
                Text(statsLine)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Button(action: onEdit) { circleIcon("pencil") }
            .accessibilityLabel("Edit profile")
        // Blocked users, Log out, Delete account and the rest live in Settings.
        Button(action: onSettings) { circleIcon("gearshape") }
            .accessibilityLabel("Settings")
    }

    private func circleIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(Theme.body.weight(.semibold))
            // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundColor(Theme.accent)
            .frame(width: 36, height: 36)
            .background(Theme.accentWash).clipShape(Circle())
    }
}

/// The leading icon of Profile's row cards (Want to try, Map of places, Friend leaderboard,
/// Follow requests, Private account). One column width for every glyph, so the titles beside
/// them start at the same x: each glyph's own width put every title somewhere else.
struct ProfileRowIcon: View {
    let name: String
    /// Wide enough for the widest glyph used ("person.badge.plus") at every text size.
    @ScaledMetric(relativeTo: .body) private var column: CGFloat = 26

    var body: some View {
        Image(systemName: name)
            .font(Theme.body)
            .foregroundColor(Theme.accent)
            .frame(width: column)
            .accessibilityHidden(true)
    }
}

// MARK: - Stat components

/// A row of stat tiles: side by side at normal text sizes, one per line at accessibility sizes,
/// where two or three across would cut their labels. Tiles in a row share a height.
struct StatRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: () -> Content
    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 10) { content() }
        } else {
            HStack(spacing: 10) { content() }
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct StatCard: View {
    let icon: String
    let label: String
    let value: String
    var sub: String? = nil
    var accent: Bool = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).font(Theme.body).foregroundColor(Theme.accent)
            Text(value).font(Theme.display).foregroundColor(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.5)
                .padding(.top, 4)
            // Wraps between words instead of being cut off at large text sizes.
            Text(sub ?? label).font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(14)
        .background(accent ? Theme.accentWash : Theme.surface)
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(accent ? Theme.accentWash : Theme.border, lineWidth: 1))
    }
}

/// One earned badge: the medal, the badge name, the tier, and how far to the next tier
/// ("12 to Platinum"; the count at Diamond). Read-only at launch: tapping does nothing.
struct BadgeTile: View {
    let badge: BadgeProgress
    var body: some View {
        VStack(spacing: Theme.spaceXS) {
            if let tier = badge.tier {
                BadgeMedal(kind: badge.kind, tier: tier)
                    .padding(.bottom, Theme.spaceXS)
            }
            Text(badge.kind.displayName)
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
            if let tier = badge.tier {
                Text(tier.displayName)
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
            }
            if let caption = badge.progressCaption {
                Text(caption)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(Theme.spaceMD)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.accessibilityLabel)
    }
}

/// A badge medal: a disc in the tier's pastel, shaded light to dark with the middle kept on the
/// mid tone, a 1 pt rim in the dark tone so the disc keeps its edge on the light surface, and
/// the kind's symbol in the tier's ink (4.5:1 or more on the whole disc). Drawn from
/// `BadgeTier.metal(darkMode:)` through `Theme.metal`. Decoration: the tile carries the label.
struct BadgeMedal: View {
    let kind: BadgeKind
    let tier: BadgeTier
    @ScaledMetric(relativeTo: .title3) private var size: CGFloat = 48

    var body: some View {
        let ink = Theme.metal(tier)
        ZStack {
            Circle().fill(LinearGradient(stops: [
                Gradient.Stop(color: ink.light, location: 0),
                Gradient.Stop(color: ink.mid, location: 0.35),
                Gradient.Stop(color: ink.mid, location: 0.7),
                Gradient.Stop(color: ink.dark, location: 1),
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().strokeBorder(ink.dark, lineWidth: 1)
            Image(systemName: kind.symbol)
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .foregroundColor(ink.ink)
                .frame(width: size * 0.48, height: size * 0.48)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A plain numbered row for a top-N list: position, name, an optional line under it, and a count.
struct RankedStatRow: View {
    let index: Int
    let title: String
    var detail: String? = nil
    var sub: String? = nil
    var starred: Bool = false
    let count: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The name, its detail and the ★ as one run of text, so the star always follows the last
    /// word. As a separate view beside the text it took a share of the row's width: the name
    /// wrapped early ("Juniper / Room") and the star floated in the gap between the two lines.
    private var titleLine: Text {
        var line = Text(title).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text) +
            Text(detail.map { " · \($0)" } ?? "").font(Theme.caption).foregroundColor(Theme.textSecondary)
        if starred {
            // A no-break space keeps the star on the last word's line.
            line = line + Text("\u{00A0}") +
                Text(Image(systemName: "star.fill")).font(Theme.caption).foregroundColor(Theme.fine)
            // A label on the star's own segment is lost once the segments are joined (VoiceOver
            // read "Juniper Room ￼"), so the joined line carries it.
            line = line.accessibilityLabel(title + (detail.map { " · \($0)" } ?? "") + ", Highlight")
        }
        return line
    }

    var body: some View {
        // At accessibility sizes the count moves under the text and the sub line wraps, so the
        // name gets the row's width: beside the count it broke mid-word ("Dumplin g Den") and the
        // sub line was cut to "Nights aver…".
        let stacked = typeSize.isAccessibilitySize
        HStack(spacing: 10) {
            Text("\(index)").font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                titleLine
                    .fixedSize(horizontal: false, vertical: true)
                if let sub = sub, !sub.isEmpty {
                    Text(sub).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .lineLimit(stacked ? nil : 1)
                        .fixedSize(horizontal: false, vertical: stacked)
                }
                if stacked {
                    Text("\(count)×").font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
            Spacer(minLength: 0)
            if !stacked {
                Text("\(count)×").font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }
}

/// One labelled bar: a leading glyph, a name, a track filled in proportion, and the count.
struct StatBarRow<Lead: View>: View {
    let label: String
    let count: Int
    let maxCount: Int
    let fill: Color
    var labelWidth: CGFloat = 64
    @ViewBuilder var lead: () -> Lead
    @Environment(\.dynamicTypeSize) private var typeSize
    /// How much larger than standard the text is, so the name's column grows with it.
    @ScaledMetric(relativeTo: .caption) private var textScale: CGFloat = 1

    var body: some View {
        // At accessibility text sizes the bar goes under the name, which then keeps its word whole.
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    HStack(spacing: 10) {
                        lead()
                        name
                        Spacer(minLength: 0)
                        total
                    }
                    bar
                }
            } else {
                HStack(spacing: 10) {
                    lead()
                    name.frame(width: labelWidth * textScale, alignment: .leading)
                    bar
                    total
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(count)")
    }

    private var name: some View {
        Text(label).font(Theme.caption).foregroundColor(Theme.text)
    }

    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.border)
                if count > 0 {
                    Capsule().fill(fill)
                        .frame(width: geo.size.width * CGFloat(count) / CGFloat(max(1, maxCount)))
                }
            }
        }
        .frame(height: 8)
    }

    private var total: some View {
        Text("\(count)").font(Theme.caption).foregroundColor(Theme.textSecondary)
            .frame(minWidth: 24, alignment: .trailing)
    }
}

/// Nights per score band. Colors come from `band(for:)`, never picked here.
struct ScoreBandBars: View {
    let counts: [Bucket: Int]
    var body: some View {
        let maxCount = max(1, counts.values.max() ?? 1)
        VStack(spacing: 10) {
            ForEach([Bucket.loved, .fine, .meh], id: \.self) { bucket in
                let band = band(for: bucket)
                StatBarRow(label: band.label, count: counts[bucket] ?? 0, maxCount: maxCount,
                           fill: band.color, labelWidth: 76) {
                    Circle().fill(band.color).frame(width: 9, height: 9)
                }
            }
        }
    }
}

/// Stops per category, skipping the categories with none.
struct CategoryBars: View {
    let counts: [Category: Int]
    /// As wide as the icons at the current text size, so the names line up.
    @ScaledMetric(relativeTo: .body) private var iconColumn: CGFloat = 20
    var body: some View {
        let maxCount = max(1, counts.values.max() ?? 1)
        VStack(spacing: 10) {
            ForEach(Category.allCases) { cat in
                let n = counts[cat] ?? 0
                if n > 0 {
                    StatBarRow(label: cat.label, count: n, maxCount: maxCount, fill: Theme.accent) {
                        // Drawn to fit the column: at its font size the wider glyphs (Activity's
                        // ticket, Coffee's cup) spilled past the column's sides at XL text,
                        // out past the page margin and into their names.
                        Image(systemName: cat.icon)
                            .resizable().scaledToFit()
                            .foregroundColor(Theme.accent)
                            .frame(width: iconColumn, height: iconColumn)
                    }
                }
            }
        }
    }
}

/// The soft failure line for stats that couldn't reach the server, with a way to retry.
struct HistoryStatusLine: View {
    @ObservedObject var history: ProfileStatsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Couldn't load your full history. Showing what's on this device.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: { Task { await history.load() } }) {
                Text("Try again")
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "1 night", "3 nights".
func countLabel(_ n: Int, _ unit: String) -> String {
    "\(n) \(unit)\(n == 1 ? "" : "s")"
}

/// One decimal, or an em dash when there is no score.
func scoreText(_ score: Double?) -> String {
    score.map { String(format: "%.1f", $0) } ?? "—"
}


/// Spinner beside the year card's summary: only while the first load is still running AND there
/// are nights to count. With no nights it sat next to "No nights logged yet this year." forever.
func yearCardShowsSpinner(isFirstLoad: Bool, nightCount: Int) -> Bool {
    isFirstLoad && nightCount > 0
}

/// The year card switches from a row (icon | text | "See it →") to a column at accessibility text
/// sizes. In the row, the 36 pt icon and the trailing link squeezed the title to one word per line
/// and the card was cut off at the bottom.
func yearCardStacks(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

/// Which layout the year card drew (true: column). Only tests read it.
struct YearCardStackedKey: PreferenceKey {
    static let defaultValue: Bool? = nil
    static func reduce(value: inout Bool?, nextValue: () -> Bool?) { value = nextValue() ?? value }
}

/// The year-in-review card's contents. Row layout at normal sizes; at accessibility sizes a column
/// where the title, summary and "See it →" each get the card's full width and grow to any height.
///
/// It reads the text size from its own environment, like `StatRow`. It used to be handed
/// `stacked` by ProfileView, read from ProfileView's environment: wherever the card was built
/// outside ProfileView's own body (the Profile screenshot fixture builds it from a bare
/// `ProfileView` value), that read gave the default size, so the card stayed a row at XL.
struct YearCardLabel: View {
    let title: String
    let summary: String
    let showsSpinner: Bool
    @Environment(\.dynamicTypeSize) private var size

    private var stacked: Bool { yearCardStacks(at: size) }

    var body: some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    icon
                    titleText
                    summaryLine
                    seeIt
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Theme.spaceMD) {
                    icon
                    VStack(alignment: .leading, spacing: 2) {
                        titleText
                        summaryLine
                    }
                    Spacer(minLength: 0)
                    seeIt
                }
            }
        }
        .padding(14)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .preference(key: YearCardStackedKey.self, value: stacked)
    }

    private var icon: some View {
        Image(systemName: "calendar")
            .font(Theme.body.weight(.semibold))
            // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundColor(Theme.accent)
            .frame(width: 36, height: 36)
            .background(Theme.accentWash).clipShape(Circle())
    }

    private var titleText: some View {
        Text(title)
            .font(Theme.title).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var summaryLine: some View {
        HStack(spacing: 6) {
            Text(summary).font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if showsSpinner {
                ProgressView().scaleEffect(0.6).frame(width: 12, height: 12)
            }
        }
    }

    private var seeIt: some View {
        Text("See it →")
            .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            .fixedSize(horizontal: false, vertical: true)
    }
}
