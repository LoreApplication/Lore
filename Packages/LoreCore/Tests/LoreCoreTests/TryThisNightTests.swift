import XCTest
@testable import LoreCore

/// "Try this night": the prefilled line by day and time, the night link, when the ••• offers it,
/// and the route preview's stops and map strip.
final class TryThisNightTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        // A Monday-first calendar must not move Thursday to Saturday.
        c.firstWeekday = 2
        return c
    }()

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: The line

    func testThursdayToSaturdayFromThreePMIsTonight() {
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 10, 15), calendar: calendar), "this, tonight? 👀") // Thu 3 PM
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 11, 21), calendar: calendar), "this, tonight? 👀") // Fri 9 PM
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 12, 23, 59), calendar: calendar), "this, tonight? 👀") // Sat
    }

    func testOtherTimesAreThisWeekend() {
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 10, 14, 59), calendar: calendar), "this, this weekend? 👀") // Thu before 3
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 12, 10), calendar: calendar), "this, this weekend? 👀") // Sat morning
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 13, 1), calendar: calendar), "this, this weekend? 👀") // Sun 1 AM
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 13, 20), calendar: calendar), "this, this weekend? 👀") // Sun night
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 8, 19), calendar: calendar), "this, this weekend? 👀") // Tue night
    }

    func testDecemberTwentyNinthToThirtyFirstIsNYE() {
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 29, 9), calendar: calendar), "this, for NYE? 🥂") // Tue morning
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 30, 0), calendar: calendar), "this, for NYE? 🥂")
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 31, 18), calendar: calendar), "this, for NYE? 🥂") // Thu evening
        XCTAssertEqual(TryThisNight.line(at: at(2026, 12, 28, 23), calendar: calendar), "this, this weekend? 👀") // Mon 28th
        XCTAssertEqual(TryThisNight.line(at: at(2027, 1, 1, 20), calendar: calendar), "this, tonight? 👀") // Fri Jan 1
    }

    func testTheLineFollowsTheCalendarsTimeZone() {
        // Friday 4 PM in New York is still Friday 1 PM in Los Angeles.
        var la = calendar
        la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let date = at(2026, 12, 11, 16)
        XCTAssertEqual(TryThisNight.line(at: date, calendar: calendar), TryThisNight.tonightLine)
        XCTAssertEqual(TryThisNight.line(at: date, calendar: la), TryThisNight.weekendLine)
    }

    // MARK: The link

    func testLinkIsTheInvitePageWithTheNight() {
        XCTAssertEqual(TryThisNight.link(nightId: "ABCDEF00-0000-4000-8000-000000000001"),
                       "https://loreapplication.github.io/Lore/invite.html?night=abcdef00-0000-4000-8000-000000000001")
        XCTAssertTrue(TryThisNight.link(nightId: "x").hasPrefix(Invite.baseURL))
        // An invite link with a night carries no invite code.
        XCTAssertNil(Invite.code(from: URL(string: TryThisNight.link(nightId: "n1"))!))
    }

    // MARK: When it's offered

    func testOfferedOnFriendsNightsAndYourPublicOnes() {
        XCTAssertTrue(TryThisNight.isOffered(isServerNight: true, stopCount: 2, isOwnNight: false, ownNightIsPrivate: nil))
        XCTAssertTrue(TryThisNight.isOffered(isServerNight: true, stopCount: 1, isOwnNight: true, ownNightIsPrivate: false))
    }

    func testHiddenOnYourPrivateNightOrWhenUnknown() {
        XCTAssertFalse(TryThisNight.isOffered(isServerNight: true, stopCount: 2, isOwnNight: true, ownNightIsPrivate: true))
        XCTAssertFalse(TryThisNight.isOffered(isServerNight: true, stopCount: 2, isOwnNight: true, ownNightIsPrivate: nil))
    }

    func testHiddenWithoutAServerNightOrStops() {
        XCTAssertFalse(TryThisNight.isOffered(isServerNight: false, stopCount: 2, isOwnNight: false, ownNightIsPrivate: nil))
        XCTAssertFalse(TryThisNight.isOffered(isServerNight: true, stopCount: 0, isOwnNight: false, ownNightIsPrivate: nil))
    }

    // MARK: Route preview

    func testStopsKeepOrderWithTimes() {
        let stops = TryThisNight.stops(names: ["Dante", "  ", "Bar Lucia"], minutes: [20 * 60, nil, 22 * 60 + 30],
                                       coordinates: [nil, nil, nil])
        XCTAssertEqual(stops.map(\.name), ["Dante", "Bar Lucia"])
        XCTAssertEqual(stops.map(\.time), ["8 PM", "10:30 PM"])
        // No places: spaced evenly along the middle (the blank stop kept its slot).
        XCTAssertEqual(stops.map { $0.point?.y }, [0.5, 0.5])
        XCTAssertEqual(stops[0].point?.x ?? -1, 0.12, accuracy: 1e-9)
        XCTAssertEqual(stops[1].point?.x ?? -1, 0.88, accuracy: 1e-9)
    }

    func testOneStopSitsInTheMiddle() {
        XCTAssertEqual(TryThisNight.stripPoints([nil]), [TryThisNight.StripPoint(x: 0.5, y: 0.5)])
        XCTAssertEqual(TryThisNight.stripPoints([(lat: 40.7, lng: -74.0)]), [TryThisNight.StripPoint(x: 0.5, y: 0.5)])
    }

    func testPlacedStopsKeepTheirShapeInsideTheStrip() {
        // West to east along one street: across the strip, level.
        let level = TryThisNight.stripPoints([(lat: 40.73, lng: -74.00), (lat: 40.73, lng: -73.98)])
        XCTAssertEqual(level[0]?.x ?? -1, 0.12, accuracy: 1e-9)
        XCTAssertEqual(level[1]?.x ?? -1, 0.88, accuracy: 1e-9)
        XCTAssertEqual(level[0]?.y ?? -1, 0.5, accuracy: 1e-9)
        // South to north: up the strip (north is up), centred across.
        let tall = TryThisNight.stripPoints([(lat: 40.72, lng: -74.0), (lat: 40.74, lng: -74.0)])
        XCTAssertEqual(tall[0]?.y ?? -1, 0.88, accuracy: 1e-9)
        XCTAssertEqual(tall[1]?.y ?? -1, 0.12, accuracy: 1e-9)
        XCTAssertEqual(tall[0]?.x ?? -1, 0.5, accuracy: 1e-9)
        // A stop with no place is left off the strip; the rest stay inside it.
        let mixed = TryThisNight.stripPoints([(lat: 40.72, lng: -74.01), nil, (lat: 40.75, lng: -73.97)])
        XCTAssertNil(mixed[1])
        for p in mixed.compactMap({ $0 }) {
            XCTAssertTrue((0...1).contains(p.x) && (0...1).contains(p.y))
        }
    }

    func testSamePlaceTwiceDoesNotDivideByZero() {
        let same = TryThisNight.stripPoints([(lat: 40.7, lng: -74.0), (lat: 40.7, lng: -74.0)])
        XCTAssertEqual(same, [TryThisNight.StripPoint(x: 0.5, y: 0.5), TryThisNight.StripPoint(x: 0.5, y: 0.5)])
    }
}
