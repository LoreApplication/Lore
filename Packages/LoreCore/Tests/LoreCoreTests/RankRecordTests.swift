import XCTest
@testable import LoreCore

/// A re-rank rewrote every ranked night and stop on the server, changed or not: about 2,000 writes
/// for 40 nights. `RankRecord` picks the rows that differ, and sends everything whenever it can't be
/// sure what the server has.
final class RankRecordTests: XCTestCase {
    private let me = "77777777-7777-4777-8777-777777777777"
    private let other = "88888888-8888-4888-8888-888888888888"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func night(_ id: String, _ rank: Int, _ bucket: Bucket = .loved, score: Double? = nil) -> NightRankRow {
        NightRankRow(id: id, bucket: bucket, rankIndex: rank, score: score ?? 10 - Double(rank) / 3)
    }

    private func stop(_ id: String, _ rank: Int, _ bucket: Bucket = .loved) -> StopRankRow {
        StopRankRow(id: id, bucket: bucket, categoryRank: rank)
    }

    /// Nights in this order, every one Loved.
    private func order(_ ids: String...) -> [NightRankRow] { ids.enumerated().map { night($1, $0) } }

    /// Sends an order that the server takes whole. Returns the ids that went.
    @discardableResult
    private func send(_ record: inout RankRecord, _ nights: [NightRankRow], _ stops: [StopRankRow] = [],
                      as account: String? = nil, at time: Date? = nil) -> [String] {
        let due = record.begin(nights: nights, stops: stops, for: account ?? me, now: time ?? now)
        for n in due.nights { record.saved(n, in: due) }
        for s in due.stops { record.saved(s, in: due) }
        record.finish(due, isCertain: true)
        return due.nights.map(\.id) + due.stops.map(\.id)
    }

    // MARK: What is sent

    func testTheSameOrderAgainSendsNothing() {
        var record = RankRecord()
        XCTAssertEqual(send(&record, order("a", "b"), [stop("s", 0)]), ["a", "b", "s"], "nothing is known yet")
        XCTAssertEqual(send(&record, order("a", "b"), [stop("s", 0)]), [])
    }

    func testOneMoveSendsOnlyTheRowsItChanges() {
        var record = RankRecord()
        let stops = [stop("s", 0), stop("t", 1), stop("u", 2)]
        send(&record, order("a", "b", "c", "d"), stops)
        XCTAssertEqual(send(&record, order("a", "b", "d", "c"), stops), ["d", "c"])
        XCTAssertEqual(send(&record, order("a", "b", "d", "c"), [stop("t", 0), stop("s", 1), stop("u", 2)]), ["t", "s"])
    }

    func testEveryRankFieldCounts() {
        var record = RankRecord()
        send(&record, [night("a", 0, score: 9)], [stop("s", 0)])
        XCTAssertEqual(send(&record, [night("a", 0, score: 8.9)], [stop("s", 0)]), ["a"], "its score")
        XCTAssertEqual(send(&record, [night("a", 0, .fine, score: 8.9)], [stop("s", 0)]), ["a"], "its bucket")
        XCTAssertEqual(send(&record, [night("a", 0, .fine, score: 8.9)], [stop("s", 0, .meh)]), ["s"])
        XCTAssertEqual(send(&record, [night("a", 0, .fine, score: 8.900_000_000_01)], [stop("s", 0, .meh)]), [],
                       "a round trip through JSON isn't a change")
    }

    /// A night sent with no score leaves the one the server has, whatever that is.
    func testAScoreTheServerWasNeverSentIsSent() {
        var record = RankRecord()
        let bare = NightRankRow(id: "a", bucket: .loved, rankIndex: 0, score: nil)
        send(&record, [bare])
        XCTAssertEqual(send(&record, [bare]), [])
        XCTAssertEqual(send(&record, [night("a", 0, score: 9)]), ["a"])
    }

    func testIdsMatchInAnyCase() {
        var record = RankRecord()
        send(&record, [night("AB", 0)], [stop("CD", 0)])
        XCTAssertEqual(send(&record, [night("ab", 0)], [stop("cd", 0)]), [])
    }

    // MARK: Nights and stops that come and go

    func testANewNightAndStopAreSent() {
        var record = RankRecord()
        send(&record, order("a"), [stop("s", 0)])
        XCTAssertEqual(send(&record, order("a", "b"), [stop("s", 0), stop("t", 1)]), ["b", "t"])
    }

    /// Deleted, taken out of the rankings, or left out because it isn't saved yet: once it is back it
    /// goes, even with the very rank it had.
    func testARowThatWasLeftOutIsSentWhenItIsBack() {
        var record = RankRecord()
        send(&record, order("a", "b"), [stop("s", 0), stop("t", 1)])
        XCTAssertEqual(send(&record, order("a"), [stop("s", 0)]), [])
        XCTAssertEqual(send(&record, order("a", "b"), [stop("s", 0), stop("t", 1)]), ["b", "t"])
    }

    /// `syncNight` and the other saves write ranks of their own.
    func testRowsAnotherWriteTouchedAreSent() {
        var record = RankRecord()
        send(&record, order("a", "b"), [stop("s", 0), stop("t", 1)])
        record.forget(["B", "t"])
        XCTAssertEqual(send(&record, order("a", "b"), [stop("s", 0), stop("t", 1)]), ["b", "t"])
    }

    // MARK: Failures

    /// The reply to b was lost: it may have landed, and so may a write that was sent again.
    func testAfterAnUnknownFailureEverythingGoes() {
        var record = RankRecord()
        send(&record, order("a", "b", "c"), [stop("s", 0)])
        let due = record.begin(nights: order("a", "c", "b"), stops: [stop("s", 0)], for: me, now: now)
        XCTAssertEqual(due.nights.map(\.id), ["c", "b"])
        record.saved(due.nights[0], in: due)
        record.finish(due, isCertain: false)

        let ticket = record.startRead(now: now)
        record.read(nights: order("a", "c", "b"), stops: [stop("s", 0)], for: me, ticket: ticket)
        XCTAssertEqual(send(&record, order("a", "c", "b"), [stop("s", 0)]), ["a", "c", "b", "s"],
                       "a load in between doesn't settle it: the write could land after it")
        XCTAssertEqual(send(&record, order("a", "c", "b"), [stop("s", 0)]), [], "settled")
    }

    func testARefusedRowGoesAgainOnItsOwn() {
        var record = RankRecord()
        let due = record.begin(nights: order("a", "b"), stops: [stop("s", 0)], for: me, now: now)
        record.saved(due.nights[0], in: due)
        record.saved(due.stops[0], in: due)
        record.finish(due, isCertain: true)
        XCTAssertEqual(send(&record, order("a", "b"), [stop("s", 0)]), ["b"])
    }

    // MARK: The server's own answer

    func testALibraryThatLoadedFillsIt() {
        var record = RankRecord()
        let ticket = record.startRead(now: now)
        record.read(nights: order("a", "b", "c"), stops: [stop("s", 0)], for: me, ticket: ticket)
        XCTAssertEqual(send(&record, order("a", "c", "b"), [stop("s", 0), stop("t", 1)]), ["c", "b", "t"])
    }

    /// Read before the re-rank landed, answered after: it has the old order.
    func testAnAnswerFromBeforeAWriteIsIgnored() {
        var record = RankRecord()
        send(&record, order("a", "b"))
        let before = record.startRead(now: now)
        send(&record, order("b", "a"))
        record.read(nights: order("a", "b"), stops: [], for: me, ticket: before)
        XCTAssertEqual(send(&record, order("b", "a")), [])
        XCTAssertEqual(send(&record, order("a", "b")), ["a", "b"])

        let beforeSave = record.startRead(now: now)
        record.forget(["a"])
        record.read(nights: order("a", "b"), stops: [], for: me, ticket: beforeSave)
        XCTAssertEqual(send(&record, order("a", "b")), ["a"])
    }

    func testAnAnswerIsIgnoredWhileAnOrderIsOnItsWay() {
        var record = RankRecord()
        let before = record.startRead(now: now)
        let due = record.begin(nights: order("a"), stops: [], for: me, now: now)
        XCTAssertNil(record.startRead(now: now))
        record.read(nights: order("a", "b"), stops: [], for: me, ticket: before)
        record.saved(due.nights[0], in: due)
        record.finish(due, isCertain: true)
        XCTAssertEqual(send(&record, order("a", "b")), ["b"])
    }

    /// Another phone can have changed the order since.
    func testAnOldRecordIsReadAgainOrNotTrusted() {
        var record = RankRecord()
        XCTAssertFalse(record.needsRead(for: me, now: now), "nothing to check: everything goes")
        send(&record, order("a", "b"))
        let soon = now.addingTimeInterval(RankRecord.trustedFor - 1)
        let later = now.addingTimeInterval(RankRecord.trustedFor)
        XCTAssertFalse(record.needsRead(for: me, now: soon))
        XCTAssertTrue(record.needsRead(for: me, now: later))
        XCTAssertTrue(record.needsRead(for: me, now: now.addingTimeInterval(-60)), "the clock was set back")

        var unread = record
        XCTAssertEqual(send(&unread, order("a", "b"), at: later), ["a", "b"], "it couldn't be read")

        let ticket = record.startRead(now: later)
        record.read(nights: order("b", "a"), stops: [], for: me, ticket: ticket)
        XCTAssertFalse(record.needsRead(for: me, now: later))
        XCTAssertEqual(send(&record, order("a", "b"), at: later), ["a", "b"], "the other phone's order is replaced")
        XCTAssertEqual(send(&record, order("a", "b"), at: later), [])
    }

    /// Sending a few rows says nothing about the rest, so it doesn't make the record any newer.
    func testASmallChangeDoesntRenewIt() {
        var record = RankRecord()
        send(&record, order("a", "b", "c"))
        send(&record, order("a", "c", "b"), at: now.addingTimeInterval(RankRecord.trustedFor - 1))
        XCTAssertTrue(record.needsRead(for: me, now: now.addingTimeInterval(RankRecord.trustedFor)))
    }

    // MARK: Accounts

    func testSigningOutStartsAfresh() {
        var record = RankRecord()
        send(&record, order("a"), [stop("s", 0)])
        record.clear()
        XCTAssertEqual(send(&record, order("a"), [stop("s", 0)]), ["a", "s"])
    }

    func testAnotherAccountStartsAfresh() {
        var record = RankRecord()
        send(&record, order("a"))
        XCTAssertEqual(send(&record, order("a"), as: me.uppercased()), [], "the same account")
        XCTAssertEqual(send(&record, order("a"), as: other), ["a"])
        XCTAssertEqual(send(&record, order("a")), ["a"])
    }

    /// Signed out halfway through an order, and in again: its last rows say nothing about this one.
    func testAnOrderCutShortBySigningOutRecordsNothing() {
        var record = RankRecord()
        let due = record.begin(nights: order("a", "b"), stops: [stop("s", 0)], for: me, now: now)
        record.saved(due.nights[0], in: due)
        let ticket = record.startRead(now: now)
        record.clear()
        record.saved(due.nights[1], in: due)
        record.saved(due.stops[0], in: due)
        record.finish(due, isCertain: true)
        record.read(nights: order("a", "b"), stops: [], for: me, ticket: ticket)
        XCTAssertEqual(send(&record, order("a", "b"), [stop("s", 0)]), ["a", "b", "s"])
    }
}
