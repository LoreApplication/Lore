import XCTest
import LoreCore
@testable import LoreApp

/// "A friend's invite is the night" in the app: one button, one tap, its places left for later, and "I was
/// there" from the web page or the App Clip never asked again. Offline.
@MainActor
final class InvitedNightAppTests: XCTestCase {
    private let me = "0de00000-0000-4000-8000-0000000000c1"
    private let sam = "0de00000-0000-4000-8000-0000000000a1"
    private let suite = "InvitedNightAppTests"
    private let token = "0123456789abcdef0123456789abcdef"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    // MARK: One tap

    private func library(_ nights: Int) -> AppDatabase {
        var db = AppDatabase()
        for i in 0..<nights {
            db.evenings["n\(i)"] = Evening(id: "n\(i)", title: "Night \(i)", person: "", date: "2026-11-0\(i + 1)", stopIds: [])
            db.eveningRank.append("n\(i)")
            db.eveningBucket["n\(i)"] = .loved
        }
        return db
    }

    func testTheNightIsRankedAndItsPlacesWait() throws {
        let flow = FlowState(rankingTaggedNight: AddedNightShots.demo.rankPost)
        XCTAssertTrue(flow.nightOnly)
        XCTAssertEqual(flow.phase, "rank")
        let session = RankSession(flow: flow, db: AppDatabase())
        XCTAssertEqual(session.ranker?.step, .nightGut)
        session.logGut(.loved)
        XCTAssertTrue(session.finished, "a first night is one tap")
        XCTAssertEqual(session.work.eveningBucket[session.eveningId], .loved)
        let result = try XCTUnwrap(session.result)
        XCTAssertTrue(result.nightOnly)
        XCTAssertEqual(result.spots.count, 0)
        XCTAssertEqual(result.stops.map(\.name), ["Dante", "Bar Pisellino", "Employees Only"])
        let left = RankPlacesRow.left(session.eveningId, in: session.work, flag: true)
        XCTAssertEqual(left.compactMap { session.work.items[$0]?.name }, ["Dante", "Bar Pisellino", "Employees Only"])
        XCTAssertEqual(session.work.catRanks[.drinks]?.count, 3, "on the list, without a rank")
        XCTAssertEqual(RankPlacesRow.left(session.eveningId, in: session.work, flag: false), [])
    }

    func testOneFaceOffWhenThereAreNightsToCompare() {
        let session = RankSession(flow: FlowState(rankingTaggedNight: AddedNightShots.demo.rankPost), db: library(5))
        session.logGut(.loved)
        guard case .night = session.ranker?.step else { return XCTFail("one face-off") }
        session.answerCompare(newIsBetter: true)
        XCTAssertTrue(session.finished)
        XCTAssertEqual(session.work.eveningRank.count, 6)
        XCTAssertEqual(session.result?.positionEstimated, true)
    }

    func testATakeFromTheAppClipIsntAskedForAgain() {
        var night = AddedNightShots.demo
        night.knownTake = .fine
        let session = RankSession(flow: FlowState(rankingTaggedNight: night.rankPost), db: AppDatabase())
        XCTAssertFalse(session.finished, "saved once the rank step is up")
        session.giveKnownTake()
        XCTAssertTrue(session.finished)
        XCTAssertEqual(session.result?.bucket, .fine)
    }

    func testSomeonesPlaceIsNeverOfferedToRank() {
        var db = library(1)
        db.items["s"] = Venue(id: "s", name: "Jo's", category: .drinks, eveningId: "n0", subtype: PrivatePlace.subtype)
        db.evenings["n0"]?.stopIds = ["s"]
        XCTAssertEqual(RankPlacesRow.left("n0", in: db, flag: true), [])
    }

    // MARK: Said already

    func testTheSpotCarriesTheAnswerToItsNight() {
        let store = SaidThereStore(defaults: defaults)
        let night = AddedNightShots.demo.nightId
        store.save(token: token)
        XCTAssertFalse(store.isFor(night: night))
        store.claimed(token: "f" + token.dropFirst(), night: night)
        XCTAssertFalse(store.isFor(night: night), "another invite's claim")
        store.claimed(token: token, night: night.uppercased())
        XCTAssertTrue(store.isFor(night: night))
        XCTAssertNil(store.gut(night: night))
        store.save(night: night, gut: .loved)
        XCTAssertEqual(store.gut(night: night), .loved)
        var later = store
        later.now = { Date().addingTimeInterval(SaidThereStore.keepFor + 60) }
        XCTAssertFalse(later.isFor(night: night))
        store.clear()
        XCTAssertFalse(store.isFor(night: night))
    }

    private func presenter(_ night: AddedNight?, hasCopy: Bool = false) -> AddedNightPresenter {
        let p = AddedNightPresenter()
        p.store = AddedNightStore(defaults: defaults)
        p.saidThere = SaidThereStore(defaults: defaults)
        p.userId = { [me] in me }
        p.load = { _ in night }
        p.hasCopy = { _ in hasCopy }
        return p
    }

    func testAClaimedNightGoesStraightOnOnce() async {
        let night = AddedNightShots.demo
        SaidThereStore(defaults: defaults).save(night: night.nightId, gut: .loved)
        let p = presenter(night)
        await p.claimed(nightId: night.nightId, notice: nil)
        XCTAssertNil(p.shown, "nothing asks if they were there")
        XCTAssertEqual(p.straightOn?.nightId, night.nightId)
        XCTAssertEqual(p.straightOn?.rankPost.knownTake, .loved)
        XCTAssertFalse(p.saidThere.isFor(night: night.nightId))
        let again = await p.openSaid(night.nightId)
        XCTAssertFalse(again)
    }

    func testOtherwiseTheNightComesUpWithItsButton() async {
        let night = AddedNightShots.demo
        let asked = presenter(night)
        await asked.claimed(nightId: night.nightId, notice: nil)
        XCTAssertEqual(asked.shown, night)
        XCTAssertNil(asked.straightOn)

        SaidThereStore(defaults: defaults).save(night: night.nightId)
        let ranked = presenter(night, hasCopy: true)
        let went = await ranked.openSaid(night.nightId)
        XCTAssertFalse(went, "ranked already: the night opens as usual")
        XCTAssertNil(ranked.straightOn)

        SaidThereStore(defaults: defaults).save(night: night.nightId)
        let gone = await presenter(nil).openSaid(night.nightId)
        XCTAssertFalse(gone, "a night they can't see is never made up")
    }

    // MARK: Which page a link opens

    private func linked(tagged: [String]) throws -> LinkedNight {
        let json = """
        [{"id":"\(AddedNightShots.demo.nightId)","user_id":"\(sam)","title":"WV Holiday Bar Crawl","person":"","date":"2026-12-19",
          "score":null,"created_at":"2026-12-20T03:00:00Z","stops":[]}]
        """
        let row = try XCTUnwrap(try JSONDecoder().decode([SBNight].self, from: Data(json.utf8)).first)
        let people = try JSONDecoder().decode([SBProfile].self, from: Data("""
        [{"id":"\(sam)","username":"sam","display_name":"Sam Lee","avatar_url":null},
         {"id":"\(me)","username":"jo","display_name":"Jo K","avatar_url":null}]
        """.utf8))
        return LinkedNight(night: row, taggedIds: tagged, profiles: Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) }))
    }

    func testOnlyALinkToANightYoureOnAsks() throws {
        let on = NightViewModel.State.loaded(try linked(tagged: [me]))
        func page(_ state: NightViewModel.State, link: Bool = true, ranked: Bool = false, flag: Bool = true) -> OpenedNightPage.Page {
            OpenedNightPage.page(ownId: nil, state: state, viewerId: me, fromLink: link, ranked: ranked, oneButton: flag)
        }
        XCTAssertEqual(page(on), .invited)
        XCTAssertEqual(page(on, link: false), .full, "a notification or Activity")
        XCTAssertEqual(page(on, ranked: true), .full)
        XCTAssertEqual(page(on, flag: false), .full)
        XCTAssertEqual(page(.loaded(try linked(tagged: []))), .full, "a follower who wasn't added")
        XCTAssertEqual(page(.notAvailable), .plain)
    }

    func testTheNightHasOneButtonAndEveryone() throws {
        let night = try XCTUnwrap(AddedNight(night: try linked(tagged: [me]), viewerId: me, photoURLs: []))
        XCTAssertEqual(night.peopleWithYou, "Sam and you")
        try ScreenElements.read(InvitedNightView(night: night, onWasThere: {}, onClose: {})) { elements in
            XCTAssertNotNil(ScreenElements.button("I was there", in: elements))
            XCTAssertNil(ScreenElements.button("Loved", in: elements))
        }
    }
}
