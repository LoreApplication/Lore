import XCTest
@testable import LoreCore

/// The night outbox on disk (`NightOutbox`), its records (`OutboxNight`) and its backoff
/// (`OutboxRetryPolicy`). Everything runs in a temporary folder; nothing touches the network.
final class NightOutboxTests: XCTestCase {
    private let a = "77777777-7777-4777-8777-777777777777"
    private let b = "88888888-8888-4888-8888-888888888888"
    private let n1 = "33333333-3333-4333-8333-333333333333"
    private let n2 = "44444444-4444-4444-8444-444444444444"
    private let s1 = "55555555-5555-4555-8555-555555555555"
    private let s2 = "66666666-6666-4666-8666-666666666666"
    private let friend = "99999999-9999-4999-8999-999999999999"
    private var root: URL!
    private var outbox: NightOutbox!

    override func setUp() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("NightOutboxTests-\(UUID().uuidString)", isDirectory: true)
        outbox = NightOutbox(root: root)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func night(_ id: String, owner: String, at seconds: TimeInterval = 1_000,
                       title: String = "Night", stops: [String] = []) -> OutboxNight {
        OutboxNight(ownerId: owner,
                    evening: Evening(id: id, title: title, person: "", date: "2026-12-09", stopIds: stops),
                    stops: stops.map { Venue(id: $0, name: "Stop \($0.prefix(2))", category: .drinks, eveningId: id, bucket: .loved) },
                    bucket: .loved, rankIndex: 0, createdAt: Date(timeIntervalSince1970: seconds))
    }

    // MARK: Keeping and reading

    func testASavedNightComesBackWithEverythingItsSendNeeds() {
        var n = night(n1, owner: a, stops: [s1, s2])
        n.tags = [OutboxTag(taggedUserId: friend, stopId: s2)]
        n.photos = [OutboxPhoto(id: "p1"), OutboxPhoto(id: "p2", stopId: s1, stopName: "Dante", sortOrder: 0)]
        n.taggedFromNightId = n2
        XCTAssertTrue(outbox.save(n))

        let back = NightOutbox(root: root).night(n1, ownerId: a)
        XCTAssertEqual(back?.evening.title, "Night")
        XCTAssertEqual(back?.stops.map(\.id), [s1, s2])
        XCTAssertEqual(back?.tags, [OutboxTag(taggedUserId: friend, stopId: s2)])
        XCTAssertEqual(back?.photos.map(\.id), ["p1", "p2"])
        XCTAssertEqual(back?.nightPhotos.map(\.id), ["p1"])
        XCTAssertEqual(back?.stopPhotos.map(\.id), ["p2"])
        XCTAssertEqual(back?.taggedFromNightId, n2)
        XCTAssertEqual(back?.state, .waiting)
    }

    func testNightsComeBackOldestFirstAndASaveAgainKeepsItsPlace() {
        XCTAssertTrue(outbox.save(night(n2, owner: a, at: 2_000)))
        XCTAssertTrue(outbox.save(night(n1, owner: a, at: 1_000)))
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1, n2])

        XCTAssertTrue(outbox.save(night(n1, owner: a, at: 1_000, title: "Edited")))
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1, n2], "replaced, not added")
        XCTAssertEqual(outbox.night(n1, ownerId: a)?.evening.title, "Edited")
        XCTAssertEqual(outbox.count(for: a), 2)
    }

    func testTheFileIsWholeVersionedJSONWithNoTemporaryFileLeft() throws {
        XCTAssertTrue(outbox.save(night(n1, owner: a)))
        let folder = try XCTUnwrap(outbox.accountFolder(a))
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(names, ["outbox.json"])
        let data = try Data(contentsOf: folder.appendingPathComponent("outbox.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["schemaVersion"] as? Int, NightOutbox.schemaVersion)
        XCTAssertEqual(json["ownerId"] as? String, a)
    }

    // MARK: Accounts

    func testEachAccountSeesOnlyItsOwnNights() throws {
        XCTAssertTrue(outbox.save(night(n1, owner: a)))
        XCTAssertTrue(outbox.save(night(n2, owner: b)))
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1])
        XCTAssertEqual(outbox.nights(for: b).map(\.id), [n2])
        XCTAssertNil(outbox.night(n1, ownerId: b), "B can't reach A's night by its id")
    }

    func testARecordNamingAnotherAccountIsNeverReadForThisOne() throws {
        // B's night written into A's file (a copied backup, a bug): A never sees it.
        let foreign = NightOutbox.FileBody(schemaVersion: 1, ownerId: a, nights: [night(n2, owner: b), night(n1, owner: a)])
        let url = try XCTUnwrap(outbox.fileURL(a))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(foreign).write(to: url)
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1])
    }

    func testDeleteAccountRemovesOnlyThatAccount() {
        XCTAssertTrue(outbox.save(night(n1, owner: a)))
        XCTAssertTrue(outbox.writePhoto(Data([1]), photoId: "p", ownerId: a))
        XCTAssertTrue(outbox.save(night(n2, owner: b)))
        outbox.removeAll(ownerId: a)
        XCTAssertTrue(outbox.nights(for: a).isEmpty)
        XCTAssertEqual(outbox.nights(for: b).map(\.id), [n2])
        XCTAssertFalse(FileManager.default.fileExists(atPath: outbox.accountFolder(a)!.path))
    }

    func testIdsCantLeaveTheirFolder() {
        XCTAssertNil(outbox.accountFolder("../../"))
        XCTAssertEqual(NightOutbox.safeName("../Ab-1/"), "ab-1")
        XCTAssertFalse(outbox.writePhoto(Data([1]), photoId: "/", ownerId: a))
    }

    // MARK: Crash safety and schema

    func testAnUnreadableFileIsSetAsideNotWrittenOver() throws {
        let url = try XCTUnwrap(outbox.fileURL(a))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ half a fi".utf8).write(to: url)
        var errors = 0
        outbox.onError = { _, _ in errors += 1 }

        XCTAssertTrue(outbox.nights(for: a).isEmpty)
        XCTAssertEqual(errors, 1)
        let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertTrue(names.contains { $0.hasPrefix("outbox.unreadable-") }, "kept: \(names)")

        XCTAssertTrue(outbox.save(night(n1, owner: a)))
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1])
        let after = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertTrue(after.contains { $0.hasPrefix("outbox.unreadable-") }, "still kept: \(after)")
    }

    /// The nights in the file set aside still name their photos, so the sweep leaves them.
    func testPhotosOfAFileSetAsideAreNotSwept() throws {
        var n = night(n1, owner: a)
        n.photos = [OutboxPhoto(id: "kept-photo")]
        XCTAssertTrue(outbox.writePhoto(Data([1]), photoId: "kept-photo", ownerId: a))
        outbox.save(n)
        try Data("not json".utf8).write(to: XCTUnwrap(outbox.fileURL(a)))
        XCTAssertTrue(outbox.nights(for: a).isEmpty)
        outbox.removeOrphanPhotos(ownerId: a)
        XCTAssertNotNil(outbox.photoData(OutboxPhoto(id: "kept-photo"), ownerId: a))
    }

    func testAFileFromANewerAppIsSetAsideNotRead() throws {
        let url = try XCTUnwrap(outbox.fileURL(a))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"schemaVersion": 99, "ownerId": "x", "nights": [], "somethingNew": true}"#.utf8).write(to: url)
        XCTAssertThrowsError(try NightOutbox.decode(Data(contentsOf: url))) { error in
            XCTAssertEqual(error as? NightOutbox.SchemaError, .newer(99))
        }
        XCTAssertTrue(outbox.nights(for: a).isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertTrue(names.contains { $0.hasPrefix("outbox.unreadable-") })
        XCTAssertFalse(names.contains("outbox.json"))
    }

    func testAFileWithNoVersionIsUnreadable() {
        XCTAssertThrowsError(try NightOutbox.decode(Data(#"{"nights": []}"#.utf8))) { error in
            XCTAssertEqual(error as? NightOutbox.SchemaError, .unreadable)
        }
    }

    func testAWriteThatFailsSaysSoAndKeepsWhatWasThere() throws {
        XCTAssertTrue(outbox.save(night(n1, owner: a)))
        // The account folder is replaced by a plain file, so nothing can be written in it.
        let blocked = NightOutbox(root: root.appendingPathComponent("blocked"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data([0]).write(to: root.appendingPathComponent("blocked"))
        var errors = 0
        blocked.onError = { _, _ in errors += 1 }
        XCTAssertFalse(blocked.save(night(n2, owner: a)))
        XCTAssertGreaterThan(errors, 0)
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1])
    }

    // MARK: A file that is there but can't be read right now

    /// Data loss (Noah's review of #280): while the phone is locked before its first unlock (file
    /// protection), or on a brief disk error, reading the file fails though it is still there.
    /// That used to read as "no nights", and the next save wrote a file holding only the new
    /// night over every other waiting night of the account. Now nothing is written over it: the
    /// save waits in memory and is written, on top of what was there, once the file reads again.
    func testASaveWhileTheFileCantBeReadNeverWritesOverIt() throws {
        XCTAssertTrue(outbox.save(night(n1, owner: a, at: 1_000)))
        XCTAssertTrue(outbox.save(night(n2, owner: a, at: 2_000)))
        let url = try XCTUnwrap(outbox.fileURL(a))
        let before = try Data(contentsOf: url)

        // Locked: the file is there, but reading it fails.
        let n3 = "12121212-1212-4212-8212-121212121212"
        var errors: [String] = []
        outbox.onError = { _, source in errors.append(source) }
        outbox.readData = { _ in throw CocoaError(.fileReadNoPermission) }
        XCTAssertFalse(outbox.save(night(n3, owner: a, at: 3_000)), "not on disk yet")
        XCTAssertNil(outbox.update(n1, ownerId: a) { $0.evening.title = "Edited" })
        outbox.updateAll(ownerId: a) { $0.attempts = 5 }
        outbox.remove(n2, ownerId: a)
        outbox.removeOrphanPhotos(ownerId: a)
        XCTAssertTrue(outbox.nights(for: a).isEmpty, "unknown, read as nothing to send for now")
        XCTAssertEqual(try Data(contentsOf: url), before, "never written over")
        XCTAssertTrue(outbox.hasPendingChanges(for: a))
        XCTAssertTrue(errors.contains("NightOutbox.read"))
        let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertFalse(names.contains { $0.hasPrefix("outbox.unreadable-") }, "not set aside either: \(names)")

        // Unlocked: the first read writes the waiting changes, in order, over what was there.
        outbox.readData = { try Data(contentsOf: $0) }
        let back = outbox.nights(for: a)
        XCTAssertEqual(back.map(\.id), [n1, n3], "n1 kept, n3 added, n2 removed")
        XCTAssertEqual(back.first?.evening.title, "Edited")
        XCTAssertEqual(back.map(\.attempts), [5, 5])
        XCTAssertFalse(outbox.hasPendingChanges(for: a))
        XCTAssertEqual(NightOutbox(root: root).nights(for: a).map(\.id), [n1, n3], "and on disk")
    }

    /// The same with real file permissions, as near as macOS gets to iOS file protection.
    func testAFileWithNoReadPermissionIsNotWrittenOver() throws {
        try XCTSkipIf(getuid() == 0, "root reads any file")
        XCTAssertTrue(outbox.save(night(n1, owner: a)))
        let url = try XCTUnwrap(outbox.fileURL(a))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }

        XCTAssertFalse(outbox.save(night(n2, owner: a, at: 2_000)))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1, n2], "both: nothing was lost")
    }

    /// No file at all is still "no nights": the first save of an account writes one.
    func testNoFileStillMeansNoNights() throws {
        outbox.readData = { _ in throw CocoaError(.fileReadNoSuchFile) }
        XCTAssertTrue(outbox.nights(for: a).isEmpty)
        XCTAssertFalse(outbox.hasPendingChanges(for: a))
        XCTAssertTrue(outbox.save(night(n1, owner: a)))
        outbox.readData = { try Data(contentsOf: $0) }
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1])
    }

    /// A photo whose record can't be written stays on disk, and the sweep leaves it alone while a
    /// change is still waiting (the waiting record may name it).
    func testPhotosStayWhileTheirRecordWaits() throws {
        var n = night(n1, owner: a)
        n.photos = [OutboxPhoto(id: "p1")]
        XCTAssertTrue(outbox.writePhoto(Data([1]), photoId: "p1", ownerId: a))
        XCTAssertTrue(outbox.save(n))
        XCTAssertTrue(outbox.writePhoto(Data([2]), photoId: "p2", ownerId: a))
        outbox.readData = { _ in throw CocoaError(.fileReadUnknown) }
        n.photos.append(OutboxPhoto(id: "p2"))
        XCTAssertFalse(outbox.save(n))
        outbox.dropPhoto("p1", nightId: n1, ownerId: a)
        XCTAssertNotNil(outbox.photoData(OutboxPhoto(id: "p1"), ownerId: a), "its record still names it")

        outbox.readData = { try Data(contentsOf: $0) }
        outbox.removeOrphanPhotos(ownerId: a)
        XCTAssertEqual(outbox.night(n1, ownerId: a)?.photos.map(\.id), ["p2"])
        XCTAssertNotNil(outbox.photoData(OutboxPhoto(id: "p2"), ownerId: a))
        XCTAssertNil(outbox.photoData(OutboxPhoto(id: "p1"), ownerId: a), "swept once nothing names it")
    }

    func testDeleteAccountDropsChangesStillWaiting() {
        XCTAssertTrue(outbox.save(night(n1, owner: a)))
        outbox.readData = { _ in throw CocoaError(.fileReadUnknown) }
        XCTAssertFalse(outbox.save(night(n2, owner: a)))
        outbox.removeAll(ownerId: a)
        outbox.readData = { try Data(contentsOf: $0) }
        XCTAssertTrue(outbox.nights(for: a).isEmpty)
        XCTAssertFalse(outbox.hasPendingChanges(for: a))
    }

    func testUpdateCanAddTheRecordItChanges() {
        let made = outbox.update(n1, ownerId: a, creating: night(n1, owner: a)) { $0.attempts = 2 }
        XCTAssertEqual(made?.attempts, 2)
        let again = outbox.update(n1, ownerId: a, creating: night(n1, owner: a)) { $0.attempts += 1 }
        XCTAssertEqual(again?.attempts, 3, "changed in place, not made again")
        XCTAssertEqual(outbox.count(for: a), 1)
    }

    // MARK: A night on the server with writes still to send

    /// A tag that didn't save with its night (Noah's review of #280): the record stays, marked
    /// `nightSaved`, holding only what is left, and is retried with the backoff but never turned
    /// into a draft, since the night isn't "saved only on this phone".
    func testANightOnTheServerKeepsWhatIsLeftAndIsNeverADraft() throws {
        var n = night(n1, owner: a, stops: [s1])
        n.tags = [OutboxTag(taggedUserId: friend, stopId: nil), OutboxTag(taggedUserId: b, stopId: s1)]
        n.recordFailure("offline", at: Date(timeIntervalSince1970: 0), random: 0)
        XCTAssertFalse(n.nightSaved)

        n.markNightSaved(tagsLeft: [OutboxTag(taggedUserId: b, stopId: s1)])
        XCTAssertTrue(n.nightSaved)
        XCTAssertEqual(n.tags, [OutboxTag(taggedUserId: b, stopId: s1)], "only what didn't land")
        XCTAssertEqual(n.attempts, 0, "counted again from here")

        let t0 = Date(timeIntervalSince1970: 1_000)
        for _ in 0..<50 { n.recordFailure("tag failed", at: t0, random: 1) }
        XCTAssertEqual(n.state, .waiting, "never a draft")
        XCTAssertEqual(n.nextAttemptAt, t0.addingTimeInterval(15 * 60), "waits at most the cap")
        XCTAssertFalse(n.isDue(at: t0))
        XCTAssertTrue(n.isDue(at: t0.addingTimeInterval(15 * 60)))
        XCTAssertFalse(OutboxRetryPolicy.savedNightLeftovers.isExhausted(attempts: 10_000))

        XCTAssertTrue(outbox.save(n))
        let back = try XCTUnwrap(NightOutbox(root: root).night(n1, ownerId: a))
        XCTAssertTrue(back.nightSaved)
        XCTAssertEqual(back.tags, n.tags)
        XCTAssertTrue(back.refreshed(from: emptyDatabase()).nightSaved)
    }

    /// Files written before `nightSaved` existed read as nights not on the server yet.
    func testARecordWithoutTheSavedFlagReadsAsNotSaved() throws {
        XCTAssertTrue(outbox.save(night(n1, owner: a)))
        let url = try XCTUnwrap(outbox.fileURL(a))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("savedOnServer"), "not written while false")
        XCTAssertEqual(outbox.night(n1, ownerId: a)?.nightSaved, false)
    }

    // MARK: Photos

    func testAPhotoLeavesTheRecordThenItsFile() throws {
        var n = night(n1, owner: a)
        n.photos = [OutboxPhoto(id: "p1"), OutboxPhoto(id: "p2")]
        XCTAssertTrue(outbox.writePhoto(Data([1, 2]), photoId: "p1", ownerId: a))
        XCTAssertTrue(outbox.writePhoto(Data([3]), photoId: "p2", ownerId: a))
        XCTAssertTrue(outbox.save(n))
        XCTAssertEqual(outbox.photoData(OutboxPhoto(id: "p1"), ownerId: a), Data([1, 2]))

        outbox.dropPhoto("p1", nightId: n1, ownerId: a)
        XCTAssertEqual(outbox.night(n1, ownerId: a)?.photos.map(\.id), ["p2"])
        XCTAssertNil(outbox.photoData(OutboxPhoto(id: "p1"), ownerId: a))

        outbox.dropPhoto("p2", ownerId: a)
        XCTAssertEqual(outbox.night(n1, ownerId: a)?.photos.map(\.id), [])
        let left = try FileManager.default.contentsOfDirectory(atPath: outbox.photoFolder(a)!.path)
        XCTAssertTrue(left.isEmpty)
    }

    func testAnotherAccountCantDropAPhoto() {
        var n = night(n1, owner: a)
        n.photos = [OutboxPhoto(id: "p1")]
        XCTAssertTrue(outbox.writePhoto(Data([1]), photoId: "p1", ownerId: a))
        XCTAssertTrue(outbox.save(n))
        outbox.dropPhoto("p1", nightId: n1, ownerId: b)
        outbox.remove(n1, ownerId: b)
        XCTAssertEqual(outbox.night(n1, ownerId: a)?.photos.map(\.id), ["p1"])
        XCTAssertNotNil(outbox.photoData(OutboxPhoto(id: "p1"), ownerId: a))
    }

    func testRemovingANightTakesItsPhotos() throws {
        var n = night(n1, owner: a)
        n.photos = [OutboxPhoto(id: "p1")]
        XCTAssertTrue(outbox.writePhoto(Data([1]), photoId: "p1", ownerId: a))
        XCTAssertTrue(outbox.save(n))
        XCTAssertTrue(outbox.save(night(n2, owner: a, at: 2_000)))
        outbox.remove(n1, ownerId: a)
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n2])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outbox.photoFolder(a)!.path).isEmpty)
    }

    func testAPhotoNoRecordNamesIsSweptAway() throws {
        var n = night(n1, owner: a)
        n.photos = [OutboxPhoto(id: "kept")]
        XCTAssertTrue(outbox.writePhoto(Data([1]), photoId: "kept", ownerId: a))
        // Written, then the app stopped before its record.
        XCTAssertTrue(outbox.writePhoto(Data([2]), photoId: "orphan", ownerId: a))
        XCTAssertTrue(outbox.save(n))
        outbox.removeOrphanPhotos(ownerId: a)
        let left = try FileManager.default.contentsOfDirectory(atPath: outbox.photoFolder(a)!.path)
        XCTAssertEqual(left, ["kept.jpg"])
    }

    // MARK: Updating

    func testUpdateChangesOneNightAndUpdateAllEvery() {
        XCTAssertTrue(outbox.save(night(n1, owner: a)))
        XCTAssertTrue(outbox.save(night(n2, owner: a, at: 2_000)))
        let changed = outbox.update(n1, ownerId: a) { $0.evening.person = "Maya" }
        XCTAssertEqual(changed?.evening.person, "Maya")
        XCTAssertNil(outbox.update("nope", ownerId: a) { _ in })
        XCTAssertNil(outbox.update(n1, ownerId: b) { _ in }, "not B's")

        outbox.updateAll(ownerId: a) { $0.state = .draft }
        XCTAssertEqual(outbox.nights(for: a).map(\.state), [.draft, .draft])
    }

    // MARK: Records and the library

    private func library() -> AppDatabase {
        var db = emptyDatabase()
        let old = "11111111-1111-4111-8111-111111111111"
        db.evenings[old] = Evening(id: old, title: "Older", person: "", date: "2026-12-01", stopIds: ["old-stop"])
        db.items["old-stop"] = Venue(id: "old-stop", name: "Bar", category: .drinks, eveningId: old, bucket: .fine)
        db.catRanks[.drinks] = ["old-stop"]
        db.eveningRank = [old]
        db.eveningBucket = [old: .fine]
        return db
    }

    func testANightReadFromTheLibraryGoesBackInItsPlace() throws {
        var db = library()
        db.evenings[n1] = Evening(id: n1, title: "New", person: "", date: "2026-12-09", stopIds: [s1])
        db.items[s1] = Venue(id: s1, name: "Dante", category: .drinks, eveningId: n1, bucket: .loved)
        db.catRanks[.drinks]?.insert(s1, at: 0)
        db.highlights.insert(s1)
        db.eveningRank.insert(n1, at: 0)
        db.eveningBucket[n1] = .loved

        let kept = try XCTUnwrap(OutboxNight(nightId: n1, in: db, ownerId: a, createdAt: Date()))
        XCTAssertEqual(kept.rankIndex, 0)
        XCTAssertEqual(kept.stopRanks, [s1: 0])
        XCTAssertEqual(kept.highlights, [s1])

        var fresh = library()
        kept.insert(into: &fresh)
        XCTAssertEqual(fresh.eveningRank.first, n1)
        XCTAssertEqual(fresh.catRanks[.drinks], [s1, "old-stop"])
        XCTAssertTrue(fresh.highlights.contains(s1))
        XCTAssertEqual(fresh.evenings[n1]?.stopIds, [s1])

        // Inserting again changes nothing.
        kept.insert(into: &fresh)
        XCTAssertEqual(fresh.eveningRank.filter { $0 == n1 }.count, 1)
        XCTAssertNil(OutboxNight(nightId: "missing", in: db, ownerId: a, createdAt: Date()))
    }

    func testRefreshedFollowsEditsAndKeepsSendState() throws {
        var db = library()
        db.evenings[n1] = Evening(id: n1, title: "New", person: "", date: "2026-12-09", stopIds: [])
        var kept = try XCTUnwrap(OutboxNight(nightId: n1, in: db, ownerId: a,
                                             tags: [OutboxTag(taggedUserId: friend, stopId: nil)],
                                             photos: [OutboxPhoto(id: "p")], createdAt: Date(timeIntervalSince1970: 5)))
        kept.recordFailure("offline", at: Date(timeIntervalSince1970: 10), random: 0)
        db.evenings[n1]?.title = "Edited"
        let fresh = kept.refreshed(from: db)
        XCTAssertEqual(fresh.evening.title, "Edited")
        XCTAssertEqual(fresh.attempts, 1)
        XCTAssertEqual(fresh.tags, kept.tags)
        XCTAssertEqual(fresh.photos, kept.photos)
        XCTAssertEqual(fresh.createdAt, Date(timeIntervalSince1970: 5))
        XCTAssertEqual(kept.refreshed(from: emptyDatabase()).evening.title, "New", "unchanged if gone")
    }

    /// #119: a tag is kept by its stop's id, so after the night is reordered it still goes to its
    /// own stop, at that stop's new place.
    func testATagFollowsItsStopThroughAReorder() {
        var n = night(n1, owner: a, stops: [s1, s2])
        n.tags = [OutboxTag(taggedUserId: friend, stopId: s1), OutboxTag(taggedUserId: b, stopId: nil)]
        n.stops.reverse()
        let placed = n.tagsWithStopIndex
        XCTAssertEqual(placed.map(\.tag.stopId), [s1, nil])
        XCTAssertEqual(placed.map(\.stopIndex), [1, nil])
        n.stops.removeAll { $0.id == s1 }
        XCTAssertEqual(n.tagsWithStopIndex.map(\.tag.taggedUserId), [b], "a removed stop's tag is left out")
    }

    func testAddTagsAddsEachOnce() {
        var n = night(n1, owner: a)
        n.addTags([OutboxTag(taggedUserId: friend, stopId: nil)])
        n.addTags([OutboxTag(taggedUserId: friend, stopId: nil), OutboxTag(taggedUserId: b, stopId: nil)])
        XCTAssertEqual(n.tags.map(\.taggedUserId), [friend, b])
    }

    // MARK: Backoff and the cap

    func testTheWaitDoublesWithJitterAndStopsAtTheCap() {
        let p = OutboxRetryPolicy(base: 5, cap: 60, maxAttempts: 8)
        XCTAssertEqual(p.delay(afterFailures: 0, random: 0.5), 0)
        XCTAssertEqual(p.delay(afterFailures: 1, random: 0), 2.5)
        XCTAssertEqual(p.delay(afterFailures: 1, random: 1), 5)
        XCTAssertEqual(p.delay(afterFailures: 2, random: 0), 5)
        XCTAssertEqual(p.delay(afterFailures: 3, random: 1), 20)
        XCTAssertEqual(p.delay(afterFailures: 5, random: 1), 60, "capped")
        XCTAssertEqual(p.delay(afterFailures: 500, random: 0), 30, "never overflows")
        XCTAssertEqual(p.delay(afterFailures: 2, random: 7), 10, "random is clamped")
    }

    func testAFailedSendWaitsThenAfterTheCapIsKeptAsADraft() {
        let p = OutboxRetryPolicy(base: 10, cap: 100, maxAttempts: 3)
        var n = night(n1, owner: a)
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(n.isDue(at: t0))

        n.recordFailure("No connection.", at: t0, policy: p, random: 0)
        XCTAssertEqual(n.attempts, 1)
        XCTAssertEqual(n.lastError, "No connection.")
        XCTAssertEqual(n.nextAttemptAt, t0.addingTimeInterval(5))
        XCTAssertFalse(n.isDue(at: t0.addingTimeInterval(4)))
        XCTAssertTrue(n.isDue(at: t0.addingTimeInterval(5)))

        n.recordFailure("No connection.", at: t0, policy: p, random: 0)
        XCTAssertEqual(n.state, .waiting)
        n.recordFailure("No connection.", at: t0, policy: p, random: 0)
        XCTAssertEqual(n.state, .draft, "kept, never dropped")
        XCTAssertNil(n.nextAttemptAt)
        XCTAssertFalse(n.isDue(at: t0.addingTimeInterval(10_000)), "a draft waits for a tap")

        n.resetForRetry()
        XCTAssertEqual(n.state, .waiting)
        XCTAssertEqual(n.attempts, 0)
        XCTAssertTrue(n.isDue(at: t0))
    }

    func testTheStandardPolicy() {
        let p = OutboxRetryPolicy.standard
        XCTAssertEqual(p.maxAttempts, 8)
        XCTAssertFalse(p.isExhausted(attempts: 7))
        XCTAssertTrue(p.isExhausted(attempts: 8))
        XCTAssertLessThanOrEqual(p.delay(afterFailures: 30, random: 1), 15 * 60)
    }

    /// #171's history load backoff: 2 s doubling to 5 minutes, never given up on.
    func testTheHistoryLoadBackoff() {
        let p = OutboxRetryPolicy.historyLoad
        XCTAssertEqual(p.delay(afterFailures: 1, random: 1), 2)
        XCTAssertEqual(p.delay(afterFailures: 2, random: 1), 4)
        XCTAssertEqual(p.delay(afterFailures: 20, random: 1), 300)
        XCTAssertGreaterThanOrEqual(p.delay(afterFailures: 20, random: 0), 150, "jitter never halves it more")
        XCTAssertFalse(p.isExhausted(attempts: 10_000))
    }

    func testOnly23505CountsAsAlreadySaved() {
        XCTAssertTrue(isAlreadySavedCode("23505"))
        XCTAssertFalse(isAlreadySavedCode("23503"))
        XCTAssertFalse(isAlreadySavedCode(nil))
    }

    // MARK: Idempotent resend

    /// A stand-in for the server: rows keyed by the ids the phone made, answering 23505 to a second
    /// insert of the same key, as Postgres does.
    private final class KeyedServer {
        var nights: Set<String> = []
        var stops: Set<String> = []
        var tags: Set<String> = []
        var photoObjects: Set<String> = []
        var inserts = 0
        var dropReplyAfterInserts = false

        struct Reply: Error { let code: String? }

        func insert(_ key: String, into table: inout Set<String>) throws {
            inserts += 1
            guard table.insert(key).inserted else { throw Reply(code: "23505") }
        }
    }

    /// Sends a kept night the way the app does: every row by its own id, 23505 counting as saved.
    private func send(_ n: OutboxNight, to server: KeyedServer, loseReply: Bool = false) throws {
        func write(_ key: String, _ table: inout Set<String>) throws {
            do { try server.insert(key, into: &table) } catch let r as KeyedServer.Reply where isAlreadySavedCode(r.code) {}
        }
        try write(n.id, &server.nights)
        for s in n.stops { try write(s.id, &server.stops) }
        for (t, _) in n.tagsWithStopIndex { try write("\(n.id)|\(t.taggedUserId)|\(t.stopId ?? "")", &server.tags) }
        for p in n.photos { try write(p.id, &server.photoObjects) }
        if loseReply { throw KeyedServer.Reply(code: nil) }
    }

    func testSendingAKeptNightTwiceStoresEachRowOnce() throws {
        var n = night(n1, owner: a, stops: [s1, s2])
        n.tags = [OutboxTag(taggedUserId: friend, stopId: s2)]
        n.photos = [OutboxPhoto(id: "p1")]
        XCTAssertTrue(outbox.save(n))
        let server = KeyedServer()

        // The first send lands, but its reply is lost: the night stays kept.
        XCTAssertThrowsError(try send(outbox.night(n1, ownerId: a)!, to: server, loseReply: true))
        outbox.update(n1, ownerId: a) { $0.recordFailure("lost", at: Date(), random: 0) }
        // Sent again (relaunch, reconnect): every row answers 23505 and counts as saved.
        XCTAssertNoThrow(try send(outbox.night(n1, ownerId: a)!, to: server))
        outbox.remove(n1, ownerId: a)

        XCTAssertEqual(server.nights, [n1])
        XCTAssertEqual(server.stops, [s1, s2])
        XCTAssertEqual(server.tags.count, 1)
        XCTAssertEqual(server.photoObjects, ["p1"])
        XCTAssertEqual(server.inserts, 10, "two tries of five rows")
        XCTAssertTrue(outbox.nights(for: a).isEmpty)
    }
}
