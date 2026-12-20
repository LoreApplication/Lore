import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The #335 screenshot audit's fixes on the profile: initials that read on every face, one colour
/// per person, and sample nights that back up the streaks written above them. Offline, made-up
/// people only.
@MainActor
final class Audit335ProfileTests: XCTestCase {

    private func hex(_ ui: UIColor, _ style: UIUserInterfaceStyle) -> UInt32 {
        let resolved = ui.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(resolved.getRed(&r, green: &g, blue: &b, alpha: &a))
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    /// 80: in dark mode the initials were near-black on mid-tone circles.
    func testInitialsReadOnEveryFaceInBothModes() {
        let people = ["0de00000-0000-4000-8000-0000000000b1", "0de00000-0000-4000-8000-0000000000b3",
                      "0de00000-0000-4000-8000-0000000000b4", "0de00000-0000-4000-8000-0000000000d3",
                      "0de00000-0000-4000-8000-0000000000d5"]
        for style in [UIUserInterfaceStyle.light, .dark] {
            for id in people {
                let ground = personFaceColor(id)
                let ink = hex(UIColor(AvatarView.ink(on: ground)), style)
                let ratio = ColorMath.contrastRatio(ink, hex(UIColor(ground), style))
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(id), \(style == .dark ? "dark" : "light")")
            }
        }
    }

    /// 199: the map drew people in its own colours, so one person had two.
    func testThePersonsColourIsTheSameOnTheMap() {
        let id = "0DE00000-0000-4000-8000-0000000000B1"
        let profile = hex(personFaceUIColor("u:" + id.lowercased()), .light)
        XCTAssertEqual(hex(ExploreInk.face(for: id), .light), profile)
        XCTAssertEqual(hex(personFaceUIColor(id), .light), profile)
    }

    #if DEBUG
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    private func day(_ text: String) throws -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        XCTAssertEqual(parts.count, 3, text)
        let components = DateComponents(year: parts.first, month: parts.dropFirst().first, day: parts.last, hour: 12)
        return try XCTUnwrap(utc.date(from: components), text)
    }

    /// 65: the sample profile said a 5-week streak over nights that didn't add up to one.
    func testRileysSampleNightsMakeTheStreakShown() throws {
        let days = try ProfileShots.rileyDatabase.evenings.values.map { try day($0.date) }
        let sunday = try day("2026-12-13")
        let streaks = NightStats.weekStreaks(days: days, now: sunday, calendar: utc)
        XCTAssertEqual(streaks?.current, ProfileShots.rileyFixture.currentStreak)
    }

    /// 65 and 198: "You and Sam · 3 weekends in a row" is three nights, and both profiles have them
    /// on the same dates.
    func testTheNightsWithSamAreOnBothProfiles() throws {
        let together = ProfileV2Shots.friendFixture.togetherNightIds
        let shared = ProfileShots.samFixture.nights.filter { together.contains($0.id) }
        XCTAssertEqual(shared.count, together.count)
        let mine = ProfileShots.rileyDatabase.evenings.values
        for night in shared {
            XCTAssertTrue(mine.contains { $0.title == night.title && $0.date == night.date }, night.title)
        }
        let days = try shared.map { try day($0.date) }
        let tuesday = try day("2026-12-15")
        XCTAssertEqual(WeekendStreak.count(nightDates: days, now: tuesday, calendar: utc), 3)
    }
    #endif
}
