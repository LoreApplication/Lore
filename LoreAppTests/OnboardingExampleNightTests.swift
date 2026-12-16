import XCTest
import LoreCore
@testable import LoreApp

/// #247: the onboarding example night is a holiday bar crawl, so it must be dated in December and
/// every stop must be a West Village bar. A May date and a taco stop in Chelsea were the bug.
final class OnboardingExampleNightTests: XCTestCase {
    func testExampleNightIsDatedInDecember() {
        XCTAssertEqual(OnboardingView.exampleNight.title, "WV Holiday Bar Crawl")
        // A stored date with its year (Saturday, Dec 12, 2026), not a bare "Dec 12" label, so the
        // card reads "Dec 12" this year, "Dec 12, 2026" after, and in the phone's language.
        XCTAssertEqual(OnboardingView.exampleNight.date, "2026-12-12")
        let en = Locale(identifier: "en_US")
        let dec14 = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 14, hour: 12).date!
        let jan2027 = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2027, month: 1, day: 10, hour: 12).date!
        XCTAssertEqual(formatNightDate(OnboardingView.exampleNight.date, now: dec14, locale: en), "Dec 12")
        XCTAssertEqual(formatNightDate(OnboardingView.exampleNight.date, now: jan2027, locale: en), "Dec 12, 2026")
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
