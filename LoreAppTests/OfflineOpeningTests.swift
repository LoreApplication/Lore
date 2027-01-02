import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Opening Lore with no connection: last time's nights and feed are there, nothing made from them
/// goes over what the server has since, and they leave the phone with the account.
@MainActor
final class OfflineOpeningTests: XCTestCase {
    /// Takes new nights and rankings, and remembers what it was sent.
    private final class Server: EditNightServer, NightExitServer, @unchecked Sendable {
        private let lock = NSLock()
        private var _nights: [String] = []
        private var _orders: [[String]] = []
        private var _edits = 0
        var nights: [String] { lock.withLock { _nights } }
        /// Each rank write's nights, best first.
        var orders: [[String]] { lock.withLock { _orders } }
        var edits: Int { lock.withLock { _edits } }

        func syncNight(id: String, title: String, person: String, date: String, score: Double?, bucket: Bucket?,
                       rankIndex: Int?, stops: [SyncStop], taggedFromNightId: String?) async throws -> [String] {
            lock.withLock { _nights.append(id) }
            return []
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws { lock.withLock { _edits += 1 } }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws { lock.withLock { _edits += 1 } }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            lock.withLock { _orders.append(nights.sorted { $0.rankIndex < $1.rankIndex }.map(\.id)) }
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws { lock.withLock { _edits += 1 } }
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
        private var _private: [String: Bool] = [:]
        var madePrivate: [String: Bool] { lock.withLock { _private } }
        func setNightPrivate(nightId: String, _ isPrivate: Bool) async throws { lock.withLock { _private[nightId] = isPrivate } }

        /// Runs while a delete is on its way.
        var duringDelete: (@MainActor () -> Void)?
        func deleteNight(id: String) async throws { await duringDelete?() }
        func removeDeletedNightFiles() async {}
        func leaveNight(id: String) async throws {}
        func rejoinNight(id: String) async throws -> Bool { false }
        func leftNights() async throws -> [LeftNightRow] { [] }
    }

    private var session: TestSession!
    private var folder: URL!
    private var outbox: NightOutbox!
    private var realVisits: VisitMonitoring!
    private let me = "77777777-7777-4777-8777-7777777777d1"
    private let sam = "88888888-8888-4888-8888-8888888888d1"
    private let ava = "99999999-9999-4999-8999-9999999999d1"
    private let a = "11111111-1111-4111-8111-1111111111d1"
    private let b = "11111111-1111-4111-8111-1111111111d2"
    private let c = "11111111-1111-4111-8111-1111111111d3"
    private let new = "33333333-3333-4333-8333-3333333333d1"
    private var base: String { SupabaseAPI.shared.base }

    override func setUp() async throws {
        session = .signedIn(me, access: "access", refresh: "refresh", also: [SupabaseAPI.signOutUnfinishedKey])
        StubNetwork.start { _ in (200, "[]") }
        realVisits = LocationManager.shared.visits
        LocationManager.shared.visits = FakeVisitMonitor()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("OfflineOpening-\(UUID().uuidString)")
        outbox = NightOutbox(root: folder.appendingPathComponent("outbox"))
        OfflineCopies.store = SavedCopies(root: folder.appendingPathComponent("copies"))
        OfflineCopies.photos = PhotoDiskCache(root: folder.appendingPathComponent("photos"))
    }

    override func tearDown() async throws {
        OfflineCopies.clear()
        OfflineCopies.store = nil
        OwnNightVisibility.shared.reset()
        OfflineCopies.photos = nil
        StubNetwork.stop()
        LocationManager.shared.visits = realVisits
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    private func library(_ order: [String]) -> AppDatabase {
        var db = emptyDatabase()
        for id in order {
            db.evenings[id] = Evening(id: id, title: "Night \(id.suffix(2))", person: "Sam", date: "2026-12-01", stopIds: [])
            db.eveningBucket[id] = .loved
        }
        db.eveningRank = order
        return db
    }

    private func model(_ server: Server = Server()) -> AppModel {
        let m = AppModel(outbox: outbox, copies: OfflineCopies.store)
        m.editNightServer = server
        m.nightExitServer = server
        return m
    }

    /// The app used once online, then closed.
    private func useOnline(_ order: [String]) {
        model().finishLoad(MyLibrary(db: library(order), rankingColumnsAvailable: true), editsAtStart: 0)
        OfflineCopies.store?.flush()
    }

    private func openOffline(_ server: Server = Server()) async -> AppModel {
        let m = model(server)
        m.fetchLibrary = { throw URLError(.notConnectedToInternet) }
        m.loadFromServer()
        await m.libraryLoadTask?.value
        XCTAssertTrue(m.isShowingSavedLibrary)
        return m
    }

    private func logNew(_ m: AppModel, at place: Int) {
        var next = m.db
        next.evenings[new] = Evening(id: new, title: "Logged offline", person: "", date: "2026-12-27", stopIds: [])
        next.eveningBucket[new] = .loved
        next.eveningRank.insert(new, at: place)
        m.commit(next, addedId: new)
    }

    /// The load a waiting night asks for has had its turn.
    private func settle(_ m: AppModel) async {
        try? await Task.sleep(nanoseconds: 50_000_000)
        await waitUntil { !m.libraryLoadInFlight }
    }

    // MARK: Your nights

    func testYourNightsAreThereOfflineAndNothingIsSaidOverThem() async {
        useOnline([a, b, c])
        let m = await openOffline()
        XCTAssertEqual(m.db.eveningRank, [a, b, c])
        XCTAssertFalse(m.serverLibraryApplied, "a copy never counts as the server's")
        XCTAssertNil(m.syncMessage)
        XCTAssertEqual(m.rankGate, .rank)
    }

    func testWithNoCopyItSaysSoAsBefore() async {
        let m = model()
        m.fetchLibrary = { throw URLError(.notConnectedToInternet) }
        m.loadFromServer()
        await m.libraryLoadTask?.value
        XCTAssertFalse(m.isShowingSavedLibrary)
        XCTAssertNotNil(m.syncMessage)
        XCTAssertEqual(m.rankGate, .failed)
    }

    /// Bad signal right after signing up: the first night can be ranked, and nothing goes out before the
    /// server's library is in.
    func testANewAccountRanksItsFirstNightOffline() async {
        OfflineCopies.startEmptyLibrary(owner: me)
        let server = Server()
        let m = await openOffline(server)
        XCTAssertEqual(m.rankGate, .rank)
        XCTAssertNil(m.syncMessage)
        logNew(m, at: 0)
        await m.serverWritesDone()
        XCTAssertTrue(server.nights.isEmpty)
        XCTAssertTrue(server.orders.isEmpty)
        // Even if nights got there some other way since: it goes under them, never over.
        m.fetchLibrary = { MyLibrary(db: self.library([self.a, self.b]), rankingColumnsAvailable: true) }
        m.loadLibraryForRanking()
        await settle(m)
        await Until.eventually { m.db.eveningRank == [a, b, new] }
        await m.serverWritesDone()
        XCTAssertEqual(m.db.eveningRank, [a, b, new])
        XCTAssertEqual(server.nights, [new])
    }

    func testTheServersNightsReplaceTheCopyAndNothingIsSent() async {
        useOnline([a, b, c])
        let server = Server()
        let m = await openOffline(server)
        // A night deleted, and the rest re-ranked, on another phone.
        m.finishLoad(MyLibrary(db: library([c, a]), rankingColumnsAvailable: true), editsAtStart: 0)
        await m.serverWritesDone()
        XCTAssertEqual(m.db.eveningRank, [c, a])
        XCTAssertFalse(m.isShowingSavedLibrary)
        XCTAssertTrue(server.orders.isEmpty)
        XCTAssertTrue(server.nights.isEmpty)
        let next = await openOffline()
        XCTAssertEqual(next.db.eveningRank, [c, a], "and are the next copy")
    }

    func testANightRankedOfflineWaitsAndThenKeepsTheServersNewerOrder() async throws {
        useOnline([a, b, c])
        let server = Server()
        let m = await openOffline(server)
        logNew(m, at: 1)
        XCTAssertEqual(m.db.eveningRank, [a, new, b, c])
        XCTAssertEqual(m.nightsWaitingForLibrary, [new])
        XCTAssertNotNil(outbox.night(new, ownerId: me))
        // Every trigger that sends waiting nights, before the server's nights are in.
        m.retryUnsavedNightsQuietly()
        m.retryUnsavedNights()
        await settle(m)
        await m.serverWritesDone()
        XCTAssertTrue(server.nights.isEmpty)
        XCTAssertTrue(server.orders.isEmpty, "an old order never leaves the phone")

        // Re-ranked on another phone meanwhile.
        let newer = MyLibrary(db: library([c, b, a]), rankingColumnsAvailable: true)
        m.fetchLibrary = { newer }
        m.connectionCameBack()
        await waitUntil { !server.orders.isEmpty }
        XCTAssertEqual(server.nights, [new])
        for order in server.orders { XCTAssertEqual(order, [c, b, a, new], "right under a, the night it lost to") }
        XCTAssertEqual(m.db.eveningRank, [c, b, a, new])
        await waitUntil { self.outbox.night(self.new, ownerId: self.me) == nil }
    }

    func testANightLoggedOfflineIsThereAfterClosingLore() async {
        useOnline([a, b])
        let first = await openOffline()
        logNew(first, at: 1)
        await settle(first)
        let server = Server()
        let m = await openOffline(server)
        XCTAssertEqual(m.db.eveningRank, [a, new, b])
        XCTAssertEqual(m.nightsWaitingForLibrary, [new])
        m.finishLoad(MyLibrary(db: library([b, a]), rankingColumnsAvailable: true), editsAtStart: 0)
        await waitUntil { !server.orders.isEmpty }
        XCTAssertEqual(server.orders.last, [b, a, new])
    }

    func testNightsOnTheServerAreNotChangedFromACopy() async {
        useOnline([a, b, c])
        let server = Server()
        let m = await openOffline(server)
        var ranked = m.db
        ranked.eveningRank = [c, b, a]
        m.applyRerank(ranked)
        m.updateNight(eveningId: a, title: "Renamed", person: "", date: "2026-12-01", stops: [])
        m.addPeople(nightId: a, person: "Ava", friends: [])
        let refused = await m.deleteNight(b)
        await m.serverWritesDone()
        XCTAssertEqual(refused, OfflineCopy.editingWaits)
        XCTAssertEqual(m.db.eveningRank, [a, b, c])
        XCTAssertEqual(m.db.evenings[a]?.person, "Sam")
        XCTAssertEqual(server.edits, 0)
        XCTAssertTrue(server.orders.isEmpty)
        XCTAssertTrue(outbox.nights(for: me).isEmpty)
        XCTAssertNil(outbox.ranks(for: me))
    }

    /// The library lands while the delete is out, puts the night back in line to be sent, and the
    /// delete then finishes: the night must not be published.
    func testANightDeletedWhileTheLibraryLandsIsNeverSent() async {
        useOnline([a, b])
        let server = Server()
        let m = await openOffline(server)
        logNew(m, at: 1)
        await settle(m)
        let landed = library([b, a])
        server.duringDelete = {
            // Nothing has changed since that fetch began, as far as the load can tell.
            m.finishLoad(MyLibrary(db: landed, rankingColumnsAvailable: true), editsAtStart: 1)
        }
        let line = await m.deleteNight(new)
        await m.serverWritesDone()
        await m.serverWritesDone()
        XCTAssertNil(line)
        XCTAssertTrue(m.serverLibraryApplied, "the load did land")
        XCTAssertTrue(server.nights.isEmpty, "never sent")
        XCTAssertEqual(m.db.eveningRank, [b, a])
        XCTAssertNil(outbox.night(new, ownerId: me))
        XCTAssertNil(m.onlyMeProblem(a, toOnlyMe: true), "nothing is left saving")
        for order in server.orders { XCTAssertEqual(order, [b, a]) }
    }

    /// Its card was still in the kept feed, and came back the next time Lore opened offline.
    func testADeletedNightLeavesTheKeptFeed() async {
        useOnline([a, b])
        let m = model()
        m.finishLoad(MyLibrary(db: library([a, b]), rankingColumnsAvailable: true), editsAtStart: 0)
        SavedFeed.save([night(by: me, id: a.uppercased()), night(by: me, id: b), night(by: sam)], followedIds: [sam], owner: me)
        let line = await m.deleteNight(a)
        await m.serverWritesDone()
        XCTAssertNil(line)
        XCTAssertEqual(SavedFeed.load()?.nights.map(\.ownerId), [me, sam])
        XCTAssertEqual(SavedFeed.load()?.nights.first?.id, b)
        XCTAssertEqual(SavedFeed.load()?.followedIds, [sam])
    }

    /// Ranking copied the kept library, then the server's landed before the copy came back.
    func testALibraryThatLandsBetweenCopyingAndSavingKeepsItsOrder() async {
        useOnline([a, b, c])
        let server = Server()
        let m = await openOffline(server)
        var ranked = m.db
        ranked.evenings[new] = Evening(id: new, title: "Logged offline", person: "", date: "2026-12-27", stopIds: [])
        ranked.eveningBucket[new] = .loved
        ranked.eveningRank.insert(new, at: 1)
        m.finishLoad(MyLibrary(db: library([c, b, a]), rankingColumnsAvailable: true), editsAtStart: 0)
        m.commit(ranked, addedId: new)
        XCTAssertEqual(m.db.eveningRank, [c, b, a, new])
        await waitUntil { !server.orders.isEmpty }
        for order in server.orders { XCTAssertEqual(order, [c, b, a, new]) }
    }

    func testAReRankCopiedBeforeALibraryLandedMovesOnlyItsNight() async {
        useOnline([a, b, c])
        let server = Server()
        let m = model(server)
        m.finishLoad(MyLibrary(db: library([a, b, c]), rankingColumnsAvailable: true), editsAtStart: 0)
        var ranked = m.db
        ranked.eveningRank = [c, a, b]
        m.finishLoad(MyLibrary(db: library([b, a, c]), rankingColumnsAvailable: true), editsAtStart: 0)
        m.applyRerank(ranked, target: .night(c))
        await m.serverWritesDone()
        XCTAssertEqual(m.db.eveningRank, [b, c, a], "right over a, and b stays on top")
        XCTAssertEqual(server.orders.last, [b, c, a])
    }

    /// Log out keeps the waiting night and takes the copy.
    func testWithoutACopyAWaitingNightStillGoesByItsNeighbors() async {
        useOnline([a, b])
        let first = await openOffline()
        logNew(first, at: 2)
        await settle(first)
        OfflineCopies.clear()
        let server = Server()
        let m = model(server)
        m.finishLoad(MyLibrary(db: library([c, a, b]), rankingColumnsAvailable: true), editsAtStart: 0)
        XCTAssertEqual(m.db.eveningRank, [c, a, b, new])
        await waitUntil { !server.orders.isEmpty }
        XCTAssertEqual(server.orders.last, [c, a, b, new])
    }

    func testANightCanBeMadePrivateOverACopy() async {
        useOnline([a, b])
        let server = Server()
        let m = await openOffline(server)
        let line = await m.setOnlyMe(a, true)
        XCTAssertNil(line)
        XCTAssertEqual(server.madePrivate, [a: true])
        XCTAssertEqual(m.db.evenings[a]?.privacy, .onlyMe)
        XCTAssertTrue(server.orders.isEmpty)
        XCTAssertEqual(server.edits, 0)
    }

    // MARK: The account leaves

    private func seedCopies() {
        useOnline([a, b])
        SavedFeed.save([night(by: sam), night(by: ava)], followedIds: [sam, ava], owner: me)
        OfflineCopies.store?.flush()
        XCTAssertNotNil(SavedFeed.load())
    }

    func testLogOutTakesEveryCopy() async {
        seedCopies()
        await AuthModel().logOut()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("copies").path))
        SavedFeed.save([night(by: sam)], followedIds: [sam], owner: me)
        OfflineCopies.store?.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("copies").path), "a late page")
    }

    func testASignOutCutShortTakesThemNextTime() {
        seedCopies()
        SupabaseAPI.shared.clearSession()
        UserDefaults.standard.set(true, forKey: SupabaseAPI.signOutUnfinishedKey)
        AuthModel().finishInterruptedSignOut()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("copies").path))
    }

    func testTheNextAccountSeesNoneOfIt() async {
        seedCopies()
        session.signIn(sam)
        XCTAssertNil(SavedFeed.load())
        let m = model()
        m.fetchLibrary = { throw URLError(.notConnectedToInternet) }
        m.loadFromServer()
        await m.libraryLoadTask?.value
        XCTAssertTrue(m.db.evenings.isEmpty)
    }

    // MARK: Friends' nights

    private func night(by owner: String, photo: String = "one", id: String = UUID().uuidString.lowercased()) -> SBNight {
        SBNight(id: id, userId: owner, title: "Dante, then Smalls", person: "Jo", date: "2026-12-20",
                score: 9, createdAt: "2026-12-21T04:00:00Z", stops: [], users: SBProfileSlim(username: "sam", avatarUrl: nil),
                nightPhotos: [SBPhotoRow(url: "\(base)/storage/v1/object/sign/night-photos/\(owner)/n/\(photo).jpg?token=secret",
                                         stopId: nil, id: "p")],
                nightTags: [SBNightTag(taggedUserId: ava, tagged: SBProfileSlim(username: "ava", avatarUrl: nil))])
    }

    func testTheFeedIsKeptWithoutItsSignedLinks() throws {
        seedCopies()
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder.appendingPathComponent("copies"),
                                                                 includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "json" {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains("token"), file.lastPathComponent)
            XCTAssertFalse(text.contains("secret"), file.lastPathComponent)
        }
        let post = try XCTUnwrap(SavedFeed.load()?.nights.first).night(base: base).toFeedPost()
        XCTAssertEqual(post.title, "Dante, then Smalls")
        XCTAssertEqual(post.photoURLs, ["\(base)/storage/v1/object/authenticated/night-photos/\(sam)/n/one.jpg"])
    }

    func testBlockingSomeoneTakesTheirNightsPhotosAndTagsAtOnce() async throws {
        seedCopies()
        let link = "\(base)/storage/v1/object/sign/night-photos/\(ava)/n/one.jpg?token=x"
        let key = try XCTUnwrap(PhotoCacheKey(url: link, base: base))
        let photos = try XCTUnwrap(OfflineCopies.photos)
        photos.store(Data([1]), for: key, account: me, turn: photos.turn)
        try await SupabaseAPI.shared.blockUser(ava)
        let saved = try XCTUnwrap(SavedFeed.load())
        XCTAssertEqual(saved.nights.map(\.ownerId), [sam])
        XCTAssertEqual(saved.nights[0].night(base: base).nightTags?.count, 0)
        XCTAssertEqual(saved.followedIds, [sam])
        XCTAssertNil(photos.data(for: key, account: me))
        // A page asked for before the block.
        SavedFeed.save([night(by: ava), night(by: sam)], followedIds: [sam, ava], owner: me)
        XCTAssertEqual(SavedFeed.load()?.nights.map(\.ownerId), [sam])
    }

    /// The others' photos of a shared night are kept apart from its own, by their place in Storage, and
    /// go with whoever added them.
    func testFriendsPhotosOnASharedNightAreKeptApartAndLeaveWithTheirOwner() async throws {
        useOnline([a, b])
        var copy = night(by: sam)
        copy.friendPhotoURLs = ["\(base)/storage/v1/object/sign/night-photos/\(ava)/n/theirs.jpg?token=secret"]
        SavedFeed.save([copy], followedIds: [sam, ava], owner: me)
        let kept = try XCTUnwrap(SavedFeed.load()?.nights.first)
        let post = kept.night(base: base).toFeedPost()
        XCTAssertEqual(post.photoURLs, ["\(base)/storage/v1/object/authenticated/night-photos/\(sam)/n/one.jpg"])
        XCTAssertEqual(post.friendPhotoURLs, ["\(base)/storage/v1/object/authenticated/night-photos/\(ava)/n/theirs.jpg"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(kept), as: UTF8.self).contains("secret"))

        // Taken back, or made Only me: the server's next page comes without it.
        let photos = try XCTUnwrap(OfflineCopies.photos)
        let own = try XCTUnwrap(kept.photoKeys.first), theirs = try XCTUnwrap(kept.friendPhotoKeys.first)
        for key in [own, theirs] { photos.store(Data([1]), for: key, account: me, turn: photos.turn) }
        SavedFeed.save([copy], followedIds: [sam, ava], owner: me)
        XCTAssertNotNil(photos.data(for: theirs, account: me), "still there")
        copy.friendPhotoURLs = []
        SavedFeed.save([copy], followedIds: [sam, ava], owner: me)
        XCTAssertNil(photos.data(for: theirs, account: me))
        XCTAssertNotNil(photos.data(for: own, account: me))

        copy.friendPhotoURLs = ["\(base)/storage/v1/object/sign/night-photos/\(ava)/n/theirs.jpg?token=secret"]
        SavedFeed.save([copy], followedIds: [sam, ava], owner: me)
        try await SupabaseAPI.shared.blockUser(ava)
        XCTAssertEqual(SavedFeed.load()?.nights.map { $0.night(base: base).friendPhotoURLs }, [[]])
    }

    func testUnfollowingDoesToo() async throws {
        seedCopies()
        try await SupabaseAPI.shared.unfollow(sam)
        XCTAssertEqual(SavedFeed.load()?.nights.map(\.ownerId), [ava])
    }

    /// They blocked you, or took a night back: the server only leaves it out.
    func testTheFirstRefreshTakesAwayWhatTheServerNoLongerSends() throws {
        let gone = night(by: sam, photo: "gone"), blocker = night(by: ava)
        SavedFeed.save([gone, blocker], followedIds: [sam, ava], owner: me)
        let photos = try XCTUnwrap(OfflineCopies.photos)
        let keys = [gone, blocker].flatMap { SavedNight($0).photoKeys }
        XCTAssertEqual(keys.count, 2)
        for key in keys { photos.store(Data([1]), for: key, account: me, turn: photos.turn) }
        OfflineCopies.save([PlaceNight(id: "n", owner: .init(id: ava, name: "Ava"), title: "T", date: "2026-12-20", stops: [])],
                           .friends, owner: me)
        let still = night(by: sam)
        SavedFeed.save([still], followedIds: [sam], owner: me)
        XCTAssertEqual(SavedFeed.load()?.nights.map(\.id), [still.id])
        XCTAssertEqual(OfflineCopies.load([PlaceNight].self, .friends)?.count, 0)
        for key in keys { XCTAssertNil(photos.data(for: key, account: me)) }
        // Followed again later: nothing stands in the way.
        SavedFeed.save([still, blocker], followedIds: [sam, ava], owner: me)
        XCTAssertEqual(SavedFeed.load()?.nights.count, 2)
    }

    // MARK: Photos

    func testAPhotoIsKeptByItsPlaceNotItsLink() async throws {
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).jpegData(withCompressionQuality: 1) { _ in }
        func link(_ token: String) throws -> URL {
            try XCTUnwrap(URL(string: "\(base)/storage/v1/object/sign/night-photos/\(sam)/n/one.jpg?token=\(token)"))
        }
        let key = try XCTUnwrap(PhotoLoader.key(try link("aaa")))
        let photos = try XCTUnwrap(OfflineCopies.photos)
        photos.store(jpeg, for: key, account: me, turn: photos.turn)
        let asked = StubNetwork.requests.count
        // A new link after a relaunch, and then the unsigned one an offline feed has.
        _ = try await PhotoLoader.image(try link("bbb"))
        PhotoLoader.forgetAll()
        let bare = try XCTUnwrap(URL(string: "\(base)/storage/v1/object/public/night-photos/\(sam)/n/one.jpg"))
        _ = try await PhotoLoader.image(bare)
        XCTAssertNotNil(PhotoLoader.inMemory(try link("ccc")), "no flash when it is signed again")
        XCTAssertEqual(StubNetwork.requests.count, asked, "never downloaded")
    }

    /// A face, a tile and the full screen each have a copy: a photo that goes, goes at all of them.
    func testADroppedPhotoIsGoneAtEverySize() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600), format: format)
            .jpegData(withCompressionQuality: 0.5) { _ in }
        let url = try XCTUnwrap(URL(string: "\(base)/storage/v1/object/sign/night-photos/\(sam)/n/one.jpg?token=t"))
        let key = try XCTUnwrap(PhotoLoader.key(url))
        let photos = try XCTUnwrap(OfflineCopies.photos)
        let drops: [(String, () -> Void)] = [("taken back", { PhotoLoader.forget([key]) }),
                                             ("unfollowed", { OfflineCopies.drop([self.sam]) }),
                                             ("signed out", { OfflineCopies.clear() })]
        for (name, drop) in drops {
            photos.store(jpeg, for: key, account: me, turn: photos.turn)
            for pixels in [100, 200, 500] as [CGFloat] {
                let small = try await PhotoLoader.image(url, maxPixels: pixels)
                XCTAssertGreaterThanOrEqual(small.size.height, pixels, "sharp enough to fill it")
                XCTAssertLessThan(small.size.height, 600)
                XCTAssertNotNil(PhotoLoader.inMemory(url, maxPixels: pixels))
            }
            XCTAssertNil(PhotoLoader.inMemory(url), "a tile's copy never stands for the whole photo")
            let whole = try await PhotoLoader.image(url)
            XCTAssertEqual(whole.size.height * whole.scale, 600)
            drop()
            for pixels in [nil, 100, 200, 500] as [CGFloat?] {
                XCTAssertNil(PhotoLoader.inMemory(url, maxPixels: pixels), name)
            }
            XCTAssertNil(PhotoLoader.anySize(url), name)
            XCTAssertNil(photos.data(for: key, account: me), name)
        }
    }

    /// The night page opens on the tapped card's photo, but never on one the night no longer has.
    func testTheNightPagesOpeningPhoto() {
        let card = "\(base)/storage/v1/object/sign/night-photos/\(me)/\(a)/opening.jpg?token=t"
        XCTAssertEqual(NightRecapView.topPhoto(cover: nil, known: false, opening: card), card)
        XCTAssertEqual(NightRecapView.topPhoto(cover: "cover", known: true, opening: card), "cover")
        XCTAssertNil(NightRecapView.topPhoto(cover: nil, known: true, opening: card), "the night has none now")
        // Deleted here: the card behind has it until its own list loads again.
        PhotoLoader.delete(nightPhotos: ["\(me)/\(a)/other.jpg", "https://example.com/x.jpg"])
        XCTAssertEqual(NightRecapView.topPhoto(cover: nil, known: false, opening: card), card)
        PhotoLoader.delete(nightPhotos: ["\(base)/storage/v1/object/public/night-photos/\(me)/\(a)/opening.jpg"])
        XCTAssertNil(NightRecapView.topPhoto(cover: nil, known: false, opening: card))
    }

    /// The profile's covers, with the server out of reach.
    func testYourNightsPhotosAreKnownOffline() async throws {
        let db = library([a])
        SavedNightPhotos.keep(rows: [SBNightPhotoRow(nightId: a, url: "\(me)/\(a)/one.jpg", stopId: nil, id: "p1")], stops: [],
                              for: [a], owner: me)
        StubNetwork.stop()
        let nights = try [XCTUnwrap(db.evenings[a])]
        let saved = await SupabaseAPI.shared.photoIndex(for: nights, db: db, perStop: false, covers: true, orSaved: true)
        XCTAssertTrue(saved.photosLoaded)
        XCTAssertEqual(saved.refsByNight[a]?.map(\.url), ["\(base)/storage/v1/object/authenticated/night-photos/\(me)/\(a)/one.jpg"])
        let plain = await SupabaseAPI.shared.photoIndex(for: nights, db: db, perStop: false, covers: true)
        XCTAssertFalse(plain.photosLoaded, "Edit night still knows it couldn't ask")
    }

    /// Opened from its card offline, a night this phone had no photo list for read as one with no photos,
    /// and its photo went away.
    func testANightThisPhoneNeverAskedAboutIsntOneWithoutPhotos() async throws {
        let db = library([a, b])
        SavedNightPhotos.keep(rows: [], stops: [], for: [a], owner: me)
        StubNetwork.stop()
        func isKnown(_ id: String) async throws -> Bool {
            let night = try XCTUnwrap(db.evenings[id])
            return await SupabaseAPI.shared.photoIndex(for: [night], db: db, perStop: true, covers: true, orSaved: true).photosLoaded
        }
        let asked = try await isKnown(a), never = try await isKnown(b)
        XCTAssertTrue(asked, "the server said it has none")
        XCTAssertFalse(never)
    }

    // MARK: The Home Screen widget

    /// Made Only me before the server's nights had loaded, it stayed on the Home Screen until they did.
    func testMadeOnlyMeFromTheSavedNightsItLeavesTheWidget() async throws {
        let real = HomeWidget.store
        HomeWidget.store = try HomeWidgetAppTests.temporaryStore()
        defer {
            if let folder = HomeWidget.store.folder { try? FileManager.default.removeItem(at: folder) }
            HomeWidget.store = real
        }
        func night(_ id: String) -> WidgetSnapshot.Night {
            .init(id: id, title: "Night", date: "2026-12-01", stops: ["Dante"], stars: [], sky: nil)
        }
        // `new` isn't in the phone's copy, which can be the older of the two.
        HomeWidget.update(owner: me) { $0.nights = [night(a), night(b), night(new)] }
        useOnline([a, b])
        let m = await openOffline()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.rootViewController = UIHostingController(rootView: Color.clear.modifier(HomeWidgetFeed(model: m)))
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let problem = await m.setOnlyMe(a, true)
        XCTAssertNil(problem)
        XCTAssertTrue(m.isShowingSavedLibrary)
        await waitUntil { HomeWidget.store.read()?.nights.count != 3 }
        XCTAssertEqual(HomeWidget.store.read()?.nights.map(\.id), [b, new])
    }

    // MARK: Places

    func testStopSearchOffersPlacesThePhoneKnowsWhenMapsCantAnswer() {
        final class Silent: PlaceCompleting { var queryFragment = "" }
        let search = VenueSearcher(completer: Silent())
        search.phonePlaces = { [[PhonePlace(name: "Dante", category: .drinks, subtype: "Bar", latitude: 40.7, longitude: -74)]] }
        search.update(query: "dan")
        search.suggestionsDidFail()
        XCTAssertEqual(search.results.map(\.name), ["Dante"])
        XCTAssertTrue(search.showsPhonePlaces)
        XCTAssertFalse(search.hasError)
        // Apple Maps answers after all.
        search.showSuggestions([PlaceResult(name: "Danny's", category: .other, tag: nil, area: nil, price: nil, completion: nil)])
        XCTAssertEqual(search.results.map(\.name), ["Danny's"])
        XCTAssertFalse(search.showsPhonePlaces)
    }

    // MARK: The line

    func testTheConnectionSaysWhenItGoesAndComesBack() {
        var changes = 0
        let watch = ConnectionWatch(post: {}, changed: { changes += 1 })
        watch.requestFailed(URLError(.timedOut))
        watch.requestFailed(URLError(.timedOut))
        XCTAssertTrue(watch.isOffline)
        XCTAssertFalse(watch.hasNoNetwork, "the Wi-Fi is there, just dead")
        watch.requestAnswered()
        XCTAssertFalse(watch.isOffline)
        XCTAssertEqual(changes, 2)
        watch.pathChanged(satisfied: false)
        XCTAssertTrue(watch.hasNoNetwork)
    }
}
