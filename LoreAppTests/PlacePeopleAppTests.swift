import XCTest
import LoreCore
@testable import LoreApp

/// Who was at which place of your night (`LaunchFlags.peopleAtPlaces`): kept on the phone until the server has
/// it, never "nobody" when it isn't known, and a linked night of a friend's is never touched.
/// `SupabaseAPI` runs on `StubNetwork`; the outbox is in a temporary folder.
@MainActor
final class PlacePeopleAppTests: XCTestCase {
    private var session: TestSession!
    private var folder: URL!
    private var store: NightOutbox!
    private let me = "77777777-7777-4777-8777-7777777777e1"
    private let night = "11111111-1111-4111-8111-1111111111e1"
    private let josNight = "11111111-1111-4111-8111-1111111111e2"
    private let dante = "44444444-4444-4444-8444-4444444444e1"
    private let smalls = "44444444-4444-4444-8444-4444444444e2"
    private let sam = SBFriend(id: "55555555-5555-4555-8555-5555555555e1", username: "sam.k", displayName: "Sam Kim", avatarUrl: nil)
    private let ava = SBFriend(id: "55555555-5555-4555-8555-5555555555e2", username: "ava", displayName: "Ava Cole", avatarUrl: nil)
    private let jo = SBFriend(id: "55555555-5555-4555-8555-5555555555e3", username: "jo", displayName: "Jo Park", avatarUrl: nil)

    override func setUp() async throws {
        session = .signedIn(me, access: "access", refresh: "refresh")
        OwnNightVisibility.shared.setForTesting([:])
        StubNetwork.start { _ in (200, "[]") }
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PlacePeopleAppTests-\(UUID().uuidString)", isDirectory: true)
        store = NightOutbox(root: folder)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        OwnNightVisibility.shared.setForTesting([:])
        _ = NightTagQueue.shared.take(nightId: night)
        _ = NightTagQueue.shared.takeLeft(nightId: night)
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private func launch(_ service: FakeOverlapService) -> AppModel {
        var db = emptyDatabase()
        db.items[dante] = Venue(id: dante, name: "Dante", category: .drinks, eveningId: night, bucket: .loved, timeMinutes: 1200)
        db.items[smalls] = Venue(id: smalls, name: "Smalls", category: .drinks, eveningId: night, bucket: .loved, timeMinutes: 1320)
        db.catRanks[.drinks] = [dante, smalls]
        db.evenings[night] = Evening(id: night, title: "Saturday", person: "", date: "2026-12-19", stopIds: [dante, smalls])
        db.eveningRank = [night]
        db.eveningBucket = [night: .fine]
        let m = AppModel(outbox: store)
        m.overlapService = service
        m.finishLoad(MyLibrary(db: db, rankingColumnsAvailable: true), editsAtStart: 0)
        return m
    }

    private func read(_ tags: (SBFriend, String?)...) -> NightTagFetch {
        .loaded([night: tags.map { NightTag(friend: $0.0, stopId: $0.1) }])
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(20)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    private func ids(_ friends: SBFriend...) -> Set<String> { Set(friends.map(\.id)) }

    // MARK: On the phone

    func testAChangeShowsAtOnceAndIsSentOnce() async {
        let service = FakeOverlapService(), m = launch(service), fetch = read((sam, nil), (ava, nil))
        XCTAssertEqual(m.nightPlaces(night, fetch: fetch)?.there, [dante: ids(sam, ava), smalls: ids(sam, ava)])
        m.setPeople(at: [dante: ids(ava)], nightId: night, fetch: fetch)
        XCTAssertEqual(m.nightPlaces(night, fetch: fetch)?.there, [dante: ids(ava), smalls: ids(sam, ava)])
        await m.peopleWritesDoneForTesting()
        XCTAssertEqual(service.placeWrites, [[OutboxStopPeople(stopId: dante, userIds: [ava.id])]], "the other place isn't sent")
        m.setPeople(at: [dante: ids(ava)], nightId: night, fetch: fetch)
        await m.peopleWritesDoneForTesting()
        XCTAssertEqual(service.placeWrites.count, 1, "nothing changed")
        XCTAssertEqual(Set(m.friendsOn(night, fetch: fetch).map(\.id)), ids(sam, ava), "nobody left the night")
    }

    /// Lost on the way: it's still what the phone shows after Lore is closed, and it goes again.
    func testALostChangeIsKeptAndGoesAgain() async {
        let down = FakeOverlapService()
        down.failPlaceWrites = true
        let first = launch(down), fetch = read((sam, nil), (ava, nil))
        first.setPeople(at: [dante: []], nightId: night, fetch: fetch)
        await first.peopleWritesDoneForTesting()
        XCTAssertEqual(store.night(night, ownerId: me)?.stopPeople, [OutboxStopPeople(stopId: dante, userIds: [])])

        let up = FakeOverlapService(), second = launch(up)
        XCTAssertEqual(second.nightPlaces(night, fetch: fetch)?.there[dante], [], "before it's sent")
        await second.serverWritesDone()
        await waitUntil { up.placeWrites.first?.first == OutboxStopPeople(stopId: dante, userIds: []) }
    }

    /// Somewhere new is sent before somewhere they no longer are, or the server takes them off the night between.
    func testMovingSomeoneSendsWhereTheyAreFirst() async {
        let service = FakeOverlapService(), m = launch(service), fetch = read((sam, dante), (ava, nil))
        m.setPeople(at: [dante: ids(ava), smalls: ids(sam, ava)], nightId: night, fetch: fetch)
        await m.peopleWritesDoneForTesting()
        XCTAssertEqual(service.placeWrites.first?.map(\.stopId), [smalls, dante])
    }

    func testNotKnownIsNeverNobody() {
        let m = launch(FakeOverlapService())
        XCTAssertNil(m.nightPlaces(night, fetch: .idle))
        m.setPeople(at: [dante: []], nightId: night, fetch: .idle)
        XCTAssertNil(store.night(night, ownerId: me), "nothing to send")
    }

    func testNothingToChooseOnOnlyMeOrAlone() {
        let m = launch(FakeOverlapService())
        XCTAssertNil(m.nightPlaces(night, fetch: read()), "nobody on Lore")
        OwnNightVisibility.shared.setForTesting([night: true])
        XCTAssertNil(m.nightPlaces(night, fetch: read((sam, nil))))
    }

    func testSomeoneAddedToTheNightIsEverywhere() async {
        let m = launch(FakeOverlapService()), fetch = read((sam, nil))
        m.setPeople(at: [dante: []], nightId: night, fetch: fetch)
        _ = m.addPeople(nightId: night, person: "", friends: [ava])
        XCTAssertEqual(m.nightPlaces(night, fetch: fetch)?.there, [dante: ids(ava), smalls: ids(sam, ava)])
        await m.peopleWritesDoneForTesting()
    }

    /// Sam was only at Dante, and Dante comes off the night: he's still on it.
    func testTakingAPlaceOffKeepsItsPeopleOnTheNight() async {
        let service = FakeOverlapService(), m = launch(service), fetch = read((sam, dante), (ava, nil))
        let was = m.whoWasAt(night, fetch: fetch)
        m.db.evenings[night]?.stopIds = [smalls]
        m.keepOnNight(night, was: was, fetch: fetch)
        await m.peopleWritesDoneForTesting()
        XCTAssertEqual(service.placeWrites.last?.map(\.stopId), [smalls])
        XCTAssertEqual(service.placeWrites.last.map { Set($0[0].userIds) }, ids(sam, ava))
    }

    // MARK: With Jo's night linked

    private var linked: SharedNightDisplay {
        OverlapNight(nightId: night, title: "", date: "2026-12-19", ownerId: me,
                     people: [OverlapPerson(id: me, name: "Riley", isMe: true), OverlapPerson(id: jo.id, name: "Jo Park"),
                              OverlapPerson(id: sam.id, name: "Sam Kim", hasOwnNight: false)],
                     stops: [OverlapStop(id: dante, name: "Dante", peopleIds: [me, jo.id, sam.id], isOnMyNight: true, myStopId: dante),
                             OverlapStop(id: smalls, name: "Smalls", peopleIds: [me, sam.id], isOnMyNight: true, myStopId: smalls),
                             OverlapStop(id: "x", name: "Employees Only", peopleIds: [jo.id])]).display(for: me)
    }
    private var said: [PlaceSaid] { [PlaceSaid(stopId: dante, who: jo.id, night: jo.id)] }

    func testPuttingAFriendFromALinkedNightAtYourPlace() async throws {
        let service = FakeOverlapService(), m = launch(service), fetch = read((sam, nil))
        let places = try XCTUnwrap(m.nightPlaces(night, fetch: fetch, linked: linked, said: said))
        XCTAssertEqual(places.there, [dante: ids(sam, jo), smalls: ids(sam)])
        var now = places.there
        now[smalls]?.insert(jo.id)
        m.setPeople(at: places.toSave(now), nightId: night, fetch: fetch, adding: places.people)
        await m.peopleWritesDoneForTesting()
        XCTAssertEqual(service.placeWrites.first?.map(\.stopId), [smalls])
        let after = try XCTUnwrap(m.nightPlaces(night, fetch: fetch, linked: linked, said: said))
        XCTAssertEqual(after.there, now)
        XCTAssertEqual(after.route(linked).stops.map { Set($0.peopleIds) }, [[me, jo.id, sam.id], [me, jo.id, sam.id], [jo.id]])
        XCTAssertTrue(m.friendsOn(night, fetch: fetch).contains { $0.id == jo.id })
    }

    func testThePageWaitsToHearWhatFriendsNightsSay() async {
        let service = FakeOverlapService(nights: [])
        let model = SharedNightModel(service: service)
        XCTAssertFalse(model.isReady)
        await model.load(nightId: night, meId: me, flag: true)
        XCTAssertTrue(model.isReady)
        XCTAssertNil(model.display)
    }

    // MARK: What's sent

    /// Dante is linked to Jo's night. `set_stop_people` would take the two apart, or tag Jo: only Sam's tags change.
    func testAtALinkedPlaceOnlyYourTagsChange() async throws {
        let night = night, dante = dante, smalls = smalls, josNight = josNight, jo = jo.id, sam = sam.id
        StubNetwork.start { rq in
            let q = StubNetwork.query(rq)
            guard rq.httpMethod == "GET" || rq.httpMethod == nil else { return (201, "[]") }
            switch rq.url?.path {
            case "/rest/v1/stops" where q["linked_group_id"] == "not.is.null":
                return (200, #"[{"id":"\#(dante)","night_id":"\#(night)","linked_group_id":"g1"}]"#)
            case "/rest/v1/stops" where q["linked_group_id"] != nil:
                return (200, #"[{"id":"s9","night_id":"\#(josNight)","linked_group_id":"g1","nights":{"user_id":"\#(jo)"}}]"#)
            case "/rest/v1/stops":
                return (200, #"[{"id":"\#(dante)","night_id":"\#(night)","name":"Dante","sort_order":0},{"id":"\#(smalls)","night_id":"\#(night)","name":"Smalls","sort_order":1}]"#)
            case "/rest/v1/night_tags" where q["night_id"]?.contains(night) == true:
                return (200, #"[{"night_id":"\#(night)","stop_id":null,"tagged_user_id":"\#(sam)","tagged":{"id":"\#(sam)","username":"sam.k","display_name":"Sam Kim","avatar_url":null}}]"#)
            default:
                return (200, "[]")
            }
        }
        let live = LiveOverlapService()
        let said = try await live.placesOthersSay(nightId: night)
        XCTAssertEqual(said, [PlaceSaid(stopId: dante, who: jo, night: jo)])

        try await live.setStopPeople(nightId: night, people: [OutboxStopPeople(stopId: dante, userIds: [])], order: [dante, smalls])
        XCTAssertFalse(StubNetwork.requests.contains { $0.path.hasSuffix("set_stop_people") })
        let added = StubNetwork.requests.filter { $0.method == "POST" && $0.path == "/rest/v1/night_tags" }
        let rows = added.flatMap { ($0.json as? [[String: Any]]) ?? [] }
        XCTAssertEqual(rows.map { $0["stop_id"] as? String }, [smalls])
        XCTAssertEqual(rows.map { $0["tagged_user_id"] as? String }, [sam])
        let removed = StubNetwork.requests.filter { $0.method == "DELETE" }
        XCTAssertEqual(removed.map { $0.query["stop_id"] }, ["eq.\(dante)"])

        // Smalls isn't linked: one call, as before.
        try await live.setStopPeople(nightId: night, people: [OutboxStopPeople(stopId: smalls, userIds: [sam])], order: [dante, smalls])
        XCTAssertEqual(StubNetwork.requests.filter { $0.path.hasSuffix("set_stop_people") }.count, 1)
    }

    // MARK: While adding a night

    func testAddingANightSendsPlacesOnlyWhenTheyDiffer() {
        var stops = [StopDraft(tmpId: "a", name: "Dante", category: .drinks, timeMinutes: 1200), StopDraft(tmpId: "b", name: "Smalls", category: .drinks, timeMinutes: 1320)]
        XCTAssertTrue(stops.peopleWrites(tagged: [sam, ava]).isEmpty, "everyone everywhere is the night's own tags")
        stops[0].notHere = [sam.id]
        XCTAssertEqual(stops.peopleWrites(tagged: [sam, ava]).map { Set($0.userIds) }, [ids(ava), ids(sam, ava)])
        // The times swap, so the order does: the people stay with the place.
        stops[0].timeMinutes = 1380
        XCTAssertEqual(stops.peopleWrites(tagged: [sam, ava]).map { Set($0.userIds) }, [ids(sam, ava), ids(ava)])
        // Smalls comes off: Sam is at the one left.
        stops.remove(at: 1)
        XCTAssertEqual(stops.placePeople(tagged: [sam, ava])[stops[0].tmpId], ids(sam, ava))
    }
}
