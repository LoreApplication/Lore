import XCTest
@testable import LoreCore

final class BellCheckTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_798_800_000)

    private func stillDoes(_ account: String? = "me", after seconds: TimeInterval) -> Bool {
        BellCheck(account: "me", at: noon).stillDoes(account: account, now: noon.addingTimeInterval(seconds))
    }

    func testTheWindowIsBetweenHalfAMinuteAndAMinute() {
        XCTAssertTrue((30...60).contains(BellCheck.window))
    }

    func testComingBackSoonKeepsTheAnswer() {
        XCTAssertTrue(stillDoes(after: 0))
        XCTAssertTrue(stillDoes("ME", after: BellCheck.window - 1))
    }

    func testAnythingElseAsksAgain() {
        XCTAssertFalse(stillDoes(after: BellCheck.window))
        XCTAssertFalse(stillDoes(after: -1), "the clock moved back")
        XCTAssertFalse(stillDoes("other", after: 1), "another account")
        XCTAssertFalse(stillDoes(nil, after: 1), "signed out")
        XCTAssertFalse(BellCheck(account: nil, at: noon).stillDoes(account: nil, now: noon), "nobody signed in")
    }

    func testAPushIsCoveredOnlyByALaterCheck() {
        let check = BellCheck(account: "me", at: noon)
        XCTAssertTrue(check.covers(pushAt: noon.addingTimeInterval(-1)))
        XCTAssertFalse(check.covers(pushAt: noon))
        XCTAssertFalse(check.covers(pushAt: noon.addingTimeInterval(1)))
    }
}

final class BadgeRecountTests: XCTestCase {
    func testOnceUntilSomethingMayHaveEarnedOne() {
        let recount = BadgeRecount(account: "me", activity: 2)
        XCTAssertTrue(recount.stillDoes(for: BadgeRecount(account: "ME", activity: 2)))
        XCTAssertFalse(recount.stillDoes(for: BadgeRecount(account: "me", activity: 3)), "a night was saved")
        XCTAssertFalse(recount.stillDoes(for: BadgeRecount(account: "other", activity: 2)), "another account")
        let nobody = BadgeRecount(account: nil, activity: 0)
        XCTAssertFalse(nobody.stillDoes(for: nobody), "nobody signed in")
    }

    func testWhatMayEarnABadge() {
        for (method, path) in [("POST", "nights"), ("PATCH", "nights"), ("POST", "rpc/delete_night"),
                               ("POST", "stops"), ("PATCH", "stops"), ("DELETE", "stops"),
                               ("POST", "follows"), ("DELETE", "follows"), ("POST", "rpc/request_follow"),
                               ("POST", "night_tags"), ("DELETE", "night_tags"), ("POST", "night_photos"),
                               ("POST", "rpc/save_ranked_copy"), ("POST", "rpc/one_added_later")] {
            XCTAssertTrue(BadgeRecount.mayEarn(method: method, path: "/rest/v1/" + path), "\(method) \(path)")
        }
        // Reads, and writes no badge counts.
        for (method, path) in [("GET", "nights"), ("POST", "rpc/refresh_my_badges"), ("POST", "rpc/my_badge_progress"),
                               ("POST", "rpc/my_activity"), ("POST", "rpc/deepvision_signals"),
                               ("POST", "rpc/my_private_night_card_files"), ("POST", "night_likes"),
                               ("POST", "night_comments"), ("PATCH", "users"), ("POST", "want_to_do")] {
            XCTAssertFalse(BadgeRecount.mayEarn(method: method, path: "/rest/v1/" + path), "\(method) \(path)")
        }
    }
}
