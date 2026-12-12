import XCTest
@testable import LoreCore

/// Nights kept on the phone until the server has them (Bug 2), and how they are put back into
/// the history when it loads (Bug 1). Ported from PR #119; held nights now carry the "Rank it
/// too" link (#109) instead of friend tags, which are picked after the reveal (#107).
final class PendingWritesTests: XCTestCase {
    private var dir: URL!
    private let owner = "11111111-1111-1111-1111-111111111111"
    private let logged = Date(timeIntervalSince1970: 1_796_000_000)
    private let friendsNight = "33333333-3333-4333-8333-333333333333"

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PendingWritesTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: Store survives a relaunch

    func testPendingNightIsStillThereForANewStoreReadingTheSameFile() {
        let night = sampleNight(id: "n-new")
        PendingWriteStore(directory: dir, ownerId: owner).save(night)

        let relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(relaunched.nights, [night])
    }

    func testRemovedOnlyWhenAskedAndThenGoneAfterRelaunch() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(sampleNight(id: "a"))
        store.save(sampleNight(id: "b"))
        store.recordFailure(id: "a", reason: "offline")

        var relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(relaunched.nights.map { $0.id }, ["a", "b"])
        XCTAssertEqual(relaunched.pendingNight(id: "a")?.attempts, 1)
        XCTAssertEqual(relaunched.pendingNight(id: "a")?.lastError, "offline")

        relaunched.removeNight(id: "a")
        relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(relaunched.nights.map { $0.id }, ["b"])
    }

    func testSavingTheSameIdTwiceKeepsOneEntry() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(sampleNight(id: "a"))
        var edited = sampleNight(id: "a")
        edited.title = "Edited"
        store.save(edited)
        XCTAssertEqual(store.nights.count, 1)
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).nights.first?.title, "Edited")
    }

    func testAnotherAccountOnThePhoneSeesNothing() {
        PendingWriteStore(directory: dir, ownerId: owner).save(sampleNight(id: "mine"))
        let other = PendingWriteStore(directory: dir, ownerId: "22222222-2222-2222-2222-222222222222")
        XCTAssertTrue(other.nights.isEmpty)
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).nights.count, 1)
    }

    func testEachAccountHasItsOwnFile() {
        let mine = PendingWriteStore.fileURL(directory: dir, ownerId: owner)
        let theirs = PendingWriteStore.fileURL(directory: dir, ownerId: "22222222-2222-2222-2222-222222222222")
        XCTAssertNotEqual(mine, theirs)
        XCTAssertEqual(mine.deletingLastPathComponent().standardizedFileURL, dir.standardizedFileURL)
        XCTAssertEqual(PendingWriteStore.fileURL(directory: dir, ownerId: "../../etc").lastPathComponent,
                       "pending-______etc.json", "an odd id can't leave the folder")
    }

    func testUnreadableFileIsSetAsideNotOverwritten() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = PendingWriteStore.fileURL(directory: dir, ownerId: owner)
        try Data("not json".utf8).write(to: url)

        let store = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertTrue(store.nights.isEmpty)
        let aside = url.appendingPathExtension("unreadable")
        XCTAssertEqual(try Data(contentsOf: aside), Data("not json".utf8))
    }

    func testMemoryOnlyStoreWritesNothing() {
        let store = PendingWriteStore(directory: nil, ownerId: owner)
        store.save(sampleNight(id: "a"))
        XCTAssertEqual(store.nights.count, 1)
        XCTAssertNil(store.fileURL)
    }

    func testRemoveAllDeletesTheAccountsFileAndHeldPhotos() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(sampleNight(id: "a"))
        store.hold(sampleHeld(id: "h"), photos: ["t1": [Data([1, 2, 3])]])
        PendingWriteStore.removeAll(directory: dir, ownerId: owner)

        let relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertTrue(relaunched.nights.isEmpty)
        XCTAssertTrue(relaunched.held.isEmpty)
        let photos = dir.appendingPathComponent("held-photos/h")
        XCTAssertFalse(FileManager.default.fileExists(atPath: photos.path))
    }

    /// A send that was in flight when the account was deleted fails afterwards. Recording that
    /// failure must not write the deleted account's nights back to disk.
    func testAStoreStillOpenAfterRemoveAllNeverWritesTheFileBack() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(sampleNight(id: "a"))
        PendingWriteStore.removeAll(directory: dir, ownerId: owner)

        store.recordFailure(id: "a", reason: "account gone")
        store.save(sampleNight(id: "b"))
        store.hold(sampleHeld(id: "h"), photos: ["t1": [Data([1])]])

        let url = PendingWriteStore.fileURL(directory: dir, ownerId: owner)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("held-photos/h").path))
        XCTAssertTrue(store.nights.isEmpty)
    }

    /// Logging out clears the account's file. Logging back in without closing the app must keep
    /// nights on the phone again, while a send left over from before the log out still can't
    /// write, or even see, its night.
    func testAStoreOpenedAfterRemoveAllKeepsNightsAgain() {
        let before = PendingWriteStore(directory: dir, ownerId: owner)
        before.save(sampleNight(id: "old"))
        PendingWriteStore.removeAll(directory: dir, ownerId: owner)
        XCTAssertNil(before.pendingNight(id: "old"), "the send in flight stops here")

        let after = PendingWriteStore(directory: dir, ownerId: owner)
        after.save(sampleNight(id: "new"))
        before.save(sampleNight(id: "late"))
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).nights.map { $0.id }, ["new"])

        PendingWriteStore.removeAll(directory: dir, ownerId: owner)
        after.save(sampleNight(id: "later"))
        XCTAssertTrue(PendingWriteStore(directory: dir, ownerId: owner).nights.isEmpty, "a second log out too")
    }

    func testSendStartedIsKeptOnDisk() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(sampleNight(id: "a"))
        XCTAssertEqual(store.pendingNight(id: "a")?.sendStarted, false)
        store.markSendStarted(id: "a")
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).pendingNight(id: "a")?.sendStarted, true)
    }

    /// Design call 4: the "Rank it too" link survives a relaunch on a pending night.
    func testRankItTooLinkIsKeptOnDisk() {
        var night = sampleNight(id: "copy")
        night.taggedFromNightId = friendsNight
        PendingWriteStore(directory: dir, ownerId: owner).save(night)
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).pendingNight(id: "copy")?.taggedFromNightId,
                       friendsNight)
    }

    /// A file written before `taggedFromNightId` existed (no such key) still reads.
    func testAFileWithoutTheLinkKeyStillReads() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = """
        {"version":1,"held":[],"nights":[{"id":"old","ownerId":"\(owner)","title":"T","person":"P",
        "date":"2026-12-08","stops":[],"tags":[],"createdAt":0,"attempts":0,"sendStarted":false}]}
        """
        try Data(json.utf8).write(to: PendingWriteStore.fileURL(directory: dir, ownerId: owner))
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(store.nights.map { $0.id }, ["old"])
        XCTAssertNil(store.nights.first?.taggedFromNightId)
        XCTAssertTrue(store.photos.isEmpty, "nor the `photos` key")
    }

    // MARK: Held nights

    func testHeldNightAndItsPhotosSurviveARelaunch() {
        let held = sampleHeld(id: "h")
        PendingWriteStore(directory: dir, ownerId: owner)
            .hold(held, photos: ["t1": [Data([1]), Data([2, 2])]])

        let relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(relaunched.held.map { $0.id }, ["h"])
        XCTAssertEqual(relaunched.held.first?.stops.first?.photoCount, 2)
        XCTAssertEqual(relaunched.held.first?.taggedFromNightId, friendsNight)
        XCTAssertEqual(relaunched.held.first?.stops.map { $0.name }, ["One", "Two"])
        XCTAssertEqual(relaunched.heldPhotos(nightId: "h", tmpId: "t1"), [Data([1]), Data([2, 2])])
        XCTAssertEqual(relaunched.heldPhotos(nightId: "h", tmpId: "t2"), [])

        relaunched.removeHeld(id: "h")
        XCTAssertTrue(PendingWriteStore(directory: dir, ownerId: owner).held.isEmpty)
        XCTAssertEqual(relaunched.heldPhotos(nightId: "h", tmpId: "t1"), [])
    }

    func testHoldingTheSameIdAgainReplacesItAndItsPhotos() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.hold(sampleHeld(id: "h"), photos: ["t1": [Data([1]), Data([2])]])
        var edited = sampleHeld(id: "h")
        edited.title = "Edited"
        edited.stops.removeLast()
        store.hold(edited, photos: ["t1": [Data([9])]])

        let relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(relaunched.held.count, 1)
        XCTAssertEqual(relaunched.held.first?.title, "Edited")
        XCTAssertEqual(relaunched.held.first?.stops.count, 1)
        XCTAssertEqual(relaunched.heldPhotos(nightId: "h", tmpId: "t1"), [Data([9])])
    }

    /// Typing on a held night's log screen saves the words and leaves its photos alone.
    func testUpdatingAHeldNightKeepsItsPhotos() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.hold(sampleHeld(id: "h"), photos: ["t1": [Data([1]), Data([2])]])
        var edited = sampleHeld(id: "h")
        edited.title = "Renamed"
        edited.stops.reverse()
        edited.stops.append(HeldStop(tmpId: "t3", name: "Three", category: .club, timeMinutes: 1300, photoCount: 5))
        store.updateHeld(edited)

        let relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(relaunched.held.first?.title, "Renamed")
        XCTAssertEqual(relaunched.held.first?.stops.map { $0.tmpId }, ["t2", "t1", "t3"])
        XCTAssertEqual(relaunched.heldPhotos(nightId: "h", tmpId: "t1"), [Data([1]), Data([2])])
        XCTAssertEqual(relaunched.heldNight(id: "h")?.stops.last?.photoCount, 0, "a new stop has no photos on disk yet")

        relaunched.updateHeld(sampleHeld(id: "not-held"))
        XCTAssertEqual(relaunched.held.map { $0.id }, ["h"], "only a held night is updated")
    }

    // MARK: PendingNight from the database

    func testPendingNightReadsEveryRankFromTheDatabase() throws {
        let db = historyWithNewNight()
        let night = try XCTUnwrap(PendingNight(nightId: "new", in: db, ownerId: owner,
                                              tags: [PendingTag(taggedUserId: "f1", stopId: "s-new")],
                                              taggedFromNightId: friendsNight, createdAt: logged))
        XCTAssertEqual(night.rankIndex, 1)
        XCTAssertEqual(night.bucket, .loved)
        XCTAssertNotNil(night.score)
        XCTAssertEqual(night.stops.map { $0.id }, ["s-new"])
        XCTAssertEqual(night.stops.first?.categoryRank, 0)
        XCTAssertEqual(night.stops.first?.bucket, .loved)
        XCTAssertEqual(night.stops.first?.highlight, true)
        XCTAssertEqual(night.tags.count, 1)
        XCTAssertEqual(night.taggedFromNightId, friendsNight)
        XCTAssertNil(PendingNight(nightId: "missing", in: db, ownerId: owner, tags: [], createdAt: logged))
    }

    func testRefreshedPicksUpAnEditButKeepsIdentityLinkAndFailures() throws {
        var db = historyWithNewNight()
        var night = try XCTUnwrap(PendingNight(nightId: "new", in: db, ownerId: owner, tags: [],
                                              taggedFromNightId: friendsNight, createdAt: logged))
        night.attempts = 2
        night.lastError = "offline"
        db.evenings["new"]?.title = "Renamed"
        db.eveningRank = ["new", "a", "b"]

        let fresh = night.refreshed(from: db)
        XCTAssertEqual(fresh.title, "Renamed")
        XCTAssertEqual(fresh.rankIndex, 0)
        XCTAssertEqual(fresh.attempts, 2)
        XCTAssertEqual(fresh.lastError, "offline")
        XCTAssertEqual(fresh.createdAt, logged)
        XCTAssertEqual(fresh.taggedFromNightId, friendsNight)
        XCTAssertEqual(night.refreshed(from: emptyDatabase()), night, "not in the database: unchanged")
    }

    /// A stop tag follows its stop when an edit reorders the night before it's sent, and goes
    /// when its stop is removed.
    func testStopTagsFollowTheirStopNotTheirOldPosition() throws {
        var db = historyWithNewNight()
        db.items["s-late"] = Venue(id: "s-late", name: "Late", category: .drinks, eveningId: "new", bucket: .fine)
        db.catRanks[.drinks] = ["s-late"]
        db.evenings["new"]?.stopIds = ["s-new", "s-late"]
        let tags = [PendingTag(taggedUserId: "f1", stopId: nil),
                    PendingTag(taggedUserId: "f2", stopId: "s-late"),
                    PendingTag(taggedUserId: "f3", stopId: "s-new")]
        let night = try XCTUnwrap(PendingNight(nightId: "new", in: db, ownerId: owner, tags: tags, createdAt: logged))
        XCTAssertEqual(night.tagsBySortOrder.map { "\($0.taggedUserId)@\($0.stopIndex.map(String.init) ?? "night")" },
                       ["f1@night", "f2@1", "f3@0"])

        db.evenings["new"]?.stopIds = ["s-late"]   // s-new removed in Edit night
        db.items["s-new"] = nil
        let edited = night.refreshed(from: db)
        XCTAssertEqual(edited.tagsBySortOrder.map { "\($0.taggedUserId)@\($0.stopIndex.map(String.init) ?? "night")" },
                       ["f1@night", "f2@0"])
    }

    func testTagsNotInListsOnlyTagsAddedSinceASend() {
        var sent = sampleNight(id: "a")
        sent.tags = [PendingTag(taggedUserId: "f1", stopId: nil)]
        var now = sent
        now.tags.append(PendingTag(taggedUserId: "f2", stopId: nil))
        XCTAssertEqual(now.tagsNotIn(sent), [PendingTag(taggedUserId: "f2", stopId: nil)])
        XCTAssertEqual(sent.tagsNotIn(sent), [])
    }

    func testSameDetailsIgnoresRanksButNotEdits() throws {
        let db = historyWithNewNight()
        let night = try XCTUnwrap(PendingNight(nightId: "new", in: db, ownerId: owner, tags: [], createdAt: logged))
        var reranked = night
        reranked.rankIndex = 0
        reranked.stops[0].categoryRank = 2
        reranked.attempts = 3
        XCTAssertTrue(night.sameDetails(as: reranked))

        var renamed = night
        renamed.title = "Other"
        XCTAssertFalse(night.sameDetails(as: renamed))
        var moved = night
        moved.stops[0].timeMinutes = 60
        XCTAssertFalse(night.sameDetails(as: moved))
        var who = night
        who.person = "Sam"
        XCTAssertFalse(night.sameDetails(as: who), "Who was there? after the reveal changes the person")
    }

    // MARK: mergeLibrary

    /// Bug 1: the history arrives after a night was ranked on the phone. The earlier nights all
    /// stay, the new night keeps the place it was ranked into, and nothing appears twice.
    func testMergeKeepsEarlierHistoryAndPutsThePendingNightBackAtItsRank() throws {
        let phone = historyWithNewNight()
        let pending = try XCTUnwrap(PendingNight(nightId: "new", in: phone, ownerId: owner, tags: [], createdAt: logged))

        let merged = mergeLibrary(server: serverHistory(), local: emptyDatabase(), pending: [pending])
        XCTAssertEqual(merged.eveningRank, ["a", "new", "b"])
        XCTAssertEqual(merged.eveningBucket["a"], .loved)
        XCTAssertEqual(merged.eveningBucket["b"], .fine)
        XCTAssertEqual(merged.eveningBucket["new"], .loved)
        XCTAssertEqual(merged.catRanks[.dinner], ["s-new", "s-a", "s-b"])
        XCTAssertEqual(merged.evenings["new"]?.stopIds, ["s-new"])
        XCTAssertEqual(merged.items["s-new"]?.eveningId, "new")
        XCTAssertTrue(merged.highlights.contains("s-new"))
        XCTAssertEqual(merged.eveningRank, phone.eveningRank, "same order the phone ranked")
        XCTAssertEqual(merged.catRanks[.dinner], phone.catRanks[.dinner])
        XCTAssertEqual(merged.evenings["new"]?.loggedAt, logged,
                       "the last-night reminder still knows when it was logged")
    }

    /// The save landed but the reply was lost: the server already has the night. It must not
    /// be added a second time.
    func testMergeDoesNotDuplicateANightTheServerAlreadyHas() throws {
        let phone = historyWithNewNight()
        let pending = try XCTUnwrap(PendingNight(nightId: "new", in: phone, ownerId: owner, tags: [], createdAt: logged))
        var server = phone
        server.nightTags = [:]

        let merged = mergeLibrary(server: server, local: emptyDatabase(), pending: [pending])
        XCTAssertEqual(merged.eveningRank, ["a", "new", "b"])
        XCTAssertEqual(merged.catRanks[.dinner], ["s-new", "s-a", "s-b"])
        XCTAssertEqual(merged.evenings.count, 3)
    }

    /// Only the night row landed: the missing stop is filled in from the phone, once.
    func testMergeFillsInStopsMissingFromAPartlySavedNight() throws {
        let phone = historyWithNewNight()
        let pending = try XCTUnwrap(PendingNight(nightId: "new", in: phone, ownerId: owner, tags: [], createdAt: logged))
        var server = phone
        server.items["s-new"] = nil
        server.evenings["new"]?.stopIds = []
        server.catRanks[.dinner] = ["s-a", "s-b"]

        let merged = mergeLibrary(server: server, local: emptyDatabase(), pending: [pending])
        XCTAssertEqual(merged.evenings["new"]?.stopIds, ["s-new"])
        XCTAssertEqual(merged.catRanks[.dinner], ["s-new", "s-a", "s-b"])
        XCTAssertEqual(merged.eveningRank, ["a", "new", "b"])
    }

    /// The first send landed (reply lost), then the night was edited on the phone: renamed, its
    /// stop renamed and unstarred, a stop removed and a new one added. Edits to a pending night
    /// only go out with the night's next send, so after a relaunch the server still has the old
    /// copy. The merge must keep the phone's edit, or that send re-reads the old copy and the
    /// edit is lost for good.
    func testMergeKeepsAnEditMadeAfterAnEarlierSendLanded() throws {
        var server = historyWithNewNight()
        server.evenings["new"]?.stopIds = ["s-new", "s-gone"]
        server.items["s-gone"] = Venue(id: "s-gone", name: "Gone", category: .drinks, eveningId: "new", bucket: .fine)
        server.catRanks[.drinks] = ["s-gone"]
        server.highlights.insert("s-gone")

        var phone = historyWithNewNight()
        phone.evenings["new"]?.title = "Renamed"
        phone.evenings["new"]?.date = "2026-12-07"
        phone.items["s-new"]?.name = "Gamma Bar"
        phone.highlights.remove("s-new")
        phone.items["s-added"] = Venue(id: "s-added", name: "Added", category: .coffee, eveningId: "new", bucket: nil)
        phone.evenings["new"]?.stopIds = ["s-added", "s-new"]
        let pending = try XCTUnwrap(PendingNight(nightId: "new", in: phone, ownerId: owner, tags: [], createdAt: logged))

        let merged = mergeLibrary(server: server, local: phone, pending: [pending])
        XCTAssertEqual(merged.evenings["new"]?.title, "Renamed")
        XCTAssertEqual(merged.evenings["new"]?.date, "2026-12-07")
        XCTAssertEqual(merged.evenings["new"]?.stopIds, ["s-added", "s-new"])
        XCTAssertEqual(merged.items["s-new"]?.name, "Gamma Bar")
        XCTAssertEqual(merged.items["s-new"]?.bucket, .loved, "the server's rank is kept")
        XCTAssertFalse(merged.highlights.contains("s-new"))
        XCTAssertNil(merged.items["s-gone"], "removed on the phone")
        XCTAssertEqual(merged.catRanks[.drinks], [])
        XCTAssertFalse(merged.highlights.contains("s-gone"))
        XCTAssertEqual(merged.items["s-added"]?.eveningId, "new")
        XCTAssertEqual(merged.eveningRank, ["a", "new", "b"])
        XCTAssertEqual(merged.evenings.count, 3)

        // What the next send reads back is the phone's edit.
        let resent = pending.refreshed(from: merged)
        XCTAssertTrue(resent.sameDetails(as: pending))
    }

    func testMergeRebuildsTheOrderOfSeveralPendingNights() throws {
        var phone = serverHistory()
        for (id, i) in [("p1", 0), ("p2", 3)] {
            phone.evenings[id] = Evening(id: id, title: id, person: "P", date: "2026-12-08", stopIds: [])
            phone.eveningBucket[id] = .fine
            phone.eveningRank.insert(id, at: i)
        }
        XCTAssertEqual(phone.eveningRank, ["p1", "a", "b", "p2"])
        // Saved in the opposite order to their ranks.
        let pending = ["p2", "p1"].compactMap {
            PendingNight(nightId: $0, in: phone, ownerId: owner, tags: [], createdAt: logged)
        }
        let merged = mergeLibrary(server: serverHistory(), local: emptyDatabase(), pending: pending)
        XCTAssertEqual(merged.eveningRank, ["p1", "a", "b", "p2"])
    }

    func testMergeKeepsThePhonesFriendTagsForAPendingNight() throws {
        let phone = historyWithNewNight()
        let pending = try XCTUnwrap(PendingNight(nightId: "new", in: phone, ownerId: owner, tags: [], createdAt: logged))
        var local = emptyDatabase()
        let tag = NightTag(friend: SBFriend(id: "f1", username: "sam", displayName: nil, avatarUrl: nil), stopId: nil)
        local.nightTags["new"] = [tag]
        let merged = mergeLibrary(server: serverHistory(), local: local, pending: [pending])
        XCTAssertEqual(merged.nightTags["new"], [tag])
    }

    func testMergeWithNothingPendingIsTheServerHistory() {
        let merged = mergeLibrary(server: serverHistory(), local: historyWithNewNight(), pending: [])
        XCTAssertEqual(merged.eveningRank, ["a", "b"])
        XCTAssertNil(merged.evenings["new"], "a local night that isn't pending is not kept over the server")
    }

    // MARK: Fixtures

    /// Two nights on the server: a (Loved), b (Fine), one dinner stop each.
    private func serverHistory() -> AppDatabase {
        var db = emptyDatabase()
        db.evenings["a"] = Evening(id: "a", title: "A", person: "P", date: "2026-11-01", stopIds: ["s-a"])
        db.evenings["b"] = Evening(id: "b", title: "B", person: "P", date: "2026-11-02", stopIds: ["s-b"])
        db.items["s-a"] = Venue(id: "s-a", name: "Alpha", category: .dinner, eveningId: "a", bucket: .loved)
        db.items["s-b"] = Venue(id: "s-b", name: "Beta", category: .dinner, eveningId: "b", bucket: .fine)
        db.catRanks[.dinner] = ["s-a", "s-b"]
        db.eveningRank = ["a", "b"]
        db.eveningBucket = ["a": .loved, "b": .fine]
        return db
    }

    /// The server history plus a new night ranked between a and b, its stop best in Dinner.
    private func historyWithNewNight() -> AppDatabase {
        var db = serverHistory()
        db.evenings["new"] = Evening(id: "new", title: "New", person: "Q", date: "2026-12-08", stopIds: ["s-new"])
        db.items["s-new"] = Venue(id: "s-new", name: "Gamma", category: .dinner, eveningId: "new",
                                  bucket: .loved, subtype: "Ramen", area: "SoMa", price: 2, timeMinutes: 1200)
        db.highlights.insert("s-new")
        db.catRanks[.dinner] = ["s-new", "s-a", "s-b"]
        db.eveningRank = ["a", "new", "b"]
        db.eveningBucket["new"] = .loved
        return db
    }

    // MARK: Log out

    func testLogOutSaysNightsOnlyOnThisPhoneAreKept() {
        XCTAssertNil(logOutNightsWarning(count: 0))
        XCTAssertEqual(logOutNightsWarning(count: 1),
                       "1 night is saved only on this phone. It'll stay here and sync when you log back in to this account.")
        XCTAssertEqual(logOutNightsWarning(count: 2),
                       "2 nights are saved only on this phone. They'll stay here and sync when you log back in to this account.")
    }

    /// Log out: what's kept stays on disk, the stores still open on it (a send in flight) see and
    /// write nothing more, and the next log in to the same account finds it all again.
    func testClosingKeepsTheFilesButShutsStoresAlreadyOpen() {
        let before = PendingWriteStore(directory: dir, ownerId: owner)
        before.save(sampleNight(id: "a"), photos: [(photo("p1", night: "a"), Data([1]))])
        before.hold(sampleHeld(id: "h"), photos: ["t1": [Data([2])]])
        XCTAssertFalse(before.isClosed)

        PendingWriteStore.close(directory: dir, ownerId: owner)
        XCTAssertTrue(before.isClosed)
        XCTAssertNil(before.pendingNight(id: "a"), "a send in flight stops here")
        XCTAssertNil(before.photoData(id: "p1"))
        before.recordFailure(id: "a", reason: "late")
        before.removeNight(id: "a")
        before.removePhotos(ids: ["p1"])
        before.removeOrphanPhotos()
        before.save(sampleNight(id: "late"))
        before.hold(sampleHeld(id: "late-held"))
        XCTAssertFalse(before.hasUnsent)

        let back = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertFalse(back.isClosed)
        XCTAssertEqual(back.nights, [sampleNight(id: "a")])
        XCTAssertEqual(back.held.map { $0.id }, ["h"])
        XCTAssertEqual(back.heldPhotos(nightId: "h", tmpId: "t1"), [Data([2])])
        XCTAssertEqual(back.photoData(id: "p1"), Data([1]))

        back.save(sampleNight(id: "b"))
        before.save(sampleNight(id: "later"))
        XCTAssertTrue(before.isClosed, "logging back in doesn't reopen the old session's store")
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).nights.map { $0.id }, ["a", "b"])
    }

    /// Discarding a held night from the old session's screen (a reset link switched accounts under
    /// it) must not delete the photos kept for that account.
    func testDiscardingAHeldNightOnAClosedStoreLeavesItsPhotos() {
        let before = PendingWriteStore(directory: dir, ownerId: owner)
        before.hold(sampleHeld(id: "h"), photos: ["t1": [Data([2])]])
        PendingWriteStore.close(directory: dir, ownerId: owner)

        XCTAssertNil(before.heldNight(id: "h"))
        before.removeHeld(id: "h")

        let back = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(back.held.map { $0.id }, ["h"])
        XCTAssertEqual(back.heldPhotos(nightId: "h", tmpId: "t1"), [Data([2])])
    }

    // MARK: Pending nights' photos (BB-32)

    /// The app closes before the night's photos went up: a new store on the same folder has them,
    /// each with its night and stop.
    func testPhotosOfAPendingNightSurviveARelaunch() {
        let ofStop = photo("p1", night: "a", stop: "a-s")
        let ofNight = photo("p2", night: "a")
        PendingWriteStore(directory: dir, ownerId: owner)
            .save(sampleNight(id: "a"), photos: [(ofStop, Data([1])), (ofNight, Data([2, 2]))])

        let relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        relaunched.removeOrphanPhotos()
        XCTAssertEqual(relaunched.nights.map { $0.id }, ["a"])
        XCTAssertEqual(relaunched.photos, [ofStop, ofNight])
        XCTAssertEqual(relaunched.photoData(id: "p1"), Data([1]))
        XCTAssertEqual(relaunched.photoData(id: "p2"), Data([2, 2]))
        XCTAssertEqual(photoFiles(), ["a/a-s/p1.jpg", "a/night/p2.jpg"], "kept by night, then stop")
    }

    /// The night saves before its photos do: they wait on their own until each is uploaded.
    func testPhotosStayAfterTheirNightIsSavedUntilTheyAreRemoved() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(sampleNight(id: "a"), photos: [(photo("p1", night: "a"), Data([1])), (photo("p2", night: "a"), Data([2]))])
        store.removeNight(id: "a")
        XCTAssertTrue(store.hasUnsent, "its photos still have to go up")
        store.removePhotos(ids: ["p1"])

        let relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(relaunched.photos.map { $0.id }, ["p2"])
        XCTAssertNil(relaunched.photoData(id: "p1"))
        XCTAssertEqual(photoFiles(), ["a/night/p2.jpg"])

        relaunched.removePhotos(ids: ["p2"])
        XCTAssertFalse(relaunched.hasUnsent)
        XCTAssertEqual(photoFiles(), [])
        XCTAssertFalse(PendingWriteStore(directory: dir, ownerId: owner).hasUnsent)
    }

    func testKeepingTheSamePhotoTwiceKeepsOne() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.addPhotos([(photo("p1", night: "a"), Data([1]))])
        store.addPhotos([(photo("p1", night: "a"), Data([9]))])
        XCTAssertEqual(store.photos.count, 1)
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).photoData(id: "p1"), Data([9]))
        XCTAssertEqual(photoFiles(), ["a/night/p1.jpg"])
    }

    func testAPhotosUploadProgressIsKeptOnDisk() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.addPhotos([(photo("p1", night: "a"), Data([1]))])
        var sent = photo("p1", night: "a")
        sent.url = "https://example.test/p1.jpg"
        sent.attempts = 2
        store.updatePhoto(sent)
        store.updatePhoto(photo("unknown", night: "a"))
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).photos, [sent])
    }

    /// A crash between writing a photo and recording it leaves a file nothing points to; a lost
    /// file leaves a record with no photo. Both go. Photos with a record, and another account's, stay.
    func testOrphanedPhotosAreCleanedUp() throws {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.addPhotos([(photo("keep", night: "a"), Data([1])), (photo("lost", night: "a"), Data([2]))])
        let other = PendingWriteStore(directory: dir, ownerId: otherOwner)
        other.addPhotos([(photo("theirs", night: "x"), Data([3]))])
        try FileManager.default.removeItem(at: photoFolder(owner).appendingPathComponent("a/night/lost.jpg"))
        for stray in ["a/night/stray.jpg", "gone/s1/stray.jpg"] {
            let url = photoFolder(owner).appendingPathComponent(stray)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([0]).write(to: url)
        }

        let relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        relaunched.removeOrphanPhotos()
        XCTAssertEqual(relaunched.photos.map { $0.id }, ["keep"])
        XCTAssertEqual(photoFiles(), ["a/night/keep.jpg"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: photoFolder(owner).appendingPathComponent("gone").path))
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: owner).photos.map { $0.id }, ["keep"])
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: otherOwner).photoData(id: "theirs"), Data([3]))
    }

    /// With the record set aside as unreadable, every photo looks like an orphan. None is deleted,
    /// on that launch or a later one.
    func testNoPhotoIsDeletedWhenTheRecordsCantBeRead() throws {
        PendingWriteStore(directory: dir, ownerId: owner).addPhotos([(photo("p1", night: "a"), Data([1]))])
        try Data("not json".utf8).write(to: PendingWriteStore.fileURL(directory: dir, ownerId: owner))

        let relaunched = PendingWriteStore(directory: dir, ownerId: owner)
        relaunched.removeOrphanPhotos()
        XCTAssertEqual(photoFiles(), ["a/night/p1.jpg"])
        relaunched.save(sampleNight(id: "b"))
        PendingWriteStore(directory: dir, ownerId: owner).removeOrphanPhotos()
        XCTAssertEqual(photoFiles(), ["a/night/p1.jpg"])
    }

    func testAnotherAccountSeesNoPhotosAndDeletingItLeavesThem() {
        PendingWriteStore(directory: dir, ownerId: owner)
            .save(sampleNight(id: "a"), photos: [(photo("p1", night: "a"), Data([1]))])
        let other = PendingWriteStore(directory: dir, ownerId: otherOwner)
        other.removeOrphanPhotos()
        XCTAssertFalse(other.hasUnsent)
        XCTAssertNil(other.photoData(id: "p1"))
        other.addPhotos([(photo("p9", night: "x"), Data([9]))])
        PendingWriteStore.close(directory: dir, ownerId: otherOwner)
        PendingWriteStore.removeAll(directory: dir, ownerId: otherOwner)
        XCTAssertFalse(FileManager.default.fileExists(atPath: photoFolder(otherOwner).path))

        let mine = PendingWriteStore(directory: dir, ownerId: owner)
        XCTAssertEqual(mine.nights.map { $0.id }, ["a"])
        XCTAssertEqual(mine.photoData(id: "p1"), Data([1]))
    }

    func testDeletingTheAccountDeletesItsPendingPhotos() {
        let store = PendingWriteStore(directory: dir, ownerId: owner)
        store.save(sampleNight(id: "a"), photos: [(photo("p1", night: "a"), Data([1]))])
        PendingWriteStore.removeAll(directory: dir, ownerId: owner)
        store.addPhotos([(photo("late", night: "a"), Data([2]))])
        XCTAssertFalse(FileManager.default.fileExists(atPath: photoFolder(owner).path))
        XCTAssertFalse(PendingWriteStore(directory: dir, ownerId: owner).hasUnsent)
    }

    func testMemoryOnlyStoreKeepsPhotosForThisRun() {
        let store = PendingWriteStore(directory: nil, ownerId: owner)
        store.save(sampleNight(id: "a"), photos: [(photo("p1", night: "a"), Data([1]))])
        XCTAssertEqual(store.photoData(id: "p1"), Data([1]))
        store.removePhotos(ids: ["p1"])
        XCTAssertNil(store.photoData(id: "p1"))
    }

    private let otherOwner = "22222222-2222-2222-2222-222222222222"

    private func photo(_ id: String, night: String, stop: String? = nil) -> PendingPhoto {
        PendingPhoto(id: id, nightId: night, stopId: stop, stopName: stop == nil ? nil : "Spot",
                     sortOrder: stop == nil ? nil : 0)
    }

    private func photoFolder(_ ownerId: String) -> URL {
        dir.appendingPathComponent("pending-photos/\(ownerId)", isDirectory: true)
    }

    /// Every photo file kept for `owner`, as paths inside its folder.
    private func photoFiles() -> [String] {
        ((try? FileManager.default.subpathsOfDirectory(atPath: photoFolder(owner).path)) ?? [])
            .filter { $0.hasSuffix(".jpg") }.sorted()
    }

    private func sampleNight(id: String) -> PendingNight {
        PendingNight(id: id, ownerId: owner, title: "T", person: "P", date: "2026-12-08",
                     score: 8.1, bucket: .loved, rankIndex: 0,
                     stops: [PendingStop(id: "\(id)-s", name: "Spot", category: .drinks,
                                         highlight: true, timeMinutes: 1260,
                                         latitude: 37.7, longitude: -122.4,
                                         bucket: .loved, categoryRank: 0)],
                     tags: [PendingTag(taggedUserId: "f1", stopId: nil)],
                     createdAt: logged)
    }

    private func sampleHeld(id: String) -> HeldNight {
        HeldNight(id: id, ownerId: owner, title: "Held", person: "P", date: "2026-12-08",
                  stops: [HeldStop(tmpId: "t1", name: "One", category: .dinner, timeMinutes: 1140),
                          HeldStop(tmpId: "t2", name: "Two", category: .drinks, timeMinutes: 1230)],
                  taggedFromNightId: friendsNight, createdAt: logged)
    }
}
