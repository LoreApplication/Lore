import XCTest
import UIKit
import MapKit
import LoreCore
@testable import LoreApp

/// Regression tests for the third pass over the December 22 launch audit, app side. Offline: fakes
/// and `StubNetwork` only. The rules themselves are in LoreCore's LaunchAuditWave3Tests. (#1's are
/// in NightOutboxAppTests, #17's in RecommendationPlacesTests, #33 and #34's in
/// PermissionStepsAppTests, #16's in AutoDraftTests.)
@MainActor
final class LaunchAuditWave3AppTests: XCTestCase {
    private let me = "66666666-6666-4666-8666-666666666666"
    private let sam = "0de00000-0000-4000-8000-0000000000a1"
    private let suite = "LaunchAuditWave3AppTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = nil
    }

    private struct Offline: Error {}

    /// Something a fake answers with, changed between calls.
    private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    // MARK: Coming back offline keeps what had loaded

    func testNightsTogetherAreNeverSaidToBeNoneBeforeTheyLoad() async {
        let answer = Box<[String]?>(nil)
        let model = TogetherLineModel(fetchIds: { _, _ in
            guard let ids = answer.value else { throw Offline() }
            return ids
        }, fetchBriefs: { _ in [] })
        XCTAssertEqual(model.status, .loading)
        await model.load(me: me, friend: sam, name: "Sam")
        XCTAssertEqual(model.status, .failed, "not \"No nights together yet\"")

        answer.value = ["n1", "n2"]
        await model.load(me: me, friend: sam, name: "Sam")
        XCTAssertEqual(model.status, .ready)
        XCTAssertEqual(model.nightIds, ["n1", "n2"])

        answer.value = nil
        await model.load(me: me, friend: sam, name: "Sam")
        XCTAssertEqual(model.status, .ready)
        XCTAssertEqual(model.nightIds, ["n1", "n2"], "offline later: they stay")
    }

    func testTheCircleStaysWhenALaterLoadFails() async {
        let fails = Box(false)
        let member = CircleMember(userId: sam, username: "sam", displayName: "Sam", avatarUrl: nil,
                                  nightsTogether: 3, weight: 3, lastNightAt: nil, isMutual: false)
        let model = CircleModel(userId: me, fetch: { [me] _ in
            if fails.value { throw Offline() }
            return CirclePayload(userId: me, members: [member], edges: [], privateCount: 0)
        })
        await model.load()
        XCTAssertEqual(model.circle.members.map(\.userId), [sam])
        fails.value = true
        await model.load()
        XCTAssertEqual(model.circle.members.map(\.userId), [sam])
    }

    func testPeopleInCommonStayWhenALaterLoadFails() async {
        let fails = Box(false)
        let ava = "0de00000-0000-4000-8000-0000000000a2"
        let model = MutualsModel(fetch: { owner in
            if fails.value { throw Offline() }
            return ProfileMutuals(userId: owner, people: [MutualPerson(userId: ava, username: "ava", nightsWithYou: 2, nightsWithThem: 3)],
                                  total: 1)
        })
        await model.load(me: me, owner: sam)
        XCTAssertEqual(model.people.map(\.userId), [ava])
        fails.value = true
        await model.load(me: me, owner: sam)
        XCTAssertEqual(model.people.map(\.userId), [ava])
    }

    func testWhoYouFollowStaysWhenALaterLoadFails() async {
        let fails = Box(false)
        let friend = OwnLorePerson(userId: sam, username: "sam", displayName: "Sam", avatarUrl: nil,
                                   nightsTogether: 0, iFollow: true)
        let model = OwnPeopleModel(userId: me, fetchOwn: { [me] in OwnPeople(userId: me, lore: [], notOnLore: []) },
                                   fetchCircle: { _ in nil },
                                   fetchFollows: {
                                       if fails.value { throw Offline() }
                                       return [friend]
                                   },
                                   hidden: { [] })
        await model.load()
        let before = model.shown
        fails.value = true
        await model.load()
        XCTAssertEqual(model.shown, before)
        XCTAssertNotEqual(model.shown, model.sections, "the friend with no nights is still in it")
    }

    // MARK: An answer asked for before a change doesn't undo it

    func testAHallOfFameListAskedForBeforeAMarkDoesntTakeItOff() async {
        let night = "0de00000-0000-4000-8000-0000000000b1"
        let store = HallOfFameStore(defaults: defaults)
        store.currentUser = { [me] in me }
        store.write = { _, _ in .saved }
        // The night goes in while the list is on its way, and saves: the list doesn't have it.
        store.fetch = { [weak store] in
            await store?.mark(nightId: night, day: "2026-12-18")
            return []
        }
        await store.load()
        XCTAssertTrue(store.isMarked(night))

        store.fetch = { [HallOfFameMark(nightId: night, day: "2026-12-18")] }
        await store.load()
        XCTAssertTrue(store.isMarked(night))
    }

    private func place(_ id: String, _ name: String) -> SBWantToTry {
        SBWantToTry(id: id, userId: me, placeName: name, placeId: nil, lat: nil, lng: nil, note: nil,
                    sourceNightId: nil, createdAt: "2026-12-01T10:00:00Z", doneAt: nil)
    }

    func testAWantToTryListAskedForBeforeAnAddIsAskedForAgain() async {
        let model = WantToTryModel()
        let old = place("p1", "Dante"), added = place("p2", "Lilia")
        let asks = Box(0)
        model.fetch = { [weak model] in
            asks.value += 1
            if asks.value == 1 {
                await model?.upsert(added)
                return [old]
            }
            return [added, old]
        }
        await model.refresh()
        XCTAssertEqual(asks.value, 2)
        XCTAssertEqual(model.items.map(\.id), ["p2", "p1"])
        XCTAssertFalse(model.loading)
    }

    func testFlippingAutomaticLinksWhileTheyLoadSticks() async {
        let model = Box<AutoLinkNightsModel?>(nil)
        let auto = AutoLinkNightsModel(defaults: defaults, userId: { [me] in me },
                                       fetch: { _ in
                                           // Switched off while the old value is on its way.
                                           await model.value?.set(false)
                                           return true
                                       },
                                       write: { $1 })
        model.value = auto
        await auto.load()
        XCTAssertFalse(auto.isOn)
        model.value = nil
    }

    func testAWebTierForTheLastAccountIsDropped() async {
        let you = "77777777-7777-4777-8777-777777777777"
        let store = Box<WebTierStore?>(nil)
        let first = Box(true)
        let tiers = WebTierStore(defaults: defaults, fetchThresholds: { .standard }, fetchSeen: {
            guard first.value else { return nil }
            first.value = false
            // The account is switched while the first one's mark is on its way.
            await store.value?.load(userId: you)
            return 4
        }, saveSeen: { _ in true })
        store.value = tiers
        await tiers.load(userId: me)
        XCTAssertNil(tiers.seen, "the second account hasn't seen any")
        XCTAssertNil(tiers.localSeen(me))
        store.value = nil
    }

    // MARK: Activity's pages

    private func event(_ id: String, _ at: TimeInterval) -> ActivityEvent {
        ActivityEvent(id: id, kind: .like, createdAt: Date(timeIntervalSince1970: at), actorId: "u-nia",
                      actorUsername: "nia", nightId: "n1", nightTitle: "Late set")
    }

    func testAPageWithNothingToShowGoesStraightOnToTheNext() async {
        let full = ActivityInbox.pageSize
        let model = ActivityModel()
        let asked = Box<[Date?]>([])
        let pages = [
            ActivityPage(events: [event("a", 900)], serverCount: full, oldest: Date(timeIntervalSince1970: 800)),
            // All of it from people you've blocked, or kinds this build doesn't know.
            ActivityPage(events: [], serverCount: full, oldest: Date(timeIntervalSince1970: 700)),
            ActivityPage(events: [event("b", 600)], serverCount: 1),
        ]
        model.fetch = { before in
            asked.value.append(before)
            return pages[min(asked.value.count, pages.count) - 1]
        }
        await model.refresh()
        XCTAssertTrue(model.hasMore)
        await model.loadMore()
        XCTAssertEqual(model.events.map(\.id), ["a", "b"])
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(asked.value, [nil, Date(timeIntervalSince1970: 800), Date(timeIntervalSince1970: 700)])
    }

    // MARK: Place search

    private final class QuietCompleter: PlaceCompleting {
        var queryFragment: String = ""
    }

    func testAPlaceSearchThatFailedAndFoundNothingSaysSo() {
        let searcher = VenueSearcher(completer: QuietCompleter())
        searcher.update(query: "Tartine")
        let shown = PlaceResult(name: "Tartine", category: .other, tag: nil, area: nil, price: nil, completion: nil)
        searcher.showSpots([shown])
        searcher.suggestionsDidFail()
        XCTAssertFalse(searcher.hasError, "the map search has a place")
        searcher.showSpots([])
        XCTAssertTrue(searcher.hasError)
        searcher.showSuggestions([])
        searcher.update(query: "Dante")
        XCTAssertFalse(searcher.hasError)
    }

    // MARK: Import

    func testPhotosAnImportCouldntReadAreCounted() {
        let dante = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7288, longitude: -74.0018)
        let stop = MatchedStop(id: "s1", place: dante, alternatives: [], arrivedAt: Date(timeIntervalSince1970: 1_796_432_400),
                               photoCount: 3, eventTitle: nil, photoIds: ["p1", "p2", "p3"])
        let card = ImportCard(date: "2026-12-05", stops: [stop])
        XCTAssertEqual(card.addedPhotoCount, 3)
        XCTAssertEqual(card.missedPhotoCount(in: ["s1": [UIImage()]]), 2)
        XCTAssertEqual(card.missedPhotoCount(in: ["s1": [UIImage(), UIImage(), UIImage()]]), 0)
        XCTAssertEqual(card.missedPhotoCount(in: [:]), 3)
    }

    private struct StuckImages: ImportPhotoImages {
        func thumbnail(_ id: String) async -> UIImage? { nil }
        func image(_ id: String) async -> UIImage? {
            guard id != "here" else { return UIImage() }
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            return nil
        }
    }

    /// Keep waited for every photo, however long iCloud took. The ones left are counted and said.
    func testPhotosThatDontArriveNeverHoldUpAKeptNight() async {
        let dante = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7288, longitude: -74.0018)
        let stop = MatchedStop(id: "s1", place: dante, alternatives: [], arrivedAt: Date(timeIntervalSince1970: 1_796_432_400),
                               photoCount: 3, eventTitle: nil, photoIds: ["here", "away1", "away2"])
        let card = ImportCard(date: "2026-12-05", stops: [stop])
        let photos = await card.loadAddedPhotos(from: StuckImages(), within: 0.5)
        XCTAssertEqual(photos.mapValues(\.count), ["s1": 1])
        XCTAssertEqual(card.missedPhotoCount(in: photos), 2)
    }

    // MARK: A library longer than one answer from the server

    func testNightsPastTheFirstThousandLoadToo() async throws {
        let session = TestSession.signedIn(me)
        defer { StubNetwork.stop(); session.end() }
        func row(_ i: Int) -> String {
            #"{"id":"\#(String(format: "00000000-0000-4000-8000-%012d", i))","user_id":"\#(me)","title":"Night \#(i)","person":"","date":"2026-01-01","created_at":"2026-01-01T00:00:00Z","stops":[]}"#
        }
        let first = "[" + (0..<1000).map(row).joined(separator: ",") + "]"
        // The last of the first page again (a night was deleted meanwhile), and one more.
        let second = "[" + [row(999), row(1000)].joined(separator: ",") + "]"
        StubNetwork.start { rq in
            guard rq.url?.path == "/rest/v1/nights" else { return (404, "{}") }
            return (200, StubNetwork.query(rq)["offset"] == "1000" ? second : first)
        }
        let library = try await SupabaseAPI.shared.fetchMyLibrary()
        XCTAssertEqual(library.db.evenings.count, 1001)
    }
}
