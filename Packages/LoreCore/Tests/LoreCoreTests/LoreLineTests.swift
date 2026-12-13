import XCTest
@testable import LoreCore

/// The lore line ("What's the story?"): what the field keeps while typing, what is saved, the
/// counter near the limit, and the attribution under the quote. All in New York time so the
/// results don't depend on the machine.
final class LoreLineTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func local(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    // MARK: Copy

    func testCopyIsTheStoryPromptAndAvoidsBannedWords() {
        XCTAssertEqual(LoreLine.prompt, "What's the story? (optional)")
        for text in [LoreLine.prompt, LoreLine.placeholder] {
            for banned in ["legend", "crew", "squad", "fam"] {
                XCTAssertFalse(text.lowercased().contains(banned), "\"\(text)\" says \(banned)")
            }
        }
    }

    // MARK: Typing

    func testTypedKeepsSpacesSoWordsCanBeTyped() {
        XCTAssertEqual(LoreLine.typed("Insa at "), "Insa at ")
        XCTAssertEqual(LoreLine.typed(""), "")
    }

    func testTypedTurnsPastedLineBreaksIntoSpaces() {
        XCTAssertEqual(LoreLine.typed("Insa at midnight\nwas unreal"), "Insa at midnight was unreal")
        XCTAssertEqual(LoreLine.typed("a\r\nb"), "a b")
    }

    func testTypedStopsAtTheLimit() {
        let long = String(repeating: "a", count: 150)
        XCTAssertEqual(LoreLine.typed(long).count, LoreLine.maxLength)
        XCTAssertEqual(LoreLine.maxLength, 120)
        let exact = String(repeating: "b", count: 120)
        XCTAssertEqual(LoreLine.typed(exact), exact)
    }

    func testAnEmojiCountsAsOneCharacter() {
        let line = String(repeating: "x", count: 119) + "\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467}" + "yz"
        let kept = LoreLine.typed(line)
        XCTAssertEqual(kept.count, 120)
        XCTAssertTrue(kept.hasSuffix("\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467}"), "the family emoji stays whole")
    }

    // MARK: Saving

    func testSavedTrimsAndIsNilWhenEmpty() {
        XCTAssertEqual(LoreLine.saved("  Insa at midnight was unreal  "), "Insa at midnight was unreal")
        XCTAssertNil(LoreLine.saved(""))
        XCTAssertNil(LoreLine.saved("   \n  "))
    }

    func testSavedIsOneLine() {
        XCTAssertEqual(LoreLine.saved("Insa at midnight\n\nwas unreal"), "Insa at midnight was unreal")
    }

    func testSavedCapsAtTheLimitWithoutATrailingSpace() {
        let line = String(repeating: "a", count: 119) + " bcd"
        let saved = LoreLine.saved(line)!
        XCTAssertEqual(saved, String(repeating: "a", count: 119))
        XCTAssertLessThanOrEqual(LoreLine.saved(String(repeating: "z", count: 500))!.count, 120)
    }

    // MARK: Counter

    func testCounterShowsOnlyNearTheLimit() {
        XCTAssertFalse(LoreLine.showsCounter(String(repeating: "a", count: 99)))
        XCTAssertTrue(LoreLine.showsCounter(String(repeating: "a", count: 100)))
        XCTAssertTrue(LoreLine.showsCounter(String(repeating: "a", count: 120)))
    }

    func testCounterText() {
        XCTAssertEqual(LoreLine.counter(String(repeating: "a", count: 104)), "104/120")
        XCTAssertEqual(LoreLine.counter(String(repeating: "a", count: 120)), "120/120")
        XCTAssertEqual(LoreLine.counterSpoken(String(repeating: "a", count: 104)), "16 characters left")
        XCTAssertEqual(LoreLine.counterSpoken(String(repeating: "a", count: 119)), "1 character left")
        XCTAssertEqual(LoreLine.counterSpoken(String(repeating: "a", count: 120)), "0 characters left")
    }

    // MARK: The draft

    func testALoreLineAloneIsSomethingEnteredOnTheLogScreen() {
        XCTAssertTrue(LogDraftRules.hasContent(title: "", stopCount: 0, date: "2026-12-12",
                                               startDate: "2026-12-12", loreLine: "Insa at midnight"))
        XCTAssertFalse(LogDraftRules.hasContent(title: "", stopCount: 0, date: "2026-12-12",
                                                startDate: "2026-12-12", loreLine: "  \n "))
        XCTAssertFalse(LogDraftRules.hasContent(title: "", stopCount: 0, date: "2026-12-12",
                                                startDate: "2026-12-12"))
    }

    func testADraftKeepsItsLineThroughJSON() throws {
        let at = local(2026, 12, 13, 2, 14)
        let draft = LogDraft(ownerId: "me", title: "", date: "2026-12-12", stops: [],
                             savedAt: at, loreLine: "Insa at midnight", loreLineAt: at)
        let back = try JSONDecoder().decode(LogDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(back, draft)
        let old = try JSONDecoder().decode(LogDraft.self, from: Data(
            #"{"version":1,"ownerId":"me","title":"T","date":"2026-12-12","stops":[],"savedAt":0}"#.utf8))
        XCTAssertNil(old.loreLine)
    }

    // MARK: Attribution

    func testQuoted() {
        XCTAssertEqual(LoreLine.quoted("Insa at midnight was unreal"), "\u{201C}Insa at midnight was unreal\u{201D}")
    }

    func testAttributionWithTheTimeDuringTheNight() {
        let at = local(2026, 12, 13, 2, 14)   // 2:14 AM, the night of Dec 12
        XCTAssertEqual(LoreLine.attribution(name: "Ben", writtenAt: at, nightDate: "2026-12-12", calendar: calendar),
                       "Ben · 2:14 AM")
        XCTAssertEqual(LoreLine.byline(name: "Ben", writtenAt: at, nightDate: "2026-12-12", calendar: calendar),
                       "\u{2014} Ben · 2:14 AM")
        let evening = local(2026, 12, 12, 23, 5)
        XCTAssertEqual(LoreLine.attribution(name: "Ben", writtenAt: evening, nightDate: "2026-12-12", calendar: calendar),
                       "Ben · 11:05 PM")
    }

    func testAttributionWithoutTheTimeOutsideTheNight() {
        // Written the next afternoon: the name alone, so it never reads like a moment from the night.
        let afternoon = local(2026, 12, 13, 15, 30)
        XCTAssertEqual(LoreLine.attribution(name: "Ben", writtenAt: afternoon, nightDate: "2026-12-12", calendar: calendar),
                       "Ben")
        XCTAssertEqual(LoreLine.attribution(name: "Ben", writtenAt: nil, nightDate: "2026-12-12", calendar: calendar),
                       "Ben")
        // An old-style date ("May 3") can't be placed.
        XCTAssertEqual(LoreLine.attribution(name: "Ben", writtenAt: afternoon, nightDate: "May 3", calendar: calendar),
                       "Ben")
    }

    func testAttributionWithNoNameSaysSomeone() {
        XCTAssertEqual(LoreLine.attribution(name: "  ", writtenAt: nil, nightDate: "2026-12-12", calendar: calendar),
                       "Someone")
    }

    func testTheNightRunsFromNoonUntilSevenTheNextMorning() {
        let night = "2026-12-12"
        XCTAssertFalse(LoreLine.isDuringNight(local(2026, 12, 12, 11, 59), nightDate: night, calendar: calendar))
        XCTAssertTrue(LoreLine.isDuringNight(local(2026, 12, 12, 12, 0), nightDate: night, calendar: calendar))
        XCTAssertTrue(LoreLine.isDuringNight(local(2026, 12, 13, 6, 59), nightDate: night, calendar: calendar))
        XCTAssertFalse(LoreLine.isDuringNight(local(2026, 12, 13, 7, 0), nightDate: night, calendar: calendar))
    }

    func testNewYearsEveRunsIntoTheNextYear() {
        let at = local(2027, 1, 1, 0, 3)
        XCTAssertEqual(LoreLine.attribution(name: "Sam", writtenAt: at, nightDate: "2026-12-31", calendar: calendar),
                       "Sam · 12:03 AM")
    }

    func testANightWithNoLocalMidnightStillHasAWindow() {
        // Santiago's clocks skip from 00:00 to 01:00 on Sep 6, 2026.
        var santiago = Calendar(identifier: .gregorian)
        santiago.timeZone = TimeZone(identifier: "America/Santiago")!
        let at = santiago.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 2, minute: 0))!
        XCTAssertTrue(LoreLine.isDuringNight(at, nightDate: "2026-09-05", calendar: santiago))
    }
}
