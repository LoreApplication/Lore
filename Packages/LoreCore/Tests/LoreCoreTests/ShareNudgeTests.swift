import XCTest
@testable import LoreCore

/// "Everyone else shared this night. Make yours public?" on your own private copy.
final class ShareNudgeTests: XCTestCase {

    func testShownWhenMyCopyIsPrivateAndEveryoneElseShared() {
        XCTAssertEqual(shareNudgeMessage(myCopyIsPrivate: true, dismissed: false, othersShared: 2, othersPrivate: 0),
                       "Everyone else shared this night. Make yours public?")
    }

    func testNeedsAtLeastOneOtherTaggedFriendWhoShared() {
        XCTAssertNil(shareNudgeMessage(myCopyIsPrivate: true, dismissed: false, othersShared: 0, othersPrivate: 0))
        XCTAssertNil(shareNudgeMessage(myCopyIsPrivate: true, dismissed: false, othersShared: 0, othersPrivate: 2),
                     "everyone else kept theirs private too")
    }

    /// Someone else also kept theirs private: still a nudge, but it doesn't say "everyone".
    func testDoesntSayEveryoneWhenAnotherCopyIsPrivate() {
        XCTAssertEqual(shareNudgeMessage(myCopyIsPrivate: true, dismissed: false, othersShared: 1, othersPrivate: 1),
                       "Others who were there shared this night. Make yours public?")
    }

    func testNotShownForAPublicCopyOrOnceDismissed() {
        XCTAssertNil(shareNudgeMessage(myCopyIsPrivate: false, dismissed: false, othersShared: 3, othersPrivate: 0))
        XCTAssertNil(shareNudgeMessage(myCopyIsPrivate: true, dismissed: true, othersShared: 3, othersPrivate: 0))
    }

    func testCopyIsShort() {
        for line in [shareNudgeMessage(myCopyIsPrivate: true, dismissed: false, othersShared: 1, othersPrivate: 0),
                     shareNudgeMessage(myCopyIsPrivate: true, dismissed: false, othersShared: 1, othersPrivate: 1)] {
            XCTAssertLessThanOrEqual(line?.count ?? 0, 60)
        }
        XCTAssertEqual(shareNudgeAction, "Make it public")
        XCTAssertEqual(shareNudgeDismiss, "Not now")
    }

    /// "Not now" is remembered per night and per user, ignoring case.
    func testDismissalsArePerNightAndPerUser() {
        var d = ShareNudgeDismissals()
        d.dismiss(userId: "USER-A", nightId: "NIGHT-1")
        XCTAssertTrue(d.isDismissed(userId: "user-a", nightId: "night-1"))
        XCTAssertFalse(d.isDismissed(userId: "user-a", nightId: "night-2"), "another night still shows it")
        XCTAssertFalse(d.isDismissed(userId: "user-b", nightId: "night-1"), "another account still sees it")
        let reloaded = ShareNudgeDismissals(keys: d.keys)
        XCTAssertTrue(reloaded.isDismissed(userId: "user-a", nightId: "night-1"), "survives a save and reload")
    }
}
