import SwiftUI
import LoreCore

// Profile v2 (behind `LaunchFlags.profileV2`, on for the launch build; Noah's mockups, Dec 16):
// yours and other people's profiles as a header, then People · Nights · Gallery.
//
// - People: the layered web with a Web / List toggle (PeopleWebView.swift, PeopleListView.swift).
//   A tap on a face opens a card; its name opens that profile on its People tab, with a
//   breadcrumb row on top ("Noah › Ben › Dante").
// - Nights: a month calendar with a dot on each night out, then every night newest first. No #1
//   hero on top.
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
    /// The friend's Hall of Fame nights (nil: none). HallOfFameViews.swift.
    var friendHallOfFame: [SBHallOfFameNight]? = nil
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
    @ScaledMetric(relativeTo: .body) private var iconHeight: CGFloat = 22

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(ProfileV2Tab.allCases) { tab in
                    button(tab, stacked: true).frame(maxWidth: .infinity)
                }
            }
            VStack(spacing: 0) {
                ForEach(ProfileV2Tab.allCases) { tab in
                    button(tab, stacked: false).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            // With the bar's own padding, the rows start at the page's edge like everything else.
            .padding(.horizontal, Theme.pageEdge - Theme.spaceSM)
        }
        .padding(.horizontal, Theme.spaceSM)
        .frame(maxWidth: .infinity)
        // Behind the tabs, so the picked tab's line isn't half covered by it.
        .background(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
        .background(Theme.background)
        .accessibilityElement(children: .contain)
    }

    static func symbol(_ tab: ProfileV2Tab) -> String {
        switch tab {
        case .people: return "person.3"
        case .nights: return "moon.stars"
        case .gallery: return "square.grid.3x3"
        }
    }

    private func button(_ tab: ProfileV2Tab, stacked: Bool) -> some View {
        let selected = tab == selection
        let layout = stacked
            ? AnyLayout(VStackLayout(spacing: Theme.spaceXS))
            : AnyLayout(HStackLayout(spacing: Theme.spaceSM))
        return Button { selection = tab } label: {
            layout {
                // One height for all three: the symbols differ, which put "Gallery" higher than the rest.
                Image(systemName: Self.symbol(tab))
                    .font(Theme.body)
                    .frame(height: iconHeight)
                    .accessibilityHidden(true)
                Text(tab.title)
                    .font(Theme.meta.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundColor(selected ? Theme.text : Theme.textSecondary)
            .padding(.vertical, Theme.spaceSM).padding(.horizontal, stacked ? Theme.spaceSM : 0)
            .frame(minHeight: Theme.minTarget)
            .overlay(alignment: .bottom) {
                Capsule().fill(selected ? Theme.accent : Color.clear).frame(height: 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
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
            .padding(.vertical, Theme.spaceSM)
            // "See nights" brings its own room (its 44pt tap area), so no more goes under it.
            VStack(alignment: .leading, spacing: 0) {
                text
                seeNights
            }
            .padding(.top, Theme.spaceMD)
        }
        .padding(.horizontal, Theme.spaceMD)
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

/// Your Profile with the flag on: the header ProfileView builds, then the three tabs.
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
    /// "Log a night" on the empty People, Nights and Gallery tabs (Profile's log-last-night action).
    var onLogNight: () -> Void = {}

    @State private var tab: ProfileV2Tab
    /// You picked a tab (or a night just logged, or "You" in a circle, did): People loading
    /// doesn't move Profile to People any more.
    @State private var tabChosen = false
    @StateObject private var people: OwnPeopleModel
    @State private var recap: ProfileV2NightID?
    @State private var shownProfile: FriendRef?
    /// A night just logged, to scroll to once the Nights tab has it.
    @State private var scrollToNight: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// People has had someone in it on this phone, so Profile opens on People straight away.
    private static func hadPeopleKey(_ userId: String) -> String { "profileV2.hadPeople.\(userId.lowercased())" }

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
        // Nights until People has someone in it (`ownProfileOpening`).
        _tab = State(initialValue: fixture?.initialTab ?? .ownProfileOpening(
            hasPeople: UserDefaults.standard.bool(forKey: Self.hadPeopleKey(me.id))))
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

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
                // Your #1 and Lately (ProfileShelf.swift).
                OwnProfileShelf(model: model, photosByNight: photosByNight, isPreview: fixture != nil, visit: visit)
                // Your Hall of Fame: the nights you put in it, with the orb (HallOfFameViews.swift).
                OwnHallOfFameShelf(model: model, photosByNight: photosByNight, isPreview: fixture != nil, visit: visit)
                ProfileV2TabBar(selection: Binding(get: { tab }, set: { tab = $0; tabChosen = true }))
                    .padding(.top, Theme.spaceLG)
                switch tab {
                case .people:
                    OwnPeopleSection(model: people, me: me, nights: Array(model.db.evenings.values),
                                     initialMode: fixture?.peopleMode, initialSelection: fixture?.peopleSelection,
                                     onOpenProfile: { shownProfile = $0 }, onLogNight: onLogNight)
                        .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
                case .nights:
                    let nights = timeline
                    if nights.isEmpty {
                        EmptyStateBlock(copy: EmptyStates.profileNights, onLogNight: onLogNight)
                            .padding(.top, Theme.spaceMD)
                    } else {
                    NightsCalendarView(nights: nights.map { CalendarNight(id: $0.id, day: $0.date, title: $0.title) },
                                       onOpen: { recap = ProfileV2NightID(value: $0) })
                        .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
                    NightsView(model: model, photosByNight: photosByNight, coverControls: coverControls,
                               social: social, showsWeekRecap: fixture == nil, timeline: true)
                        .padding(.top, Theme.spaceMD)
                    }
                case .gallery:
                    let photos = profileGallery(timeline.map {
                        GalleryNight(nightId: $0.id, date: $0.date, title: $0.title, photoURLs: photosByNight[$0.id] ?? [])
                    })
                    ProfileGalleryView(photos: photos, isOwn: true,
                                       onOpen: { recap = ProfileV2NightID(value: $0.nightId) },
                                       onLogNight: onLogNight)
                        .padding(.top, Theme.spaceMD)
                }
                // NightsView leaves room for the tab bar itself; the empty Nights tab doesn't.
                if tab != .nights || timeline.isEmpty {
                    Color.clear.frame(height: 90)
                }
            }
        }
        // As Profile v1 does: the card of the night just logged, under the calendar, comes
        // into view (`NightsView` gives each card `ProfileScrollID.night`).
        .task(id: scrollToNight) {
            guard let id = scrollToNight else { return }
            // Let the Nights tab and the night reach the list first.
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            // Reduce Motion: straight to the night, no scroll animation.
            if reduceMotion {
                proxy.scrollTo(ProfileScrollID.night(id), anchor: .center)
            } else {
                withAnimation { proxy.scrollTo(ProfileScrollID.night(id), anchor: .center) }
            }
            scrollToNight = nil
        }
        }
        .task(id: visit) {
            await people.load()
            // Someone is in People now: Profile opens there, now (unless you picked a tab) and
            // from now on.
            guard fixture == nil, !people.sections.isEmpty else { return }
            UserDefaults.standard.set(true, forKey: Self.hadPeopleKey(me.id))
            if !tabChosen { tab = .ownProfileOpening(hasPeople: true) }
        }
        // Someone unhidden (or hidden) in Settings: People agrees at once.
        .onReceive(NotificationCenter.default.publisher(for: HiddenPeopleStore.didChange)) { _ in
            people.hiddenChanged()
        }
        // "You" tapped in someone else's circle: back here, on People.
        .onReceive(OwnProfileRouter.shared.$request) { request in
            if request != nil { tab = .people; tabChosen = true }
        }
        // A night just logged: show it on the Nights tab, scrolled to its card. Any scroll
        // request is done with here.
        .onChange(of: scrollRequest, initial: true) { _, request in
            guard let request else { return }
            if case .night(let id) = request.target {
                tab = .nights
                tabChosen = true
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
                    // Their #1 and Lately (ProfileShelf.swift).
                    FriendProfileShelf(model: model, myId: myId, togetherIds: together.nightIds,
                                       preview: fixture.map { $0.friendTopNight })
                    // Their Hall of Fame: their marked nights you can read.
                    FriendHallOfFameShelf(model: model, preview: fixture.map { $0.friendHallOfFame ?? [] })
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
                                myId: myId, initialMode: fixture?.peopleMode,
                                onOpenProfile: { ref in
                                    if let openProfile { openProfile(ref) } else { shownProfile = ref }
                                },
                                onOpenOwnProfile: {
                                    guard fixture == nil else { return }
                                    afterClosingFriendProfile(closeProfile) { OwnProfileRouter.shared.request = OwnProfileRouter.Request() }
                                })
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
        case .nights:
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
