import XCTest
@testable import LoreCore

/// A1 (the share card ends the log) and E1 (the quiet "Who was there?" row on untagged nights).
final class ShareEndingTests: XCTestCase {

    // MARK: A1: where the add flow goes after "Who was there?"

    func testWhoWasThereSavedOrSkippedGoesToTheShareCard() {
        XCTAssertEqual(ShareEnding.afterWho(hasInvitees: false, hasNight: true), .shareCard)
    }

    func testPeopleNotOnLoreGetTheInviteStepFirstThenTheCard() {
        XCTAssertEqual(ShareEnding.afterWho(hasInvitees: true, hasNight: true), .invite)
        XCTAssertEqual(ShareEnding.afterInvite(hasNight: true), .shareCard)
    }

    func testNoNightMeansNoCardToShow() {
        XCTAssertEqual(ShareEnding.afterWho(hasInvitees: false, hasNight: false), .close)
        XCTAssertEqual(ShareEnding.afterInvite(hasNight: false), .close)
    }

    func testTheShareCardIsTheLastScreen() {
        XCTAssertEqual(ShareEnding.afterShareCard, .close)
    }

    /// The reveal keeps "Share the card" only when it is itself the last screen.
    func testRevealShareLinkOnlyWhenNoCardFollows() {
        XCTAssertFalse(ShareEnding.revealOffersShareLink(asksWhoWasThere: true))
        XCTAssertTrue(ShareEnding.revealOffersShareLink(asksWhoWasThere: false))
    }

    // MARK: What the page leads with

    func testTheRankLeadsAndSaysWhatMoved() {
        let night = ShareEnding.headline(position: 2, total: 12, bucket: .loved, passed: "Dinner at Dante",
                                         moment: "Ava moved closer")
        XCTAssertEqual(night.rank, "#2")
        XCTAssertEqual(night.words, "of your nights")
        XCTAssertEqual(night.lines, ["Just ahead of Dinner at Dante", "Ava moved closer"])
        XCTAssertEqual(night.spoken, "#2 of your nights, Just ahead of Dinner at Dante, Ava moved closer")
        XCTAssertEqual(ShareEnding.headline(position: 1, total: 12, bucket: .loved).words, "your best night yet")
    }

    func testNoRankWhenItWouldReadAsAGrade() {
        XCTAssertNil(ShareEnding.headline(position: 1, total: 1, bucket: .loved).rank, "a first night")
        XCTAssertNil(ShareEnding.headline(position: 12, total: 12, bucket: .fine).rank, "never \"#12 of your 12\"")
        XCTAssertNil(ShareEnding.headline(position: 0, total: 5, bucket: .fine).rank)
        let meh = ShareEnding.headline(position: 11, total: 14, bucket: .meh, passed: "Smalls", moment: "Ava moved closer")
        XCTAssertNil(meh.rank)
        XCTAssertEqual(meh.words, "Still a story")
        XCTAssertEqual(meh.lines, ["It's in your lore now", "Ava moved closer"], "it isn't compared either")
    }

    func testNoEmptyLines() {
        XCTAssertEqual(ShareEnding.headline(position: 3, total: 9, bucket: .fine, passed: "  ").lines, [])
        XCTAssertEqual(ShareEnding.headline(position: 9, total: 9, bucket: .fine).lines, [])
    }

    func testCopy() {
        XCTAssertEqual(ShareEnding.share, "Share")
        XCTAssertEqual(ShareEnding.anyoneElse, "Anyone else?")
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
        XCTAssertTrue(UntaggedNight.showsAddPeopleRow(isOwnNight: true, isFriendsNightCopy: false, tagsKnown: true,
                                                      taggedCount: 0, person: ""))
    }

    func testOnlyTheOwnerSeesIt() {
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(isOwnNight: false, isFriendsNightCopy: false, tagsKnown: true,
                                                       taggedCount: 0, person: ""))
    }

    func testNotOnYourCopyOfAFriendsNight() {
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(isOwnNight: true, isFriendsNightCopy: true, tagsKnown: true,
                                                       taggedCount: 0, person: ""))
    }

    /// While the server's tags are loading the row waits, so a tagged night never flashes it.
    func testWaitsForTheNightsTags() {
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(isOwnNight: true, isFriendsNightCopy: false, tagsKnown: false,
                                                       taggedCount: 0, person: ""))
    }

    /// It goes as soon as anyone is added: a tag or a name.
    func testGoesOnceAnyoneIsAdded() {
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(isOwnNight: true, isFriendsNightCopy: false, tagsKnown: true,
                                                       taggedCount: 1, person: ""))
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(isOwnNight: true, isFriendsNightCopy: false, tagsKnown: true,
                                                       taggedCount: 0, person: "Maya"))
    }

    func testRowCopy() {
        XCTAssertEqual(UntaggedNight.title, "Who was there?")
        XCTAssertEqual(UntaggedNight.action, "Add people")
    }
}
