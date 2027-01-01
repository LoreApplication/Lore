import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Wherever a night is tapped, it opens as the night its viewer may see: the feed, a link, a push
/// and Activity. Offline: nights are made here.
@MainActor
final class NightOpeningAppTests: XCTestCase {
    private let me = "0de00000-0000-4000-8000-0000000000c1"
    private let sam = "0de00000-0000-4000-8000-0000000000a1"
    private let nightId = "0de00000-0000-4000-8000-000000000001"
    private var session: TestSession!

    override func setUp() async throws {
        session = .signedIn(me)
        StubNetwork.start { _ in (404, "") }
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    private func library() -> AppDatabase {
        AppDatabase(evenings: [nightId: Evening(id: nightId, title: "Dante", person: "", date: "2026-12-11", stopIds: [])])
    }

    private func night(owner: String, tagged: [String] = []) throws -> LinkedNight {
        let json = """
        {"id":"\(nightId)","user_id":"\(owner)","title":"Dante","person":"","date":"2026-12-11",
         "score":null,"created_at":"2026-12-12T03:00:00Z","visibility":"public","stops":[]}
        """
        return LinkedNight(night: try JSONDecoder().decode(SBNight.self, from: Data(json.utf8)),
                           taggedIds: tagged, profiles: [:])
    }

    private func publicNight() throws -> LinkedNight {
        let json = #"{"id":"\#(nightId)","user_id":"\#(sam)","title":"Dante","date":"2026-12-11","stops":[],"people":[]}"#
        return LinkedNight(publicNight: try JSONDecoder().decode(SBPublicNight.self, from: Data(json.utf8)), blockedIds: [])
    }

    // MARK: Links, pushes and Activity

    func testYourOwnNightOpensItsOwnPage() throws {
        XCTAssertEqual(OpenedNightPage.page(ownId: nightId, state: .loading, viewerId: me), .own(nightId))
        XCTAssertEqual(OpenedNightPage.page(ownId: nil, state: .loaded(try night(owner: me)), viewerId: me), .plain,
                       "until it's found among your nights")
    }

    func testAFollowerOrSomeoneTaggedGetsTheFullPage() throws {
        XCTAssertEqual(OpenedNightPage.page(ownId: nil, state: .loaded(try night(owner: sam)), viewerId: me), .full)
        XCTAssertEqual(OpenedNightPage.page(ownId: nil, state: .loaded(try night(owner: sam, tagged: [me])), viewerId: me), .full)
    }

    /// A stranger, and a night that's gone, private or not answered for, never leave the plain page.
    func testAnyoneElseKeepsThePublicVersion() throws {
        let states: [NightViewModel.State] = [.loaded(try publicNight()), .loading, .notAvailable, .deleted, .failed]
        for state in states {
            XCTAssertEqual(OpenedNightPage.page(ownId: nil, state: state, viewerId: me), .plain)
        }
    }

    func testOnlySomeoneTaggedCanLeave() throws {
        XCTAssertTrue(try night(owner: sam, tagged: [me]).canLeave(viewerId: me))
        XCTAssertFalse(try night(owner: sam).canLeave(viewerId: me))
        XCTAssertFalse(try night(owner: me, tagged: [sam]).canLeave(viewerId: me))
        XCTAssertFalse(try publicNight().canLeave(viewerId: me))
    }

    // MARK: Activity

    private func row(_ kind: ActivityEvent.Kind) throws -> ActivityRow {
        try XCTUnwrap(ActivityInbox.rows([
            ActivityEvent(id: "e", kind: kind, createdAt: Date(), actorId: sam, actorUsername: "sam",
                          nightId: nightId, nightTitle: "Dante", detail: nil),
        ]).first)
    }

    /// Regression: "Sam added you to Dante" opened Sam's profile.
    func testBeingAddedToANightOpensThatNight() throws {
        XCTAssertEqual(ActivityView.nightOpens(nightId, row: try row(.tag), me: me, db: AppDatabase()), .night)
        XCTAssertEqual(ActivityView.nightOpens(nightId, row: try row(.photos), me: me, db: library()), .ownPage(nightId))
        XCTAssertEqual(ActivityView.nightOpens(nightId, row: try row(.photos), me: me, db: AppDatabase()), .comments)
    }

    /// "Sam gave their take on Dante" is about your night: it opens your own page of it.
    func testATakeOnYourNightOpensYourNight() throws {
        let take = try row(.take)
        XCTAssertEqual(take.target, .night(id: nightId, isYours: true))
        XCTAssertEqual(ActivityView.nightOpens(nightId, row: take, me: me, db: library()), .ownPage(nightId))
    }

    // MARK: The feed

    private func post(owner: String) -> FeedPost {
        FeedPost(id: nightId, who: "x", initials: "X", when: "", title: "Dante", person: "", score: 0, stops: [],
                 rankContext: "", comments: 0, ownerId: owner, nightDate: "2026-12-11", nightId: nightId)
    }

    /// Regression: your own night opened from the feed had no Edit, Add photos, Re-rank or Delete.
    func testYourOwnFeedNightOpensItsOwnPage() {
        let model = AppModel()
        model.db = library()
        XCTAssertEqual(OpenedFeedNight.ownId(post(owner: me), model: model), nightId)
        XCTAssertNil(OpenedFeedNight.ownId(post(owner: sam), model: model))
        XCTAssertNil(OpenedFeedNight.ownId(post(owner: me), model: AppModel()), "not loaded yet: the feed's page")
    }

    // MARK: Search

    func testAPlaceFromSearchKnowsWhenItsSomeonesHome() {
        let home = Venue(id: "v1", name: "Sam's place", category: .other, eveningId: nightId, subtype: PrivatePlace.subtype)
        let db = AppDatabase(items: ["v1": home])
        XCTAssertTrue(ActivitySearch.ref(SearchPlace(id: "v1", name: "Sam's place", category: "Other"), in: db).isPrivate)
        XCTAssertTrue(ActivitySearch.ref(SearchPlace(id: "recent:x", name: "x", category: "Other"), in: db).isPrivate,
                      "no stop and no spot: never looked up")
        let bar = ActivitySearch.ref(SearchPlace(id: "recent:Dante", name: "Dante", category: "Drinks",
                                                 coordinate: ExploreCoordinate(latitude: 40.7289, longitude: -74.0017)), in: db)
        XCTAssertFalse(bar.isPrivate)
        XCTAssertEqual(bar.latitude, 40.7289)
    }

    // MARK: Follow requests

    /// Regression: requests that didn't load showed nothing at all.
    func testRequestsThatFailToLoadOfferTryAgain() throws {
        var asked = 0
        let section = ActivityRequestsSection(fetch: { asked += 1; throw URLError(.notConnectedToInternet) }, onSeeAll: {})
        try ScreenElements.onScreen(VStack { section }) { view in
            Until.spin { ScreenElements.elements(in: view).contains { $0.accessibilityLabel == "Try again" } }
            let labels = ScreenElements.elements(in: view).compactMap(\.accessibilityLabel)
            XCTAssertTrue(labels.contains(ActivityRequestsSection.loadFailedMessage), "\(labels)")
            let retry = try XCTUnwrap(ScreenElements.elements(in: view).first { $0.accessibilityLabel == "Try again" })
            let before = asked
            _ = retry.accessibilityActivate()
            Until.spin { asked > before }
            // And only once.
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertEqual(asked, before + 1)
        }
    }

    func testRequestsThatLoadSayNothingElse() throws {
        try ScreenElements.read(VStack { ActivityRequestsSection(fetch: { [] }, onSeeAll: {}) }) { elements in
            XCTAssertFalse(elements.contains { $0.accessibilityLabel == "Try again" })
        }
    }
}
