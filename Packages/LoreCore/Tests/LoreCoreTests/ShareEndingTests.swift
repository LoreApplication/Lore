import XCTest
@testable import LoreCore

/// The words of the page after ranking, and E1 (the quiet "Who was there?" row on untagged nights).
final class ShareEndingTests: XCTestCase {

    // MARK: What the page leads with

    func testTheRankLeadsAndSaysWhatMoved() {
        let night = ShareEnding.headline(position: 2, total: 12, bucket: .loved, passed: "Dinner at Dante")
        XCTAssertEqual(night.rank, "#2")
        XCTAssertEqual(night.words, "of all your nights")
        XCTAssertEqual(night.lines, ["Just ahead of Dinner at Dante"])
        XCTAssertEqual(night.spoken, "#2 of all your nights, Just ahead of Dinner at Dante")
        XCTAssertEqual(ShareEnding.headline(position: 1, total: 12, bucket: .loved).words, "your best night yet")
    }

    /// A past night gets a few questions, so its place can be a guess: never "your best night yet".
    func testAnEstimatedNightSaysSo() {
        let night = ShareEnding.headline(position: 12, total: 40, bucket: .loved, passed: "Smalls", estimated: true)
        XCTAssertEqual(night.spoken, "~#12 of all your nights")
        XCTAssertEqual(ShareEnding.headline(position: 1, total: 40, bucket: .loved, estimated: true).words, "of all your nights")
    }

    func testNoRankWhenItWouldReadAsAGrade() {
        XCTAssertNil(ShareEnding.headline(position: 1, total: 1, bucket: .loved).rank, "a first night")
        XCTAssertEqual(ShareEnding.headline(position: 1, total: 1, bucket: .meh).words, "Your first night")
        XCTAssertNil(ShareEnding.headline(position: 12, total: 12, bucket: .fine).rank, "never \"#12 of your 12\"")
        XCTAssertNil(ShareEnding.headline(position: 0, total: 5, bucket: .fine).rank)
        let meh = ShareEnding.headline(position: 11, total: 14, bucket: .meh, passed: "Smalls")
        XCTAssertNil(meh.rank)
        XCTAssertEqual(meh.words, "Still a story")
        XCTAssertEqual(meh.lines, ["It's in your lore now"], "it isn't compared either")
    }

    func testNoEmptyLines() {
        XCTAssertEqual(ShareEnding.headline(position: 3, total: 9, bucket: .fine, passed: "  ").lines, [])
        XCTAssertEqual(ShareEnding.headline(position: 9, total: 9, bucket: .fine).lines, [])
    }

    /// Noah, Dec 29 2026: tagging friends is how Lore spreads, so Done asks once when nobody is on the night.
    func testDoneAsksWhoWasThereAtMostOnce() {
        func asks(offered: Bool = true, opened: Bool = false, onNight: Int = 0, waiting: Bool = false) -> Bool {
            ShareEnding.doneAsksWho(offered: offered, opened: opened, onNight: onNight, joinersWaiting: waiting)
        }
        XCTAssertTrue(asks())
        XCTAssertTrue(asks(onNight: 2, waiting: true), "who joined the plan is never lost silently")
        XCTAssertFalse(asks(onNight: 2), "friends are on it already")
        for onNight in [0, 2] {
            for waiting in [true, false] {
                XCTAssertFalse(asks(opened: true, onNight: onNight, waiting: waiting), "never twice")
                XCTAssertFalse(asks(offered: false, onNight: onNight, waiting: waiting), "Only me, or a friend's night")
            }
        }
    }

    func testCopy() {
        XCTAssertEqual(ShareEnding.share, "Share this night")
        XCTAssertEqual(ShareEnding.sendSub(["Theo"]), "Isn\u{2019}t on Lore yet")
        XCTAssertEqual(ShareEnding.sendSub(["Theo", "Nia"]), "Aren\u{2019}t on Lore yet")
        XCTAssertEqual(ShareEnding.whoSub(joinedPlan: []), "Add people")
        XCTAssertEqual(ShareEnding.whoSub(joinedPlan: ["Ava"]), "Ava joined your plan")
        XCTAssertEqual(ShareEnding.whoSub(joinedPlan: ["Ava", "Leo", "Mia"]), "Ava, Leo and Mia joined your plan")
        XCTAssertEqual(ShareEnding.whoSub(joinedPlan: ["Ava", "Leo", "Mia", "Sam"]), "Ava, Leo and 2 more joined your plan")
        XCTAssertEqual(ShareEnding.who(person: "Sam and Maya"), "Anyone else?")
        XCTAssertEqual(ShareEnding.who(person: " "), "Who was there?", "nobody yet: there is no one for it to be else than")
        XCTAssertEqual(ShareEnding.earned("Night owl · silver"), "Earned tonight: Night owl · silver")
    }

    // MARK: E1: the untagged rule

    func testUntaggedMeansNoTagsAndNoWithText() {
        XCTAssertTrue(UntaggedNight.isUntagged(taggedCount: 0, person: ""))
        XCTAssertTrue(UntaggedNight.isUntagged(taggedCount: 0, person: "  \n "), "blank text is nobody")
        XCTAssertFalse(UntaggedNight.isUntagged(taggedCount: 1, person: ""), "a tagged account")
        XCTAssertFalse(UntaggedNight.isUntagged(taggedCount: 0, person: "Ben"), "a typed name")
        XCTAssertFalse(UntaggedNight.isUntagged(taggedCount: 2, person: "Ben, Jake & Sam"))
    }

    func testRowShowsOnYourOwnUntaggedNight() {
        XCTAssertTrue(UntaggedNight.showsAddPeopleRow(isOwnNight: true, isFriendsNightCopy: false, tagsKnown: true))
    }

    func testOnlyTheOwnerSeesIt() {
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(isOwnNight: false, isFriendsNightCopy: false, tagsKnown: true))
    }

    func testNotOnYourCopyOfAFriendsNight() {
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(isOwnNight: true, isFriendsNightCopy: true, tagsKnown: true))
    }

    /// While the server's tags are loading the row waits, so a tagged night never flashes it.
    func testWaitsForTheNightsTags() {
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(isOwnNight: true, isFriendsNightCopy: false, tagsKnown: false))
    }

    /// It stays once anyone is added (Dec 23; it went before), and asks for anyone else.
    func testAsksForAnyoneElseOnceSomeoneIsOnIt() {
        XCTAssertEqual(UntaggedNight.title(hasPeople: false), "Who was there?")
        XCTAssertEqual(UntaggedNight.title(hasPeople: true), "Anyone else?")
    }

    func testRowCopy() {
        XCTAssertEqual(UntaggedNight.title, "Who was there?")
        XCTAssertEqual(UntaggedNight.action, "Add people")
    }
}
