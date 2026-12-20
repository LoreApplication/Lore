import XCTest
@testable import LoreCore

/// Guideline 1.2: Report and Block on comments (long press and •••) and on profiles (•••).
final class LongPressModerationTests: XCTestCase {

    func testLongPressMenuIsReportThenBlockOnSomeoneElsesComment() {
        XCTAssertEqual(moderationMenuItems(canModerate: true), [.report, .block])
    }

    func testNoLongPressMenuOnYourOwnOrSampleComments() {
        XCTAssertEqual(moderationMenuItems(canModerate: false), [])
    }

    func testLongPressMenuMatchesTheReportAndBlockInTheEllipsisMenu() {
        // The same two actions, in the same order, as the ••• on a feed card.
        let ellipsis = feedCardMenuItems(canModerate: true).filter { $0 == .report || $0 == .block }
        XCTAssertEqual(moderationMenuItems(canModerate: true), ellipsis)
    }

    /// The block question is short and calm: a couple of plain sentences, no alarm.
    func testBlockQuestionIsShortAndCalm() {
        let message = BlockCopy.questionMessage
        let words = message.split(whereSeparator: { $0 == " " })
        XCTAssertLessThanOrEqual(words.count, 25, message)
        XCTAssertFalse(message.contains("!"))
        let lowered = message.lowercased()
        for alarm in ["permanent", "forever", "warning", "are you sure", "can't be undone"] {
            XCTAssertFalse(lowered.contains(alarm), "\"\(alarm)\" in \(message)")
        }
        XCTAssertEqual(BlockCopy.question(handle: "@dante"), "Block @dante?")
        XCTAssertEqual(BlockCopy.confirmAction, "Block")
    }

    func testFriendsTaggedBadgeName() {
        // Launch 1.1: #358 names this badge "Good company" and #362 "Familiar faces". That's Ben's
        // call (#362 says so); the combined branch keeps #358's name for now.
        XCTAssertEqual(BadgeKind.goodCompany.displayName, "Good company")
        // Not "Regulars", which reads as the Regular badge (nights logged), and no other badge
        // shares the name.
        let others = BadgeKind.allCases.filter { $0 != .goodCompany }.map { $0.displayName.lowercased() }
        XCTAssertFalse(others.contains("good company"))
        XCTAssertFalse(BadgeKind.goodCompany.displayName.lowercased().hasPrefix("regular"))
    }
}
