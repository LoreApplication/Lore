import XCTest
@testable import LoreCore

/// The feed's "Out last night?" (Noah, Dec 24): it asks once, about a night that isn't logged, and
/// never beside another card that asks the same.
final class LogNightCardTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private let night = "2026-12-11"

    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func card(_ now: Date, loaded: Bool = true, nights: Int = 5, logged: Set<String> = [],
                      skipped: Set<String> = [], closedOn: String? = nil) -> LogNightCard? {
        LogNightCard.card(now: now, calendar: calendar, libraryLoaded: loaded, nightCount: nights,
                          loggedNightDates: logged, skipped: skipped, invitationClosedOn: closedOn)
    }

    func testItAsksFrom7AMTo5PM() {
        XCTAssertNil(card(at(12, 12, 1)), "the night is still going")
        XCTAssertNil(card(at(12, 12, 6, 59)))
        XCTAssertEqual(card(at(12, 12, 7)), .lastNight(night))
        XCTAssertEqual(card(at(12, 12, 16, 59)), .lastNight(night))
        XCTAssertNil(card(at(12, 12, 17)), "Lore is about tonight by then")
    }

    func testItNeverAsksAboutANightThatHasItsAnswer() {
        let now = at(12, 12, 10)
        XCTAssertNil(card(now, logged: [night]))
        XCTAssertNil(card(now, skipped: [night]), "closed, or not a night out")
        XCTAssertEqual(card(now, skipped: ["2026-12-10"]), .lastNight(night), "only that night")
        XCTAssertNil(card(now, loaded: false), "it may be logged already")
    }

    func testNewYearsEveHasItsOwnCard() {
        XCTAssertNil(card(at(1, 1, 10, year: 2027)))
        XCTAssertEqual(card(at(1, 2, 10, year: 2027)), .lastNight("2027-01-01"))
        XCTAssertEqual(FeedTopCard.pick([.newYears, .logNight]), .newYears)
    }

    func testWithNoNightsItInvitesAtAnyHour() {
        for hour in [0, 9, 18, 23] { XCTAssertEqual(card(at(12, 12, hour), nights: 0), .firstNight, "\(hour)") }
        XCTAssertNil(card(at(12, 12, 9), loaded: false, nights: 0))
        XCTAssertNil(card(at(12, 12, 20), nights: 0, closedOn: "2026-12-12"))
        XCTAssertNil(card(at(12, 14, 9), nights: 0, closedOn: "2026-12-12"), "it rests, it doesn't nag")
        XCTAssertEqual(card(at(12, 15, 9), nights: 0, closedOn: "2026-12-12"), .firstNight)
    }

    // MARK: Beside the guide

    private func shows(_ card: LogNightCard, _ question: GuideQuestion?, _ record: FirstStepsRecord = FirstStepsRecord(),
                       outline: Bool = false) -> Bool {
        card.shows(besideGuide: question, record: record, outlineShown: outline, now: at(12, 12, 10), calendar: calendar)
    }

    func testTheGuideAsksAboutTheNightWhenItCan() {
        for card in [LogNightCard.lastNight(night), .firstNight] {
            XCTAssertFalse(shows(card, .lastNight(night)))
            XCTAssertFalse(shows(card, .weekend(["2026-12-04", "2026-12-05", "2026-12-06"])))
            XCTAssertFalse(shows(card, .foundNights))
            XCTAssertTrue(shows(card, .people), "going out comes before who with")
            XCTAssertTrue(shows(card, nil))
        }
    }

    func testANoToTheGuideIsTheAnswerHereToo() {
        var record = FirstStepsRecord()
        record.answer(.lastNight(night), now: at(12, 12, 9), calendar: calendar)
        XCTAssertFalse(shows(.lastNight(night), .people, record))
        XCTAssertFalse(shows(.firstNight, .people, record), "not the same question again the same day")
        XCTAssertTrue(shows(.lastNight("2026-12-12"), nil, record), "another night is a new question")
    }

    func testTheOutlineIsAlreadyTheInvitation() {
        XCTAssertFalse(shows(.firstNight, nil, outline: true))
        XCTAssertTrue(shows(.lastNight(night), nil, outline: true))
    }

    func testTheWordsAreCalm() {
        for card in [LogNightCard.lastNight(night), .firstNight] {
            for line in [card.title, card.detail, card.action, card.closeLabel].compactMap({ $0 }) {
                XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), line)
                XCTAssertFalse(line.contains("!"), line)
            }
        }
    }

    func testTheCardSaysWhichNightItMeans() {
        XCTAssertEqual(LogNightCard.lastNight("2026-12-26").nightLine, "saturday, dec 26")
        XCTAssertEqual(LogNightCard.lastNight("2027-01-01").nightLine, "friday, jan 1")
        XCTAssertNil(LogNightCard.lastNight("soon").nightLine)
        XCTAssertNil(LogNightCard.firstNight.nightLine)
    }
}
