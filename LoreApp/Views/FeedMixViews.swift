import SwiftUI
import LoreCore

// What's mixed in among the feed's nights (LoreCore `FeedMix`; Noah, Dec 23 2026): the row of people
// you might know is the feed's own (`SuggestedRow`), and these are the trending night, the Lore pick
// and what the phone remembers.

/// What the feed has mixed in, and how far down it has been read: nothing joins above that.
@MainActor
final class FeedMixStore: ObservableObject {
    @Published private(set) var mix = FeedMix()
    /// The most nights down that have come on screen since the feed last started from the top.
    private(set) var reached = 0
    /// The crowd's routes around where you go out. Nil until the server has answered.
    var crowd: [ExploreRoute]?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func saw(_ nightId: String, in items: [WeekFeedItem]) {
        guard let at = FeedMix.nights(in: items).firstIndex(where: { $0.id == nightId }) else { return }
        reached = max(reached, at + 1)
    }

    /// Pulled to refresh: the feed starts again from the top. An empty answer about the crowd may have
    /// been a lost connection, so it's asked again.
    func startOver() {
        if crowd?.isEmpty == true { crowd = nil }
        reached = 0
        mix = FeedMix()
    }

    /// Takes in what has loaded. The day's popular night is kept, so it's the same one all day.
    func settle(_ new: FeedMix, items: [WeekFeedItem], me: String?, now: Date = Date(), calendar: Calendar = .current) {
        var new = new
        let day = WeekRhythm.dayString(now, calendar: calendar)
        let fresh = FeedMix.newNights(in: items)
        if let kept = defaults.stringArray(forKey: Self.key("popular", me)), kept.count == 2, kept[0] == day,
           fresh.contains(kept[1]) {
            new.popular = kept[1]
        } else if let popular = new.popular {
            defaults.set([day, popular], forKey: Self.key("popular", me))
        }
        let next = mix.settled(with: new, items: items, reached: reached)
        if next != mix { mix = next }
    }

    // MARK: The row's X

    func isResting(me: String?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        FeedMix.peopleRest(putAway: defaults.string(forKey: Self.key("people", me)),
                           today: WeekRhythm.dayString(now, calendar: calendar))
    }

    /// Puts the row away for a week, on this phone.
    func putAwayPeople(me: String?, now: Date = Date(), calendar: Calendar = .current) {
        defaults.set(WeekRhythm.dayString(now, calendar: calendar), forKey: Self.key("people", me))
        mix.people = []
    }

    private static func key(_ name: String, _ me: String?) -> String { "feed.mix.\(name).\(me?.lowercased() ?? "")" }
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

/// One Lore pick, where a trending night would be.
struct FeedPickRow: View {
    let place: WeekPlace
    let onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let line = FeedMixCopy.pickLine(place)
        Button(action: onOpen) {
            WeekType.row(typeSize, spacing: 14) {
                PlacePicture(name: place.name, area: place.area, coordinate: place.coordinate,
                             photoURL: WeekNightIndex.shared.placePhotos[place.key])
                    .frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(WeekCopy.pickLine).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
                    Text(place.name).font(WeekType.serif(21)).foregroundColor(Facelift.Colors.text)
                    if !line.isEmpty {
                        Text(line).scaledFont(size: 13).foregroundColor(Facelift.Colors.textSecondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Facelift.Colors.textSecondary)
                }
            }
            .padding(14)
            .weekCard(30)
            .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.985))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([WeekCopy.pickLine, place.name, place.area].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Opens the place")
        .padding(.horizontal, 12 - Theme.pageEdge)
        .padding(.vertical, 6)
    }
}

#if DEBUG
/// The three together, for PR screenshots (`feed-mix`, `feed-mix-dark`): a friend's popular night, the
/// people you might know and a trending night, closer together than the feed has them, then the Lore
/// pick that stands in for a trending night (`feed-mix@2`). Made up.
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
                FeedPickRow(place: WeekPlace(name: "Dante", area: "West Village"), onOpen: {})
            }
            .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceSM)
        }
        .background(Facelift.Colors.background.ignoresSafeArea())
    }
}
#endif
