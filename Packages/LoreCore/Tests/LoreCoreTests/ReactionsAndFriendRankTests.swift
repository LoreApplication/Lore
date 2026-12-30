import XCTest
@testable import LoreCore

/// Reactions as stars (no visible names, no counts) and the feed's top-10 rank chip.
final class ReactionsTests: XCTestCase {
    private func r(_ id: String, _ name: String, _ kind: ReactionKind) -> NightReaction {
        NightReaction(userId: id, name: name, kind: kind)
    }

    func testTheFiveAndTheirSpokenNames() {
        XCTAssertEqual(ReactionKind.five.map(\.spoken),
                       ["Shooting star", "North Star", "Ringed planet", "Eclipse", "Supernova"])
    }

    func testTheOldWordsComeBackAsStars() {
        XCTAssertEqual(ReactionKind(server: nil), .supernova, "a like from before the column")
        XCTAssertEqual(ReactionKind(server: "legendary"), .supernova)
        XCTAssertEqual(ReactionKind(server: "next"), .shootingStar)
        XCTAssertEqual(ReactionKind(server: "there"), .eclipse)
    }

    func testWhatIsSavedComesBackTheSame() {
        for kind in ReactionKind.five {
            XCTAssertEqual(ReactionKind(server: kind.saved), kind)
            XCTAssertEqual(ReactionKind(server: kind.rawValue), kind)
        }
        XCTAssertEqual(ReactionKind.standIn.saved, "legendary", "every server, and 1.0.1, knows this one")
    }

    /// It used to be left out, and the person with it.
    func testAKindFromANewerLoreIsStillTheirStar() {
        for kind in ["comet", "", "Planet"] { XCTAssertEqual(ReactionKind(server: kind), .other, kind) }
        XCTAssertFalse(ReactionKind.five.contains(.other), "never offered")
        let shown = Reactions.shown([r("jo", "Jo", ReactionKind(server: "comet"))], viewerId: "me")
        XCTAssertEqual(Reactions.line(shown), "Jo reacted")
        XCTAssertEqual(Reactions.spoken(shown), "Jo: Star.")
    }

    func testTheMigrationTakesEveryKindTheAppSavesAndTheOldOnes() throws {
        let sql = try String(contentsOf: CopyLintTests.repoRoot.appendingPathComponent(
            "supabase/migrations/20261229172000_star_reactions.sql"), encoding: .utf8)
        let check = try XCTUnwrap(sql.components(separatedBy: "add constraint night_likes_kind_check\n").last?
            .components(separatedBy: ";").first)
        for kind in ReactionKind.five.flatMap({ [$0.saved, $0.rawValue] }) + ["legendary", "there", "next"] {
            XCTAssertTrue(check.contains("'\(kind)'"), "\(kind) isn't in \(check)")
        }
    }

    func testPickingYoursAgainTakesItBack() {
        XCTAssertEqual(Reactions.toggled(current: nil, picked: .planet), .planet)
        XCTAssertNil(Reactions.toggled(current: .planet, picked: .planet))
        XCTAssertEqual(Reactions.toggled(current: .planet, picked: .eclipse), .eclipse)
        XCTAssertEqual(Reactions.toggled(current: .other, picked: .eclipse), .eclipse)
    }

    func testTheLineNamesPeopleAndNeverCounts() {
        let all = ["Jo", "Mia", "Leo", "Ava", "Sam"].map { r($0, $0, .planet) }
        XCTAssertNil(Reactions.line([]))
        XCTAssertEqual(Reactions.line(Array(all.prefix(1))), "Jo reacted")
        XCTAssertEqual(Reactions.line(Array(all.prefix(2))), "Jo and Mia reacted")
        XCTAssertEqual(Reactions.line(Array(all.prefix(3))), "Jo, Mia and Leo reacted")
        XCTAssertEqual(Reactions.line(all), "Jo, Mia, Leo and others reacted")
        let crowd = (0..<40).map { r("\($0)", "Sam", .planet) }
        for words in [Reactions.line(crowd) ?? "", Reactions.spoken(crowd)] {
            XCTAssertNil(words.range(of: #"\d"#, options: .regularExpression), "no number anywhere")
        }
        XCTAssertTrue(Reactions.spoken(crowd).hasSuffix("Sam: Ringed planet. And others."))
    }

    func testYoursSaysYouAndBlockedOrNamelessPeopleAreLeftOut() {
        let shown = Reactions.shown([r("ME", "riley", .northStar), r("x", "Xavier", .planet), r("anon", "", .planet),
                                     r("sam", "Sam", .shootingStar), r("sam", "Sam", .planet)],
                                    viewerId: "me", blockedIds: ["X"])
        XCTAssertEqual(shown.map(\.userId), ["ME", "sam"], "each person once")
        XCTAssertEqual(Reactions.line(shown), "You and Sam reacted")
        XCTAssertEqual(Reactions.spoken(shown), "You: North Star. Sam: Shooting star.")
    }

    func testTheButtonsLabel() {
        XCTAssertEqual(Reactions.buttonLabel(mine: nil), "React")
        XCTAssertEqual(Reactions.buttonLabel(mine: .supernova), "Your reaction: Supernova")
    }
}

/// Where the stars go: with 1, 5 and 40, and everything between.
final class ConstellationTests: XCTestCase {
    private let night = "0de00000-0000-4000-8000-000000000041"

    /// Every star is whole, inside the sky and off its neighbours, on a small phone and a big one.
    func testEveryStarHasRoom() {
        for count in 1...Constellation.most {
            for width in [130.0, 207, 264, 341, 408] {
                for (onPage, named) in [(false, false), (true, false), (true, true)] {
                    let sky = Constellation(count: count, onPage: onPage, named: named)
                    let at = sky.points(width: width, night: night)
                    let label = "\(count) in \(width), page \(onPage), named \(named)"
                    XCTAssertEqual(at.count, count, label)
                    let reach = Constellation.reach * sky.scale(in: width)
                    for p in at {
                        XCTAssertGreaterThanOrEqual(p.x, reach - 0.01, label)
                        XCTAssertLessThanOrEqual(p.x, width - reach + 0.01, label)
                        XCTAssertGreaterThanOrEqual(p.y, reach - 0.01, label)
                        XCTAssertLessThanOrEqual(p.y + reach + (sky.named ? Constellation.nameHeight : 0), sky.height + 0.01, label)
                    }
                    for i in at.indices {
                        for j in at.indices where j > i {
                            XCTAssertTrue(abs(at[i].x - at[j].x) >= 2 * reach - 0.01 || abs(at[i].y - at[j].y) >= 2 * reach - 0.01,
                                          "\(label): \(i) is on \(j)")
                        }
                    }
                }
            }
        }
    }

    func testOneFiveAndForty() {
        let one = Constellation(count: 1), five = Constellation(count: 5), forty = Constellation(count: 40)
        XCTAssertEqual([one.rows, five.rows, forty.rows], [1, 1, 4])
        XCTAssertEqual(Constellation(count: 0).height, 0)
        XCTAssertEqual(Constellation(count: 600), forty, "the newest 40 are drawn")
    }

    /// A card is as tall with forty stars as with one.
    func testOnACardTheyAlwaysTakeTheSameStrip() {
        for count in 1...Constellation.most {
            XCTAssertEqual(Constellation(count: count).height, Constellation.cardHeight, accuracy: 0.001, "\(count)")
        }
    }

    func testTheyOnlyShrinkWhereThereIsNoRoom() {
        let five = Constellation(count: 5)
        XCTAssertEqual(five.scale(in: 341), 1)
        XCTAssertEqual(five.scale(in: 130), 0.65, accuracy: 0.001)
    }

    func testANewStarLeavesTheOthersWhereTheyAre() {
        for (few, more) in [(1, 5), (6, 10), (11, 21), (22, 40)] {
            let before = Constellation(count: few).points(width: 341, night: night)
            XCTAssertEqual(before, Array(Constellation(count: more).points(width: 341, night: night).prefix(few)))
        }
    }

    func testEachNightHasItsOwnShapeAndKeepsIt() {
        let sky = Constellation(count: 5)
        XCTAssertEqual(sky.points(width: 341, night: night), sky.points(width: 341, night: night.uppercased()))
        XCTAssertNotEqual(sky.points(width: 341, night: night), sky.points(width: 341, night: "another"))
    }

    func testNamesShowWhileTheyFit() {
        XCTAssertTrue(Constellation(count: 10, onPage: true, named: true).named)
        XCTAssertFalse(Constellation(count: 11, onPage: true, named: true).named)
    }

    func testATapFindsTheNearestStarOrTheNight() {
        let at = [NightSkyPoint(x: 40, y: 40), NightSkyPoint(x: 100, y: 40)]
        XCTAssertEqual(Constellation.nearest(at, x: 58, y: 48), 0)
        XCTAssertEqual(Constellation.nearest(at, x: 84, y: 40), 1)
        XCTAssertNil(Constellation.nearest(at, x: 70, y: 80))
        XCTAssertNil(Constellation.nearest([], x: 0, y: 0))
    }

    func testTheBlinkIsSlowAndNeverGoesDark() {
        for i in 0..<5 {
            for step in 0..<600 {
                let t = Double(step) / 15
                let now = Constellation.glow(i, at: t, amount: 1)
                XCTAssertTrue((0.61...1).contains(now))
                XCTAssertLessThan(abs(now - Constellation.glow(i, at: t + 1 / 15, amount: 1)), 0.03, "no flicker")
                XCTAssertEqual(Constellation.glow(i, at: t, amount: 0), 1, "still")
            }
        }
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
