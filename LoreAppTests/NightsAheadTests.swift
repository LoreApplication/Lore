import XCTest
import LoreCore
@testable import LoreApp

/// "Rank a few" and Add past nights look up the next two nights while a card is up
/// (`NightImportModel.lookAhead`). Fakes only: no photo library, Apple Maps or network.
@MainActor
final class NightsAheadTests: XCTestCase {

    // MARK: Fakes

    /// Two bars wherever it's asked, and a note of which night asked: each has a spot of its own.
    @MainActor
    private final class Maps: ImportPlaceSearching {
        private(set) var asked: [Int] = []
        var failing: Set<Int> = []
        /// Nights whose answer waits for `release`.
        var held: Set<Int> = []
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] {
            let day = Int(((latitude - 40.7) * 100).rounded())
            asked.append(day)
            if held.contains(day) { await withCheckedContinuation { waiting.append($0) } }
            if failing.contains(day) { throw URLError(.notConnectedToInternet) }
            return [NightsAheadTests.bar(day), NightsAheadTests.sideBar(day)]
        }
        func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] { [] }

        func release() {
            held = []
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    private struct NoCalendar: ImportEventReading {
        var access: ImportAccess { .denied }
        func requestAccess() async -> ImportAccess { .denied }
        func events(from start: Date, to end: Date) async -> [ImportEvent] { [] }
    }

    @MainActor
    private final class Library: ImportPhotoReading {
        nonisolated var access: ImportAccess { .allowed }
        let all: [ImportPhoto]
        private(set) var starts: [Date] = []
        init(_ all: [ImportPhoto]) { self.all = all }
        func requestAccess() async -> ImportAccess { .allowed }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] {
            starts.append(start)
            return all.filter { $0.takenAt >= start && $0.takenAt <= end }
        }
    }

    // MARK: Made-up nights

    private static func bar(_ day: Int) -> ImportPlace {
        ImportPlace(name: "Bar \(day)", category: .drinks, subtype: "Bar", area: nil,
                    latitude: 40.7 + Double(day) * 0.01, longitude: -74)
    }
    /// About 22 m from it.
    private static func sideBar(_ day: Int) -> ImportPlace {
        ImportPlace(name: "Side \(day)", category: .drinks, subtype: "Bar", area: nil,
                    latitude: 40.7002 + Double(day) * 0.01, longitude: -74)
    }

    private let newYork = TimeZone(identifier: "America/New_York")!
    private var suite = ""
    private var defaults: UserDefaults!
    private var user: String? = "user-a"

    override func setUp() {
        super.setUp()
        suite = "NightsAheadTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    /// Three photos on that day's evening, at `spot`'s place (its own unless said).
    private func night(_ day: Int, spot: Int? = nil, year: Int = 2026, month: Int = 12) -> [ImportPhoto] {
        let place = Self.bar(spot ?? day)
        return (0..<3).map {
            ImportPhoto(id: "\(year)-\(month)-\(day)-\($0)", takenAt: at(day, 21, $0 * 15, month: month, year: year),
                        latitude: place.latitude, longitude: place.longitude, accuracy: 10)
        }
    }
    private func model(_ library: Library, _ maps: Maps) -> NightImportModel {
        let now = at(13, 12)
        let m = NightImportModel(calendar: NoCalendar(), photos: library, places: maps,
                                 skipped: SkippedNightStore(defaults: defaults, userId: { [weak self] in self?.user }),
                                 now: { now }, timeZone: newYork)
        m.corrections = PlaceCorrectionStore(defaults: defaults, userId: { "user-a" })
        return m
    }
    private func fiveNights() -> Library { Library([1, 3, 5, 8, 10].flatMap { night($0) }) }

    private func card(_ m: NightImportModel, file: StaticString = #filePath, line: UInt = #line) throws -> ImportCard {
        guard case .card(let card) = m.phase else {
            XCTFail("no card, the phase is \(m.phase)", file: file, line: line)
            throw URLError(.unknown)
        }
        return card
    }
    /// Lets the lookups behind the card run until `done`.
    private func wait(until done: () -> Bool) async throws {
        await Until.eventually(done)
        XCTAssertTrue(done())
    }

    // MARK: Ahead

    func testTheNextTwoNightsAreReadyAndNoMore() async throws {
        let maps = Maps()
        let m = model(fiveNights(), maps)
        await m.scan()
        XCTAssertEqual(maps.asked.first, 10, "the card's own lookup comes first")
        await m.settleAhead()
        XCTAssertEqual(maps.asked, [10, 8, 5], "two ahead at most, in order")
        var shown = [try card(m).date]
        await m.skip()
        XCTAssertEqual(maps.asked.filter { $0 == 8 }.count, 1, "it was there already")
        await m.settleAhead()
        XCTAssertEqual(maps.asked, [10, 8, 5, 3])
        while case .card(let card) = m.phase {
            shown.append(card.date)
            XCTAssertEqual(card.stops.map(\.place.name), ["Bar \(Int(card.date.suffix(2))!)"])
            await m.skip()
        }
        XCTAssertEqual(shown, ["2026-12-10", "2026-12-08", "2026-12-05", "2026-12-03", "2026-12-01"])
        XCTAssertEqual(maps.asked, [10, 8, 5, 3, 1], "each night once")
    }

    func testANightStillBeingLookedUpIsWaitedForNotAskedAgain() async throws {
        let maps = Maps()
        maps.held = [8]
        let m = model(fiveNights(), maps)
        await m.scan()
        try await wait { maps.asked.contains(8) }
        let moving = Task { await m.skip() }
        try await wait { m.phase == .working }
        // And time for it to ask again, which it shouldn't.
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(m.phase, .working)
        XCTAssertEqual(maps.asked, [10, 8], "one at a time")
        maps.release()
        await moving.value
        XCTAssertEqual(try card(m).date, "2026-12-08")
        XCTAssertEqual(maps.asked.filter { $0 == 8 }.count, 1)
    }

    func testAPlacePickedByHandMakesTheNextGuessThereAgain() async throws {
        let maps = Maps()
        let m = model(Library(night(8, spot: 10) + night(10)), maps)
        await m.scan()
        await m.settleAhead()
        XCTAssertEqual(maps.asked, [10, 10])
        let stop = try card(m).stops[0]
        XCTAssertEqual(stop.place.name, "Bar 10")
        m.change(stop.id, to: Self.sideBar(10))
        await m.kept()
        XCTAssertEqual(try card(m).stops.map(\.place.name), ["Side 10"], "as it would be with nothing looked up ahead")
        XCTAssertEqual(maps.asked, [10, 10, 10])
    }

    func testAPlacePickedSomewhereElseChangesNothing() async throws {
        let maps = Maps()
        let m = model(Library(night(8) + night(10)), maps)
        await m.scan()
        await m.settleAhead()
        m.change(try card(m).stops[0].id, to: Self.sideBar(10))
        await m.kept()
        XCTAssertEqual(try card(m).stops.map(\.place.name), ["Bar 8"])
        XCTAssertEqual(maps.asked, [10, 8])
    }

    func testANightLoggedSinceIsPassedOver() async throws {
        let maps = Maps()
        let m = model(fiveNights(), maps)
        var logged: Set<String> = []
        m.loggedDates = { logged }
        await m.scan()
        await m.settleAhead()
        logged = ["2026-12-08"]
        await m.skip()
        XCTAssertEqual(try card(m).date, "2026-12-05")
    }

    func testAFailedLookupIsSilentAndTriedAgainAtItsTurn() async throws {
        let maps = Maps()
        maps.failing = [8]
        let m = model(fiveNights(), maps)
        await m.scan()
        await m.settleAhead()
        XCTAssertEqual(try card(m).date, "2026-12-10", "nothing shows")
        XCTAssertEqual(maps.asked, [10, 8, 5], "and it isn't asked over and over")
        maps.failing = []
        await m.skip()
        XCTAssertEqual(try card(m).date, "2026-12-08")
        XCTAssertEqual(maps.asked.filter { $0 == 8 }.count, 2)
    }

    // MARK: Stopping

    func testClosingTheScreenStopsLookingAhead() async throws {
        let maps = Maps()
        maps.held = [8]
        let m = model(fiveNights(), maps)
        await m.scan()
        try await wait { maps.asked.contains(8) }
        m.closed()
        maps.release()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(maps.asked, [10, 8])
    }

    func testSigningOutStopsLookingAhead() async throws {
        let maps = Maps()
        maps.held = [8]
        let m = model(fiveNights(), maps)
        await m.scan()
        try await wait { maps.asked.contains(8) }
        user = nil
        maps.release()
        await m.settleAhead()
        XCTAssertEqual(maps.asked, [10, 8])
    }

    // MARK: "Rank a few"

    /// It read two years of photos before the first card, though the nights were known already.
    func testRankAFewReadsOnlyAsFarBackAsTheNightsAlreadyFound() async throws {
        let library = Library(night(8) + night(10) + night(7, year: 2025, month: 6))
        let m = model(library, Maps())
        await m.scan(since: "2026-12-08")
        XCTAssertEqual(library.starts, [at(12, 12, month: 9)], "as far as first run looked, and a day")
        var shown: [String] = []
        while case .card(let card) = m.phase {
            shown.append(card.date)
            await m.kept()
        }
        XCTAssertEqual(shown, ["2026-12-10", "2026-12-08", "2025-06-07"], "then the rest, and no night twice")
        XCTAssertEqual(library.starts.count, 2)
        XCTAssertEqual(m.notSuggested(of: ["2026-12-10", "2026-12-04"]), ["2026-12-04"], "not a night by the photos")
        XCTAssertEqual(m.phase, .done)
    }

    // MARK: One photo at a bar

    func testOneEveningPhotoIsANightOnlyAtAVenue() async throws {
        let one = ImportPhoto(id: "one", takenAt: at(10, 19), latitude: Self.bar(10).latitude,
                              longitude: Self.bar(10).longitude, accuracy: 10)
        let m = model(Library([one]), Maps())
        m.venues = { _ in true }
        await m.scan()
        XCTAssertEqual(try card(m).date, "2026-12-10")

        let home = model(Library([one]), Maps())
        home.venues = { _ in false }
        await home.scan(since: "2026-12-10", known: ["2026-12-10"])
        XCTAssertEqual(home.phase, .done)
        XCTAssertEqual(home.notSuggested(of: ["2026-12-10"]), ["2026-12-10"])

        let offline = model(Library([one]), Maps())
        offline.venues = { _ in nil }
        await offline.scan(since: "2026-12-10", known: ["2026-12-10"])
        XCTAssertEqual(try card(offline).date, "2026-12-10", "being offline takes no night away")
    }
}
