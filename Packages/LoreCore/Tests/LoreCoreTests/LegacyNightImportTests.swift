import XCTest
@testable import LoreCore

/// The one-time move of nights waiting in #252's `UnsentNightStore` and #171's `PendingWriteStore`
/// into the outbox. The old files are written here exactly as those stores wrote them (their
/// shapes are copied below, as they were), in a temporary Application Support folder.
final class LegacyNightImportTests: XCTestCase {
    private let a = "77777777-7777-4777-8777-777777777777"
    private let b = "88888888-8888-4888-8888-888888888888"
    private let n1 = "33333333-3333-4333-8333-333333333333"
    private let n2 = "44444444-4444-4444-8444-444444444444"
    private let held = "12121212-1212-4212-8212-121212121212"
    private let s1 = "55555555-5555-4555-8555-555555555555"
    private let s2 = "66666666-6666-4666-8666-666666666666"
    private let friend = "99999999-9999-4999-8999-999999999999"
    private var support: URL!
    private var outbox: NightOutbox!

    override func setUp() {
        support = FileManager.default.temporaryDirectory
            .appendingPathComponent("LegacyNightImportTests-\(UUID().uuidString)", isDirectory: true)
        outbox = NightOutbox(root: support.appendingPathComponent("NightOutbox", isDirectory: true))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: support)
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: support.appendingPathComponent(path).path)
    }

    // MARK: #252's files, as `UnsentNightStore` wrote them

    private struct UnsentTag: Encodable { let taggedUserId: String; let stopIndex: Int? }
    private struct UnsentNight: Encodable {
        let version: Int
        let ownerId: String
        let evening: Evening
        let stops: [Venue]
        let highlights: [String]
        let bucket: Bucket?
        let rankIndex: Int?
        let stopRanks: [String: Int]
        let taggedFromNightId: String?
        let tags: [UnsentTag]
        let photoFiles: [String]
        let savedAt: Date
    }

    private func writeUnsent(_ night: String, owner: String, folder: String? = nil, photos: [Data] = [],
                             tags: [UnsentTag] = [], savedAt: TimeInterval = 1_000) throws {
        let dir = support.appendingPathComponent("UnsentNights/\(folder ?? owner.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var files: [String] = []
        for (i, data) in photos.enumerated() {
            let file = "\(night)-\(i).jpg"
            try data.write(to: dir.appendingPathComponent(file))
            files.append(file)
        }
        let record = UnsentNight(
            version: 1, ownerId: owner,
            evening: Evening(id: night, title: "Offline night", person: "Maya", date: "2026-12-09", stopIds: [s1, s2]),
            stops: [Venue(id: s1, name: "Dante", category: .drinks, eveningId: night, bucket: .loved, timeMinutes: 1200),
                    Venue(id: s2, name: "Lilia", category: .dinner, eveningId: night, bucket: .fine, timeMinutes: 1140)],
            highlights: [s1], bucket: .loved, rankIndex: 0, stopRanks: [s1: 0, s2: 3],
            taggedFromNightId: nil, tags: tags, photoFiles: files, savedAt: Date(timeIntervalSince1970: savedAt))
        try JSONEncoder().encode(record).write(to: dir.appendingPathComponent("\(night).json"))
    }

    func testANightKeptByUnsentNightStoreMovesOverWithItsPhotosAndTags() throws {
        try writeUnsent(n1, owner: a, photos: [Data([1, 2]), Data([3])],
                        tags: [UnsentTag(taggedUserId: friend, stopIndex: nil), UnsentTag(taggedUserId: b, stopIndex: 1)])
        var ids = ["photo-1", "photo-2"]
        let report = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox,
                                                   newId: { ids.removeFirst() })

        XCTAssertEqual(report.imported, 1)
        XCTAssertTrue(report.finished)
        let moved = try XCTUnwrap(outbox.night(n1, ownerId: a))
        XCTAssertEqual(moved.evening.title, "Offline night")
        XCTAssertEqual(moved.evening.person, "Maya")
        XCTAssertEqual(moved.stops.map(\.id), [s1, s2])
        XCTAssertEqual(moved.highlights, [s1])
        XCTAssertEqual(moved.bucket, .loved)
        XCTAssertEqual(moved.rankIndex, 0)
        XCTAssertEqual(moved.stopRanks, [s1: 0, s2: 3])
        XCTAssertEqual(moved.createdAt, Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(moved.state, .waiting)
        XCTAssertEqual(moved.tags, [OutboxTag(taggedUserId: friend, stopId: nil), OutboxTag(taggedUserId: b, stopId: s2)],
                       "a stop tag now names its stop")
        XCTAssertEqual(moved.photos.map(\.id), ["photo-1", "photo-2"])
        XCTAssertEqual(moved.photos.map { outbox.photoData($0, ownerId: a) }, [Data([1, 2]), Data([3])])
        XCTAssertFalse(exists("UnsentNights"), "the old store is gone once everything is across")
        XCTAssertTrue(exists("NightOutbox/\(LegacyNightImport.doneMarker)"))
    }

    func testEachAccountsNightsStayWithThatAccount() throws {
        try writeUnsent(n1, owner: a)
        try writeUnsent(n2, owner: b, savedAt: 2_000)
        LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1])
        XCTAssertEqual(outbox.nights(for: b).map(\.id), [n2])
    }

    func testARecordInAnotherAccountsFolderIsLeftWhereItIs() throws {
        // A's folder holds a record that names B: it isn't moved to either account.
        try writeUnsent(n1, owner: b, folder: a.lowercased())
        let report = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(report.skipped, 1)
        XCTAssertFalse(report.finished, "tried again next launch")
        XCTAssertTrue(outbox.nights(for: a).isEmpty)
        XCTAssertTrue(outbox.nights(for: b).isEmpty)
        XCTAssertTrue(exists("UnsentNights/\(a.lowercased())/\(n1).json"), "left on disk")
        XCTAssertFalse(exists("NightOutbox/\(LegacyNightImport.doneMarker)"))
    }

    /// Launch audit #58: one unreadable record keeps the folder. The night beside it moved and was
    /// sent, and came over again (a second copy on the server) at every launch after.
    func testANightThatWasSentIsNotMovedAgainBecauseOfAnUnreadableNeighbour() throws {
        try writeUnsent(n1, owner: a, photos: [Data([1, 2])])
        let bad = "UnsentNights/\(a.lowercased())/broken.json"
        try Data("not json".utf8).write(to: support.appendingPathComponent(bad))

        let first = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(first.imported, 1)
        XCTAssertFalse(first.finished)
        XCTAssertFalse(exists("UnsentNights/\(a.lowercased())/\(n1).json"))
        XCTAssertFalse(exists("UnsentNights/\(a.lowercased())/\(n1)-0.jpg"))
        XCTAssertTrue(exists(bad), "what can't be read is never thrown away")

        // Sent, so the outbox lets go of it. Then the next launch.
        outbox.remove(n1, ownerId: a)
        let second = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(second.imported, 0)
        XCTAssertTrue(outbox.nights(for: a).isEmpty)
        XCTAssertTrue(exists(bad))
    }

    func testItRunsOnceAndARunAfterAnInterruptionAddsNothingTwice() throws {
        try writeUnsent(n1, owner: a)
        // An earlier run got the night across, then stopped before removing the old file.
        let first = LegacyNightImport.runIfNeeded(applicationSupport: support, into: NightOutbox(root: outbox.root))
        XCTAssertEqual(first.imported, 1)
        try FileManager.default.removeItem(at: outbox.root.appendingPathComponent(LegacyNightImport.doneMarker))
        try writeUnsent(n1, owner: a)

        let again = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(again.imported, 0)
        XCTAssertEqual(again.alreadyThere, 1)
        XCTAssertTrue(again.finished)
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1], "one copy")

        // Done: a later record (from a downgrade, say) isn't looked at.
        try writeUnsent(n2, owner: a)
        let later = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertTrue(later.finished)
        XCTAssertEqual(later.imported, 0)
    }

    func testNothingToMoveStillFinishes() {
        let report = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(report.imported, 0)
        XCTAssertTrue(report.finished)
    }

    func testIfTheOutboxCantBeWrittenTheOldFilesStay() throws {
        try writeUnsent(n1, owner: a, photos: [Data([1])])
        // The outbox's folder is a plain file, so nothing can be written there.
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data([0]).write(to: outbox.root)
        let report = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(report.imported, 0)
        XCTAssertFalse(report.finished)
        XCTAssertTrue(exists("UnsentNights/\(a.lowercased())/\(n1).json"))
        XCTAssertTrue(exists("UnsentNights/\(a.lowercased())/\(n1)-0.jpg"))
    }

    // MARK: #171's files, as `PendingWriteStore` wrote them

    private struct PendingStop: Encodable {
        let id: String; let name: String; let category: LoreCore.Category; var subtype: String? = nil
        var area: String? = nil; var price: Int? = nil; let highlight: Bool; var timeMinutes: Int? = nil
        var latitude: Double? = nil; var longitude: Double? = nil; let bucket: Bucket?; let categoryRank: Int?
    }
    private struct PendingTag: Encodable { let taggedUserId: String; let stopId: String? }
    private struct PendingNight: Encodable {
        let id: String; let ownerId: String; let title: String; let person: String; let date: String
        var score: Double? = nil; let bucket: Bucket?; let rankIndex: Int?; let stops: [PendingStop]
        let tags: [PendingTag]; var taggedFromNightId: String? = nil; let createdAt: Date
        var attempts = 0; var lastError: String? = nil; var sendStarted = true
    }
    private struct HeldStop: Encodable {
        let tmpId: String; let name: String; let category: LoreCore.Category; let highlight: Bool
        var subtype: String? = nil; var area: String? = nil; var price: Int? = nil; let timeMinutes: Int
        var latitude: Double? = nil; var longitude: Double? = nil; let photoCount: Int
    }
    private struct HeldNight: Encodable {
        let id: String; let ownerId: String; let title: String; let person: String; let date: String
        let stops: [HeldStop]; var taggedFromNightId: String? = nil; let createdAt: Date
    }
    private struct PendingPhoto: Encodable {
        let id: String; let nightId: String; let stopId: String?; var stopName: String? = nil
        var sortOrder: Int? = nil; var serverStopId: String? = nil; var url: String? = nil; var attempts = 0
    }
    private struct PendingFile: Encodable {
        var version = 1; let nights: [PendingNight]; let held: [HeldNight]; let photos: [PendingPhoto]?
    }

    private func writePending(owner: String, nights: [PendingNight], held: [HeldNight],
                              photos: [(PendingPhoto, Data)], heldPhotos: [(night: String, tmpId: String, index: Int, data: Data)]) throws {
        let dir = support.appendingPathComponent("PendingWrites", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (p, data) in photos {
            let url = dir.appendingPathComponent("pending-photos/\(owner)/\(p.nightId)/\(p.stopId ?? "night")/\(p.id).jpg")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        for h in heldPhotos {
            let url = dir.appendingPathComponent("held-photos/\(h.night)/\(h.tmpId)-\(h.index).jpg")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try h.data.write(to: url)
        }
        let body = PendingFile(nights: nights, held: held, photos: photos.map(\.0))
        try JSONEncoder().encode(body).write(to: dir.appendingPathComponent("pending-\(owner).json"))
    }

    func testPendingAndHeldNightsFromPendingWriteStoreMoveOver() throws {
        let tmp = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let pending = PendingNight(
            id: n1, ownerId: a, title: "Ranked", person: "Sam", date: "2026-12-08", bucket: .loved, rankIndex: 2,
            stops: [PendingStop(id: s1, name: "Dante", category: .drinks, highlight: true, bucket: .loved, categoryRank: 1),
                    PendingStop(id: s2, name: "Lilia", category: .dinner, highlight: false, bucket: nil, categoryRank: nil)],
            tags: [PendingTag(taggedUserId: friend, stopId: s1)],
            createdAt: Date(timeIntervalSince1970: 500))
        let heldNight = HeldNight(id: held, ownerId: a, title: "Before the history loaded", person: "", date: "2026-12-10",
                                  stops: [HeldStop(tmpId: tmp, name: "Bar Pisellino", category: .drinks, highlight: false,
                                                   timeMinutes: 1260, photoCount: 1)],
                                  createdAt: Date(timeIntervalSince1970: 900))
        let photo = PendingPhoto(id: "photo-uuid", nightId: n1, stopId: s1, stopName: "Dante", sortOrder: 0,
                                 url: "https://example.invalid/landed.jpg")
        try writePending(owner: a, nights: [pending], held: [heldNight], photos: [(photo, Data([7]))],
                         heldPhotos: [(held, tmp, 0, Data([8, 9]))])

        let report = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(report.imported, 2)
        XCTAssertTrue(report.finished)

        let kept = outbox.nights(for: a)
        XCTAssertEqual(kept.map(\.id), [n1, held], "oldest first")
        let ranked = kept[0]
        XCTAssertEqual(ranked.evening.title, "Ranked")
        XCTAssertEqual(ranked.evening.stopIds, [s1, s2])
        XCTAssertEqual(ranked.bucket, .loved)
        XCTAssertEqual(ranked.rankIndex, 2)
        XCTAssertEqual(ranked.stopRanks, [s1: 1])
        XCTAssertEqual(ranked.highlights, [s1])
        XCTAssertEqual(ranked.tags, [OutboxTag(taggedUserId: friend, stopId: s1)])
        XCTAssertEqual(ranked.photos, [OutboxPhoto(id: "photo-uuid", stopId: s1, stopName: "Dante", sortOrder: 0,
                                                   uploadedURL: "https://example.invalid/landed.jpg")],
                       "the same photo id, and where it already landed")
        XCTAssertEqual(outbox.photoData(ranked.photos[0], ownerId: a), Data([7]))
        XCTAssertEqual(ranked.state, .waiting)

        let draft = kept[1]
        XCTAssertEqual(draft.state, .draft, "never ranked: kept as a draft for Try again")
        XCTAssertNil(draft.bucket)
        XCTAssertEqual(draft.stops.map(\.id), [tmp])
        XCTAssertEqual(draft.stopPhotos.count, 1)
        XCTAssertEqual(draft.stopPhotos.first.flatMap { outbox.photoData($0, ownerId: a) }, Data([8, 9]))

        XCTAssertFalse(exists("PendingWrites"), "the old store is gone once everything is across")
    }

    func testAPendingFileThatCantBeReadStays() throws {
        let dir = support.appendingPathComponent("PendingWrites", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: dir.appendingPathComponent("pending-\(a).json"))
        let report = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(report.skipped, 1)
        XCTAssertFalse(report.finished)
        XCTAssertTrue(exists("PendingWrites/pending-\(a).json"))
    }

    func testAPendingNightNamingAnotherAccountIsLeft() throws {
        let other = PendingNight(id: n2, ownerId: b, title: "B's", person: "", date: "2026-12-08", bucket: nil, rankIndex: nil,
                                 stops: [], tags: [], createdAt: Date(timeIntervalSince1970: 1))
        try writePending(owner: a, nights: [other], held: [], photos: [], heldPhotos: [])
        let report = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(report.skipped, 1)
        XCTAssertTrue(outbox.nights(for: a).isEmpty)
        XCTAssertTrue(outbox.nights(for: b).isEmpty)
        XCTAssertTrue(exists("PendingWrites/pending-\(a).json"))
    }

    /// The same for #171's one file: the night that moved is taken out of it, and the one that
    /// can't move stays.
    func testANightThatWasSentIsTakenOutOfThePendingFile() throws {
        func night(_ id: String, owner: String) -> PendingNight {
            PendingNight(id: id, ownerId: owner, title: "Night", person: "", date: "2026-12-08", bucket: .fine, rankIndex: 0,
                         stops: [], tags: [], createdAt: Date(timeIntervalSince1970: 500))
        }
        try writePending(owner: a, nights: [night(n1, owner: a), night(n2, owner: b)], held: [], photos: [], heldPhotos: [])
        let first = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(first.imported, 1)
        XCTAssertFalse(first.finished)

        outbox.remove(n1, ownerId: a)
        let second = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(second.imported, 0)
        XCTAssertEqual(second.skipped, 1, "the other account's night is still there")
        XCTAssertTrue(outbox.nights(for: a).isEmpty)
    }

    func testBothOldStoresAtOnce() throws {
        try writeUnsent(n1, owner: a)
        let pending = PendingNight(id: n2, ownerId: a, title: "From 171", person: "", date: "2026-12-08", bucket: .fine,
                                   rankIndex: 0, stops: [], tags: [], createdAt: Date(timeIntervalSince1970: 3_000))
        try writePending(owner: a, nights: [pending], held: [], photos: [], heldPhotos: [])
        let report = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        XCTAssertEqual(report.imported, 2)
        XCTAssertTrue(report.finished)
        XCTAssertEqual(outbox.nights(for: a).map(\.id), [n1, n2])
    }
}
