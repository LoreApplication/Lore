import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The engagement features' app side: the feed falls back when the relevance feed is missing,
/// suggestions fall back to contacts, decoding of the contract's rows, the phone's stores (nights
/// in, hint dismissals, the trends setting) and the streak a night in keeps. Offline: a fake
/// service and a throwaway UserDefaults suite.
@MainActor
final class EngagementAppTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "EngagementAppTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    nonisolated private func night(_ id: String, by user: String) -> SBNight {
        SBNight(id: id, userId: user, title: "Night \(id)", person: "", date: "2026-12-11",
                score: 8, createdAt: "2026-12-12T01:00:00Z", stops: [])
    }

    nonisolated private func nights(_ n: Int, prefix: String = "n", authors: [String] = ["a", "b", "c", "d"]) -> [SBNight] {
        (0..<n).map { night("\(prefix)\($0)", by: authors[$0 % authors.count]) }
    }

    // MARK: Feed: ranked, then the fallbacks

    func testMissingRelevanceFeedFallsBackToNewestFirst() async throws {
        let fake = FakeEngagementService()   // every function missing
        var asked: [Int] = []
        let page = try await EngagementFeedLoader.page(
            source: .ranked, offset: 0, followedIds: ["a"], service: fake,
            newest: { _, offset in asked.append(offset); return self.nights(SupabaseAPI.feedPageSize) },
            isBlocked: { _ in false })
        XCTAssertEqual(fake.rankedOffsets, [0])
        XCTAssertEqual(asked, [0])
        XCTAssertEqual(page.nights.count, SupabaseAPI.feedPageSize)
        XCTAssertEqual(page.nextSource, .newest)
        XCTAssertEqual(page.nextOffset, SupabaseAPI.feedPageSize)
        XCTAssertTrue(page.hasMore)
    }

    func testServerMissingFunctionCodeAlsoFallsBack() async throws {
        let fake = FakeEngagementService()
        fake.ranked = .failure(SupabaseAPI.Err.http(status: 404, code: "PGRST202", message: "no function"))
        let page = try await EngagementFeedLoader.page(
            source: .ranked, offset: 0, followedIds: ["a"], service: fake,
            newest: { _, _ in self.nights(3) }, isBlocked: { _ in false })
        XCTAssertEqual(page.nights.count, 3)
        XCTAssertFalse(page.hasMore)
    }

    func testOtherErrorsAreNotHiddenByTheFallback() async {
        let fake = FakeEngagementService()
        fake.ranked = .failure(URLError(.notConnectedToInternet))
        var newestCalled = false
        do {
            _ = try await EngagementFeedLoader.page(
                source: .ranked, offset: 0, followedIds: ["a"], service: fake,
                newest: { _, _ in newestCalled = true; return [] }, isBlocked: { _ in false })
            XCTFail("expected the error")
        } catch {
            XCTAssertFalse(newestCalled)
        }
    }

    /// Bug bash (Dec 16): only a missing function fell back, so a ranked_feed timeout, a 500 or
    /// one row that didn't decode left "Couldn't load your feed" on every pull, though the
    /// newest-first query would have worked.
    func testServerErrorsAndBadRowsFallBackToNewestFirst() async throws {
        struct Row: Decodable { let id: Int }
        let badRow = try XCTUnwrap({ () -> Error? in
            do { _ = try JSONDecoder().decode(Row.self, from: Data(#"{"id":"x"}"#.utf8)); return nil }
            catch { return error }
        }())
        let failures: [Error] = [
            SupabaseAPI.Err.http(status: 500, code: nil, message: "server error"),
            SupabaseAPI.Err.http(status: 503, code: nil, message: "unavailable"),
            SupabaseAPI.Err.http(status: 500, code: "57014", message: "canceling statement due to statement timeout"),
            badRow,
        ]
        for failure in failures {
            let fake = FakeEngagementService()
            fake.ranked = .failure(failure)
            let page = try await EngagementFeedLoader.page(
                source: .ranked, offset: 0, followedIds: ["a"], service: fake,
                newest: { _, _ in self.nights(3) }, isBlocked: { _ in false })
            XCTAssertEqual(page.nights.count, 3, "\(failure)")
            XCTAssertEqual(page.nextSource, .newest, "\(failure)")

            var cursor = EngagementFeedLoader.Cursor()
            let shown = try await EngagementFeedLoader.next(
                &cursor, followedIds: ["a"], service: fake,
                newest: { _, _ in self.nights(3) }, isBlocked: { _ in false })
            XCTAssertEqual(shown.count, 3, "\(failure)")
            XCTAssertEqual(cursor.source, .newest, "\(failure)")
        }
    }

    /// Auth and client errors still reach the feed's error line: the newest-first query would
    /// be refused the same way.
    func testAuthAndClientErrorsStillShowTheError() async {
        for failure in [SupabaseAPI.Err.http(status: 401, code: nil, message: "JWT expired"),
                        SupabaseAPI.Err.http(status: 400, code: "22P02", message: "bad input")] {
            let fake = FakeEngagementService()
            fake.ranked = .failure(failure)
            var newestCalled = false
            do {
                _ = try await EngagementFeedLoader.page(
                    source: .ranked, offset: 0, followedIds: ["a"], service: fake,
                    newest: { _, _ in newestCalled = true; return [] }, isBlocked: { _ in false })
                XCTFail("expected the error for \(failure)")
            } catch {
                XCTAssertFalse(newestCalled, "\(failure)")
            }
        }
    }

    func testFullRankedPageKeepsPagingRanked() async throws {
        let fake = FakeEngagementService()
        fake.ranked = .success(nights(SupabaseAPI.feedPageSize).map { RankedFeedNight(night: $0, score: 0.5) })
        let page = try await EngagementFeedLoader.page(
            source: .ranked, offset: 20, followedIds: ["a"], service: fake,
            newest: { _, _ in XCTFail("not newest"); return [] }, isBlocked: { _ in false })
        XCTAssertEqual(page.nextSource, .ranked)
        XCTAssertEqual(page.nextOffset, 40)
        XCTAssertTrue(page.hasMore)
    }

    func testShortRankedPageCarriesOnNewestFirst() async throws {
        let fake = FakeEngagementService()
        fake.ranked = .success(nights(5).map { RankedFeedNight(night: $0, score: 0.5) })
        let page = try await EngagementFeedLoader.page(
            source: .ranked, offset: 0, followedIds: ["a"], service: fake,
            newest: { _, _ in XCTFail("not yet"); return [] }, isBlocked: { _ in false })
        XCTAssertEqual(page.nights.count, 5)
        XCTAssertEqual(page.nextSource, .newest)
        XCTAssertEqual(page.nextOffset, 0)
        XCTAssertTrue(page.hasMore)
        // Following nobody: nothing older to page through.
        let alone = try await EngagementFeedLoader.page(
            source: .ranked, offset: 0, followedIds: [], service: fake,
            newest: { _, _ in [] }, isBlocked: { _ in false })
        XCTAssertFalse(alone.hasMore)
    }

    func testEveryPageKeepsToTwoInARow() async throws {
        // Ben's pick (Dec 13): never more than 2 in a row by one person, on every page.
        let fake = FakeEngagementService()
        let rows = [night("1", by: "a"), night("2", by: "a"), night("3", by: "a"), night("4", by: "b")]
        fake.ranked = .success(rows.map { RankedFeedNight(night: $0, score: 1) })
        let first = try await EngagementFeedLoader.page(
            source: .ranked, offset: 0, followedIds: ["a"], service: fake,
            newest: { _, _ in [] }, isBlocked: { _ in false })
        XCTAssertEqual(first.nights.map(\.id), ["1", "2", "4", "3"])
        // Later pages too (the old rule only touched the first page's top 10).
        let later = try await EngagementFeedLoader.page(
            source: .ranked, offset: 20, followedIds: ["a"], service: fake,
            newest: { _, _ in [] }, isBlocked: { _ in false })
        XCTAssertEqual(later.nights.map(\.id), ["1", "2", "4", "3"])
    }

    func testARunCantCarryOverAPageSeam() async throws {
        // The feed already ends with two of a's nights: the next page's "a" waits for "b".
        let fake = FakeEngagementService()
        fake.ranked = .success([night("5", by: "a"), night("6", by: "b")].map { RankedFeedNight(night: $0, score: 1) })
        let page = try await EngagementFeedLoader.page(
            source: .ranked, offset: 20, followedIds: ["a"], service: fake,
            newest: { _, _ in [] }, previousAuthors: ["a", "a"], isBlocked: { _ in false })
        XCTAssertEqual(page.nights.map(\.id), ["6", "5"])
    }

    func testNewestFirstPagesKeepToTwoInARowToo() async throws {
        // Once the relevance feed runs out, newest first carries on with the same rule.
        let fake = FakeEngagementService()
        let rows = [night("7", by: "a"), night("8", by: "a"), night("9", by: "a"), night("10", by: "c")]
        let page = try await EngagementFeedLoader.page(
            source: .newest, offset: 0, followedIds: ["a", "c"], service: fake,
            newest: { _, _ in rows }, isBlocked: { _ in false })
        XCTAssertEqual(page.nights.map(\.id), ["7", "8", "10", "9"])
        XCTAssertEqual(page.nextOffset, 4)
        // A page that already keeps to it is left alone.
        let fine = [night("11", by: "a"), night("12", by: "c"), night("13", by: "a")]
        let same = try await EngagementFeedLoader.page(
            source: .newest, offset: 0, followedIds: ["a", "c"], service: fake,
            newest: { _, _ in fine }, previousAuthors: ["a"], isBlocked: { _ in false })
        XCTAssertEqual(same.nights.map(\.id), ["11", "12", "13"])
    }

    // MARK: Feed: the relevance feed on main's pager (merge of main's #231 feed pager)

    func testMissingRelevanceFeedHandsOverToMainsPager() async throws {
        let fake = FakeEngagementService()   // every function missing
        var cursor = EngagementFeedLoader.Cursor()
        // One person's past nights fill the first page: main's pager reads on for someone else's.
        let size = SupabaseAPI.feedPageSize
        let rows = nights(size, prefix: "a", authors: ["a"]) + nights(size, prefix: "b", authors: ["b"])
        var asked: [Int] = []
        let first = try await EngagementFeedLoader.next(
            &cursor, followedIds: ["a", "b"], service: fake,
            newest: { _, offset in asked.append(offset); return Array(rows.dropFirst(offset).prefix(size)) },
            isBlocked: { _ in false })
        XCTAssertEqual(fake.rankedOffsets, [0])
        XCTAssertEqual(cursor.source, .newest)
        XCTAssertEqual(asked, [0, size], "read on past the page of one person's nights")
        XCTAssertEqual(first.prefix(3).map(\.userId), ["a", "a", "b"], "never more than 2 in a row")
        // The next load goes straight to the pager: the relevance feed isn't asked again.
        _ = try await EngagementFeedLoader.next(
            &cursor, followedIds: ["a", "b"], service: fake,
            newest: { _, offset in Array(rows.dropFirst(offset).prefix(size)) }, isBlocked: { _ in false })
        XCTAssertEqual(fake.rankedOffsets, [0])
    }

    func testShortRankedPageThenNewestFromTheTop() async throws {
        let fake = FakeEngagementService()
        fake.ranked = .success(nights(5).map { RankedFeedNight(night: $0, score: 0.5) })
        var cursor = EngagementFeedLoader.Cursor()
        let ranked = try await EngagementFeedLoader.next(
            &cursor, followedIds: ["a"], service: fake,
            newest: { _, _ in XCTFail("not yet"); return [] }, isBlocked: { _ in false })
        XCTAssertEqual(ranked.count, 5)
        XCTAssertEqual(cursor.source, .newest)
        XCTAssertTrue(cursor.hasMore)
        var asked: [Int] = []
        let older = try await EngagementFeedLoader.next(
            &cursor, followedIds: ["a"], service: fake,
            newest: { _, offset in asked.append(offset); return self.nights(3, prefix: "o") },
            isBlocked: { _ in false })
        XCTAssertEqual(asked, [0])
        XCTAssertEqual(older.count, 3)
        XCTAssertFalse(cursor.hasMore)
        // Following nobody: nothing older once the relevance feed ends.
        var alone = EngagementFeedLoader.Cursor()
        _ = try await EngagementFeedLoader.next(&alone, followedIds: [], service: fake,
                                                newest: { _, _ in [] }, isBlocked: { _ in false })
        XCTAssertFalse(alone.hasMore)
    }

    func testFullRankedPagesKeepPagingRanked() async throws {
        let fake = FakeEngagementService()
        fake.ranked = .success(nights(SupabaseAPI.feedPageSize).map { RankedFeedNight(night: $0, score: 0.5) })
        var cursor = EngagementFeedLoader.Cursor()
        for _ in 0..<2 {
            _ = try await EngagementFeedLoader.next(
                &cursor, followedIds: ["a"], service: fake,
                newest: { _, _ in XCTFail("not newest"); return [] }, isBlocked: { _ in false })
        }
        XCTAssertEqual(fake.rankedOffsets, [0, SupabaseAPI.feedPageSize])
        XCTAssertEqual(cursor.source, .ranked)
        XCTAssertTrue(cursor.hasMore)
    }

    func testBlockedAuthorsLeaveTheRankedPage() async throws {
        let fake = FakeEngagementService()
        fake.ranked = .success([night("1", by: "a"), night("2", by: "blocked")].map { RankedFeedNight(night: $0, score: 1) })
        let page = try await EngagementFeedLoader.page(
            source: .ranked, offset: 0, followedIds: ["a"], service: fake,
            newest: { _, _ in [] }, isBlocked: { $0 == "blocked" })
        XCTAssertEqual(page.nights.map(\.id), ["1"])
    }

    /// The flagged-off features have no server functions yet: the live service still says
    /// "missing" for them. (The relevance feed and suggested follows now call #201's wrappers;
    /// see `EngagementLiveServiceTests`, which answers them from a stub, never the network.)
    func testLiveServiceFallsBackForFeaturesWithNoServerFunction() async {
        let live = LiveEngagementService()
        do { _ = try await live.fetchMyHints(); XCTFail() } catch { XCTAssertTrue(isMissingEngagementFunction(error)) }
        do { _ = try await live.fetchWereYouOutPrompt(); XCTFail() } catch { XCTAssertTrue(isMissingEngagementFunction(error)) }
        do { _ = try await live.fetchShareInTrends(); XCTFail() } catch { XCTAssertTrue(isMissingEngagementFunction(error)) }
        do { _ = try await live.fetchTrendImpact(); XCTFail() } catch { XCTAssertTrue(isMissingEngagementFunction(error)) }
        XCTAssertFalse(isMissingEngagementFunction(URLError(.timedOut)))
    }

    // MARK: Feed: an empty ranked page never leaves an empty feed

    func testEmptyRankedFirstPageCarriesOnToNewestInTheSameLoad() async throws {
        // Friends with no nights in ranked_feed's 30 days: the first load still shows their
        // older nights (before, it returned nothing and the feed showed its empty state with
        // nothing on screen to load the next page).
        let fake = FakeEngagementService()
        fake.ranked = .success([])
        var cursor = EngagementFeedLoader.Cursor()
        var asked: [Int] = []
        let shown = try await EngagementFeedLoader.next(
            &cursor, followedIds: ["a", "b"], service: fake,
            newest: { _, offset in asked.append(offset); return self.nights(4, prefix: "old") },
            isBlocked: { _ in false })
        XCTAssertEqual(fake.rankedOffsets, [0])
        XCTAssertEqual(asked, [0])
        XCTAssertEqual(shown.map(\.id), ["old0", "old1", "old2", "old3"])
        XCTAssertEqual(cursor.source, .newest)
    }

    func testARankedPageOfOnlyBlockedNightsReadsOn() async throws {
        let fake = FakeEngagementService()
        let size = SupabaseAPI.feedPageSize
        fake.ranked = .success(nights(size, authors: ["blocked"]).map { RankedFeedNight(night: $0, score: 1) })
        var cursor = EngagementFeedLoader.Cursor()
        let shown = try await EngagementFeedLoader.next(
            &cursor, followedIds: ["a"], service: fake,
            newest: { _, _ in [self.night("x", by: "a")] }, isBlocked: { $0 == "blocked" })
        // A server that never sends a short page: bounded, and the feed can still page on.
        XCTAssertTrue(shown.isEmpty)
        XCTAssertEqual(fake.rankedOffsets.count, 16)
        XCTAssertTrue(cursor.hasMore)
        // Normally the next ranked page has someone to show, and it's returned in the same load.
        let fake2 = FakeEngagementService()
        fake2.ranked = .success(nights(size, authors: ["blocked"]).map { RankedFeedNight(night: $0, score: 1) })
        var cursor2 = EngagementFeedLoader.Cursor()
        // The first page's 20 nights are blocked; by the second page that person isn't.
        var calls = 0
        _ = try await EngagementFeedLoader.next(
            &cursor2, followedIds: ["a"], service: fake2,
            newest: { _, _ in XCTFail("still ranked"); return [] },
            isBlocked: { id in calls += 1; return id == "blocked" && calls <= size })
        XCTAssertEqual(fake2.rankedOffsets, [0, size], "read on past the all-blocked page")
    }

    // MARK: Feed: paging goes by what the server sent

    func testABlockedNightDoesNotEndTheRankedFeedEarly() async throws {
        // The server sent a full page; the live service dropped one blocked person's night.
        let fake = FakeEngagementService()
        let size = SupabaseAPI.feedPageSize
        fake.ranked = .success(nights(size - 1).map { RankedFeedNight(night: $0, score: 0.5) })
        fake.rankedServerCount = size
        var cursor = EngagementFeedLoader.Cursor()
        let shown = try await EngagementFeedLoader.next(
            &cursor, followedIds: ["a"], service: fake,
            newest: { _, _ in XCTFail("still ranked"); return [] }, isBlocked: { _ in false })
        XCTAssertEqual(shown.count, size - 1)
        XCTAssertEqual(cursor.source, .ranked, "a full server page isn't the last one")
        XCTAssertEqual(cursor.rankedOffset, size, "the next page starts after every row the server sent")
        _ = try await EngagementFeedLoader.next(
            &cursor, followedIds: ["a"], service: fake,
            newest: { _, _ in XCTFail("still ranked"); return [] }, isBlocked: { _ in false })
        XCTAssertEqual(fake.rankedOffsets, [0, size])

        let page = try await EngagementFeedLoader.page(
            source: .ranked, offset: size, followedIds: ["a"], service: fake,
            newest: { _, _ in XCTFail("still ranked"); return [] }, isBlocked: { _ in false })
        XCTAssertEqual(page.nextSource, .ranked)
        XCTAssertEqual(page.nextOffset, 2 * size)
    }

    // MARK: Suggestions

    private func profile(_ id: String) -> SBProfile {
        SBProfile(id: id, username: id, phone: nil, displayName: nil, bio: nil, avatarUrl: nil,
                  tasteTags: nil, inviteCode: nil)
    }

    func testSuggestionsFallBackToContactsOnly() async {
        let fake = FakeEngagementService()
        let result = await EngagementSuggestions.load(service: fake, contacts: [profile("c1"), profile("c2")],
                                                      blocked: [])
        XCTAssertEqual(result.people.map(\.id), ["c1", "c2"])
        XCTAssertEqual(result.reasons["c1"], "In your contacts")
    }

    func testSuggestionsMergeServerTiersWithContacts() async {
        let fake = FakeEngagementService()
        fake.suggestions = .success([
            // main's suggested_follows rows (#201): tier 3 mutual friends, tier 1 out together.
            SuggestedFollow(userId: "m", username: "m", tier: 3, reason: "", mutualCount: 3, score: 103),
            SuggestedFollow(userId: "t", username: "t", tier: 1, reason: "You were out together 2×",
                            score: 340),
        ])
        let result = await EngagementSuggestions.load(service: fake, contacts: [profile("c"), profile("m")],
                                                      blocked: ["x"])
        XCTAssertEqual(result.people.map(\.id), ["t", "m", "c"])
        XCTAssertEqual(result.reasons["m"], "3 mutual friends · In your contacts")
        XCTAssertEqual(result.reasons["c"], "In your contacts")
    }

    // MARK: Decoding the contract

    func testHintDecodesEitherSpellingAndLenientPayload() throws {
        let json = """
        [{"kind":"new_neighbourhood","title":"New neighborhood for you","subtitle":null,
          "place_name":null,"neighbourhood":"Fort Greene","count":4,"night_date":null,"payload":{"x":1}},
         {"kind":"trend","title":"Trending in the West Village","subtitle":"6 people loved it",
          "place_name":"Little Wine Bar","neighborhood":"West Village","count":6,
          "payload":{"place_id":"p1","lat":40.7,"lng":-74.0}},
         {"kind":"something_later","title":"?","subtitle":""}]
        """
        let hints = try JSONDecoder().decode([EngagementHint].self, from: Data(json.utf8))
        XCTAssertEqual(hints.count, 3)
        XCTAssertEqual(hints[0].kind, .newNeighborhood)
        XCTAssertEqual(hints[0].neighborhood, "Fort Greene")
        XCTAssertEqual(hints[0].subtitle, "")
        XCTAssertNil(hints[0].payload?.placeId)
        XCTAssertEqual(hints[1].payload, HintPayload(placeId: "p1", lat: 40.7, lng: -74.0))
        XCTAssertTrue(hints[1].cardText.namesVenue)
        // A kind this version doesn't know is never shown.
        XCTAssertNil(hints[2].kind)
        XCTAssertNil(hints[2].candidate)
    }

    func testWereYouOutAndSuggestionRowsDecode() throws {
        let prompt = try JSONDecoder().decode(WereYouOutPromptInfo.self,
            from: Data(#"{"show":true,"friend_count":2,"night_date":"2026-12-11"}"#.utf8))
        XCTAssertEqual(prompt, WereYouOutPromptInfo(show: true, friendCount: 2, nightDate: "2026-12-11"))
        let rows = try JSONDecoder().decode([SuggestedFollow].self, from: Data("""
        [{"user_id":"u1","username":"kemi","display_name":"Kemi","avatar_url":null,"tier":1,
          "reason":"You were out together 3×","mutual_count":4,"score":360.5}]
        """.utf8))
        XCTAssertEqual(rows.first?.profile.id, "u1")
        XCTAssertEqual(rows.first?.mergeInput.mutualCount, 4)
        XCTAssertEqual(rows.first?.mergeInput.tier, "out_together")
    }

    // MARK: Stores

    func testHintDismissalsLastTheDayForThatUser() {
        HintDismissalStore.dismiss("trend|a||", userId: "u1", today: "2026-12-12", defaults: defaults)
        XCTAssertEqual(HintDismissalStore.dismissedIds(userId: "u1", today: "2026-12-12", defaults: defaults),
                       ["trend|a||"])
        XCTAssertTrue(HintDismissalStore.dismissedIds(userId: "u2", today: "2026-12-12", defaults: defaults).isEmpty)
        XCTAssertTrue(HintDismissalStore.dismissedIds(userId: "u1", today: "2026-12-13", defaults: defaults).isEmpty)
        // The next day's dismissal drops the old day's keys.
        HintDismissalStore.dismiss("trend|b||", userId: "u1", today: "2026-12-13", defaults: defaults)
        XCTAssertEqual(defaults.stringArray(forKey: HintDismissalStore.key)?.count, 1)
        XCTAssertNil(HintDismissalStore.dismissedIds(userId: nil, defaults: defaults).first)
    }

    func testTrendsSettingIsOnUntilTurnedOffAndHidesTrendsFromYou() {
        XCTAssertTrue(TrendsPreference.isOn(userId: "u1", defaults: defaults))
        TrendsPreference.set(false, userId: "u1", defaults: defaults)
        XCTAssertFalse(TrendsPreference.isOn(userId: "u1", defaults: defaults))
        XCTAssertTrue(TrendsPreference.isOn(userId: "u2", defaults: defaults))

        // Reciprocity: with it off, trend and new-neighborhood cards don't show.
        let hints = EngagementShots.hints.compactMap(\.candidate)
        let off = pickFeedHints(hints, dismissed: [], trendsOn: TrendsPreference.isOn(userId: "u1", defaults: defaults),
                                wereYouOutShowing: false, lastNightLoaded: true)
        XCTAssertTrue(off.inline.isEmpty)
        XCTAssertNotNil(off.lead)
        let on = pickFeedHints(hints, dismissed: [], trendsOn: true, wereYouOutShowing: false, lastNightLoaded: true)
        XCTAssertEqual(on.inline.count, 2)
    }

    func testStayedInIsKeptPerUserAndKeepsTheRevealStreak() throws {
        NightsInStore.record(nightDate: "2026-12-04", kinds: [.movieTV, .takeout], userId: "u1", defaults: defaults)
        NightsInStore.record(nightDate: "2026-12-04T00:00", kinds: [], userId: "u1", defaults: defaults)
        XCTAssertEqual(NightsInStore.dates(userId: "u1", defaults: defaults), ["2026-12-04"])
        XCTAssertTrue(NightsInStore.contains("2026-12-04", userId: "u1", defaults: defaults))
        XCTAssertTrue(NightsInStore.dates(userId: "u2", defaults: defaults).isEmpty)
        XCTAssertTrue(NightsInStore.dates(userId: nil, defaults: defaults).isEmpty)

        // The streak shows on the reveal only (#241). Out the two weeks before; only a night in
        // during the week of the night being ranked (Nov 30 to Dec 6), as RankSession counts it.
        let out = ["2026-11-20", "2026-11-27"]
        XCTAssertEqual(recapWeekStreak(nightDates: out, nightsInDates: [], weekEnd: "2026-12-06"), 0)
        XCTAssertEqual(recapWeekStreak(nightDates: out,
                                       nightsInDates: NightsInStore.dates(userId: "u1", defaults: defaults),
                                       weekEnd: "2026-12-06"), 2)
    }

    func testStayedInSavesThroughTheServiceWithWhateverWasPicked() async throws {
        let fake = FakeEngagementService()
        fake.writeError = nil
        try await fake.saveNightIn(nightDate: "2026-12-11", kinds: [])
        try await fake.answerWereYouOut(nightDate: "2026-12-11", answer: .stayedIn)
        XCTAssertEqual(fake.nightsIn.first?.kinds, [])
        XCTAssertEqual(fake.answers.first?.answer, .stayedIn)
    }

    func testMorningPromptLogReadsTheDebriefsOwnKey() {
        let today = "2026-12-12"
        XCTAssertEqual(MorningPromptLog.shownToday(today: today, userId: "u1", defaults: defaults), .none)
        MorningPromptLog.markWereYouOutShown(today: today, userId: "u1", defaults: defaults)
        XCTAssertEqual(MorningPromptLog.shownToday(today: today, userId: "u1", defaults: defaults), .wereYouOut)
        XCTAssertEqual(MorningPromptLog.shownToday(today: "2026-12-13", userId: "u1", defaults: defaults), .none)
        // The debrief cover's key (RootView) wins: it's the same key RootView writes.
        defaults.set(today, forKey: "lastDebriefDate.u1")
        XCTAssertEqual(MorningPromptLog.debriefKey(userId: "u1"), "lastDebriefDate.u1")
        XCTAssertEqual(MorningPromptLog.shownToday(today: today, userId: "u1", defaults: defaults), .debrief)
    }

    // MARK: Feature flags

    /// Outside screenshots, the app runs with the shipped flags (feed additions off).
    func testAppRunsWithTheAdditionsOff() {
        XCTAssertNil(ScreenshotHarness.screen)
        XCTAssertNil(FeatureFlags.debugOverride)
        XCTAssertEqual(FeatureFlags.current, .shipped)
        FeatureFlags.debugOverride = .allOn
        XCTAssertEqual(FeatureFlags.current, .allOn)
        FeatureFlags.debugOverride = nil
    }

    // MARK: Screenshot screens stay offline

    func testScreenshotScreensUseTheFakeService() {
        let demo = FakeEngagementService.demo
        XCTAssertNil(demo.writeError)
        // 8: #198's engage-trends/engage-trends-off were dropped; settings-trends/-off shoot the switch.
        XCTAssertEqual(EngagementShots.screens.count, 8)
        XCTAssertTrue(EngagementShots.screens.allSatisfy { $0.hasPrefix("engage-") })
        let suggestions = EngagementShots.suggestions
        // Lena is a contact with no mutual friends: last.
        XCTAssertEqual(suggestions.people.last?.username, "lena")
        XCTAssertEqual(suggestions.reasons[EngagementShots.people[3].userId], "6 mutual friends · In your contacts")
    }

    // MARK: Were you out? at XL

    /// At XL "I was out → Log it" wrapped as "I was / out … Log / it". At accessibility sizes the
    /// button stacks the two phrases; standard sizes keep the one-line button.
    func testWereYouOutButtonStacksOnlyAtAccessibilitySizes() {
        for size: DynamicTypeSize in [.small, .large, .xxxLarge] {
            XCTAssertFalse(WereYouOutCard.stacksOutButton(at: size))
        }
        for size: DynamicTypeSize in [.accessibility1, .accessibility3, .accessibility5] {
            XCTAssertTrue(WereYouOutCard.stacksOutButton(at: size))
        }
    }
}
