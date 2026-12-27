import XCTest
import LoreCore
@testable import LoreApp

/// The photo flows learn from a fixed guess (`PlaceCorrectionStore`) and prefer your logged
/// places: "Add past nights" (`NightImportModel`) and the morning draft (`AutoDraftModel`). Fakes
/// only: no photo library, no Apple Maps, and a throwaway UserDefaults suite per test.
@MainActor
final class PhotoGuessLearningTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "PhotoGuessLearningTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func corrections(_ user: String = "user-a") -> PlaceCorrectionStore {
        PlaceCorrectionStore(defaults: defaults, userId: { user })
    }

    private let newYork = TimeZone(identifier: "America/New_York")!
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    // MARK: The store

    func testTheStoreKeepsPicksPerAccount() {
        let dante = KnownPlace(name: "Dante", category: .drinks, latitude: 40.7288, longitude: -74.0018)
        corrections().remember(dante, atLatitude: 40.72884, longitude: -74.00181, now: at(6, 11))
        XCTAssertEqual(corrections().all.map(\.place.name), ["Dante"])
        XCTAssertEqual(corrections().all.first?.latitude, 40.7288, "kept rounded, about 11 m")
        XCTAssertEqual(corrections("user-b").all, [], "another account on the phone doesn't see it")
        let party = KnownPlace(name: "House party", category: .other, subtype: PrivatePlace.subtype,
                               latitude: 40.7, longitude: -74.0)
        corrections().remember(party, atLatitude: 40.7, longitude: -74.0)
        XCTAssertEqual(corrections().all.count, 1, "someone's place is never remembered")
        corrections().clear()
        XCTAssertEqual(corrections().all, [])
    }

    // MARK: Add past nights

    private struct Photos: ImportPhotoReading {
        let found: [ImportPhoto]
        var access: ImportAccess { .allowed }
        func requestAccess() async -> ImportAccess { .allowed }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] { found }
    }
    private struct NoCalendar: ImportEventReading {
        var access: ImportAccess { .denied }
        func requestAccess() async -> ImportAccess { .denied }
        func events(from start: Date, to end: Date) async -> [ImportEvent] { [] }
    }
    private final class Places: ImportPlaceSearching {
        let all: [ImportPlace]
        private(set) var radii: [Double] = []
        init(_ all: [ImportPlace]) { self.all = all }
        func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] { all }
        func places(nearLatitude latitude: Double, longitude: Double, radius: Double) async throws -> [ImportPlace] {
            radii.append(radius)
            return all
        }
        func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] { all }
    }

    private let dante = ImportPlace(name: "Dante", category: .drinks, subtype: "Bar", area: "New York, NY",
                                    latitude: 40.7288, longitude: -74.0018)
    /// About 33 m from Dante.
    private let reggio = ImportPlace(name: "Caffe Reggio", category: .dinner, subtype: "Restaurant",
                                     area: "New York, NY", latitude: 40.7291, longitude: -74.0018)

    private func photos(_ day: Int, _ hour: Int, accuracy: Double) -> [ImportPhoto] {
        (0..<3).map { ImportPhoto(id: "\(day)-\(hour)-\($0)", takenAt: at(day, hour, $0 * 15),
                                  latitude: dante.latitude, longitude: dante.longitude, accuracy: accuracy) }
    }

    private func importer(_ taken: [ImportPhoto], places: Places, store: PlaceCorrectionStore?) -> NightImportModel {
        let now = at(20, 12)
        let m = NightImportModel(calendar: NoCalendar(), photos: Photos(found: taken), places: places,
                                 skipped: SkippedNightStore(defaults: defaults, userId: { "user-a" }),
                                 now: { now }, timeZone: newYork)
        m.corrections = store
        return m
    }

    private struct NoCard: Error {}

    private func card(_ m: NightImportModel, file: StaticString = #filePath, line: UInt = #line) throws -> ImportCard {
        guard case .card(let card) = m.phase else {
            XCTFail("no card, the phase is \(m.phase)", file: file, line: line)
            throw NoCard()
        }
        return card
    }

    func testAPlaceChangedOnOneNightIsTheGuessTheNextTime() async throws {
        let first = importer(photos(5, 21, accuracy: 10), places: Places([dante, reggio]), store: corrections())
        await first.scan()
        let saturday = try card(first)
        XCTAssertEqual(saturday.stops.map(\.place.name), ["Dante"])
        first.change(saturday.stops[0].id, to: reggio)
        XCTAssertEqual(corrections().all.map(\.place.name), ["Caffe Reggio"])

        // Another night with photos at the same spot: Lore remembers.
        let next = importer(photos(12, 21, accuracy: 10), places: Places([dante, reggio]), store: corrections())
        await next.scan()
        let later = try card(next)
        XCTAssertEqual(later.stops.map(\.place.name), ["Caffe Reggio"])
        XCTAssertEqual(later.stops[0].alternatives.first, dante)

        // Nothing is remembered without a store (as in other tests).
        let forgetful = importer(photos(12, 21, accuracy: 10), places: Places([dante, reggio]), store: nil)
        await forgetful.scan()
        XCTAssertEqual(try card(forgetful).stops.map(\.place.name), ["Dante"])
    }

    func testYourLoggedPlacesWinWhenThePhotosAreVague() async throws {
        let maps = Places([dante, reggio])
        let m = importer(photos(5, 21, accuracy: 65), places: maps, store: nil)
        m.loggedPlaces = { [KnownPlace(name: "Caffe Reggio", category: .dinner, latitude: 40.7291, longitude: -74.0018)] }
        await m.scan()
        XCTAssertEqual(try card(m).stops.map(\.place.name), ["Caffe Reggio"])
        XCTAssertEqual(maps.radii.count, 1)
        XCTAssertEqual(maps.radii.first ?? 0, photoStopRadius(accuracy: 65), accuracy: 0.01,
                       "a vague photo stop asks Apple Maps further out")
        XCTAssertGreaterThan(maps.radii.first ?? 0, NightImportConfig.standard.maxPlaceMeters)

        let without = importer(photos(5, 21, accuracy: 65), places: Places([dante, reggio]), store: nil)
        await without.scan()
        XCTAssertEqual(try card(without).stops.map(\.place.name), ["Dante"])
    }

    // MARK: The morning draft

    private let leBain = (lat: 40.7410, lon: -74.0080)

    private func draftSources() -> FixtureNightDraftSources {
        let calendar = storedDayCalendar(timeZone: newYork)
        func t(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: mi))!
        }
        return FixtureNightDraftSources(
            visits: [DraftVisit(arrival: t(12, 22, 58), departure: t(13, 0, 55), latitude: leBain.lat, longitude: leBain.lon)],
            places: [DraftPlaceCandidate(name: "Le Bain", category: .club, latitude: leBain.lat + 25 / 111_320,
                                         longitude: leBain.lon, area: "New York, NY"),
                     DraftPlaceCandidate(name: "The Standard, High Line", category: .other, latitude: leBain.lat,
                                         longitude: leBain.lon, area: "New York, NY")])
    }

    private func draft(_ sources: FixtureNightDraftSources, store: PlaceCorrectionStore?) -> AutoDraftModel {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        let now = at(13, 10, 42)
        return AutoDraftModel(nightDate: "2026-12-12", sources: sources, calendar: calendar, now: { now },
                              corrections: store)
    }

    func testAChangeOnTheMorningDraftIsTheGuessTheNextMorning() async throws {
        let first = draft(draftSources(), store: corrections())
        await first.build()
        XCTAssertEqual(first.stops.map(\.name), ["Le Bain"])
        let other = try XCTUnwrap(first.stops[0].alternatives.first)
        first.change(first.stops[0].id, to: other)
        XCTAssertEqual(corrections().all.map(\.place.name), ["The Standard, High Line"])

        let next = draft(draftSources(), store: corrections())
        await next.build()
        XCTAssertEqual(next.stops.map(\.name), ["The Standard, High Line"])
        XCTAssertEqual(next.stops.map(\.isSure), [true], "picked here before: not asked again")
        XCTAssertEqual(next.stops[0].alternatives.map(\.name), ["Le Bain"])
    }

    func testSomeonesPlaceOnTheDraftIsNotRemembered() async throws {
        let first = draft(draftSources(), store: corrections())
        await first.build()
        first.makeSomeonesPlace(first.stops[0].id)
        XCTAssertEqual(corrections().all, [], "a friend's home stays off the phone's memory")
    }
}
