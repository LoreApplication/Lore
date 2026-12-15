import XCTest
import LoreCore
@testable import LoreApp

/// #247: the onboarding example night is a holiday bar crawl, so it must be dated in December and
/// every stop must be a West Village bar. A May date and a taco stop in Chelsea were the bug.
final class OnboardingExampleNightTests: XCTestCase {
    func testExampleNightIsDatedInDecember() {
        XCTAssertTrue(OnboardingView.exampleNight.date.hasPrefix("Dec "), OnboardingView.exampleNight.date)
        XCTAssertEqual(OnboardingView.exampleNight.title, "WV Holiday Bar Crawl")
    }

    func testExampleStopsAreWestVillageBars() {
        let db = OnboardingView.exampleDB
        XCTAssertEqual(OnboardingView.exampleNight.stopIds.count, 2)
        for id in OnboardingView.exampleNight.stopIds {
            let v = db.items[id]
            XCTAssertEqual(v?.category, .drinks, v?.name ?? id)
            XCTAssertEqual(v?.area, "West Village", v?.name ?? id)
        }
        XCTAssertEqual(db.highlights.count, 1)
    }
}
