import SwiftUI
import UserNotifications
import LoreCore

// Engagement features: the relevance feed, hint cards, "Were you out?", Stayed in, smarter
// suggestions and anonymous trends. The server builds everything (ALGORITHMS.md, Dec 12); this file
// is the app's side of the contract with it, the small stores on the phone, and the routing to
// RootView. The rules themselves are in LoreCore (Engagement.swift, WeeklyRecap.swift).

// MARK: - Contract

/// One night of the relevance feed: the same night `fetchFeed` returns, plus its relevance score.
struct RankedFeedNight {
    var night: SBNight
    var score: Double?
}

/// A `suggested_follows` row is main's `LoreCore.SuggestedFollow` (#201): tier 1 out together /
/// tagged you, 2 out with your friends, 3 mutual friends, 4 contacts. This is how the feed's
/// cards and the merge with contacts read it.
extension LoreCore.SuggestedFollow {
    /// The card's person, the way the rest of the feed's people are shown.
    var profile: SBProfile {
        SBProfile(id: userId, username: username, phone: nil, displayName: displayName, bio: nil,
                  avatarUrl: avatarUrl, tasteTags: nil, inviteCode: nil)
    }

    /// The tier's name, as `SuggestionTier(server:mutualCount:)` reads it.
    var tierName: String? {
        switch tier {
        case 1: return "out_together"
        case 2: return "out_with_friends"
        case 3: return "mutual"
        case 4: return "contacts"
        default: return nil
        }
    }

    var mergeInput: SuggestionInput {
        SuggestionInput(userId: userId, tier: tierName, mutualCount: mutualCount, score: score,
                        reason: reason.isEmpty ? nil : reason)
    }
}

/// Coordinates for Want to try, when the server sends them with a place card.
struct HintPayload: Decodable, Equatable {
    var placeId: String? = nil
    var lat: Double? = nil
    var lng: Double? = nil

    enum CodingKeys: String, CodingKey {
        case placeId = "place_id"
        case lat, lng
    }

    init(placeId: String? = nil, lat: Double? = nil, lng: Double? = nil) {
        self.placeId = placeId
        self.lat = lat
        self.lng = lng
    }

    /// Lenient: a payload with other keys, or none of these, still decodes.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        placeId = try? c.decodeIfPresent(String.self, forKey: .placeId)
        lat = try? c.decodeIfPresent(Double.self, forKey: .lat)
        lng = try? c.decodeIfPresent(Double.self, forKey: .lng)
    }
}

/// One row of `get_my_hints`.
struct EngagementHint: Decodable, Equatable, Identifiable {
    /// The server's kind; `kind` is nil for one this version doesn't know (it isn't shown).
    let kindValue: String
    var title: String = ""
    var subtitle: String = ""
    var placeName: String? = nil
    var neighborhood: String? = nil
    var count: Int? = nil
    var nightDate: String? = nil
    var payload: HintPayload? = nil

    var kind: HintKind? { HintKind(serverValue: kindValue) }

    /// Stable for the same card on the same day (dismissals key on it).
    var id: String {
        hintId(kind: kind ?? .popular, placeName: placeName, neighborhood: neighborhood, nightDate: nightDate)
            + (kind == nil ? "|" + kindValue : "")
    }

    enum CodingKeys: String, CodingKey {
        case title, subtitle, count, payload
        case kindValue = "kind"
        case placeName = "place_name"
        case neighborhood
        case neighbourhood
        case nightDate = "night_date"
    }

    init(kind: HintKind, title: String = "", subtitle: String = "", placeName: String? = nil,
         neighborhood: String? = nil, count: Int? = nil, nightDate: String? = nil, payload: HintPayload? = nil) {
        self.kindValue = kind.rawValue
        self.title = title
        self.subtitle = subtitle
        self.placeName = placeName
        self.neighborhood = neighborhood
        self.count = count
        self.nightDate = nightDate
        self.payload = payload
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kindValue = try c.decode(String.self, forKey: .kindValue)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        subtitle = (try? c.decodeIfPresent(String.self, forKey: .subtitle)) ?? ""
        placeName = try? c.decodeIfPresent(String.self, forKey: .placeName)
        // The first contract spelled it "neighbourhood"; either is read.
        neighborhood = (try? c.decodeIfPresent(String.self, forKey: .neighborhood))
            ?? (try? c.decodeIfPresent(String.self, forKey: .neighbourhood))
        count = try? c.decodeIfPresent(Int.self, forKey: .count)
        nightDate = try? c.decodeIfPresent(String.self, forKey: .nightDate)
        payload = try? c.decodeIfPresent(HintPayload.self, forKey: .payload)
    }

    var candidate: HintCandidate? { kind.map { HintCandidate(id: id, kind: $0) } }

    /// A place card's words, with the venue and count rules applied.
    var cardText: TrendCardText {
        trendCardText(kind: kind ?? .popular, title: title, subtitle: subtitle, placeName: placeName,
                      neighborhood: neighborhood, count: count)
    }
}

/// `get_were_you_out_prompt`.
struct WereYouOutPromptInfo: Decodable, Equatable {
    var show: Bool
    var friendCount: Int
    var nightDate: String?

    enum CodingKeys: String, CodingKey {
        case show
        case friendCount = "friend_count"
        case nightDate = "night_date"
    }
}

enum EngagementError: Error, Equatable {
    /// The server function isn't there yet (its migration isn't applied, or the app's wrapper
    /// isn't built). The feature falls back to how the app worked before.
    case missingFunction
}

/// True when a call failed only because the server (or this build) doesn't have the function.
func isMissingEngagementFunction(_ error: Error) -> Bool {
    if let e = error as? EngagementError, e == .missingFunction { return true }
    return (error as? SupabaseAPI.Err)?.isMissingFunction == true
}

/// True when the relevance feed failed in a way the newest-first feed may not: the function is
/// missing, the server erred (a 5xx, or a statement timeout, 57014), or a row it sent didn't
/// decode. The feed then carries on newest first instead of showing "Couldn't load your feed"
/// on every pull. Offline, cancelled and auth errors still reach the feed's own error line,
/// since the newest-first query would fail the same way.
func relevanceFeedShouldFallBack(_ error: Error) -> Bool {
    if isMissingEngagementFunction(error) { return true }
    if error is DecodingError { return true }
    if case .http(let status, let code, _)? = error as? SupabaseAPI.Err {
        return status >= 500 || code == "57014"
    }
    return false
}

/// The engagement calls, so tests and DEBUG screenshots can use fakes. The live one calls
/// `SupabaseAPI.shared`. Every method throws `EngagementError.missingFunction` (or the server's
/// PGRST202) when the function isn't there; callers then fall back.
protocol EngagementService {
    /// The same nights as `fetchFeed`, ordered by relevance, a page at a time.
    func fetchRankedFeed(offset: Int) async throws -> [RankedFeedNight]
    /// A ranked page and how many rows the server sent for it. The live service drops blocked
    /// people's nights before returning, so the page can be shorter than what the server sent;
    /// paging (the next offset, "is this the last page?") has to go by the server's count.
    func fetchRankedFeedBatch(offset: Int) async throws -> RankedFeedBatch
    func fetchSuggestedFollows() async throws -> [SuggestedFollow]
    func fetchMyHints() async throws -> [EngagementHint]
    func fetchWereYouOutPrompt() async throws -> WereYouOutPromptInfo
    func answerWereYouOut(nightDate: String, answer: WereYouOutAnswer) async throws
    func saveNightIn(nightDate: String, kinds: [NightInKind]) async throws
    /// `profiles.share_in_trends`.
    func fetchShareInTrends() async throws -> Bool
    func setShareInTrends(_ on: Bool) async throws
    func fetchTrendImpact() async throws -> Int
}

/// A ranked page: the nights to show, and how many rows the server sent (blocked people's nights
/// included) for paging.
struct RankedFeedBatch {
    var nights: [RankedFeedNight]
    var serverCount: Int
}

extension EngagementService {
    /// Services that don't filter anything: the server's count is the page's count.
    func fetchRankedFeedBatch(offset: Int) async throws -> RankedFeedBatch {
        let nights = try await fetchRankedFeed(offset: offset)
        return RankedFeedBatch(nights: nights, serverCount: nights.count)
    }
}

extension RankedFeedBatch {
    /// The engagement view of `SupabaseAPI.fetchRankedFeed`'s page. A page that isn't ranked
    /// (`ranked_feed` isn't on the server) is `missingFunction`, so the feed hands over to
    /// main's newest-first pager for good instead of mixing the two orders.
    init(_ page: RankedFeedPage) throws {
        guard page.isRanked else { throw EngagementError.missingFunction }
        nights = page.nights.map { RankedFeedNight(night: $0, score: page.scores[$0.id.lowercased()]) }
        serverCount = page.serverCount ?? page.nights.count
    }
}

/// The app's service. The relevance feed and suggested follows call main's wrappers for
/// `ranked_feed` and `suggested_follows` (#201, supabase/migrations/20261213235415_engagement_core.sql).
/// The rest (hints, "Were you out?", Stayed in, anonymous trends) have no server functions yet
/// and are behind `FeatureFlags` that are off; they go to `EngagementBackendStub`, which throws
/// `missingFunction`, so those screens show their fallback.
struct LiveEngagementService: EngagementService {
    func fetchRankedFeed(offset: Int) async throws -> [RankedFeedNight] {
        try await fetchRankedFeedBatch(offset: offset).nights
    }
    func fetchRankedFeedBatch(offset: Int) async throws -> RankedFeedBatch {
        try RankedFeedBatch(await SupabaseAPI.shared.fetchRankedFeed(offset: offset))
    }
    /// Empty (not an error) until `suggested_follows` is on the server: the row is then
    /// contacts only, as before.
    func fetchSuggestedFollows() async throws -> [SuggestedFollow] {
        try await SupabaseAPI.shared.fetchSuggestedFollows()
    }
    func fetchMyHints() async throws -> [EngagementHint] { try await EngagementBackendStub.call() }
    func fetchWereYouOutPrompt() async throws -> WereYouOutPromptInfo { try await EngagementBackendStub.call() }
    func answerWereYouOut(nightDate: String, answer: WereYouOutAnswer) async throws {
        let _: Void = try await EngagementBackendStub.call()
    }
    func saveNightIn(nightDate: String, kinds: [NightInKind]) async throws {
        let _: Void = try await EngagementBackendStub.call()
    }
    func fetchShareInTrends() async throws -> Bool { try await EngagementBackendStub.call() }
    func setShareInTrends(_ on: Bool) async throws {
        let _: Void = try await EngagementBackendStub.call()
    }
    func fetchTrendImpact() async throws -> Int { try await EngagementBackendStub.call() }
}

/// Stands in for the backend wrappers until they merge. Internal, and only used above.
enum EngagementBackendStub {
    static func call<T>() async throws -> T { throw EngagementError.missingFunction }
}

private struct EngagementServiceKey: EnvironmentKey {
    static let defaultValue: any EngagementService = LiveEngagementService()
}

extension EnvironmentValues {
    /// The engagement calls. Live by default; tests and DEBUG screenshots put a fake here.
    var engagementService: any EngagementService {
        get { self[EngagementServiceKey.self] }
        set { self[EngagementServiceKey.self] = newValue }
    }
}

// MARK: - Feature flags

extension FeatureFlags {
    /// The flags the app runs with: `shipped` (the feed additions off, the Anonymous trends
    /// switch on). DEBUG builds can override
    /// them; the `engage-…` screenshot screens turn everything on.
    static var current: FeatureFlags {
        #if DEBUG
        if let debugOverride { return debugOverride }
        if ScreenshotHarness.screen?.hasPrefix("engage-") == true { return .allOn }
        #endif
        return .shipped
    }

    #if DEBUG
    /// Tests and screenshots only.
    static var debugOverride: FeatureFlags? = nil
    #endif
}

// MARK: - Feed loading

/// Which feed the loaded pages come from.
enum FeedSource: Equatable {
    /// The relevance feed, at this offset.
    case ranked
    /// Newest first (`fetchFeed`): the relevance feed is missing, or it has run out and older
    /// nights follow.
    case newest
}

/// A page of the feed, and where the next one comes from.
struct FeedPage {
    var nights: [SBNight]
    /// The source of the next page.
    var nextSource: FeedSource
    /// The next page's offset in that source.
    var nextOffset: Int
    var hasMore: Bool
}

enum EngagementFeedLoader {
    /// One page. The relevance feed first; when the function is missing it falls back to
    /// `fetchFeed` (newest first) for good. When the relevance feed runs out (a short page), older
    /// nights carry on newest first from offset 0; the feed's de-duplication drops the ones already
    /// shown. Every page, ranked or newest first, keeps to "never more than 2 in a row by one
    /// person" (Ben, Dec 13): `previousAuthors` are the owners of the nights already on screen, so
    /// a run can't carry over a page seam either. The server already spreads ranked pages, so those
    /// normally come back unchanged.
    static func page(source: FeedSource, offset: Int, followedIds: [String],
                     service: any EngagementService,
                     newest: ([String], Int) async throws -> [SBNight],
                     previousAuthors: [String] = [],
                     isBlocked: (String?) -> Bool = { SupabaseAPI.shared.isBlocked($0) }) async throws -> FeedPage {
        let size = SupabaseAPI.feedPageSize
        if source == .ranked {
            do {
                let batch = try await service.fetchRankedFeedBatch(offset: offset)
                let nights = spread(batch.nights.map(\.night).filter { !isBlocked($0.userId) }, after: previousAuthors)
                if batch.serverCount >= size {
                    return FeedPage(nights: nights, nextSource: .ranked, nextOffset: offset + batch.serverCount,
                                    hasMore: true)
                }
                return FeedPage(nights: nights, nextSource: .newest, nextOffset: 0, hasMore: !followedIds.isEmpty)
            } catch let error where relevanceFeedShouldFallBack(error) {
                // Falls through to newest first, from where this page started.
            }
        }
        let nights = try await newest(followedIds, offset)
        return FeedPage(nights: spread(nights, after: previousAuthors), nextSource: .newest,
                        nextOffset: offset + nights.count, hasMore: nights.count == size)
    }

    /// The page in "never more than 2 in a row" order (LoreCore `feedAuthorSpread`).
    static func spread(_ nights: [SBNight], after previousAuthors: [String]) -> [SBNight] {
        guard let order = feedAuthorSpread(nights.map(\.userId), after: previousAuthors) else { return nights }
        return order.map { nights[$0] }
    }

    /// Main's newest-first pager (#231): spreads runs across pages and reads on when one person's
    /// past nights fill a page.
    static func newestPager() -> FeedPager<SBNight> {
        FeedPager(pageSize: SupabaseAPI.feedPageSize, id: { $0.id.lowercased() },
                  author: { $0.userId.lowercased() })
    }

    /// Where the feed has got to: the relevance feed and its offset while it lasts, then main's
    /// newest-first pager.
    struct Cursor {
        var source: FeedSource = .ranked
        var rankedOffset = 0
        var pager = EngagementFeedLoader.newestPager()
        /// There are nights still to load.
        var hasMore = true
    }

    /// The next nights to show: this PR's relevance feed layered on main's feed pager. Ranked
    /// pages come from the server already spread (and are kept to two in a row across the seam
    /// with `previousAuthors`); a short page ends it. When the function is missing, or once it
    /// has ended, main's pager carries on newest first from the top, and the feed drops nights
    /// it already shows.
    static func next(_ cursor: inout Cursor, followedIds: [String], service: any EngagementService,
                     newest: ([String], Int) async throws -> [SBNight],
                     previousAuthors: [String] = [],
                     isBlocked: (String?) -> Bool = { SupabaseAPI.shared.isBlocked($0) }) async throws -> [SBNight] {
        // A ranked page with nothing to show (no nights in the server's 30 days, or only blocked
        // people's) would leave an empty feed with nothing on screen to ask for the next page, so
        // the loader carries straight on: the next ranked page, or main's pager once ranked ends.
        // `ranked_feed` stops at 300 nights (15 pages); the bound only guards against a server that
        // never sends a short page.
        var rankedPages = 0
        while cursor.source == .ranked {
            rankedPages += 1
            if rankedPages > 16 { return [] }
            do {
                // Paging goes by what the server sent, so a page with a blocked person's night
                // in it doesn't look like the last one or shift the next offset.
                let batch = try await service.fetchRankedFeedBatch(offset: cursor.rankedOffset)
                cursor.rankedOffset += batch.serverCount
                if batch.serverCount < SupabaseAPI.feedPageSize {
                    cursor.source = .newest
                    cursor.hasMore = !followedIds.isEmpty
                }
                let shown = spread(batch.nights.map(\.night).filter { !isBlocked($0.userId) }, after: previousAuthors)
                if !shown.isEmpty || !cursor.hasMore { return shown }
            } catch let error where relevanceFeedShouldFallBack(error) {
                cursor.source = .newest
            }
        }
        var pager = cursor.pager
        let nights = try await pager.load { try await newest(followedIds, $0) }
        cursor.pager = pager
        cursor.hasMore = pager.hasMore
        return nights
    }
}

// MARK: - Suggested follows

enum EngagementSuggestions {
    /// The feed's suggestions: the server's tiers merged with contact matches. Without the server
    /// function, contacts only, as before.
    static func load(service: any EngagementService, contacts: [SBProfile],
                     blocked: Set<String>) async -> (people: [SBProfile], reasons: [String: String]) {
        // Missing function or a failed call: contacts only, as before, each "In your contacts".
        let server = (try? await service.fetchSuggestedFollows()) ?? []
        let merged = mergeSuggestions(server: server.map(\.mergeInput), contactIds: contacts.map(\.id),
                                      blocked: blocked)
        var byId: [String: SBProfile] = [:]
        for p in server.map(\.profile) + contacts where byId[p.id.lowercased()] == nil {
            byId[p.id.lowercased()] = p
        }
        var people: [SBProfile] = []
        var reasons: [String: String] = [:]
        for m in merged {
            guard let p = byId[m.userId.lowercased()] else { continue }
            people.append(p)
            reasons[p.id] = m.reason
        }
        return (people, reasons)
    }
}

// MARK: - Stores on the phone

/// Nights marked "Stayed in", per signed-in user: date → kinds. Kept so the week streak counts
/// them straight away and offline. Private: nothing here is ever posted or shown to anyone else.
enum NightsInStore {
    static func key(userId: String?) -> String? {
        guard let userId, !userId.isEmpty else { return nil }
        return "lore.nightsIn.\(userId.lowercased())"
    }

    static func record(nightDate: String, kinds: [NightInKind], userId: String? = SupabaseAPI.shared.userId,
                       defaults: UserDefaults = .standard) {
        guard let key = key(userId: userId) else { return }
        var all = defaults.dictionary(forKey: key) as? [String: [String]] ?? [:]
        all[String(nightDate.prefix(10))] = kinds.map(\.rawValue)
        // A year of nights in is plenty for any streak.
        if all.count > 400 {
            for old in all.keys.sorted().prefix(all.count - 400) { all.removeValue(forKey: old) }
        }
        defaults.set(all, forKey: key)
    }

    static func dates(userId: String? = SupabaseAPI.shared.userId, defaults: UserDefaults = .standard) -> [String] {
        guard let key = key(userId: userId) else { return [] }
        return ((defaults.dictionary(forKey: key) as? [String: [String]]) ?? [:]).keys.sorted()
    }

    static func contains(_ nightDate: String, userId: String? = SupabaseAPI.shared.userId,
                         defaults: UserDefaults = .standard) -> Bool {
        dates(userId: userId, defaults: defaults).contains(String(nightDate.prefix(10)))
    }
}

/// "×" on hint cards, for today (`HintDismissals` in LoreCore, kept in UserDefaults).
enum HintDismissalStore {
    static let key = "lore.hintDismissals"

    static func dismissedIds(userId: String? = SupabaseAPI.shared.userId, today: String = todayLabel(),
                             defaults: UserDefaults = .standard) -> Set<String> {
        guard let userId else { return [] }
        return load(defaults).dismissedIds(userId: userId, day: today)
    }

    static func dismiss(_ hintId: String, userId: String? = SupabaseAPI.shared.userId,
                        today: String = todayLabel(), defaults: UserDefaults = .standard) {
        guard let userId else { return }
        var d = load(defaults).pruned(today: today)
        d.dismiss(userId: userId, day: today, hintId: hintId)
        defaults.set(Array(d.keys), forKey: key)
    }

    private static func load(_ defaults: UserDefaults) -> HintDismissals {
        HintDismissals(keys: Set(defaults.stringArray(forKey: key) ?? []))
    }
}

/// The last known "Include my nights in anonymous trends", per user, so the feed can apply it
/// before the server answers. On unless turned off.
enum TrendsPreference {
    static func key(userId: String?) -> String? {
        guard let userId, !userId.isEmpty else { return nil }
        return "lore.shareInTrends.\(userId.lowercased())"
    }

    static func isOn(userId: String? = SupabaseAPI.shared.userId, defaults: UserDefaults = .standard) -> Bool {
        guard let key = key(userId: userId), defaults.object(forKey: key) != nil else { return true }
        return defaults.bool(forKey: key)
    }

    static func set(_ on: Bool, userId: String? = SupabaseAPI.shared.userId, defaults: UserDefaults = .standard) {
        guard let key = key(userId: userId) else { return }
        defaults.set(on, forKey: key)
    }
}

/// Which morning prompt showed today, per user, for the one-a-day rule (`morningPrompt`).
enum MorningPromptLog {
    /// The morning debrief cover's own "shown today" key (RootView writes it when the cover
    /// closes). An answered "Were you out?" writes it too, so the cover doesn't follow the card.
    static func debriefKey(userId: String?) -> String? {
        guard let userId, !userId.isEmpty else { return nil }
        return "lastDebriefDate.\(userId)"
    }

    static func wereYouOutKey(userId: String?) -> String? {
        guard let userId, !userId.isEmpty else { return nil }
        return "lore.wereYouOut.shownDay.\(userId)"
    }

    static func shownToday(today: String, userId: String? = SupabaseAPI.shared.userId,
                           defaults: UserDefaults = .standard) -> MorningPrompt {
        if let k = debriefKey(userId: userId), defaults.string(forKey: k) == today { return .debrief }
        if let k = wereYouOutKey(userId: userId), defaults.string(forKey: k) == today { return .wereYouOut }
        return .none
    }

    static func markWereYouOutShown(today: String, userId: String? = SupabaseAPI.shared.userId,
                                    defaults: UserDefaults = .standard) {
        guard let k = wereYouOutKey(userId: userId) else { return }
        defaults.set(today, forKey: k)
    }

    /// "Were you out?" was answered: that night is asked (the debrief's record, which also drops
    /// its "Out last night?" reminder) and today's prompt is used up.
    static func answered(nightDate: String, today: String, userId: String? = SupabaseAPI.shared.userId,
                         defaults: UserDefaults = .standard) {
        LastNightReminderScheduler.debriefAsked(nightDate: nightDate, defaults: defaults)
        if let k = debriefKey(userId: userId) { defaults.set(today, forKey: k) }
    }
}

extension LastNightReminderScheduler {
    /// True when the "Out last night?" reminder for `nightDate` already went off (it's in
    /// Notification Center): it was today's ask.
    static func reminderDelivered(forNight nightDate: String) async -> Bool {
        let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
        return delivered.contains { $0.request.identifier == Self.identifier
            && Self.covers($0.request.content.userInfo, nightDates: [nightDate]) }
    }

    /// "Were you out?" is asking about `nightDate` in the feed: its pending reminder is dropped,
    /// so there is never a second ask that day.
    static func dropPendingReminder(forNight nightDate: String) {
        let id = Self.identifier
        LocalPushLog.clearIfNotFired(id: id, nightDates: [nightDate])
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            if requests.contains(where: { $0.identifier == id && Self.covers($0.content.userInfo, nightDates: [nightDate]) }) {
                center.removePendingNotificationRequests(withIdentifiers: [id])
            }
        }
    }
}

// MARK: - Routing to RootView

/// Feed cards and the add flow ask RootView to open things only it can present over the tabs:
/// the add flow dated to a night, and the Stayed-in sheet.
final class EngagementRouter: ObservableObject {
    static let shared = EngagementRouter()
    /// Open the add flow dated to this night ("I was out → Log it", "Log a night").
    @Published var logNight: String? = nil
    /// Open the Stayed-in sheet for this night.
    @Published var stayedIn: String? = nil
}

/// The sheet item for Stayed in.
struct StayedInRequest: Identifiable, Equatable {
    let nightDate: String
    var id: String { nightDate }
}

extension View {
    /// RootView's side of `EngagementRouter`: opens the add flow dated to a night, and the
    /// Stayed-in sheet.
    func engagementRoutes(showAddFlow: Binding<Bool>, auth: AuthModel) -> some View {
        modifier(EngagementRoutes(showAddFlow: showAddFlow, auth: auth))
    }
}

private struct EngagementRoutes: ViewModifier {
    @Binding var showAddFlow: Bool
    @ObservedObject var auth: AuthModel
    @ObservedObject private var router = EngagementRouter.shared
    @State private var stayedIn: StayedInRequest? = nil

    func body(content: Content) -> some View {
        content
            .onChange(of: router.logNight) { _, night in
                guard let night else { return }
                router.logNight = nil
                auth.prefillNightDate = night
                showAddFlow = true
            }
            .onChange(of: router.stayedIn) { _, night in
                guard let night else { return }
                router.stayedIn = nil
                // From the add flow: wait for it to close, then open over the tabs.
                Task { @MainActor in
                    if showAddFlow {
                        showAddFlow = false
                        try? await Task.sleep(nanoseconds: 600_000_000)
                    }
                    stayedIn = StayedInRequest(nightDate: night)
                }
            }
            .sheet(item: $stayedIn) { request in
                StayedInSheet(nightDate: request.nightDate, onClose: { stayedIn = nil })
            }
    }
}
