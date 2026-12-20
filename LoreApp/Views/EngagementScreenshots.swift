#if DEBUG
import SwiftUI
import LoreCore

/// Debug builds only: a fake `EngagementService` for tests and PR screenshots. Every result is set
/// by the caller (a missing function by default); every write is recorded. No network.
final class FakeEngagementService: EngagementService {
    var ranked: Result<[RankedFeedNight], Error> = .failure(EngagementError.missingFunction)
    var suggestions: Result<[SuggestedFollow], Error> = .failure(EngagementError.missingFunction)
    var hints: Result<[EngagementHint], Error> = .failure(EngagementError.missingFunction)
    var prompt: Result<WereYouOutPromptInfo, Error> = .failure(EngagementError.missingFunction)
    var shareInTrends: Result<Bool, Error> = .failure(EngagementError.missingFunction)
    var impact: Result<Int, Error> = .failure(EngagementError.missingFunction)
    /// Thrown by every write; nil means writes succeed.
    var writeError: Error? = EngagementError.missingFunction

    private(set) var rankedOffsets: [Int] = []
    private(set) var answers: [(nightDate: String, answer: WereYouOutAnswer)] = []
    private(set) var nightsIn: [(nightDate: String, kinds: [NightInKind])] = []
    private(set) var shareSets: [Bool] = []

    init() {}

    /// How many rows the "server" sent for each ranked page; nil means `ranked`'s count (set it
    /// higher to stand for blocked people's nights the live service drops).
    var rankedServerCount: Int? = nil

    func fetchRankedFeed(offset: Int) async throws -> [RankedFeedNight] {
        rankedOffsets.append(offset)
        return try ranked.get()
    }
    func fetchRankedFeedBatch(offset: Int) async throws -> RankedFeedBatch {
        let nights = try await fetchRankedFeed(offset: offset)
        return RankedFeedBatch(nights: nights, serverCount: rankedServerCount ?? nights.count)
    }
    func fetchSuggestedFollows() async throws -> [SuggestedFollow] { try suggestions.get() }
    func fetchMyHints() async throws -> [EngagementHint] { try hints.get() }
    func fetchWereYouOutPrompt() async throws -> WereYouOutPromptInfo { try prompt.get() }
    func answerWereYouOut(nightDate: String, answer: WereYouOutAnswer) async throws {
        answers.append((nightDate, answer))
        if let writeError { throw writeError }
    }
    func saveNightIn(nightDate: String, kinds: [NightInKind]) async throws {
        nightsIn.append((nightDate, kinds))
        if let writeError { throw writeError }
    }
    func fetchShareInTrends() async throws -> Bool { try shareInTrends.get() }
    func setShareInTrends(_ on: Bool) async throws {
        shareSets.append(on)
        if let writeError { throw writeError }
    }
    func fetchTrendImpact() async throws -> Int { try impact.get() }

    /// The screenshots' service: everything answers, with made-up data.
    static var demo: FakeEngagementService {
        let f = FakeEngagementService()
        f.hints = .success(EngagementShots.hints)
        f.prompt = .success(WereYouOutPromptInfo(show: true, friendCount: 3, nightDate: EngagementShots.lastNight))
        f.shareInTrends = .success(true)
        f.impact = .success(14)
        f.writeError = nil
        return f
    }
}

/// The engagement screens for PR screenshots, opened with `-LoreShotScreen <name>` (add `-dark` for
/// dark mode). Made-up people and places, fake services, no session and no network.
///
/// - `engage-feed-core`: what ships with every feed addition off: the feed in relevance order with
///   People you might know (reasons, See all) above the nights, as today.
/// - `engage-feed`: the feed with the friends-went-out card, a trend card after the first night,
///   People you might know after the second, and a second place card further down.
/// - `engage-were-you-out`: "Were you out?" at the top of the feed.
/// - `engage-stayed-in`, `engage-stayed-in-done`: the Stayed-in sheet and its confirmation.
/// - `engage-suggested`, `engage-suggested-all`: the People-you-might-know row and full list.
/// - Anonymous trends is shot as `settings-trends`, `settings-trends-off` (#267's switch).
/// - `engage-last-night`: what the friends-went-out card opens.
enum EngagementShots {
    static let screens = ["engage-feed-core", "engage-feed", "engage-were-you-out", "engage-stayed-in", "engage-stayed-in-done",
                          "engage-suggested", "engage-suggested-all", "engage-last-night"]

    /// The shots are the morning of Sunday Dec 13 (`EngagementShotScreen.sundayMorning`).
    static let lastNight = "2026-12-12"

    static let hints: [EngagementHint] = [
        EngagementHint(kind: .friendsOut, title: "", subtitle: "", count: 3, nightDate: lastNight),
        EngagementHint(kind: .trend, title: "Trending in the West Village", subtitle: "",
                       placeName: "Little Wine Bar", neighborhood: "West Village", count: 12),
        EngagementHint(kind: .newNeighborhood, title: "New neighborhood for you", subtitle: "",
                       placeName: nil, neighborhood: "Fort Greene", count: 4),
    ]

    static let people: [SuggestedFollow] = [
        SuggestedFollow(userId: "0de00000-0000-4000-8000-0000000000c1", username: "kemi", displayName: "Kemi",
                        tier: 1, reason: "You were out together 3×", mutualCount: 4, score: 360),
        SuggestedFollow(userId: "0de00000-0000-4000-8000-0000000000c2", username: "nora", displayName: "Nora",
                        tier: 2, reason: "Out with Sam and Ben 2×", mutualCount: 2, score: 240),
        SuggestedFollow(userId: "0de00000-0000-4000-8000-0000000000c3", username: "hana", displayName: "Hana",
                        tier: 3, reason: "", mutualCount: 14, score: 114),
        SuggestedFollow(userId: "0de00000-0000-4000-8000-0000000000c4", username: "diego", displayName: "Diego",
                        tier: 3, reason: "", mutualCount: 6, score: 106),
    ]

    /// Diego and Lena are contacts; Lena has no mutual friends, so she goes last. Nobody here has a
    /// night in `posts`: those are people you already follow.
    static let contacts: [SBProfile] = [
        SBProfile(id: "0de00000-0000-4000-8000-0000000000c5", username: "lena", phone: nil, displayName: "Lena",
                  bio: nil, avatarUrl: nil, tasteTags: nil, inviteCode: nil),
        people[3].profile,
    ]

    static var suggestions: (people: [SBProfile], reasons: [String: String]) {
        let merged = mergeSuggestions(server: people.map(\.mergeInput), contactIds: contacts.map(\.id))
        let byId = Dictionary((people.map(\.profile) + contacts).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let list = merged.compactMap { byId[$0.userId] }
        return (list, Dictionary(uniqueKeysWithValues: merged.map { ($0.userId, $0.reason) }))
    }

    /// Made-up nights from last night and before: made-up names and places, no photos.
    static let posts: [FeedPost] = {
        func stop(_ name: String, _ c: LoreCore.Category, _ t: Int, star: Bool = false) -> FeedStop {
            FeedStop(name: name, category: c, subtype: nil, highlight: star, repeatCount: 1, timeMinutes: t)
        }
        let crawl = [stop("Dante", .drinks, 21 * 60 + 15, star: true), stop("Bar Pisellino", .drinks, 22 * 60 + 45),
                     stop("Employees Only", .drinks, 24 * 60 + 15)]
        let rows: [(String, String, String, Double, [FeedStop], String)] = [
            ("sam", "WV Holiday Bar Crawl", "Maya", 9.2, crawl, lastNight),
            ("nia", "Noodles before bed", "", 6.2, [stop("Corner Bar", .drinks, 21 * 60 + 40), stop("Noodle Window", .dinner, 23 * 60)], lastNight),
            ("jess", "Wine on the corner", "Lena", 7.4, [stop("Little Wine Bar", .drinks, 19 * 60, star: true)], lastNight),
            ("theo", "Jazz downstairs", "Ben", 7.8, [stop("Basement Jazz", .activity, 21 * 60, star: true), stop("Late Pizza", .dinner, 23 * 60 + 30)], "2026-12-10"),
            ("maya", "Dumplings, then dancing", "Leo", 8.9, [stop("Dumpling House", .dinner, 19 * 60), stop("Disco Basement", .activity, 23 * 60, star: true)], "2026-12-11"),
        ]
        // How long ago each was posted, as `timeAgo` says it: the morning after its night.
        let ages = ["8h", "9h", "11h", "2d", "Yesterday"]
        // The ids these people have on the other sample screens, so each keeps one face colour.
        let owners = ["sam": ProfileShots.samId, "nia": ProfileShots.niaId, "jess": ProfileShots.jessId,
                      "maya": ProfileShots.mayaId]
        return rows.enumerated().map { i, r in
            let id = "0de00000-0000-4000-8000-00000000010\(i)"
            return FeedPost(id: id, who: r.0, initials: String(r.0.prefix(1)).uppercased(),
                            when: ages[i], dateLabel: formatDateLabel(r.5), title: r.1, person: r.2,
                            score: r.3, stops: r.4, rankContext: r.3 >= 9 ? "a standout night" : "a great night",
                            comments: i % 3, ownerId: owners[r.0] ?? "0de00000-0000-4000-8000-0000000000a\(i)",
                            nightDate: r.5, nightId: id, likes: 2 + i)
        }
    }()
}

extension View {
    /// The feed sits under the app's header, so its nights never scroll behind the clock. Shots
    /// that draw the cards without the header cover the status bar instead.
    func shotStatusBarCover() -> some View {
        overlay(alignment: .top) {
            Color.clear
                .frame(height: 1)
                .background(Theme.background, ignoresSafeAreaEdges: .top)
                .allowsHitTesting(false)
        }
    }
}

/// One engagement screenshot screen.
struct EngagementShotScreen: View {
    let name: String
    @State private var following: Set<String> = []

    private var base: String { name.hasSuffix("-dark") ? String(name.dropLast(5)) : name }

    var body: some View {
        content
            .environment(\.engagementService, FakeEngagementService.demo)
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }

    @ViewBuilder private var content: some View {
        switch base {
        case "engage-feed-core": coreFeed
        case "engage-feed": feed(wereYouOut: false)
        case "engage-were-you-out": feed(wereYouOut: true)
        case "engage-stayed-in":
            StayedInSheet(nightDate: EngagementShots.lastNight, onClose: {}, initialKinds: [.movieTV, .takeout])
        case "engage-stayed-in-done":
            StayedInConfirmationView(nightDate: EngagementShots.lastNight, kinds: [.movieTV, .takeout], onDone: {})
                .background(Theme.background.ignoresSafeArea())
        case "engage-suggested":
            ScrollView {
                SuggestedRow(suggested: EngagementShots.suggestions.people, following: $following,
                             reasons: EngagementShots.suggestions.reasons, onSeeAll: {})
                    .padding(Theme.spaceLG)
            }
            .background(Theme.background.ignoresSafeArea())
        case "engage-suggested-all":
            SuggestedFollowsListView(suggested: EngagementShots.suggestions.people,
                                     reasons: EngagementShots.suggestions.reasons,
                                     following: $following, onClose: {})
        case "engage-last-night":
            LastNightSheet(nightDate: EngagementShots.lastNight,
                           posts: EngagementShots.posts.filter { $0.nightDate == EngagementShots.lastNight },
                           showScores: true, onClose: {})
        default:
            EmptyView()
        }
    }

    /// The feed with every feed addition off (`FeatureFlags.shipped`): the nights in relevance order.
    /// People you might know is in Find Friends and the first-run feed, not here (round 3, #214).
    private var coreFeed: some View {
        ScrollView {
            VStack(spacing: Theme.spaceXXL) {
                ForEach(EngagementShots.posts) { p in
                    FeedPostCard(post: .constant(p), showScore: true)
                }
            }
            .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, 90)
        }
        .shotStatusBarCover()
        .background(Theme.background.ignoresSafeArea())
        .friendProfileHost()
    }

    /// The feed as FeedView lays it out (`feedLayout`), with the cards it uses.
    private func feed(wereYouOut: Bool) -> some View {
        let posts = EngagementShots.posts
        let pick = pickFeedHints(EngagementShots.hints.compactMap(\.candidate), dismissed: [], trendsOn: true,
                                 wereYouOutShowing: wereYouOut, lastNightLoaded: true)
        let inline = pick.inline.compactMap { id in EngagementShots.hints.first { $0.id == id } }
        let layout = feedLayout(nightCount: posts.count, inlineHints: inline.count, hasLead: true)
        let suggestions = EngagementShots.suggestions
        return ScrollView {
            VStack(spacing: Theme.spaceXXL) {
                if wereYouOut {
                    WereYouOutCard(now: EngagementShotScreen.sundayMorning,
                                   onOut: {}, onStayedIn: {}, onNotThisTime: {})
                } else if pick.lead != nil {
                    FriendsOutHintCard(friendCount: 3, onOpen: {}, onDismiss: {})
                }
                ForEach(Array(posts.enumerated()), id: \.element.id) { i, p in
                    FeedPostCard(post: .constant(p), showScore: true)
                    if let h = layout.hintAfterNight[i], h < inline.count {
                        PlaceHintCard(hint: inline[h], onDismiss: {})
                    }
                    if layout.suggestionsAfterNight == i {
                        SuggestedRow(suggested: suggestions.people, following: $following,
                                     reasons: suggestions.reasons, onSeeAll: {})
                    }
                }
            }
            .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, 90)
        }
        .shotStatusBarCover()
        .background(Theme.background.ignoresSafeArea())
        .friendProfileHost()
    }

    /// The morning after `EngagementShots.lastNight`.
    static let sundayMorning: Date = {
        var c = DateComponents(year: 2026, month: 12, day: 13, hour: 9, minute: 41)
        c.timeZone = .current
        return Calendar(identifier: .gregorian).date(from: c) ?? Date()
    }()
}
#endif
