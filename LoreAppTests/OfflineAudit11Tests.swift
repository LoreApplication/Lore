import UIKit
import XCTest
import LoreCore
@testable import LoreApp

/// Offline audit of 1.1 (CB-212): what a dropped connection still lost or left waiting after a night
/// was on the server. `SupabaseAPI` runs on `StubNetwork`; the outbox is in a temporary folder.
@MainActor
final class OfflineAudit11Tests: XCTestCase {
    private var session: TestSession!
    private var folder: URL!
    private var store: NightOutbox!
    private let me = "77777777-7777-4777-8777-7777777777d1"
    /// Logged on another day, so nothing about it is known from this run.
    private let old = "11111111-1111-4111-8111-1111111111d1"
    private let stop1 = "44444444-4444-4444-8444-4444444444d1"
    private let stop2 = "44444444-4444-4444-8444-4444444444d2"
    private let friend = "55555555-5555-4555-8555-5555555555d1"
    private var sam: SBFriend { SBFriend(id: friend, username: "sam.k", displayName: "Sam", avatarUrl: nil) }

    override func setUp() async throws {
        session = .signedIn(me, access: "access", refresh: "refresh")
        StubNetwork.start { _ in (200, "[]") }
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("OfflineAudit11Tests-\(UUID().uuidString)", isDirectory: true)
        store = NightOutbox(root: folder)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        _ = NightTagQueue.shared.take(nightId: old)
        _ = NightTagQueue.shared.takeLeft(nightId: old)
        StopPhotoUploads.shared.discard(nightId: old)
        UserDefaults.standard.removeObject(forKey: "lore.deletedNightFiles.\(me)")
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    /// A launch with your nights loaded: one older night with two stops.
    private func launch(service: FakeOverlapService? = nil) -> AppModel {
        var db = emptyDatabase()
        db.items[stop1] = Venue(id: stop1, name: "Dante", category: .drinks, eveningId: old, bucket: .loved, timeMinutes: 1200)
        db.items[stop2] = Venue(id: stop2, name: "Smalls", category: .drinks, eveningId: old, bucket: .loved, timeMinutes: 1320)
        db.catRanks[.drinks] = [stop1, stop2]
        db.evenings[old] = Evening(id: old, title: "Older night", person: "", date: "2026-12-01", stopIds: [stop1, stop2])
        db.eveningRank = [old]
        db.eveningBucket = [old: .fine]
        let m = AppModel(outbox: store)
        if let service { m.overlapService = service }
        m.finishLoad(MyLibrary(db: db, rankingColumnsAvailable: true), editsAtStart: 0)
        return m
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    private func sent(_ method: String, _ path: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.method == method && $0.path == path }
    }

    private var kept: OutboxNight? { store.night(old, ownerId: me) }

    // MARK: "Who was there?" on an older night

    /// The name saved and the friend's tag didn't: the tag was dropped, so the night kept Sam's name
    /// and never reached Sam. It stays on the phone and goes again on its own, once.
    func testAFriendTaggedOnAnOlderNightGoesAgainWhenTheTagDoesntSave() async throws {
        let lock = NSLock()
        var fails = 1
        StubNetwork.start { rq in
            guard rq.httpMethod == "POST", rq.url?.path == "/rest/v1/night_tags" else { return (200, "[]") }
            return lock.withLock { () -> (Int, String) in
                if fails > 0 { fails -= 1; return (-2, "") }
                return (201, "")
            }
        }
        let m = launch()
        m.addPeople(nightId: old, person: "Sam", friends: [sam])
        await m.peopleWritesDoneForTesting()
        XCTAssertEqual(sent("POST", "/rest/v1/night_tags").count, 1)
        XCTAssertEqual(kept?.tags, [OutboxTag(taggedUserId: friend, stopId: nil)])
        XCTAssertEqual(kept?.unsentEdits, 0, "the name landed")
        XCTAssertTrue(m.unsavedNights.isEmpty)

        // Lore is closed. The next run sends it.
        let next = launch()
        await next.serverWritesDone()
        await waitUntil { sent("POST", "/rest/v1/night_tags").count == 2 && kept == nil }
        XCTAssertTrue(sent("POST", "/rest/v1/nights").isEmpty, "never made again: it may be deleted elsewhere")
    }

    /// Lore closed while the save is still out: the name and the friend are both on the phone by then.
    func testTheNameAndTheFriendAreOnThePhoneBeforeTheyAreSent() async throws {
        let store = store!, old = old, me = me
        let lock = NSLock()
        var whenSent: [OutboxNight?] = []
        StubNetwork.start { rq in
            if rq.httpMethod == "PATCH", rq.url?.path == "/rest/v1/nights" {
                lock.withLock { whenSent.append(store.night(old, ownerId: me)) }
            }
            return (200, "[]")
        }
        let m = launch()
        m.addPeople(nightId: old, person: "Sam", friends: [sam])
        await m.peopleWritesDoneForTesting()
        let first = try XCTUnwrap(lock.withLock { whenSent.first } ?? nil, "kept before it was sent")
        XCTAssertEqual(first.evening.person, "Sam")
        XCTAssertEqual(first.unsentEdits, 1)
        XCTAssertEqual(first.tags, [OutboxTag(taggedUserId: friend, stopId: nil)])
        // All of it landed: nothing is left to send.
        XCTAssertNil(kept)
        XCTAssertEqual(sent("POST", "/rest/v1/night_tags").count, 1)
        XCTAssertNil(m.syncMessage)
    }

    /// Swapping one friend for another with no connection: both halves wait, and both go.
    func testSwappingAFriendOfflineKeepsBothHalves() async throws {
        let m = launch()
        let first = m.addPeople(nightId: old, person: "Sam", friends: [sam])
        await m.peopleWritesDoneForTesting()

        StubNetwork.start { _ in (-2, "") }
        let ava = SBFriend(id: "55555555-5555-4555-8555-5555555555d2", username: "ava", displayName: "Ava", avatarUrl: nil)
        m.addPeople(nightId: old, person: "Ava", friends: [ava], replacing: first)
        await m.peopleWritesDoneForTesting()
        XCTAssertEqual(kept?.tags, [OutboxTag(taggedUserId: ava.id, stopId: nil)])
        XCTAssertEqual(kept?.untags, [friend])
        XCTAssertEqual(kept?.unsentEdits, 1)

        StubNetwork.start { _ in (200, "[]") }
        m.connectionCameBack()
        await m.serverWritesDone()
        await waitUntil { kept == nil }
        XCTAssertEqual(sent("POST", "/rest/v1/night_tags").count, 1)
        XCTAssertEqual(sent("DELETE", "/rest/v1/night_tags").count, 1)
        XCTAssertFalse(sent("PATCH", "/rest/v1/nights").isEmpty)
    }

    // MARK: Who was at each stop

    /// The night was on the server already and `set_stop_people` failed: the banner said so and the
    /// list was gone. It is kept, and goes again on its own.
    func testWhoWasAtEachStopGoesAgainWhenItDoesntSave() async throws {
        let service = FakeOverlapService()
        service.missingFunctions = true
        let m = launch(service: service)
        let writes = [StopPeopleWrite(sortOrder: 0, userIds: [friend]), StopPeopleWrite(sortOrder: 1, userIds: [])]
        m.setStopPeople(nightId: old, writes: writes)
        XCTAssertEqual(kept?.stopPeople.map(\.stopId), [stop1, stop2], "on the phone before it is sent")
        await m.peopleWritesDoneForTesting()
        XCTAssertEqual(kept?.attempts, 1)
        XCTAssertNil(service.stopPeople[old])

        service.missingFunctions = false
        m.connectionCameBack()
        await m.serverWritesDone()
        await waitUntil { service.stopPeople[old] == writes && kept == nil }
        XCTAssertTrue(sent("POST", "/rest/v1/nights").isEmpty)
    }

    func testWhoWasAtEachStopLeavesNothingOnThePhoneOnceSaved() async {
        let service = FakeOverlapService()
        let m = launch(service: service)
        let writes = [StopPeopleWrite(sortOrder: 0, userIds: [friend])]
        m.setStopPeople(nightId: old, writes: writes)
        await m.peopleWritesDoneForTesting()
        XCTAssertEqual(service.stopPeople[old], writes)
        XCTAssertNil(kept)
        XCTAssertNil(m.syncMessage)
    }

    // MARK: Stop photos

    /// Tried offline on opening Lore, then the connection comes back inside the shortest wait
    /// between tries: that turn was skipped with nothing set for later, so the photos sat there until
    /// Lore was opened again.
    func testStopPhotosGoOnceTheWaitIsOverWhenTheConnectionIsBackEarly() async throws {
        let lock = NSLock()
        var offline = true
        StubNetwork.start { rq in
            guard rq.url?.path.hasPrefix("/storage/v1/object/night-photos/") == true
                    || rq.url?.path == "/rest/v1/night_photos" else { return (200, "[]") }
            if lock.withLock({ offline }) { return (-2, "") }
            return rq.httpMethod == "GET" ? (200, "[]") : (201, "{}")
        }
        let m = launch()
        m.retriesOnItsOwn = true
        m.stopPhotoRetryGap = 1
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: stop1, stopName: "Dante", sortOrder: 0, stopId: stop1,
                                                      jpegs: [Data([0xFF, 0xD8, 0xFF, 0xD9])])], nightId: old)
        StopPhotoUploads.shared.fail(StopPhotoUploads.shared.pending(for: old), reason: "No connection.")
        m.retryUnsavedNightsQuietly()
        await waitUntil { !StopPhotoUploads.shared.isBusy(old) }
        let tries = sent("POST", "/storage/v1/object/night-photos/\(me)/\(old)/\(stop1)/\(StopPhotoUploads.shared.pending(for: old)[0].id).jpg").count
        XCTAssertEqual(tries, 1)

        lock.withLock { offline = false }
        m.connectionCameBack()
        m.connectionCameBack()
        XCTAssertFalse(StopPhotoUploads.shared.isBusy(old), "not before its wait is over")
        await waitUntil { StopPhotoUploads.shared.pending(for: old).isEmpty }
        XCTAssertEqual(sent("POST", "/rest/v1/night_photos").count, 1, "once, however often it came back")
    }

    // MARK: A night deleted with no connection

    /// Its save may have landed with the reply lost, so friends can still see it. It was only asked
    /// about again the next time Lore was opened from scratch.
    func testANightDeletedOfflineIsTakenOffTheServerWhenTheConnectionIsBack() async {
        let m = launch()
        SupabaseAPI.shared.deleteNightLater(id: old)
        m.connectionCameBack()
        await m.serverWritesDone()
        XCTAssertEqual(sent("POST", "/rest/v1/rpc/delete_night").count, 1)
        m.connectionCameBack()
        await m.serverWritesDone()
        XCTAssertEqual(sent("POST", "/rest/v1/rpc/delete_night").count, 1, "once it is gone, never again")
    }

    // MARK: Plans

    /// The plan was saved, its answer was lost, and so was the look for it straight after. Tapping Send
    /// again made a second plan with a second link.
    func testSendingAPlanAgainNeverMakesASecondOne() async throws {
        let token = "0123456789abcdef0123456789abcdef", me = me
        var draft = PlanDraft(startsAt: Date(timeIntervalSince1970: 1_798_675_200))
        draft.name = "One before New Year's"
        draft.add(InviteStop(name: "Dante", latitude: 40.7, longitude: -74, category: .drinks))
        let sentDraft = draft
        var made = 0, offline = true
        let source = WeekPlansSource(sent: {
            if offline { throw URLError(.timedOut) }
            return made == 0 ? [] : [SentPlan(id: "p", ownerId: me, title: "One before New Year's", startsAt: sentDraft.startsAt,
                                              expiresAt: .distantFuture, stops: ["Dante"], joiners: [], shareToken: token,
                                              places: sentDraft.stops.map(\.place))]
        }, joined: { [] }, remove: { _, _ in }, leave: { _ in }, cancel: { _ in }, isLive: { true }, save: { _, _ in
            made += 1
            if offline { throw URLError(.networkConnectionLost) }
            return PlanInvite(id: "p\(made)", token: token, title: "", startsAt: sentDraft.startsAt, stops: [], look: sentDraft.look, isMine: true)
        })
        let plans = WeekPlans(source: source)
        for _ in 0..<2 {
            do {
                _ = try await plans.save(draft)
                XCTFail("it can't be known yet")
            } catch {
                XCTAssertEqual((error as? PlanProblem)?.line, PlanInviteCopy.sendFailed)
            }
        }
        XCTAssertEqual(made, 1, "not sent again before looking for the first one")
        offline = false
        let found = try await plans.save(draft)
        XCTAssertEqual(found.id, "p")
        XCTAssertEqual(made, 1)
        // Settled: another plan goes straight out.
        _ = try await plans.save(draft)
        XCTAssertEqual(made, 2)
    }

    // MARK: An account that changes while a write is out

    /// The photo was on its way when the account changed: its address was saved on the next account.
    /// Save waits for the photo, then sent the last account's name the same way.
    func testAProfileChangeStillOutNeverLandsOnTheNextAccount() async {
        let session = session!, next = "88888888-8888-4888-8888-8888888888d1", me = me
        // Hold the upload until Save has started, however fast the stub answers.
        let gate = DispatchSemaphore(value: 0)
        let arrived = expectation(description: "avatar upload started")
        arrived.assertForOverFulfill = false
        defer { gate.signal() }
        StubNetwork.start { rq in
            if rq.url?.path.hasPrefix("/storage/v1/object/avatars/") == true {
                session.signIn(next)
                arrived.fulfill()
                _ = gate.wait(timeout: .now() + 10)
            }
            if rq.httpMethod == "GET", rq.url?.path == "/rest/v1/users" {
                return (200, #"[{"id":"\#(me)","username":"riley","display_name":"Riley","bio":"","taste_tags":[]}]"#)
            }
            return (200, "[]")
        }
        let profile = ProfileModel()
        await profile.load()
        XCTAssertTrue(profile.loaded)
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        let change = Task { await profile.changeAvatar(photo) }
        await fulfillment(of: [arrived], timeout: 10)
        XCTAssertTrue(profile.isChangingAvatar)
        var started = false
        let saving = Task { () -> String? in
            started = true
            return await profile.save()
        }
        while !started { await Task.yield() }
        gate.signal()
        let whileOut = await saving.value
        await change.value
        XCTAssertEqual(SupabaseAPI.shared.userId, next)
        XCTAssertEqual(whileOut, ProfileModel.notLoadedMessage)
        // Save tapped once the account has changed, too.
        let after = await profile.save()
        XCTAssertEqual(after, ProfileModel.notLoadedMessage)
        XCTAssertEqual(sent("PATCH", "/rest/v1/users").map(\.query), [])
    }

    /// "You" on someone's profile showed the last account's photo until your own profile loaded:
    /// offline, for as long as that lasted.
    func testTheLastAccountsPhotoIsNeverYours() {
        let before = MyNightsSnapshot.shared.avatarURL
        defer { MyNightsSnapshot.shared.avatarURL = before }
        MyNightsSnapshot.shared.avatarURL = "https://example.invalid/riley.jpg"
        XCTAssertEqual(MyNightsSnapshot.shared.avatarURL, "https://example.invalid/riley.jpg")
        session.signIn("88888888-8888-4888-8888-8888888888d1")
        XCTAssertNil(MyNightsSnapshot.shared.avatarURL)
    }

    // MARK: Half an answer

    /// One read that failed was taken for a server without kinds of star, so every star on the page
    /// turned into a supernova, yours too. Nil keeps what is shown.
    func testAFailedReadOfTheStarsNeverChangesThem() async {
        let old = old, friend = friend
        var answer = (503, "")
        StubNetwork.start { rq in
            guard rq.url?.path == "/rest/v1/night_likes" else { return (200, "[]") }
            if StubNetwork.query(rq)["select"]?.contains("kind") == true { return answer }
            return (200, #"[{"night_id":"\#(old)","user_id":"\#(friend)"}]"#)
        }
        let failed = await SupabaseAPI.shared.fetchReactions(nightIds: [old])
        XCTAssertNil(failed)
        // A server that really has no `kind` still answers with plain likes.
        answer = (400, #"{"code":"42703","message":"column night_likes.kind does not exist"}"#)
        let plain = await SupabaseAPI.shared.fetchReactions(nightIds: [old])
        XCTAssertEqual(plain?[old]?.count, 1)
    }

    /// The same for photos: a busy server lost which stop each one belongs to, and that was kept on
    /// the phone.
    func testAFailedReadOfPhotosNeverLosesTheirStops() async throws {
        let old = old
        StubNetwork.start { rq in
            if StubNetwork.query(rq)["select"]?.contains("stop_id") == true { return (503, "") }
            return (200, #"[{"id":"1","night_id":"\#(old)","url":"a/b/c.jpg"}]"#)
        }
        do {
            _ = try await SupabaseAPI.shared.fetchNightPhotoRows(nightIds: [old], withStops: true)
            XCTFail("the photos aren't known")
        } catch {}
    }

    /// Friends' nights came back and their names didn't: nights with nobody's name on them went over
    /// the ones the phone had kept.
    func testFriendsNightsWithoutTheirNamesAreNotAnAnswer() async throws {
        let old = old, friend = friend
        var names = (503, "")
        StubNetwork.start { rq in
            switch rq.url?.path {
            case "/rest/v1/follows": return (200, #"[{"following_id":"\#(friend)"}]"#)
            case "/rest/v1/nights":
                return (200, #"[{"id":"\#(old)","user_id":"\#(friend)","title":"Friday","person":"","date":"2026-12-18","created_at":"2026-12-19T04:00:00Z","stops":[]}]"#)
            case "/rest/v1/public_profiles": return names
            default: return (200, "[]")
            }
        }
        let place = PlaceNightsStore()
        do {
            _ = try await place.fetchFriends()
            XCTFail("whose nights they are isn't known")
        } catch {}
        do {
            _ = try await SupabaseAPI.shared.fetchExploreNights(since: "2026-12-01")
            XCTFail("whose nights they are isn't known")
        } catch {}
        names = (200, #"[{"id":"\#(friend)","username":"sam.k","display_name":"Sam"}]"#)
        let nights = try await place.fetchFriends()
        XCTAssertEqual(nights.map { $0.owner?.name }, ["Sam"])
    }

    // MARK: "I was there"

    /// You were on the night already, and the read of it failed: the button stopped and said nothing.
    func testIWasThereSaysWhenTheNightDidntLoad() async {
        let service = FakeNightAskService()
        service.askResult = .onNight
        let model = NightViewModel(nightId: old, shareToken: "0123456789abcdef0123456789abcdef",
                                   fetch: { _ in throw URLError(.timedOut) }, askService: service)
        await model.askToBeAdded()
        XCTAssertFalse(model.askBusy)
        XCTAssertNotNil(model.askFailure)
    }
}
