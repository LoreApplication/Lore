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

    func testMapCalloutNameWrapsAtAccessibilitySizesAndStaysOneLineAtStandardSizes() {
        for size in standard { XCTAssertEqual(PlaceCallout.lineLimit(at: size), 1) }
        for size in accessibility { XCTAssertNil(PlaceCallout.lineLimit(at: size)) }
    }

    func testFeedRankContextLineHidesWhenThereIsNothingToSay() {
        XCTAssertFalse(feedShowsRankContext(""))
        XCTAssertFalse(feedShowsRankContext("  \n "))
        XCTAssertTrue(feedShowsRankContext("Your #2 this month"))
    }

    func testSuggestedCardNameWrapsToTwoLinesOnlyAtAccessibilitySizes() {
        for size in standard { XCTAssertEqual(SuggestedCard.nameLineLimit(at: size), 1) }
        for size in accessibility { XCTAssertEqual(SuggestedCard.nameLineLimit(at: size), 2) }
    }

    /// Ben's #177 audit: two grown cards side by side ran off the right edge ("Alexar / Montg…",
    /// "Follo"). At accessibility sizes the Suggested cards stack one per line instead.
    func testSuggestedRowStacksCardsOnlyAtAccessibilitySizes() {
        for size in standard { XCTAssertFalse(SuggestedRow.stacksVertically(at: size)) }
        for size in accessibility { XCTAssertTrue(SuggestedRow.stacksVertically(at: size)) }
    }

    func testUnfollowDialogKeepsTheNameInTheTitleAtStandardSizes() {
        let text = unfollowDialogText(username: "alexandra_montgomery", isPrivate: true, accessibility: false)
        XCTAssertEqual(text.title, "Unfollow @alexandra_montgomery?")
        XCTAssertEqual(text.message, unfollowConfirmMessage(isPrivate: true))
    }

    func testUnfollowDialogMovesTheNameIntoTheMessageAtAccessibilitySizes() {
        let text = unfollowDialogText(username: "alexandra_montgomery", isPrivate: true, accessibility: true)
        XCTAssertEqual(text.title, "Unfollow?")
        XCTAssertTrue(text.message.hasPrefix("Unfollow @alexandra_montgomery?"))
        XCTAssertTrue(text.message.hasSuffix(unfollowConfirmMessage(isPrivate: true)))
    }

    func testUnfollowDialogWithNoUsernameIsTheSameAtEverySize() {
        let a = unfollowDialogText(username: "", isPrivate: nil, accessibility: false)
        let b = unfollowDialogText(username: "", isPrivate: nil, accessibility: true)
        XCTAssertEqual(a.title, "Unfollow?")
        XCTAssertEqual(a.title, b.title)
        XCTAssertEqual(a.message, b.message)
    }
}
