import XCTest
@testable import LoreCore

/// The full first pages: how long they stay, what leaves when, and what's made up on them.
final class LoreIntroTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    private func at(_ day: String) throws -> Date {
        try XCTUnwrap(storedDayDate(day, timeZone: utc)).addingTimeInterval(12 * 3600)
    }

    private func total<Stage>(_ steps: [LoreIntroStep<Stage>]) -> Double { steps.map(\.seconds).reduce(0, +) }

    func testLeftAloneYouTakesSixToEightSecondsAndTheFeedAboutThree() {
        for ending in [YouIntroEnding.empty, .nights] {
            let seconds = total(LoreIntro.you(ending, reduceMotion: false)) + LoreIntro.settle
            XCTAssertTrue((6...8).contains(seconds), "\(ending): \(seconds)")
        }
        XCTAssertEqual(total(LoreIntro.feed(reduceMotion: false)) + LoreIntro.faceFade, 3, accuracy: 0.3)
    }

    func testNightsGoFirstThenTheFacesTurnIntoStarsOneByOne() {
        let stages = LoreIntro.you(.empty, reduceMotion: false).map(\.stage)
        XCTAssertEqual(stages, [.full, .lately, .ranked, .faces(5), .faces(4), .faces(3), .faces(2), .faces(1), .faces(0)])
        XCTAssertEqual(stages.map(\.showsTop), [true] + Array(repeating: false, count: 8))
        XCTAssertEqual(stages.filter(\.showsLately), [.full, .lately])
        XCTAssertEqual(LoreIntroExamples.people.count, 5, "a face for each star")
    }

    func testNightsOfTheirOwnStayOnNights() {
        XCTAssertEqual(YouIntroEnding(nightCount: 0), .empty)
        XCTAssertEqual(YouIntroEnding(nightCount: 2), .nights)
        XCTAssertEqual(YouIntroEnding.empty.tab, .people)
        XCTAssertEqual(YouIntroEnding.nights.tab, .nights)
        XCTAssertTrue(LoreIntro.you(.nights, reduceMotion: false).allSatisfy { $0.stage.facesLeft == nil })
    }

    func testReduceMotionIsOneStillPageThenAFade() {
        XCTAssertEqual(LoreIntro.you(.empty, reduceMotion: true).map(\.stage), [.full])
        XCTAssertEqual(LoreIntro.you(.nights, reduceMotion: true).map(\.stage), [.full])
        XCTAssertEqual(LoreIntro.feed(reduceMotion: true).map(\.stage), [.two])
    }

    func testItsNeverTheirOwnName() {
        XCTAssertEqual(LoreIntroPerson.pick(ownName: "Casey").firstName, "Riley")
        XCTAssertEqual(LoreIntroPerson.pick(ownName: "").firstName, "Riley")
        for own in ["Riley", " riley ", "RILEY Jones"] {
            XCTAssertEqual(LoreIntroPerson.pick(ownName: own).firstName, "Maya", own)
        }
        XCTAssertEqual(LoreIntroCopy.theirs(.riley), "This is Riley's lore.")
        XCTAssertEqual(LoreIntroCopy.yours, "What's yours?")
    }

    /// Whatever day it is, the nights are behind them and each has a day of its own on the profile.
    func testTheNightsAlwaysLookRecent() throws {
        for today in ["2026-12-23", "2026-12-26", "2026-12-12", "2026-12-13", "2027-01-01", "2027-01-02", "2027-07-04"] {
            let examples = LoreIntroExamples(now: try at(today), timeZone: utc)
            XCTAssertTrue(examples.nights.allSatisfy { $0.day < today }, today)
            XCTAssertTrue(examples.top.day.hasSuffix("-12-12"), "a holiday crawl is in December")
            XCTAssertEqual(examples.lately.map(\.day), examples.lately.map(\.day).sorted(by: >), today)
            XCTAssertEqual(Set(examples.lately.map(\.day)).count, 3, today)
            XCTAssertEqual(examples.calendarDays, examples.calendarDays.sorted(by: >))
            let shown = Set(([examples.top, examples.second] + examples.lately).map(\.day))
            XCTAssertTrue(shown.isSubset(of: Set(examples.calendarDays)), today)
        }
    }

    /// Not an id the server could hold, only the eight pictures, and only places used elsewhere.
    func testNothingOnThemCouldBeReal() throws {
        let nights = LoreIntroExamples(now: try at("2026-12-23"), timeZone: utc).nights
        XCTAssertEqual(Set(nights.map(\.id)).count, nights.count)
        let places: Set<String> = ["Dante", "Bar Pisellino", "Employees Only", "Smalls"]
        for night in nights {
            XCTAssertNil(UUID(uuidString: night.id), night.id)
            XCTAssertTrue(night.photos.allSatisfy { (1...LoreIntroExamples.photoCount).contains($0) }, night.title)
            XCTAssertFalse(night.photos.isEmpty, "a map would be asked for: \(night.title)")
            XCTAssertTrue(Set(night.stops.map(\.name)).isSubset(of: places), night.title)
        }
        XCTAssertEqual(Set(nights.flatMap(\.photos)).count, LoreIntroExamples.photoCount, "every picture is used")
    }

    func testEachAccountHasItsOwnKey() {
        XCTAssertNil(LoreIntro.key(userId: nil))
        XCTAssertNil(LoreIntro.key(userId: " "))
        XCTAssertEqual(LoreIntro.key(userId: "ABC"), LoreIntro.key(userId: "abc"))
        XCTAssertNotEqual(LoreIntro.key(userId: "a"), LoreIntro.key(userId: "b"))
    }
}
