import SwiftUI

struct ProfileView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @StateObject private var profile = ProfileModel()
    @StateObject private var history = ProfileStatsModel()
    @State private var showEdit = false
    @State private var showYear = false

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
                        .font(.system(size: 22, weight: .semibold, design: .serif)).foregroundColor(Theme.ink)
                    Text("@\(auth.currentUsername)")
                        .font(.system(size: 12.5)).foregroundColor(Theme.muted)
                    Text("\(countLabel(st.nightCount, "night")) · \(countLabel(st.spotCount, "spot")) ranked")
                        .font(.system(size: 12)).foregroundColor(Theme.muted)
                }
                Spacer()
                Button(action: { showEdit = true }) {
                    Image(systemName: "pencil")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.rose)
                        .frame(width: 36, height: 36)
                        .background(Theme.blush).clipShape(Circle())
                }
            }
            .padding(.bottom, profile.bio.isEmpty && profile.tasteTags.isEmpty ? 20 : 12)

            if !profile.bio.isEmpty {
                Text(profile.bio)
                    .font(.system(size: 13.5)).foregroundColor(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, profile.tasteTags.isEmpty ? 20 : 10)
            }

            if !profile.tasteTags.isEmpty {
                WrapHStack(spacing: 6) {
                    ForEach(profile.tasteTags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 11.5, weight: .medium)).foregroundColor(Theme.wine)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.blush).clipShape(Capsule())
                    }
                }
                .padding(.bottom, 20)
            }

            statTiles(st)
            yearCard(nights)

            if history.phase == .failed {
                HistoryStatusLine(history: history).padding(.top, 12)
            }

            if st.nightCount == 0 {
                VStack(spacing: 8) {
                    Image(systemName: "heart").font(.system(size: 26)).foregroundColor(Theme.line)
                    Text("No nights logged yet. Tap + to log your first.")
                        .font(.system(size: 13.5)).foregroundColor(Theme.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, 24)
            } else {
                peopleSection(st)
                placesSection(st)
                bandsSection(st)
                categoriesSection(st)
            }

            Button(action: { auth.logOut() }) {
                Text("Log out")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Theme.rose)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 90)
        .task { await profile.load() }
        .task { await history.load() }
        .sheet(isPresented: $showEdit) {
            EditProfileView(profile: profile, auth: auth, isPresented: $showEdit)
        }
        .sheet(isPresented: $showYear) {
            YearInReviewView(model: model, history: history, isPresented: $showYear)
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
            StatCard(icon: "chart.line.uptrend.xyaxis", label: "Avg night", value: scoreText(st.avg), accent: true)
            StatCard(icon: "trophy", label: "Top night", value: scoreText(st.best?.score), sub: st.best?.title)
        }
        .padding(.top, 10)
        HStack(spacing: 10) {
            StatCard(icon: "flame", label: "Weeks in a row", value: st.currentStreak.map { "\($0)" } ?? "—")
            StatCard(icon: "flame", label: "Longest weekly streak", value: st.longestStreak.map { "\($0)" } ?? "—")
        }
        .padding(.top, 10)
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
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.rose)
                    .frame(width: 36, height: 36)
                    .background(Theme.blush).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(String(year)) in review")
                        .font(.system(size: 17, weight: .semibold, design: .serif)).foregroundColor(Theme.ink)
                    HStack(spacing: 6) {
                        Text(summary).font(.system(size: 12)).foregroundColor(Theme.muted)
                        if history.isFirstLoad {
                            ProgressView().scaleEffect(0.6).frame(width: 12, height: 12)
                        }
                    }
                }
                Spacer(minLength: 0)
                Text("See it →")
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.rose)
            }
            .padding(14)
            .background(Theme.cream)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
    }

    // MARK: Sections

    /// Rows bring 10 pt of their own padding, so a title above a row list passes a smaller `bottom`.
    private func sectionTitle(_ text: String, bottom: CGFloat = 12) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .bold)).foregroundColor(Theme.muted)
            .padding(.top, 24).padding(.bottom, bottom)
    }

    @ViewBuilder
    private func peopleSection(_ st: NightStats) -> some View {
        if !st.people.isEmpty {
            sectionTitle("WHO YOU GO WITH", bottom: 2)
            ForEach(Array(st.people.prefix(3).enumerated()), id: \.element.id) { i, p in
                RankedStatRow(index: i + 1, title: p.name,
                              sub: p.avg.map { "Nights average \(scoreText($0))" },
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
            Image(systemName: icon).font(.system(size: 16)).foregroundColor(Theme.rose)
            Text(value).font(.system(size: 30, weight: .semibold, design: .serif)).foregroundColor(Theme.ink)
                .padding(.top, 4)
            Text(sub ?? label).font(.system(size: 11.5)).foregroundColor(Theme.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(accent ? Theme.blush : Theme.cream)
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(accent ? Theme.blush : Theme.line, lineWidth: 1))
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
            Text("\(index)").font(.system(size: 12.5, weight: .semibold)).foregroundColor(Theme.muted)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    (Text(title).font(.system(size: 14.5, weight: .semibold)).foregroundColor(Theme.ink) +
                     Text(detail.map { " · \($0)" } ?? "").font(.system(size: 12.5)).foregroundColor(Theme.muted))
                    if starred {
                        Image(systemName: "star.fill").font(.system(size: 10)).foregroundColor(Theme.amber)
                            .accessibilityLabel("Highlight")
                    }
                }
                if let sub = sub, !sub.isEmpty {
                    Text(sub).font(.system(size: 11.5)).foregroundColor(Theme.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Text("\(count)×").font(.system(size: 12.5)).foregroundColor(Theme.muted)
        }
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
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
            Text(label).font(.system(size: 13)).foregroundColor(Theme.ink)
                .frame(width: labelWidth, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.line)
                    if count > 0 {
                        Capsule().fill(fill)
                            .frame(width: geo.size.width * CGFloat(count) / CGFloat(max(1, maxCount)))
                    }
                }
            }
            .frame(height: 8)
            Text("\(count)").font(.system(size: 12)).foregroundColor(Theme.muted)
                .frame(minWidth: 24, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(count)")
    }
}

/// Nights per score band. Colors come from `BANDS`, never picked here.
struct ScoreBandBars: View {
    let counts: [Bucket: Int]
    var body: some View {
        let maxCount = max(1, counts.values.max() ?? 1)
        VStack(spacing: 10) {
            ForEach([Bucket.loved, .fine, .meh], id: \.self) { bucket in
                if let band = BANDS[bucket] {
                    StatBarRow(label: band.label, count: counts[bucket] ?? 0, maxCount: maxCount,
                               fill: band.color, labelWidth: 76) {
                        Circle().fill(band.color).frame(width: 9, height: 9)
                    }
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
                    StatBarRow(label: cat.label, count: n, maxCount: maxCount, fill: Theme.rose) {
                        Image(systemName: cat.icon).font(.system(size: 15)).foregroundColor(Theme.rose)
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
                .font(.system(size: 12.5)).foregroundColor(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: { Task { await history.load() } }) {
                Text("Try again")
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.rose)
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
