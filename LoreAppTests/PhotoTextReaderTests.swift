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

    /// Nine photos: four are measured (the first, the last and two between), and the two sharpest
    /// of those are read.
    func testOnlyTheTwoSharpestPhotosOfAStopAreReadOffTheMainThread() async {
        let measured = Log()
        let log = Log()
        let sharp: [String: Double] = ["p0": 1, "p3": 9, "p5": 2, "p8": 5]
        let reader = PhotoTextReader(budget: 30, measure: { id in
            measured.add(id)
            return sharp[id]
        }, read: { id, _ in
            log.add(id)
            return id == "p3" ? [] : [id]
        })
        let text = await reader.text(in: (0..<9).map { "p\($0)" })
        XCTAssertEqual(measured.ids.sorted(), ["p0", "p3", "p5", "p8"], "the first, the last and two between")
        XCTAssertEqual(log.ids.sorted(), ["p3", "p8"], "the two sharpest")
        XCTAssertEqual(text, [["p8"]], "a photo without words is left out")
        XCTAssertFalse(log.ranOnMain)
        XCTAssertFalse(measured.ranOnMain)
    }

    /// With no more photos than are read, there's nothing to choose: none is measured, and the
    /// words come back in the order the photos were taken, whichever finished first.
    func testAStopWithTwoPhotosReadsBothInOrderWithoutMeasuring() async {
        let measured = Log()
        let reader = PhotoTextReader(budget: 30, measure: { id in
            measured.add(id)
            return 1
        }, read: { id, _ in
            if id == "first" { usleep(50_000) }
            return [id]
        })
        let text = await reader.text(in: ["first", "second"])
        XCTAssertEqual(text, [["first"], ["second"]])
        XCTAssertEqual(measured.ids, [])
    }

    /// A photo that can't be measured (gone, or only in iCloud) comes after any that can.
    func testAPhotoThatCannotBeMeasuredIsNotPickedOverOnesThatCan() async {
        let log = Log()
        let scores: [String: Double] = ["a": 3, "c": 7]
        let reader = PhotoTextReader(budget: 30, measure: { id in scores[id] }, read: { id, _ in
            log.add(id)
            return [id]
        })
        let text = await reader.text(in: ["a", "b", "c"])
        XCTAssertEqual(text, [["a"], ["c"]])
        XCTAssertEqual(log.ids.sorted(), ["a", "c"])
    }

    func testNoPhotosReadsNothing() async {
        let log = Log()
        let reader = PhotoTextReader(budget: 30, read: { id, _ in
            log.add(id)
            return [id]
        })
        let text = await reader.text(in: [])
        XCTAssertEqual(text, [])
        XCTAssertEqual(log.ids, [])
    }

    func testAStopIsGivenUnderASecondAndTwoPhotos() {
        XCTAssertLessThanOrEqual(PhotoTextReader().budget, 0.8)
        XCTAssertEqual(PhotoTextReader.maxPhotos, 2)
    }

    /// One photo never finishes by itself: the stop still gets its answer, with the other.
    func testAStopGivesUpWhenItsTimeIsUp() async {
        let log = Log()
        let reader = PhotoTextReader(budget: 1, read: { id, job in
            log.add(id)
            guard id == "slow" else { return [id] }
            while !job.isStopped { usleep(5_000) }
            return ["too late"]
        })
        let text = await reader.text(in: ["fast", "slow"])
        XCTAssertEqual(text, [["fast"]])
        // The reader is free again.
        let next = await PhotoTextReader(budget: 30, read: { id, _ in [id] }).text(in: ["next"])
        XCTAssertEqual(next, [["next"]])
        XCTAssertEqual(log.ids.sorted(), ["fast", "slow"])
    }

    func testAPhotoThatIsGoneReadsAsNothing() {
        XCTAssertEqual(PhotoTextReader.readPhoto("no-such-photo", job: PhotoTextJob()), [])
        XCTAssertNil(PhotoTextReader.sharpness("no-such-photo"))
    }

    // MARK: The closer read

    /// A stop the first guess left unsure: the same one or two photos, read once more, with what
    /// the first read found handed along.
    func testTheCloserReadIsBoundedAndKnowsWhatWasAlreadyRead() async {
        let log = Log()
        let reader = PhotoTextReader(budget: 30, read: { _, _ in ["first"] }, closerBudget: 30,
                                     readCloser: { id, already, _ in
            log.add(id)
            return ["closer \(id)"] + already
        })
        let text = await reader.closerText(in: ["a", "b"], alreadyRead: [["EXIT"], ["BAR"]])
        XCTAssertEqual(text, [["closer a", "EXIT", "BAR"], ["closer b", "EXIT", "BAR"]])
        XCTAssertEqual(log.ids.sorted(), ["a", "b"])
        XCTAssertFalse(log.ranOnMain)
        let none = await reader.closerText(in: [], alreadyRead: [["EXIT"]])
        XCTAssertEqual(none, [])
        XCTAssertLessThanOrEqual(PhotoTextReader().closerBudget, 1.5)
        XCTAssertEqual(PhotoTextReader.closerLongSide, 2 * PhotoTextReader.longSide)
    }

    func testACloserReadOfAPhotoThatIsGoneReadsAsNothing() {
        XCTAssertEqual(PhotoTextReader.readPhotoCloser("no-such-photo", alreadyRead: ["EXIT"], job: PhotoTextJob()), [])
    }

    // MARK: Add past nights

    private struct Words: PhotoTextReading {
        let byPhoto: [String: [String]]
        func text(in photoIds: [String]) async -> [[String]] { photoIds.compactMap { byPhoto[$0] } }
    }
    /// Reads `first` the first time, and `closer` when asked to look closer. `asked`: the photos
    /// of each closer read.
    private struct CloserWords: PhotoTextReading {
        let first: [String: [String]]
        let closer: [String: [String]]
        let asked: Log
        init(first: [String: [String]] = [:], closer: [String: [String]] = [:]) {
            self.first = first
            self.closer = closer
            asked = Log()
        }
        func text(in photoIds: [String]) async -> [[String]] { photoIds.compactMap { first[$0] } }
        func closerText(in photoIds: [String], alreadyRead: [[String]]) async -> [[String]] {
            asked.add(photoIds.joined(separator: ","))
            return photoIds.compactMap { closer[$0] }
        }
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
    /// About 11 m north: too close for the phone to tell the two apart.
    private let nextDoor = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7289, longitude: -74.0018)

    private struct NoCard: Error {}

    private func card(reading words: PhotoTextReading?) async throws -> ImportCard {
        let suite = "PhotoTextReaderTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let taken = (0..<3).map { ImportPhoto(id: "p\($0)", takenAt: at(5, 21, $0 * 15), latitude: nearest.latitude,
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

    func testACloserReadNamesThePlaceWhenTheFirstReadCouldNot() async throws {
        let plain = try await card(reading: nil)
        XCTAssertEqual(plain.stops.map(\.place.name), ["Corner Tap"])
        // Two bars 11 m apart and no sign: the stop's photos are read once more, closer.
        let words = CloserWords(closer: ["p1": ["DANTE"]])
        let read = try await card(reading: words)
        XCTAssertEqual(read.stops.map(\.place.name), ["Dante"])
        XCTAssertEqual(read.stops[0].alternatives, [nearest])
        XCTAssertEqual(Set(words.asked.ids), ["p0,p1,p2"], "the stop's own photos, and no others")
        // A sign in the first read: nothing more to read.
        let signed = CloserWords(first: ["p1": ["DANTE"]], closer: ["p0": ["CORNER TAP"]])
        let sure = try await card(reading: signed)
        XCTAssertEqual(sure.stops.map(\.place.name), ["Dante"])
        XCTAssertEqual(signed.asked.ids, [], "the first read settled it")
        // A closer read that finds nothing changes nothing.
        let blank = CloserWords()
        let same = try await card(reading: blank)
        XCTAssertEqual(same.stops, plain.stops)
        XCTAssertFalse(blank.asked.ids.isEmpty)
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

    func testACloserReadNamesThePlaceOnTheMorningDraft() async {
        func drafted(first: [String: [String]], closer: [String: [String]]) async -> (names: [String], asks: [[String]]) {
            let sources = FixtureNightDraftSources(
                visits: [DraftVisit(arrival: at(12, 22), departure: at(13, 0, 30), latitude: nearest.latitude,
                                    longitude: nearest.longitude)],
                photos: [DraftPhoto(id: "p", takenAt: at(12, 23), latitude: nil, longitude: nil)],
                places: [nearest, nextDoor].map { DraftPlaceCandidate(known: KnownPlace($0)) })
            sources.photoTexts = first
            sources.closerPhotoTexts = closer
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = newYork
            let now = at(13, 10)
            let m = AutoDraftModel(nightDate: "2026-12-12", sources: sources, calendar: calendar, now: { now })
            await m.build()
            return (m.stops.map(\.name), sources.closerTextAsks)
        }
        // No sign in the first read: the photo is read once more, closer, and that names the place.
        let read = await drafted(first: [:], closer: ["p": ["Dante NYC"]])
        XCTAssertEqual(read.names, ["Dante"])
        XCTAssertEqual(read.asks.first, ["p"])
        // A sign in the first read: no closer read.
        let signed = await drafted(first: ["p": ["Dante NYC"]], closer: ["p": ["CORNER TAP"]])
        XCTAssertEqual(signed.names, ["Dante"])
        XCTAssertEqual(signed.asks, [])
        // Nothing more to read: the first guess stands.
        let blank = await drafted(first: [:], closer: [:])
        XCTAssertEqual(blank.names, ["Corner Tap"])
    }
}
