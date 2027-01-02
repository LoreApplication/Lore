import XCTest
import LoreCore
@testable import LoreApp

/// "Noah added you to a night" (growth canvas B1): when it comes up, what it shows, and where
/// "Add your side" goes. Offline: the server calls are passed in.
@MainActor
final class AddedNightTests: XCTestCase {
    private let me = "0de00000-0000-4000-8000-0000000000c1"
    private let noah = "0de00000-0000-4000-8000-0000000000a1"
    private let ben = "0de00000-0000-4000-8000-0000000000a2"
    private let jake = "0de00000-0000-4000-8000-0000000000a3"
    private let n1 = "0de00000-0000-4000-8000-000000000001"
    private let n2 = "0de00000-0000-4000-8000-000000000002"
    private let n3 = "0de00000-0000-4000-8000-000000000003"

    private var defaults: UserDefaults!
    private let suite = "AddedNightTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func tag(_ night: String, by: String?) -> AddedNightTag {
        AddedNightTag(nightId: night, taggedBy: by)
    }

    // MARK: When it comes up

    func testTheFirstCheckOnlyNotesTheNightsAlreadyThere() {
        let pick = AddedNightTrigger.pick(tags: [tag(n1, by: noah), tag(n2, by: ben)], me: me, seen: nil)
        XCTAssertNil(pick.show, "no sheet for every old tag")
        XCTAssertEqual(pick.seed, [n1, n2])
    }

    func testTheNewestNightNotSeenComesUp() {
        let tags = [tag(n3, by: jake), tag(n2, by: ben), tag(n1, by: noah)]
        let pick = AddedNightTrigger.pick(tags: tags, me: me, seen: [n1])
        XCTAssertEqual(pick.show, n3)
        XCTAssertNil(pick.seed)
        XCTAssertEqual(AddedNightTrigger.pick(tags: tags, me: me, seen: [n1, n2, n3]).show, nil, "each night once")
    }

    func testYourOwnTagsNeverCount() {
        let tags = [tag(n2, by: me.uppercased()), tag(n1, by: nil)]
        XCTAssertNil(AddedNightTrigger.pick(tags: tags, me: me, seen: []).show)
    }

    func testANightTaggedTwiceIsOneNight() {
        let pick = AddedNightTrigger.pick(tags: [tag(n1.uppercased(), by: noah), tag(n1, by: noah)], me: me, seen: nil)
        XCTAssertEqual(pick.seed, [n1])
    }

    func testShownNightsAreKeptPerAccount() {
        let store = AddedNightStore(defaults: defaults)
        store.markShown(n1, userId: me)
        XCTAssertNil(store.seen(userId: me), "before the first check nothing is kept: it notes them all")
        store.setSeen([n2], userId: me)
        store.markShown(n1.uppercased(), userId: me)
        XCTAssertEqual(store.seen(userId: me), [n1, n2])
        XCTAssertNil(store.seen(userId: noah), "another account on this phone starts fresh")
    }

    // MARK: The presenter

    private func presenter(tags: [AddedNightTag], night: AddedNight?) -> AddedNightPresenter {
        let p = AddedNightPresenter()
        p.store = AddedNightStore(defaults: defaults)
        p.userId = { [me] in me }
        p.fetchTags = { tags }
        p.load = { _ in night }
        return p
    }

    func testAFriendsTagShowsTheSheetFromTheSecondCheckOn() async {
        let night = AddedNightShots.demo
        let first = presenter(tags: [tag(n1, by: noah)], night: night)
        await first.checkTags()
        XCTAssertNil(first.shown, "the first check only notes what's there")

        let later = presenter(tags: [tag(night.nightId, by: noah), tag(n1, by: noah)], night: night)
        await later.checkTags()
        XCTAssertEqual(later.shown, night)

        later.shown = nil
        await later.checkTags()
        XCTAssertNil(later.shown, "not again")
    }

    func testAClaimedInviteShowsTheSheet() async {
        let night = AddedNightShots.demo
        let p = presenter(tags: [], night: night)
        await p.claimed(nightId: night.nightId, notice: "You were added to WV Holiday Bar Crawl")
        XCTAssertEqual(p.shown, night)
        XCTAssertNil(p.fallbackNotice)
    }

    func testAClaimedNightThatCantLoadFallsBackToTheLine() async {
        let p = presenter(tags: [], night: nil)
        await p.claimed(nightId: n1, notice: "You were added to a night")
        XCTAssertNil(p.shown)
        XCTAssertEqual(p.fallbackNotice, "You were added to a night")
    }

    /// A night claimed by phone number during first run: its line went up under the cover, where
    /// iOS drops it, and nobody was told.
    func testTheLineWaitsForWhatIsOnScreen() async {
        let p = presenter(tags: [], night: nil)
        var shownWhileBusy: String?
        p.waitWhileBusy = {
            shownWhileBusy = p.fallbackNotice
            return true
        }
        await p.claimed(nightId: nil, notice: "You were added to a night")
        XCTAssertNil(shownWhileBusy)
        XCTAssertEqual(p.fallbackNotice, "You were added to a night")

        let gone = presenter(tags: [], night: nil)
        gone.waitWhileBusy = { false }
        await gone.claimed(nightId: nil, notice: "You were added to a night")
        XCTAssertNil(gone.fallbackNotice)
    }

    func testAClaimedNightIsNotShownAgainByTheTagCheck() async {
        let night = AddedNightShots.demo
        let p = presenter(tags: [tag(night.nightId, by: noah)], night: night)
        AddedNightStore(defaults: defaults).setSeen([], userId: me)
        await p.claimed(nightId: night.nightId, notice: nil)
        p.shown = nil
        await p.checkTags()
        XCTAssertNil(p.shown)
    }

    /// Regression: tapping an invite link that was already claimed (the server answers "claimed"
    /// again with the night's id) brought "Noah added you to a night" up a second time.
    func testReopeningAClaimedLinkDoesNotShowTheSheetAgain() async {
        let night = AddedNightShots.demo
        let p = presenter(tags: [], night: night)
        await p.claimed(nightId: night.nightId, notice: nil)
        XCTAssertEqual(p.shown, night)
        p.shown = nil
        await p.claimed(nightId: night.nightId, notice: nil)
        XCTAssertNil(p.shown, "already shown once for this account")
        XCTAssertNil(p.fallbackNotice)
    }

    func testPresentedNightsAreKeptPerAccountWhateverTheCase() {
        let store = AddedNightStore(defaults: defaults)
        XCTAssertFalse(store.wasPresented(n1, userId: me))
        store.markPresented(n1.uppercased(), userId: me)
        XCTAssertTrue(store.wasPresented(n1, userId: me))
        XCTAssertFalse(store.wasPresented(n1, userId: noah), "another account on this phone starts fresh")
        XCTAssertNil(store.seen(userId: me), "presented is kept apart from the first check's seed")
    }

    // MARK: What it shows

    private func linkedNight(tagged: [String] = [], viewer: String? = nil) throws -> LinkedNight {
        let json = """
        [{"id":"\(n1)","user_id":"\(noah)","title":"WV Holiday Bar Crawl","person":"","date":"2026-12-12",
          "score":null,"created_at":"2026-12-13T03:00:00Z","stops":[
            {"id":"s2","name":"Bar Pisellino","category":"Drinks","highlight":true,"sort_order":1},
            {"id":"s1","name":"Dante","category":"Drinks","highlight":false,"sort_order":0},
            {"id":"s3","name":"Employees Only","category":"Drinks","highlight":false,"sort_order":2}]}]
        """
        let row = try XCTUnwrap(try JSONDecoder().decode([SBNight].self, from: Data(json.utf8)).first)
        let profiles = """
        [{"id":"\(noah)","username":"noah","display_name":"Noah Butler","avatar_url":null},
         {"id":"\(ben)","username":"benw","display_name":"Ben Wilson","avatar_url":null},
         {"id":"\(jake)","username":"jake","display_name":null,"avatar_url":null},
         {"id":"\(me)","username":"sam","display_name":"Sam Lee","avatar_url":null}]
        """
        let list = try JSONDecoder().decode([SBProfile].self, from: Data(profiles.utf8))
        return LinkedNight(night: row, taggedIds: tagged,
                           profiles: Dictionary(uniqueKeysWithValues: list.map { ($0.id.lowercased(), $0) }))
    }

    func testTheSheetShowsTheNightAndWhoWasThereWithoutTheViewer() throws {
        let night = try XCTUnwrap(AddedNight(night: try linkedNight(tagged: [ben, me, jake]), viewerId: me,
                                             photoURLs: ["a", "b"]))
        XCTAssertEqual(night.headline, "Noah added you to a night")
        XCTAssertEqual(night.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(night.people, "Noah, Ben and jake")
        XCTAssertEqual(night.stops.map(\.name), ["Dante", "Bar Pisellino", "Employees Only"])
        XCTAssertEqual(night.photosLine, "Noah added 2 photos.")
        let now = ISO8601DateFormatter().date(from: "2026-12-17T12:00:00Z") ?? Date()
        XCTAssertTrue(night.detailLine(now: now).hasSuffix(" · with Noah, Ben and jake"), night.detailLine(now: now))
    }

    func testNoPhotosNoPhotoLine() throws {
        let night = try XCTUnwrap(AddedNight(night: try linkedNight(tagged: [me]), viewerId: me, photoURLs: []))
        XCTAssertNil(night.photosLine)
        XCTAssertEqual(night.people, "Noah")
    }

    func testYourOwnNightGetsNoSheet() throws {
        XCTAssertNil(AddedNight(night: try linkedNight(tagged: [me]), viewerId: noah, photoURLs: []))
    }

    func testTheLoaderNeedsTheWholeNight() async throws {
        let whole = try linkedNight(tagged: [me])
        let ownerId = noah
        let loaded = await AddedNightLoader.load(nightId: n1, viewerId: me, fetch: { _ in whole },
                                                 photos: { _, owner in owner == ownerId ? ["x"] : [] })
        XCTAssertEqual(loaded?.photoURLs, ["x"])
        let gone = await AddedNightLoader.load(nightId: n1, viewerId: me, fetch: { _ in nil }, photos: { _, _ in [] })
        XCTAssertNil(gone)
        let offline = await AddedNightLoader.load(nightId: n1, viewerId: me,
                                                  fetch: { _ in throw URLError(.notConnectedToInternet) },
                                                  photos: { _, _ in [] })
        XCTAssertNil(offline)
    }

    // MARK: Add yours

    func testAddYoursEditsYourCopyOrRanksIt() {
        XCTAssertEqual(AddYoursRoute.route(nightId: n1, knownCopy: n2), .edit(copyId: n2))
        XCTAssertEqual(AddYoursRoute.route(nightId: n1, knownCopy: nil), .rankIt)
    }

    /// You already logged that date, with more stops than the friend: add onto yours, don't rank a
    /// second copy of their shorter night.
    func testAddYoursAddsOntoANightYouAlreadyLogged() {
        XCTAssertEqual(AddYoursRoute.route(nightId: n1, knownCopy: nil, ownNightId: "mine"), .addToExisting)
        XCTAssertEqual(AddYoursRoute.route(nightId: n1, knownCopy: n2, ownNightId: "mine"), .edit(copyId: n2),
                       "a ranked copy still wins when the nights have the same stops")
        XCTAssertEqual(AddYoursRoute.route(nightId: n1, knownCopy: nil, ownNightId: nil), .rankIt)
    }

    /// Already broken: a short ranked copy, and your own night that date still has the extra stop.
    /// Add your side repairs onto yours instead of opening the short copy.
    func testAddYoursRepairsAPreBrokenShortCopy() {
        let copy = [SharedNightJoinStop(name: "Dante", timeMinutes: 21 * 60)]
        let mine = [SharedNightJoinStop(name: "Dante", timeMinutes: 21 * 60),
                    SharedNightJoinStop(name: "Smalls", timeMinutes: 23 * 60)]
        XCTAssertEqual(AddYoursRoute.route(nightId: n1, knownCopy: n2, ownNightId: "mine",
                                           copyStops: copy, ownStops: mine),
                       .repair(nightId: "mine"))
        XCTAssertEqual(SharedNightJoin.merged(creator: copy, invitee: mine).map(\.name), ["Dante", "Smalls"])
    }

    func testRankItTooGetsTheNightsStops() {
        let post = AddedNightShots.demo.rankPost
        XCTAssertEqual(post.nightId, AddedNightShots.demo.nightId)
        XCTAssertEqual(post.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(post.nightDate, "2026-12-12")
        XCTAssertEqual(post.stops.map(\.name), ["Dante", "Bar Pisellino", "Employees Only"])
        let flow = FlowState(rankingTaggedNight: post)
        XCTAssertEqual(flow.taggedFromNightId, AddedNightShots.demo.nightId)
        XCTAssertEqual(flow.date, "2026-12-12")
    }

    /// Ranking a friend's shorter night keeps your extra stop, in time order.
    func testRankingAFriendsNightKeepsYourExtraStop() {
        var post = AddedNightShots.demo.rankPost
        post.stops = [FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: false, repeatCount: 1,
                               timeMinutes: 21 * 60)]
        let mine = [SharedNightJoinStop(name: "Dante", timeMinutes: 21 * 60),
                    SharedNightJoinStop(name: "Smalls", timeMinutes: 23 * 60, category: "Drinks")]
        let flow = FlowState(rankingTaggedNight: post, merging: mine)
        XCTAssertEqual(flow.stops.map(\.name), ["Dante", "Smalls"])
        XCTAssertEqual(flow.taggedFromNightId, AddedNightShots.demo.nightId)
    }

    func testRankingWhenTheFriendHasMoreStopsKeepsTheirs() {
        let post = AddedNightShots.demo.rankPost
        let mine = [SharedNightJoinStop(name: post.stops[0].name, timeMinutes: post.stops[0].timeMinutes)]
        let flow = FlowState(rankingTaggedNight: post, merging: mine)
        XCTAssertEqual(flow.stops.map(\.name), post.stops.map(\.name))
    }

    func testRankingWhenYouHaveTheSameStops() {
        let post = AddedNightShots.demo.rankPost
        let mine = post.stops.map { SharedNightJoinStop(name: $0.name, timeMinutes: $0.timeMinutes) }
        let flow = FlowState(rankingTaggedNight: post, merging: mine)
        XCTAssertEqual(flow.stops.map(\.name), post.stops.map(\.name))
    }

    /// Saved as a venue, a friend's home on your copy was public: on your feed card and the maps.
    func testSomeonesPlaceStaysOneOnYourCopy() {
        let d = AddedNightShots.demo
        let home = LinkedNight.Stop(name: "Sam's place", category: .drinks, area: nil, highlight: false,
                                    timeMinutes: nil, latitude: nil, longitude: nil, isPrivatePlace: true)
        let night = AddedNight(nightId: d.nightId, ownerId: d.ownerId, ownerName: d.ownerName,
                               ownerUsername: d.ownerUsername, title: d.title, date: d.date, people: d.people,
                               stops: d.stops + [home], photoURLs: [])
        XCTAssertEqual(night.rankPost.stops.map { PrivatePlace.isPrivate(subtype: $0.subtype) }, [false, false, false, true])
        let flow = FlowState(rankingTaggedNight: night.rankPost)
        XCTAssertEqual(flow.stops.last?.subtype, PrivatePlace.subtype)
    }

    // MARK: The morning after

    private func morning(_ rows: [TaggedNightRow], night: AddedNight?) -> AddedNightPresenter {
        let p = presenter(tags: [], night: night)
        p.fetchTaggedNights = { rows }
        return p
    }

    private func open(_ p: AddedNightPresenter, logged: Set<String> = [], evenIfSeen: Bool = false,
                      asked: () -> Void = {}) async -> Bool {
        let opened = await p.openLastNight("2026-12-12", loggedNightDates: logged, evenIfSeen: evenIfSeen,
                                           blockedIds: [], asked: asked)
        // The sheet is put up by a task of its own.
        for _ in 0..<50 where p.shown == nil { await Task.yield() }
        return opened
    }

    private var noahsLastNight: TaggedNightRow {
        TaggedNightRow(id: AddedNightShots.demo.nightId, ownerId: noah, date: "2026-12-12")
    }

    func testAFriendsLastNightTakesTheMorningPrompt() async {
        let p = morning([noahsLastNight], night: AddedNightShots.demo)
        var asked = 0
        let opened = await open(p, asked: { asked += 1 })
        XCTAssertTrue(opened)
        XCTAssertEqual(asked, 1, "it is the day's one prompt")
        await Until.eventually { p.shown != nil }
        XCTAssertEqual(p.shown, AddedNightShots.demo)
        XCTAssertEqual(p.lastNightId, AddedNightShots.demo.nightId)

        // Seen: not opened again, and still no draft of a second one. The reminder tapped opens it.
        p.shown = nil
        let again = await open(p)
        XCTAssertTrue(again)
        XCTAssertNil(p.shown)
        let tapped = await open(p, evenIfSeen: true)
        XCTAssertTrue(tapped)
        await Until.eventually { p.shown != nil }
        XCTAssertEqual(p.shown, AddedNightShots.demo)
    }

    /// Regression: a friend's link opened the night, and closing it brought up "Noah added you to last
    /// night" for the same one.
    func testANightOpenedFromItsLinkIsNotShownAgain() async throws {
        let p = morning([TaggedNightRow(id: n1, ownerId: noah, date: "2026-12-12")], night: AddedNightShots.demo)
        p.store.openedOnItsPage(try linkedNight(tagged: [me]), userId: me)
        var asked = 0
        let opened = await open(p, asked: { asked += 1 })
        XCTAssertTrue(opened, "it had its turn, so nothing asks for a second one")
        XCTAssertEqual(asked, 1)
        XCTAssertNil(p.shown)
    }

    func testALinkOpenedBeforeYouWereAddedStillGetsTheNews() throws {
        let store = AddedNightStore(defaults: defaults)
        store.openedOnItsPage(try linkedNight(tagged: []), userId: me)
        XCTAssertFalse(store.wasPresented(n1, userId: me))
        store.openedOnItsPage(try linkedNight(tagged: [me]), userId: noah)
        XCTAssertFalse(store.wasPresented(n1, userId: noah), "your own night")
    }

    func testTheMorningGoesOnAsUsualWithNothingToOpen() async {
        var asked = 0
        let nobody = await open(morning([], night: AddedNightShots.demo), asked: { asked += 1 })
        XCTAssertFalse(nobody)
        let logged = await open(morning([noahsLastNight], night: AddedNightShots.demo), logged: ["2026-12-12"],
                                asked: { asked += 1 })
        XCTAssertFalse(logged, "you logged yours")
        let gone = await open(morning([noahsLastNight], night: nil), asked: { asked += 1 })
        XCTAssertFalse(gone, "a night you can't see never uses up the prompt")
        XCTAssertEqual(asked, 0)
    }
}
