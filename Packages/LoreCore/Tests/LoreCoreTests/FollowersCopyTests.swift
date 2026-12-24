import XCTest
import LoreCore

/// Removing a follower says what really happens, and nothing about how many there are.
final class FollowersCopyTests: XCTestCase {
    func testTheQuestionNamesThem() {
        XCTAssertEqual(FollowersCopy.question(name: "Sam"), "Remove Sam?")
        XCTAssertEqual(FollowersCopy.failedTitle(name: "Sam"), "Couldn't remove Sam")
    }

    func testPublicAccount() {
        let text = FollowersCopy.message(isPrivate: false)
        XCTAssertTrue(text.contains("won't be told"))
        XCTAssertTrue(text.contains("unless they're on them"))
        XCTAssertTrue(text.contains("They can follow you again"))
    }

    /// A private account's nights are hidden from anyone who doesn't follow it, tagged or not.
    func testPrivateAccount() {
        let text = FollowersCopy.message(isPrivate: true)
        XCTAssertTrue(text.contains("won't be told"))
        XCTAssertTrue(text.contains("even ones they're on"))
        XCTAssertFalse(text.contains("unless"))
        XCTAssertTrue(text.contains("have to ask"))
    }

    /// The setting couldn't be read: nothing is claimed that is only true of one kind of account.
    func testUnknownAccount() {
        let text = FollowersCopy.message(isPrivate: nil)
        XCTAssertTrue(text.contains("won't be told"))
        XCTAssertTrue(text.contains("if your account is private"))
        XCTAssertFalse(text.contains("they're on"))
    }

    func testNoNumbers() {
        let all = [FollowersCopy.followersTab, FollowersCopy.empty, FollowersCopy.menuItem, FollowersCopy.loadFailed]
            + [true, false, nil].map { FollowersCopy.message(isPrivate: $0) }
        for line in all { XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), line) }
    }
}
