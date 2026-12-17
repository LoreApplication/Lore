import XCTest
import LoreCore
@testable import LoreApp

/// Bug 7, the last four gaps: the share editor keeps the night's chosen cover as its Main photo.
/// 1. The ranked feed (photos without ids) still opens the card with the chosen cover.
/// 2. A cover that didn't download keeps slot 1; Share waits for it instead of using photo 2.
/// 3. Nights' Share knows the chosen cover without Profile loading first, and offline from what
///    the phone kept.
/// 4. An arrow that moves a photo into slot 1 saves it as the cover, like Make main.
/// Offline: covers save through injected closures, kept covers go to a throwaway UserDefaults.
@MainActor
final class ShareCardCoverGapsTests: XCTestCase {

    private let owner = "c0c0c0c0-0000-4000-8000-000000000001"
    private let someoneElse = "c0c0c0c0-0000-4000-8000-000000000002"
    private let nightId = "c0c0c0c0-0000-4000-8000-0000000000a1"
    private let stopA = "c0c0c0c0-0000-4000-8000-0000000000b1"
    private let stopB = "c0c0c0c0-0000-4000-8000-0000000000b2"
    private let photo1 = "c0c0c0c0-0000-4000-8000-0000000000d1"
    private let photo2 = "c0c0c0c0-0000-4000-8000-0000000000d2"
    private let photo3 = "c0c0c0c0-0000-4000-8000-0000000000d3"

    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "ShareCardCoverGapsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func url(_ name: String) -> String {
        "https://example.invalid/storage/v1/object/public/night-photos/\(owner)/\(name).jpg"
    }

    // MARK: 1. The ranked feed

    /// A night as `ranked_feed` sends it: photos with url and stop, no id.
    private func rankedNight(cover: String?) throws -> SBNight {
        let json: [String: Any] = [
            "id": nightId, "user_id": owner, "title": "WV Holiday Bar Crawl", "person": "Sam",
            "date": "2026-12-06", "score": 9.1, "created_at": "2026-12-07T02:00:00Z",
            "stops": [
                ["id": stopA, "name": "Dante", "category": "Drinks", "highlight": false, "sort_order": 0],
                ["id": stopB, "name": "Bar Pisellino", "category": "Drinks", "highlight": false, "sort_order": 1],
            ],
            "night_photos": [
                ["url": url("one"), "stop_id": stopA],
                ["url": url("two"), "stop_id": stopB],
                ["url": url("three"), "stop_id": stopB],
            ],
        ]
        var night = try JSONDecoder().decode(SBNight.self, from: JSONSerialization.data(withJSONObject: json))
        night.coverPhotoId = cover
        return night
    }

    func testARankedFeedNightsCardOpensWithItsChosenCover() throws {
        var nights = [try rankedNight(cover: photo3)]
        // What `enrichFeed` does for the ranked feed (#281, also on this branch).
        SupabaseAPI.applyCoverPhotoIds(&nights, urlById: [photo3: url("three")])

        let data = FeedPostCard.shareData(for: nights[0].toFeedPost(), showScore: true)
        XCTAssertEqual(data.coverURL, url("three"))
        XCTAssertEqual(data.photoURLs.first, url("three"))
        let picks = ShareCardEditor.startingPicks(urls: data.photoURLs, loaded: Set(data.photoURLs),
                                                  stops: data.photoStops, cover: data.coverURL, cap: 4)
        XCTAssertEqual(picks.main, url("three"), "the editor opens with the chosen cover as Main")
    }

    func testWithoutThePhotoIdsTheRankedFeedLostTheChoice() throws {
        // The bug: no ids, so the chosen cover can't be matched and the first photo wins.
        let data = FeedPostCard.shareData(for: try rankedNight(cover: photo3).toFeedPost(), showScore: true)
        XCTAssertEqual(data.coverURL, url("one"))
    }

    // MARK: 2. A cover that didn't download

    func testACoverThatDidntDownloadStaysMainAndShareWaits() {
        let urls = [url("three"), url("one"), url("two")]
        let loaded: Set<String> = [url("one"), url("two")]
        let stops = [url("one"): 0, url("two"): 1, url("three"): 1]
        let picks = ShareCardEditor.startingPicks(urls: urls, loaded: loaded, stops: stops,
                                                  cover: url("three"), cap: 4)
        XCTAssertEqual(picks.ids, [url("three"), url("one"), url("two")],
                       "slot 1 is still the cover, not the first photo that downloaded")
        XCTAssertTrue(ShareCardMain.mainIsWaiting(main: picks.main, loaded: loaded),
                      "Share and Save wait: the card would draw photo 2 as Main")
        XCTAssertFalse(ShareCardMain.mainIsWaiting(main: picks.main, loaded: loaded.union([url("three")])),
                       "once the retry brings it, Share is back on with the cover as Main")
    }

    func testTheOldStartQuietlyGaveADifferentMain() {
        // What the editor did before: only downloaded photos, so the cover was dropped.
        let old = CardPicks.starting(with: [(id: url("one"), stop: 0), (id: url("two"), stop: 1)],
                                     cap: 4, main: url("three"))
        XCTAssertEqual(old.main, url("one"))
    }

    func testAMissingCoverStillGetsSlotOneOnAFullCard() {
        let urls = [url("cover")] + (1...5).map { url("a\($0)") }
        let loaded = Set((1...5).map { url("a\($0)") })
        let stops = Dictionary(uniqueKeysWithValues: urls.map { ($0, 0) })
        let picks = ShareCardEditor.startingPicks(urls: urls, loaded: loaded, stops: stops,
                                                  cover: url("cover"), cap: 4)
        XCTAssertEqual(picks.ids, [url("cover"), url("a1"), url("a2"), url("a3")])
    }

    func testNoCoverStartsAsBefore() {
        let picks = ShareCardEditor.startingPicks(urls: [url("one"), url("two")], loaded: [url("two")],
                                                  stops: [:], cover: nil, cap: 4)
        XCTAssertEqual(picks.ids, [url("two")], "a photo that didn't download stays off")
        XCTAssertFalse(ShareCardMain.mainIsWaiting(main: picks.main, loaded: [url("two")]))
    }

    // MARK: 3. Nights' Share: load order and offline

    private final class Fetches: @unchecked Sendable {
        var count = 0
    }

    /// A covers load where the server says the night's cover is `photo`.
    private func answering(_ photo: String) -> ([String]) async -> [String: String]? {
        let night = nightId
        return { _ in [night: photo] }
    }

    private func store(user: String?, fetch: @escaping ([String]) async -> [String: String]?,
                       save: @escaping (String, String) async throws -> Void = { _, _ in }) -> NightCoverStore {
        NightCoverStore(save: save, fetch: fetch, columnMissing: { false }, defaults: defaults, userId: { user })
    }

    /// Your night as `photoIndex(…, perStop: true, covers: true)` gives it.
    private func index() -> NightPhotoIndex {
        var index = NightPhotoIndex()
        index.byNight[nightId] = [url("one"), url("two"), url("three")]
        index.byStop = ["vA": [url("one")], "vB": [url("two"), url("three")]]
        index.refsByNight[nightId] = [
            NightPhotoRef(id: photo1, url: url("one"), stopId: stopA),
            NightPhotoRef(id: photo2, url: url("two"), stopId: stopB),
            NightPhotoRef(id: photo3, url: url("three"), stopId: stopB),
        ]
        return index
    }

    func testShareBeforeProfileLoadedCoversStillUsesTheChosenOne() async {
        // Nothing loaded yet (Profile hasn't asked). Share asks for this night itself first.
        let fetches = Fetches()
        let night = nightId, photo = photo3
        let covers = store(user: owner, fetch: { _ -> [String: String]? in
            fetches.count += 1
            return [night: photo]
        })
        XCTAssertNil(covers.chosen(for: nightId))
        await covers.load(nightIds: [nightId])
        let card = index().shareCardPhotosCoverFirst(nightId: nightId, stopIds: ["vA", "vB"],
                                                     chosen: covers.chosen(for: nightId))
        XCTAssertEqual(fetches.count, 1)
        XCTAssertEqual(card.cover, url("three"))
        XCTAssertEqual(card.urls.first, url("three"))
    }

    func testOfflineAfterARelaunchTheKeptCoverIsUsed() async {
        let online = store(user: owner, fetch: answering(photo3))
        await online.load(nightIds: [nightId])

        // A new launch with no connection: the load can't answer.
        let offline = store(user: owner, fetch: { _ in nil })
        await offline.load(nightIds: [nightId])
        XCTAssertEqual(offline.chosen(for: nightId), photo3)
        let card = index().shareCardPhotosCoverFirst(nightId: nightId, stopIds: ["vA", "vB"],
                                                     chosen: offline.chosen(for: nightId))
        XCTAssertEqual(card.cover, url("three"))
    }

    func testACoverSavedFromTheEditorIsKeptToo() async {
        let first = store(user: owner, fetch: { _ in [:] })
        await first.load(nightIds: [nightId])
        let ok = await first.setCover(nightId: nightId, photoId: photo2)
        XCTAssertTrue(ok)
        let relaunched = store(user: owner, fetch: { _ in nil })
        XCTAssertEqual(relaunched.chosen(for: nightId), photo2, "read when the store starts")
    }

    func testAFailedSaveIsNeverKept() async {
        struct Boom: Error {}
        let first = store(user: owner, fetch: answering(photo1), save: { _, _ in throw Boom() })
        await first.load(nightIds: [nightId])
        let ok = await first.setCover(nightId: nightId, photoId: photo2)
        XCTAssertFalse(ok)
        let relaunched = store(user: owner, fetch: { _ in nil })
        XCTAssertEqual(relaunched.chosen(for: nightId), photo1)
    }

    func testKeptCoversBelongToOneAccountAndGoOnLogOut() async {
        let mine = store(user: owner, fetch: answering(photo3))
        await mine.load(nightIds: [nightId])

        XCTAssertNil(store(user: someoneElse, fetch: { _ in nil }).chosen(for: nightId),
                     "another account on this phone doesn't get them")
        mine.removeAll()
        XCTAssertNil(store(user: owner, fetch: { _ in nil }).chosen(for: nightId),
                     "log out drops them from the phone")
    }

    func testAFreshLoadReplacesTheKeptCover() async {
        let first = store(user: owner, fetch: answering(photo3))
        await first.load(nightIds: [nightId])
        let next = store(user: owner, fetch: answering(photo1))
        XCTAssertEqual(next.chosen(for: nightId), photo3)
        await next.load(nightIds: [nightId])
        XCTAssertEqual(next.chosen(for: nightId), photo1, "the server's answer wins")
    }

    // MARK: 4. The arrows and slot 1

    private func control(viewer: String?) -> NightCoverControl {
        NightCoverControl(nightId: nightId, viewerId: viewer, ownerId: owner,
                          photos: [NightPhotoRef(id: photo1, url: url("one"), stopId: stopA),
                                   NightPhotoRef(id: photo2, url: url("two"), stopId: stopB),
                                   NightPhotoRef(id: photo3, url: url("three"), stopId: stopB)],
                          starredStopIds: [])
    }

    private var threeOnTheCard: CardPicks {
        CardPicks(cap: 4, ids: [url("one"), url("two"), url("three")])
    }

    func testMovingAPhotoIntoSlotOneMakesItTheMainAndTheCover() {
        let moved = ShareCardEditor.moving(threeOnTheCard, from: 1, to: 0)
        XCTAssertEqual(moved.picks.ids, [url("two"), url("one"), url("three")])
        XCTAssertEqual(moved.newMain, url("two"))
        XCTAssertEqual(ShareCardEditor.coverPhotoId(forMain: url("two"), control: control(viewer: owner),
                                                    chosen: nil, available: true), photo2,
                       "saved as the cover, as Make main does")
    }

    func testMovingTheMainLaterMakesTheNextPhotoTheMain() {
        let moved = ShareCardEditor.moving(threeOnTheCard, from: 0, to: 1)
        XCTAssertEqual(moved.picks.main, url("two"))
        XCTAssertEqual(moved.newMain, url("two"))
    }

    func testMovesThatLeaveSlotOneAloneSaveNothing() {
        XCTAssertNil(ShareCardEditor.moving(threeOnTheCard, from: 1, to: 2).newMain)
        XCTAssertNil(ShareCardEditor.moving(threeOnTheCard, from: 2, to: 1).newMain)
        XCTAssertNil(ShareCardEditor.moving(threeOnTheCard, from: 0, to: -1).newMain, "clamped: no move")
        XCTAssertNil(ShareCardEditor.moving(threeOnTheCard, from: 7, to: 0).newMain, "out of range: no move")
    }

    func testAnArrowOnSomeoneElsesNightOrALibraryPhotoSavesNoCover() {
        XCTAssertNil(ShareCardEditor.coverPhotoId(forMain: url("two"), control: control(viewer: someoneElse),
                                                  chosen: nil, available: true))
        XCTAssertNil(ShareCardEditor.coverPhotoId(forMain: "library:0", control: control(viewer: owner),
                                                  chosen: nil, available: true))
    }

    private final class Saves: @unchecked Sendable {
        var photoIds: [String] = []
    }

    func testTheArrowsSavedCoverShowsEverywhere() async throws {
        let saved = Saves()
        let covers = store(user: owner, fetch: { _ in [:] }, save: { _, photo in saved.photoIds.append(photo) })
        let mine = control(viewer: owner)
        let moved = ShareCardEditor.moving(threeOnTheCard, from: 2, to: 1)
        XCTAssertNil(moved.newMain)
        let toFront = ShareCardEditor.moving(moved.picks, from: 1, to: 0)
        let main = try XCTUnwrap(toFront.newMain)
        XCTAssertEqual(main, url("three"))
        let photoId = try XCTUnwrap(ShareCardEditor.coverPhotoId(forMain: main, control: mine,
                                                                 chosen: covers.chosen(for: nightId),
                                                                 available: covers.available))
        let ok = await covers.setCover(nightId: nightId, photoId: photoId)
        XCTAssertTrue(ok)
        XCTAssertEqual(saved.photoIds, [photo3])
        XCTAssertTrue(mine.isCover(url("three"), chosen: covers.chosen(for: nightId)))
    }
}
