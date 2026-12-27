import XCTest
import LoreCore
@testable import LoreApp

/// Deepvision in the app: every hint the phone has about a stop reaches the one scorer, from both
/// callers ("Add past nights" and the morning draft). Made-up visits, photos, events and answers:
/// no photo library, no calendar, no Core Motion and no network.
@MainActor
final class DeepvisionAppTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// Two bars 33 m apart. The phone was at the first.
    private let nearest = ImportPlace(name: "Corner Tap", category: .drinks, latitude: 40.7288, longitude: -74.0018)
    private let nextDoor = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7291, longitude: -74.0018)
    /// A few blocks away, where the cab stopped at a light.
    private let onTheWay = ImportPlace(name: "Taxi Stand Grill", category: .dinner, latitude: 40.7350, longitude: -74.0000)

    // MARK: Flags

    /// Both are on (Ben, Dec 19). A night that hasn't started has nothing to read, so Core Motion
    /// isn't asked: the reader gives up before it would make iOS show the Motion & Fitness ask.
    func testTheCrowdAndMotionHintsShipTurnedOn() async {
        XCTAssertTrue(LaunchFlags.deepvisionCrowd)
        XCTAssertTrue(LaunchFlags.deepvisionMotion)
        let window = DateInterval(start: at(12, 17), end: at(13, 7))
        let samples = await MotionActivityReader.samples(in: window, now: window.start)
        XCTAssertEqual(samples, [], "Core Motion isn't asked about a night that hasn't started")
    }

    // MARK: The morning draft

    private func sources(visits: [DraftVisit]? = nil) -> FixtureNightDraftSources {
        let stay = DraftVisit(arrival: at(12, 22), departure: at(13, 0, 30), latitude: nearest.latitude,
                              longitude: nearest.longitude)
        return FixtureNightDraftSources(
            visits: visits ?? [stay],
            photos: [DraftPhoto(id: "p", takenAt: at(12, 23), latitude: nil, longitude: nil)],
            places: [nearest, nextDoor, onTheWay].map { DraftPlaceCandidate(known: KnownPlace($0)) })
    }

    private func draft(_ sources: FixtureNightDraftSources) async -> AutoDraftModel {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        let now = at(13, 10)
        let m = AutoDraftModel(nightDate: "2026-12-12", sources: sources, calendar: calendar, now: { now })
        await m.build()
        return m
    }

    func testWithNoHintsTheDraftPicksTheNearestPlace() async {
        let plain = await draft(sources())
        XCTAssertEqual(plain.stops.map(\.name), ["Corner Tap"])
    }

    /// The event has no location, only a title, so it's no stop of its own. It's still a plan, and
    /// the phone was next door at the time.
    func testABookingNamedOnlyInItsTitleNamesTheDraftStop() async {
        let s = sources()
        s.eventList = [ImportEvent(id: "e", title: "Resy: Dante", startsAt: at(12, 22), endsAt: at(12, 23, 30),
                                   location: "")]
        let m = await draft(s)
        XCTAssertEqual(m.stops.map(\.name), ["Dante"])
        XCTAssertEqual(m.stops.first?.isSure, true)
    }

    func testABookingAtAnotherTimeChangesNothing() async {
        let s = sources()
        s.eventList = [ImportEvent(id: "e", title: "Resy: Dante", startsAt: at(12, 18), endsAt: at(12, 19), location: "")]
        let m = await draft(s)
        XCTAssertEqual(m.stops.map(\.name), ["Corner Tap"])
    }

    /// One question for the whole night, and the answer reaches the guess.
    func testTheCrowdIsAskedOnceForTheNightAndItsAnswerNamesTheStop() async {
        let s = sources()
        s.crowdAnswers = ["0": DeepvisionCrowd(consensus: VenueConsensus(name: "Dante", people: 2, confident: true,
                                                                         weight: 4))]
        let m = await draft(s)
        XCTAssertEqual(m.stops.map(\.name), ["Dante"])
        XCTAssertEqual(s.crowdQueries.count, 1)
        XCTAssertEqual(s.crowdQueries.first?.stops.map(\.key), ["0"])
        XCTAssertEqual(s.crowdQueries.first?.stops.first?.nightDate, "2026-12-12")
    }

    func testAnAnswerForAnotherStopChangesNothing() async {
        let s = sources()
        s.crowdAnswers = ["7": DeepvisionCrowd(consensus: VenueConsensus(name: "Dante", people: 2, confident: true,
                                                                         weight: 4))]
        let m = await draft(s)
        XCTAssertEqual(m.stops.map(\.name), ["Corner Tap"])
    }

    /// Twenty minutes at a red light a few blocks away, then the bar. With the phone's own record
    /// of riding, the first isn't offered as a stop.
    func testAVisitThePhoneRodeThroughIsNotDrafted() async {
        let ride = DraftVisit(arrival: at(12, 21), departure: at(12, 21, 20), latitude: onTheWay.latitude,
                              longitude: onTheWay.longitude)
        let stay = DraftVisit(arrival: at(12, 22), departure: at(13, 0, 30), latitude: nextDoor.latitude,
                              longitude: nextDoor.longitude)
        let plain = await draft(sources(visits: [ride, stay]))
        XCTAssertEqual(plain.stops.count, 2, "with nothing to go by, both visits are offered")

        let s = sources(visits: [ride, stay])
        s.motionSamples = [MotionSample(startsAt: at(12, 20, 58), kind: .automotive),
                           MotionSample(startsAt: at(12, 21, 21), kind: .walking),
                           MotionSample(startsAt: at(12, 21, 58), kind: .stationary),
                           MotionSample(startsAt: at(13, 0, 31), kind: .walking)]
        let m = await draft(s)
        XCTAssertEqual(m.stops.map(\.name), ["Dante"])
    }

    // MARK: Add past nights

    private struct Photos: ImportPhotoReading {
        let found: [ImportPhoto]
        var access: ImportAccess { .allowed }
        func requestAccess() async -> ImportAccess { .allowed }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] { found }
    }
    private struct Events: ImportEventReading {
        let found: [ImportEvent]
        var access: ImportAccess { .allowed }
        func requestAccess() async -> ImportAccess { .allowed }
        func events(from start: Date, to end: Date) async -> [ImportEvent] { found }
    }
    private struct Places: ImportPlaceSearching {
        let all: [ImportPlace]
        func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] { all }
        func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] { all }
    }
    /// What the server was asked, kept for the test to read.
    private final class Asked {
        var queries: [DeepvisionCrowdQuery] = []
    }
    private struct NoCard: Error {}

    private func card(events: [ImportEvent] = [], crowd: [String: DeepvisionCrowd]? = nil,
                      asked: Asked? = nil) async throws -> ImportCard {
        let suite = "DeepvisionAppTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let taken = (0..<3).map { ImportPhoto(id: "p\($0)", takenAt: at(5, 21, $0 * 15), latitude: nearest.latitude,
                                              longitude: nearest.longitude, accuracy: 10) }
        let now = at(20, 12)
        let m = NightImportModel(calendar: Events(found: events), photos: Photos(found: taken),
                                 places: Places(all: [nearest, nextDoor]),
                                 skipped: SkippedNightStore(defaults: defaults, userId: { "user-a" }),
                                 now: { now }, timeZone: newYork)
        if let crowd {
            m.crowd = { query in
                asked?.queries.append(query)
                // Whatever the stop's id, the answer is for it.
                var answers: [String: DeepvisionCrowd] = [:]
                for stop in query.stops {
                    answers[stop.key] = crowd["*"]
                }
                return answers
            }
        }
        await m.scan()
        guard case .card(let card) = m.phase else {
            XCTFail("no card, the phase is \(m.phase)")
            throw NoCard()
        }
        return card
    }

    func testWithNoHintsAPastNightPicksTheNearestPlace() async throws {
        let plain = try await card()
        XCTAssertEqual(plain.stops.map(\.place.name), ["Corner Tap"])
    }

    /// The scanned calendar reaches the guess: a booking with no location is no stop of its own,
    /// but it names the stop the photos were taken at.
    func testABookingNamedOnlyInItsTitleNamesAPastStop() async throws {
        let booking = ImportEvent(id: "e", title: "Dinner at Dante", startsAt: at(5, 21), endsAt: at(5, 23), location: "")
        let booked = try await card(events: [booking])
        XCTAssertEqual(booked.stops.map(\.place.name), ["Dante"])
        XCTAssertEqual(booked.stops.first?.alternatives, [nearest])
    }

    func testTheCrowdIsNotAskedUnlessTheModelIsGivenAWay() async throws {
        // No `crowd` set: nothing about the night leaves the phone before it's kept.
        let plain = try await card()
        XCTAssertEqual(plain.stops.map(\.place.name), ["Corner Tap"])
    }

    func testFriendsWhoLoggedThePlaceNextDoorNameAPastStop() async throws {
        let asked = Asked()
        let answer = DeepvisionCrowd(consensus: VenueConsensus(name: "Dante", people: 2, confident: true, weight: 4))
        let pooled = try await card(crowd: ["*": answer], asked: asked)
        XCTAssertEqual(pooled.stops.map(\.place.name), ["Dante"])
        XCTAssertEqual(asked.queries.count, 1, "one question for the whole night")
        XCTAssertEqual(asked.queries.first?.stops.count, 1)
        XCTAssertEqual(asked.queries.first?.stops.first?.nightDate, "2026-12-05")
    }
}
