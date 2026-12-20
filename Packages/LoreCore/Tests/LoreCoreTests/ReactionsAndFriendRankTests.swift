import XCTest
@testable import LoreCore

/// Reactions as faces and words (no stickers, no counts) and the feed's top-10 rank chip.
final class ReactionsTests: XCTestCase {
    private func r(_ id: String, _ name: String, _ kind: ReactionKind) -> NightReaction {
        NightReaction(userId: id, name: name, kind: kind)
    }

    func testTheWords() {
        XCTAssertEqual(ReactionKind.allCases.map(\.word), ["Legendary", "I was there", "Take me next time"])
        XCTAssertEqual(ReactionKind(server: nil), .legendary, "a like from before the column is a Legendary")
        XCTAssertEqual(ReactionKind(server: "next"), .next)
        XCTAssertNil(ReactionKind(server: "core"), "a word this build doesn't know is left out")
    }

    func testIWasThereIsOnlyForPeopleOnTheNight() {
        XCTAssertEqual(Reactions.trayKinds(viewerTagged: true), [.legendary, .there, .next])
        XCTAssertEqual(Reactions.trayKinds(viewerTagged: false), [.legendary, .next])
    }

    func testPickingYourWordAgainTakesItBack() {
        XCTAssertEqual(Reactions.toggled(current: nil, picked: .legendary), .legendary)
        XCTAssertNil(Reactions.toggled(current: .legendary, picked: .legendary))
        XCTAssertEqual(Reactions.toggled(current: .legendary, picked: .next), .next)
    }

    func testFacesAndWordsNeverACount() {
        let s = Reactions.summary([r("sam", "Sam", .legendary), r("jo", "Jo", .next)], viewerId: "me")
        XCTAssertEqual(s.faces.map(\.name), ["Sam", "Jo"])
        XCTAssertEqual(s.line, "Sam Legendary · Jo Take me next time")
        XCTAssertEqual(s.spoken, "Sam: Legendary. Jo: Take me next time.")
        let many = Reactions.summary([r("a", "Ava", .legendary), r("b", "Ben", .legendary), r("c", "Cal", .next),
                                      r("d", "Dee", .legendary)], viewerId: nil)
        XCTAssertEqual(many.faces.count, 3, "at most three faces")
        XCTAssertEqual(many.line, "Ava Legendary · Ben Legendary and others")
        XCTAssertNil(many.line.range(of: #"\d"#, options: .regularExpression), "no number anywhere")
    }

    func testYoursSaysYouAndBlockedOrNamelessPeopleAreLeftOut() {
        let s = Reactions.summary([r("ME", "riley", .there), r("x", "Xavier", .legendary), r("anon", "", .next),
                                   r("sam", "Sam", .next), r("sam", "Sam", .legendary)],
                                  viewerId: "me", blockedIds: ["X"])
        XCTAssertEqual(s.line, "You I was there · Sam Take me next time")
        XCTAssertEqual(s.faces.map(\.userId), ["ME", "sam"], "each person once")
        XCTAssertTrue(Reactions.summary([], viewerId: "me").isEmpty)
    }

    func testTheButtonsLabel() {
        XCTAssertEqual(Reactions.buttonLabel(mine: nil), "React")
        XCTAssertEqual(Reactions.buttonLabel(mine: .next), "Your reaction: Take me next time")
    }
}

final class FriendRankTests: XCTestCase {
    func testTheChipShowsInsideTheirTopTen() {
        XCTAssertEqual(FriendRank.showMax, 10, "Noah, Dec 19: Top 10 (it was 5)")
        XCTAssertEqual(FriendRank.feedChip(position: 1, score: "9.6"), "#1 · 9.6")
        XCTAssertEqual(FriendRank.feedChip(position: 4, score: "8.9"), "#4 · 8.9")
        XCTAssertEqual(FriendRank.feedChip(position: 6, score: "8.4"), "#6 · 8.4", "6 to 10 now show")
        XCTAssertEqual(FriendRank.feedChip(position: 10, score: "8.0"), "#10 · 8.0")
        XCTAssertNil(FriendRank.feedChip(position: 11, score: "7.9"), "outside the top 10: the score alone")
        XCTAssertNil(FriendRank.feedChip(position: nil, score: "7.9"), "not ranked: the score alone")
        XCTAssertNil(FriendRank.feedChip(position: 0, score: "7.9"))
        XCTAssertEqual(FriendRank.feedChip(position: 3, score: nil), "#3", "scores still locked: the place only")
    }

    func testThePositionComesFromRankIndex() {
        XCTAssertEqual(FriendRank.position(rankIndex: 0), 1)
        XCTAssertEqual(FriendRank.position(rankIndex: 9), 10)
        XCTAssertNil(FriendRank.position(rankIndex: nil))
        XCTAssertNil(FriendRank.position(rankIndex: -1))
        XCTAssertTrue(FriendRank.shows(FriendRank.position(rankIndex: 9)))
        XCTAssertFalse(FriendRank.shows(FriendRank.position(rankIndex: 10)))
    }

    func testVoiceOver() {
        XCTAssertEqual(FriendRank.feedChipSpoken(position: 4, score: "8.9"), "Their number 4, score 8.9")
        XCTAssertEqual(FriendRank.feedChipSpoken(position: 4, score: nil), "Their number 4")
        XCTAssertNil(FriendRank.feedChipSpoken(position: 12, score: "8.9"))
    }

    /// One rule everywhere a friend's place shows: the feed, the shared night and Our NYE.
    func testTheSharedNightUsesTheSameRule() {
        XCTAssertEqual(sharedNightRankShowMax, FriendRank.showMax)
        XCTAssertEqual(SharedRank(rankIndex: FriendRank.showMax - 1, isMe: false), .position(FriendRank.showMax))
        XCTAssertEqual(SharedRank(rankIndex: FriendRank.showMax, isMe: false), .ranked)
        XCTAssertEqual(sharedNightRankChip(position: FriendRank.showMax), "#\(FriendRank.showMax)")
    }

    /// The server's `shared_night` reads the same number, and the guardrail doc says so.
    func testTheServerAndTheGuardrailSayTopTen() throws {
        let root = CopyLintTests.repoRoot
        let sql = try String(contentsOf: root.appendingPathComponent(
            "supabase/migrations/20261219200000_hall_of_fame_reactions.sql"), encoding: .utf8)
        XCTAssertTrue(sql.contains("('friend_rank_show_max', \(FriendRank.showMax), \(FriendRank.showMax),"))
        XCTAssertTrue(sql.contains("mn.rank_index < lore_private.param('friend_rank_show_max', \(FriendRank.showMax))"))
        let doc = try String(contentsOf: root.appendingPathComponent("docs/emotion-guardrails.md"), encoding: .utf8)
        XCTAssertTrue(doc.contains("their top 10"), "the guardrail doc must state the top-10 rule")
        XCTAssertFalse(doc.contains("(their top 5)"), "the old top-5 line is gone")
    }
}
