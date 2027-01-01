import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The Jan 1 pack is part of Year in review (Ben, Dec 28 2026): at the top of the year that ended, all
/// January. Its rules are tested in LoreCore (`JanFirstPackTests`, `ProfileUnlocksTests`).
@MainActor
final class YearInReviewPackTests: XCTestCase {
    private var savedMarks: [HallOfFameMark] = []
    private var savedFetch: (() async -> [HallOfFameMark]?)!
    private var savedWrite: ((String, Bool) async throws -> HallOfFameWrite)!
    /// The simulator can still have an account on it. Opening the pack saves that it was seen, so it's
    /// cleared before each test and put back after.
    private var seenKey: String? { SupabaseAPI.shared.userId.map(JanFirstPackPresenter.seenKey) }
    private var savedSeen: Any?

    override func setUp() async throws {
        let store = HallOfFameStore.shared
        savedMarks = store.marks
        savedFetch = store.fetch
        savedWrite = store.write
        if let seenKey {
            savedSeen = UserDefaults.standard.object(forKey: seenKey)
            UserDefaults.standard.removeObject(forKey: seenKey)
        }
    }

    override func tearDown() async throws {
        let store = HallOfFameStore.shared
        store.setForScreenshots(savedMarks)
        store.fetch = savedFetch
        store.write = savedWrite
        JanFirstPackPresenter.shared.onScreen = false
        if let seenKey { UserDefaults.standard.set(savedSeen, forKey: seenKey) }
    }

    private func at(_ year: Int, _ month: Int, _ day: Int) -> Date {
        gregorianCalendar().date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    /// Riley's 2026, a night in January 2027, and three of 2026's nights in the Hall of Fame.
    private func library(few: Bool = false) -> AppModel {
        let model = AppModel()
        model.db = YearPackShot.database(few: few)
        HallOfFameStore.shared.setForScreenshots(YearPackShot.marks(model.db))
        return model
    }

    private func page(_ model: AppModel, at now: Date) -> some View {
        YearInReviewView(model: model, history: ProfileStatsModel(), auth: AuthModel(), isPresented: .constant(true),
                         clock: now)
    }

    private func labels(_ view: some View, size: DynamicTypeSize = .large) throws -> [String] {
        var found: [String] = []
        try ScreenElements.read(view, size: size, height: 6_000) { found = ScreenElements.labels($0) }
        return found
    }

    private let card = "Your 2026 pack. Only the nights you marked. Open it"

    // MARK: Year in review has it

    /// Ben's 1.1 opens on January 6: the pack is there, though January already has a night of its own.
    func testInJanuaryYearInReviewOpensOnTheYearThatEndedWithItsPack() throws {
        let model = library()
        let shown = try labels(page(model, at: at(2027, 1, 6)))
        XCTAssertTrue(shown.contains("Your 2026"), "\(shown)")
        XCTAssertTrue(shown.contains(card), "\(shown)")
    }

    func testThePackIsThereWithTooFewNightsForYearInReview() throws {
        let model = library(few: true)
        XCTAssertLessThan(model.db.evenings.count, ProfileUnlocks.yearInReviewNights)
        let shown = try labels(page(model, at: at(2027, 1, 6)))
        XCTAssertTrue(shown.contains(card), "\(shown)")
    }

    func testNoPackBeforeNewYearsNorAfterJanuaryNorWithNothingMarked() throws {
        let model = library()
        for day in [at(2026, 12, 30), at(2027, 2, 1)] {
            let shown = try labels(page(model, at: day))
            XCTAssertFalse(shown.contains { $0.contains("pack") }, "\(day): \(shown)")
        }
        HallOfFameStore.shared.setForScreenshots([])
        let shown = try labels(page(model, at: at(2027, 1, 6)))
        XCTAssertFalse(shown.contains { $0.contains("pack") }, "\(shown)")
        XCTAssertTrue(shown.contains("Your 2027"), "with no pack it opens on this year, as before: \(shown)")
    }

    /// It opens over the page, which is itself a sheet over Profile. RootView's own cover couldn't.
    func testTheCardOpensThePackOverThePage() throws {
        let model = library()
        XCTAssertFalse(JanFirstPackPresenter.shared.onScreen)
        let sheet = Color.clear.sheet(isPresented: .constant(true)) { self.page(model, at: self.at(2027, 1, 6)) }
        try ScreenElements.onScreen(sheet, height: 852) { view in
            let host = try XCTUnwrap(view.window?.rootViewController)
            wait("the page") { host.presentedViewController?.view.window != nil }
            let page = try XCTUnwrap(host.presentedViewController)
            wait("the pack's card") { self.element(self.card, in: page.view) != nil }
            XCTAssertTrue(try XCTUnwrap(element(card, in: page.view)).accessibilityActivate())
            wait("the pack") { JanFirstPackPresenter.shared.onScreen }
            wait("the pack over the page") { page.presentedViewController != nil }
            host.dismiss(animated: false)
            // The pack says it's gone, for the tests after this one.
            Until.spin(limit: 8) { host.presentedViewController == nil && !JanFirstPackPresenter.shared.onScreen }
        }
    }

    private func element(_ label: String, in view: UIView) -> NSObject? {
        ScreenElements.elements(in: view).first { $0.accessibilityLabel == label }
    }

    private func wait(_ what: String, seconds: TimeInterval = 20, until ready: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !ready(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue(ready(), "\(what) never came")
    }

    // MARK: The rules' app side

    /// Only your own nights on this phone: a pack never opens empty, and an id's case doesn't matter.
    func testThePackNeedsOneOfItsNightsOnThePhone() {
        let model = AppModel()
        model.db = YearPackShot.database(few: true)
        let now = at(2027, 1, 6)
        func year(_ marks: [HallOfFameMark]) -> Int? { HallOfFameMomentData.packYear(marks, model: model, now: now) }
        XCTAssertEqual(year([HallOfFameMark(nightId: "N1", day: "2026-12-12")]), 2026)
        XCTAssertNil(year([HallOfFameMark(nightId: "not-here", day: "2026-12-12")]))
        XCTAssertNil(year([HallOfFameMark(nightId: "jan", day: "2027-01-02")]), "the new year's pack comes next January")
        XCTAssertNil(year([]))
    }

    /// The profile's card and the page agree on the year.
    func testThePacksYearIsTheOneItOpensOn() {
        let calendar = gregorianCalendar()
        let nights = ProfileStatsModel().nights(with: library())
        let now = at(2027, 1, 6)
        XCTAssertEqual(YearReview.defaultYear(for: nights, now: now, calendar: calendar), 2027)
        XCTAssertEqual(YearReview.defaultYear(for: nights, packYear: 2026, now: now, calendar: calendar), 2026)
        XCTAssertTrue(YearReview.years(for: nights, now: now, calendar: calendar).contains(2026))
    }

    /// One way to it besides January 1 itself: the Hall of Fame shelf has no row for it any more.
    func testOnlyNewYearsDayAndYearInReviewOpenThePack() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LoreApp")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        let openers = try files.filter {
            try String(contentsOf: $0, encoding: .utf8).contains("JanFirstPackPresenter.Open(year:")
        }.map(\.lastPathComponent)
        XCTAssertEqual(Set(openers), ["HallOfFameMoments.swift", "YearInReviewView.swift"])
    }

    // MARK: Layout and words

    func testTheCardFitsThePhoneAtEveryTextSize() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
            let fitted = XLLayoutProbe.fittingSize(YearPackCard(year: 2026, seen: true, onOpen: {}).padding(18),
                                                   width: XLLayoutProbe.phone.width, size: size)
            XCTAssertLessThanOrEqual(fitted.width, XLLayoutProbe.phone.width + 0.5, "\(size)")
        }
    }

    func testTheCardSaysAgainOnlyOnceItWasOpened() throws {
        XCTAssertTrue(try labels(YearPackCard(year: 2026, seen: false, onOpen: {})).contains(card))
        XCTAssertTrue(try labels(YearPackCard(year: 2026, seen: true, onOpen: {})).contains(card + " again"))
    }

    /// The profile's card says the pack is inside, and is a line taller for it.
    func testTheProfileCardSaysThePackIsInside() throws {
        func cardLabel(_ note: String?) -> YearCardLabel {
            YearCardLabel(title: "2026 in review", summary: "24 nights · 61 spots", note: note, showsSpinner: false)
        }
        let note = JanFirstPack.insideLine(year: 2026)
        for size in [DynamicTypeSize.large, .accessibility3] {
            XCTAssertTrue(try labels(cardLabel(note), size: size).contains(note), "\(size)")
            XCTAssertFalse(try labels(cardLabel(nil), size: size).contains(note), "\(size)")
        }
    }
}
