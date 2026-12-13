import XCTest
@testable import LoreCore

/// The group verdict: revealed once two people have ranked a night; a rank shows only inside that
/// person's top 5 (always yours), otherwise "Ranked"; the consensus only states positives and never
/// counts who is missing; private copies are anonymous and never count. One nudge, mutable.
final class GroupVerdictTests: XCTestCase {
    private func side(_ name: String, _ position: Int?, _ bucket: Bucket? = .loved, me: Bool = false) -> CompareSide {
        CompareSide(name: name, position: position, bucket: position == nil ? nil : bucket, isMe: me)
    }

    func testTop3ForAllFourOfYou() throws {
        let v = try XCTUnwrap(groupVerdict([side("You", 1, me: true), side("Sam Okafor", 1), side("Ben", 3),
                                            side("Maya", 2)]))
        XCTAssertEqual(v.people.map(\.name), ["You", "Sam", "Ben", "Maya"])
        XCTAssertEqual(v.people.map { $0.rank.label }, ["#1", "#1", "#3", "#2"])
        XCTAssertTrue(v.isRevealed)
        XCTAssertTrue(v.everyoneIn)
        XCTAssertEqual(v.consensus(), "Top 3 for all four of you")
        XCTAssertEqual(v.consensus(.us), "Top 3 for all four of us")
    }

    func testTheSameLineAsTheNightPageWhenEveryoneRanked() {
        // #218's people line said "Top 3 for all four of you" for this night; the verdict agrees.
        let sides = [side("You", 1, me: true), side("Sam", 1), side("Ben", 3), side("Maya", 2)]
        XCTAssertEqual(groupVerdict(sides)?.consensus(), nightVerdictLine(sides))
    }

    func testNumberOneForBothOfYou() {
        let v = groupVerdict([side("You", 1, me: true), side("Sam", 1)])
        XCTAssertEqual(v?.consensus(), "#1 for both of you")
        XCTAssertEqual(v?.consensus(.us), "#1 for both of us")
    }

    func testTop5() {
        let v = groupVerdict([side("You", 4, me: true), side("Sam", 5), side("Ben", 2)])
        XCTAssertEqual(v?.consensus(), "Top 5 for all three of you")
    }

    func testOutsideTheirTop5ShowsRankedAndTheLineStaysPositive() throws {
        let v = try XCTUnwrap(groupVerdict([side("You", 1, me: true), side("Sam", 2),
                                            side("Ben", 9, .fine), .anonymous]))
        XCTAssertEqual(v.people.map { $0.rank.label }, ["#1", "#2", "Ranked", nil])
        XCTAssertEqual(v.people.last?.name, compareAnonymousName)
        XCTAssertEqual(v.namedCount, 3, "a private copy never counts")
        XCTAssertEqual(v.consensus(), "Your #1. Sam's #2.")
        XCTAssertEqual(v.consensus(.us), "My #1. Sam's #2.")
    }

    func testYourOwnRankAlwaysShows() throws {
        let v = try XCTUnwrap(groupVerdict([side("You", 12, me: true), side("Sam", 2)]))
        XCTAssertEqual(v.people.first?.rank, .position(12))
        // Your #12 isn't a top-5 line, but you both loved it.
        XCTAssertEqual(v.consensus(), "A great night for both of you")
    }

    func testNothingPositiveToSay() {
        let v = groupVerdict([side("You", 12, .fine, me: true), side("Sam", 30, .meh)])
        XCTAssertNotNil(v)
        XCTAssertNil(v?.consensus(), "no top-5 rank and not all great nights: no line")
    }

    func testRevealedAtTwoNamesWhoRankedWithoutCountingTheRest() throws {
        let v = try XCTUnwrap(groupVerdict([side("You", 2, me: true), side("Sam", 3), side("Ben", nil),
                                            side("Maya", nil)]))
        XCTAssertTrue(v.isRevealed)
        XCTAssertFalse(v.everyoneIn)
        XCTAssertEqual(v.consensus(), "Top 3 for you and Sam")
        XCTAssertEqual(v.consensus(.us), "Top 3 for Sam and me")
        XCTAssertEqual(v.waitingOn, ["Ben", "Maya"])
        XCTAssertNil(verdictWaitingLine(v), "revealed: no waiting line")
    }

    func testWaitingUntilTwoHaveRanked() throws {
        let v = try XCTUnwrap(groupVerdict([side("You", 1, me: true), side("Sam", nil), side("Maya", nil)]))
        XCTAssertFalse(v.isRevealed)
        XCTAssertNil(v.consensus())
        XCTAssertEqual(verdictWaitingLine(v), "Waiting on Sam and Maya")
        XCTAssertEqual(v.people.map { $0.rank.label }, ["#1", nil, nil])
    }

    func testFriendsCanRevealItBeforeYouRank() throws {
        let v = try XCTUnwrap(groupVerdict([side("You", nil, me: true), side("Sam", 1), side("Ben", 2)]))
        XCTAssertTrue(v.isRevealed)
        XCTAssertFalse(v.iHaveRanked)
        XCTAssertEqual(v.consensus(), "Top 3 for Sam and Ben")
        XCTAssertFalse(verdictShowsNudge(v, nudgeable: 1, sent: false), "only someone who ranked it can nudge")
    }

    func testNoVerdictWithoutANamedFriendOrWithoutYou() {
        XCTAssertNil(groupVerdict([side("You", 1, me: true)]))
        XCTAssertNil(groupVerdict([side("You", 1, me: true), .anonymous]))
        XCTAssertNil(groupVerdict([side("Sam", 1), side("Ben", 2)]))
        XCTAssertNil(groupVerdict([]))
    }

    func testBandLabelsAreBensPick() {
        XCTAssertEqual(verdictBandLabel(.loved), "Great night")
        XCTAssertEqual(verdictBandLabel(.fine), "Good night")
        XCTAssertEqual(verdictBandLabel(.meh), "Meh")
        let v = groupVerdict([side("You", 1, me: true), side("Sam", 7, .fine)])
        XCTAssertEqual(v?.people.map(\.band), ["Great night", "Good night"])
    }

    func testTheConsensusNeverCountsWhoIsMissing() {
        let partial = groupVerdict([side("You", 1, me: true), side("Sam", 2), side("Ben", nil), side("Maya", nil),
                                    side("Theo", nil)])
        let line = partial?.consensus() ?? ""
        XCTAssertEqual(line, "Top 3 for you and Sam", "names who ranked it; never \"2 of 5\"")
        XCTAssertFalse(line.contains("of you"), line)
    }

    func testTheNudge() throws {
        let v = try XCTUnwrap(groupVerdict([side("You", 1, me: true), side("Sam", nil), side("Maya", nil)]))
        XCTAssertTrue(verdictShowsNudge(v, nudgeable: 2, sent: false))
        XCTAssertFalse(verdictShowsNudge(v, nudgeable: 2, sent: true), "one nudge from this page")
        XCTAssertFalse(verdictShowsNudge(v, nudgeable: 0, sent: false), "everyone already had theirs, or muted")
        XCTAssertEqual(verdictNudgeTitle(v.waitingOn), "Nudge Sam and Maya?")
        XCTAssertEqual(verdictNudgeTitle(["Sam"]), "Nudge Sam?")
        XCTAssertEqual(nudgeNames(["Sam", "Maya", "Ben", "Theo"]), "Sam, Maya and 2 others")
        let everyone = try XCTUnwrap(groupVerdict([side("You", 1, me: true), side("Sam", 2)]))
        XCTAssertFalse(verdictShowsNudge(everyone, nudgeable: 1, sent: false), "nobody left to nudge")
    }

    func testTheRevealHeading() {
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(groupVerdictTitle, "The verdict is in")
        XCTAssertEqual(groupVerdictEyebrow(nightTitle: "Halloween", nightDate: "2026-10-31", locale: us),
                       "HALLOWEEN \u{00B7} SAT, OCT 31")
        XCTAssertEqual(groupVerdictEyebrow(nightTitle: " ", nightDate: "2026-10-31", locale: us), "SAT, OCT 31")
    }

    func testTheNudgePreviewMatchesThePush() {
        let p = verdictNudgePreview(nightTitle: "Halloween", rankedNames: ["Riley Owner", "Ben Ito"])
        XCTAssertEqual(p.title, "Halloween's verdict is waiting on you")
        XCTAssertEqual(p.body, "Riley and Ben ranked it. Where does it land for you?")
        XCTAssertEqual(verdictNudgePreview(nightTitle: " ", rankedNames: []).body, "Where does it land for you?")
        XCTAssertEqual(verdictNudgeRules.count, 2)
    }
}
