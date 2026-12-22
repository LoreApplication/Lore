import XCTest
@testable import LoreCore

/// The outbox through a night with no signal: being offline never turns a night into a draft,
/// a failed Edit Night is kept and sent, and replays land once.
final class OutboxResilienceTests: XCTestCase {
    private let me = "77777777-7777-4777-8777-777777777777"
    private let n1 = "33333333-3333-4333-8333-333333333333"
    private let s1 = "55555555-5555-4555-8555-555555555555"
    private let s2 = "66666666-6666-4666-8666-666666666666"
    private let theirs = "66666666-6666-4666-8666-666666666667"
    private var root: URL!
    private var outbox: NightOutbox!

    override func setUp() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OutboxResilienceTests-\(UUID().uuidString)", isDirectory: true)
        outbox = NightOutbox(root: root)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func stop(_ id: String, _ name: String, _ category: LoreCore.Category = .drinks,
                      bucket: Bucket? = .loved) -> Venue {
        Venue(id: id, name: name, category: category, eveningId: n1, bucket: bucket)
    }

    /// One night at Dante then Bar Pisellino, ranked.
    private func library(title: String = "Dante night") -> AppDatabase {
        var d = emptyDatabase()
        d.evenings[n1] = Evening(id: n1, title: title, person: "", date: "2026-12-09", stopIds: [s1, s2])
        d.items[s1] = stop(s1, "Dante")
        d.items[s2] = stop(s2, "Bar Pisellino")
        d.catRanks[.drinks] = [s1, s2]
        d.highlights = [s1]
        d.eveningRank = [n1]
        d.eveningBucket = [n1: .loved]
        return d
    }

    private func night() throws -> OutboxNight {
        try XCTUnwrap(OutboxNight(nightId: n1, in: library(), ownerId: me, createdAt: Date(timeIntervalSince1970: 1)))
    }

    // MARK: Offline is not a refusal

    /// The bug: about ten minutes offline (8 failures) and the night waited for a tap for good.
    func testANightOfflineAllEveningIsNeverADraft() throws {
        var n = try night()
        let t0 = Date(timeIntervalSince1970: 1_000)
        for _ in 0..<200 { n.recordFailure("No connection.", at: t0, kind: .passing, random: 0.99) }
        XCTAssertEqual(n.state, .waiting)
        XCTAssertEqual(n.attempts, 200)
        XCTAssertEqual(n.refusals, 0)
        let next = try XCTUnwrap(n.nextAttemptAt)
        XCTAssertLessThanOrEqual(next.timeIntervalSince(t0), OutboxRetryPolicy.standard.cap)
    }

    func testOnlyRefusalsCountTowardsADraft() throws {
        var n = try night()
        let cap = OutboxRetryPolicy.standard.maxAttempts
        for i in 1...cap {
            n.recordFailure("No connection.", at: Date(), kind: .passing, random: 0)
            XCTAssertEqual(n.state, .waiting)
            n.recordFailure("No.", at: Date(), kind: .refused, random: 0)
            XCTAssertEqual(n.state, i == cap ? .draft : .waiting, "refusal \(i)")
        }
        n.resetForRetry()
        XCTAssertEqual(n.refusals, 0)
        XCTAssertEqual(n.state, .waiting)
    }

    func testTheNewCountsSurviveARelaunchAndOlderFilesReadAsNone() throws {
        var n = try night()
        n.recordFailure("No.", at: Date(), kind: .refused, random: 0)
        n.editFailed(removed: [s2])
        XCTAssertTrue(outbox.save(n))
        let back = try XCTUnwrap(NightOutbox(root: root).night(n1, ownerId: me))
        XCTAssertEqual(back.refusals, 1)
        XCTAssertEqual(back.unsentEdits, 1)
        XCTAssertEqual(back.removedStopIds, [s2])

        // A record written before these existed.
        let plain = try JSONEncoder().encode(night())
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: plain) as? [String: Any]).keys
        for new in ["refusedCount", "editsNotSent", "keptForEdit", "stopsRemovedByEdit"] {
            XCTAssertFalse(keys.contains(new), "\(new) isn't written until it is needed")
        }
        let old = try JSONDecoder().decode(OutboxNight.self, from: plain)
        XCTAssertEqual(old.refusals, 0)
        XCTAssertEqual(old.unsentEdits, 0)
        XCTAssertFalse(old.isOnlyAnEdit)
    }

    // MARK: An edit that didn't reach the server

    func testAFailedEditOfAnOldNightIsKeptAsAnEditOnly() throws {
        XCTAssertNil(OutboxNight.forEdit(nightId: "gone", in: library(), ownerId: me, now: Date()))
        var n = try XCTUnwrap(OutboxNight.forEdit(nightId: n1, in: library(), ownerId: me, now: Date()))
        n.editFailed()
        XCTAssertTrue(n.nightSaved, "it is on the server")
        XCTAssertTrue(n.isOnlyAnEdit)
        XCTAssertTrue(n.refreshed(from: library(title: "Renamed")).isOnlyAnEdit)
        n.addTags([OutboxTag(taggedUserId: "sam", stopId: nil)])
        XCTAssertFalse(n.isOnlyAnEdit, "a tag is to be sent too")
        XCTAssertFalse(try night().isOnlyAnEdit)
    }

    func testAnEditMadeWhileTheLastOneWasSentIsStillToSend() throws {
        var n = try night()
        n.editFailed(removed: [s1])
        let sent = n.unsentEdits
        n.editFailed(removed: [s2])
        n.editsLanded(sent)
        XCTAssertEqual(n.unsentEdits, 1)
        XCTAssertEqual(n.removedStopIds, [s1, s2])
        n.editsLanded(1)
        XCTAssertEqual(n.unsentEdits, 0)
        XCTAssertTrue(n.removedStopIds.isEmpty)
    }

    /// A new night whose title was edited while its first save was out: once that save lands, only
    /// the edit is left, and it goes as an edit (never as a new night again).
    func testANewNightsLeftoverEditIsSentAsAnEdit() throws {
        var n = try night()
        n.addTags([OutboxTag(taggedUserId: theirs, stopId: nil)])
        n.recordFailure("No connection.", at: Date(timeIntervalSince1970: 1_000), kind: .passing, random: 0)
        n.editFailed(removed: [])
        XCTAssertFalse(n.isOnlyAnEdit)

        n.markOnlyEditsLeft()
        XCTAssertTrue(n.nightSaved)
        XCTAssertTrue(n.isOnlyAnEdit)
        XCTAssertTrue(n.tags.isEmpty)
        XCTAssertEqual(n.unsentEdits, 1, "the edit itself is still to send")
        XCTAssertNil(n.nextAttemptAt, "and goes now, with no wait")

        let reread = try JSONDecoder().decode(OutboxNight.self, from: JSONEncoder().encode(n))
        XCTAssertTrue(reread.isOnlyAnEdit, "after a relaunch too")
        n.editsLanded(1)
        XCTAssertEqual(n.unsentEdits, 0)
    }

    /// The edit renamed the night, took Dante off it, changed Bar Pisellino's category and unstarred
    /// it. The library that loads next still has the old night: the edit wins.
    func testAnUnsentEditWinsOverTheLibraryThatLoads() throws {
        var edited = library(title: "Renamed")
        edited.evenings[n1]?.stopIds = [s2]
        edited.items[s1] = nil
        edited.items[s2]?.category = .dinner
        edited.catRanks[.drinks] = []
        edited.catRanks[.dinner] = [s2]
        edited.highlights = []
        var n = try XCTUnwrap(OutboxNight.forEdit(nightId: n1, in: edited, ownerId: me, now: Date()))
        n.editFailed(removed: [s1])

        var loaded = library()
        loaded.highlights = [s1, s2]
        n.replace(in: &loaded)
        XCTAssertEqual(loaded.evenings[n1]?.title, "Renamed")
        XCTAssertEqual(loaded.evenings[n1]?.stopIds, [s2])
        XCTAssertNil(loaded.items[s1])
        XCTAssertEqual(loaded.catRanks[.drinks], [])
        XCTAssertEqual(loaded.catRanks[.dinner], [s2])
        XCTAssertTrue(loaded.highlights.isEmpty)
        XCTAssertEqual(loaded.eveningRank, [n1], "still ranked once")
    }

    /// A stop that reached the server since the edit (a friend's, or from another phone) isn't one
    /// the edit removed. It must stay, or sending the edit would delete it.
    func testAStopAddedOnTheServerMeanwhileStays() throws {
        var n = try XCTUnwrap(OutboxNight.forEdit(nightId: n1, in: library(title: "Renamed"), ownerId: me, now: Date()))
        n.editFailed()
        var loaded = library()
        loaded.items[theirs] = stop(theirs, "Le Bain")
        loaded.evenings[n1]?.stopIds = [s1, theirs, s2]
        loaded.catRanks[.drinks] = [s1, theirs, s2]
        loaded.highlights = [theirs]
        n.replace(in: &loaded)
        XCTAssertEqual(loaded.evenings[n1]?.title, "Renamed")
        XCTAssertEqual(loaded.evenings[n1]?.stopIds, [s1, theirs, s2])
        XCTAssertEqual(loaded.catRanks[.drinks], [s1, theirs, s2])
        XCTAssertEqual(loaded.highlights, [s1, theirs])
        XCTAssertNotNil(loaded.items[theirs])
    }

    // MARK: Many at once, and back online

    /// Failures, photos landing and edits hit the same file at once: no change is lost.
    func testChangesFromManyTasksAtOnceAllLand() async throws {
        XCTAssertTrue(outbox.save(try night()))
        let box = SharedOutbox(outbox)
        let owner = me, id = n1
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<60 {
                group.addTask {
                    box.outbox.update(id, ownerId: owner) { n in
                        switch i % 3 {
                        case 0: n.editFailed()
                        case 1: n.recordFailure("No connection.", at: Date(), kind: .passing, random: 0)
                        default: n.addTags([OutboxTag(taggedUserId: "friend-\(i)", stopId: nil)])
                        }
                    }
                }
            }
        }
        let n = try XCTUnwrap(NightOutbox(root: root).night(n1, ownerId: me))
        XCTAssertEqual(n.unsentEdits, 20)
        XCTAssertEqual(n.attempts, 20)
        XCTAssertEqual(n.tags.count, 20)
        XCTAssertEqual(n.state, .waiting)
    }

    /// 12 nights logged with no signal, then a connection that drops requests and replies. Every
    /// night reaches the server once, and nothing is left on the phone.
    func testOfflineThenAFlakyConnectionSendsEveryNightOnce() async throws {
        for i in 0..<12 {
            let id = UUID().uuidString.lowercased()
            let n = OutboxNight(ownerId: me, evening: Evening(id: id, title: "Night \(i)", person: "", date: "2026-12-09", stopIds: []),
                                stops: [], createdAt: Date(timeIntervalSince1970: Double(i)))
            XCTAssertTrue(outbox.save(n))
        }
        let server = FlakyNights(offlineFor: 40)
        var now = Date(timeIntervalSince1970: 10_000)
        var rounds = 0
        while outbox.count(for: me) > 0, rounds < 2_000 {
            rounds += 1
            // The backoff timer: only what is due, oldest first.
            for n in outbox.nights(for: me) where n.isDue(at: now) {
                switch await server.save(n.id) {
                case .saved, .alreadyThere:
                    outbox.remove(n.id, ownerId: me)
                case .noAnswer:
                    outbox.update(n.id, ownerId: me) {
                        $0.recordFailure("No connection.", at: now, kind: .connection, random: 0.5)
                    }
                }
            }
            now += 60
        }
        XCTAssertEqual(outbox.count(for: me), 0, "all sent, none stuck as a draft")
        let rows = await server.rows
        let lost = await server.repliesLost
        XCTAssertEqual(rows.count, 12)
        XCTAssertTrue(rows.values.allSatisfy { $0 == 1 })
        XCTAssertGreaterThan(lost, 0, "the run did lose replies")
    }
}

/// `NightOutbox` locks its own files; this only lets the test hand it to several tasks.
private struct SharedOutbox: @unchecked Sendable {
    let outbox: NightOutbox
    init(_ outbox: NightOutbox) { self.outbox = outbox }
}

/// A `nights` table keyed by id, behind a connection that is out at first and flaky after.
private actor FlakyNights {
    enum Answer { case saved, alreadyThere, noAnswer }
    private var rng = SeededRandom(seed: 7)
    private var offlineFor: Int
    private(set) var rows: [String: Int] = [:]
    private(set) var repliesLost = 0

    init(offlineFor: Int) { self.offlineFor = offlineFor }

    func save(_ id: String) -> Answer {
        if offlineFor > 0 { offlineFor -= 1; return .noAnswer }
        if Int.random(in: 0..<3, using: &rng) == 0 { return .noAnswer }
        let there = rows[id] != nil          // the primary key: 23505
        if !there { rows[id] = 1 }
        if Int.random(in: 0..<3, using: &rng) == 0 { repliesLost += 1; return .noAnswer }
        return there ? .alreadyThere : .saved
    }
}
