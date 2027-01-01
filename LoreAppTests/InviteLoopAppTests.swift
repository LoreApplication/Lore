import XCTest
import UIKit
@testable import LoreApp
import LoreCore

/// The invite loop in the app (WhoSuggestions.swift, NightAsks.swift, NightView's ask card):
/// the share link, the overlap suggestion, the owner's ask rows and the asker's side. Offline:
/// fakes only, never live Supabase. Example people: Sam, Ava, Jake and Jules.
@MainActor
final class InviteLoopAppTests: XCTestCase {
    let night = "6b1f0000-0000-4000-8000-000000000001"
    let noah = "0de00000-0000-4000-8000-0000000000a1"
    let sam = "0de00000-0000-4000-8000-0000000000a2"
    let jules = "0de00000-0000-4000-8000-0000000000c3"
    let token = "0123456789abcdef0123456789abcdef"

    // MARK: The share link carries the night

    final class Counter { var calls = 0 }

    private func maker(token: String?, link: Bool = true, counter: Counter? = nil) -> NightShareLinkMaker {
        NightShareLinkMaker(
            token: { _, _ in counter?.calls += 1; return token },
            nightLink: { id in link ? URL(string: "https://loreapplication.github.io/Lore/invite.html?night=\(id)#title=WV") : nil },
            inviteCode: { "NOAH9" })
    }

    func testTheLinkCarriesTheNightCodeAndShareToken() async throws {
        let made = await maker(token: token).make(nightId: night, via: .story)
        let url = try XCTUnwrap(made)
        XCTAssertEqual(NightLink.nightId(from: url), night)
        XCTAssertEqual(NightShareLink.shareToken(from: url), token)
        XCTAssertEqual(InviteLink.parse(url)?.code, "NOAH9")
        XCTAssertTrue(url.absoluteString.hasSuffix("#title=WV"))
    }

    func testBeforeTheMigrationTheLinkStillCarriesTheNight() async throws {
        let made = await maker(token: nil).make(nightId: night, via: .messages)
        let url = try XCTUnwrap(made)
        XCTAssertEqual(NightLink.nightId(from: url), night)
        XCTAssertNil(NightShareLink.shareToken(from: url), "no token: nobody can ask from it")
    }

    func testAPrivateNightOrOneNotOnTheServerHasNoLink() async {
        let none = await maker(token: token, link: false).make(nightId: night, via: .story)
        XCTAssertNil(none)
        let bad = await maker(token: token).make(nightId: "local-123", via: .story)
        XCTAssertNil(bad)
    }

    func testTheSharerMakesEachLinkOnce() async {
        let counter = Counter()
        let sharer = NightSharer(nightId: night, maker: maker(token: token, counter: counter), storyOffered: false)
        let first = await sharer.link(.story)
        let again = await sharer.link(.story)
        XCTAssertEqual(first, again)
        XCTAssertEqual(counter.calls, 1, "one share token per kind of share")
        _ = await sharer.link(.messages)
        XCTAssertEqual(counter.calls, 2, "Messages gets its own")
        XCTAssertFalse(sharer.storyOffered, "no Meta app ID: no story button")
    }

    func testMoreWithNothingToShareSaysSo() async {
        let sharer = NightSharer(nightId: night, maker: maker(token: nil, link: false), storyOffered: false)
        await sharer.more(card: nil)
        XCTAssertEqual(sharer.note, NightSharer.noLink)
        XCTAssertNil(sharer.shareItems)
        await sharer.more(card: UIImage())
        XCTAssertNotNil(sharer.shareItems, "the card alone still shares")
    }

    func testTheStoryButtonIsHiddenWithoutAMetaAppId() {
        XCTAssertNil(StoryShare.appId(StoryShareSender.configuredAppId), "LoreMetaAppID stays empty until it's registered")
        XCTAssertFalse(StoryShareSender.isOffered)
    }

    func testStoryColoursComeFromThePhoto() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { ctx in
            UIColor(red: 0.8, green: 0.4, blue: 0.2, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        let colors = try XCTUnwrap(StoryShareSender.colors(from: image))
        XCTAssertEqual(colors.top, colors.bottom)
        XCTAssertTrue(colors.top.hasPrefix("#"))
        XCTAssertNil(StoryShareSender.colors(from: nil))
    }

    // MARK: "Jake was at Smalls too"

    func testTheOverlapSuggestionComesFromTheLinkedNight() async {
        let me = noah, jake = "0de00000-0000-4000-8000-0000000000e2"
        let service = FakeOverlapService(nights: [OverlapNight(
            nightId: night, title: "WV Holiday Bar Crawl", date: "2026-12-19", ownerId: me,
            people: [OverlapPerson(id: me, name: "Noah"), OverlapPerson(id: jake, name: "Jake")],
            stops: [OverlapStop(id: "s3", name: "Smalls", timeMinutes: 80, peopleIds: [me, jake])])])
        let model = WhoOverlapModel(service: service)
        var waits = 0
        await model.load(nightId: night, meId: me, taggedIds: [], blockedIds: [],
                         isLinkPending: { waits += 1; return waits < 3 }, waitStep: 1_000_000, flag: true)
        XCTAssertEqual(model.suggestions.map(\.title), ["Jake was at Smalls too"])
        XCTAssertGreaterThanOrEqual(waits, 3, "it waited for the save to link the night")

        let off = WhoOverlapModel(service: service)
        await off.load(nightId: night, meId: me, taggedIds: [], blockedIds: [], isLinkPending: { false }, flag: false)
        XCTAssertTrue(off.suggestions.isEmpty, "the overlap flag off: nothing")
    }

    // MARK: The owner's ask rows

    private func ask(_ id: String, hoursAgo: Double, now: Date) -> NightAsk {
        NightAsk(id: id, nightId: night, nightTitle: "WV Holiday Bar Crawl", askerId: jules + id.suffix(1),
                 askerUsername: "jules", askerDisplayName: "Jules Mercer", via: .story,
                 createdAt: now.addingTimeInterval(-hoursAgo * 3600))
    }

    func testAddTagsAndSaysSoIgnoreIsSilent() async {
        let now = Date()
        let service = FakeNightAskService(asks: [ask("a", hoursAgo: 1, now: now), ask("b", hoursAgo: 2, now: now),
                                                 ask("c", hoursAgo: 24 * 8, now: now)])
        let model = NightAsksModel(service: service, now: { now })
        await model.load(blockedIds: [])
        XCTAssertEqual(model.asks.map(\.id), ["a", "b"], "an ask older than 7 days doesn't show")

        await model.answer(model.asks[0], add: true)
        XCTAssertEqual(model.note, "Jules is on WV Holiday Bar Crawl.")
        XCTAssertEqual(model.asks.map(\.id), ["b"])

        await model.answer(model.asks[0], add: false)
        XCTAssertNil(model.note, "Ignore says nothing")
        XCTAssertTrue(model.asks.isEmpty)
        XCTAssertEqual(service.answers.map { $0.add }, [true, false])
    }

    /// Hands over its list after `whileOut` has run, as a slow reply does.
    private final class SlowAsks: NightAskService {
        var asks: [NightAsk]
        var whileOut: () async -> Void = {}
        init(_ asks: [NightAsk]) { self.asks = asks }
        func myAsks() async throws -> [NightAsk] {
            let asked = asks
            await whileOut()
            return asked
        }
        func answer(id: String, add: Bool) async throws -> NightAskRules.AnswerResult { add ? .added : .ignored }
        func ask(shareToken: String) async throws -> NightAskRules.AskResult { .asked }
    }

    func testAnAnsweredAskDoesntComeBackWithAnOlderList() async throws {
        let now = Date()
        let service = SlowAsks([ask("a", hoursAgo: 1, now: now), ask("b", hoursAgo: 2, now: now)])
        let model = NightAsksModel(service: service, now: { now })
        await model.load(blockedIds: [])
        let first = try XCTUnwrap(model.asks.first)
        service.whileOut = { await model.answer(first, add: false) }
        await model.load(blockedIds: [])
        XCTAssertEqual(model.asks.map(\.id), ["b"])
    }

    func testAFailedAnswerKeepsTheRow() async {
        let now = Date()
        let service = FakeNightAskService(asks: [ask("a", hoursAgo: 1, now: now)])
        let model = NightAsksModel(service: service, now: { now })
        await model.load(blockedIds: [])
        service.fails = true
        await model.answer(model.asks[0], add: true)
        XCTAssertEqual(model.asks.count, 1)
        XCTAssertNotNil(model.failure)
    }

    // MARK: The asker's side

    private func linkedNight(tagged: [String]) throws -> LinkedNight {
        let json = """
        [{"id":"\(night)","user_id":"\(noah)","title":"WV Holiday Bar Crawl","person":"","date":"2026-12-19",
          "score":null,"created_at":"2026-12-20T03:00:00Z","stops":[]}]
        """
        let row = try XCTUnwrap(try JSONDecoder().decode([SBNight].self, from: Data(json.utf8)).first)
        return LinkedNight(night: row, taggedIds: tagged, profiles: [:])
    }

    func testSomeoneFromTheShareLinkAsksOnceAndIsNeverToldOfAnIgnore() async throws {
        let service = FakeNightAskService()
        let model = NightViewModel(nightId: night, state: .loaded(try linkedNight(tagged: [sam])), shareToken: token,
                                   fetch: { _ in nil }, askService: service)
        XCTAssertEqual(model.askState(viewerId: jules), .canAsk)
        XCTAssertEqual(model.askState(viewerId: sam), .onNight, "tagged: their spot is theirs")
        XCTAssertEqual(model.askState(viewerId: noah), .owner)
        await model.askToBeAdded()
        XCTAssertEqual(model.askState(viewerId: jules), .asked)
        await model.askToBeAdded()
        XCTAssertEqual(service.askedTokens, [token], "only once")
    }

    func testWithoutTheShareLinkThereIsNothingToAsk() throws {
        let model = NightViewModel(nightId: night, state: .loaded(try linkedNight(tagged: [])), fetch: { _ in nil },
                                   askService: FakeNightAskService())
        XCTAssertEqual(model.askState(viewerId: jules), .nothing)
    }

    func testAnExpiredLinkSaysSoQuietly() async throws {
        let service = FakeNightAskService()
        service.askResult = .expired
        let model = NightViewModel(nightId: night, state: .loaded(try linkedNight(tagged: [])), shareToken: token,
                                   fetch: { _ in nil }, askService: service)
        await model.askToBeAdded()
        XCTAssertEqual(model.askState(viewerId: jules), .canAsk)
        XCTAssertEqual(model.askFailure, NightAskRules.askFailure(.expired))
    }

    func testANightLinkKeepsItsShareToken() throws {
        let auth = AuthModel()
        auth.holdLink(try XCTUnwrap(URL(string: "https://loreapplication.github.io/Lore/invite.html?night=\(night)&code=NOAH9&s=\(token.uppercased())")))
        XCTAssertEqual(auth.pendingNightId, night)
        XCTAssertEqual(auth.shareToken(forNight: night), token)
        XCTAssertNil(auth.shareToken(forNight: "6b1f0000-0000-4000-8000-000000000002"))
    }
}
