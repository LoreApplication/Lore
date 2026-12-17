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

    func testSavedLineNamesTheRankOnlyWhenItFlatters() {
        XCTAssertEqual(ShareEnding.savedLine(position: 2, total: 12), "Saved · #2 of your nights")
        XCTAssertEqual(ShareEnding.savedLine(position: 1, total: 12), "Saved · #1 of your nights")
        XCTAssertEqual(ShareEnding.savedLine(position: 1, total: 1), "Saved", "a first night")
        XCTAssertEqual(ShareEnding.savedLine(position: 12, total: 12), "Saved", "never \"#12 of your 12\"")
        XCTAssertEqual(ShareEnding.savedLine(position: 0, total: 5), "Saved")
    }

    func testCopy() {
        XCTAssertEqual(ShareEnding.title, "Share the night")
        XCTAssertEqual(ShareEnding.share, "Share")
        XCTAssertEqual(ShareEnding.notNow, "Not now")
        XCTAssertEqual(ShareEnding.footnote, "The night is saved either way. Share it any time from the night.")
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
