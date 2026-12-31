import SwiftUI
import LoreCore

/// One calendar year of nights: the counts, the shape of the year, what stood out,
/// and the nights worth remembering. Opened from Profile. All January, the year that ended has your
/// Jan 1 pack at its top (`YearPackCard`).
struct YearInReviewView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var history: ProfileStatsModel
    @ObservedObject var auth: AuthModel
    @Binding var isPresented: Bool
    /// The time it is. Nil: now. Tests and screenshots hold it.
    var clock: Date? = nil
    /// Screenshots: the pack is already opening.
    var opensPack = false
    /// Your own marks only: this page is only ever yours.
    @ObservedObject private var hallOfFame = HallOfFameStore.shared
    @ObservedObject private var pack = JanFirstPackPresenter.shared
    @State private var openPack: JanFirstPackPresenter.Open? = nil
    /// Nil until a year is picked, so the default can follow the data as it loads.
    @State private var pickedYear: Int? = nil
    /// Who was on the year's nights, for "you and your people". Nothing shows until it's here.
    @State private var people = YearPeople()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let calendar = gregorianCalendar()
        let now = clock ?? Date()
        let nights = history.nights(with: model)
        let packYear = HallOfFameMomentData.packYear(hallOfFame.marks, model: model, now: now)
        let years = YearReview.years(for: nights, now: now, calendar: calendar)
        let year = pickedYear ?? YearReview.defaultYear(for: nights, packYear: packYear, now: now, calendar: calendar)
        let review = YearReview(year: year, nights: nights, now: now, calendar: calendar)
        let isCurrent = YearReview.isCurrent(year, now: now, calendar: calendar)
        let hasNights = review.stats.nightCount > 0

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("Your \(String(year))")
                                .font(Theme.score)
                                .foregroundColor(Theme.text)
                            if history.isFirstLoad && hasNights {
                                ProgressView().scaleEffect(0.7)
                            }
                        }
                        Text(isCurrent ? "Every night you've logged this year, so far."
                                       : "Every night you logged that year.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }

                    if years.count > 1 {
                        WrapHStack(spacing: 6) {
                            ForEach(years, id: \.self) { y in
                                yearChip(y, on: y == year)
                            }
                        }
                    }

                    if let packYear, packYear == year {
                        YearPackCard(year: packYear, seen: packSeen(packYear)) {
                            FaceliftHaptics.play(.open)
                            openPack = JanFirstPackPresenter.Open(year: packYear)
                        }
                    }

                    if history.phase == .failed {
                        HistoryStatusLine(history: history)
                    }

                    if hasNights {
                        YearReviewContent(review: review, calendar: calendar, showScores: model.nightScoresVisible,
                                          awardNights: people.awardNights(review.stats.nights, local: model.db.nightTags,
                                                                          hidesSharing: OwnNightVisibility.shared.hidesSharing))
                            .task(id: review.stats.nights.map(\.nightId)) {
                                let found = await YearPeople.load(review.stats.nights, local: model.db.nightTags)
                                guard let found, !Task.isCancelled else { return }
                                withAnimation(MotionEnv.still || reduceMotion ? nil : .easeOut(duration: 0.25)) { people = found }
                            }
                    } else if history.isFirstLoad {
                        ScreenLoading(screen: .nights, padding: 50)
                    } else {
                        VStack(spacing: 8) {
                            ScreenStateMark(screen: .nights)
                            Text("No nights logged in \(String(year)) yet. Log one and it'll show up here.")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, 24)
                    }
                }
                .padding(18)
            }
            .loaderFades(history.isFirstLoad && !hasNights)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Year in review")
            .navigationBarTitleDisplayMode(.inline)
            // Solid, so the year scrolling under it never shows behind the title or the clock.
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
        }
        // Its own, not RootView's: a page that's already up can't have one come over it from below.
        .janFirstPackCover($openPack, model: model, auth: auth, clock: clock)
        .onAppear {
            if opensPack, let year = HallOfFameMomentData.packYear(hallOfFame.marks, model: model, now: clock ?? Date()) {
                openPack = JanFirstPackPresenter.Open(year: year)
            }
        }
    }

    private func packSeen(_ year: Int) -> Bool {
        pack.seenYear(userId: SupabaseAPI.shared.userId).map { $0 >= year } ?? false
    }

    private func yearChip(_ y: Int, on: Bool) -> some View {
        Button(action: { pickedYear = y }) {
            Text(String(y))
                .font(Theme.caption.weight(.semibold))
                .foregroundColor(on ? Theme.onAccent : Theme.textSecondary)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(on ? Theme.accent : Theme.surface)
                .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                .clipShape(Capsule())
                .minTapTarget()
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Content

/// Internal (not private) so tests can render it.
struct YearReviewContent: View {
    let review: YearReview
    let calendar: Calendar
    let showScores: Bool
    /// The year's nights with the friends on them, for "you and your people".
    var awardNights: [AwardNight] = []

    /// The streak tile (flame icon): longest run of weeks with a night out this year.
    static let streakTileLabel = "Longest weekly streak"

    /// The tile's number, or "—" when no night has a full date.
    static func streakTileValue(_ longest: Int?) -> String {
        longest.map { "\($0)" } ?? "—"
    }

    var body: some View {
        let st = review.stats
        let highlights = highlightItems

        // Two even rows of two, in `StatRow`s like Profile: tiles in a row share a height, and at
        // accessibility sizes they stack one per line. The longest weekly streak is back in its
        // old place (Ben, Dec 17 2026); the busiest month still shows as the peak column in
        // "Nights by month" just below.
        VStack(spacing: 10) {
            StatRow {
                StatCard(icon: "heart", label: "Nights logged", value: "\(st.nightCount)")
                StatCard(icon: "mappin", label: "Spots", value: "\(st.spotCount)")
            }
            StatRow {
                StatCard(icon: "chart.line.uptrend.xyaxis", label: "Avg night",
                         value: showScores ? scoreText(st.avg) : "—", accent: true)
                StatCard(icon: "flame", label: Self.streakTileLabel,
                         value: Self.streakTileValue(st.longestStreak),
                         heat: StreakHeatTier(weeks: st.longestStreak ?? 0))
            }
        }

        section("NIGHTS BY MONTH") {
            MonthBars(counts: review.monthCounts, calendar: calendar)
                .padding(14)
                .background(Theme.surface)
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
        }

        if !highlights.isEmpty {
            section("WHAT STOOD OUT") {
                VStack(spacing: 0) {
                    ForEach(Array(highlights.enumerated()), id: \.offset) { i, item in
                        HighlightRow(item: item, isLast: i == highlights.count - 1)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(Theme.surface)
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
            }
        }

        YearAwardsSection(year: review.year, nights: awardNights)

        if st.scoredCount > 0 {
            section("HOW THE NIGHTS LANDED") {
                ScoreBandBars(counts: st.bandCounts)
                    .padding(14)
                    .background(Theme.surface)
                    .cornerRadius(16)
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
            }
        }

        if !review.topNights.isEmpty {
            section("NIGHTS TO REMEMBER") {
                VStack(spacing: 10) {
                    ForEach(Array(review.topNights.enumerated()), id: \.element.id) { i, night in
                        YearNightCard(night: night, rank: i + 1, showScores: showScores)
                    }
                }
            }
        }

        if let rough = review.roughOne {
            section("AND A ROUGH ONE") {
                YearNightCard(night: rough, rank: nil, showScores: showScores)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            content()
        }
    }

    /// Only claims that the data can back: a "most" needs at least two, a busiest month needs no tie.
    private var highlightItems: [HighlightItem] {
        let st = review.stats
        let months = calendar.standaloneMonthSymbols
        var items: [HighlightItem] = []
        if let p = st.people.first, p.nights >= 2 {
            items.append(HighlightItem(icon: "flame", label: "Most nights out with",
                                       value: p.name, trailing: "\(p.nights)×"))
        }
        if let p = st.places.first, p.visits >= 2 {
            items.append(HighlightItem(icon: "mappin", label: "Most-visited spot",
                                       value: p.name, trailing: "\(p.visits)×"))
        }
        if let p = review.topHighlight {
            items.append(HighlightItem(icon: "star.fill", isStar: true, label: "The highlight of the most nights",
                                       value: p.name, trailing: "\(p.highlights)×"))
        }
        if let c = review.topCategory {
            items.append(HighlightItem(icon: c.category.icon, label: "You mostly went for",
                                       value: c.category.label, trailing: countLabel(c.stops, "stop")))
        }
        if let m = review.busiestMonth, months.indices.contains(m) {
            items.append(HighlightItem(icon: "calendar", label: "Busiest month",
                                       value: months[m], trailing: countLabel(review.monthCounts[m], "night")))
        }
        if let n = review.longestItinerary {
            items.append(HighlightItem(icon: "point.topleft.down.curvedto.point.bottomright.up",
                                       label: "Longest itinerary",
                                       value: n.title, trailing: countLabel(n.stops.count, "stop")))
        }
        return items
    }
}

// MARK: - You and your people

/// Who was on your nights, and which of them you follow.
struct YearPeople {
    var tags: [String: [NightTag]] = [:]
    var following: Set<String> = []

    /// Nil when it couldn't be read: what was showing stays.
    static func load(_ nights: [StatNight], local: [String: [NightTag]]) async -> YearPeople? {
        let api = SupabaseAPI.shared
        guard api.isLoggedIn, let found = try? await api.fetchNightTags(nightIds: nights.map(\.nightId)) else { return nil }
        let tags = Dictionary(found.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: +)
        let all = nights.flatMap { (tags[$0.nightId.lowercased()] ?? []) + (local[$0.nightId] ?? []) }
        guard let following = try? await api.followingAmong(Array(Set(all.map { $0.friend.id.lowercased() }))) else { return nil }
        return YearPeople(tags: tags, following: Set(following.map { $0.lowercased() }))
    }

    /// The nights as `FriendAwards` reads them: only friends you follow, each at the stops they were at.
    func awardNights(_ nights: [StatNight], local: [String: [NightTag]], hidesSharing: (String?) -> Bool) -> [AwardNight] {
        guard !following.isEmpty else { return [] }
        return nights.map { night in
            let on = (tags[night.nightId.lowercased()] ?? []) + (local[night.nightId] ?? [])
            var seen = Set<String>()
            let friends = on.map(\.friend).filter { friend in
                let id = friend.id.lowercased()
                return following.contains(id) && !SupabaseAPI.shared.isBlocked(id) && seen.insert(id).inserted
            }
            return AwardNight(
                title: night.title, date: night.date, score: night.score,
                isLoved: night.score.map { bandForScore($0).key == .loved } ?? false,
                isOnlyMe: night.isOnlyMe || hidesSharing(night.nightId),
                stops: night.stops.map {
                    AwardStop(id: $0.id, name: $0.name, isBar: $0.category == .drinks || $0.category == .club,
                              isPrivate: PrivatePlace.isPrivate(subtype: $0.subtype), minutes: $0.timeMinutes)
                },
                people: friends.map { friend in
                    // Tagged at some stops: at only those (`peopleAtStop`).
                    let at = Set(on.filter { $0.friend.id.lowercased() == friend.id.lowercased() }.compactMap(\.stopId))
                    return AwardPerson(id: friend.id, name: inviteFirstName(friend.shownName), stopIds: at.isEmpty ? nil : at)
                })
        }
    }
}

/// Up to three lines about you and the friends you went out with most, on the night sky, and Share
/// under them. Not there at all when no line has enough behind it.
struct YearAwardsSection: View {
    let year: Int
    let nights: [AwardNight]
    /// Set by Share; presents the share sheet with the picture.
    @State private var sharing: SharedImage? = nil
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let awards = FriendAwards.awards(nights)
        let shared = FriendAwards.shareable(nights)
        if !awards.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                YearAwardsCard(title: FriendAwards.title, awards: awards)
                if !shared.isEmpty {
                    TextLinkButton(title: "Share") {
                        FaceliftHaptics.answer()
                        sharing = SharedImage(Self.shareImage(year: year, awards: shared, colorScheme: colorScheme,
                                                              scale: displayScale))
                    }
                    .padding(.horizontal, Theme.spaceXS)
                    .accessibilityIdentifier("year.awards.share")
                }
            }
            .shareSheet($sharing)
            .transition(.opacity)
        }
    }

    /// The picture Share sends, made as the weekly recap's is.
    @MainActor
    static func shareImage(year: Int, awards: [FriendAward], colorScheme: ColorScheme, scale: CGFloat) -> UIImage? {
        let renderer = ImageRenderer(content: shareContent(year: year, awards: awards, colorScheme: colorScheme))
        renderer.scale = scale
        return renderer.uiImage
    }

    static func shareContent(year: Int, awards: [FriendAward], colorScheme: ColorScheme) -> some View {
        YearAwardsCard(title: FriendAwards.shareTitle(year: year), awards: awards, signed: true)
            .frame(width: WeeklyRecapView.shareCardWidth)
            .padding(Theme.spaceXL)
            .background(Theme.background)
            .environment(\.colorScheme, colorScheme)
    }
}

/// The lines on Lore's calm sky, the same dark night in light and dark mode.
struct YearAwardsCard: View {
    let title: String
    let awards: [FriendAward]
    /// The shared picture has Lore's name at its foot.
    var signed = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(NightSkyV4Layout.cardSkyRadius), style: .continuous)
        NightSkyPanel(sky: .calm, slot: NightSkySlot(x: 0.5, y: 70, xIsFraction: true)) {
            VStack(alignment: .leading, spacing: Theme.spaceXL) {
                mono(title, size: NightSkyV4Layout.dateSize)
                    .accessibilityAddTraits(.isHeader)
                ForEach(awards) { row($0) }
                if signed {
                    Text("Lore").font(NightSkyType.title(20)).foregroundColor(skyInk(NightSkyInk.title)).onNightSky()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .clipShape(shape)
        .shadow(color: NightSkyType.blockShadow(dark: scheme == .dark), radius: 9, x: 0, y: 6)
    }

    private func row(_ award: FriendAward) -> some View {
        let size = Theme.scaledSize(CGFloat(NightSkyV4Layout.cardTitleSize), relativeTo: .title1, at: typeSize)
        return VStack(alignment: .leading, spacing: 3) {
            mono(award.label.lowercased(), size: NightSkyV4Layout.dateSize)
            Text(award.value)
                .font(NightSkyType.title(size))
                .tracking(-size * 0.02)
                .foregroundColor(skyInk(NightSkyInk.title))
                .fixedSize(horizontal: false, vertical: true)
                .onNightSky(lineHeight: NightSkyType.titleLineHeight(size))
            Text(award.detail)
                .font(.system(size: Theme.scaledSize(CGFloat(NightSkyV4Layout.peopleSize), relativeTo: .subheadline, at: typeSize)))
                .foregroundColor(skyInk(NightSkyInk.with))
                .fixedSize(horizontal: false, vertical: true)
                .onNightSky()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(award.spoken)
    }

    private func mono(_ text: String, size: Double) -> some View {
        Text(text)
            .font(NightSkyType.mono(Theme.scaledSize(CGFloat(size), relativeTo: .caption1, at: typeSize)))
            .foregroundColor(skyInk(NightSkyInk.date))
            .fixedSize(horizontal: false, vertical: true)
            .onNightSky()
    }
}

#if DEBUG
/// `year-awards`: a full year's three lines. `year-awards-few`: someone with two nights, who has one.
/// `year-awards-image`: the picture Share sends. Each also `-dark`. Made-up nights, no network.
struct YearAwardsShot: View {
    static let screens = ["year-awards", "year-awards-dark", "year-awards-few", "year-awards-few-dark",
                          "year-awards-image", "year-awards-image-dark"]
    let name: String

    static func nights(few: Bool) -> [AwardNight] {
        let sam = AwardPerson(id: "sam", name: "Sam"), ava = AwardPerson(id: "ava", name: "Ava")
        func stop(_ name: String, _ minutes: Int) -> AwardStop {
            AwardStop(id: name, name: name, isBar: true, minutes: minutes)
        }
        let late = AwardNight(title: "WV Holiday Bar Crawl", date: "2026-12-19", score: 9.6, isLoved: true,
                              stops: [stop("Dante", 21 * 60), stop("Employees Only", 3 * 60 + 40)], people: [ava])
        if few {
            return [late, AwardNight(title: "Dinner at Dante", date: "2026-12-04", score: 8, isLoved: true,
                                     stops: [stop("Dante", 20 * 60)], people: [sam])]
        }
        return [late] + (1...6).map {
            AwardNight(title: "Smalls again", date: "2026-0\($0)-14", score: 8, isLoved: true,
                       stops: [stop("Smalls", 22 * 60)], people: [sam])
        }
    }

    var body: some View {
        let dark = name.hasSuffix("-dark")
        let nights = Self.nights(few: name.contains("-few"))
        ScrollView {
            if name.contains("-image") {
                YearAwardsSection.shareContent(year: 2026, awards: FriendAwards.shareable(nights),
                                               colorScheme: dark ? .dark : .light)
            } else {
                YearAwardsSection(year: 2026, nights: nights).padding(18)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(dark ? .dark : .light)
    }
}

/// Year in review on January 6 with the Jan 1 pack in it, for someone who has already had a night in
/// the new year (each also `-dark`): `year-pack`, the page; `year-pack-few`, the same for someone with
/// three nights, too few for Year in review without the pack; `year-pack-open`, the pack over the page;
/// `year-pack-profile`, the card on Profile that opens it. Made-up nights, no network.
struct YearPackShot: View {
    static let bases = ["year-pack", "year-pack-few", "year-pack-open", "year-pack-profile"]
    static let screens = bases + bases.map { $0 + "-dark" }

    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @StateObject private var history = ProfileStatsModel()
    @State private var ready = false

    static let now = gregorianCalendar().date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 11)) ?? Date()
    static let marked = ["n1", "n5", "n10"]

    private var base: String { name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name }

    static func database(few: Bool) -> AppDatabase {
        var db = ProfileShots.rileyDatabase
        if few {
            db.evenings = db.evenings.filter { marked.contains($0.key) }
            db.eveningRank = db.eveningRank.filter { marked.contains($0) }
            db.items = db.items.filter { marked.contains($0.value.eveningId) }
        }
        db.evenings["jan"] = Evening(id: "jan", title: "First one of the year", person: "Sam", date: "2027-01-02", stopIds: [])
        db.eveningRank.append("jan")
        db.eveningBucket["jan"] = .fine
        return db
    }

    static func marks(_ db: AppDatabase) -> [HallOfFameMark] {
        marked.compactMap { id in db.evenings[id].map { HallOfFameMark(nightId: id, day: $0.date) } }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if ready { content }
        }
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
        .task {
            model.db = Self.database(few: base == "year-pack-few")
            HallOfFameStore.shared.setForScreenshots(Self.marks(model.db))
            auth.currentUsername = "riley"
            // Not opened yet, whatever a simulator with an old account on it remembers.
            if let me = SupabaseAPI.shared.userId {
                UserDefaults.standard.removeObject(forKey: JanFirstPackPresenter.seenKey(me))
            }
            // Signed out this returns at once.
            await history.load()
            ready = true
        }
    }

    @ViewBuilder private var content: some View {
        switch base {
        case "year-pack-profile":
            VStack(spacing: 0) {
                HeaderView(tab: .profile, followRequests: 0)
                ProfileView(model: model, auth: auth, profileTab: .constant(.nights), scrollRequest: .constant(nil),
                            headerSheet: .constant(nil), fixture: profile)
                TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
            }
        case "year-pack-open":
            // As Profile opens it: the page is a sheet, and the pack comes up over that.
            Color.clear.sheet(isPresented: .constant(true)) { page(opensPack: true) }
        default:
            page(opensPack: false)
        }
    }

    private var profile: ProfileFixture {
        var riley = ProfileV2Shots.ownFixture(tab: .nights)
        riley.now = Self.now
        return riley
    }

    private func page(opensPack: Bool) -> some View {
        YearInReviewView(model: model, history: history, auth: auth, isPresented: .constant(true),
                         clock: Self.now, opensPack: opensPack)
    }
}
#endif

// MARK: - Pieces

struct HighlightItem {
    let icon: String
    var isStar: Bool = false
    let label: String
    let value: String
    let trailing: String
}

/// Internal (not private) so tests can render it.
struct HighlightRow: View {
    let item: HighlightItem
    let isLast: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The icon's column. The text starts `columnGap` after it.
    static let iconColumn: CGFloat = 22
    static let columnGap: CGFloat = 10

    var body: some View {
        HStack(spacing: Self.columnGap) {
            Image(systemName: item.icon).font(Theme.body)
                // Its column is a fixed 22pt: past xLarge the glyph spilled over the text (the
                // star touched "Blue Hour").
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundColor(item.isStar ? Theme.fine : Theme.accent)
                .frame(width: Self.iconColumn)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.label).font(Theme.caption).foregroundColor(Theme.textSecondary)
                Text(item.value).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                // At accessibility sizes the count goes under the value, so the value gets the
                // row's width instead of breaking mid-word beside it.
                if typeSize.isAccessibilitySize {
                    Text(item.trailing).font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize {
                Text(item.trailing).font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            if !isLast { Rectangle().fill(Theme.border).frame(height: 1) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.label) \(item.value), \(item.trailing)")
    }
}

/// Nights per month as slim columns on one baseline. One series, so one color and no legend;
/// each column carries its own count, with the peak set in ink.
/// Internal (not private) so tests can read its text-size cap.
struct MonthBars: View {
    let counts: [Int]
    let calendar: Calendar
    private let plotHeight: CGFloat = 56

    var body: some View {
        let peak = max(1, counts.max() ?? 1)
        let initials = calendar.veryShortStandaloneMonthSymbols
        VStack(spacing: 4) {
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(counts.indices, id: \.self) { i in
                        VStack(spacing: 2) {
                            if counts[i] > 0 {
                                Text("\(counts[i])")
                                    .font(Theme.caption.weight(counts[i] == peak ? .semibold : .regular))
                                    .foregroundColor(counts[i] == peak ? Theme.text : Theme.textSecondary)
                                    .lineLimit(1).fixedSize()
                                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                                    .fill(Theme.accent)
                                    .frame(maxWidth: 24)
                                    .frame(height: max(4, plotHeight * CGFloat(counts[i]) / CGFloat(peak)))
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                Rectangle().fill(Theme.border).frame(height: 1)
            }
            HStack(spacing: 4) {
                ForEach(counts.indices, id: \.self) { i in
                    Text(initials.indices.contains(i) ? initials[i] : "")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
        }
        // Twelve one-line columns share the card's width (about 24pt each on a phone). At
        // accessibility sizes the letters and counts didn't fit, so the chart pushed the whole
        // page wider than the screen and cut off its left edge. VoiceOver reads `spokenSummary`.
        .dynamicTypeSize(...Self.maxTextSize)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary)
    }

    /// The chart's largest text size (PR 263's AX5 screenshots).
    static let maxTextSize = DynamicTypeSize.xxxLarge

    private var spokenSummary: String {
        let names = calendar.standaloneMonthSymbols
        let parts = counts.indices.compactMap { i -> String? in
            guard counts[i] > 0, names.indices.contains(i) else { return nil }
            return "\(names[i]) \(counts[i])"
        }
        return "Nights by month. " + parts.joined(separator: ", ")
    }
}

/// A night in the year's list. Same anatomy as `NightCard`, built from a `StatNight`
/// so it can show nights that only exist on the server.
/// Internal (not private) so tests can read its rank column's alignment.
struct YearNightCard: View {
    let night: StatNight
    /// Position within the year. Nil hides the rank column.
    let rank: Int?
    let showScores: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility sizes the card stacks like `NightCard` (rank, then the title and stops
        // at full width, then the pill). Side by side, the title broke mid-word ("Jazz and
        // dumplin / gs"), the trophy touched it, and the stop chips were squeezed to a word per
        // line.
        let stacked = nightCardStacks(at: dynamicTypeSize)
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            if let rank = rank {
                Group {
                    if rank == 1 {
                        Image(systemName: "trophy.fill").font(Theme.body).foregroundColor(Theme.fine)
                            .accessibilityLabel("Best night of the year")
                    } else {
                        // One line: in a fixed 24pt column, "#2" broke into "#" over "2" at XL.
                        Text("#\(rank)")
                            .font(Theme.title)
                            .foregroundColor(Theme.textSecondary)
                            .fixedSize()
                    }
                }
                // Centred in its column beside the title, as before; flush left when stacked.
                .frame(minWidth: 24, alignment: Self.rankAlignment(stacked: stacked))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(night.title)
                    .font(Theme.title)
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                OnlyMeDated(nightId: night.nightId) { byline.font(Theme.caption) }
                if !night.stops.isEmpty {
                    WrapHStack(spacing: 5) {
                        ForEach(Array(night.stops.enumerated()), id: \.offset) { _, s in
                            Chip(name: s.name, icon: s.category.icon, highlight: s.highlight)
                        }
                    }
                    .padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
            ScorePill(score: night.score, band: bandForScore(night.score), hidden: !showScores)
        }
        .padding(12)
        .background(Theme.surface)
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
    }

    /// The rank's place in its 24pt column: centred beside the title at standard sizes (it went
    /// flush left when the column became a minimum width), flush left when the card stacks.
    static func rankAlignment(stacked: Bool) -> Alignment {
        stacked ? .leading : .center
    }

    private var byline: Text {
        let date = Text(formatDateLabel(String(night.date.prefix(10)))).foregroundColor(Theme.textSecondary)
        let person = night.person.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !person.isEmpty else { return date }
        return Text("with ").foregroundColor(Theme.textSecondary) +
            Text(person).foregroundColor(Theme.text).fontWeight(.semibold) +
            Text(" · ").foregroundColor(Theme.textSecondary) + date
    }
}
