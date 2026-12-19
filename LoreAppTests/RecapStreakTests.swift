import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Streaks are back on the weekly recap (Ben, Dec 17 2026): the card on Nights, the recap sheet
/// and its share image show "N-week streak" from 2 weeks on. The streak counts the recap's own
/// Monday-to-Sunday weeks (BB-37), and a week kept by a Stayed in night keeps it going without
/// adding to it, as on the reveal (#198). Each view test renders the real view and reads its labels.
@MainActor
final class RecapStreakTests: XCTestCase {

    private func model(_ dates: [String]) -> AppModel {
        let m = AppModel()
        var db = AppDatabase()
        for (i, date) in dates.enumerated() {
            db.evenings["n\(i)"] = Evening(id: "n\(i)", title: "Night \(i)", person: "", date: date, stopIds: [])
        }
        m.db = db
        return m
    }

    // MARK: AppModel.recapStreak(for:)

    /// The repro: nights on Mon Nov 30 and Sun Dec 6, recap for Nov 30 to Dec 6, read on
    /// Wed Dec 9 with a night on Tue Dec 8 too. A US phone showed "2-week streak"; it's one week.
    func testRecapOfOneWeekShowsAOneWeekStreak() throws {
        let m = model(["2026-11-30", "2026-12-06", "2026-12-08"])
        let recap = try XCTUnwrap(m.lastWeekRecap(today: "2026-12-09"))
        XCTAssertEqual(recap.weekStart, "2026-11-30")
        XCTAssertEqual(recap.weekEnd, "2026-12-06")
        XCTAssertEqual(m.recapStreak(for: recap, nightsInDates: []), 1)
    }

    func testStreakCountsTheRecapsWeeksBack() throws {
        let m = model(["2026-11-16", "2026-11-29", "2026-12-01"])
        let recap = try XCTUnwrap(m.lastWeekRecap(today: "2026-12-09"))
        XCTAssertEqual(m.recapStreak(for: recap, nightsInDates: []), 3)
    }

    /// A Stayed in night in the week of Nov 23 bridges the gap: the streak runs back to Nov 16
    /// (2 weeks out), and the stayed-in week doesn't add one.
    func testStayedInWeekKeepsTheStreakGoingWithoutAddingToIt() throws {
        let m = model(["2026-11-16", "2026-12-01"])
        let recap = try XCTUnwrap(m.lastWeekRecap(today: "2026-12-09"))
        XCTAssertEqual(m.recapStreak(for: recap, nightsInDates: []), 1)
        XCTAssertEqual(m.recapStreak(for: recap, nightsInDates: ["2026-11-25"]), 2)
        XCTAssertEqual(m.recapStreak(for: recap, nightsInDates: ["2026-11-25"]),
                       recapWeekStreak(nightDates: ["2026-11-16", "2026-12-01"], nightsInDates: ["2026-11-25"],
                                       weekEnd: recap.weekEnd),
                       "the recap must count Stayed in nights the way the reveal does")
    }

    /// Signed out there are no Stayed in nights on the phone, so the default counts nights out only.
    func testDefaultStayedInNightsAreEmptyWhenSignedOut() throws {
        let m = model(["2026-11-16", "2026-11-23", "2026-12-01"])
        let recap = try XCTUnwrap(m.lastWeekRecap(today: "2026-12-09"))
        XCTAssertEqual(NightsInStore.dates(userId: nil), [])
        XCTAssertEqual(m.recapStreak(for: recap, nightsInDates: NightsInStore.dates(userId: nil)), 3)
    }

    /// The profile's "Weeks in a row" is unchanged: the phone's weeks, counted up to now.
    func testProfileStreakStillUsesThePhonesWeeks() {
        var us = Calendar(identifier: .gregorian)
        us.timeZone = TimeZone(identifier: "UTC")!
        us.firstWeekday = 1
        let day = { (m: Int, d: Int) in us.date(from: DateComponents(year: 2026, month: m, day: d))! }
        let r = NightStats.weekStreaks(days: [day(11, 30), day(12, 6)], now: day(12, 9), calendar: us)
        XCTAssertEqual(r?.current, 2)
    }

    // MARK: The streak line

    func testStreakLineFromTwoWeeksOn() {
        XCTAssertNil(WeeklyRecapCard.streakLine(nil))
        XCTAssertNil(WeeklyRecapCard.streakLine(0))
        XCTAssertNil(WeeklyRecapCard.streakLine(1))
        XCTAssertEqual(WeeklyRecapCard.streakLine(2), "2-week streak")
        XCTAssertEqual(WeeklyRecapCard.streakLine(5), "5-week streak")
    }

    // MARK: Views

    /// Nights on five Mondays in a row (Nov 2 to Nov 30), read on Wed Dec 9: a 5-week streak.
    private func fiveWeeks() throws -> (model: AppModel, recap: WeeklyRecap) {
        let m = model(["2026-11-02", "2026-11-09", "2026-11-16", "2026-11-23", "2026-11-30"])
        m.db.eveningRank = ["n4", "n2", "n0", "n1", "n3"]
        let recap = try XCTUnwrap(m.lastWeekRecap(today: "2026-12-09"))
        XCTAssertEqual(m.recapStreak(for: recap, nightsInDates: []), 5)
        return (m, recap)
    }

    private func streakLabels(_ elements: [NSObject]) -> [String] {
        ScreenElements.labels(elements).filter { $0.lowercased().contains("streak") }
    }

    private func frame(_ label: String, in elements: [NSObject]) throws -> CGRect {
        try XCTUnwrap(elements.first { $0.accessibilityLabel == label },
                      "no \(label): \(ScreenElements.labels(elements))").accessibilityFrame
    }

    /// The card's footer: "5-week streak" beside the Lore wordmark at standard text, under it at
    /// accessibility sizes (so neither is squeezed).
    func testRecapCardShowsTheStreakBesideTheWordmark() throws {
        let (_, recap) = try fiveWeeks()
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            try ScreenElements.read(WeeklyRecapCard(recap: recap, streak: 5).padding(18), size: size) { elements in
                let lore = try frame("Lore", in: elements)
                let streak = try frame("5-week streak", in: elements)
                if size.isAccessibilitySize {
                    XCTAssertGreaterThanOrEqual(streak.minY, lore.maxY - 0.5, "\(size): the streak isn't under Lore")
                } else {
                    XCTAssertGreaterThan(streak.minX, lore.maxX, "\(size): the streak should sit beside Lore")
                    XCTAssertLessThan(streak.minY, lore.maxY, "\(size): the streak should share Lore's row")
                }
                XCTAssertLessThanOrEqual(streak.maxX, XLLayoutProbe.phone.width - 18 + 0.5,
                                         "\(size): the streak line runs off the card")
            }
        }
    }

    /// Below 2 weeks there's no streak line, just the wordmark.
    func testRecapCardShowsNoStreakBelowTwoWeeks() throws {
        let (_, recap) = try fiveWeeks()
        for streak in [nil, 0, 1] as [Int?] {
            try ScreenElements.read(WeeklyRecapCard(recap: recap, streak: streak).padding(18)) { elements in
                XCTAssertTrue(ScreenElements.labels(elements).contains("Lore"))
                XCTAssertEqual(streakLabels(elements), [], "streak \(String(describing: streak))")
            }
        }
    }

    func testRecapSheetShowsTheStreak() throws {
        let (_, recap) = try fiveWeeks()
        for size in [DynamicTypeSize.large, .accessibility5] {
            let sheet = WeeklyRecapView(recap: recap, streak: 5, isPresented: .constant(true))
            try ScreenElements.read(sheet, size: size, height: XLLayoutProbe.phone.height) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("YOUR WEEK IN NIGHTS"), "\(size): \(labels)")
                XCTAssertTrue(labels.contains("5-week streak"), "\(size): the sheet's card has no streak: \(labels)")
            }
        }
    }

    /// The share image is drawn from `shareContent`, so reading it reads what the image shows.
    func testShareImageShowsTheStreak() throws {
        let (_, recap) = try fiveWeeks()
        for scheme in [ColorScheme.light, .dark] {
            let content = WeeklyRecapView.shareContent(recap: recap, streak: 5, colorScheme: scheme)
            try ScreenElements.read(content) { elements in
                XCTAssertTrue(ScreenElements.labels(elements).contains("Lore"), "\(scheme)")
                XCTAssertEqual(streakLabels(elements), ["5-week streak"], "\(scheme)")
            }
            XCTAssertNotNil(WeeklyRecapView.shareImage(recap: recap, streak: 5, colorScheme: scheme, scale: 2))
        }
        // One week: no line on the image either.
        try ScreenElements.read(WeeklyRecapView.shareContent(recap: recap, streak: 1, colorScheme: .light)) { elements in
            XCTAssertEqual(streakLabels(elements), [])
        }
    }

    /// The card on Nights shows the streak under the headline, and VoiceOver reads it there.
    func testNightsCardShowsTheStreak() throws {
        let (_, recap) = try fiveWeeks()
        for size in [DynamicTypeSize.large, .accessibility5] {
            let card = WeeklyRecapBanner(recap: recap, streak: 5, onOpen: {}, onDismiss: {}).padding(18)
            try ScreenElements.read(card, size: size) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains { $0.contains("5-week streak") }, "\(size): \(labels)")
            }
        }
        XCTAssertEqual(WeeklyRecapBanner.openAccessibilityLabel(headline: "5 nights out", streakLine: "5-week streak"),
                       "Your week. 5 nights out. 5-week streak. See your recap")
        XCTAssertEqual(WeeklyRecapBanner.openAccessibilityLabel(headline: "5 nights out"),
                       "Your week. 5 nights out. See your recap")
        try ScreenElements.read(WeeklyRecapBanner(recap: recap, streak: 1, onOpen: {}, onDismiss: {}).padding(18)) { elements in
            XCTAssertFalse(ScreenElements.labels(elements).contains { $0.lowercased().contains("streak") })
        }
    }
}
