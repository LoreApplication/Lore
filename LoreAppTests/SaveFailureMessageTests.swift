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
}
