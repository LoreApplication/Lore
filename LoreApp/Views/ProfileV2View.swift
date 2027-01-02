import SwiftUI
import LoreCore

// Profile v2 (behind `LaunchFlags.profileV2`, on for the launch build; Noah's mockups, Dec 16):
// yours and other people's profiles as a header, then People · Nights · Gallery.
//
// - People: the layered web with a Web / List toggle (PeopleWebView.swift, PeopleListView.swift).
//   A tap on a face opens a card; its name opens that profile on its People tab, with a
//   breadcrumb row on top ("Noah › Ben › Dante").
// - Nights: your #1 as one big photo card, Lately, the next few ranked nights with "All nights"
//   under them, the calendar, a few top nights and your Hall of Fame (ProfileShelf.swift; Noah, Dec 28).
// - Gallery: every photo from their posted nights, newest first.
//
// Someone else's profile has the same shape: their header, one card for the two of you, the same
// tabs (FriendProfileV2Parts.swift). No follower or following counts anywhere (docs/emotion-guardrails.md).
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
    /// A friend's shared web: the people who came along on your nights together, given up front.
    var sharedPeople: [PeopleRow]? = nil
    /// The friend's #1 for their shelf (nil: no card). ProfileShelf.swift.
    var friendTopNight: ShelfTopNight? = nil
    /// The friend's Hall of Fame nights (nil: none). HallOfFameViews.swift.
    var friendHallOfFame: [SBHallOfFameNight]? = nil
    var initialTab: ProfileV2Tab = .people
    /// The account carries the ambassador seal (AmbassadorViews.swift).
    var ambassador = false
}

// MARK: - Loading

/// The people on someone's profile: everyone (`profile_people`), or their `circle`. A failed call (the function not on the server yet, no connection) or a
/// null reply is an empty circle: never an error on screen.
@MainActor
final class CircleModel: ObservableObject {
    @Published private(set) var circle: CirclePayload = .empty
    @Published private(set) var loaded = false

    let userId: String
    private let fetch: (String) async throws -> CirclePayload?
    private let isFixture: Bool

    init(userId: String, fixture: CirclePayload? = nil,
         fetch: @escaping (String) async throws -> CirclePayload? = { try await SupabaseAPI.shared.fetchPeopleOrCircle(userId: $0) }) {
        self.userId = userId
        self.fetch = fetch
        isFixture = fixture != nil
        if let fixture {
            circle = fixture.everyone(owner: userId)
            loaded = true
        }
    }

    /// Loads, or loads again (your own Profile reloads each time you come back to it). In a task of
    /// its own, as `FriendProfileModel.load`: a load cut off by the page changing under it left the
    /// People tab loading for good.
    func load() async {
        guard !isFixture else { return }
        await Task { await self.read() }.value
    }

    private func read() async {
        let result: CirclePayload?
        do {
            result = try await fetch(userId)
        } catch {
            // Coming back offline keeps the circle that had loaded.
            if loaded { return }
            result = nil
        }
        // Each person once, never the profile's own person. The signed-in person
        // stays when they're in someone else's circle: they show as "You".
        circle = (result ?? .empty).everyone(owner: userId)
        loaded = true
    }
}

/// "You and Ben · 3 weekends in a row": the nights you both posted, from `nights_together`, and
/// their dates for the streak. Nothing shows when there are none or it couldn't load.
@MainActor
final class TogetherLineModel: ObservableObject {
    @Published private(set) var line: String?
    @Published private(set) var nightIds: [String] = []

    /// Whether `nightIds` is an answer yet: none while it loads or after a failed try must not read
    /// as "No nights together yet".
    enum Status { case loading, ready, failed }
    @Published private(set) var status: Status = .loading

    private let isFixture: Bool
    private let fetchIds: (String, String) async throws -> [String]
    private let fetchBriefs: ([String]) async throws -> [SBNightBrief]

    init(fixture: ProfileV2Fixture? = nil,
         fetchIds: @escaping (String, String) async throws -> [String] = {
             try await SupabaseAPI.shared.fetchNightsTogether($0, $1)
         },
         fetchBriefs: @escaping ([String]) async throws -> [SBNightBrief] = {
             try await SupabaseAPI.shared.fetchNightBriefs(ids: $0)
         }) {
        isFixture = fixture != nil
        self.fetchIds = fetchIds
        self.fetchBriefs = fetchBriefs
        line = fixture?.togetherLine
        nightIds = fixture?.togetherNightIds ?? []
        if fixture != nil { status = .ready }
    }

    func load(me: String?, friend: String, name: String) async {
        guard !isFixture else { return }
        guard let me, me.lowercased() != friend.lowercased() else {
            line = nil
            nightIds = []
            status = .ready
            return
        }
        if status == .failed { status = .loading }
        let ids: [String]
        do {
            ids = try await fetchIds(me, friend)
        } catch {
            // What had loaded stays. A load cut off by leaving the page isn't a failure.
            if status != .ready, !Task.isCancelled { status = .failed }
            return
        }
        guard !Task.isCancelled else { return }
        guard !ids.isEmpty else {
            line = nil
            nightIds = []
            status = .ready
            return
        }
        let briefs = (try? await fetchBriefs(ids)) ?? []
        guard !Task.isCancelled else { return }
        let streak = WeekendStreak.count(nightDays: briefs.map(\.date), now: Date(), calendar: storedDayCalendar())
        nightIds = ids
        line = ProfileV2Copy.youAnd(name: name, weekendStreak: streak, nightsTogether: ids.count)
        status = .ready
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
        .tabPageGround(Facelift.Colors.background)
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
            if !selected { FaceliftHaptics.play(.tab) }
            withAnimation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion)) { selection = tab }
        } label: {
            Text(tab.title.lowercased())
                .font(Facelift.Fonts.serif(21, relativeTo: .title3))
                .tracking(0.1)
                .foregroundColor(selected ? Facelift.Colors.text : Facelift.Colors.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .tabSkyScrim(!selected)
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
    /// Under "Top 5%".
    static let cityLabel = "in NYC"
    /// What VoiceOver reads: "60 nights", "3 weeks in a row", "Top 5% in NYC" (one phrase, not
    /// "60, nights").
    var spoken: String { "\(value) \(label)" }
}

/// The profile header as the mockups draw it (`.phead`): the pastel gradient with a grain and two
/// soft blobs; a dark round avatar with its initial in Gelasio and your @handle beside it; round
/// glass buttons on the right (share, settings); your name and your bio; then your stats, Gelasio
/// numbers over DM Mono labels, with Following and Edit profile by them. A card of its own since Profile lost
/// the app name over it (Ben, Dec 22 2026). Its sizes are LoreCore's `ProfileBannerSpec`. The
/// gradient is the same in light and dark mode, so everything on it is too.
struct FaceliftProfileTile<Avatar: View, Actions: View, Buttons: View>: View {
    let name: String
    let username: String
    let stats: [ProfileTileStat]
    /// Your bio, under your name and over the stats. Empty: no line and no gap.
    var bio: String = ""
    /// Taste tags, the first few on one line under the bio. None: no line and no gap.
    var tastes: [String] = []
    /// Your name font (Make it yours, `NameFontChoice`); Glam, the mockups' Playfair, by default.
    var nameFont: Font = Facelift.Fonts.name(CGFloat(ProfileBannerSpec.nameSize), relativeTo: .largeTitle)
    /// Your header color (Make it yours).
    var accent: ProfileAccent = .standard
    /// "Lore ambassador" under the @handle (the seal itself is on `avatar`).
    var ambassador = false
    /// A tap on "Top 5% in NYC": what it means, on your profile or someone else's.
    var onTapRank: (() -> Void)? = nil
    @ViewBuilder let avatar: () -> Avatar
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let buttons: () -> Buttons
    @Environment(\.dynamicTypeSize) private var typeSize

    private typealias Spec = ProfileBannerSpec

    /// The handle sits by the photo until big text leaves it no room there; then it goes under
    /// the name.
    private var handleByPhoto: Bool { typeSize <= .xLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                avatar()
                if handleByPhoto { VStack(alignment: .leading, spacing: 1) { handle } }
                Spacer(minLength: 0)
                actions()
            }
            Text(name)
                .font(nameFont).kerning(-0.5)
                .foregroundColor(Facelift.Colors.ink)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.45)
                // The italic's last letter leans past its advance.
                .padding(.trailing, 6)
                .padding(.top, CGFloat(Spec.nameGap))
                .accessibilityAddTraits(.isHeader)
            if !handleByPhoto { handle }
            bioText
            tasteText
            foot.padding(.top, CGFloat(Spec.statsGap))
        }
        .padding(.horizontal, CGFloat(Spec.inner))
        .padding(.top, CGFloat(Spec.top)).padding(.bottom, CGFloat(Spec.bottom))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ProfileTileGround(accent: accent) }
        .clipShape(RoundedRectangle(cornerRadius: CGFloat(Spec.radius), style: .continuous))
    }

    @ViewBuilder private var handle: some View {
        if !username.isEmpty {
            Text("@\(username)")
                .font(FaceliftProfileHeader.handleFont)
                .foregroundColor(Facelift.Colors.ink.opacity(0.72))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        if ambassador {
            Text(Ambassador.line)
                .font(Facelift.Fonts.labelSmall)
                .foregroundColor(Facelift.Colors.ink.opacity(Spec.labelOpacity))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The whole bio, however many lines: ink, like everything on the pastel.
    @ViewBuilder private var bioText: some View {
        let shown = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        if !shown.isEmpty {
            Text(shown)
                .font(.system(.subheadline))
                .foregroundColor(Facelift.Colors.ink.opacity(Spec.bioOpacity))
                .lineSpacing(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, CGFloat(Spec.bioGap))
        }
    }

    @ViewBuilder private var tasteText: some View {
        if let line = ProfileTastes.line(tastes) {
            Text(line)
                .font(.system(.footnote))
                .foregroundColor(Facelift.Colors.ink.opacity(Spec.labelOpacity))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, CGFloat(Spec.bioGap))
                .accessibilityLabel(ProfileTastes.spoken(tastes))
        }
    }

    // MARK: Stats and buttons

    /// The buttons at the end of the stats' row when it all fits (a wide phone, or few stats),
    /// else on their own row right under them.
    @ViewBuilder private var foot: some View {
        if stats.isEmpty {
            buttonRow
        } else if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: CGFloat(Spec.buttonsGap)) {
                ForEach(stats) { largeStat($0) }
                buttonRow
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    statsRow
                    Spacer(minLength: 16)
                    HStack(spacing: CGFloat(Spec.buttonGap)) { buttons() }.fixedSize()
                }
                VStack(alignment: .leading, spacing: CGFloat(Spec.buttonsGap)) {
                    // On one line with hairlines between; at XL text the ones that don't fit wrap,
                    // with no hairline left hanging at the end of a row.
                    ViewThatFits(in: .horizontal) {
                        statsRow
                        WrapHStack(spacing: 14) { ForEach(stats) { statCell($0) } }
                    }
                    buttonRow
                }
            }
        }
    }

    private var buttonRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: CGFloat(Spec.buttonGap)) { buttons() }
            VStack(alignment: .leading, spacing: CGFloat(Spec.buttonGap)) { buttons() }
        }
    }

    private var statsRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                if index > 0 {
                    Rectangle().fill(Facelift.Colors.ink.opacity(0.14)).frame(width: 1)
                        .padding(.horizontal, 16)
                        .accessibilityHidden(true)
                }
                statCell(stat)
            }
        }
        .fixedSize()
    }

    /// The number over its label.
    private func statCell(_ stat: ProfileTileStat) -> some View {
        spoken(stat, VStack(alignment: .leading, spacing: 0) {
            valueText(stat).tracking(-0.2)
            labelText(stat)
        }
        .fixedSize())
    }

    /// Read as one phrase; Top % is a button where a tap explains it.
    @ViewBuilder private func spoken<Cell: View>(_ stat: ProfileTileStat, _ cell: Cell) -> some View {
        if let onTapRank, stat.label == ProfileTileStat.cityLabel {
            Button(action: onTapRank) {
                cell
                    .padding(.vertical, 6).contentShape(Rectangle()).padding(.vertical, -6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(stat.spoken)
            .accessibilityHint("Says what it means")
        } else {
            cell.statSpoken(stat)
        }
    }

    /// At accessibility sizes: "32 nights" on a line of its own, wrapping between words.
    private func largeStat(_ stat: ProfileTileStat) -> some View {
        spoken(stat, VStack(alignment: .leading, spacing: 0) {
            valueText(stat)
            labelText(stat).fixedSize(horizontal: false, vertical: true)
        })
    }

    private func valueText(_ stat: ProfileTileStat) -> Text {
        Text(stat.value)
            .font(Facelift.Fonts.serifUpright(20, relativeTo: .title3))
            .foregroundColor(Facelift.Colors.ink)
    }

    private func labelText(_ stat: ProfileTileStat) -> some View {
        Text(stat.label)
            .font(Facelift.Fonts.mono(10.5, relativeTo: .caption2))
            .foregroundColor(Facelift.Colors.ink.opacity(Spec.labelOpacity))
    }
}

private extension View {
    /// One phrase for VoiceOver: "32 nights".
    func statSpoken(_ stat: ProfileTileStat) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(stat.spoken))
            .accessibilityAddTraits(.isStaticText)
    }
}

/// A capsule on the tile ("Following", "Edit profile"): 36 pt tall, 44 pt to tap, ink on white
/// glass with a hairline of ink, so it reads on every part of the gradient.
struct FaceliftTilePill: View {
    let title: String
    let hint: String
    let action: () -> Void

    var body: some View {
        let outset = CGFloat(ProfileBannerSpec.buttonHitOutset)
        Button(action: action) {
            Text(title)
                .font(.system(.footnote, weight: .semibold))
                .foregroundColor(Facelift.Colors.ink)
                // Whole at the largest text on a phone, smaller rather than cut on a narrow one.
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .frame(minHeight: CGFloat(ProfileBannerSpec.button))
                .background(Capsule().fill(Color.white.opacity(ProfileBannerSpec.buttonFillOpacity)))
                .overlay(Capsule().strokeBorder(Facelift.Colors.ink.opacity(ProfileBannerSpec.buttonEdgeOpacity),
                                                lineWidth: 1))
                .padding(.vertical, outset)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The tap area reaches past the capsule without spacing the rows out.
        .padding(.vertical, -outset)
        .accessibilityHint(hint)
    }
}

/// The profile header's ground: the dusk gradient, two soft white lights and the grain. Live
/// background drift (Launch 1.1, item 10): the two lights wander a few points, slowly
/// (`ProfileHeaderDrift`); the name, the photo and the stats don't move. With Reduce Motion and
/// on held-still screens (`MotionEnv.still`) the lights rest exactly where they were drawn before.
struct ProfileTileGround: View {
    /// Yours on your own header (`ProfileAccentPicker`); Dusk everywhere else.
    var accent: ProfileAccent = .standard
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceOverride
    @Environment(\.tabPageHidden) private var tabPageHidden
    @Environment(\.tabSky) private var sky
    @Environment(\.isPresented) private var isPresented

    /// Something is over the tabs. A header inside it inherits their resting sky, and goes on.
    private var covered: Bool { sky?.resting == true && !isPresented }

    private var live: Bool {
        ProfileHeaderDrift.isLive(reduceMotion: reduceOverride ?? systemReduceMotion, still: MotionEnv.still || MotionEnv.savesPower)
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                EllipticalGradient(stops: profileAccentStops(accent), center: UnitPoint(x: 0.16, y: 0.22),
                                   startRadiusFraction: 0, endRadiusFraction: 1.25)
                lights(in: g.size)
            }
            .faceliftGrain()
        }
        .accessibilityHidden(true)
    }

    /// The clock runs only while the lights may move, and stops while another tab is shown or
    /// something covers them.
    @ViewBuilder private func lights(in size: CGSize) -> some View {
        if live {
            TimelineView(.animation(minimumInterval: ProfileHeaderDrift.frameInterval, paused: tabPageHidden || covered)) { context in
                ProfileTileLights(size: size, time: context.date.timeIntervalSinceReferenceDate, live: true)
            }
        } else {
            ProfileTileLights(size: size, time: 0, live: false)
        }
    }
}

/// The header's two lights at `time`: the big one off its top right corner, the small one at its
/// foot. Not `live`: at rest.
private struct ProfileTileLights: View {
    let size: CGSize
    let time: TimeInterval
    let live: Bool

    private func drift(_ light: Int) -> CGSize {
        let p = ProfileHeaderDrift.offset(light: light, at: time, reduceMotion: !live, still: !live)
        return CGSize(width: p.x, height: p.y)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle().fill(Color.white.opacity(0.35)).frame(width: 260, height: 260)
                .offset(x: size.width - 170, y: -120)
                .offset(drift(0))
            Circle().fill(Color.white.opacity(0.35 * 0.6)).frame(width: 140, height: 140)
                .offset(x: size.width - 230, y: size.height - 50)
                .offset(drift(1))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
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
    /// On your own profile: the letter is in the name font you picked, like your name beside it.
    var nameFont: NameFontChoice? = nil

    var body: some View {
        ZStack {
            Circle().fill(Facelift.Colors.ink.opacity(0.88))
            FaceLetter(letter: initial, nameFont: nameFont, size: 22)
                .foregroundColor(Color(red: 0xFF / 255, green: 0xF3 / 255, blue: 0xEC / 255))
            if let photoURL, let url = URL(string: photoURL) {
                CachedImage(url: url, tile: 46) { phase in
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

/// Your Profile with the flag on: the header ProfileView builds, then the three tabs. Your web
/// grows with you (#363, `PeopleWebTiers.swift`): People is drawn at your tier (one small card,
/// the little cluster, the orbit, the whole sky), and Profile opens on Nights while the web
/// is still "Two of you" (`ownProfileOpening(tier:)`). The web never steps back down.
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
    /// The slim copy of the header tile that comes down over the page as it scrolls
    /// (ProfileHeaderDrop.swift). Nil: no slim card.
    var pinned: ProfileHeaderPinInfo? = nil

    @State private var tab: ProfileV2Tab
    /// You picked a tab (or a night just logged, or "You" in a circle, did): People loading
    /// doesn't move Profile to People any more.
    @State private var tabChosen = false
    @StateObject private var people: OwnPeopleModel
    @ObservedObject private var tiers = WebTierStore.shared
    @State private var recap: ProfileV2NightID?
    @State private var shownProfile: FriendRef?
    /// A night just logged, to scroll to once the Nights tab has it.
    @State private var scrollToNight: String?
    /// The same night, which keeps its place on the Nights tab until you pick a tab.
    @State private var landedNight: String?
    @State private var scrollToTop = 0
    /// Height of the slim header card while it is over the page, so the tabs sit below it.
    @State private var pinClearance: CGFloat = 0
    /// How tall the pinned tabs are, with that room over them.
    @State private var tabsHeight: CGFloat = 0
    /// The lazy page has built the Nights tab. Until then it can't scroll to a night on it.
    @State private var nightsBuilt = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Your web has been a table or more on this phone, so Profile opens on People straight away.
    private static func hadPeopleKey(_ userId: String) -> String { "profileV2.hadTable.\(userId.lowercased())" }

    init(model: AppModel, header: AnyView, me: CircleOwner, photosByNight: [String: [String]],
         coverControls: [String: NightCoverControl], social: [String: NightSocialCounts],
         scrollRequest: Binding<ProfileScrollRequest?>, fixture: ProfileV2Fixture? = nil, visit: Int = 0,
         onLogNight: @escaping () -> Void = {}, pinned: ProfileHeaderPinInfo? = nil) {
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
        self.pinned = pinned
        // Nights while your web is "Two of you", then People (`ownProfileOpening(tier:)`).
        let seenTier = WebTier(stored: WebTierStore.shared.localSeen(me.id)) ?? .twoOfYou
        let hadTable = UserDefaults.standard.bool(forKey: Self.hadPeopleKey(me.id))
        _tab = State(initialValue: fixture?.initialTab ?? .ownProfileOpening(tier: hadTable ? max(seenTier, .table) : seenTier))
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

    /// Room over a night the page scrolls to, so it isn't behind the pinned tabs.
    private var nightScrollMargin: CGFloat {
        CGFloat(ProfileHeaderPin.scrollMargin(headerHeight: Double(tabsHeight), largeText: typeSize.isAccessibilitySize))
    }

    /// The tier your people make, never below the highest you've seen (a fixture: as drawn).
    private var tier: WebTier {
        let computed = PeopleWeb.tier(people: people.sections.all, thresholds: tiers.thresholds)
        return WebTierMark.shown(computed: computed, seen: fixture == nil ? tiers.seen : nil)
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            // The tabs stick under the slim header card, so People · Nights · Gallery stay
            // tappable after the tile has scrolled away. At large text they stack, and without
            // this they sat under the card (PowerUserTests, ax-xl).
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                header.id(ProfileScrollID.top)
                Section {
                    switch tab {
                    case .people:
                        OwnPeopleSection(model: people, me: me, nights: Array(model.db.evenings.values),
                                         nightTags: model.allTags, photosByNight: photosByNight,
                                         initialMode: fixture?.peopleMode, initialSelection: fixture?.peopleSelection,
                                         tier: tier,
                                         onOpenProfile: { shownProfile = $0 }, onLogNight: onLogNight)
                            .padding(.top, Facelift.Space.md)
                    case .nights:
                        if timeline.isEmpty {
                            EmptyStateBlock(copy: EmptyStates.profileNights, screen: .nights, onLogNight: onLogNight)
                                .padding(.top, Theme.spaceMD)
                        } else {
                        // Your #1, Lately, the calendar, the next few, Hall of Fame (ProfileShelf.swift).
                        OwnNightsTab(model: model, photosByNight: photosByNight, coverControls: coverControls,
                                     social: social, isPreview: fixture != nil, visit: visit, landed: landedNight)
                            .environment(\.profileScrollMargin, nightScrollMargin)
                            .onAppear { nightsBuilt = true }
                            .onDisappear { nightsBuilt = false }
                            .id(ProfileScrollID.nights)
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
                    // Past nights, after "Start fresh" at sign-up (FirstRunStepsView.swift). Redrawing the
                    // page counts "nights to rank" in the header again.
                    if fixture == nil {
                        PastNightsRow(logged: Set(model.db.evenings.values.map(\.date)),
                                      onChange: { model.objectWillChange.send() })
                    }
                    // Room for the tab bar.
                    Color.clear.frame(height: 90)
                } header: {
                    // The #1 and Lately are on Nights now: the header stays short, so the web fits on
                    // the first screen.
                    ProfilePinnedTabs(clearance: pinClearance, height: $tabsHeight) {
                        ProfileV2TabBar(selection: Binding(get: { tab }, set: { tab = $0; tabChosen = true; landedNight = nil }))
                            .accessibilityIdentifier("profile.tabs")
                    }
                }
            }
            // How far you've scrolled, for the Orbit nav's fold (#370).
            .background(alignment: .top) { OrbitScrollProbe() }
            // And for the slim header card that comes down over the page.
            .background(alignment: .top) { ProfileHeaderScrollProbe() }
        }
        // The slim header card over the top of the page once the tile has scrolled away.
        .modifier(ProfileHeaderPinOverlay(info: pinned, reduceMotion: reduceMotion, proxy: proxy,
                                          tabClearance: $pinClearance))
        .tabPageGround(Facelift.Colors.background)
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.scrollUnderProfileTabsNotification)) { _ in
            // Lately can't be scrolled to until the lazy page has built the nights (at large text they start
            // more than a screen down). The harness asks again, and by then they are.
            proxy.scrollTo(nightsBuilt ? ProfileScrollID.lately : ProfileScrollID.nights, anchor: .top)
        }
        #endif
        // As Profile v1 does: the card of the night just logged comes into view (its row, your #1
        // or Lately has `ProfileScrollID.night`: `ProfileShelf.topRows`).
        .task(id: scrollToNight) {
            guard let id = scrollToNight else { return }
            // Let the Nights tab and the night reach the list first.
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            // At large text the tile over the nights is taller than the screen, so they may not be built
            // yet, and the scroll below would do nothing: go to where they start first.
            if !nightsBuilt {
                proxy.scrollTo(ProfileScrollID.nights, anchor: .top)
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
            }
            // Reduce Motion: straight to the night, no scroll animation.
            if reduceMotion {
                proxy.scrollTo(ProfileScrollID.night(id), anchor: .center)
            } else {
                withAnimation(Facelift.Motion.push) { proxy.scrollTo(ProfileScrollID.night(id), anchor: .center) }
            }
            scrollToNight = nil
        }
        // Asked for the top of the page.
        .onChange(of: scrollToTop) { _, _ in
            if reduceMotion {
                proxy.scrollTo(ProfileScrollID.top, anchor: .top)
            } else {
                withAnimation(Facelift.Motion.push) { proxy.scrollTo(ProfileScrollID.top, anchor: .top) }
            }
        }
        }
        .task(id: visit) {
            let userId = fixture == nil ? me.id : nil
            await people.load(beside: { await WebTierStore.shared.load(userId: userId) })
            // Your web is a table now: Profile opens on People, now (unless you picked a tab) and
            // from now on. "Two of you" stays on Nights.
            guard fixture == nil, !people.sections.isEmpty else { return }
            let opening = ProfileV2Tab.ownProfileOpening(tier: tier)
            if opening == .people { UserDefaults.standard.set(true, forKey: Self.hadPeopleKey(me.id)) }
            if !tabChosen { tab = opening }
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
            switch request.target {
            case .night(let id):
                tab = .nights
                tabChosen = true
                landedNight = id
                scrollToNight = id
            case .top:
                scrollToTop += 1
            }
            scrollRequest = nil
        }
        .sheet(item: $shownProfile) { ref in
            FriendProfileSheet(root: ref, originName: me.firstName)
                .environment(\.nightScoresVisible, model.nightScoresVisible)
        }
        .sheet(item: $recap) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(get: { recap != nil }, set: { if !$0 { recap = nil } }),
                           openingPhoto: photosByNight[item.value]?.first)
        }
    }
}

// MARK: - Someone else's profile

/// Someone else's profile (Noah, Dec 24 2026), shaped like yours: the header tile FriendProfileView
/// builds, one card for the two of you, then their people, nights and gallery on the first screen.
/// `status` (blocked, loading, private, failed) shows in place of all of it. While its sheet is
/// small (`popup`) it draws only your nights together; everything keeps loading underneath, so
/// nothing starts again when the sheet grows.
struct FriendProfileV2Page: View {
    @ObservedObject var model: FriendProfileModel
    let showScores: Bool
    let crumbDepth: Int?
    /// Their header with these stats, and what a tap on their Top % does.
    let header: ([ProfileTileStat], @escaping () -> Void) -> AnyView
    /// Their name and Following in one row, for the small sheet.
    let slimBar: AnyView
    let status: AnyView?
    var fixture: ProfileV2Fixture? = nil
    var popup: ProfilePopupContext? = nil

    @State private var tab: ProfileV2Tab
    /// You picked a tab: their people loading doesn't move it any more.
    @State private var tabChosen = false
    @StateObject private var circle: CircleModel
    @StateObject private var together: TogetherLineModel
    @State private var openNight: ProfileV2NightID?
    @State private var pair: CirclePair?
    /// A face tapped on the shared web: opened once that sheet has closed.
    @State private var pendingProfile: FriendRef?
    /// A face tapped where nobody above pushes profiles (outside a profile sheet).
    @State private var shownProfile: FriendRef?
    @StateObject private var mutuals = MutualsModel()
    /// Who you both go out with has been asked for: only then does the card say you've no nights yet.
    @State private var mutualsAsked = false
    @State private var showRankInfo = false
    @StateObject private var cityRank = FriendCityRankModel()
    @ObservedObject private var snapshot = MyNightsSnapshot.shared
    @Environment(\.openFriendProfile) private var openProfile
    @Environment(\.closeFriendProfile) private var closeProfile
    @Environment(\.friendExtrasFixture) private var extrasFixture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: FriendProfileModel, showScores: Bool, crumbDepth: Int?,
         header: @escaping ([ProfileTileStat], @escaping () -> Void) -> AnyView, slimBar: AnyView, status: AnyView?,
         fixture: ProfileV2Fixture? = nil, popup: ProfilePopupContext? = nil) {
        self.model = model
        self.showScores = showScores
        self.crumbDepth = crumbDepth
        self.header = header
        self.slimBar = slimBar
        self.status = status
        self.fixture = fixture
        self.popup = popup
        _tab = State(initialValue: fixture?.initialTab ?? .people)
        _circle = StateObject(wrappedValue: CircleModel(userId: model.userId, fixture: fixture?.circle))
        _together = StateObject(wrappedValue: TogetherLineModel(fixture: fixture))
    }

    private var myId: String? { fixture?.myId ?? SupabaseAPI.shared.userId }
    private var firstName: String { profileFirstName(model.shownName) }

    private var friendOwner: CircleOwner {
        CircleOwner(id: model.userId, firstName: firstName, initial: model.initial, avatarURL: model.avatarURL)
    }

    private var meOwner: CircleOwner {
        CircleOwner(id: myId ?? "", firstName: "You", initial: snapshot.initial ?? "Y", avatarURL: snapshot.avatarURL)
    }

    /// Their nights and Top % in NYC, only while you can see their nights. Nothing for what isn't known.
    private var stats: [ProfileTileStat] {
        guard model.canSeeNights, status == nil else { return [] }
        var out: [ProfileTileStat] = []
        let count = model.posts.count
        if count > 0 {
            out.append(ProfileTileStat(value: model.moreToLoad ? "\(count)+" : "\(count)",
                                       label: count == 1 ? "night" : "nights"))
        }
        if let bucket = cityRank.bucket {
            out.append(ProfileTileStat(value: bucket.label, label: ProfileTileStat.cityLabel))
        }
        return out
    }

    // MARK: Your nights together

    /// The server's list; until it answers (or offline, or when it has none), the ones on this phone.
    private var sharedIds: [String] {
        if fixture != nil || !together.nightIds.isEmpty { return together.nightIds }
        return Array(ProfilePopup.localNights(with: model.userId))
    }

    /// Your nights together and who came along, from what's loaded (their nights, your library).
    private func sharedData(_ ids: [String]) -> (rows: [FriendSharedNightRow], people: [PeopleRow]) {
        let built = friendSharedNights(ids: ids, posts: model.posts, db: snapshot.db,
                                       members: circle.circle.members, showScores: showScores)
        let people = fixture?.sharedPeople
            ?? PeopleSharedWeb.people(on: built.nights, me: myId, friend: model.userId)
        return (built.rows, people)
    }

    private func phase(nights: Int) -> TogetherSummary.Phase {
        switch together.status {
        case .loading: return .loading
        case .failed: return .failed
        // Who you both go out with is part of the answer when there are none yet.
        case .ready: return nights == 0 && !mutualsAsked ? .loading : .ready
        }
    }

    private var youAndThem: some View {
        let ids = sharedIds
        let data = sharedData(ids)
        // The newest one's name and date, only when it's among the ones loaded.
        let first = ids.first?.lowercased()
        let newest = data.rows.count >= ids.count ? data.rows.first
            : (together.nightIds.isEmpty ? nil : data.rows.first { $0.id.lowercased() == first })
        let onlyId = newest?.id ?? ids.first
        let summary = TogetherSummary(friendFirstName: firstName, phase: phase(nights: ids.count), nights: ids.count,
                                      lastDate: newest?.date, onlyTitle: newest?.title,
                                      mutualFirstNames: mutuals.people.map { profileFirstName($0.displayName ?? $0.username) })
        return YouAndFriendCard(me: meOwner, friend: friendOwner, summary: summary, onlyNightId: onlyId) {
            tapped(summary.tap, ids: ids, onlyId: onlyId)
        }
    }

    private func tapped(_ tap: TogetherSummary.Tap, ids: [String], onlyId: String?) {
        switch tap {
        case .nothing: break
        case .onlyNight: openNight = onlyId.map { ProfileV2NightID(value: $0) }
        case .allNights:
            guard let myId else { return }
            pair = CirclePair(a: myId, b: model.userId, title: "You and \(firstName)", nightIds: ids)
        case .retry:
            Task { await together.load(me: myId, friend: model.userId, name: firstName) }
        case .logNight:
            guard fixture == nil else { return }
            let request = LogNightWithRouter.Request(friendId: model.userId, name: firstName)
            afterClosingFriendProfile(closeProfile) { LogNightWithRouter.shared.request = request }
        }
    }

    /// Over the pictures of your nights together: the two of you with who came along.
    private func sharedTop(_ ids: [String]) -> AnyView {
        let data = sharedData(ids)
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            PeopleSharedWebView(people: data.people, friend: friendOwner, me: meOwner, nights: ids.count,
                                freezesOrbit: fixture != nil,
                                onOpen: { row in
                                    guard let id = row.userId else { return }
                                    pendingProfile = FriendRef(id: id, username: row.username, displayName: row.name,
                                                               avatarURL: row.avatarUrl, opensFull: true)
                                    pair = nil
                                })
        })
    }

    private func openProfileOf(_ ref: FriendRef) {
        if let openProfile { openProfile(ref) } else { shownProfile = ref }
    }

    // MARK: The page

    var body: some View {
        // One container, so what loads below stays with the page when the sheet grows.
        ZStack(alignment: .top) {
            if let popup, !model.blocked {
                small(popup).transition(.opacity)
            } else {
                full.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : Facelift.Motion.quick, value: popup != nil)
        .background(Facelift.Colors.background.ignoresSafeArea())
        .task(id: "mutuals|\(model.userId)") {
            if let extrasFixture {
                mutuals.useFixture(extrasFixture.mutuals, owner: model.userId)
                cityRank.useFixture(extrasFixture.cityRank)
            }
            guard fixture == nil, extrasFixture == nil else { mutualsAsked = true; return }
            await mutuals.load(me: myId, owner: model.userId)
            mutualsAsked = true
            await cityRank.load(userId: model.userId)
        }
        .task(id: model.canSeeNights) {
            guard status == nil || model.canSeeNights else { return }
            await circle.load()
            openOnTheirBestTab()
        }
        .task(id: "\(model.userId)|\(model.canSeeNights)") {
            guard !model.isMe else { return }
            await together.load(me: myId, friend: model.userId, name: firstName)
        }
        .fullScreenCover(item: $openNight) { item in
            FriendNightPage(nightId: item.value, loaded: model.post(nightId: item.value),
                            onChange: { model.update($0) })
        }
        .sheet(item: $pair, onDismiss: {
            guard let ref = pendingProfile else { return }
            pendingProfile = nil
            openProfileOf(ref)
        }) { pair in
            CircleNightsSheet(pair: pair, top: { _ in sharedTop(pair.nightIds ?? []) })
        }
        .sheet(isPresented: $showRankInfo) {
            if let bucket = cityRank.bucket {
                FriendTopPercentSheet(firstName: firstName, bucket: bucket)
                    .presentationDetents([.medium])
            }
        }
        .sheet(item: $shownProfile) { ref in
            FriendProfileSheet(root: ref)
                .environment(\.nightScoresVisible, showScores)
        }
    }

    /// Their people, you among them once you've had a night together.
    private var theirCircle: CirclePayload {
        guard fixture == nil, !model.isMe else { return circle.circle }
        return circle.circle.including(you: myId, nightsTogether: sharedIds.count)
    }

    /// The same rule as your own profile: nights first while their web is only one person. Never
    /// moves a tab you picked.
    private func openOnTheirBestTab() {
        guard fixture == nil, !tabChosen, circle.loaded else { return }
        let rows = PeopleList.friend(circle: theirCircle, myId: myId).rows
        tab = .ownProfileOpening(tier: PeopleWeb.tier(people: rows, thresholds: WebTierStore.shared.thresholds))
    }

    private func small(_ popup: ProfilePopupContext) -> some View {
        let ids = sharedIds
        let known: Int? = together.status == .loading ? nil : ids.count
        return FriendTogetherPopup(popup: popup.popup, friendFirstName: firstName, nights: known,
                                   rows: sharedData(ids).rows, bar: { slimBar },
                                   onOpenNight: { openNight = ProfileV2NightID(value: $0) },
                                   onExpand: popup.onExpand)
    }

    private var full: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let crumbDepth {
                    ProfileBreadcrumbRow(depth: crumbDepth)
                        .padding(.horizontal, Theme.pageEdge)
                }
                header(stats, { showRankInfo = true })
                if let status {
                    status
                        .padding(.horizontal, Theme.pageEdge)
                } else {
                    if !model.isMe {
                        youAndThem
                            .padding(.horizontal, 24).padding(.top, 14)
                    }
                    ProfileV2TabBar(selection: Binding(get: { tab }, set: { tab = $0; tabChosen = true }))
                        .padding(.top, 6)
                    tabContent
                    Color.clear.frame(height: Theme.spaceXL)
                }
            }
        }
        .loaderFades(model.loading)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .people:
            FriendPeopleSection(circle: theirCircle, loaded: circle.loaded,
                                owner: CircleOwner(id: model.userId, firstName: firstName, initial: model.initial,
                                                   avatarURL: model.avatarURL),
                                myId: myId, posts: model.canSeeNights ? model.posts : [],
                                initialMode: fixture?.peopleMode, initialSelection: fixture?.peopleSelection,
                                isPreview: fixture != nil,
                                onOpenProfile: openProfileOf,
                                onOpenOwnProfile: {
                                    guard fixture == nil else { return }
                                    afterClosingFriendProfile(closeProfile) { OwnProfileRouter.shared.request = OwnProfileRouter.Request() }
                                })
                .padding(.top, Facelift.Space.md)
        case .nights:
            // The same pieces as yours (ProfileShelf.swift).
            FriendNightsTab(model: model, firstName: firstName, myId: myId, togetherIds: sharedIds,
                            showScores: showScores, preview: fixture.map { $0.friendTopNight },
                            hallOfFame: fixture.map { $0.friendHallOfFame ?? [] })
        case .gallery:
            let photos = profileGallery(model.posts.map {
                GalleryNight(nightId: $0.nightId ?? $0.id, date: $0.nightDate ?? "", title: $0.title,
                             // Their own: a friend's photo isn't one of theirs.
                             photoURLs: $0.ownPhotosCoverFirst)
            })
            ProfileGalleryView(photos: photos, isOwn: model.isMe,
                               onOpen: { openNight = ProfileV2NightID(value: $0.nightId) },
                               // Their nights are still loading: quiet squares, not the empty line.
                               loading: model.nightsLoading && model.posts.isEmpty)
                .padding(.top, Theme.spaceMD)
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
/// their profile. Beside them, once the server has `my_followers`, who follows you, each with a
/// quiet Remove (FollowersList.swift).
struct FollowingListSheet: View {
    @Binding var isPresented: Bool
    @ObservedObject var followers: FollowersStore = .shared
    @State var tab: FollowListTab = .following
    /// Set by the sheet's own Remove; screenshots start with one.
    @State var removing: RemoveFollowerPrompt? = nil
    /// Screenshots: who you follow, so nothing loads.
    var fixture: [SBFriend]? = nil
    @State private var people: [SBFriend]? = nil
    @State private var failed = false

    private var waiting: Bool {
        tab == .following ? people == nil && !failed : followers.isWaiting
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    if followers.isOffered { FollowListTabs(selection: $tab) }
                    if tab == .followers {
                        FollowersList(store: followers) { removing = RemoveFollowerPrompt(person: $0) }
                    } else {
                        content
                    }
                }
                .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceLG)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .loaderFades(waiting)
            .background(Theme.background.ignoresSafeArea())
            // The tabs say it once they're there.
            .navigationTitle(followers.isOffered ? "" : FollowersCopy.followingTab)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
        }
        .friendProfileHost()
        .removeFollowerConfirmation($removing, store: followers)
        .task {
            if let fixture { people = fixture }
            if people == nil { await load() }
        }
        .task { if fixture == nil { await followers.load() } }
        // Someone unfollowed from their profile leaves the list at once.
        .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { note in
            guard let change = followStateChange(note), let people else { return }
            if let kept = Self.after(change, people: people) {
                self.people = kept
            } else {
                Task { await load() }
            }
        }
        // Gone from the server between two loads: back to the one list.
        .onChange(of: followers.isOffered) { _, offered in if !offered { tab = .following } }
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
                        FollowListPerson(friend: friend)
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
            ScreenLoading(screen: .people)
        }
    }

    /// The list once a follow button changed. Nil when it has to be read again: someone new is on it.
    static func after(_ change: (userId: String, state: FollowState), people: [SBFriend]) -> [SBFriend]? {
        let id = change.userId.lowercased()
        guard change.state == .following else { return people.filter { $0.id.lowercased() != id } }
        return people.contains { $0.id.lowercased() == id } ? people : nil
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

// MARK: - Your nights with a friend

/// One of your nights with a friend, for the film strip and the one-night card.
struct FriendSharedNightRow: Identifiable, Equatable {
    let id: String
    let title: String
    /// "yyyy-MM-dd".
    let date: String
    let coverURL: String?
    /// Your score or band, when it shows ("9.1").
    let score: String?
}

/// Your nights with this friend, newest first, and who was on each: their posted nights you can
/// open (from `nights_together`), else your own copy on this phone. Names come from their circle
/// or your own tags; a tag with neither shows its username.
func friendSharedNights(ids: [String], posts: [FeedPost], db: AppDatabase, members: [CircleMember],
                        showScores: Bool) -> (rows: [FriendSharedNightRow], nights: [PeopleSharedNight]) {
    var names: [String: String] = [:]
    for m in members { names[m.userId.lowercased()] = m.shownName }
    for tags in db.nightTags.values {
        for t in tags where names[t.friend.id.lowercased()] == nil {
            names[t.friend.id.lowercased()] = t.friend.displayName ?? t.friend.username
        }
    }
    let byId = Dictionary(posts.map { (($0.nightId ?? $0.id).lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
    var rows: [FriendSharedNightRow] = []
    var nights: [PeopleSharedNight] = []
    var seen = Set<String>()
    for raw in ids {
        let id = raw.lowercased()
        guard seen.insert(id).inserted else { continue }
        if let post = byId[id] {
            rows.append(FriendSharedNightRow(id: post.nightId ?? post.id, title: post.title, date: post.nightDate ?? "",
                                             coverURL: post.photosCoverFirst.first,
                                             score: simpleRowScore(post.shownScore, scoresVisible: showScores,
                                                                   bandLabel: post.shownBandLabel)))
            nights.append(PeopleSharedNight(id: id, people: post.tagged.map {
                PeopleSharedPerson(id: $0.id, name: names[$0.id.lowercased()] ?? $0.username, username: $0.username,
                                   avatarUrl: $0.avatarURL)
            }))
        } else if let key = db.evenings.keys.first(where: { $0.lowercased() == id }), let ev = db.evenings[key] {
            rows.append(FriendSharedNightRow(id: key, title: ev.title, date: ev.date, coverURL: nil, score: nil))
            nights.append(PeopleSharedNight(id: id, people: (db.nightTags[key] ?? []).map {
                PeopleSharedPerson(id: $0.friend.id,
                                   name: names[$0.friend.id.lowercased()] ?? $0.friend.displayName ?? $0.friend.username,
                                   username: $0.friend.username, avatarUrl: $0.friend.avatarUrl)
            }))
        }
    }
    return (PeopleNightsOrder.newestFirst(rows, date: { $0.date }), nights)
}

/// Your nights together as a strip of film (`.film`): a near-black band with sprocket holes top
/// and bottom, 122 × 158 frames 5 apart, your score in Gelasio on top, the night and its date at
/// the foot. Swipe it.
struct NightsFilmStrip: View {
    let rows: [FriendSharedNightRow]
    let onOpen: (String) -> Void
    /// The frames grow with the text on them, up to 1.7 times (two still show on a small phone).
    @ScaledMetric(relativeTo: .footnote) private var textScale: CGFloat = 1
    private var frameScale: CGFloat { min(max(textScale, 1), 1.7) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 5) {
                ForEach(rows) { row in
                    Button { FaceliftHaptics.play(.open); onOpen(row.id) } label: { frame(row) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(PeopleSharedCopy.tileLabel(title: row.title, date: row.date, score: row.score)
                            + OwnNightVisibility.shared.spokenSuffix(row.id))
                        .accessibilityHint("Opens the night")
                }
            }
            .padding(.horizontal, 10)
        }
        .padding(.vertical, 15)
        .background(Color(red: 0x0D / 255, green: 0x0C / 255, blue: 0x0B / 255))
        .overlay(alignment: .top) { sprockets.padding(.top, 5) }
        .overlay(alignment: .bottom) { sprockets.padding(.bottom, 5) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your nights together")
    }

    /// Holes 8 × 6 every 15 pt, 3 in, at half strength.
    private var sprockets: some View {
        Canvas { ctx, size in
            var x: CGFloat = 3
            while x < size.width {
                ctx.fill(Path(roundedRect: CGRect(x: x, y: 0, width: 8, height: 6), cornerRadius: 1.6),
                         with: .color(Color(red: 0xF3 / 255, green: 0xEE / 255, blue: 0xE6 / 255).opacity(0.32)))
                x += 15
            }
        }
        .frame(height: 6)
        .opacity(0.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func frame(_ row: FriendSharedNightRow) -> some View {
        ZStack(alignment: .topLeading) {
            if let url = row.coverURL { ProfilePhoto(url: url) } else { LNSkyArt(seed: row.title, category: nil) }
            LinearGradient(stops: [.init(color: Color.black.opacity(0.28), location: 0),
                                   .init(color: .clear, location: 0.26), .init(color: .clear, location: 0.44),
                                   .init(color: Color(red: 8 / 255, green: 6 / 255, blue: 5 / 255).opacity(0.9), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            if let score = row.score {
                Text(score)
                    .font(Facelift.Fonts.serifUpright(15, relativeTo: .subheadline))
                    .foregroundColor(.white)
                    .padding(.leading, 8).padding(.top, 7)
            }
            VStack(alignment: .leading, spacing: 4) {
                Spacer(minLength: 0)
                Text(row.title.isEmpty ? "A night out" : row.title)
                    .font(Facelift.Fonts.serifUpright(13.5, relativeTo: .footnote))
                    .foregroundColor(.white)
                    .lineLimit(3)
                if let d = PeopleWebCopy.shortDate(row.date) {
                    OnlyMeDated(nightId: row.id, font: .caption2, color: .white) {
                        Text(d)
                            .font(Facelift.Fonts.mono(10.5, relativeTo: .caption2))
                            .foregroundColor(Color.white.opacity(0.66))
                    }
                }
            }
            .padding(.leading, 9).padding(.trailing, 8).padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .frame(width: 122 * frameScale, height: 158 * frameScale)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// Your one night with them (`.one1`): its photo, its name in Gelasio, "Dec 19 · your first with
/// Jules" (just the date until it's known to be the only one), your score.
struct FriendOneNightCard: View {
    let row: FriendSharedNightRow
    let friendFirstName: String
    var isFirst = true
    let onOpen: () -> Void

    private var line: String {
        isFirst ? PeopleSharedCopy.firstWith(friendFirstName: friendFirstName, date: row.date)
            : PeopleWebCopy.shortDate(row.date) ?? ""
    }

    var body: some View {
        Button(action: { FaceliftHaptics.play(.open); onOpen() }) {
            HStack(spacing: 12) {
                ZStack {
                    if let url = row.coverURL { ProfilePhoto(url: url, tile: 72) } else { LNSkyArt(seed: row.title, category: nil) }
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title.isEmpty ? "A night out" : row.title)
                        .font(Facelift.Fonts.serifUpright(18, relativeTo: .headline))
                        .foregroundColor(Facelift.Colors.text)
                        .fixedSize(horizontal: false, vertical: true)
                    OnlyMeDated(nightId: row.id) {
                        Text(line)
                            .font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                            .foregroundColor(Facelift.Colors.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                if let score = row.score {
                    Text(score)
                        .font(Facelift.Fonts.serifUpright(24, relativeTo: .title2))
                        .foregroundColor(Facelift.Colors.text)
                }
            }
            .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Facelift.Colors.card))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PeopleSharedCopy.tileLabel(title: row.title, date: row.date, score: row.score)
                            + OwnNightVisibility.shared.spokenSuffix(row.id))
        .accessibilityHint("Opens the night")
    }
}

/// The top of the small profile sheet (`.fbar`): their face, their name in Gelasio and @username
/// in DM Mono, and Following (a fill pill) on the right.
struct FriendSlimBar: View {
    let id: String
    let name: String
    let username: String
    let initial: String
    let avatarURL: String?
    let follow: AnyView?

    var body: some View {
        HStack(spacing: 10) {
            PeopleMatteFace(id: id, name: name, initial: initial, photo: avatarURL, size: 40)
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                    .font(Facelift.Fonts.serifUpright(19, relativeTo: .title3))
                    .foregroundColor(Facelift.Colors.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if !username.isEmpty {
                    Text("@\(username)")
                        .font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                        .foregroundColor(Facelift.Colors.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let follow { follow }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 56)
    }
}

/// Following / Follow / Requested in the slim bar (`.fol`): 44 tall, the fill (the gradient to
/// follow), with a chevron when you follow.
struct FaceliftFollowPill: View {
    let state: FollowState
    var busy = false
    let action: () -> Void

    var body: some View {
        Button {
            FaceliftHaptics.answer(adds: state == .none)
            action()
        } label: {
            HStack(spacing: 6) {
                Text(title)
                if state == .following {
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).accessibilityHidden(true)
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(state == .none ? Facelift.Colors.ink : Facelift.Colors.text)
            .padding(.horizontal, 15)
            .frame(minHeight: Facelift.minTarget)
            .background {
                if state == .none { Capsule().fill(Facelift.Gradients.pastel) } else { Capsule().fill(Facelift.Colors.fill) }
            }
            .contentShape(Capsule())
            .fixedSize()
            .opacity(busy ? 0.6 : 1)
        }
        .buttonStyle(PressResponseStyle(scale: 0.94))
        .disabled(busy)
        .accessibilityHint(state == .requested ? "Cancels your request" : (state == .following ? "Unfollows" : ""))
    }

    private var title: String {
        switch state {
        case .none: return "Follow"
        case .requested: return "Requested"
        case .following: return "Following"
        }
    }
}
