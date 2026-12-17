import XCTest
@testable import LoreCore

/// Noah (Dec 16): skipping "Log last night" in onboarding skipped the rest of onboarding; it must
/// always go on to connect calendar and photos.
final class OnboardingPathTests: XCTestCase {
    func testOnboardingsLastNightAlwaysGoesOnToPastNights() {
        XCTAssertEqual(OnboardingPath.next(pastNightsPending: true), .pastNights)
    }

    func testWhileTheDraftOpensTheAddFlowItWaitsForThatToClose() {
        XCTAssertEqual(OnboardingPath.next(pastNightsPending: true, addFlowOpening: true), .wait)
    }

    func testOutsideOnboardingNothingChanges() {
        XCTAssertEqual(OnboardingPath.next(pastNightsPending: false), .alwaysAsk)
        XCTAssertEqual(OnboardingPath.next(pastNightsPending: false, addFlowOpening: true), .alwaysAsk)
    }
}
