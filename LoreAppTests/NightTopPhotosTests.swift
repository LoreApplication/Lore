import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// The photos on a night's page: the ones that take turns at the top, and everyone's under the stops.
/// Offline.
@MainActor
final class NightTopPhotosTests: XCTestCase {
    private let sam = "52525252-5252-4252-8252-525252525252"
    private let ava = "53535353-5353-4353-8353-535353535353"

    private func post(own: [String], cover: String? = nil, friends: [String] = []) -> FeedPost {
        var post = FeedPost(id: "p", who: "sam", initials: "S", when: "10h", title: "WV Holiday Bar Crawl", person: "Ava",
                            score: 8.9, stops: [], photoURLs: own, rankContext: "", comments: 0, ownerId: sam,
                            nightDate: "2026-12-19", nightId: "p")
        post.coverURL = cover
        post.friendPhotoURLs = friends
        return post
    }

    func testTheCoverThenTheNextTwoTheNightsOwnFirst() {
        XCTAssertEqual(post(own: ["a", "b", "c", "d"], cover: "c", friends: ["x"]).topPhotos, ["c", "a", "b"])
        XCTAssertEqual(post(own: ["a"], cover: "a", friends: ["x", "y", "z"]).topPhotos, ["a", "x", "y"])
        XCTAssertEqual(post(own: [], friends: ["x"]).topPhotos, ["x"])
    }

    /// Names come from what the page has. Someone it can't name is never looked up or guessed.
    func testOnlyPeopleThePageCanNameAreNamed() {
        let photos = ["\(sam)/n/a.jpg", "\(ava)/n/b.jpg", "\(sam.uppercased())/n/c.jpg"]
        XCTAssertEqual(photos.nightPhotoAdders, [sam, ava])
        let known = [NightPhotoPerson(id: ava.uppercased(), name: "Ava", avatarURL: nil)]
        XCTAssertEqual(NightPhotoPerson.of(photos, known: known).map(\.name), ["Ava"])
        XCTAssertEqual(NightPhotoPerson.of(photos, known: []), [])
    }

    func testItIsEveryonesOnlyWhenItIs() {
        XCTAssertEqual(NightPhotosGrid.title(includesOthers: true), "Everyone's photos")
        XCTAssertEqual(NightPhotosGrid.title(includesOthers: false), "Photos")
    }

    func testSixThenAllOfThem() throws {
        let urls = (1...8).map { "file:///\($0).png" }
        try ScreenElements.read(NightPhotosGrid(urls: urls, includesOthers: false, onOpen: { _ in })) { elements in
            XCTAssertNotNil(ScreenElements.button("Photo 6 of 8", in: elements))
            XCTAssertNil(ScreenElements.button("Photo 7 of 8", in: elements))
            XCTAssertNotNil(ScreenElements.button("See all 8", in: elements))
            XCTAssertNil(ScreenElements.button("Add yours", in: elements), "only where a photo can be added")
        }
    }

    /// Held still (as under test), the first photo is up and opens, and it's as tall with one as with three.
    func testTheTopPhotoOpensAndItsHeightNeverChanges() throws {
        let one = NightTopPhotos(urls: ["file:///a.png"], onOpen: { _ in })
        let three = NightTopPhotos(urls: ["file:///a.png", "file:///b.png", "file:///c.png"], onOpen: { _ in })
        XCTAssertEqual(XLLayoutProbe.fittingSize(one, width: 361, size: .large).height,
                       XLLayoutProbe.fittingSize(three, width: 361, size: .large).height, accuracy: 1)
        try ScreenElements.read(one) { XCTAssertNotNil(ScreenElements.button("Cover photo", in: $0)) }
    }

    // MARK: Picking them

    private let night = "61616161-6161-4161-8161-616161616161"
    private let a = "71717171-7171-4171-8171-717171717171"
    private let b = "72727272-7272-4272-8272-727272727272"
    private struct Refused: Error {}

    private func store(cover: String? = nil, picks: [String]?, save: @escaping (String, [String]) async throws -> Void) -> NightCoverStore {
        let night = night
        return NightCoverStore(save: { _, _ in XCTFail("the picks go in one write") }, fetch: { _ in cover.map { [night: $0] } ?? [:] },
                               columnMissing: { false }, fetchPicks: { _ in picks }, savePicks: save)
    }

    func testPicksShowAtOnceAndTheFirstIsTheCover() async {
        var sent: [[String]] = []
        let store = store(picks: [], save: { _, ids in sent.append(ids) })
        await store.loadPicks(nightId: night)
        let saved = await store.setPicks(nightId: night, photoIds: [b, a])
        XCTAssertTrue(saved)
        XCTAssertEqual(sent, [[b, a]])
        XCTAssertEqual(store.picks(for: night.uppercased()), [b, a])
        XCTAssertEqual(store.chosen(for: night), b)
    }

    func testPicksThatDidNotSaveGoBack() async {
        let store = store(cover: a, picks: [a, b], save: { _, _ in throw Refused() })
        await store.load(nightIds: [night])
        await store.loadPicks(nightId: night)
        let saved = await store.setPicks(nightId: night, photoIds: [b, a])
        XCTAssertFalse(saved)
        XCTAssertEqual(store.picks(for: night), [a, b])
        XCTAssertEqual(store.chosen(for: night), a)
    }

    func testWithoutTheColumnOnlyTheCoverIsOffered() async {
        let store = store(picks: nil, save: { _, _ in XCTFail("nothing to save it in") })
        await store.loadPicks(nightId: night)
        XCTAssertFalse(store.picksAvailable)
        let saved = await store.setPicks(nightId: night, photoIds: [a, b])
        XCTAssertFalse(saved)
    }

    func testAFriendsPicksLeadTheirNight() {
        var row = SBNight(id: night, userId: sam, title: "WV Holiday Bar Crawl", person: "", date: "2026-12-19", score: 8.9,
                          createdAt: "2026-12-20T05:00:00Z", stops: [], users: nil,
                          nightPhotos: ["c", "d", "e"].map { SBPhotoRow(url: $0, stopId: nil, id: nil) }, nightTags: nil)
        row.coverPhotoId = b
        row.topPhotoIds = [b, a]
        // As from the ranked feed, whose photos come without ids.
        var rows = [row]
        SupabaseAPI.applyCoverPhotoIds(&rows, urlById: [a: "c", b: "e"])
        let post = rows[0].toFeedPost()
        XCTAssertEqual(post.coverURL, "e")
        XCTAssertEqual(post.topPhotos, ["e", "c"])
        row.topPhotoIds = []
        rows = [row]
        SupabaseAPI.applyCoverPhotoIds(&rows, urlById: [b: "e"])
        XCTAssertEqual(rows[0].toFeedPost().topPhotos, ["e", "c", "d"])
    }
}

/// The column's own requests, before and after its migration.
@MainActor
final class NightTopPhotosAPITests: XCTestCase {
    private var session: TestSession!
    private let api = SupabaseAPI.shared
    private let night = "61616161-6161-4161-8161-616161616161"
    private let a = "71717171-7171-4171-8171-717171717171"
    private let b = "72727272-7272-4272-8272-727272727272"

    override func setUp() async throws {
        session = .signedIn("11111111-1111-4111-8111-111111111111")
        api.topPhotosColumnMissing = false
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        api.topPhotosColumnMissing = false
        session.end()
    }

    func testAMissingColumnIsAskedAboutOnceAndTouchesNothingElse() async {
        StubNetwork.start { _ in (400, #"{"code":"42703","message":"column nights.top_photo_ids does not exist"}"#) }
        let first = await api.fetchTopPhotoIds(nightIds: [night])
        let second = await api.fetchTopPhotoIds(nightIds: [night])
        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertEqual(StubNetwork.requests.count, 1)
        XCTAssertFalse(api.coverColumnMissing, "the cover still works")
    }

    func testThePicksAndTheCoverAreOneWrite() async throws {
        let body = #"[{"id":"\#(night)","top_photo_ids":["\#(b.uppercased())","\#(a)"]}]"#
        StubNetwork.start { _ in (200, body) }
        let found = await api.fetchTopPhotoIds(nightIds: [night])
        XCTAssertEqual(found, [night: [b, a]])
        try await api.setTopPhotos(nightId: night, photoIds: [b, a])
        XCTAssertEqual(StubNetwork.requests.filter { $0.method == "PATCH" }.count, 1)
    }
}
