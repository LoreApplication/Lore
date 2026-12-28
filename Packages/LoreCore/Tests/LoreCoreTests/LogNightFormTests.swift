import XCTest
@testable import LoreCore

/// Log a night's form: what a new date leaves on it, Undo, the quick dates and the map's height.
final class LogNightFormTests: XCTestCase {
    private let saturday = "2026-12-19"
    private let earlier = "2026-12-05"

    // MARK: Another date

    /// Regression: last night's bar stayed on the night when the date was changed to an older one.
    func testAStopFilledInForAnotherNightLeaves() {
        XCTAssertFalse(LogDateChange.stays(LogStopFill(night: saturday), on: earlier))
        XCTAssertTrue(LogDateChange.stays(LogStopFill(night: saturday), on: saturday))
    }

    func testAStopYouAddedOrChangedStays() {
        XCTAssertTrue(LogDateChange.stays(nil, on: earlier))
        XCTAssertTrue(LogDateChange.stays(LogStopFill(night: saturday, checked: true), on: earlier))
    }

    func testOnlyLoresOwnNameGoes() {
        let fill = LogNightFill(night: saturday, title: "Le Bain, then Pacha")
        XCTAssertEqual(LogDateChange.title("Le Bain, then Pacha", from: fill, on: earlier), "")
        XCTAssertEqual(LogDateChange.title("Le Bain, then Pacha", from: fill, on: saturday), "Le Bain, then Pacha")
        XCTAssertEqual(LogDateChange.title("Jazz night", from: fill, on: earlier), "Jazz night")
        XCTAssertEqual(LogDateChange.title("Le Bain, then Pacha", from: nil, on: earlier), "Le Bain, then Pacha")
    }

    func testOnlyMeGoesOnlyWhenLoreSetIt() {
        XCTAssertFalse(LogDateChange.onlyMe(true, from: LogNightFill(night: saturday, onlyMe: true), on: earlier))
        XCTAssertTrue(LogDateChange.onlyMe(true, from: LogNightFill(night: saturday, onlyMe: true), on: saturday))
        XCTAssertTrue(LogDateChange.onlyMe(true, from: LogNightFill(night: saturday), on: earlier))
        XCTAssertTrue(LogDateChange.onlyMe(true, from: nil, on: earlier))
    }

    func testBackOnADateNothingComesBackTwice() {
        func at(_ name: String, _ lat: Double) -> PhotoSuggestStop {
            PhotoSuggestStop(name: name, minutes: 60, latitude: lat, longitude: -74)
        }
        let away = [at("Smalls", 40.7344), at("Pacha", 40.7630)]
        XCTAssertEqual(LogDateChange.returning(away, onNight: []), [0, 1])
        XCTAssertEqual(LogDateChange.returning(away, onNight: [at("smalls", 40.7345)]), [1])
        XCTAssertEqual(LogDateChange.returning(away, onNight: [at("Smalls", 40.9)]), [0, 1], "another branch")
    }

    // MARK: Undo

    private struct Stop: Identifiable, Equatable { let id: String }
    private func stops(_ ids: String...) -> [Stop] { ids.map(Stop.init(id:)) }

    func testUndoPutsAStopBackWhereItWas() {
        let undo = LogStopUndo(stop: Stop(id: "b"), index: 1, night: saturday)
        XCTAssertEqual(undo.putBack(into: stops("a", "c"), on: saturday), stops("a", "b", "c"))
        XCTAssertEqual(undo.putBack(into: [], on: saturday), stops("b"), "the others went meanwhile")
        XCTAssertEqual(undo.putBack(into: stops("a", "b"), on: saturday), stops("a", "b"), "never twice")
        XCTAssertEqual(undo.putBack(into: stops("a"), on: earlier), stops("a"), "not on another date")
    }

    // MARK: The quick dates

    private var newYork: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> Date {
        newYork.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func quick(_ now: Date, openedOn: String? = nil) -> [String] {
        LogNightDates.quick(now: now, calendar: newYork, openedOn: openedOn).map { "\($0.label) \($0.date)" }
    }

    func testTheMorningAfterOffersLastNightAndTheTwoBefore() {
        XCTAssertEqual(quick(at(20, 11)), ["Last night 2026-12-19", "Fri 2026-12-18", "Thu 2026-12-17"])
        let first = LogNightDates.quick(now: at(20, 11), calendar: newYork)[1]
        XCTAssertEqual(first.spoken, "Friday")
        XCTAssertEqual(first.day, "dec 18")
    }

    /// With nothing logged, last Friday and last Saturday are there on any day of the week, once each.
    func testAFirstNightAlsoOffersLastFridayAndSaturday() {
        func first(_ now: Date) -> [String] {
            LogNightDates.quick(now: now, calendar: newYork, firstNight: true).map { "\($0.label) \($0.date)" }
        }
        XCTAssertEqual(first(at(20, 11)), quick(at(20, 11)), "a Sunday has them already")
        XCTAssertEqual(first(at(23, 11)), ["Last night 2026-12-22", "Mon 2026-12-21", "Sun 2026-12-20",
                                           "Sat 2026-12-19", "Fri 2026-12-18"])
        XCTAssertEqual(first(at(19, 20)), ["Tonight 2026-12-19", "Last night 2026-12-18", "Thu 2026-12-17",
                                           "Wed 2026-12-16", "Sat 2026-12-12"], "tonight is the Saturday")
        for day in 14...27 {
            let dates = LogNightDates.quick(now: at(day, 11), calendar: newYork, firstNight: true).map(\.date)
            XCTAssertEqual(dates, Array(Set(dates)).sorted(by: >), "\(day)")
        }
    }

    /// A night runs to 7 AM, as everywhere in Lore: at midnight and at 4 AM it's still the evening's.
    func testPastMidnightTheNightIsStillTonight() {
        let sunday = ["Tonight 2026-12-19", "Last night 2026-12-18", "Thu 2026-12-17", "Wed 2026-12-16"]
        XCTAssertEqual(quick(at(19, 23, 59)), sunday)
        XCTAssertEqual(quick(at(20, 0, 1)), sunday)
        XCTAssertEqual(quick(at(20, 4)), sunday)
        XCTAssertEqual(quick(at(20, 6, 59)), sunday)
        XCTAssertEqual(quick(at(20, 7)).first, "Last night 2026-12-19")
    }

    /// Tonight leads whenever the form opens on it.
    func testTonightIsOfferedWhenTheFormOpensOnIt() {
        XCTAssertEqual(quick(at(20, 16, 59)).first, "Last night 2026-12-19")
        XCTAssertEqual(quick(at(20, 17)).first, "Tonight 2026-12-20")
        XCTAssertEqual(quick(at(20, 11), openedOn: "2026-12-20").first, "Tonight 2026-12-20", "last night is logged")
        XCTAssertEqual(quick(at(20, 11), openedOn: "2026-12-12").first, "Last night 2026-12-19")
    }

    func testNoQuickDateIsEverStillToCome() {
        for hour in 0..<24 {
            for c in LogNightDates.quick(now: at(1, hour, month: 11), calendar: newYork) {
                XCTAssertLessThanOrEqual(c.date, "2026-11-01", "\(hour): the day the clocks go back")
            }
        }
        XCTAssertEqual(quick(at(1, 11, month: 3)), ["Last night 2026-02-28", "Fri 2026-02-27", "Thu 2026-02-26"])
    }

    func testAnyOtherDateSaysItsDayAndItsYearWhenItIsnt() {
        XCTAssertEqual(LogNightDates.other(earlier, now: at(20, 11), calendar: newYork).label, "Sat")
        XCTAssertEqual(LogNightDates.other(earlier, now: at(20, 11), calendar: newYork).day, "dec 5")
        XCTAssertEqual(LogNightDates.other("2025-12-31", now: at(20, 11), calendar: newYork).day, "dec 31, 2025")
    }

    func testTheMapIsSmallerOnASmallPhone() {
        XCTAssertEqual(LogNightLayout.mapHeight(page: 0), 110)
        XCTAssertEqual(LogNightLayout.mapHeight(page: 560), 140)
        XCTAssertEqual(LogNightLayout.mapHeight(page: 1_600), 206)
    }

    // MARK: The draft on disk

    func testADraftKeepsWhatLoreFilledInAndOlderOnesStillOpen() throws {
        let stop = LogDraftStop(tmpId: "t1", name: "Smalls", category: .drinks, timeMinutes: 80,
                                fill: LogStopFill(night: saturday, checked: true))
        let draft = LogDraft(ownerId: "a", title: "Smalls", date: saturday, stops: [stop],
                             savedAt: Date(timeIntervalSince1970: 1_800_000_000),
                             filled: LogNightFill(night: saturday, title: "Smalls"))
        XCTAssertEqual(try JSONDecoder().decode(LogDraft.self, from: JSONEncoder().encode(draft)), draft)

        let old = #"{"version":1,"ownerId":"a","title":"","date":"2026-12-19","savedAt":0,"stops":[{"tmpId":"t1","name":"Smalls","category":"Drinks","highlight":false,"timeMinutes":80,"photoFiles":[]}]}"#
        let opened = try JSONDecoder().decode(LogDraft.self, from: Data(old.utf8))
        XCTAssertNil(opened.filled)
        XCTAssertNil(opened.stops[0].fill)
        XCTAssertTrue(LogDateChange.stays(opened.stops[0].fill, on: earlier), "an older draft's stops are yours")
    }
}
