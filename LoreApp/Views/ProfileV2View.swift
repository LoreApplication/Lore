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
    /// A friend's shared web: the people who came along on your nights together, given up front.
    var sharedPeople: [PeopleRow]? = nil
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
            // Coming back offline keeps the circle that had loaded.
            if loaded { return }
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
    /// The weeks behind "weeks in a row", for its heat. Nil for every other stat.
    var streakWeeks: Int? = nil
    var id: String { label }
    /// Drawn on the banner's ink chip, in this heat (from 2 weeks on).
    var chipHeat: StreakHeatTier? {
        streakWeeks.flatMap { StreakHeatBanner.showsChip(weeks: $0) ? StreakHeatTier(weeks: $0) : nil }
    }
    var showsChip: Bool { chipHeat != nil }
    /// What VoiceOver reads: "60 nights", "3 weeks in a row", "Top 5% in NYC" (one phrase, not
    /// "60, nights").
    var spoken: String { "\(value) \(label)" }
}

/// The profile header as the mockups draw it (`.phead`): the pastel gradient with a grain and two
/// soft blobs; a dark round avatar with its initial in Gelasio and your @handle beside it; round
/// glass buttons on the right (share, settings); your name; then your stats, Gelasio numbers over
/// DM Mono labels, with Following and Edit profile by them. A card of its own since Profile lost
/// the app name over it (Ben, Dec 22 2026). Its sizes are LoreCore's `ProfileBannerSpec`. The
/// gradient is the same in light and dark mode, so everything on it is too.
struct FaceliftProfileTile<Avatar: View, Actions: View, Buttons: View>: View {
    let name: String
    let username: String
    let stats: [ProfileTileStat]
    /// Your name font (Make it yours, `NameFontChoice`); Glam, the mockups' Playfair, by default.
    var nameFont: Font = Facelift.Fonts.name(CGFloat(ProfileBannerSpec.nameSize), relativeTo: .largeTitle)
    /// Your header color (Make it yours).
    var accent: ProfileAccent = .standard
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
                if handleByPhoto { handle }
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
                    // The streak's chip has an edge of its own, so it needs no hairline by it.
                    if stat.showsChip || stats[index - 1].showsChip {
                        Color.clear.frame(width: 14, height: 1)
                    } else {
                        Rectangle().fill(Facelift.Colors.ink.opacity(0.14)).frame(width: 1)
                            .padding(.horizontal, 16)
                            .accessibilityHidden(true)
                    }
                }
                statCell(stat)
            }
        }
        .fixedSize()
    }

    /// The number over its label. From 2 weeks on the streak's sits on the ink chip, in its heat.
    @ViewBuilder private func statCell(_ stat: ProfileTileStat) -> some View {
        let cell = VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let heat = stat.chipHeat {
                    StreakFlame(heat: heat, font: .system(.footnote, weight: .bold), onInk: true)
                }
                valueText(stat).tracking(-0.2)
            }
            labelText(stat)
        }
        .fixedSize()
        Group {
            if stat.showsChip {
                cell
                    .padding(.horizontal, CGFloat(Spec.chipHorizontal)).padding(.vertical, CGFloat(Spec.chipVertical))
                    .background { chip }
                    // Drawn into the gaps around the row, so the chip adds no height.
                    .padding(.vertical, -CGFloat(Spec.chipVertical))
            } else {
                cell
            }
        }
        .statSpoken(stat)
    }

    /// At accessibility sizes: "32 nights" on a line of its own, wrapping between words.
    @ViewBuilder private func largeStat(_ stat: ProfileTileStat) -> some View {
        let line = HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let heat = stat.chipHeat {
                StreakFlame(heat: heat, font: .system(.footnote, weight: .bold), onInk: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                valueText(stat)
                labelText(stat).fixedSize(horizontal: false, vertical: true)
            }
        }
        Group {
            if stat.showsChip {
                line.padding(.horizontal, CGFloat(Spec.chipHorizontal)).padding(.vertical, 6).background { chip }
            } else {
                line
            }
        }
        .statSpoken(stat)
    }

    private var chip: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(faceliftRGB(StreakHeatBanner.chip))
    }

    private func valueText(_ stat: ProfileTileStat) -> Text {
        let text = Text(stat.value).font(Facelift.Fonts.serifUpright(20, relativeTo: .title3))
        if let heat = stat.chipHeat { return text.foregroundStyle(heat.gradient(onInk: true)) }
        return text.foregroundStyle(Facelift.Colors.ink)
    }

    private func labelText(_ stat: ProfileTileStat) -> some View {
        Text(stat.label)
            .font(Facelift.Fonts.mono(10.5, relativeTo: .caption2))
            .foregroundColor(stat.showsChip ? faceliftRGB(StreakHeatBanner.chipLabel)
                                            : Facelift.Colors.ink.opacity(Spec.labelOpacity))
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

    private var live: Bool {
        ProfileHeaderDrift.isLive(reduceMotion: reduceOverride ?? systemReduceMotion, still: MotionEnv.still)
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

    /// The clock runs only while the lights may move, and stops while another tab is shown.
    @ViewBuilder private func lights(in size: CGSize) -> some View {
        if live {
            TimelineView(.animation(minimumInterval: ProfileHeaderDrift.frameInterval, paused: tabPageHidden)) { context in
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
/// the little cluster, the first ring, the whole sky), and Profile opens on Nights while the web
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
    @State private var scrollToTop = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    /// The tier your people make, never below the highest you've seen (a fixture: as drawn).
    private var tier: WebTier {
        let computed = PeopleWeb.tier(people: people.sections.all, thresholds: tiers.thresholds)
        return WebTierMark.shown(computed: computed, seen: fixture == nil ? tiers.seen : nil)
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header.id(ProfileScrollID.top)
                // The #1 and Lately are on Nights now: the header stays short, so the web fits on
                // the first screen.
                ProfileV2TabBar(selection: Binding(get: { tab }, set: { tab = $0; tabChosen = true }))
                    .padding(.top, 6)
                switch tab {
                case .people:
                    OwnPeopleSection(model: people, me: me, nights: Array(model.db.evenings.values),
                                     nightTags: model.db.nightTags, photosByNight: photosByNight,
                                     initialMode: fixture?.peopleMode, initialSelection: fixture?.peopleSelection,
                                     tier: tier,
                                     onOpenProfile: { shownProfile = $0 }, onLogNight: onLogNight)
                        .padding(.top, Facelift.Space.md)
                case .nights:
                    let nights = timeline
                    if nights.isEmpty {
                        EmptyStateBlock(copy: EmptyStates.profileNights, screen: .nights, onLogNight: onLogNight)
                            .padding(.top, Theme.spaceMD)
                    } else {
                    // Your #1 and Lately (ProfileShelf.swift).
                    OwnProfileShelf(model: model, photosByNight: photosByNight, isPreview: fixture != nil, visit: visit)
                    // Your Hall of Fame (#358): the nights you put in it, with the orb, under your #1
                    // and Lately.
                    OwnHallOfFameShelf(model: model, photosByNight: photosByNight, isPreview: fixture != nil, visit: visit)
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
            // How far you've scrolled, for the Orbit nav's fold (#370).
            .background(alignment: .top) { OrbitScrollProbe() }
            // And for the slim header card that comes down over the page.
            .background(alignment: .top) { ProfileHeaderScrollProbe() }
        }
        // The slim header card over the top of the page once the tile has scrolled away.
        .modifier(ProfileHeaderPinOverlay(info: pinned, reduceMotion: reduceMotion, proxy: proxy))
        .tabPageGround(Facelift.Colors.background)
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
        // Asked for the top of the page.
        .onChange(of: scrollToTop) { _, _ in
            if reduceMotion {
                proxy.scrollTo(ProfileScrollID.top, anchor: .top)
            } else {
                withAnimation { proxy.scrollTo(ProfileScrollID.top, anchor: .top) }
            }
        }
        }
        .task(id: visit) {
            await tiers.load(userId: fixture == nil ? me.id : nil)
            await people.load()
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
                           isPresented: Binding(get: { recap != nil }, set: { if !$0 { recap = nil } }))
        }
    }
}

// MARK: - Someone else's profile

/// Someone else's profile with the flag on (people-core pick 2): the slim bar FriendProfileView
/// builds, then your shared web first ("12 nights together", the two of you in the middle, the
/// people who came along around you, the film strip), then "Sam's top nights" with their stats,
/// then their tabs. `status` (blocked, loading, private, failed) shows in place of all of it.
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
    @StateObject private var mutuals = MutualsModel()
    @State private var showRankInfo = false
    @StateObject private var cityRank = FriendCityRankModel()
    @ObservedObject private var snapshot = MyNightsSnapshot.shared
    @Environment(\.openFriendProfile) private var openProfile
    @Environment(\.closeFriendProfile) private var closeProfile
    @Environment(\.friendExtrasFixture) private var extrasFixture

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

    private var friendOwner: CircleOwner {
        CircleOwner(id: model.userId, firstName: firstName, initial: model.initial, avatarURL: model.avatarURL)
    }

    private var meOwner: CircleOwner {
        CircleOwner(id: myId ?? "", firstName: "You", initial: snapshot.initial ?? "Y", avatarURL: snapshot.avatarURL)
    }

    /// "41 nights" (or "41+ nights" while more are loading).
    private var nightsLine: String? {
        guard model.canSeeNights, !model.posts.isEmpty else { return nil }
        return model.moreToLoad ? "\(model.posts.count)+ nights" : countWord(model.posts.count, "night")
    }

    /// Their stats under "Sam's top nights": nights and their Top % in NYC (as their header had).
    private var topStats: [ProfileTileStat] {
        var out: [ProfileTileStat] = []
        if model.canSeeNights, !model.posts.isEmpty {
            out.append(ProfileTileStat(value: model.moreToLoad ? "\(model.posts.count)+" : "\(model.posts.count)",
                                       label: model.posts.count == 1 ? "night" : "nights"))
        }
        if let bucket = cityRank.bucket { out.append(ProfileTileStat(value: bucket.label, label: "in NYC")) }
        return out
    }

    /// Your nights together and who came along, from what's loaded (their nights, your library).
    private var sharedData: (rows: [FriendSharedNightRow], people: [PeopleRow]) {
        let built = friendSharedNights(ids: together.nightIds, posts: model.posts, db: snapshot.db,
                                       members: circle.circle.members, showScores: showScores)
        let people = fixture?.sharedPeople
            ?? PeopleSharedWeb.people(on: built.nights, me: myId, friend: model.userId)
        return (built.rows, people)
    }

    /// The people you both go out with, for the web with no nights yet.
    private var mutualRows: [PeopleRow] {
        mutuals.people.map {
            PeopleRow(id: $0.userId, userId: $0.userId, username: $0.username,
                      name: ($0.displayName?.isEmpty == false ? $0.displayName : nil) ?? $0.username,
                      avatarUrl: $0.avatarUrl, kind: .lore, nightsTogether: 0)
        }
    }

    @ViewBuilder private var shared: some View {
        let data = sharedData
        FriendSharedSection(friend: friendOwner, me: meOwner, nightCount: together.nightIds.count, rows: data.rows,
                            people: data.people, mutuals: mutualRows, status: together.status,
                            freezesOrbit: fixture != nil,
                            onRetry: {
                                Task { await together.load(me: myId, friend: model.userId, name: firstName) }
                            },
                            onSeeAll: {
                                if let myId {
                                    pair = CirclePair(a: myId, b: model.userId, title: "You and \(firstName)",
                                                      nightIds: together.nightIds.isEmpty ? nil : together.nightIds)
                                }
                            },
                            onOpenNight: { openNight = ProfileV2NightID(value: $0) },
                            onOpenPerson: { row in
                                guard let id = row.userId else { return }
                                let ref = FriendRef(id: id, username: row.username, displayName: row.name, avatarURL: row.avatarUrl)
                                if let openProfile { openProfile(ref) } else { shownProfile = ref }
                            },
                            onLogNight: {
                                guard fixture == nil else { return }
                                let request = LogNightWithRouter.Request(friendId: model.userId, name: firstName)
                                afterClosingFriendProfile(closeProfile) { LogNightWithRouter.shared.request = request }
                            })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let crumbDepth {
                    ProfileBreadcrumbRow(depth: crumbDepth)
                        .padding(.horizontal, Theme.pageEdge)
                }
                header
                if let status {
                    status
                        .padding(.horizontal, Theme.pageEdge)
                } else {
                    if !model.isMe {
                        shared
                        FriendTopNightsSection(friendFirstName: firstName, nightsLine: nightsLine, stats: topStats,
                                               top: Array(friendRankedPosts(model.posts).prefix(3)),
                                               showScores: showScores,
                                               onOpen: { openNight = ProfileV2NightID(value: $0) },
                                               onTapRank: { showRankInfo = true })
                    }
                    // Their Hall of Fame (#358): their marked nights you can read.
                    FriendHallOfFameShelf(model: model, preview: fixture.map { $0.friendHallOfFame ?? [] })
                    ProfileV2TabBar(selection: $tab)
                        .padding(.top, Facelift.Space.xl)
                    tabContent
                    Color.clear.frame(height: Theme.spaceXL)
                }
            }
        }
        .background(Facelift.Colors.background.ignoresSafeArea())
        .task(id: "mutuals|\(model.userId)") {
            if let extrasFixture { mutuals.useFixture(extrasFixture.mutuals, owner: model.userId); cityRank.useFixture(extrasFixture.cityRank); return }
            guard fixture == nil else { return }
            await mutuals.load(me: myId, owner: model.userId)
            await cityRank.load(userId: model.userId)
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
                .padding(.top, Facelift.Space.md)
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
                               onOpen: { openNight = ProfileV2NightID(value: $0.nightId) },
                               // Their nights are still loading: quiet squares, not the empty line.
                               loading: model.nightsLoading && model.posts.isEmpty)
                .padding(.top, Theme.spaceMD)
        }
    }

    /// Their nights newest first, as the cards on their current profile. The rank on each card is
    /// its place among their loaded nights.
    private var friendTimeline: some View {
        let ranks = Dictionary(friendRankedPosts(model.posts).map { ($0.post.id, $0.rank) },
                               uniquingKeysWith: { first, _ in first })
        // Under the calendar like your own list, so a short one is built whole too.
        return NightListStack(count: model.posts.count, spacing: Theme.spaceMD) {
            if model.nightsLoading && model.posts.isEmpty {
                ScreenLoading(screen: .nights, padding: Theme.spaceXL)
            }
            ForEach(model.posts) { post in
                FriendNightCard(post: model.binding(for: post), rank: ranks[post.id] ?? 0, showScores: showScores)
                    // Layout spruce-up 2: 6 pt from the screen's edge.
                    .spruceCardBleed()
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
            ScreenLoading(screen: .people)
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

// MARK: - A friend's profile: your shared web first (people-core pick 2)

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
                                             score: simpleRowScore(post.score, scoresVisible: showScores,
                                                                   bandLabel: bandForScore(post.score).label)))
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

/// The top of a friend's profile under the slim bar (`.shd` + `.fweb`): "you & sam" in DM Mono,
/// "12 nights together" in Gelasio 31 with See all, your shared web, then the film strip of
/// those nights (newest first). One night: "1 night together" and that night as a card. None:
/// "You both go out with Ben and Jake", the two of you apart, and "Log a night with Dana".
struct FriendSharedSection: View {
    let friend: CircleOwner
    let me: CircleOwner
    /// Nights together (`nights_together`), even past the ones loaded.
    let nightCount: Int
    let rows: [FriendSharedNightRow]
    let people: [PeopleRow]
    let mutuals: [PeopleRow]
    /// Until your nights together have loaded nothing says there are none.
    var status: TogetherLineModel.Status = .ready
    var freezesOrbit = false
    var onRetry: () -> Void = {}
    let onSeeAll: () -> Void
    let onOpenNight: (String) -> Void
    let onOpenPerson: (PeopleRow) -> Void
    let onLogNight: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if status == .ready { answer } else { waiting }
        }
    }

    /// Still loading, or it couldn't load: who it's about, and Try again.
    private var waiting: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(PeopleSharedCopy.waitingKicker(friendFirstName: friend.firstName))
                .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                .foregroundColor(Facelift.Colors.textSecondary)
            if status == .loading {
                ScreenLoading(screen: .nights, padding: Theme.spaceXL, line: PeopleSharedCopy.loading)
            } else {
                Text(PeopleSharedCopy.failed)
                    .font(Theme.body).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextLinkButton(title: "Try again", action: onRetry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24).padding(.top, 14)
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
                .padding(.leading, 24).padding(.trailing, 14).padding(.top, 14)
            PeopleSharedWebView(people: nightCount > 0 ? people : mutuals, friend: friend, me: me, nights: nightCount,
                                freezesOrbit: freezesOrbit, onOpen: onOpenPerson)
                .padding(.top, 6)
            if nightCount > 1 || (nightCount > 0 && rows.count > 1) {
                NightsFilmStrip(rows: rows, onOpen: onOpenNight)
                    .padding(.top, 4)
            } else if nightCount > 0, let only = rows.first {
                FriendOneNightCard(row: only, friendFirstName: friend.firstName) { onOpenNight(only.id) }
                    .padding(.horizontal, 16).padding(.top, 12)
            } else if nightCount == 0 {
                VStack(alignment: .leading, spacing: 14) {
                    Text(PeopleSharedCopy.zeroBody(friendFirstName: friend.firstName))
                        .font(.system(size: 15)).foregroundColor(Facelift.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(PeopleSharedCopy.logWith(friendFirstName: friend.firstName), action: onLogNight)
                        .buttonStyle(.gradientPill)
                        .frame(minHeight: 48)
                }
                .padding(.horizontal, 24).padding(.top, 4)
            }
        }
    }

    private var heading: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(PeopleSharedCopy.kicker(friendFirstName: friend.firstName, nights: nightCount))
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                    .foregroundColor(Facelift.Colors.textSecondary)
                Text(nightCount > 0 ? PeopleSharedCopy.title(nights: nightCount)
                                    : PeopleSharedCopy.zeroTitle(mutualFirstNames: mutuals.map(\.firstName)))
                    .font(Facelift.Fonts.serifUpright(nightCount > 0 ? 31 : 25, relativeTo: .title))
                    .tracking(-0.4)
                    .foregroundColor(Facelift.Colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if nightCount > 1 {
                Button(action: onSeeAll) {
                    Text(PeopleSharedCopy.seeAll)
                        .font(.system(size: 13.5, weight: .semibold)).foregroundColor(Facelift.Colors.text)
                        .padding(.horizontal, 14)
                        .frame(minHeight: Facelift.minTarget)
                        .background(Capsule().fill(Facelift.Colors.fill))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Lists your nights together, newest first")
            }
        }
    }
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
                    Button { onOpen(row.id) } label: { frame(row) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(PeopleSharedCopy.tileLabel(title: row.title, date: row.date, score: row.score))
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
            Color(red: 0x1A / 255, green: 0x17 / 255, blue: 0x16 / 255)
            if let url = row.coverURL { ProfilePhoto(url: url) }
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
                    Text(d)
                        .font(Facelift.Fonts.mono(10.5, relativeTo: .caption2))
                        .foregroundColor(Color.white.opacity(0.66))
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
/// Jules", your score.
struct FriendOneNightCard: View {
    let row: FriendSharedNightRow
    let friendFirstName: String
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                ZStack {
                    Facelift.Colors.fill
                    if let url = row.coverURL { ProfilePhoto(url: url) }
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title.isEmpty ? "A night out" : row.title)
                        .font(Facelift.Fonts.serifUpright(18, relativeTo: .headline))
                        .foregroundColor(Facelift.Colors.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(PeopleSharedCopy.firstWith(friendFirstName: friendFirstName, date: row.date))
                        .font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                        .foregroundColor(Facelift.Colors.textSecondary)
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
        .accessibilityLabel(PeopleSharedCopy.tileLabel(title: row.title, date: row.date, score: row.score))
        .accessibilityHint("Opens the night")
    }
}

/// "Sam's top nights" (`.fsec`): a hairline, the heading in Gelasio with "41 nights" in DM Mono,
/// their stats (Gelasio numbers over DM Mono words), and their top three on a card: rank, photo,
/// name, date, score.
struct FriendTopNightsSection: View {
    let friendFirstName: String
    let nightsLine: String?
    let stats: [ProfileTileStat]
    let top: [RankedFriendPost]
    let showScores: Bool
    let onOpen: (String) -> Void
    /// A tap on their Top %: what it means (a rough band, not a ranking).
    var onTapRank: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Facelift.Colors.line).frame(height: 1)
            HStack(alignment: .firstTextBaseline) {
                Text(PeopleSharedCopy.topNightsTitle(friendFirstName: friendFirstName))
                    .font(Facelift.Fonts.serifUpright(19, relativeTo: .title3))
                    .foregroundColor(Facelift.Colors.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let nightsLine {
                    Text(nightsLine)
                        .font(Facelift.Fonts.mono(12.5, relativeTo: .caption))
                        .foregroundColor(Facelift.Colors.textSecondary)
                }
            }
            .padding(.horizontal, 24).padding(.top, 20)
            if !stats.isEmpty {
                WrapHStack(spacing: 0) {
                    ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                        HStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(stat.value)
                                    .font(Facelift.Fonts.serifUpright(21, relativeTo: .title3))
                                    .foregroundColor(Facelift.Colors.text)
                                Text(stat.label)
                                    .font(Facelift.Fonts.mono(11, relativeTo: .caption2))
                                    .foregroundColor(Facelift.Colors.textSecondary)
                            }
                            .fixedSize()
                            if index < stats.count - 1 {
                                Rectangle().fill(Facelift.Colors.line).frame(width: 1).padding(.horizontal, 16)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .contentShape(Rectangle())
                        .onTapGesture { if stat.label == "in NYC" { onTapRank?() } }
                        .accessibilityAddTraits(stat.label == "in NYC" && onTapRank != nil ? .isButton : [])
                        .accessibilityHint(stat.label == "in NYC" && onTapRank != nil ? "Says what it means" : "")
                    }
                }
                .padding(.horizontal, 24).padding(.top, 12)
            }
            if !top.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(top.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Rectangle().fill(Facelift.Colors.line).frame(height: 1) }
                        row(item)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Facelift.Colors.card))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
                .padding(.horizontal, 16).padding(.top, 12)
            }
        }
        .padding(.top, 26)
    }

    private func row(_ item: RankedFriendPost) -> some View {
        let post = item.post
        let score = simpleRowScore(post.score, scoresVisible: showScores, bandLabel: bandForScore(post.score).label)
        let date = PeopleWebCopy.shortDate(post.nightDate)
        return Button { onOpen(post.nightId ?? post.id) } label: {
            HStack(spacing: 12) {
                Text("\(item.rank)")
                    .font(Facelift.Fonts.serifUpright(18, relativeTo: .headline))
                    .foregroundColor(Facelift.Colors.text)
                    .frame(width: 22)
                ZStack {
                    Facelift.Colors.fill
                    if let url = post.photosCoverFirst.first { ProfilePhoto(url: url) }
                }
                .frame(width: 50, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(post.title.isEmpty ? "A night out" : post.title)
                        .font(Facelift.Fonts.serifUpright(16, relativeTo: .body))
                        .foregroundColor(Facelift.Colors.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let date {
                        Text(date)
                            .font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                            .foregroundColor(Facelift.Colors.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                if let score {
                    Text(score)
                        .font(Facelift.Fonts.serifUpright(18, relativeTo: .headline))
                        .foregroundColor(Facelift.Colors.text)
                }
            }
            .padding(.vertical, 8)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(friendFirstName)'s number \(item.rank), \(post.title)" + (date.map { ", \($0)" } ?? "")
                            + (score.map { ", \($0)" } ?? ""))
        .accessibilityAddTraits(.isButton)
    }
}

/// The slim bar on a friend's profile (`.fbar`): their face, their name in Gelasio and @username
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
        Button(action: action) {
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
        }
        .buttonStyle(.plain)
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
