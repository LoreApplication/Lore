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

    func testLinkCarriesTheTitleAndStopsAfterTheHash() {
        let link = TryThisNight.link(nightId: "ABCDEF00-0000-4000-8000-000000000001",
                                     title: "Dumplings, then dancing",
                                     stops: ["Dumpling House", "  ", "Corner Bar"])
        XCTAssertEqual(link, "https://loreapplication.github.io/Lore/invite.html?night=abcdef00-0000-4000-8000-000000000001"
                       + "#title=Dumplings%2C%20then%20dancing&stop=Dumpling%20House&stop=Corner%20Bar")
        // The id stays readable by the page's `?night=`, and the route never reaches a server.
        let url = URL(string: link)!
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                       "abcdef00-0000-4000-8000-000000000001")
        XCTAssertNil(Invite.code(from: url))
    }

    func testLinkEncodesEverythingButUnreserved() {
        let link = TryThisNight.link(nightId: "n1", title: "Rock & Roll + more", stops: ["Café #1", "a-b_c.d~e"])
        XCTAssertTrue(link.hasSuffix("#title=Rock%20%26%20Roll%20%2B%20more&stop=Caf%C3%A9%20%231&stop=a-b_c.d~e"), link)
        XCTAssertNotNil(URL(string: link))
    }

    func testLinkWithNoRouteIsThePlainNightLink() {
        XCTAssertEqual(TryThisNight.link(nightId: "N1", title: " ", stops: []), TryThisNight.link(nightId: "n1"))
    }

    // MARK: What it shares

    private let nightId = "7a7a7a7a-0000-4000-8000-000000000001"

    func testMessageIsTitleStopsAndTheQuestion() {
        let message = TryThisNight.message(title: "Rooftop till sunrise",
                                           stops: ["Westlight", "Maison Premiere", "Union Pool"],
                                           nightId: nightId, isPublic: true, at: at(2026, 12, 11, 21),
                                           calendar: calendar, nightPageIsLive: false)
        XCTAssertEqual(message.text, "Rooftop till sunrise: Westlight → Maison Premiere → Union Pool. This, tonight? 👀")
        XCTAssertNil(message.link, "no link until the night page is live")
        XCTAssertEqual(message.combined, message.text)
    }

    func testMessageFollowsTheDay() {
        let weekend = TryThisNight.message(title: "Late jazz", stops: ["Smalls"], nightId: nil, isPublic: true,
                                           at: at(2026, 12, 8, 19), calendar: calendar)
        XCTAssertEqual(weekend.text, "Late jazz: Smalls. This, this weekend? 👀")
        let nye = TryThisNight.message(title: "Late jazz", stops: ["Smalls"], nightId: nil, isPublic: true,
                                       at: at(2026, 12, 30, 12), calendar: calendar)
        XCTAssertEqual(nye.text, "Late jazz: Smalls. This, for NYE? 🥂")
    }

    func testPublicNightGetsTheLinkOnceThePageIsLive() {
        let message = TryThisNight.message(title: "Rooftop till sunrise", stops: ["Westlight", "Union Pool"],
                                           nightId: nightId.uppercased(), isPublic: true, at: at(2026, 12, 11, 21),
                                           calendar: calendar, nightPageIsLive: true)
        XCTAssertEqual(message.link, TryThisNight.link(nightId: nightId, title: "Rooftop till sunrise",
                                                       stops: ["Westlight", "Union Pool"]))
        XCTAssertEqual(message.combined, message.text + "\n" + message.link!)
    }

    func testPrivateNightNeverGetsTheLink() {
        let message = TryThisNight.message(title: "Rooftop till sunrise", stops: ["Westlight"], nightId: nightId,
                                           isPublic: false, at: at(2026, 12, 11, 21), calendar: calendar,
                                           nightPageIsLive: true)
        XCTAssertNil(message.link)
        XCTAssertFalse(message.combined.contains("http"))
    }

    func testNoNightIdNoLink() {
        for id in [nil, "", "  "] as [String?] {
            let message = TryThisNight.message(title: "Pick", stops: ["Smalls"], nightId: id, isPublic: true,
                                               at: at(2026, 12, 11, 21), calendar: calendar, nightPageIsLive: true)
            XCTAssertNil(message.link)
        }
    }

    func testMessageTidiesTitleAndStops() {
        let message = TryThisNight.message(title: "  Rooftop\ntill   sunrise: ", stops: ["  Westlight ", "", "\n", "Union\nPool"],
                                           nightId: nil, isPublic: true, at: at(2026, 12, 11, 21), calendar: calendar)
        XCTAssertEqual(message.text, "Rooftop till sunrise: Westlight → Union Pool. This, tonight? 👀")
    }

    func testMessageWithoutTitleOrStops() {
        let untitled = TryThisNight.message(title: " ", stops: ["Westlight", "Union Pool"], nightId: nil,
                                            isPublic: true, at: at(2026, 12, 11, 21), calendar: calendar)
        XCTAssertEqual(untitled.text, "Westlight → Union Pool. This, tonight? 👀")
        let noStops = TryThisNight.message(title: "Rooftop till sunrise", stops: [], nightId: nil, isPublic: true,
                                           at: at(2026, 12, 11, 21), calendar: calendar)
        XCTAssertEqual(noStops.text, "Rooftop till sunrise. This, tonight? 👀")
    }

    func testPickNoteGoesOnItsOwnLine() {
        let message = TryThisNight.message(title: "Jazz, then a late plate", stops: ["Smalls", "Corner Bistro"],
                                           nightId: nil, isPublic: true, note: "Music around 9, a late plate after 11",
                                           at: at(2026, 12, 11, 21), calendar: calendar)
        XCTAssertEqual(message.text, "Jazz, then a late plate: Smalls → Corner Bistro. This, tonight? 👀\n"
                       + "Music around 9, a late plate after 11")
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
