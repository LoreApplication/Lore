import XCTest
@testable import LoreCore

/// "Our NYE, ranked": who is on the card, what it says about each of them, and the verdict line.
final class OurNYETests: XCTestCase {

    private func me(_ position: Int?, _ bucket: Bucket? = .loved) -> CompareSide {
        CompareSide(name: "noah", position: position, bucket: bucket, isMe: true)
    }
    private func friend(_ name: String, _ position: Int?, _ bucket: Bucket? = .loved) -> CompareSide {
        CompareSide(name: name, position: position, bucket: bucket, isMe: false)
    }
    private func unranked(_ name: String) -> CompareSide { friend(name, nil, nil) }

    // MARK: When the card shows

    func testShowsOnlyForANewYearsEveWithAResult() {
        let sides = [me(2), friend("Sam", 1)]
        XCTAssertTrue(showsOurNYE(nightDate: "2026-12-31", sides: sides))
        XCTAssertFalse(showsOurNYE(nightDate: "2026-12-30", sides: sides))
        XCTAssertFalse(showsOurNYE(nightDate: nil, sides: sides))
        XCTAssertFalse(showsOurNYE(nightDate: "2026-12-31", sides: [me(2)]))
        XCTAssertFalse(showsOurNYE(nightDate: "2026-12-31", sides: [me(2), unranked("Sam")]))
        XCTAssertFalse(showsOurNYE(nightDate: "2026-12-31", sides: [me(2), .anonymous]))
    }

    func testYears() {
        XCTAssertEqual(ourNYEYears("2026-12-31"), "2026 → 2027")
        XCTAssertNil(ourNYEYears("2026-12-30"))
    }

    func testRatings() {
        XCTAssertEqual([Bucket.loved, .fine, .meh].map(nightRatingLabel), ["Great night", "Good night", "Meh"])
    }

    // MARK: Rows

    func testRowsKeepTheOrderAndShowRankThenRating() {
        XCTAssertEqual(ourNYERows([me(2), friend("Sam", 1), friend("Ben", 5, .fine)]), [
            OurNYERow(name: "You", rank: "#2", detail: "Great night", isMe: true, isAnonymous: false),
            OurNYERow(name: "Sam", rank: "#1", detail: "Great night", isMe: false, isAnonymous: false),
            OurNYERow(name: "Ben", rank: "#5", detail: "Good night", isMe: false, isAnonymous: false),
        ])
    }

    /// A friend's place outside their top 10 is hidden, and so is the rating that would hint at it.
    func testAFriendsLowPlaceIsHiddenButYoursIsnt() {
        let rows = ourNYERows([me(17, .meh), friend("Sam", 14, .meh)])
        XCTAssertEqual(rows[0].rank, "#17")
        XCTAssertEqual(rows[0].detail, "Meh")
        XCTAssertEqual(rows[1].rank, "Ranked")
        XCTAssertNil(rows[1].detail)
    }

    /// The card and the shared night (`SharedRank`) show and hide the same places.
    func testPlacesFollowTheSharedNightRule() {
        for place in 1...14 {
            let rows = ourNYERows([me(place), friend("Sam", place)])
            XCTAssertEqual(rows[0].rank, SharedRank(rankIndex: place - 1, isMe: true).label)
            XCTAssertEqual(rows[1].rank, SharedRank(rankIndex: place - 1, isMe: false).label)
        }
    }

    func testPrivateCopyStaysAnonymous() {
        // Even if the server sent a name and a place with no user id.
        let sides = compareSides(rows: [(userId: "me", name: "noah", rankIndex: 1, bucket: "loved"),
                                        (userId: "s", name: "Sam", rankIndex: 0, bucket: "loved"),
                                        (userId: nil, name: "Riley", rankIndex: 0, bucket: "meh")], myId: "me")
        XCTAssertEqual(ourNYERows(sides).last,
                       OurNYERow(name: "Someone else who was there", rank: nil, detail: "Kept theirs private",
                                 isMe: false, isAnonymous: true))
        XCTAssertFalse(ourNYEVerdict(sides)!.contains("Riley"))
    }

    func testTheSharedImageLeavesOutPrivateAndUnrankedPeople() {
        let sides = [me(2), friend("Sam", 1), unranked("Ben"), .anonymous]
        XCTAssertEqual(ourNYERows(sides).count, 4)
        XCTAssertEqual(ourNYERows(sides)[2].detail, "Hasn't ranked yet")
        XCTAssertEqual(ourNYERows(sides, forSharing: true).map(\.name), ["You", "Sam"])
    }

    // MARK: The verdict line

    func testEveryoneAgrees() {
        XCTAssertEqual(ourNYEVerdict([me(1), friend("Sam", 1)]), "#1 for both of you.")
        XCTAssertEqual(ourNYEVerdict([me(1), friend("Sam", 1), friend("Ben", 1)]), "#1 for all 3 of you.")
        XCTAssertEqual(ourNYEVerdict([me(2), friend("Sam", 3)]), "Both of you put it in your top 3.")
        XCTAssertEqual(ourNYEVerdict([me(2), friend("Sam", 1), friend("Ben", 3)]), "All 3 of you put it in your top 3.")
        XCTAssertEqual(ourNYEVerdict([me(2), friend("Sam", 5)]), "Both of you put it in your top 5.")
    }

    /// "All" needs everyone: not with a private copy, or someone who hasn't ranked.
    func testNeverSaysAllWhenSomeoneIsPrivateOrUnranked() {
        for extra in [CompareSide.anonymous, unranked("Ben")] {
            XCTAssertEqual(ourNYEVerdict([me(2), friend("Sam", 1), extra]), "Your #2. Sam's #1.")
        }
    }

    func testOtherwiseNamesOnlyTopFivePlaces() {
        XCTAssertEqual(ourNYEVerdict([me(12), friend("Sam", 2), friend("Chris", 4), friend("Ben", 9)]),
                       "Sam's #2. Chris' #4.")
        XCTAssertNil(ourNYEVerdict([me(12), friend("Sam", 9)]))
    }

    func testNamesAtMostThree() {
        let sides = [me(2), friend("Sam", 1), friend("Ben", 3), friend("Maya", 4), unranked("Leo")]
        XCTAssertEqual(ourNYEVerdict(sides), "Your #2. Sam's #1. Ben's #3.")
    }
}
