import XCTest
@testable import LoreCore

/// When a night's last place ended: known only from a photo, a visit or the calendar, always after the
/// stop started, and past midnight and 7 AM it's still the same night.
final class NightEndTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let dante = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7288, longitude: -74.0018)

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func stop(_ arrived: Date, nextDay: Bool = false) -> MatchedStop {
        MatchedStop(id: "1", place: dante, alternatives: [], arrivedAt: arrived, photoCount: 1, eventTitle: nil,
                    timeZone: newYork, isNextDay: nextDay)
    }

    func testOnlyAfterTheStart() {
        XCTAssertEqual(NightEnd.kept(90, after: 23 * 60 + 15), 90, "1:30 AM is after 11:15 PM")
        XCTAssertEqual(NightEnd.kept(0, after: 23 * 60), 0, "midnight")
        XCTAssertEqual(NightEnd.kept(150, after: 80), 150, "both after midnight")
        XCTAssertNil(NightEnd.kept(22 * 60, after: 23 * 60), "before")
        XCTAssertNil(NightEnd.kept(23 * 60, after: 23 * 60), "the same time")
        XCTAssertNil(NightEnd.kept(23 * 60, after: 80), "the evening before a stop after midnight")
        XCTAssertNil(NightEnd.kept(90, after: nil), "a stop with no time")
        XCTAssertNil(NightEnd.kept(nil, after: 80))
    }

    /// The night ends at 7 AM, and a last stop can run past it.
    func testPastSevenInTheMorning() throws {
        let late = try XCTUnwrap(NightEnd.key(7 * 60 + 30, after: 2 * 60))
        XCTAssertEqual(late, 31 * 60 + 30)
        XCTAssertGreaterThan(late, nightTimelineKey(6 * 60 + 59))
        XCTAssertEqual(NightEnd.kept(6 * 60 + 45, after: 23 * 60), 6 * 60 + 45)
        XCTAssertEqual(NightEnd.kept(8 * 60, after: 23 * 60), 8 * 60)
        XCTAssertEqual(NightEnd.kept(10 * 60, after: 9 * 60), 10 * 60, "a morning")
        XCTAssertNil(NightEnd.kept(8 * 60, after: 9 * 60), "an hour before, not a day later")
        XCTAssertNil(NightEnd.kept(13 * 60, after: 23 * 60))
    }

    func testNothingIsMadeUp() {
        XCTAssertNil(NightEnd.moment(lastSeen: nil, arrived: at(5, 23)))
        XCTAssertNil(NightEnd.moment(lastSeen: at(5, 23), arrived: at(5, 23)), "one photo")
        XCTAssertNil(NightEnd.moment(lastSeen: at(5, 23, 10), arrived: at(5, 23)), "a few in a row")
        XCTAssertEqual(NightEnd.moment(lastSeen: at(6, 1, 28), arrived: at(5, 23)), at(6, 1, 30))
        let calendar = storedDayCalendar(timeZone: newYork)
        XCTAssertEqual(NightEnd.minutes(lastSeen: at(6, 1, 28), arrived: at(5, 23), start: 23 * 60, calendar: calendar), 90)
    }

    func testWords() {
        XCTAssertEqual(NightEnd.line(90), "Left around 1:30 AM")
        XCTAssertEqual(NightEnd.range(23 * 60 + 15, 90), "11:15 PM to 1:30 AM")
        XCTAssertEqual(NightEnd.range(23 * 60 + 15, nil), "11:15 PM")
        XCTAssertEqual(NightEnd.range(23 * 60 + 15, 21 * 60), "11:15 PM")
    }

    // MARK: On a suggested stop

    func testSettingChangingAndClearing() {
        var s = stop(at(5, 23, 20))
        XCTAssertNil(s.leftMinutes())
        s.setLeft(90)
        XCTAssertEqual(s.leftAt, at(6, 1, 30))
        XCTAssertEqual(s.leftMinutes(), 90)
        s.setLeft(22 * 60)
        XCTAssertEqual(s.leftMinutes(), 90, "before it started: nothing changes")
        s.setClock(2 * 60, nightDate: "2026-12-05")
        XCTAssertNil(s.leftMinutes(), "moved past its end")
        s.setClock(0, nightDate: "2026-12-05")
        XCTAssertEqual(s.leftMinutes(), 90)
        s.setLeft(nil)
        XCTAssertNil(s.leftAt)
        var brunch = stop(at(6, 12), nextDay: true)
        brunch.setLeft(13 * 60)
        XCTAssertNil(brunch.leftMinutes(), "its place on the night isn't its real time")
    }

    private func suggested(_ photos: [Date], events: [ImportEvent] = []) -> [SuggestedStop] {
        let taken = photos.enumerated().map {
            ImportPhoto(id: "p\($0.offset)", takenAt: $0.element, latitude: 40.7288, longitude: -74.0018, accuracy: 10)
        }
        return suggestNights(photos: taken, events: events, excludedDates: [], now: at(12, 12), timeZone: newYork)
            .first?.stops ?? []
    }

    func testTheLastPhotoSaysWhenItEnded() throws {
        let found = try XCTUnwrap(suggested([at(5, 23), at(6, 0, 10), at(6, 1, 28)]).last)
        XCTAssertEqual(matchStop(found, candidates: [dante])?.leftMinutes(), 90)
    }

    /// Lore reads a short plan as two hours when it looks for photos. That isn't when anyone left.
    func testTheCalendarsOwnEnd() throws {
        func plan(_ end: Date) -> ImportEvent {
            ImportEvent(id: "e", title: "Drinks", startsAt: at(5, 21), endsAt: end,
                        location: "Dante, New York, NY", latitude: 40.7288, longitude: -74.0018)
        }
        let hour = try XCTUnwrap(suggested([], events: [plan(at(5, 22))]).last)
        XCTAssertEqual(matchStop(hour, candidates: [dante])?.leftMinutes(), 22 * 60)
        let none = try XCTUnwrap(suggested([], events: [plan(at(5, 21))]).last)
        XCTAssertNil(matchStop(none, candidates: [dante])?.leftAt, "a plan with no length")
    }

    // MARK: Where it shows

    func testTheNightPage() {
        let meta = nightStopMeta(timeMinutes: 23 * 60 + 15, leftMinutes: 90, category: .club, subtype: nil, area: nil)
        XCTAssertTrue(meta.hasPrefix("11:15 PM to 1:30 AM"))
        let one = NightDetails.rows(date: "2026-12-05", stops: [
            NightDetailStop(name: "Smalls", area: nil, timeMinutes: 23 * 60 + 15, highlight: false, leftMinutes: 90)])
        XCTAssertEqual(one.first { $0.kind == .wrappedAt }?.answer, "1:30 AM")
        let rows = NightSkyV4Stops.rows(places: [
            (name: "Dante", minutes: 21 * 60, highlight: false, area: nil, subtype: nil),
            (name: "Smalls", minutes: 23 * 60 + 15, highlight: false, area: nil, subtype: nil)], lastLeft: 90)
        XCTAssertEqual(rows.map(\.time), ["9 PM", "11:15 PM to 1:30 AM"])
    }

    // MARK: Kept on the phone

    /// A night waiting to be sent, and one saved by an older Lore, which has no end.
    func testItIsKeptWithTheNight() throws {
        let v = Venue(id: "v", name: "Smalls", category: .club, eveningId: "n", timeMinutes: 23 * 60, leftMinutes: 90)
        XCTAssertEqual(try JSONDecoder().decode(Venue.self, from: JSONEncoder().encode(v)).leftMinutes, 90)
        let old = #"{"id":"v","name":"Smalls","category":"Club","eveningId":"n","timeMinutes":1380}"#
        XCTAssertNil(try JSONDecoder().decode(Venue.self, from: Data(old.utf8)).leftMinutes)
    }

    /// A server that doesn't keep ends isn't another phone that took it off. Another time is a change.
    func testAnotherPhonesEnd() {
        func night(_ left: Int?) -> NightEditSnapshot {
            NightEditSnapshot(title: "Friday", person: "", date: "2026-12-05", stops: [
                .init(id: "v", name: "Smalls", category: "Club", timeMinutes: 23 * 60, leftMinutes: left)])
        }
        XCTAssertEqual(EditConflict.decide(base: night(60), sent: [], mine: night(90), server: night(nil)), .send)
        XCTAssertEqual(EditConflict.decide(base: night(60), sent: [], mine: night(90), server: night(60)), .send)
        XCTAssertEqual(EditConflict.decide(base: night(60), sent: [], mine: night(90), server: night(120)), .hold)
    }
}
