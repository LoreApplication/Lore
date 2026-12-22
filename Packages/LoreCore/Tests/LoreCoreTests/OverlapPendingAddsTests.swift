import XCTest
@testable import LoreCore

/// Overlapping nights, the two bugs the #278 bug bash found with the flag on:
/// 1. A double Add within the Undo window dropped the first write (`UndoWindowLedger`).
/// 2. An add that failed after its sheet closed was silent and kept nowhere
///    (`PendingStopAddStore`, `stopAddFailureLine`, `stopAddsToRetry`).
final class OverlapPendingAddsTests: XCTestCase {
    private let me = "0de00000-0000-4000-8000-0000000000c0"
    private let other = "0de00000-0000-4000-8000-0000000000c9"

    private func tempStore() -> PendingStopAddStore {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pending-adds-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return PendingStopAddStore(folder: dir)
    }

    private func add(_ stop: String, owner: String? = nil, at seconds: TimeInterval = 0,
                     place: String = "Bar Pisellino") -> PendingStopAdd {
        PendingStopAdd(ownerId: owner ?? me, sourceNightId: "night-sam", stopId: stop, placeName: place,
                       date: "2026-12-12", keptAt: Date(timeIntervalSince1970: 1_000 + seconds))
    }

    // MARK: Bug 1: each Add has its own Undo window

    func testASecondAddWithinTheWindowKeepsTheFirstOnesWrite() {
        var ledger = UndoWindowLedger<String>()
        let first = ledger.start("s-pisellino")
        let second = ledger.start("s-lebain")
        XCTAssertTrue(ledger.isDue("s-pisellino", ticket: first), "the first add still goes out")
        XCTAssertTrue(ledger.isDue("s-lebain", ticket: second))
        XCTAssertEqual(ledger.count, 0)
    }

    func testUndoCallsOffOnlyItsOwnWrite() {
        var ledger = UndoWindowLedger<String>()
        let first = ledger.start("s-pisellino")
        let second = ledger.start("s-lebain")
        XCTAssertTrue(ledger.cancel("s-lebain"))
        XCTAssertFalse(ledger.isDue("s-lebain", ticket: second), "undone: nothing goes out")
        XCTAssertTrue(ledger.isDue("s-pisellino", ticket: first), "the other add is untouched")
    }

    func testAddUndoAddWritesOnceAfterTheLastTap() {
        var ledger = UndoWindowLedger<String>()
        let first = ledger.start("s-pisellino")
        ledger.cancel("s-pisellino")
        let again = ledger.start("s-pisellino")
        XCTAssertFalse(ledger.isDue("s-pisellino", ticket: first), "the undone tap's window sends nothing")
        XCTAssertTrue(ledger.isWaiting("s-pisellino"))
        XCTAssertTrue(ledger.isDue("s-pisellino", ticket: again), "the last tap's does")
        XCTAssertFalse(ledger.isDue("s-pisellino", ticket: again), "and only once")
    }

    func testCancelWithNothingWaitingIsFalse() {
        var ledger = UndoWindowLedger<String>()
        XCTAssertFalse(ledger.cancel("s-pisellino"))
    }

    // MARK: Bug 1, part 2: two adds whose windows end together go one at a time

    /// `add_stop_to_my_night` finds your night for the date or makes one. Its lock is per stop
    /// group, so two different stops sent at once both found no night and made one each: the
    /// first add ended up on a second night (CI on #277 caught the parallel writes).
    func testTwoAddsSentTogetherLandOnOneNight() async throws {
        let server = FindOrMakeNightServer()
        let gate = OneAtATime()
        async let first: Void = gate.run { await server.add("s-pisellino", date: "2026-12-12") }
        async let second: Void = gate.run { await server.add("s-lebain", date: "2026-12-12") }
        _ = try await (first, second)
        let nights = await server.nights
        XCTAssertEqual(nights.count, 1, "both adds on the same night, nothing split off")
        XCTAssertEqual(Set(nights.first?.stops ?? []), ["s-pisellino", "s-lebain"])
    }

    func testOneAtATimeNeverRunsTwoJobsAtOnce() async throws {
        let gate = OneAtATime()
        let meter = Overlap()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    try await gate.run {
                        await meter.enter()
                        for _ in 0..<5 { await Task.yield() }
                        await meter.leave()
                    }
                }
            }
            try await group.waitForAll()
        }
        let most = await meter.most
        XCTAssertEqual(most, 1)
    }

    func testOneAtATimeHandsBackTheJobsValueAndError() async throws {
        let gate = OneAtATime()
        let value = try await gate.run { 42 }
        XCTAssertEqual(value, 42)
        struct Offline: Error {}
        do {
            _ = try await gate.run { () async throws -> Int in throw Offline() }
            XCTFail("the job's error comes back")
        } catch is Offline {}
        let after = try await gate.run { "next" }
        XCTAssertEqual(after, "next", "a failed job doesn't hold up the next one")
    }

    // MARK: Bug 2: kept on the phone until the server has it

    func testAKeptAddIsReadBackInOrder() throws {
        let store = tempStore()
        try store.keep(add("s-lebain", at: 5, place: "Le Bain"))
        try store.keep(add("s-pisellino", at: 1))
        XCTAssertEqual(store.adds(for: me).map(\.stopId), ["s-pisellino", "s-lebain"], "oldest first")
        XCTAssertEqual(store.adds(for: me).first?.placeName, "Bar Pisellino")
    }

    func testAKeptAddSurvivesANewStoreOnTheSameFolder() throws {
        let store = tempStore()
        try store.keep(add("s-pisellino"))
        let relaunched = PendingStopAddStore(folder: store.folder)
        XCTAssertEqual(relaunched.adds(for: me).map(\.stopId), ["s-pisellino"], "a relaunch still has it")
    }

    func testKeepingTheSameStopAgainReplacesItAndKeepsItsPlace() throws {
        let store = tempStore()
        try store.keep(add("s-pisellino", at: 1))
        try store.keep(add("s-lebain", at: 2, place: "Le Bain"))
        try store.keep(add("S-PISELLINO", at: 9))
        let kept = store.adds(for: me)
        XCTAssertEqual(kept.map(\.id), ["s-pisellino", "s-lebain"], "one record per stop, first place kept")
    }

    func testRemoveTakesOnlyThatAdd() throws {
        let store = tempStore()
        try store.keep(add("s-pisellino"))
        try store.keep(add("s-lebain", at: 1))
        try store.remove(stopId: "S-PISELLINO", ownerId: me)
        XCTAssertEqual(store.adds(for: me).map(\.stopId), ["s-lebain"])
        try store.remove(stopId: "s-lebain", ownerId: me)
        XCTAssertTrue(store.adds(for: me).isEmpty)
        try store.remove(stopId: "s-unknown", ownerId: me)
    }

    func testEachAccountReadsOnlyItsOwnAdds() throws {
        let store = tempStore()
        try store.keep(add("s-pisellino"))
        try store.keep(add("s-pacha", owner: other))
        XCTAssertEqual(store.adds(for: me).map(\.stopId), ["s-pisellino"])
        XCTAssertEqual(store.adds(for: other).map(\.stopId), ["s-pacha"])
        store.removeAll(ownerId: other)
        XCTAssertTrue(store.adds(for: other).isEmpty, "delete account")
        XCTAssertEqual(store.adds(for: me).map(\.stopId), ["s-pisellino"], "another account's adds stay")
    }

    func testARecordNamingAnotherAccountIsNeverRead() throws {
        let store = tempStore()
        let mine = folderFile(store, owner: me)
        try FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode([add("s-pacha", owner: other)]).write(to: mine)
        XCTAssertTrue(store.adds(for: me).isEmpty)
    }

    func testAnUnreadableFileReadsAsNothingAndTheNextKeepStillWorks() throws {
        let store = tempStore()
        let mine = folderFile(store, owner: me)
        try FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: mine)
        XCTAssertTrue(store.adds(for: me).isEmpty)
        try store.keep(add("s-pisellino"))
        XCTAssertEqual(store.adds(for: me).map(\.stopId), ["s-pisellino"])
    }

    /// The file is there but can't be read now (the phone hasn't been unlocked since it restarted).
    /// That isn't "no adds": keeping or removing one must not write over the others.
    func testAFileThatCantBeReadNowIsNeverWrittenOver() throws {
        let store = tempStore()
        try store.keep(add("s-1"))
        let real = store.readData
        store.readData = { _ in throw CocoaError(.fileReadNoPermission) }
        XCTAssertThrowsError(try store.keep(add("s-2")))
        XCTAssertThrowsError(try store.remove(stopId: "s-1", ownerId: me))
        XCTAssertTrue(store.adds(for: me).isEmpty)
        store.readData = real
        XCTAssertEqual(store.adds(for: me).map(\.id), ["s-1"])
        try store.keep(add("s-2", at: 1))
        XCTAssertEqual(store.adds(for: me).map(\.id), ["s-1", "s-2"])
    }

    func testAKeepThatCantBeWrittenThrows() throws {
        // The account's folder is a file, so nothing can be written under it.
        let store = tempStore()
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        try Data().write(to: store.folder.appendingPathComponent(me))
        XCTAssertThrowsError(try store.keep(add("s-pisellino")))
    }

    func testAnEmptyAccountIdKeepsNothing() {
        let store = tempStore()
        XCTAssertThrowsError(try store.keep(add("s-pisellino", owner: "")))
        XCTAssertTrue(store.adds(for: "").isEmpty)
    }

    // MARK: Retrying and the banner

    func testARetrySendsTheAccountsAddsOldestFirstSkippingBusyOnes() {
        let kept = [add("s-lebain", at: 3), add("s-pisellino", at: 1), add("s-pacha", owner: other, at: 0),
                    add("s-dante", at: 2)]
        let due = stopAddsToRetry(kept, ownerId: me.uppercased(), busy: ["s-dante"])
        XCTAssertEqual(due.map(\.stopId), ["s-pisellino", "s-lebain"],
                       "another account's add and one a screen is sending now are left alone")
    }

    func testTheBannerLineSaysWhichPlaceAndWhy() {
        XCTAssertEqual(stopAddFailureLine(placeName: "Bar Pisellino", reason: "No connection. Try again."),
                       "Bar Pisellino didn't save to your night. No connection. Try again.")
        XCTAssertEqual(stopAddFailureLine(placeName: " ", reason: "Try again."),
                       "A stop didn't save to your night. Try again.")
        XCTAssertEqual(stopAddFailureLine(placeName: "Le Bain", reason: ""), "Le Bain didn't save to your night.")
    }

    private func folderFile(_ store: PendingStopAddStore, owner: String) -> URL {
        store.folder.appendingPathComponent(owner.lowercased(), isDirectory: true).appendingPathComponent("adds.json")
    }
}

/// `add_stop_to_my_night`'s night lookup in miniature: look for your night on the date, wait for
/// the round trip, then make one if there was none.
private actor FindOrMakeNightServer {
    struct Night { let date: String; var stops: [String] }
    private(set) var nights: [Night] = []

    func add(_ stop: String, date: String) async {
        let found = nights.firstIndex { $0.date == date }
        for _ in 0..<3 { await Task.yield() }
        if let i = found {
            nights[i].stops.append(stop)
        } else {
            nights.append(Night(date: date, stops: [stop]))
        }
    }
}

/// How many jobs ran at the same time, at most.
private actor Overlap {
    private var now = 0
    private(set) var most = 0
    func enter() { now += 1; most = max(most, now) }
    func leave() { now -= 1 }
}
