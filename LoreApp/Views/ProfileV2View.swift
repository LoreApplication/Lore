import SwiftUI
import LoreCore

// Profile v2 (behind `LaunchFlags.profileV2`, on for the launch build; Noah's mockups, Dec 16):
// yours and other people's profiles as a header, then People · Nights · Gallery.
//
// - People: the layered web with a Web / List toggle (PeopleWebView.swift, PeopleListView.swift).
//   A tap on a face opens a card; its name opens that profile on its People tab, with a
//   breadcrumb row on top ("Noah › Ben › Dante").
// - Nights: your #1 and Lately (ProfileShelf.swift) on top, then a month calendar with a dot on
//   each night out, then every night newest first. The #1 and Lately used to sit above the tabs;
//   Ben and Noah moved them here (Dec 19) so the header is short and the web fits on the first
//   screen.
// - Gallery: every photo from their posted nights, newest first.
//
// On someone else's profile, "You and Ben · 3 weekends in a row" sits under the header when you
// share nights. No follower or following counts anywhere (docs/emotion-guardrails.md).
//
// ProfileView and FriendProfileView switch to these with the flag (or a screenshot fixture);
// with it off they are exactly as on main.

// MARK: - Screenshot data

/// What the v2 pages would load, given up front (DEBUG screenshot screens). Nothing loads.
struct ProfileV2Fixture {
    var circle: CirclePayload
    /// Your own People (`own_people`). Nil: your circle's Lore users.
    var people: OwnPeople? = nil
    /// The people you follow, on your own People tab with no nights yet.
    var follows: [OwnLorePerson] = []
    /// The People tab opens on the web or the list, with this face's card open.
    var peopleMode: PeopleViewMode? = nil
    var peopleSelection: String? = nil
    /// The signed-in person on the screenshot (their face says "You").
    var myId: String? = nil
    var togetherLine: String? = nil
    var togetherNightIds: [String] = []
    /// The friend's #1 for their shelf (nil: no card). ProfileShelf.swift.
    var friendTopNight: ShelfTopNight? = nil
    var initialTab: ProfileV2Tab = .people
}

// MARK: - Loading

/// One profile's circle. A failed call (the function not on the server yet, no connection) or a
/// null reply is an empty circle: never an error on screen.
@MainActor
final class CircleModel: ObservableObject {
    @Published private(set) var circle: CirclePayload = .empty
    @Published private(set) var loaded = false

    let userId: String
    private let fetch: (String) async throws -> CirclePayload?
    private let isFixture: Bool

    init(userId: String, fixture: CirclePayload? = nil,
         fetch: @escaping (String) async throws -> CirclePayload? = { try await SupabaseAPI.shared.fetchCircle(userId: $0) }) {
        self.userId = userId
        self.fetch = fetch
        isFixture = fixture != nil
        if let fixture {
            circle = fixture.normalized(owner: userId)
            loaded = true
        }
    }

    /// Loads, or loads again (your own Profile reloads each time you come back to it).
    func load() async {
        guard !isFixture else { return }
        let result: CirclePayload?
        do {
            result = try await fetch(userId)
        } catch {
            result = nil
        }
        guard !Task.isCancelled else { return }
        // Each person once, at most 8, never the profile's own person. The signed-in person
        // stays when they're in someone else's circle: they show as "You".
        circle = (result ?? .empty).normalized(owner: userId)
        loaded = true
    }
}

/// "You and Ben · 3 weekends in a row": the nights you both posted, from `nights_together`, and
/// their dates for the streak. Nothing shows when there are none or it couldn't load.
@MainActor
final class TogetherLineModel: ObservableObject {
    @Published private(set) var line: String?
    @Published private(set) var nightIds: [String] = []
    private let isFixture: Bool

    init(fixture: ProfileV2Fixture? = nil) {
        isFixture = fixture != nil
        line = fixture?.togetherLine
        nightIds = fixture?.togetherNightIds ?? []
    }

    func load(me: String?, friend: String, name: String) async {
        guard !isFixture else { return }
        guard let me, me.lowercased() != friend.lowercased(),
              let ids = try? await SupabaseAPI.shared.fetchNightsTogether(me, friend), !ids.isEmpty else {
            line = nil
            nightIds = []
            return
        }
        let briefs = (try? await SupabaseAPI.shared.fetchNightBriefs(ids: ids)) ?? []
        guard !Task.isCancelled else { return }
        let streak = WeekendStreak.count(nightDays: briefs.map(\.date), now: Date(), calendar: storedDayCalendar())
        nightIds = ids
        line = ProfileV2Copy.youAnd(name: name, weekendStreak: streak, nightsTogether: ids.count)
    }
}

// MARK: - Back to your own profile

/// A tap on "You" in someone else's circle: RootView switches to your Profile tab, and your
/// Profile opens on People. Never a push of your own profile onto the stack.
final class OwnProfileRouter: ObservableObject {
    static let shared = OwnProfileRouter()

    struct Request: Equatable {
        let id = UUID()
    }

    @Published var request: Request? = nil
}

// MARK: - Breadcrumbs

/// One profile pushed from a circle, with its place in the breadcrumb trail.
struct ProfileV2Stop: Hashable {
    let ref: FriendRef
    let depth: Int
}

/// The trail of profiles walked through circles in this sheet, and how to jump back.
struct ProfileTrail {
    /// First names, oldest first. The first is "you" when the sheet opened from your own circle.
    let names: [String]
    /// A tap on the crumb at this index.
    let jump: (Int) -> Void
}

private struct ProfileTrailKey: EnvironmentKey {
    static let defaultValue: ProfileTrail? = nil
}

extension EnvironmentValues {
    var profileTrail: ProfileTrail? {
        get { self[ProfileTrailKey.self] }
        set { self[ProfileTrailKey.self] = newValue }
    }
}

/// The crumb a profile gets: their first name, else their username.
func profileCrumbName(_ ref: FriendRef) -> String {
    let shown = (ref.displayName?.isEmpty == false ? ref.displayName : nil) ?? ref.username
    return shown.isEmpty ? "Profile" : profileFirstName(shown)
}

/// "Noah › Ben › Dante" at the top of a profile opened from a circle: the trail up to this page,
/// the last five at most with "…" in front. A crumb jumps back to that profile. Hidden when this
/// is the only page.
struct ProfileBreadcrumbRow: View {
    /// This page's place in the trail.
    let depth: Int
    @Environment(\.profileTrail) private var trail

    var body: some View {
        if let trail, depth >= 1, trail.names.count > depth {
            let shown = Breadcrumbs(Array(trail.names.prefix(depth + 1))).visible()
            WrapHStack(spacing: Theme.spaceXS) {
                if let ellipsis = shown.ellipsisIndex {
                    crumbButton("…", label: "Earlier profiles") { trail.jump(ellipsis) }
                    chevron
                }
                ForEach(shown.crumbs, id: \.index) { crumb in
                    if crumb.index == depth {
                        Text(crumb.element)
                            .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.text)
                            .frame(minHeight: Theme.minTarget)
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        crumbButton(crumb.element, label: "Back to \(crumb.element)") { trail.jump(crumb.index) }
                        chevron
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .frame(minHeight: Theme.minTarget)
            .accessibilityHidden(true)
    }

    private func crumbButton(_ title: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.meta).foregroundColor(Theme.accent)
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Tabs

/// People · Nights · Gallery. One row with icons; at sizes where that doesn't fit, one tab per
/// line so no label is cut.
struct ProfileV2TabBar: View {
    @Binding var selection: ProfileV2Tab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The mockups' tabs (`.ptabs`): "people nights gallery", lowercase Gelasio semibold italic
    /// 21, 26 pt apart, 24 pt in; the one you're on in the text colour with a short gradient bar
    /// under it. One under the other when they don't fit side by side.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 26) {
                ForEach(ProfileV2Tab.allCases) { tab in button(tab) }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(ProfileV2Tab.allCases) { tab in button(tab) }
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(Facelift.Colors.background)
        .accessibilityElement(children: .contain)
    }

    static func symbol(_ tab: ProfileV2Tab) -> String {
        switch tab {
        case .people: return "person.3"
        case .nights: return "moon.stars"
        case .gallery: return "square.grid.3x3"
        }
    }

    private func button(_ tab: ProfileV2Tab) -> some View {
        let selected = tab == selection
        return Button {
            withAnimation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion)) { selection = tab }
        } label: {
            Text(tab.title.lowercased())
                .font(Facelift.Fonts.serif(21, relativeTo: .title3))
                .tracking(0.1)
                .foregroundColor(selected ? Facelift.Colors.text : Facelift.Colors.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 1)
                .frame(minHeight: Facelift.minTarget)
                .overlay(alignment: .bottom) {
                    Capsule().fill(Facelift.Gradients.pastel)
                        .frame(width: 20, height: 3)
                        .scaleEffect(x: selected ? 1 : 0, y: 1)
                        .padding(.bottom, 3)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

// MARK: - The facelift profile tile

/// One stat in the tile: "32" over "nights".
struct ProfileTileStat: Identifiable, Equatable {
    let value: String
    let label: String
    var id: String { label }
}

/// The profile header as the mockups draw it (`.phead`): the pastel gradient with a grain and two
/// soft blobs, 36 pt corners at the foot; a dark round avatar with its initial in Gelasio; the
/// name in Gelasio semibold italic 48; @username; and the stats in it, Gelasio numbers over DM
/// Mono labels with a hairline between. Round glass buttons on the right (share, settings).
struct FaceliftProfileTile<Avatar: View, Actions: View>: View {
    let name: String
    let username: String
    let stats: [ProfileTileStat]
    @ViewBuilder let avatar: () -> Avatar
    @ViewBuilder let actions: () -> Actions
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                avatar()
                Spacer(minLength: 0)
                actions()
            }
            Text(name)
                .font(Facelift.Fonts.serif(48, relativeTo: .largeTitle))
                .foregroundColor(Facelift.Colors.ink)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.5)
                .padding(.top, -4).padding(.leading, -1)
                .accessibilityAddTraits(.isHeader)
            if !username.isEmpty {
                Text("@\(username)")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Facelift.Colors.ink.opacity(0.66))
                    .lineLimit(1)
                    .padding(.leading, 1)
            }
            if !stats.isEmpty {
                statsRow.padding(.top, 22)
            }
        }
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { FaceliftTileBackground() }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 36, bottomTrailingRadius: 36, style: .continuous))
    }

    private var statsRow: some View {
        WrapHStack(spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(stat.value)
                            .font(Facelift.Fonts.serifUpright(20, relativeTo: .title3))
                            .tracking(-0.2)
                            .foregroundColor(Facelift.Colors.ink)
                        Text(stat.label)
                            .font(Facelift.Fonts.mono(10.5, relativeTo: .caption2))
                            .foregroundColor(Facelift.Colors.ink.opacity(0.62))
                    }
                    .fixedSize()
                    if index < stats.count - 1 {
                        Rectangle().fill(Facelift.Colors.ink.opacity(0.14)).frame(width: 1)
                            .padding(.horizontal, 16)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The tile's ground: `radial-gradient(130% 120% at 16% 22%, #FFE3EC, #F9A8C9 28%, #FFCBA4 62%,
/// #CDB4F6)`, two white blobs at 32%, and the grain.
struct FaceliftTileBackground: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Color(red: 0xCD / 255, green: 0xB4 / 255, blue: 0xF6 / 255)
                EllipticalGradient(stops: [
                    .init(color: Color(red: 0xFF / 255, green: 0xE3 / 255, blue: 0xEC / 255), location: 0),
                    .init(color: Color(red: 0xF9 / 255, green: 0xA8 / 255, blue: 0xC9 / 255), location: 0.28),
                    .init(color: Color(red: 0xFF / 255, green: 0xCB / 255, blue: 0xA4 / 255), location: 0.62),
                    .init(color: Color(red: 0xCD / 255, green: 0xB4 / 255, blue: 0xF6 / 255), location: 1),
                ], center: .center, startRadiusFraction: 0, endRadiusFraction: 1)
                .frame(width: w * 2.6, height: h * 2.4)
                .position(x: w * 0.16, y: h * 0.22)
                Circle().fill(Color.white.opacity(0.32))
                    .frame(width: 240, height: 240)
                    .position(x: w + 90 - 120, y: -120 + 120)
                Circle().fill(Color.white.opacity(0.32 * 0.55))
                    .frame(width: 130, height: 130)
                    .position(x: w - 70 - 65, y: h + 84 - 65)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .faceliftGrain()
        .accessibilityHidden(true)
    }
}

/// A round glass button on the tile (`.hacts .circ`): 44 pt, white at 42%, ink icon.
struct FaceliftTileButton: View {
    let symbol: String
    let label: String
    var dot = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(Facelift.Colors.ink)
                .frame(width: Facelift.minTarget, height: Facelift.minTarget)
                .background(Circle().fill(Color.white.opacity(0.42)))
                .overlay(alignment: .topTrailing) {
                    if dot { Circle().fill(Facelift.Colors.ink).frame(width: 8, height: 8).offset(x: -6, y: 6) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The tile's avatar (`.hav`): 46 pt, near-black, the initial in Gelasio italic; the photo when
/// there is one.
struct FaceliftTileAvatar: View {
    let initial: String
    let photoURL: String?

    var body: some View {
        ZStack {
            Circle().fill(Facelift.Colors.ink.opacity(0.88))
            Text(initial)
                .font(Facelift.Fonts.serif(22, relativeTo: .title3))
                .foregroundColor(Color(red: 0xFF / 255, green: 0xF3 / 255, blue: 0xEC / 255))
            if let photoURL, let url = URL(string: photoURL) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    default: Color.clear
                    }
                }
            }
        }
        .frame(width: 46, height: 46)
        .clipShape(Circle())
    }
}

// MARK: - Header pieces

/// Avatar, name, @username and "42 nights". At accessibility sizes the avatar goes above.
struct ProfileV2Identity: View {
    let avatar: AnyView
    let name: String
    let username: String
    let nightsLine: String?
    var isPrivate: Bool = false
    /// "· Top 3% in NYC" at the end of the nights line, and what a tap on it does (FriendTopPercent.swift).
    var cityRank: CityRankBucket? = nil
    var onTapRank: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceMD))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceLG))
        layout {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(Theme.nameSerif).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if !username.isEmpty {
                    WrappingText("@\(username)")
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                }
                ProfileNightsRankLine(nights: nightsLine, rank: cityRank, onTapRank: onTapRank)
                if isPrivate {
                    HStack(spacing: Theme.spaceXS) {
                        Image(systemName: "lock").font(Theme.caption).accessibilityHidden(true)
                        Text("Private account").font(Theme.meta)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Top 5% in NYC" and "3-week streak" on one line (wrapping when they don't fit). The streak is
/// on your own profile only, and only from 2 weeks on, worded as on the reveal and the weekly
/// recap (`RankFunCopy.streak`): one week is never a streak. Nothing when neither is there.
struct ProfileV2Highlights: View {
    let cityRank: CityRankBucket?
    let streakWeeks: Int?

    var body: some View {
        let streak = streakWeeks.flatMap { RankFunCopy.streak(weeks: $0) }
        if cityRank != nil || streak != nil {
            WrapHStack(spacing: Theme.spaceLG) {
                if let cityRank {
                    item(symbol: "trophy.fill", text: cityRankLine(cityRank))
                }
                if let streak {
                    item(symbol: "flame.fill", text: streak)
                }
            }
        }
    }

    private func item(symbol: String, text: String) -> some View {
        HStack(spacing: Theme.spaceXS) {
            Image(systemName: symbol).font(Theme.caption).foregroundColor(Theme.accent)
                .accessibilityHidden(true)
            Text(text).font(Theme.meta.weight(.semibold)).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A full-width outlined pill ("Edit profile", "Share profile").
struct ProfileV2Pill: View {
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceXS) {
                Text(title)
                    .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if busy { ProgressView().scaleEffect(0.7) }
            }
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
            .overlay(Capsule().stroke(Theme.fieldBorder, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

/// Two pills side by side, one under the other when they don't fit.
struct ProfileV2PillRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceMD) { content() }
            VStack(spacing: Theme.spaceSM) { content() }
        }
    }
}

/// "You and Ben · 3 weekends in a row" with "See nights".
struct YouAndCard: View {
    let line: String
    let onSeeNights: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spaceMD) {
                text
                Spacer(minLength: 0)
                seeNights
            }
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                text
                seeNights
            }
        }
        .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusMD)
    }

    private var text: some View {
        Text(line)
            .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var seeNights: some View {
        Button(action: onSeeNights) {
            Text("See nights")
                .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.accent)
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Lists the nights you shared")
    }
}

/// A night id, for `.sheet(item:)`.
struct ProfileV2NightID: Identifiable, Equatable {
    let value: String
    var id: String { value }
}

// MARK: - Your profile

/// Your Profile with the flag on: the header ProfileView builds, then one scroll with your
/// nights first at every size of your web (web tiers pick, Dec 19; `ProfileSectionOrder`):
/// - Two of you: your #1, your top 10, your nights, then People as one small card.
/// - Your table: your #1, your top 10, the little cluster, then your nights.
/// - Your orbit and your sky: your top 10 as a strip, the web, then your nights.
/// Nobody tagged yet: no People at all. The web never steps back down (`WebTierStore`).
struct ProfileV2OwnPage: View {
    @ObservedObject var model: AppModel
    let header: AnyView
    let me: CircleOwner
    let photosByNight: [String: [String]]
    let coverControls: [String: NightCoverControl]
    let social: [String: NightSocialCounts]
    @Binding var scrollRequest: ProfileScrollRequest?
    var fixture: ProfileV2Fixture? = nil
    var visit: Int = 0
    /// "Log a night" on the empty People and Nights (Profile's log-last-night action).
    var onLogNight: () -> Void = {}

    @StateObject private var people: OwnPeopleModel
    @ObservedObject private var tiers = WebTierStore.shared
    @ObservedObject private var topShown = TopNightVisibilityStore.shared
    @State private var recap: ProfileV2NightID?
    @State private var shownProfile: FriendRef?
    /// A night just logged, to scroll to once it's on the page.
    @State private var scrollToNight: String?
    /// "All 10" and "All 19": the whole list in place.
    @State private var allTopTen = false
    @State private var allNights = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: AppModel, header: AnyView, me: CircleOwner, photosByNight: [String: [String]],
         coverControls: [String: NightCoverControl], social: [String: NightSocialCounts],
         scrollRequest: Binding<ProfileScrollRequest?>, fixture: ProfileV2Fixture? = nil, visit: Int = 0,
         onLogNight: @escaping () -> Void = {}) {
        self.model = model
        self.header = header
        self.me = me
        self.photosByNight = photosByNight
        self.coverControls = coverControls
        self.social = social
        _scrollRequest = scrollRequest
        self.fixture = fixture
        self.visit = visit
        self.onLogNight = onLogNight
        _people = StateObject(wrappedValue: OwnPeopleModel(
            userId: me.id, fixture: fixture.map { $0.people ?? OwnPeopleModel.fromCircle($0.circle) },
            fixtureFollows: fixture?.follows ?? []))
    }

    /// Your nights, newest first.
    private var timeline: [Evening] {
        let dates = model.db.evenings.mapValues(\.date)
        return profileTimelineNightIds(rankedIds: model.db.eveningRank, dates: dates)
            .compactMap { model.db.evenings[$0] }
    }

    /// The tier your people make, never below the highest you've seen.
    private var tier: WebTier {
        let computed = PeopleWeb.tier(people: people.sections.all, thresholds: tiers.thresholds)
        return WebTierMark.shown(computed: computed, seen: fixture == nil ? tiers.seen : nil)
    }

    private var hasPeople: Bool { people.loaded && !PeopleWeb.tierPeople(people.sections.all).isEmpty }

    private func item(_ ev: Evening, position: Int, scores: [String: Double]) -> ProfileNightItem {
        let names = WebNightPerson.everyone(person: ev.person, tagged: (model.db.nightTags[ev.id] ?? []).map(\.friend))
            .map(\.name)
        return ProfileNightItem(position: position, night: ev, photoURL: photosByNight[ev.id]?.first,
                                score: scores[ev.id].map { String(format: "%.1f", $0) },
                                withLine: names.isEmpty ? "just you" : "with \(WebMomentCopy.names(names))")
    }

    /// Your top 10, best first.
    private var topTen: [ProfileNightItem] {
        let scores = model.nightScoresVisible ? eveningScoresFor(model.db) : [:]
        return model.db.eveningRank.compactMap { model.db.evenings[$0] }.prefix(10).enumerated()
            .map { item($0.element, position: $0.offset + 1, scores: scores) }
    }

    /// "Aug 14 · Westlight · with Sam" under your #1.
    private func topDetail(_ top: ProfileNightItem) -> String {
        let area = top.night.stopIds.lazy.compactMap { self.model.db.items[$0]?.area }
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return [ProfileShelf.shortDay(top.night.date), area, top.withLine].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        let order = ProfileSectionOrder.sections(tier: tier, hasPeople: hasPeople, hasNights: !timeline.isEmpty)
        let top = topTen
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                ForEach(Array(order.enumerated()), id: \.offset) { _, section in
                    sectionView(section, top: top)
                }
                if timeline.isEmpty || !allNights {
                    Color.clear.frame(height: 90)
                }
            }
        }
        .background(Facelift.Colors.background.ignoresSafeArea())
        // A night just logged comes into view (`NightsView` gives each card `ProfileScrollID.night`).
        .task(id: scrollToNight) {
            guard let id = scrollToNight else { return }
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                proxy.scrollTo(ProfileScrollID.night(id), anchor: .center)
            } else {
                withAnimation { proxy.scrollTo(ProfileScrollID.night(id), anchor: .center) }
            }
            scrollToNight = nil
        }
        }
        .task(id: visit) {
            await tiers.load(userId: fixture == nil ? me.id : nil)
            await people.load()
        }
        .task(id: visit) {
            guard fixture == nil else { return }
            await topShown.load()
        }
        // Someone unhidden (or hidden) in Settings: People agrees at once.
        .onReceive(NotificationCenter.default.publisher(for: HiddenPeopleStore.didChange)) { _ in
            people.hiddenChanged()
        }
        // A night just logged: the whole list, scrolled to its card.
        .onChange(of: scrollRequest, initial: true) { _, request in
            guard let request else { return }
            if case .night(let id) = request.target {
                allNights = true
                scrollToNight = id
            }
            scrollRequest = nil
        }
        .sheet(item: $shownProfile) { ref in
            FriendProfileSheet(root: ref, originName: me.firstName)
                .environment(\.nightScoresVisible, model.nightScoresVisible)
        }
        .sheet(item: $recap) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(get: { recap != nil }, set: { if !$0 { recap = nil } }))
        }
    }

    private func open(_ id: String) { recap = ProfileV2NightID(value: id) }

    @ViewBuilder
    private func sectionView(_ section: ProfileSection, top: [ProfileNightItem]) -> some View {
        switch section {
        case .topNight:
            if let first = top.first {
                WebSectionHeading(title: "Your #1")
                OwnTopNightCard(item: first, detail: topDetail(first), onOpen: { open(first.night.id) })
                    .contextMenu {
                        if fixture == nil {
                            Button(topShown.shown ? ProfileShelf.hide : "Show on my profile") {
                                let value = !topShown.shown
                                Task { _ = await topShown.set(value) }
                            }
                        }
                    }
                if !topShown.shown {
                    HiddenTopNightLine { Task { _ = await topShown.set(true) } }
                        .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceSM)
                }
            }
        case .topTenList:
            let rest = Array(top.dropFirst())
            if !rest.isEmpty {
                WebSectionHeading(title: OwnTopTenSection.heading,
                                  action: (title: "All \(top.count)", run: { withAnimation { allTopTen.toggle() } }))
                OwnTopTenSection(items: allTopTen ? rest : Array(rest.prefix(tier == .twoOfYou ? 4 : 3)),
                                 strip: false, onOpen: open)
            }
        case .topTenStrip:
            WebSectionHeading(title: OwnTopTenSection.heading,
                              action: (title: "All \(top.count)", run: { withAnimation { allTopTen.toggle() } }))
            OwnTopTenSection(items: top, strip: !allTopTen, onOpen: open)
        case .people:
            OwnPeopleSection(model: people, me: me, nights: Array(model.db.evenings.values),
                             nightTags: model.db.nightTags, photosByNight: photosByNight,
                             initialMode: fixture?.peopleMode, initialSelection: fixture?.peopleSelection,
                             tier: tier,
                             onOpenProfile: { shownProfile = $0 }, onLogNight: onLogNight)
        case .nights:
            nightsSection
        }
    }

    @ViewBuilder private var nightsSection: some View {
        let nights = timeline
        if nights.isEmpty {
            EmptyStateBlock(copy: EmptyStates.profileNights, onLogNight: onLogNight)
                .padding(.top, Theme.spaceMD)
        } else {
            WebSectionHeading(title: "Your nights",
                              action: (title: allNights ? "Less" : "All \(nights.count)",
                                       run: { withAnimation { allNights.toggle() } }))
            if allNights {
                NightsCalendarView(nights: nights.map { CalendarNight(id: $0.id, day: $0.date, title: $0.title) },
                                   onOpen: { open($0) })
                    .padding(.horizontal, Theme.pageEdge)
                NightsView(model: model, photosByNight: photosByNight, coverControls: coverControls,
                           social: social, showsWeekRecap: fixture == nil, timeline: true)
                    .padding(.top, Theme.spaceMD)
            } else {
                OwnNightsGrid(items: nights.prefix(6).enumerated().map {
                    ProfileNightItem(position: $0.offset + 1, night: $0.element,
                                     photoURL: photosByNight[$0.element.id]?.first, score: nil, withLine: "")
                }, onOpen: open)
            }
        }
    }
}

// MARK: - Someone else's profile

/// Someone else's profile with the flag on: the header FriendProfileView builds, "You and Ben",
/// then the three tabs. `status` (blocked, loading, private, failed) shows in place of the tabs.
struct FriendProfileV2Page: View {
    @ObservedObject var model: FriendProfileModel
    let showScores: Bool
    let crumbDepth: Int?
    let header: AnyView
    let status: AnyView?
    var fixture: ProfileV2Fixture? = nil

    @State private var tab: ProfileV2Tab
    @StateObject private var circle: CircleModel
    @StateObject private var together: TogetherLineModel
    @State private var openNight: ProfileV2NightID?
    @State private var pair: CirclePair?
    /// A face tapped where nobody above pushes profiles (outside a profile sheet).
    @State private var shownProfile: FriendRef?
    @Environment(\.openFriendProfile) private var openProfile
    @Environment(\.closeFriendProfile) private var closeProfile

    init(model: FriendProfileModel, showScores: Bool, crumbDepth: Int?, header: AnyView, status: AnyView?,
         fixture: ProfileV2Fixture? = nil) {
        self.model = model
        self.showScores = showScores
        self.crumbDepth = crumbDepth
        self.header = header
        self.status = status
        self.fixture = fixture
        _tab = State(initialValue: fixture?.initialTab ?? .people)
        _circle = StateObject(wrappedValue: CircleModel(userId: model.userId, fixture: fixture?.circle))
        _together = StateObject(wrappedValue: TogetherLineModel(fixture: fixture))
    }

    private var myId: String? { fixture?.myId ?? SupabaseAPI.shared.userId }
    private var firstName: String { profileFirstName(model.shownName) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let crumbDepth {
                    ProfileBreadcrumbRow(depth: crumbDepth)
                        .padding(.horizontal, Theme.pageEdge)
                }
                header
                    .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceMD)
                if let status {
                    status
                        .padding(.horizontal, Theme.pageEdge)
                } else {
                    if let line = together.line, !model.isMe {
                        YouAndCard(line: line) {
                            if let myId {
                                pair = CirclePair(a: myId, b: model.userId, title: "You and \(firstName)",
                                                  nightIds: together.nightIds.isEmpty ? nil : together.nightIds)
                            }
                        }
                        .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceMD)
                    }
                    // Their #1 and Lately are on Nights now, so the web fits on the first screen.
                    ProfileV2TabBar(selection: $tab)
                        .padding(.top, Theme.spaceLG)
                    tabContent
                    Color.clear.frame(height: Theme.spaceXL)
                }
            }
        }
        .task(id: model.canSeeNights) {
            guard status == nil || model.canSeeNights else { return }
            await circle.load()
        }
        .task(id: "\(model.userId)|\(model.canSeeNights)") {
            guard !model.isMe else { return }
            await together.load(me: myId, friend: model.userId, name: firstName)
        }
        .sheet(item: $openNight) { item in
            NightView(nightId: item.value)
        }
        .sheet(item: $pair) { pair in
            CircleNightsSheet(pair: pair)
        }
        .sheet(item: $shownProfile) { ref in
            FriendProfileSheet(root: ref)
                .environment(\.nightScoresVisible, showScores)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .people:
            FriendPeopleSection(circle: circle.circle, loaded: circle.loaded,
                                owner: CircleOwner(id: model.userId, firstName: firstName, initial: model.initial,
                                                   avatarURL: model.avatarURL),
                                myId: myId, posts: model.canSeeNights ? model.posts : [],
                                initialMode: fixture?.peopleMode, initialSelection: fixture?.peopleSelection,
                                isPreview: fixture != nil,
                                onOpenProfile: { ref in
                                    if let openProfile { openProfile(ref) } else { shownProfile = ref }
                                },
                                onOpenOwnProfile: {
                                    guard fixture == nil else { return }
                                    afterClosingFriendProfile(closeProfile) { OwnProfileRouter.shared.request = OwnProfileRouter.Request() }
                                })
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
        case .nights:
            // Their #1 and Lately (ProfileShelf.swift).
            FriendProfileShelf(model: model, myId: myId, togetherIds: together.nightIds,
                               preview: fixture.map { $0.friendTopNight })
            NightsCalendarView(nights: model.nights.map { CalendarNight(id: $0.id, day: $0.date, title: $0.title) },
                               onOpen: { openNight = ProfileV2NightID(value: $0) })
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
            friendTimeline
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceMD)
        case .gallery:
            let photos = profileGallery(model.posts.map {
                GalleryNight(nightId: $0.nightId ?? $0.id, date: $0.nightDate ?? "", title: $0.title,
                             photoURLs: $0.photosCoverFirst)
            })
            ProfileGalleryView(photos: photos, isOwn: model.isMe,
                               onOpen: { openNight = ProfileV2NightID(value: $0.nightId) })
                .padding(.top, Theme.spaceMD)
        }
    }

    /// Their nights newest first, as the cards on their current profile. The rank on each card is
    /// its place among their loaded nights.
    private var friendTimeline: some View {
        let ranks = Dictionary(friendRankedPosts(model.posts).map { ($0.post.id, $0.rank) },
                               uniquingKeysWith: { first, _ in first })
        return LazyVStack(alignment: .leading, spacing: Theme.spaceMD) {
            if model.nightsLoading && model.posts.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceXL)
            }
            ForEach(model.posts) { post in
                FriendNightCard(post: model.binding(for: post), rank: ranks[post.id] ?? 0, showScores: showScores)
                    .onAppear { model.loadMoreIfNeeded(after: post) }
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

extension FriendRef {
    /// A circle member, to open their profile.
    init(_ member: CircleMember) {
        self.init(id: member.userId, username: member.username, displayName: member.displayName,
                  avatarURL: member.avatarUrl)
    }
}

// MARK: - Following

/// The people you follow, from "Following" on your profile: names only, no counts. A tap opens
/// their profile. (Who follows you isn't readable from the app: `follows` only shows the follows
/// you made.)
struct FollowingListSheet: View {
    @Binding var isPresented: Bool
    @State private var people: [SBFriend]? = nil
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceLG)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Following")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
        }
        .friendProfileHost()
        .task { if people == nil { await load() } }
    }

    @ViewBuilder private var content: some View {
        if let people {
            if people.isEmpty {
                Text("People you follow show up here.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.spaceXL)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(people, id: \.id) { friend in
                        ProfileLink(ref: FriendRef(friend)) {
                            HStack(spacing: Theme.spaceMD) {
                                AvatarView(url: friend.avatarUrl, initial: String(friend.username.prefix(1)).uppercased(),
                                           size: 40, bg: personFaceColor("u:" + friend.id.lowercased()))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(friend.displayName?.isEmpty == false ? friend.displayName! : friend.username)
                                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                    WrappingText("@\(friend.username)")
                                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, Theme.spaceSM)
                            .frame(minHeight: Theme.minTarget)
                            .contentShape(Rectangle())
                        }
                        Rectangle().fill(Theme.border).frame(height: 1)
                    }
                }
            }
        } else if failed {
            VStack(spacing: Theme.spaceSM) {
                Text("Couldn't load who you follow.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                TextLinkButton(title: "Try again") { Task { await load() } }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.spaceXL)
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceXXL)
        }
    }

    private func load() async {
        failed = false
        do {
            people = try await SupabaseAPI.shared.fetchTaggableFriends()
        } catch {
            failed = true
        }
    }
}
