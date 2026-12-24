import SwiftUI
import UIKit
import LoreCore

// "This is Riley's lore. What's yours?": the first You and the first feed, already full, letting go
// a few pieces at a time. They're drawn with the real profile's and the feed's own pieces, on the
// made-up nights in LoreCore's `LoreIntroExamples`. The real page is under them the whole time,
// loading as it always does. When each plays: LoreIntroStore.swift.
//
// Nothing on them opens or loads, and a touch only moves them along.

// MARK: - Pictures

/// How the cards are told about one: a made-up address where a real photo has its link, so nothing
/// asks the network for it.
enum IntroPhotoAddress {
    private static let scheme = "lore-intro:"

    static func of(_ number: Int) -> String { "\(scheme)\(number)" }

    /// Nil for a real photo's link.
    static func number(_ address: String?) -> Int? {
        guard let address, address.hasPrefix(scheme) else { return nil }
        return Int(address.dropFirst(scheme.count))
    }
}

/// One of the eight pictures on the full pages: `intro-1` to `intro-8` in the asset catalog, or
/// lights drawn out of focus while there isn't one.
struct IntroPhoto: View {
    let number: Int

    var body: some View {
        if let image = UIImage(named: "intro-\(number)") {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            IntroNightLights(index: number - 1)
        }
    }
}

// MARK: - Lines

/// The one line over the page, tagged "Example" while the page is someone else's.
struct IntroLine: View {
    let text: String
    var isExample = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceSM) {
                line.fixedSize()
                Spacer(minLength: 0)
                if isExample { ExampleTag() }
            }
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                line.fixedSize(horizontal: false, vertical: true)
                if isExample { ExampleTag() }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
    }

    private var line: some View {
        Text(text)
            .font(Facelift.Fonts.serif(24, relativeTo: .title2))
            .foregroundColor(Facelift.Colors.text)
            // The italic's last letter leans past its advance.
            .padding(.trailing, 4)
            .tabSkyScrim()
            .accessibilityAddTraits(.isHeader)
    }

    /// Where it sits over the profile's tile.
    func overTile() -> some View {
        padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 10)
    }
}

/// "What's yours?" over your own tile, from the moment the full page lets go until you leave.
struct YouIntroQuestion: View {
    @ObservedObject private var store = LoreIntroStore.shared

    var body: some View {
        if store.showsQuestion { IntroLine(text: LoreIntroCopy.yours).overTile() }
    }
}

// MARK: - Over the real pages

/// Put on your profile: the full page over it while it plays, then a soft fade into yours.
struct YouIntroOverlay: ViewModifier {
    @ObservedObject private var store = LoreIntroStore.shared

    func body(content: Content) -> some View {
        content
            .opacity(store.you == nil ? 1 : 0)
            .allowsHitTesting(store.you == nil)
            .accessibilityHidden(store.you != nil)
            .overlay {
                if let stage = store.you {
                    YouIntroPage(stage: stage, person: store.person)
                        .modifier(IntroTouch(label: LoreIntroCopy.theirs(store.person)))
                        .transition(.opacity)
                }
            }
    }
}

/// Put on the feed's content: two nights over it while they play.
struct FeedIntroOverlay: ViewModifier {
    /// Nil while the feed doesn't know yet.
    let isEmpty: Bool?
    @ObservedObject private var store = LoreIntroStore.shared

    func body(content: Content) -> some View {
        content
            .opacity(store.feed == nil ? 1 : 0)
            .allowsHitTesting(store.feed == nil)
            .accessibilityHidden(store.feed != nil)
            .overlay(alignment: .top) {
                if let stage = store.feed {
                    FeedIntroCards(stage: stage, person: store.person)
                        .modifier(IntroTouch(label: LoreIntroCopy.feed(store.person)))
                        .transition(.opacity)
                }
            }
            .onChange(of: isEmpty, initial: true) { _, now in store.feedKnows(isEmpty: now) }
    }
}

/// Any touch moves it along, a tap or the start of a scroll. Nothing under it can be pressed. For
/// Switch Control and Voice Control it's one button.
private struct IntroTouch: ViewModifier {
    let label: String
    @GestureState private var down = false

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(false)
            .overlay {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).updating($down) { _, state, _ in state = true })
            }
            .onChange(of: down) { _, isDown in
                if isDown { LoreIntroStore.shared.touched() }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { LoreIntroStore.shared.touched() }
            .accessibilityIdentifier("intro.full")
    }
}

// MARK: - You

/// The full You page at one stage. Each piece leaves upwards as it fades, and what's under it moves
/// up into its place.
struct YouIntroPage: View {
    let stage: YouIntroStage
    let person: LoreIntroPerson
    private let examples: LoreIntroExamples
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(stage: YouIntroStage, person: LoreIntroPerson, now: Date = Date()) {
        self.stage = stage
        self.person = person
        examples = LoreIntroExamples(now: now)
    }

    private var leaves: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity, removal: .opacity.combined(with: .offset(y: -28)))
    }

    /// The numbers go with the nights.
    private var stats: [ProfileTileStat] {
        guard stage.facesLeft == nil else { return [] }
        return [ProfileTileStat(value: "\(LoreIntroExamples.nightTotal)", label: "nights"),
                ProfileTileStat(value: "\(LoreIntroExamples.weeksInARow)", label: "weeks in a row")]
    }

    var body: some View {
        // As the real page: a scroll view, so both start at the same height.
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                IntroLine(text: LoreIntroCopy.theirs(person), isExample: true).overTile()
                IntroTile(name: person.name, username: person.username, initial: person.initial, stats: stats)
                ProfileV2TabBar(selection: .constant(stage.facesLeft == nil ? .nights : .people))
                    .padding(.top, 6)
                if let left = stage.facesLeft {
                    people(left).padding(.top, Facelift.Space.md).transition(.opacity)
                } else {
                    nights.padding(.top, Theme.spaceMD).transition(leaves)
                }
                Color.clear.frame(height: 90)
            }
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(true)
    }

    // MARK: Nights

    private var nights: some View {
        VStack(alignment: .leading, spacing: 0) {
            if stage.showsTop {
                TopNightHero(night: shelf(examples.top, area: LoreIntroExamples.area), fresh: false, menu: nil,
                             onOpen: { _ in })
                    .transition(leaves)
            }
            if stage.showsLately {
                LatelySection(nights: examples.lately.map { shelf($0, area: nil) }, landed: nil, onOpen: { _ in })
                    .transition(leaves)
            }
            NightsTabLabel(title: ProfileShelf.topRowsHeading)
            RankedNightCard(night: NightBrief(examples.second, isFriends: false), rank: 2, onOpen: {}) { EmptyView() }
                .padding(.horizontal, NightsTabLook.edge)
            NightsTabLabel(title: ProfileShelf.calendarHeading(friendFirstName: person.firstName))
            NightsCalendarView(nights: examples.calendarDays.map { CalendarNight(id: $0, day: $0, title: "") },
                               onOpen: { _ in })
                .padding(.horizontal, Theme.pageEdge)
        }
    }

    private func shelf(_ night: LoreIntroNight, area: String?) -> ShelfNight {
        ShelfNight(id: night.id, title: night.title, day: night.day,
                   detail: ProfileShelf.stopsLine(stops: night.stops.count, area: area),
                   photoURL: night.photos.first.map(IntroPhotoAddress.of))
    }

    // MARK: People

    private func people(_ left: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            WebSectionHeading(title: PeopleListCopy.heading(isOwn: false, firstName: person.firstName))
            PeopleStarRing(owner: CircleOwner(id: person.username, firstName: person.firstName, initial: person.initial,
                                              avatarURL: nil),
                           people: LoreIntroExamples.people.prefix(left).map {
                               PeopleRow(id: "lore-intro-\($0)", userId: nil, name: $0, kind: .lore, nightsTogether: 1)
                           },
                           onOpen: { _ in }, onStar: {})
        }
    }
}

/// The profile's own tile, with its buttons, so it is as tall as the one it fades into. Under it,
/// the gap your header leaves.
struct IntroTile: View {
    let name: String
    let username: String
    let initial: String
    let stats: [ProfileTileStat]

    var body: some View {
        FaceliftProfileTile(name: name, username: username, stats: stats) {
            FaceliftTileAvatar(initial: initial, photoURL: nil)
                .frame(width: Facelift.minTarget + 2, height: Facelift.minTarget + 2)
        } actions: {
            HStack(spacing: 10) {
                FaceliftTileButton(symbol: "square.and.arrow.up", label: "Share profile") {}
                FaceliftTileButton(symbol: "gearshape", label: "Settings") {}
            }
        } buttons: {
            FaceliftTilePill(title: "Following", hint: "") {}
            FaceliftTilePill(title: "Edit profile", hint: "") {}
        }
        .padding(.horizontal, CGFloat(ProfileBannerSpec.outer))
        .padding(.bottom, 14)
    }
}

// MARK: - The feed

/// Two friends' nights, as the feed draws them.
struct FeedIntroCards: View {
    let stage: FeedIntroStage
    let person: LoreIntroPerson
    private let examples: LoreIntroExamples

    init(stage: FeedIntroStage, person: LoreIntroPerson, now: Date = Date()) {
        self.stage = stage
        self.person = person
        examples = LoreIntroExamples(now: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FeedView.postSpacing) {
            IntroLine(text: LoreIntroCopy.feed(person), isExample: true)
            ForEach(examples.feed.prefix(stage.rawValue)) { night in
                NightBriefCard(night: NightBrief(night, isFriends: true), face: NightCardFace(key: night.who, name: night.who))
                    .spruceCardBleed()
                    .transition(.opacity)
            }
        }
    }
}

extension NightBrief {
    /// No places on it: two pictures instead of the map, so nothing asks Apple for one.
    init(_ night: LoreIntroNight, isFriends: Bool) {
        self.init(id: night.id, title: night.title, who: isFriends ? night.who : "", person: night.person,
                  nightDate: night.day,
                  stops: night.stops.map { NightBriefStop(name: $0.name, minutes: $0.minutes) },
                  photos: night.photos.map(IntroPhotoAddress.of),
                  score: NightSkyV4Score(text: night.score, caption: "score", isNumber: true, spoken: "Score \(night.score)"))
    }
}

#if DEBUG
// MARK: - Screenshots (light and dark)

/// `intro-full`: You as it first opens. `intro-fading`: the nights gone, faces turning into stars.
/// `intro-yours`: what's left, on a new account. `intro-feed`: the first feed.
struct LoreIntroShot: View {
    static let bases = ["intro-full", "intro-fading", "intro-yours", "intro-feed"]
    static let screens = bases + bases.map { $0 + "-dark" }

    let name: String

    private var base: String { name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name }
    private var tab: AppTab { base == "intro-feed" ? .feed : .profile }

    var body: some View {
        VStack(spacing: 0) {
            HeaderView(tab: tab, activityBell: tab == .feed && MainNav().hasActivityBell)
            page
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TabBarView(tab: tab, onTab: { _ in }, onAdd: {})
        }
        .background { TabSkyGround(tab: tab) }
        .modifier(TabSkyHost(following: 0))
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }

    @ViewBuilder private var page: some View {
        switch base {
        case "intro-full": YouIntroPage(stage: .full, person: .riley)
        case "intro-fading": YouIntroPage(stage: .faces(3), person: .riley)
        case "intro-feed":
            ScrollView {
                FeedIntroCards(stage: .two, person: .riley)
                    .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceSM).padding(.bottom, 90)
            }
        default:
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    IntroLine(text: LoreIntroCopy.yours).overTile()
                    IntroTile(name: "Dana Kim", username: "danakim", initial: "D", stats: [])
                    ProfileV2TabBar(selection: .constant(.people)).padding(.top, 6)
                    FirstPeopleSky(owner: CircleOwner(id: "danakim", firstName: "Dana", initial: "D", avatarURL: nil),
                                   people: [], breathes: true, onOpen: { _ in }, onLogNight: {}, onReturn: {})
                        .padding(.top, Facelift.Space.md)
                }
            }
        }
    }
}
#endif
