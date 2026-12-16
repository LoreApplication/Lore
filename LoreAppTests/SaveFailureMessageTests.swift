import XCTest
import LoreCore
@testable import LoreApp

/// A night's friend tags used to fail silently (`try?`). These lock in the lines the app
/// now shows when the night saved but something alongside it didn't. Since the BB-17 follow-up
/// the reason is a plain sentence after a full stop, and raw server text ("HTTP 500") in it
/// shows as "Try again." (PlainErrorFollowupTests).
final class SaveFailureMessageTests: XCTestCase {

    func testTagMessageSingular() {
        XCTAssertEqual(nightTagsFailedMessage(count: 1, reason: "JWT expired"),
                       "Your night saved, but 1 tagged friend didn't. Try again.")
    }

    func testTagMessagePlural() {
        XCTAssertEqual(nightTagsFailedMessage(count: 3, reason: "No connection. Try again."),
                       "Your night saved, but 3 tagged friends didn't. No connection. Try again.")
    }

    func testRankingErrorAloneIsUnchanged() {
        XCTAssertEqual(RankingColumnsMissingError().localizedDescription,
                       "Your night saved, but rankings aren't stored on the server until the ranking migration is applied.")
    }

    func testRankingErrorCarriesTagFailure() {
        let tag = nightTagsFailedMessage(count: 2, reason: "offline")
        let text = RankingColumnsMissingError(alsoFailed: [tag]).localizedDescription
        XCTAssertTrue(text.hasPrefix("Your night saved, but rankings"))
        XCTAssertTrue(text.hasSuffix(tag))
    }

    func testStopsErrorCarriesTagFailure() {
        let tag = nightTagsFailedMessage(count: 1, reason: "offline")
        let text = NightSavedStopsFailedError(reason: "HTTP 500", alsoFailed: [tag]).localizedDescription
        XCTAssertEqual(text, "Your night saved, but its stops didn't. Try again. " + tag)
    }

    func testStopsErrorAloneIsUnchanged() {
        XCTAssertEqual(NightSavedStopsFailedError(reason: "HTTP 500").localizedDescription,
                       "Your night saved, but its stops didn't. Try again.")
    }

    /// Each ranked stop is its own call, so a dropped connection can leave some saved.
    /// The banner then says how many didn't.
    func testStopsErrorSaysHowManyDidNotSave() {
        let offline = "No connection. Try again."
        XCTAssertEqual(NightSavedStopsFailedError(reason: offline, saved: 2, total: 4).localizedDescription,
                       "Your night saved, but 2 of its 4 stops didn't. No connection. Try again.")
        XCTAssertEqual(nightSavedStopsMessage(saved: 4, total: 5, reason: offline),
                       "Your night saved, but 1 of its 5 stops didn't. No connection. Try again.")
    }

    func testStopsErrorWithNoStopSavedSaysItsStops() {
        XCTAssertEqual(nightSavedStopsMessage(saved: 0, total: 3, reason: "HTTP 500"),
                       "Your night saved, but its stops didn't. Try again.")
    }

    func testStopsErrorCountCarriesTagFailure() {
        let tag = nightTagsFailedMessage(count: 1, reason: "offline")
        let text = NightSavedStopsFailedError(reason: "No connection. Try again.", alsoFailed: [tag], saved: 1, total: 3)
            .localizedDescription
        XCTAssertEqual(text, "Your night saved, but 2 of its 3 stops didn't. No connection. Try again. " + tag)
    }
}
