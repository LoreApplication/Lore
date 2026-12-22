import XCTest
@testable import LoreCore

/// Answers from the server that are older than what's on screen, and comments sent twice.
final class FreshAnswersTests: XCTestCase {

    // MARK: Whole lists

    func testALoadWithNothingInItsWayIsShown() {
        var loads = FreshLoads()
        let t = loads.startLoad()
        XCTAssertEqual(loads.answer(t), .apply)
    }

    /// The bug: block someone while the block list loads, and the old list put them back.
    func testALoadFromBeforeAChangeIsNotShown() {
        var loads = FreshLoads()
        let t = loads.startLoad()
        loads.beginChange()
        XCTAssertFalse(loads.endChange(), "no answer was dropped yet, so nothing is owed")
        XCTAssertEqual(loads.answer(t), .askAgain)
        XCTAssertEqual(loads.answer(loads.startLoad()), .apply)
    }

    /// A row that is already saved goes in while the list loads, with no send around it.
    func testALoadFromBeforeASavedRowCameInIsAskedForAgain() {
        var loads = FreshLoads()
        let t = loads.startLoad()
        loads.noteChange()
        XCTAssertFalse(loads.isChanging)
        XCTAssertEqual(loads.answer(t), .askAgain)
        XCTAssertEqual(loads.answer(loads.startLoad()), .apply)
    }

    func testALoadThatComesBackDuringAChangeIsAskedForAgainWhenItEnds() {
        var loads = FreshLoads()
        let before = loads.startLoad()
        loads.beginChange()
        let during = loads.startLoad()
        XCTAssertEqual(loads.answer(before), .drop)
        XCTAssertEqual(loads.answer(during), .drop)
        XCTAssertTrue(loads.endChange())
        XCTAssertFalse(loads.endChange(), "an end with no start changes nothing")
        XCTAssertEqual(loads.answer(loads.startLoad()), .apply)
    }

    func testALoadAskedForDuringAChangeIsNotTrustedAfterIt() {
        var loads = FreshLoads()
        loads.beginChange()
        let during = loads.startLoad()
        _ = loads.endChange()
        XCTAssertEqual(loads.answer(during), .askAgain, "it may have been read before the change landed")
    }

    func testTwoChangesAtOnceWaitForTheLast() {
        var loads = FreshLoads()
        loads.beginChange()
        loads.beginChange()
        XCTAssertEqual(loads.answer(loads.startLoad()), .drop)
        XCTAssertFalse(loads.endChange())
        XCTAssertTrue(loads.isChanging)
        XCTAssertTrue(loads.endChange())
        XCTAssertFalse(loads.isChanging)
    }

    /// The bug: two reloads of the follow requests, and the older one landed last.
    func testAnOlderLoadNeverLandsOnANewerOne() {
        var loads = FreshLoads()
        let first = loads.startLoad()
        let second = loads.startLoad()
        XCTAssertEqual(loads.answer(second), .apply)
        XCTAssertEqual(loads.answer(first), .drop)
    }

    /// A newer load that failed doesn't take the older answer with it.
    func testAnOlderLoadStillCountsWhenTheNewerOneFailed() {
        var loads = FreshLoads()
        let first = loads.startLoad()
        _ = loads.startLoad()
        XCTAssertEqual(loads.answer(first), .apply)
    }

    // MARK: Follow buttons

    /// The bug: answers were only ever added, so a cancelled request stayed Requested.
    func testAnAnswerReplacesTheStateOfThePeopleAskedAbout() {
        var following: Set<String> = ["ana", "ben", "elsewhere"]
        var requested: Set<String> = ["cleo"]
        FollowAnswer(asked: ["ana", "ben", "cleo", "dev"], following: ["ANA"], requested: ["dev"])
            .apply(following: &following, requested: &requested)
        XCTAssertEqual(following, ["ana", "elsewhere"], "someone not asked about keeps theirs")
        XCTAssertEqual(requested, ["dev"])
    }

    func testAFailedHalfChangesNothing() {
        var following: Set<String> = ["ana"]
        var requested: Set<String> = ["cleo"]
        FollowAnswer(asked: ["ana", "cleo"], following: nil, requested: []).apply(following: &following, requested: &requested)
        XCTAssertEqual(following, ["ana"])
        XCTAssertEqual(requested, [])
    }

    func testAnAnswerFromBeforeATapDoesNotCountForThatPerson() {
        var writes = FollowWrites()
        writes.begin("Busy")
        let stamps = writes.stamps(["ana", "busy", "cleo"])
        writes.begin("ana")
        writes.end("ana")
        writes.end("busy")
        XCTAssertEqual(writes.current(["ana", "busy", "cleo", "never-asked"], since: stamps), ["cleo"])
    }

    func testTwoScreensWritingAboutOnePersonBothHaveToEnd() {
        var writes = FollowWrites()
        writes.begin("ana")
        writes.begin("ana")
        writes.end("ana")
        XCTAssertTrue(writes.stamps(["ana"]).isEmpty)
        writes.end("ana")
        let stamps = writes.stamps(["ana"])
        XCTAssertEqual(writes.current(["ana"], since: stamps), ["ana"])
        writes.end("ana")
        XCTAssertEqual(writes.current(["ana"], since: stamps), ["ana"], "an end with no start changes nothing")
    }

    // MARK: Comment counts

    func testALoadedThreadIsTheCount() {
        // A reload finished while the comment was sending: the count on screen has it already.
        XCTAssertEqual(CommentCount.afterSend(now: 4, before: 3, thread: 4, pageSize: 100), 4)
        XCTAssertEqual(CommentCount.afterDelete(now: 3, before: 4, thread: 3, pageSize: 100), 3)
    }

    func testWithoutTheThreadACommentIsCountedOnce() {
        XCTAssertEqual(CommentCount.afterSend(now: 3, before: 3, thread: nil, pageSize: 100), 4)
        XCTAssertEqual(CommentCount.afterSend(now: 4, before: 3, thread: nil, pageSize: 100), 4, "the reload counted it")
        XCTAssertEqual(CommentCount.afterDelete(now: 3, before: 3, thread: nil, pageSize: 100), 2)
        XCTAssertEqual(CommentCount.afterDelete(now: 2, before: 3, thread: nil, pageSize: 100), 2)
        XCTAssertEqual(CommentCount.afterDelete(now: 0, before: 0, thread: nil, pageSize: 100), 0)
    }

    /// A full page is only the newest comments, not all of them.
    func testAFullPageIsNotTheCount() {
        XCTAssertEqual(CommentCount.afterSend(now: 140, before: 140, thread: 101, pageSize: 100), 141)
        XCTAssertEqual(CommentCount.afterSend(now: 140, before: 140, thread: 100, pageSize: 100), 141)
        XCTAssertEqual(CommentCount.afterDelete(now: 140, before: 140, thread: 99, pageSize: 100), 139)
    }

    // MARK: Comment ids

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testTheSameCommentKeepsItsIdUntilItIsPosted() {
        var ids = CommentSendIds()
        let first = ids.id(userId: "Me", nightId: "N1", body: "great night", now: t0)
        XCTAssertEqual(ids.id(userId: "me", nightId: "n1", body: " great night\n", now: t0.addingTimeInterval(60)), first)
        XCTAssertNotNil(UUID(uuidString: first))
        ids.posted(first)
        XCTAssertTrue(ids.isEmpty)
        XCTAssertNotEqual(ids.id(userId: "me", nightId: "n1", body: "great night", now: t0), first,
                          "said again on purpose: a new comment")
    }

    func testAnotherNightPersonOrTextIsAnotherComment() {
        var ids = CommentSendIds()
        let all = [ids.id(userId: "me", nightId: "n1", body: "wow", now: t0),
                   ids.id(userId: "me", nightId: "n2", body: "wow", now: t0),
                   ids.id(userId: "you", nightId: "n1", body: "wow", now: t0),
                   ids.id(userId: "me", nightId: "n1", body: "wow!", now: t0)]
        XCTAssertEqual(Set(all).count, 4)
    }

    /// The bug: the app was closed between two tries, and the comment posted twice.
    func testIdsSurviveARelaunchWithoutTheWords() throws {
        var ids = CommentSendIds()
        let first = ids.id(userId: "me", nightId: "n1", body: "secret words", now: t0)
        let data = try JSONEncoder().encode(ids)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("secret"))
        var back = try JSONDecoder().decode(CommentSendIds.self, from: data)
        XCTAssertEqual(back.id(userId: "me", nightId: "n1", body: "secret words", now: t0), first)
    }

    func testOldTriesAreForgottenAndTheListStaysShort() {
        var ids = CommentSendIds()
        let first = ids.id(userId: "me", nightId: "n1", body: "wow", now: t0)
        XCTAssertNotEqual(ids.id(userId: "me", nightId: "n1", body: "wow",
                                 now: t0.addingTimeInterval(CommentSendIds.lifetime + 1)), first)
        let oldest = ids.id(userId: "me", nightId: "n0", body: "wow", now: t0)
        for i in 1...CommentSendIds.limit { _ = ids.id(userId: "me", nightId: "m\(i)", body: "wow", now: t0) }
        XCTAssertNotEqual(ids.id(userId: "me", nightId: "n0", body: "wow", now: t0), oldest)
    }
}
