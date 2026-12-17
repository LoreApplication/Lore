import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Ben's rule (Dec 14 2026): streaks show only on the profile. The weekly recap card, its sheet,
/// its share image and Year in Review must never show one, even when the nights behind them make
/// a long streak. Each test renders the real view and reads every label on it.
@MainActor
final class StreakProfileOnlyTests: XCTestCase {

    /// Words any streak line has used ("3-week streak", "Longest weekly streak", "Weeks in a row").
    private func streakLabels(_ elements: [NSObject]) -> [String] {
        ScreenElements.labels(elements).filter { label in
            let l = label.lowercased()
            return l.contains("streak") || l.contains("in a row") || l.contains("-week")
        }
    }

    // MARK: Weekly recap

    /// Nights on five Mondays in a row (Nov 2 to Nov 30), read on Wed Dec 9: the recap for
    /// Nov 30 to Dec 6 used to say "5-week streak".
    private func fiveWeekModel() -> AppModel {
        let m = AppModel()
        var db = AppDatabase()
        let dates = ["2026-11-02", "2026-11-09", "2026-11-16", "2026-11-23", "2026-11-30"]
        let titles = ["Quiz night", "Ramen run", "Gallery late", "Karaoke", "Rooftop bar"]
        for (i, date) in dates.enumerated() {
            db.evenings["n\(i)"] = Evening(id: "n\(i)", title: titles[i], person: "Sam", date: date, stopIds: [])
        }
        db.eveningRank = ["n4", "n2", "n0", "n1", "n3"]
        m.db = db
        return m
    }

    private func fiveWeekRecap() throws -> WeeklyRecap {
        try XCTUnwrap(fiveWeekModel().lastWeekRecap(today: "2026-12-09"))
    }

    func testRecapCardShowsNoStreak() throws {
        let recap = try fiveWeekRecap()
        XCTAssertEqual(recap.weekStart, "2026-11-30")
        for size in [DynamicTypeSize.large, .accessibility5] {
            try ScreenElements.read(WeeklyRecapCard(recap: recap).padding(18), size: size) { elements in
                let labels = ScreenElements.labels(elements)
                // The card did draw: its eyebrow, its best night and the Lore footer are there.
                XCTAssertTrue(labels.contains("YOUR WEEK IN NIGHTS"), "\(size): \(labels)")
                XCTAssertTrue(labels.contains { $0.contains("Rooftop bar") }, "\(size): \(labels)")
                XCTAssertTrue(labels.contains("Lore"), "\(size): \(labels)")
                XCTAssertEqual(streakLabels(elements), [], "\(size): the recap card shows a streak")
            }
        }
    }

    func testRecapSheetShowsNoStreak() throws {
        let recap = try fiveWeekRecap()
        for size in [DynamicTypeSize.large, .accessibility5] {
            let sheet = WeeklyRecapView(recap: recap, isPresented: .constant(true))
            try ScreenElements.read(sheet, size: size, height: XLLayoutProbe.phone.height) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("YOUR WEEK IN NIGHTS"), "\(size): \(labels)")
                XCTAssertEqual(streakLabels(elements), [], "\(size): the recap sheet shows a streak")
            }
        }
    }

    /// The share image is drawn from `shareContent`, so reading it reads what the image shows.
    func testShareImageShowsNoStreak() throws {
        let recap = try fiveWeekRecap()
        for scheme in [ColorScheme.light, .dark] {
            let content = WeeklyRecapView.shareContent(recap: recap, colorScheme: scheme)
            try ScreenElements.read(content) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("Lore"), "\(scheme): \(labels)")
                XCTAssertEqual(streakLabels(elements), [], "\(scheme): the share image shows a streak")
            }
            XCTAssertNotNil(WeeklyRecapView.shareImage(recap: recap, colorScheme: scheme, scale: 2))
        }
    }

    // MARK: Profile

    /// The other half of the rule: the profile's stats strip keeps its Week streak cell (#191).
    /// Without this, deleting it would leave every other test here green. Built the way
    /// `ProfileView.statCells` builds it, from the same nights. Note: the strip is on the tabbed
    /// Profile only; while `ProfileFlags.showsTabs` is false (#214's simple Profile) it isn't drawn.
    func testProfileStillShowsTheWeekStreak() throws {
        let model = AppModel()
        // Twelve nights over eleven weeks in a row, ending last week: a live streak.
        model.db = StreakShotScreen.demoDatabase()
        let st = NightStats(nights: ProfileStatsModel().nights(with: model))
        XCTAssertGreaterThan(st.currentStreak ?? 0, 1, "the demo nights should make a live streak")
        let cells = profileStatsStrip(nightCount: st.nightCount, spotCount: st.spotCount,
                                      best: st.best?.score, scoresVisible: model.nightScoresVisible,
                                      currentStreak: st.currentStreak)
        for size in [DynamicTypeSize.large, .accessibility5] {
            try ScreenElements.read(ProfileStatsStrip(cells: cells).padding(18), size: size) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("\(st.currentStreak ?? 0) week streak"),
                              "\(size): the profile's Week streak is missing: \(labels)")
            }
        }
    }

    // MARK: Year in Review

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// Five weeks in a row in 2026, so the year's stats hold a 5-week longest streak.
    private func fiveWeekReview() -> YearReview {
        let c = cal
        let nights = (0..<5).map { i -> StatNight in
            let d = c.date(from: DateComponents(year: 2026, month: 11, day: 2 + 7 * i))!
            return StatNight(id: "local:n\(i)", nightId: "n\(i)", title: "Night \(i + 1)", person: "Sam",
                             date: "", day: d, score: Double(5 + i),
                             stops: [StatStop(name: "Corner bar", category: .dinner, subtype: nil, area: nil,
                                              highlight: false, score: nil)])
        }
        return YearReview(year: 2026, nights: nights, now: c.date(from: DateComponents(year: 2026, month: 12, day: 9))!,
                          calendar: c)
    }

    private func yearContent(_ review: YearReview) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            YearReviewContent(review: review, calendar: cal, showScores: true)
        }
        .padding(18)
    }

    func testYearInReviewShowsNoStreak() throws {
        let review = fiveWeekReview()
        // The data does hold a streak, so a streak tile would have something to show.
        XCTAssertEqual(review.stats.longestStreak, 5)
        for size in [DynamicTypeSize.large, .accessibility5] {
            try ScreenElements.read(yearContent(review), size: size, height: 4_000) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("Nights logged"), "\(size): \(labels)")
                XCTAssertEqual(streakLabels(elements), [], "\(size): Year in Review shows a streak")
            }
        }
    }

    /// At AX5 the month chart's twelve fixed-size columns made Year in Review wider than the phone,
    /// so the page's left edge was cut off. It must fit the phone's width at every text size.
    func testYearInReviewFitsThePhoneWidthAtEveryTextSize() {
        let review = fiveWeekReview()
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
            let fitted = XLLayoutProbe.fittingSize(yearContent(review), width: XLLayoutProbe.phone.width, size: size)
            XCTAssertLessThanOrEqual(fitted.width, XLLayoutProbe.phone.width + 0.5,
                                     "\(size): Year in Review is wider than the phone")
        }
    }

    /// With the streak tile gone ("Most nights in a month" took its place, #241), the four tiles
    /// fill two even rows (no half-empty row), and stack one per line at accessibility sizes like
    /// the profile's tiles.
    func testYearInReviewTilesStayEven() throws {
        let review = fiveWeekReview()
        let tiles = ["Nights logged", "Spots", "Avg night", "Most nights in a month"]
        func frames(_ elements: [NSObject]) throws -> [CGRect] {
            try tiles.map { t in try XCTUnwrap(elements.first { $0.accessibilityLabel == t }, t).accessibilityFrame }
        }
        func sameRow(_ a: CGRect, _ b: CGRect) -> Bool { a.minY < b.maxY && b.minY < a.maxY }
        try ScreenElements.read(yearContent(review), size: .large, height: 4_000) { elements in
            let f = try frames(elements)
            // Two full rows, left to right, the second under the first.
            XCTAssertTrue(sameRow(f[0], f[1]), "first row isn't one row: \(f)")
            XCTAssertTrue(sameRow(f[2], f[3]), "second row isn't one row: \(f)")
            XCTAssertLessThan(f[0].maxX, f[1].minX)
            XCTAssertLessThan(f[2].maxX, f[3].minX)
            XCTAssertLessThanOrEqual(max(f[0].maxY, f[1].maxY), min(f[2].minY, f[3].minY), "rows overlap: \(f)")
            XCTAssertEqual(f[0].minX, f[2].minX, accuracy: 1, "rows aren't aligned: \(f)")
        }
        try ScreenElements.read(yearContent(review), size: .accessibility5, height: 4_000) { elements in
            let f = try frames(elements)
            for i in 1..<f.count {
                XCTAssertLessThanOrEqual(f[i - 1].maxY, f[i].minY, "tiles should stack at accessibility sizes: \(f)")
                XCTAssertEqual(f[i - 1].minX, f[i].minX, accuracy: 1)
            }
        }
    }
}
