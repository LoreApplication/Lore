import XCTest
@testable import LoreCore

final class EditConflictTests: XCTestCase {
    private let owner = "11111111-1111-1111-1111-111111111111"
    private let other = "22222222-2222-2222-2222-222222222222"
    private let nightId = "33333333-3333-3333-3333-333333333333"
    private let barId = "44444444-4444-4444-4444-444444444444"
    private let clubId = "55555555-5555-5555-5555-555555555555"
    private let addedId = "66666666-6666-6666-6666-666666666666"

    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("edit-conflict-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func stop(_ id: String, _ name: String, time: Int? = nil) -> NightEditSnapshot.Stop {
        NightEditSnapshot.Stop(id: id, name: name, category: "Drinks", timeMinutes: time)
    }

    private func night(_ title: String = "Friday", person: String = "Sam",
                       stops: [NightEditSnapshot.Stop]? = nil) -> NightEditSnapshot {
        NightEditSnapshot(title: title, person: person, date: "2026-12-18",
                          stops: stops ?? [stop(barId, "Bar"), stop(clubId, "Club")])
    }

    private func decide(base: NightEditSnapshot?, sent: [NightEditSnapshot] = [], mine: NightEditSnapshot,
                        server: NightEditSnapshot?, stopsMayBeMissing: Bool = false) -> QueuedEditDecision {
        EditConflict.decide(base: base, sent: sent, mine: mine, server: server, stopsMayBeMissing: stopsMayBeMissing)
    }

    // MARK: The decision

    func testUnchangedServerSends() {
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: night()), .send)
    }

    func testTitlePersonOrDateChangedElsewhereHolds() {
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: night("Theirs")), .hold)
        // A field this edit didn't touch would be written over too.
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: night(person: "Alex")), .hold)
        var moved = night()
        moved.date = "2026-12-19"
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: moved), .hold)
    }

    func testAChangeThatMatchesThisEditIsNotAConflict() {
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: night("Mine")), .send)
    }

    func testAnEarlierTryThatLandedIsNotAConflict() {
        XCTAssertEqual(decide(base: night(), sent: [night("First")], mine: night("Second"), server: night("First")), .send)
        XCTAssertEqual(decide(base: night(), mine: night("Second"), server: night("First")), .hold)
    }

    func testStopChangedElsewhereHoldsWhetherKeptOrRemoved() {
        let theirs = night(stops: [stop(barId, "Renamed"), stop(clubId, "Club")])
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: theirs), .hold)
        XCTAssertEqual(decide(base: night(), mine: night(stops: [stop(clubId, "Club")]), server: theirs), .hold)
    }

    func testStopDeletedElsewhere() {
        let theirs = night(stops: [stop(clubId, "Club")])
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: theirs), .hold)
        XCTAssertEqual(decide(base: night(), mine: night(stops: [stop(clubId, "Club")]), server: theirs), .send)
        // A first save that left stops behind: missing isn't deleted.
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: theirs, stopsMayBeMissing: true), .send)
    }

    func testReorderedElsewhereHolds() {
        let theirs = night(stops: [stop(clubId, "Club"), stop(barId, "Bar")])
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: theirs), .hold)
    }

    func testStopAddedElsewhereIsNotAConflictAndIsKept() {
        let theirs = night(stops: [stop(barId, "Bar"), stop(addedId, "Diner"), stop(clubId, "Club")])
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: theirs), .send)
        XCTAssertEqual(EditConflict.stopOrder(mine: [barId, clubId], server: theirs.stops.map(\.id), removed: []),
                       [barId, addedId, clubId])
        XCTAssertEqual(EditConflict.stopOrder(mine: [clubId], server: [barId, clubId], removed: [barId]), [clubId])
    }

    func testMissingBaseOrNightSendsAsBefore() {
        XCTAssertEqual(decide(base: nil, mine: night("Mine"), server: night("Theirs")), .send)
        XCTAssertEqual(decide(base: night(), mine: night("Mine"), server: nil), .send)
    }

    // MARK: The record and its choices

    private func db(title: String = "Friday") -> AppDatabase {
        var d = emptyDatabase()
        d.evenings[nightId] = Evening(id: nightId, title: title, person: "Sam", date: "2026-12-18",
                                      stopIds: [barId, clubId, "local-only"], serverScore: nil, loggedAt: nil)
        for (id, name) in [(barId, "Bar"), (clubId, "Club"), ("local-only", "Draft")] {
            d.items[id] = Venue(id: id, name: name, category: .drinks, eveningId: nightId, bucket: nil,
                                subtype: nil, area: nil, price: nil, timeMinutes: nil, latitude: nil, longitude: nil)
        }
        d.eveningRank = [nightId]
        return d
    }

    /// A night long on the server with one edit (title "Mine") still to send.
    private func edited(ownerId: String? = nil) throws -> OutboxNight {
        let base = try XCTUnwrap(NightEditSnapshot(nightId: nightId, in: db()))
        var record = try XCTUnwrap(OutboxNight.forEdit(nightId: nightId, in: db(title: "Mine"),
                                                       ownerId: ownerId ?? owner, now: Date()))
        record.editFailed(base: base)
        return record
    }

    private func held(ownerId: String? = nil) throws -> OutboxNight {
        var record = try edited(ownerId: ownerId)
        record.holdForConflict(night("Theirs"))
        return record
    }

    func testSnapshotLeavesOutStopsOnlyOnThisPhone() throws {
        let snapshot = try XCTUnwrap(NightEditSnapshot(nightId: nightId, in: db()))
        XCTAssertEqual(snapshot.stops.map(\.id), [barId, clubId])
    }

    func testOnlyTheOldestUnsentEditSetsTheBase() throws {
        var record = try edited()
        record.editFailed(base: night("Later"))
        XCTAssertEqual(record.editBase?.title, "Friday")
        XCTAssertEqual(record.queuedEditDecision(mine: night("Mine"), server: night()), .send)
        record.editsLanded(2)
        XCTAssertNil(record.editBase)
    }

    func testHoldWaitsForThePersonNotTheBackoff() throws {
        var record = try edited()
        record.recordFailure("offline", at: Date(), kind: .passing, random: 0)
        XCTAssertEqual(record.queuedEditDecision(mine: night("Mine"), server: night("Theirs")), .hold)
        record.holdForConflict(night("Theirs"))
        XCTAssertTrue(record.isHeldForConflict)
        XCTAssertNil(record.nextAttemptAt)
        XCTAssertEqual(record.unsentEdits, 1)
        // A later edit is held with it, and re-reading the night from the library keeps the hold.
        record.editFailed(base: night("Later"))
        XCTAssertTrue(record.refreshed(from: db(title: "Mine again")).isHeldForConflict)
    }

    func testKeepMineSendsAgainstTheVersionShown() throws {
        var record = try held()
        record.resolveConflict(.keepMine)
        XCTAssertFalse(record.isHeldForConflict)
        XCTAssertEqual(record.unsentEdits, 1)
        XCTAssertEqual(record.queuedEditDecision(mine: night("Mine"), server: night("Theirs")), .send)
        // Changed again since they chose: ask again.
        XCTAssertEqual(record.queuedEditDecision(mine: night("Mine"), server: night("Newest")), .hold)
    }

    func testKeepNewerDropsTheEditAndKeepsTags() throws {
        var record = try held()
        record.addTags([OutboxTag(taggedUserId: other, stopId: nil)])
        record.resolveConflict(.keepNewer)
        XCTAssertEqual(record.unsentEdits, 0)
        XCTAssertFalse(record.isHeldForConflict)
        XCTAssertNil(record.editBase)
        XCTAssertEqual(record.tags.count, 1)
        var plain = try held()
        plain.resolveConflict(.keepNewer)
        XCTAssertTrue(plain.isDone)
    }

    func testKeepNewerPutsTheServerVersionOnThePhone() {
        var d = db(title: "Mine")
        d.catRanks[.drinks] = [barId, clubId]
        night("Theirs", person: "Alex", stops: [stop(clubId, "Club 2", time: 60), stop(addedId, "Diner")])
            .apply(nightId: nightId, to: &d)
        XCTAssertEqual(d.evenings[nightId]?.title, "Theirs")
        XCTAssertEqual(d.evenings[nightId]?.person, "Alex")
        XCTAssertEqual(d.evenings[nightId]?.stopIds, [clubId, addedId])
        XCTAssertEqual(d.items[clubId]?.name, "Club 2")
        XCTAssertNil(d.items[barId])
        XCTAssertEqual(d.catRanks[.drinks], [clubId])
    }

    // MARK: On disk

    func testHeldEditSurvivesReload() throws {
        NightOutbox(root: root).save(try held())
        let reopened = NightOutbox(root: root)
        let record = try XCTUnwrap(reopened.heldEdits(for: owner).first)
        XCTAssertEqual(record.editConflict, night("Theirs"))
        XCTAssertEqual(record.editBase?.title, "Friday")
        XCTAssertEqual(record.evening.title, "Mine")
    }

    func testARecordWrittenBeforeTheseFieldsStillReadsAndSends() throws {
        var record = try XCTUnwrap(OutboxNight.forEdit(nightId: nightId, in: db(), ownerId: owner, now: Date()))
        record.editFailed()
        NightOutbox(root: root).save(record)
        let read = try XCTUnwrap(NightOutbox(root: root).night(nightId, ownerId: owner))
        XCTAssertNil(read.editBase)
        XCTAssertFalse(read.isHeldForConflict)
        XCTAssertEqual(read.queuedEditDecision(mine: night(), server: night("Theirs")), .send)
    }

    func testAHeldEditDoesNotHideOtherWaitingNights() throws {
        let store = NightOutbox(root: root)
        store.save(try held())
        var another = db()
        another.evenings[addedId] = Evening(id: addedId, title: "New", person: "", date: "2026-12-19",
                                            stopIds: [], serverScore: nil, loggedAt: nil)
        store.save(try XCTUnwrap(OutboxNight(nightId: addedId, in: another, ownerId: owner, createdAt: Date())))
        XCTAssertEqual(store.heldEdits(for: owner).map(\.id), [nightId])
        XCTAssertTrue(try XCTUnwrap(store.night(addedId, ownerId: owner)).isDue(at: Date()))
    }

    func testAccountSwitchClearsOnlyThatAccountsHeldEdits() throws {
        let store = NightOutbox(root: root)
        store.save(try held())
        store.save(try held(ownerId: other))
        XCTAssertEqual(store.heldEdits(for: owner).count, 1)
        store.removeHeldEdits(ownerId: owner)
        XCTAssertTrue(store.nights(for: owner).isEmpty)
        XCTAssertEqual(store.heldEdits(for: other).count, 1)
    }

    func testLogOutKeepsTagsAndUnheldEdits() throws {
        let store = NightOutbox(root: root)
        var tagged = try held()
        tagged.addTags([OutboxTag(taggedUserId: other, stopId: nil)])
        store.save(tagged)
        store.removeHeldEdits(ownerId: owner)
        XCTAssertEqual(store.night(nightId, ownerId: owner)?.tags.count, 1)
        XCTAssertEqual(store.night(nightId, ownerId: owner)?.unsentEdits, 0)

        store.save(try edited())
        store.removeHeldEdits(ownerId: owner)
        XCTAssertEqual(store.night(nightId, ownerId: owner)?.unsentEdits, 1)
    }
}
