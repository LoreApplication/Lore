import XCTest
import LoreCore
@testable import LoreApp

/// Signs in a stop's photos: how much is read (`PhotoTextReader`), and what the words do in "Add
/// past nights" and the morning draft. Made-up words: no photo library and no Vision.
@MainActor
final class PhotoTextReaderTests: XCTestCase {
    // MARK: The bounds

    /// Photo ids read, from the reader's thread.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [String] = []
        private var onMain = false
        func add(_ id: String) {
            lock.lock(); defer { lock.unlock() }
            all.append(id)
            onMain = onMain || Thread.isMainThread
        }
        var ids: [String] { lock.lock(); defer { lock.unlock() }; return all }
        var ranOnMain: Bool { lock.lock(); defer { lock.unlock() }; return onMain }
    }

    func testOnlyThreePhotosOfAStopAreReadOffTheMainThread() async {
        let log = Log()
        let reader = PhotoTextReader(budget: 30) { id, _ in
            log.add(id)
            return id == "p0" ? [] : [id]
        }
        let text = await reader.text(in: (0..<9).map { "p\($0)" })
        XCTAssertEqual(log.ids, ["p0", "p4", "p8"], "the first, the last and one between")
        XCTAssertEqual(text, [["p4"], ["p8"]], "a photo without words is left out")
        XCTAssertFalse(log.ranOnMain)
    }

    func testNoPhotosReadsNothing() async {
        let log = Log()
        let text = await PhotoTextReader(budget: 30) { id, _ in log.add(id); return [id] }.text(in: [])
        XCTAssertEqual(text, [])
        XCTAssertEqual(log.ids, [])
    }

    /// The second photo never finishes by itself: the stop still gets its answer, with the first.
    func testAStopGivesUpWhenItsTimeIsUp() async {
        let log = Log()
        let reader = PhotoTextReader(budget: 1) { id, job in
            log.add(id)
            guard id == "slow" else { return [id] }
            while !job.isStopped { usleep(5_000) }
            return ["too late"]
        }
        let text = await reader.text(in: ["fast", "slow", "never"])
        XCTAssertEqual(text, [["fast"]])
        // The reader's thread is free again, and went no further.
        let next = await PhotoTextReader(budget: 30) { id, _ in [id] }.text(in: ["next"])
        XCTAssertEqual(next, [["next"]])
        XCTAssertEqual(log.ids, ["fast", "slow"])
    }

    func testAPhotoThatIsGoneReadsAsNothing() {
        XCTAssertEqual(PhotoTextReader.readPhoto("no-such-photo", job: PhotoTextJob()), [])
    }

    // MARK: Add past nights

    private struct Words: PhotoTextReading {
        let byPhoto: [String: [String]]
        func text(in photoIds: [String]) async -> [[String]] { photoIds.compactMap { byPhoto[$0] } }
    }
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
    private struct Places: ImportPlaceSearching {
        let all: [ImportPlace]
        func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] { all }
        func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] { all }
    }

    private let newYork = TimeZone(identifier: "America/New_York")!
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private let nearest = ImportPlace(name: "Corner Tap", category: .drinks, latitude: 40.7288, longitude: -74.0018)
    /// About 33 m north.
    private let nextDoor = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7291, longitude: -74.0018)

    private struct NoCard: Error {}

    private func card(reading words: PhotoTextReading?) async throws -> ImportCard {
        let suite = "PhotoTextReaderTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let taken = (0..<3).map { ImportPhoto(id: "p\($0)", takenAt: at(5, 21, $0 * 5), latitude: nearest.latitude,
                                              longitude: nearest.longitude, accuracy: 10) }
        let now = at(20, 12)
        let m = NightImportModel(calendar: NoCalendar(), photos: Photos(found: taken),
                                 places: Places(all: [nearest, nextDoor]),
                                 skipped: SkippedNightStore(defaults: defaults, userId: { "user-a" }),
                                 now: { now }, timeZone: newYork)
        m.photoText = words
        await m.scan()
        guard case .card(let card) = m.phase else {
            XCTFail("no card, the phase is \(m.phase)")
            throw NoCard()
        }
        return card
    }

    func testASignNamesThePlaceOnAPastNight() async throws {
        let plain = try await card(reading: nil)
        XCTAssertEqual(plain.stops.map(\.place.name), ["Corner Tap"])
        let signed = try await card(reading: Words(byPhoto: ["p1": ["DANTE", "West Village"]]))
        XCTAssertEqual(signed.stops.map(\.place.name), ["Dante"])
        XCTAssertEqual(signed.stops[0].alternatives, [nearest])
        let wordless = try await card(reading: Words(byPhoto: [:]))
        XCTAssertEqual(wordless.stops, plain.stops, "no words, no change")
    }

    // MARK: The morning draft

    private func draftedPlace(_ words: [String: [String]]) async -> [String] {
        let sources = FixtureNightDraftSources(
            visits: [DraftVisit(arrival: at(12, 22), departure: at(13, 0, 30), latitude: nearest.latitude,
                                longitude: nearest.longitude)],
            photos: [DraftPhoto(id: "p", takenAt: at(12, 23), latitude: nil, longitude: nil)],
            places: [nearest, nextDoor].map { DraftPlaceCandidate(known: KnownPlace($0)) })
        sources.photoTexts = words
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        let now = at(13, 10)
        let m = AutoDraftModel(nightDate: "2026-12-12", sources: sources, calendar: calendar, now: { now })
        await m.build()
        return m.stops.map(\.name)
    }

    func testASignNamesThePlaceOnTheMorningDraft() async {
        let plain = await draftedPlace([:])
        XCTAssertEqual(plain, ["Corner Tap"])
        let signed = await draftedPlace(["p": ["Dante NYC"]])
        XCTAssertEqual(signed, ["Dante"])
    }
}
