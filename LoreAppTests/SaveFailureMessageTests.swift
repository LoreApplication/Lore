import XCTest
import LoreCore
@testable import LoreApp

/// A night's friend tags used to fail silently (`try?`). These lock in the lines the app
/// now shows when the night saved but something alongside it didn't.
final class SaveFailureMessageTests: XCTestCase {

    func testTagMessageSingular() {
        XCTAssertEqual(nightTagsFailedMessage(count: 1, reason: "JWT expired"),
                       "Your night saved, but 1 tagged friend didn't: JWT expired")
    }

    func testTagMessagePlural() {
        XCTAssertEqual(nightTagsFailedMessage(count: 3, reason: "offline"),
                       "Your night saved, but 3 tagged friends didn't: offline")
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
        XCTAssertEqual(text, "Your night saved, but its stops didn't: HTTP 500 " + tag)
    }

    func testStopsErrorAloneIsUnchanged() {
        XCTAssertEqual(NightSavedStopsFailedError(reason: "HTTP 500").localizedDescription,
                       "Your night saved, but its stops didn't: HTTP 500")
    }

    /// Each ranked stop is its own call, so a dropped connection can leave some saved.
    /// The banner then says how many didn't.
    func testStopsErrorSaysHowManyDidNotSave() {
        XCTAssertEqual(NightSavedStopsFailedError(reason: "offline", saved: 2, total: 4).localizedDescription,
                       "Your night saved, but 2 of its 4 stops didn't: offline")
        XCTAssertEqual(nightSavedStopsMessage(saved: 4, total: 5, reason: "offline"),
                       "Your night saved, but 1 of its 5 stops didn't: offline")
    }

    func testStopsErrorWithNoStopSavedSaysItsStops() {
        XCTAssertEqual(nightSavedStopsMessage(saved: 0, total: 3, reason: "HTTP 500"),
                       "Your night saved, but its stops didn't: HTTP 500")
    }

    func testStopsErrorCountCarriesTagFailure() {
        let tag = nightTagsFailedMessage(count: 1, reason: "offline")
        let text = NightSavedStopsFailedError(reason: "offline", alsoFailed: [tag], saved: 1, total: 3)
            .localizedDescription
        XCTAssertEqual(text, "Your night saved, but 2 of its 3 stops didn't: offline " + tag)
    }
}
