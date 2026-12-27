import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// First run's photos step around New Year's (`NewYearsEveOnboarding.photosStep`): the same step and
/// buttons, with a few words about the night.
@MainActor
final class NewYearsEveOnboardingLayoutTests: XCTestCase {
    private struct Photos: ImportPhotoReading {
        var access: ImportAccess { .notAsked }
        func requestAccess() async -> ImportAccess { .notAsked }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] { [] }
    }

    private func step(_ time: String) throws -> FirstRunNightsView {
        let now = try XCTUnwrap(NewYearsClock.parse(time))
        return FirstRunNightsView(model: FirstRunNightsModel(photos: Photos()), now: now, onBack: {}, onDone: {})
    }

    private func labels(_ time: String) throws -> [String] {
        var found: [String] = []
        try ScreenElements.read(try step(time)) { found = ScreenElements.labels($0) }
        return found
    }

    func testTheNightHasAFewWordsOnTheUsualStep() throws {
        let after = try labels("2027-01-02T11:00:00")
        XCTAssertTrue(after.contains(NewYearsEveOnboarding.headline), "\(after)")
        let eve = try labels("2026-12-31T20:00:00")
        XCTAssertTrue(eve.contains(NewYearsEveOnboarding.eveLine), "\(eve)")
        let usual = try labels("2026-12-20T20:00:00")
        XCTAssertTrue(usual.contains(FirstRunCopy.nightsTitle), "\(usual)")
        XCTAssertFalse(usual.contains(NewYearsEveOnboarding.overline), "\(usual)")
        for all in [after, eve, usual] {
            for point in FirstRunCopy.nightsPoints {
                XCTAssertTrue(all.contains(point), "what happens to photos is always said: \(all)")
            }
            XCTAssertTrue(all.contains(FirstRunCopy.startFresh), "\(all)")
            XCTAssertTrue(all.contains(FirstRunCopy.nightsAction), "\(all)")
        }
    }
}
