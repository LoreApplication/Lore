import SwiftUI
import LoreCore

// The feed's one extra (LoreCore `FeedExtras`; Noah and Ben, Dec 28 2026): whose turn it is, and the
// trending night's card. The row of people you might know is the feed's own (`SuggestedRow`), and so
// are the day's row and the picks shelf.

/// Which extra the feed has now, and how far down the feed has been read: nothing joins above that.
@MainActor
final class FeedMixStore: ObservableObject {
    /// The one in the feed. Nil while it's being chosen, when nobody has anything, and once it has been
    /// put away: the next takes its place when the feed is opened again.
    @Published private(set) var extra: FeedExtra?
    /// When choosing began, for how long the first in line is waited for.
    @Published private(set) var choosingSince: Date?
    /// The most nights down that have come on screen since the feed last started from the top.
    private(set) var reached = 0
    /// The crowd's routes around where you go out. Nil until the server has answered.
    var crowd: [ExploreRoute]?

    /// Chosen for this opening of the feed, put away since or not.
    private var chosen = false
    /// It has been on screen, so its turn is over at the next opening.
    private var wasSeen = false
    private var onScreen: Set<String> = []
    private var leftAt: Date?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var isSetupTurn: Bool { extra?.kind == .setup }

    // MARK: Where you've read to

    func saw(_ nightId: String, in items: [WeekFeedItem]) {
        onScreen.insert(nightId)
        guard let at = FeedMix.nights(in: items).firstIndex(where: { $0.id == nightId }) else { return }
        reached = max(reached, at + 1)
    }

    func left(_ nightId: String) { onScreen.remove(nightId) }

    // MARK: Opening the feed

    /// Pulled to refresh, or back after a while: the feed starts again from the top, and one that has
    /// been seen makes way. An empty answer about the crowd may have been a lost connection, so it's
    /// asked again.
    func startOver() {
        if crowd?.isEmpty == true { crowd = nil }
        reached = 0
        choosingSince = nil
        guard wasSeen || extra == nil else { return }
        extra = nil
        chosen = false
        wasSeen = false
    }

    func wentAway(now: Date = Date()) { leftAt = now }

    /// True when coming back opened the feed again (`FeedExtras.startsAgain`).
    func cameBack(items: [WeekFeedItem], now: Date = Date()) -> Bool {
        guard let left = leftAt else { return false }
        leftAt = nil
        let first = FeedMix.nights(in: items).first?.id
        let atTop = reached == 0 || first.map(onScreen.contains) ?? true
        guard FeedExtras.startsAgain(away: now.timeIntervalSince(left), atTop: atTop) else { return false }
        startOver()
        return true
    }

    // MARK: Choosing

    /// Gives the spot to whoever's turn it is, once per opening. `content` makes the one chosen.
    func choose(_ states: [FeedExtraKind: FeedExtraState], items: [WeekFeedItem], finished: Bool, me: String?,
                now: Date = Date(), content: (FeedExtraKind) -> FeedExtra.Content?) {
        guard !chosen else { return }
        if choosingSince == nil { choosingSince = now }
        let waited = now.timeIntervalSince(choosingSince ?? now) >= FeedExtras.patience
        guard let kind = turns(me).next(states, waited: waited),
              let after = FeedExtras.place(reached: reached, nights: FeedMix.nights(in: items).count, finished: finished),
              let made = content(kind) else { return }
        chosen = true
        extra = FeedExtra(made, after: after)
    }

    /// It's on screen: that was its turn.
    func saw(_ kind: FeedExtraKind, me: String?) {
        guard !wasSeen, extra?.kind == kind, let key = FeedExtraTurns.key(userId: me) else { return }
        wasSeen = true
        var turns = turns(me)
        turns.shown(kind)
        if let data = try? JSONEncoder().encode(turns) { defaults.set(data, forKey: key) }
    }

    private func turns(_ me: String?) -> FeedExtraTurns {
        FeedExtraTurns.key(userId: me).flatMap { defaults.data(forKey: $0) }
            .flatMap { try? JSONDecoder().decode(FeedExtraTurns.self, from: $0) } ?? FeedExtraTurns()
    }

    // MARK: The row's X

    func isResting(me: String?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        FeedMix.peopleRest(putAway: defaults.string(forKey: Self.peopleKey(me)),
                           today: WeekRhythm.dayString(now, calendar: calendar))
    }

    /// Puts the row away for a week, on this phone. Its spot stays empty until the feed is next opened.
    func putAwayPeople(me: String?, now: Date = Date(), calendar: Calendar = .current) {
        defaults.set(WeekRhythm.dayString(now, calendar: calendar), forKey: Self.peopleKey(me))
        if extra?.kind == .people { extra = nil }
    }

    private static func peopleKey(_ me: String?) -> String { "feed.mix.people.\(me?.lowercased() ?? "")" }
}

extension ExploreHome {
    /// Where you go out, from the feed's own copy of your nights: the area Explore opens on.
    static func make(own posts: [FeedPost], now: Date = Date()) -> ExploreHome {
        make(nights: posts.compactMap { post in
            let open = post.stops.filter { !PrivatePlace.isPrivate(subtype: $0.subtype) }
            return ExploreRouteBuilder.route(
                id: "mine:" + post.id, kind: .mine, nightId: post.id, title: post.title, score: nil,
                nightDate: post.nightDate, stops: open.map {
                    ExploreStopInput(name: $0.name, timeMinutes: $0.timeMinutes, latitude: $0.latitude, longitude: $0.longitude)
                })
        }, now: now)
    }
}

extension NightBrief {
    /// A night many people did, as the feed's card: its places and their map. No name, face, date or
    /// score.
    init(crowd route: ExploreRoute) {
        self.init(id: route.id, title: FeedMixCopy.trendingTitle(route), nightDate: nil,
                  stops: route.stops.map {
                      NightBriefStop(name: $0.name, area: $0.coordinate.nearestNeighborhood,
                                     latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
                  })
    }
}

/// "Trending in the West Village", over a night many people did. A tap opens it on Explore; "Try this
/// night" makes it a plan of yours, right here.
struct FeedTrendingCard: View {
    let route: ExploreRoute
    let onOpen: () -> Void
    @State private var trying: WeekDraft?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WeekSourceLine(text: FeedMixCopy.trending(route))
            NightBriefCard(night: NightBrief(crowd: route), onOpen: onOpen) {
                if let plan = NightPlan.copy(of: route) {
                    TextLinkButton(title: TryThisNight.title) {
                        FaceliftHaptics.answer(adds: true)
                        trying = WeekDraft.trying(plan)
                    }
                    .accessibilityHint("Makes a plan with its stops")
                    .padding(.horizontal, CGFloat(SpruceCard.textInset))
                }
            }
        }
        .fullScreenCover(isPresented: Binding(get: { trying != nil }, set: { if !$0 { trying = nil } })) {
            Facelift.Colors.background.ignoresSafeArea()
                .modifier(TryNightChrome(draft: $trying))
        }
    }
}

#if DEBUG
/// The extras for PR screenshots (`feed-mix`, `feed-mix-dark`, `feed-mix@2`): a friend's popular night,
/// the people you might know, a trending night and Lore's picks, one under the other so each can be
/// looked at. The feed only ever has one of them. Made up.
struct FeedMixShot: View {
    static let screens = ["feed-mix", "feed-mix-dark"]
    @State private var following: Set<String> = []

    static let route: ExploreRoute = {
        func stop(_ name: String, _ latitude: Double, _ longitude: Double) -> ExploreStop {
            ExploreStop(name: name, coordinate: ExploreCoordinate(latitude: latitude, longitude: longitude))
        }
        let stops = [stop("Via Carota", 40.7331, -74.0035), stop("Employees Only", 40.7334, -74.0061),
                     stop("Smalls", 40.7344, -74.0027)]
        return ExploreRoute(id: "crowd:shot", kind: .crowd, title: "Dinner, a bar, then a show", stops: stops)
    }()

    var body: some View {
        ScrollView {
            VStack(spacing: FeedView.postSpacing) {
                // The day's lead with nothing saved: a friend's last night out.
                WeekLeadRow(kicker: WeekCopy.fromNight("Ava"), title: WeekCopy.weekendTitle, line: "Dante, then Smalls",
                            photos: [], place: WeekPlace(name: "Dante", area: "West Village"), action: {})
                    .padding(.horizontal, 12 - Theme.pageEdge)
                VStack(alignment: .leading, spacing: 10) {
                    WeekSourceLine(text: FeedMixCopy.popular)
                    FeedPostCard(post: .constant(WeekShots.satRecent[2]), showScore: true)
                }
                SuggestedRow(suggested: EngagementShots.suggestions.people, following: $following,
                             reasons: EngagementShots.suggestions.reasons, onPutAway: {})
                FeedTrendingCard(route: Self.route, onOpen: {})
                WeekPlaceShelf(places: ["Dante", "Bar Pisellino", "Employees Only"].map {
                    WeekShelfPlace(name: $0, area: "West Village", why: WeekCopy.pickLine, whyIsPersonal: false, photoURL: nil)
                }, saved: [])
                .padding(.horizontal, -Theme.pageEdge)
            }
            .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceSM)
        }
        .background(Facelift.Colors.background.ignoresSafeArea())
    }
}
#endif
