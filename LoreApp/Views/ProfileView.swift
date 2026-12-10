import SwiftUI
import LoreCore

struct ProfileView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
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

    var body: some View {
        let nights = history.nights(with: model)
        let st = NightStats(nights: nights)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                AvatarView(url: profile.avatarUrl,
                           initial: String(auth.currentUsername.prefix(1)).uppercased(),
                           size: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.displayName.isEmpty ? auth.currentUsername : profile.displayName)
                        .font(Theme.score).foregroundColor(Theme.text)
                    Text("@\(auth.currentUsername)")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    Text("\(countLabel(st.nightCount, "night")) · \(countLabel(st.spotCount, "spot")) ranked")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                Spacer()
                Button(action: { showEdit = true }) {
                    Image(systemName: "pencil")
                        .font(Theme.body.weight(.semibold))
                        // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .foregroundColor(Theme.accent)
                        .frame(width: 36, height: 36)
                        .background(Theme.accentWash).clipShape(Circle())
                }
                .accessibilityLabel("Edit profile")
                // Blocked users, Log out, Delete account and the rest live in Settings.
                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape")
                        .font(Theme.body.weight(.semibold))
                        // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .foregroundColor(Theme.accent)
                        .frame(width: 36, height: 36)
                        .background(Theme.accentWash).clipShape(Circle())
                }
                .accessibilityLabel("Settings")
            }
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

            statTiles(st)
            yearCard(nights)
            badgesSection

            Button(action: { showWantToTry = true }) {
                HStack(spacing: 9) {
                    Image(systemName: "bookmark").foregroundColor(Theme.accent)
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
                    Image(systemName: "map").foregroundColor(Theme.accent)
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

            Button(action: { showLeaderboard = true }) {
                HStack(spacing: Theme.spaceSM) {
                    Image(systemName: "trophy").foregroundColor(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Friend leaderboard")
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        Text("See who's logged the most nights")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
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
            // Follow requests and the Private account switch.
            AccountPrivacySection(privacy: privacy)
                .padding(.top, 10)

            if history.phase == .failed {
                HistoryStatusLine(history: history).padding(.top, 12)
            }

            if st.nightCount == 0 {
                VStack(spacing: 8) {
                    Image(systemName: "heart").font(Theme.score).foregroundColor(Theme.border)
                    Text("No nights logged yet. Tap + to log your first.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, 24)
            } else {
                peopleSection(st)
                placesSection(st)
                bandsSection(st)
                categoriesSection(st)
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 90)
        .task { await profile.load() }
        .task { await history.load() }
        .task { await privacy.load() }
        .task { await badges.load() }
        .sheet(isPresented: $showEdit) {
            EditProfileView(profile: profile, auth: auth, isPresented: $showEdit)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(auth: auth, profile: profile, privacy: privacy, isPresented: $showSettings)
        }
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
                                  nightsToUnlock: model.nightsToUnlockScores)
        }
    }

    // MARK: Tiles

    @ViewBuilder
    private func statTiles(_ st: NightStats) -> some View {
        HStack(spacing: 10) {
            NavigationLink(value: ProfileDestination.nights) {
                StatCard(icon: "heart", label: "Nights logged", value: "\(st.nightCount)")
            }
            .buttonStyle(.plain)
            NavigationLink(value: ProfileDestination.spots) {
                StatCard(icon: "mappin", label: "Spots ranked", value: "\(st.spotCount)")
            }
            .buttonStyle(.plain)
        }
        HStack(spacing: 10) {
            StatCard(icon: "chart.line.uptrend.xyaxis", label: "Avg night",
                     value: model.nightScoresVisible ? scoreText(st.avg) : "—", accent: true)
            StatCard(icon: "trophy", label: "Top night",
                     value: model.nightScoresVisible ? scoreText(st.best?.score) : (st.best == nil ? "—" : "#1"),
                     sub: st.best?.title)
        }
        .padding(.top, 10)
        HStack(spacing: 10) {
            StatCard(icon: "flame", label: "Weeks in a row", value: st.currentStreak.map { "\($0)" } ?? "—")
            StatCard(icon: "flame", label: "Longest weekly streak", value: st.longestStreak.map { "\($0)" } ?? "—")
        }
        .padding(.top, 10)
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
        return Button(action: { showYear = true }) {
            HStack(spacing: 12) {
                Image(systemName: "calendar")
                    .font(Theme.body.weight(.semibold))
                    // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .foregroundColor(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.accentWash).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(String(year)) in review")
                        .font(Theme.title).foregroundColor(Theme.text)
                    HStack(spacing: 6) {
                        Text(summary).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        if history.isFirstLoad {
                            ProgressView().scaleEffect(0.6).frame(width: 12, height: 12)
                        }
                    }
                }
                Spacer(minLength: 0)
                Text("See it →")
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            }
            .padding(14)
            .background(Theme.surface)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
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

// MARK: - Stat components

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
                .padding(.top, 4)
            Text(sub ?? label).font(Theme.caption).foregroundColor(Theme.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
    var body: some View {
        HStack(spacing: 10) {
            Text("\(index)").font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    (Text(title).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text) +
                     Text(detail.map { " · \($0)" } ?? "").font(Theme.caption).foregroundColor(Theme.textSecondary))
                    if starred {
                        Image(systemName: "star.fill").font(Theme.caption).foregroundColor(Theme.fine)
                            .accessibilityLabel("Highlight")
                    }
                }
                if let sub = sub, !sub.isEmpty {
                    Text(sub).font(Theme.caption).foregroundColor(Theme.textSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Text("\(count)×").font(Theme.caption).foregroundColor(Theme.textSecondary)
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
    var body: some View {
        HStack(spacing: 10) {
            lead()
            Text(label).font(Theme.caption).foregroundColor(Theme.text)
                .frame(width: labelWidth, alignment: .leading)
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
            Text("\(count)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                .frame(minWidth: 24, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(count)")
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
    var body: some View {
        let maxCount = max(1, counts.values.max() ?? 1)
        VStack(spacing: 10) {
            ForEach(Category.allCases) { cat in
                let n = counts[cat] ?? 0
                if n > 0 {
                    StatBarRow(label: cat.label, count: n, maxCount: maxCount, fill: Theme.accent) {
                        Image(systemName: cat.icon).font(Theme.body).foregroundColor(Theme.accent)
                            .frame(width: 20)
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
