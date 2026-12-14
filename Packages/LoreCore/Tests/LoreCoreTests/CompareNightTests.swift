import XCTest
@testable import LoreCore

final class CompareNightTests: XCTestCase {
    private func side(_ name: String, _ bucket: Bucket?, _ pos: Int? = 1, me: Bool = false) -> CompareSide {
        CompareSide(name: name, position: pos, bucket: bucket, isMe: me)
    }

    func testSameBucket() {
        XCTAssertEqual(compareVerdict(me: side("You", .loved, me: true), friend: side("Sam", .loved)),
                       "You and Sam both loved it.")
        XCTAssertEqual(compareVerdict(me: side("You", .fine, me: true), friend: side("Sam", .fine)),
                       "You and Sam both thought it was fine.")
        XCTAssertEqual(compareVerdict(me: side("You", .meh, me: true), friend: side("Sam", .meh)),
                       "Neither you nor Sam loved it.")
    }

    func testDifferentBuckets() {
        XCTAssertEqual(compareVerdict(me: side("You", .loved, me: true), friend: side("Sam", .fine)),
                       "You liked it more than Sam did.")
        XCTAssertEqual(compareVerdict(me: side("You", .meh, me: true), friend: side("Sam", .fine)),
                       "Sam liked it more than you did.")
    }

    func testUnranked() {
        XCTAssertEqual(compareVerdict(me: side("You", nil, me: true), friend: side("Sam", .loved)),
                       "Rank it to see how you compare.")
        XCTAssertEqual(compareVerdict(me: side("You", .loved, me: true), friend: side("Sam", nil)),
                       "Sam hasn't ranked yet.")
    }

    /// A tagged friend who hasn't ranked (compare_night's row with no night): no place, no
    /// bucket, and the card says so in the same words as the verdict line.
    func testNotRankedYet() {
        let sam = CompareSide(name: "Sam", position: nil, bucket: nil, isMe: false)
        XCTAssertFalse(sam.hasRanked)
        XCTAssertTrue(side("Sam", .fine, nil).hasRanked)
        XCTAssertTrue(side("Sam", nil, 3).hasRanked)
        XCTAssertEqual(compareNotRankedCaption(isMe: false), "Hasn't ranked yet")
        XCTAssertEqual(compareNotRankedCaption(isMe: true), "Haven't ranked yet")
        XCTAssertEqual(compareVerdict(me: side("You", .loved, me: true), friend: sam), "Sam hasn't ranked yet.")
    }

    func testShareNeedsAFriendWhoRanked() {
        let me = CompareSide(name: "noah", position: 2, bucket: .fine, isMe: true)
        let ranked = CompareSide(name: "Mollie", position: 1, bucket: .loved, isMe: false)
        let notYet = CompareSide(name: "Sam", position: nil, bucket: nil, isMe: false)
        XCTAssertTrue(compareCanShare([me, ranked]))
        XCTAssertTrue(compareCanShare([me, notYet, ranked]))
        XCTAssertFalse(compareCanShare([me, notYet]), "nothing to compare with friends who haven't ranked")
        XCTAssertFalse(compareCanShare([me]))
        XCTAssertFalse(compareCanShare([ranked]), "no side for you")
    }

    func testPositionLabel() {
        XCTAssertEqual(comparePositionLabel(4), "#4")
        XCTAssertEqual(comparePositionLabel(nil), "Not ranked")
    }

    func testSidesPutMeFirstAndConvertRankIndex() {
        let sides = compareSides(rows: [
            (userId: "OWNER", name: "Mollie", rankIndex: 0, bucket: "loved"),
            (userId: "me", name: "noah", rankIndex: 3, bucket: "fine"),
            (userId: "sam", name: "Sam", rankIndex: nil, bucket: nil),
        ], myId: "ME")
        XCTAssertEqual(sides, [
            CompareSide(name: "noah", position: 4, bucket: .fine, isMe: true),
            CompareSide(name: "Mollie", position: 1, bucket: .loved, isMe: false),
            CompareSide(name: "Sam", position: nil, bucket: nil, isMe: false),
        ])
    }

    func testSidesSkipRepeatsAndBadBuckets() {
        let sides = compareSides(rows: [
            (userId: "a", name: "A", rankIndex: 1, bucket: "great"),
            (userId: "A", name: "A again", rankIndex: 0, bucket: "loved"),
        ], myId: "me")
        XCTAssertEqual(sides, [CompareSide(name: "A", position: 2, bucket: nil, isMe: false)])
    }

    func testCardRowsNeverLeaveAHalfWidthLoneCardOutOfItsOwnRow() {
        XCTAssertEqual(compareRows(3, perRow: 2), [[0, 1], [2]], "a lone last card is its own row, so it can span the width")
        XCTAssertEqual(compareRows(2, perRow: 2), [[0, 1]])
        XCTAssertEqual(compareRows(3, perRow: 1), [[0], [1], [2]], "accessibility sizes: one card per row")
        XCTAssertEqual(compareRows(0, perRow: 2), [])
        XCTAssertEqual(compareRows(2, perRow: 0), [])
    }
}
