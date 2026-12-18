import XCTest
@testable import LoreCore

/// `match_contacts` counts every number sent toward a daily cap, repeats included. Feed
/// re-checked the whole address book every time it appeared, so a 2,500-contact address book
/// used the 10,000 cap up in four visits, and for the rest of the day every friend on Lore looked
/// like someone to invite. `ContactMatchMemo` keeps recent answers so repeats aren't sent.
final class ContactMatchMemoTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let me = "me"

    func testFirstLookupAsksForEveryNumberOnce() {
        var memo = ContactMatchMemo<String>()
        let r = memo.lookup(["+1", "+2", "+1", "+3"], owner: me, now: t0)
        XCTAssertEqual(r.unknown, ["+1", "+2", "+3"])
        XCTAssertTrue(r.known.isEmpty)
    }

    func testRepeatedCheckSendsNothingAndKeepsTheMatches() {
        var memo = ContactMatchMemo<String>()
        let phones = (0..<2500).map { "+1415555\($0)" }
        _ = memo.lookup(phones, owner: me, now: t0)
        memo.record(asked: phones, found: [(phone: phones[7], match: "ana"), (phone: phones[900], match: "leo")],
                    owner: me, now: t0)

        let again = memo.lookup(phones, owner: me, now: t0.addingTimeInterval(60))
        XCTAssertTrue(again.unknown.isEmpty, "a repeat visit spends none of the daily cap")
        XCTAssertEqual(again.known, ["ana", "leo"], "friends on Lore are still found")
    }

    func testANumberThatMatchedNobodyIsRememberedToo() {
        var memo = ContactMatchMemo<String>()
        memo.record(asked: ["+1"], found: [], owner: me, now: t0)
        let r = memo.lookup(["+1", "+2"], owner: me, now: t0)
        XCTAssertEqual(r.unknown, ["+2"])
        XCTAssertTrue(r.known.isEmpty)
    }

    func testAnswersExpireAfterTheTTL() {
        var memo = ContactMatchMemo<String>(ttl: 100)
        memo.record(asked: ["+1"], found: [(phone: "+1", match: "ana")], owner: me, now: t0)
        XCTAssertEqual(memo.lookup(["+1"], owner: me, now: t0.addingTimeInterval(99)).known, ["ana"])
        XCTAssertEqual(memo.lookup(["+1"], owner: me, now: t0.addingTimeInterval(100)).unknown, ["+1"],
                       "someone who joined since is found after the memo expires")
    }

    func testAClockSetBackwardsAsksAgain() {
        var memo = ContactMatchMemo<String>(ttl: 100)
        memo.record(asked: ["+1"], found: [], owner: me, now: t0)
        XCTAssertEqual(memo.lookup(["+1"], owner: me, now: t0.addingTimeInterval(-10)).unknown, ["+1"])
    }

    func testAnotherAccountStartsEmpty() {
        var memo = ContactMatchMemo<String>()
        memo.record(asked: ["+1"], found: [(phone: "+1", match: "ana")], owner: "alice", now: t0)
        let r = memo.lookup(["+1"], owner: "bob", now: t0)
        XCTAssertEqual(r.unknown, ["+1"], "one account's matches never show for the next account")
        XCTAssertTrue(r.known.isEmpty)
    }

    func testClearForgetsEverything() {
        var memo = ContactMatchMemo<String>()
        memo.record(asked: ["+1"], found: [(phone: "+1", match: "ana")], owner: me, now: t0)
        memo.clear()
        XCTAssertEqual(memo.lookup(["+1"], owner: me, now: t0).unknown, ["+1"])
    }

    func testAnAnswerWithoutMatchedNumbersIsNotKept() {
        // An older server doesn't say which number found each account: nothing is pinned.
        var memo = ContactMatchMemo<String>()
        memo.record(asked: ["+1", "+2"], found: [(phone: nil, match: "ana")], owner: me, now: t0)
        XCTAssertEqual(memo.lookup(["+1", "+2"], owner: me, now: t0).unknown, ["+1", "+2"])
    }

    func testTwoAccountsOnOneNumberAreBothKept() {
        var memo = ContactMatchMemo<String>()
        memo.record(asked: ["+1"], found: [(phone: "+1", match: "ana"), (phone: "+1", match: "ana2")],
                    owner: me, now: t0)
        XCTAssertEqual(memo.lookup(["+1"], owner: me, now: t0).known, ["ana", "ana2"])
    }
}
