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

    func fetchRankedFeed(offset: Int) async throws -> [RankedFeedNight] {
        rankedOffsets.append(offset)
        return try ranked.get()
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
        f.prompt = .success(WereYouOutPromptInfo(show: true, friendCount: 3, nightDate: "2026-12-11"))
        f.shareInTrends = .success(true)
        f.impact = .success(14)
        f.writeError = nil
        return f
    }
}

/// The engagement screens for PR screenshots, opened with `-LoreShotScreen <name>` (add `-dark` for
/// dark mode). Made-up people and places, fake services, no session and no network.
///
/// - `engage-feed-core`: what ships with every addition off: the feed in relevance order with
///   People you might know (reasons, See all) above the nights, as today.
/// - `engage-feed`: the feed with the friends-went-out card, a trend card after the first night,
///   People you might know after the second, and a second place card further down.
/// - `engage-were-you-out`: "Were you out?" at the top of the feed.
/// - `engage-stayed-in`, `engage-stayed-in-done`: the Stayed-in sheet and its confirmation.
/// - `engage-suggested`, `engage-suggested-all`: the People-you-might-know row and full list.
/// - `engage-trends`, `engage-trends-off`: Settings → Anonymous trends, and its off sheet.
/// - `engage-last-night`: what the friends-went-out card opens.
enum EngagementShots {
    static let screens = ["engage-feed-core", "engage-feed", "engage-were-you-out", "engage-stayed-in", "engage-stayed-in-done",
                          "engage-suggested", "engage-suggested-all", "engage-trends", "engage-trends-off",
                          "engage-last-night"]

    static let hints: [EngagementHint] = [
        EngagementHint(kind: .friendsOut, title: "", subtitle: "", count: 3, nightDate: "2026-12-11"),
        EngagementHint(kind: .trend, title: "Trending in the West Village", subtitle: "6 people loved it last weekend",
                       placeName: "Little Wine Bar", neighborhood: "West Village", count: 6),
        EngagementHint(kind: .newNeighborhood, title: "New neighborhood for you", subtitle: "",
                       placeName: nil, neighborhood: "Fort Greene", count: 4),
    ]

    static let people: [SuggestedFollow] = [
        SuggestedFollow(userId: "0de00000-0000-4000-8000-0000000000c1", username: "kemi", displayName: "Kemi",
                        tier: "out_together", reason: "You were out together 3×", mutualCount: 4, score: 360),
        SuggestedFollow(userId: "0de00000-0000-4000-8000-0000000000c2", username: "nora", displayName: "Nora",
                        tier: "out_with_friends", reason: "Out with Sam and Ben 2×", mutualCount: 2, score: 240),
        SuggestedFollow(userId: "0de00000-0000-4000-8000-0000000000c3", username: "hana", displayName: "Hana",
                        tier: "mutual", reason: nil, mutualCount: 14, score: 114),
        SuggestedFollow(userId: "0de00000-0000-4000-8000-0000000000c4", username: "diego", displayName: "Diego",
                        tier: "mutual", reason: nil, mutualCount: 6, score: 106),
    ]

    /// Diego and Maya are contacts; Maya has no mutual friends, so she goes last.
    static let contacts: [SBProfile] = [
        SBProfile(id: "0de00000-0000-4000-8000-0000000000c5", username: "maya", phone: nil, displayName: "Maya",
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
        let rows: [(String, String, String, Double, [FeedStop], String)] = [
            ("sam", "Karaoke for Kemi", "Kemi", 9.2, [stop("Noodle Bar", .dinner, 20 * 60), stop("Song Room", .activity, 22 * 60, star: true)], "2026-12-11"),
            ("priya", "Late one after work", "", 6.2, [stop("Corner Bar", .drinks, 21 * 60 + 40), stop("Taco Window", .dinner, 23 * 60)], "2026-12-11"),
            ("jess", "Wine on the corner", "Lena", 7.4, [stop("Little Wine Bar", .drinks, 19 * 60, star: true)], "2026-12-11"),
            ("theo", "Jazz downstairs", "Ben", 7.8, [stop("Basement Jazz", .activity, 21 * 60, star: true), stop("Late Pizza", .dinner, 23 * 60 + 30)], "2026-12-09"),
            ("maya", "Dumplings, then dancing", "Leo", 8.9, [stop("Dumpling House", .dinner, 19 * 60), stop("Disco Basement", .activity, 23 * 60, star: true)], "2026-12-08"),
        ]
        return rows.enumerated().map { i, r in
            let id = "0de00000-0000-4000-8000-00000000010\(i)"
            return FeedPost(id: id, who: r.0, initials: String(r.0.prefix(1)).uppercased(),
                            when: "\(9 + i * 7)h", dateLabel: formatDateLabel(r.5), title: r.1, person: r.2,
                            score: r.3, stops: r.4, rankContext: r.3 >= 9 ? "a standout night" : "a great night",
                            comments: i % 3, ownerId: "0de00000-0000-4000-8000-0000000000a\(i)",
                            nightDate: r.5, nightId: id, likes: 2 + i)
        }
    }()

    /// Logged nights and nights in for the Stayed-in confirmation: five weeks out, then a night in.
    static let loggedDates = ["2026-11-03", "2026-11-10", "2026-11-18", "2026-11-24", "2026-12-05"]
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
            StayedInSheet(nightDate: "2026-12-11", loggedNightDates: EngagementShots.loggedDates, onClose: {},
                          initialKinds: [.movieTV, .takeout])
        case "engage-stayed-in-done":
            StayedInConfirmationView(nightDate: "2026-12-11", kinds: [.movieTV, .takeout],
                                     loggedNightDates: EngagementShots.loggedDates, onDone: {},
                                     nightsInDates: ["2026-12-11"])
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
        case "engage-trends":
            NavigationStack { AnonymousTrendsView(previewImpact: 14) }
        case "engage-trends-off":
            NavigationStack { AnonymousTrendsView(startWithOffSheet: true, previewImpact: 14) }
        case "engage-last-night":
            LastNightSheet(nightDate: "2026-12-11",
                           posts: EngagementShots.posts.filter { $0.nightDate == "2026-12-11" },
                           showScores: true, onClose: {})
        default:
            EmptyView()
        }
    }

    /// The feed with every addition off (`FeatureFlags.shipped`): suggestions above the nights.
    private var coreFeed: some View {
        let suggestions = EngagementShots.suggestions
        return ScrollView {
            VStack(spacing: Theme.spaceMD) {
                SuggestedRow(suggested: suggestions.people, following: $following,
                             reasons: suggestions.reasons, onSeeAll: {})
                ForEach(EngagementShots.posts) { p in
                    FeedPostCard(post: .constant(p), showScore: true)
                }
            }
            .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, 90)
        }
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
            VStack(spacing: Theme.spaceMD) {
                if wereYouOut {
                    WereYouOutCard(friendCount: 3, now: EngagementShotScreen.saturdayMorning,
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
        .background(Theme.background.ignoresSafeArea())
        .friendProfileHost()
    }

    static let saturdayMorning: Date = {
        var c = DateComponents(year: 2026, month: 12, day: 12, hour: 9, minute: 41)
        c.timeZone = .current
        return Calendar(identifier: .gregorian).date(from: c) ?? Date()
    }()
}
#endif
