import XCTest
import SwiftUI
@testable import LoreApp

/// #169 XL build-out and the XL truncation follow-up: the rules that decide when a screen changes
/// its layout. Standard text sizes must stay as they were; accessibility sizes get the new layout.
final class XLTruncationFollowupTests: XCTestCase {
    private let standard: [DynamicTypeSize] = [.small, .large, .xxxLarge]
    private let accessibility: [DynamicTypeSize] = [.accessibility1, .accessibility3, .accessibility5]

    func testMapCalloutStacksItsTextOnlyAtAccessibilitySizes() {
        for size in standard { XCTAssertFalse(PlaceCallout.stacksText(at: size)) }
        for size in accessibility { XCTAssertTrue(PlaceCallout.stacksText(at: size)) }
    }

    /// Two lines at standard sizes: on one, "WV Holiday Bar Crawl" was cut (PR 335 audit, 86).
    func testMapCalloutNameWrapsAtAccessibilitySizesAndTakesTwoLinesAtStandardSizes() {
        for size in standard { XCTAssertEqual(PlaceCallout.lineLimit(at: size), 2) }
        for size in accessibility { XCTAssertNil(PlaceCallout.lineLimit(at: size)) }
    }

    func testFeedRankContextLineHidesWhenThereIsNothingToSay() {
        XCTAssertFalse(feedShowsRankContext(""))
        XCTAssertFalse(feedShowsRankContext("  \n "))
        XCTAssertTrue(feedShowsRankContext("Your #2 this month"))
    }

    /// Standard sizes too: one line there cut "Maya Fields" to "Maya Fiel…" (Dec 19 audit of #335,
    /// issue 85).
    func testSuggestedCardNameWrapsAtEverySize() {
        XCTAssertEqual(SuggestedCard.nameLineLimit, 3)
    }

    /// Ben's #177 audit: two grown cards side by side ran off the right edge ("Alexar / Montg…",
    /// "Follo"). At accessibility sizes the Suggested cards stack one per line instead.
    func testSuggestedRowStacksCardsOnlyAtAccessibilitySizes() {
        for size in standard { XCTAssertFalse(SuggestedRow.stacksVertically(at: size)) }
        for size in accessibility { XCTAssertTrue(SuggestedRow.stacksVertically(at: size)) }
    }

    /// At every size: the question is a sheet whose title wraps, so the name no longer moves into
    /// the message at accessibility sizes, where the title and the message both said "Unfollow"
    /// (Dec 19 audit of #335, issue 129).
    func testUnfollowQuestionKeepsTheNameInTheTitle() {
        let text = unfollowDialogText(username: "alexandra_montgomery", isPrivate: true)
        XCTAssertEqual(text.title, "Unfollow @alexandra_montgomery?")
        XCTAssertEqual(text.message, unfollowConfirmMessage(isPrivate: true))
    }

    func testUnfollowQuestionSaysUnfollowOnce() {
        for isPrivate: Bool? in [true, nil] {
            let text = unfollowDialogText(username: "alexandra_montgomery", isPrivate: isPrivate)
            XCTAssertFalse(text.message.contains("Unfollow"))
            XCTAssertFalse(text.message.contains("alexandra"))
        }
    }

    func testUnfollowQuestionWithNoUsername() {
        let text = unfollowDialogText(username: "", isPrivate: nil)
        XCTAssertEqual(text.title, "Unfollow?")
        XCTAssertEqual(text.message, unfollowConfirmMessage(isPrivate: nil))
    }
}
