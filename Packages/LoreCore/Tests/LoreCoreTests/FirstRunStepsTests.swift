import XCTest
@testable import LoreCore

/// First run's steps 1 to 3: the username that fills itself in, the header colors, and the nights
/// found in your photos.
final class FirstRunStepsTests: XCTestCase {
    func testAUsernameComesFromAName() {
        XCTAssertEqual(FirstRunHandle.slug("Maya Chen"), "mayachen")
        XCTAssertEqual(FirstRunHandle.slug("Zoë O'Neil"), "zoeoneil")
        XCTAssertEqual(FirstRunHandle.slug("李"), "")
        XCTAssertEqual(FirstRunHandle.slug(String(repeating: "a", count: 40)).count, FirstRunHandle.maxLength)
    }

    func testEveryCandidateIsAUsernameThatFits() {
        for name in ["maya", "Al", "x", String(repeating: "b", count: 30)] {
            let all = FirstRunHandle.candidates(for: name)
            XCTAssertFalse(all.isEmpty, name)
            XCTAssertEqual(Set(all).count, all.count, name)
            for c in all {
                XCTAssertTrue((FirstRunHandle.minLength...FirstRunHandle.maxLength).contains(c.count), c)
                XCTAssertEqual(FirstRunHandle.slug(c), c)
            }
        }
        XCTAssertEqual(Array(FirstRunHandle.candidates(for: "maya").prefix(3)), ["maya", "maya.nyc", "maya_out"])
        XCTAssertEqual(FirstRunHandle.candidates(for: "!!"), [])
    }

    func testOnlyATakenOrMissingUsernameStopsYou() {
        XCTAssertTrue(FirstRunHandle.State.free(insteadOf: nil).canContinue)
        XCTAssertTrue(FirstRunHandle.State.unknown.canContinue, "sign-up asks the server again")
        for s in [FirstRunHandle.State.empty, .short, .checking, .taken] { XCTAssertFalse(s.canContinue) }
        XCTAssertTrue(FirstRunHandle.note(.free(insteadOf: "maya"), handle: "maya.nyc").contains("@maya's taken"))
    }

    /// "李" or an emoji fills in no username, and Continue stayed grey with no word on why.
    func testANameWithNoLettersForAUsernameSaysWhatToDo() {
        XCTAssertEqual(FirstRunHandle.note(.empty, handle: ""), "It's how friends find you.")
        XCTAssertTrue(FirstRunHandle.note(.empty, handle: "", named: true).contains("English letters"))
    }

    func testAccents() {
        XCTAssertEqual(ProfileAccent.decode(nil), .dusk)
        XCTAssertEqual(ProfileAccent.decode("gone"), .dusk)
        XCTAssertEqual(ProfileAccent.decode("lagoon"), .lagoon)
        XCTAssertTrue(ProfileAccent.allCases.allSatisfy { $0.colors.count == 4 })
        XCTAssertNil(ProfileAccent.key(userId: " "))
        XCTAssertEqual(ProfileAccent.key(userId: "ABC"), ProfileAccent.key(userId: "abc"))
    }

    func testFoundNightsLeaveAsTheyAreRankedOrPutAway() {
        let found = FoundNights(dates: ["2026-12-05", "2026-12-12", "2026-12-05", "2026-11-21"])
        XCTAssertEqual(found.dates, ["2026-12-12", "2026-12-05", "2026-11-21"])
        XCTAssertEqual(found.waiting(logged: ["2026-12-12"], skipped: ["2026-11-21"]).dates, ["2026-12-05"])
        XCTAssertEqual(FirstRunCopy.foundTitle(1), "We found 1 night")
        XCTAssertEqual(FirstRunCopy.addAll(14), "Add all 14")
    }
}
