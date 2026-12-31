import XCTest
@testable import LoreCore

final class OwnNightsReadTests: XCTestCase {
    private var ny: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }
    private var noon: Date { ny.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12))! }

    private func read(_ account: String? = "me", writes: Int = 3, after seconds: TimeInterval = 0, from: Date? = nil) -> OwnNightsRead {
        OwnNightsRead(account: account, writes: writes, now: (from ?? noon).addingTimeInterval(seconds), calendar: ny)
    }

    func testComingBackSoonWithNothingChangedKeepsTheAnswer() {
        XCTAssertTrue(read().stillDoes(for: read(after: 0)))
        XCTAssertTrue(read().stillDoes(for: read("ME", after: 599)))
    }

    func testAnythingElseAsksAgain() {
        XCTAssertFalse(read().stillDoes(for: read(after: 600)), "ten minutes old")
        XCTAssertFalse(read().stillDoes(for: read(after: -1)), "the clock moved back")
        XCTAssertFalse(read().stillDoes(for: read(writes: 4, after: 5)), "a night was saved, changed or deleted here")
        XCTAssertFalse(read().stillDoes(for: read("other", after: 5)), "another account")
        XCTAssertFalse(read(nil).stillDoes(for: read(nil, after: 5)), "nobody signed in")
        let beforeFive = ny.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 4, minute: 58))!
        XCTAssertFalse(read(from: beforeFive).stillDoes(for: read(after: 180, from: beforeFive)), "a new day for the feed")
    }

    func testWhatCountsAsAChange() {
        for (method, path) in [("POST", "/rest/v1/nights"), ("PATCH", "/rest/v1/nights"), ("DELETE", "/rest/v1/stops"),
                               ("POST", "/rest/v1/night_photos"), ("POST", "/rest/v1/rpc/delete_night"),
                               ("POST", "/rest/v1/rpc/add_stop_with_rank"), ("POST", "/rest/v1/rpc/save_ranked_copy"),
                               ("POST", "/rest/v1/rpc/one_added_later")] {
            XCTAssertTrue(OwnNightsRead.mayChange(method: method, path: path), path)
        }
        // What every visit asks for: it would never keep an answer.
        for (method, path) in [("GET", "/rest/v1/nights"), ("POST", "/rest/v1/rpc/ranked_feed"),
                               ("POST", "/rest/v1/rpc/night_social_summary"), ("POST", "/rest/v1/rpc/refresh_my_badges"),
                               ("POST", "/storage/v1/object/sign/night-photos"), ("POST", "/auth/v1/token")] {
            XCTAssertFalse(OwnNightsRead.mayChange(method: method, path: path), path)
        }
    }

    /// 1.1's own reads. Not listed, one counted as a change to your nights (so every profile or venue opened
    /// loaded all of them again), and on dead Wi-Fi it waited a minute.
    func testNewReadsAreReads() {
        for name in ["ambassador_status", "city_pulse", "my_username", "plan_invite", "profile_for_old_username", "venue_goes_with"] {
            let path = "/rest/v1/rpc/" + name
            XCTAssertFalse(OwnNightsRead.mayChange(method: "POST", path: path), name)
            XCTAssertEqual(ReadLimits.limit(method: "POST", path: path), ReadLimits.seconds, name)
        }
        for name in ["ambassador_welcomed", "change_username", "join_open_plan"] {
            XCTAssertNil(ReadLimits.limit(method: "POST", path: "/rest/v1/rpc/" + name), name)
        }
    }
}
