import XCTest
@testable import LoreCore

/// compare_night's anonymous rows: a friend whose own copy of the night is private comes back
/// with no user id, name, place or bucket, and shows as "Someone else who was there".
final class CompareAnonymousTests: XCTestCase {
    private let me = CompareSide(name: "noah", position: 2, bucket: .fine, isMe: true)
    private let mollie = CompareSide(name: "Mollie", position: 1, bucket: .loved, isMe: false)
    private let sam = CompareSide(name: "Sam", position: nil, bucket: nil, isMe: false)

    func testRowWithNoUserIdIsAnAnonymousSide() {
        let sides = compareSides(rows: [
            (userId: "OWNER", name: "Mollie", rankIndex: 0, bucket: "loved"),
            (userId: "me", name: "noah", rankIndex: 1, bucket: "fine"),
            (userId: nil, name: "", rankIndex: nil, bucket: nil),
        ], myId: "ME")
        XCTAssertEqual(sides, [me, mollie, .anonymous])
        XCTAssertTrue(sides[2].isAnonymous)
        XCTAssertEqual(sides[2].name, "Someone else who was there")
        XCTAssertNil(sides[2].position)
        XCTAssertNil(sides[2].bucket)
        XCTAssertFalse(sides[2].isMe)
    }

    /// Two private copies are two people: anonymous rows are never merged as repeats.
    func testEachAnonymousRowIsItsOwnSide() {
        let sides = compareSides(rows: [
            (userId: nil, name: "", rankIndex: nil, bucket: nil),
            (userId: "", name: "", rankIndex: nil, bucket: nil),
            (userId: "sam", name: "Sam", rankIndex: nil, bucket: nil),
        ], myId: "me")
        XCTAssertEqual(sides, [.anonymous, .anonymous, sam])
    }

    /// If a row with no id ever carried a name, rank or bucket, none of it is shown.
    func testAnonymousSideIgnoresAnyStrayDetails() {
        let sides = compareSides(rows: [(userId: nil, name: "Jo", rankIndex: 3, bucket: "loved")], myId: "me")
        XCTAssertEqual(sides, [.anonymous])
        XCTAssertFalse(sides[0].hasRanked)
    }

    func testAnonymousSidesDontCountForSharing() {
        XCTAssertFalse(compareCanShare([me, .anonymous]), "nothing to compare with a private ranking")
        XCTAssertTrue(compareCanShare([me, mollie, .anonymous]))
    }

    func testNoVerdictLineForAnAnonymousSide() {
        XCTAssertEqual(compareVerdicts([me, mollie, sam, .anonymous]),
                       ["Mollie liked it more than you did.", "Sam hasn't ranked yet."])
        XCTAssertEqual(compareVerdicts([mollie, .anonymous]), [], "no lines without your side")
    }

    func testSubtitleNamesCountAnonymousFriendsWithoutNamingThem() {
        XCTAssertEqual(compareFriendNames([me, mollie, sam]), ["Mollie", "Sam"])
        XCTAssertEqual(compareFriendNames([me, mollie, .anonymous]), ["Mollie", "someone else"])
        XCTAssertEqual(compareFriendNames([me, .anonymous, .anonymous]), ["2 others"])
        XCTAssertEqual(personFromNames(compareFriendNames([me, mollie, .anonymous])), "Mollie and someone else")
    }

    /// Regression: two friends read "you and Mollie and Sam were there". It also starts with a
    /// capital, since at large text it starts its own line under the date.
    func testWhoLineJoinsTheNamesWithOneAnd() {
        XCTAssertEqual(compareWhoLine([me]), "")
        XCTAssertEqual(compareWhoLine([me, mollie]), "You and Mollie were there")
        XCTAssertEqual(compareWhoLine([me, mollie, sam]), "You, Mollie and Sam were there")
        XCTAssertEqual(compareWhoLine([me, mollie, .anonymous]), "You, Mollie and someone else were there")
        XCTAssertEqual(compareWhoLine([me, mollie, sam, .anonymous]), "You, Mollie, Sam and 1 more were there")
        XCTAssertEqual(compareWhoLine([me, .anonymous, .anonymous]), "You and 2 others were there")
    }

    func testAnonymousCaption() {
        XCTAssertEqual(compareAnonymousCaption, "Kept theirs private")
    }
}
