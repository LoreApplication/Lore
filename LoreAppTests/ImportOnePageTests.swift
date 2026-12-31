import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// "Was this a night out?" is the whole editor (Noah, Dec 23): one tap agrees with all of it, and a
/// place with no photo, another time, or a stop taken off are all on the page. Made-up places and
/// photo ids; nothing reads this Mac's photos or asks Apple Maps.
@MainActor
final class ImportOnePageTests: XCTestCase {
    private struct Library: ImportPhotoReading {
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
    private struct NoImages: ImportPhotoImages {
        func thumbnail(_ id: String) async -> UIImage? { nil }
        func image(_ id: String) async -> UIImage? { nil }
    }

    private let newYork = TimeZone(identifier: "America/New_York")!
    private let dante = ImportPlace(name: "Dante", category: .drinks, subtype: "Bar", area: "New York, NY",
                                    latitude: 40.7288, longitude: -74.0018)
    private let employeesOnly = ImportPlace(name: "Employees Only", category: .drinks, area: "New York, NY",
                                            latitude: 40.7335, longitude: -74.0062)
    private let smalls = ImportPlace(name: "Smalls", category: .club, area: "New York, NY",
                                     latitude: 40.7344, longitude: -74.0027)
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "ImportOnePageTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func photos(_ day: Int, _ hour: Int, _ place: ImportPlace) -> [ImportPhoto] {
        (0..<3).map { ImportPhoto(id: "\(day)-\(hour)-\($0)", takenAt: at(day, hour, $0 * 15),
                                  latitude: place.latitude, longitude: place.longitude, accuracy: 10) }
    }
    /// Saturday the 5th (Dante at 9, Employees Only at 11) and, first up, the 8th (Dante).
    private func model(user: String = "user-a") -> NightImportModel {
        let now = at(13, 12)
        return NightImportModel(calendar: NoCalendar(),
                                photos: Library(found: photos(5, 21, dante) + photos(5, 23, employeesOnly) + photos(8, 21, dante)),
                                places: Places(all: [dante, employeesOnly]),
                                skipped: SkippedNightStore(defaults: defaults, userId: { user }),
                                now: { now }, timeZone: newYork)
    }
    private func card(_ m: NightImportModel, file: StaticString = #filePath, line: UInt = #line) throws -> ImportCard {
        guard case .card(let card) = m.phase else {
            XCTFail("no card, the phase is \(m.phase)", file: file, line: line)
            throw XCTSkip("no card")
        }
        return card
    }
    /// On Saturday's card.
    private func saturday() async throws -> NightImportModel {
        let m = model()
        await m.scan()
        await m.skip()
        XCTAssertEqual(try card(m).date, "2026-12-05")
        return m
    }
    private func place(_ p: ImportPlace, _ minutes: Int) -> StopDraft {
        StopDraft(tmpId: p.name, name: p.name, category: p.category, area: p.area, timeMinutes: minutes,
                  latitude: p.latitude, longitude: p.longitude)
    }
    private func view(_ card: ImportCard, open: String? = nil, onPutAwayGap: @escaping (NightGap) -> Void = { _ in }, onTime: @escaping (String, Int) -> Void = { _, _ in },
                      name: String = "", onKeep: @escaping () -> Void = {}) -> ImportCardView {
        ImportCardView(card: card, title: .constant(name), onChangeStop: { _, _ in },
                       onRemoveStop: { _ in }, onTake: { _, _ in }, onTime: onTime,
                       onPutAwayGap: onPutAwayGap, onKeep: onKeep, onSkip: {},
                       onClose: {}, photos: NoImages(), expandedStop: open)
    }

    // MARK: One tap

    /// On a phone's height, with nothing scrolled: the button that agrees with all of it.
    func testAgreeingIsOneTapWithoutScrolling() async throws {
        let m = try await saturday()
        var kept = 0
        try ScreenElements.read(view(try card(m), name: "WV Holiday Bar Crawl", onKeep: { kept += 1 }), height: 667) { elements in
            let keep = try XCTUnwrap(ScreenElements.button(ImportCardView.keepAction, in: elements),
                                     "\(ScreenElements.labels(elements))")
            XCTAssertLessThanOrEqual(keep.accessibilityFrame.maxY, 667)
            XCTAssertTrue(keep.accessibilityActivate())
        }
        XCTAssertEqual(kept, 1)
        let flow = FlowState(importing: try card(m), username: "sam")
        XCTAssertEqual(flow.phase, "rank")
        XCTAssertEqual(flow.stops.map(\.name), ["Dante", "Employees Only"])
        XCTAssertFalse(flow.onlyMe)
    }

    /// A night is ranked by its name, so Keep asks for one first.
    func testANightWithNoNameIsNotRankedYet() async throws {
        let m = try await saturday()
        for blank in ["", "  "] {
            try ScreenElements.read(view(try card(m), name: blank, onKeep: { XCTFail("ranked with no name") }), height: 667) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains(NightName.prompt), "\(labels)")
                let keep = try XCTUnwrap(ScreenElements.button(ImportCardView.keepAction, in: elements), "\(labels)")
                XCTAssertTrue(keep.accessibilityTraits.contains(.notEnabled), "Keep waits for a name: \(labels)")
            }
        }
    }

    /// Sign-up ends here with the nights it found: how many, that none is logged, and who sees one.
    func testTheFirstOfTheFoundNightsSaysNothingIsLoggedYet() async throws {
        let shown = try card(try await saturday())
        func labels(_ left: Int?) throws -> String {
            var found: [String] = []
            let page = ImportCardView(card: shown, title: .constant(""), onChangeStop: { _, _ in },
                                      onRemoveStop: { _ in }, onTake: { _, _ in }, onKeep: {}, onSkip: {}, onClose: {},
                                      photos: NoImages(), toRank: left)
            try ScreenElements.read(page, height: 667) {
                found = ScreenElements.labels($0)
                XCTAssertNotNil(ScreenElements.button(ImportCardView.keepAction, in: $0))
            }
            return found.joined(separator: " | ")
        }
        let first = try labels(11)
        for words in ["11 nights to rank", FirstRunCopy.waitingLine, ImportCardView.title] {
            XCTAssertTrue(first.contains(words), first)
        }
        XCTAssertFalse(try labels(nil).contains("to rank"))
    }

    func testEverythingToEditIsOnThePage() async throws {
        let m = try await saturday()
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view(try card(m)), size: size, height: 5_000) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertNotNil(ScreenElements.button(AddPlaceSheet.action, in: elements), "\(labels)")
                XCTAssertNotNil(ScreenElements.button("Change Dante", in: elements), "\(labels)")
                XCTAssertTrue(labels.contains(NightNameField.label), "\(labels)")
                XCTAssertNil(ScreenElements.button("Edit first", in: elements))
            }
        }
    }

    // MARK: A place with no photo

    func testAPlaceWithoutAPhotoGoesInAtItsTime() async throws {
        let m = try await saturday()
        m.addPlace(place(smalls, 22 * 60))
        XCTAssertEqual(try card(m).stops.map(\.place.name), ["Dante", "Smalls", "Employees Only"])
        let flow = FlowState(importing: try card(m), username: "sam")
        XCTAssertEqual(flow.stops.map(\.timeMinutes), [21 * 60, 22 * 60, 23 * 60])
        XCTAssertEqual(flow.stops[1].latitude, smalls.latitude)
        XCTAssertEqual(try card(m).addedPhotoCount, 6, "the photos are as they were")
    }

    func testAPlaceAfterMidnightIsLast() async throws {
        let m = try await saturday()
        // What the sheet gives a place that goes last.
        let next = newStopTime(after: try card(m).placesSoFar.map(\.timeMinutes))
        XCTAssertEqual(next, 23 * 60 + 30)
        m.addPlace(place(smalls, 90))
        let shown = try card(m)
        XCTAssertEqual(shown.stops.map(\.place.name), ["Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(shown.stops[2].arrivedAt, at(6, 1, 30))
        XCTAssertEqual(ImportCardView.stopLine(shown.stops[2]), shortTime(90))
        XCTAssertEqual(FlowState(importing: shown, username: "sam").stops[2].timeMinutes, 90)
    }

    /// The sheet hands a place over once search is done with it, and never one the night had.
    func testTheSheetWaitsForThePlace() {
        var new = place(smalls, 90)
        new.pending = true
        let night = [place(dante, 21 * 60)]
        XCTAssertNil(AddPlaceSheet.picked(from: night, besides: ["Dante"]))
        XCTAssertNil(AddPlaceSheet.picked(from: night + [new], besides: ["Dante"]))
        new.pending = false
        XCTAssertEqual(AddPlaceSheet.picked(from: night + [new], besides: ["Dante"])?.name, "Smalls")
    }

    // MARK: Anywhere in between?

    /// Dante's last photo is at 9:30 and Employees Only's first at 11: one row, between them.
    func testALongGapAsksOnceInPlace() async throws {
        let m = try await saturday()
        let gap = try XCTUnwrap(try card(m).gaps.first)
        var closed: [NightGap] = []
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view(try card(m), onPutAwayGap: { closed.append($0) }, name: "Saturday"), size: size, height: 5_000) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertEqual(labels.filter { $0 == ImportGapRow.addLabel(gap) }.count, 1, "\(labels)")
                let row = try XCTUnwrap(ScreenElements.button(ImportGapRow.addLabel(gap), in: elements)).accessibilityFrame
                let before = try XCTUnwrap(ScreenElements.button("Change Dante", in: elements)).accessibilityFrame
                let after = try XCTUnwrap(ScreenElements.button("Change Employees Only", in: elements)).accessibilityFrame
                XCTAssertGreaterThanOrEqual(row.minY, before.maxY)
                XCTAssertLessThanOrEqual(row.maxY, after.minY)
                XCTAssertTrue(try XCTUnwrap(ScreenElements.button(ImportGapRow.putAwayLabel(gap), in: elements)).accessibilityActivate())
                let keep = try XCTUnwrap(ScreenElements.button(ImportCardView.keepAction, in: elements))
                XCTAssertFalse(keep.accessibilityTraits.contains(.notEnabled))
            }
        }
        XCTAssertEqual(closed, [gap, gap])
    }

    /// Whatever time the sheet gave the place, it goes in the middle of the gap, and the row is gone.
    func testAPlaceAddedThereGoesInTheMiddle() async throws {
        let m = try await saturday()
        let gap = try XCTUnwrap(try card(m).gaps.first)
        let night = try card(m).placesSoFar
        let picked = try XCTUnwrap(AddPlaceSheet.picked(from: night + [place(smalls, 90)],
                                                        besides: Set(night.map(\.tmpId)), between: gap))
        m.addPlace(picked)
        XCTAssertEqual(try card(m).stops.map(\.place.name), ["Dante", "Smalls", "Employees Only"])
        XCTAssertEqual(try card(m).stops[1].arrivedAt, at(5, 22, 15))
        XCTAssertTrue(try card(m).gaps.isEmpty)
    }

    func testAClosedGapStaysClosedAfterComingBack() async throws {
        let first = try await saturday()
        first.putAway(try XCTUnwrap(try card(first).gaps.first))
        XCTAssertTrue(try card(first).gaps.isEmpty)
        let second = model()
        await second.scan()
        XCTAssertEqual(try card(second).date, "2026-12-05")
        XCTAssertTrue(try card(second).gaps.isEmpty)
    }

    /// Edits kept by the version before this one still open.
    func testEditsFromBeforeGapsAreStillRead() throws {
        var old = ImportCardEdits()
        old.title = "WV Holiday Bar Crawl"
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("gapsPutAway"))
        XCTAssertEqual(try JSONDecoder().decode(ImportCardEdits.self, from: data), old)
    }

    // MARK: Changing and removing

    func testAStopsTimeChangesInPlace() async throws {
        let m = try await saturday()
        let ids = try card(m).stops.map(\.id)
        var asked: [Int] = []
        try ScreenElements.read(view(try card(m), open: ids[0], onTime: { asked.append($1) }), height: 4_000) { elements in
            let time = try XCTUnwrap(elements.first { $0.accessibilityLabel == timeAdjustLabel(stopName: "Dante") },
                                     "\(ScreenElements.labels(elements))")
            XCTAssertTrue(time.accessibilityTraits.contains(.adjustable))
            time.accessibilityIncrement()
            XCTAssertNotNil(ScreenElements.button("Done with Dante", in: elements))
        }
        XCTAssertEqual(asked, [21 * 60 + 15])
        m.setTime(ids[0], 30)
        XCTAssertEqual(try card(m).stops.map(\.id), [ids[1], ids[0]], "12:30 AM comes after 11 PM")
        XCTAssertEqual(FlowState(importing: try card(m), username: "").stops.map(\.timeMinutes), [23 * 60, 30])
    }

    func testWithEveryStopRemovedThereIsNothingToKeepUntilOneIsAdded() async throws {
        let m = try await saturday()
        for id in try card(m).stops.map(\.id) { m.removeStop(id) }
        try ScreenElements.read(view(try card(m)), height: 1_600) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains(ImportCardView.noStops), "\(labels)")
            XCTAssertNotNil(ScreenElements.button(AddPlaceSheet.action, in: elements), "\(labels)")
            let keep = try XCTUnwrap(ScreenElements.button(ImportCardView.keepAction, in: elements), "\(labels)")
            XCTAssertTrue(keep.accessibilityTraits.contains(.notEnabled))
        }
        m.addPlace(place(smalls, 22 * 60))
        XCTAssertEqual(try card(m).stops.map(\.place.name), ["Smalls"])
    }

    // MARK: Edits are kept

    func testLeavingAndComingBackKeepsEveryChange() async throws {
        let first = model()
        await first.scan()
        await first.skip()
        let ids = try card(first).stops.map(\.id)
        first.change(ids[0], to: smalls)
        first.setTake(ids[0], .meh)
        first.setTime(ids[0], 60)
        first.removeStop(ids[1])
        first.addPlace(place(employeesOnly, 22 * 60))
        first.addPlace(StopDraft(tmpId: "home", name: "Sam's place", category: .other, subtype: PrivatePlace.subtype,
                                 timeMinutes: 3 * 60))
        first.togglePhoto("5-21-1")
        first.setTitle("WV Holiday Bar Crawl")
        first.setOnlyMe(true)
        let left = try card(first)

        // The app was closed: only what's on the phone is left.
        let second = model()
        await second.scan()
        let back = try card(second)
        XCTAssertEqual(back.date, "2026-12-05")
        XCTAssertEqual(back.stops.map(\.id), left.stops.map(\.id))
        XCTAssertEqual(back.stops.map(\.place.name), ["Employees Only", "Smalls", "Sam's place"])
        XCTAssertEqual(back.stops.map(\.arrivedAt), left.stops.map(\.arrivedAt))
        XCTAssertEqual(back.takes, left.takes)
        XCTAssertEqual(back.unchecked, ["5-21-1"])
        XCTAssertEqual(back.title, "WV Holiday Bar Crawl")
        XCTAssertTrue(back.onlyMe)
        XCTAssertTrue(FlowState(importing: back, username: "").onlyMe)

        // Another account on this phone has none of it.
        XCTAssertTrue(ImportEditStore(defaults: defaults, userId: { "user-b" }).all.isEmpty)
    }

    /// Taking off the stop from the calendar takes its name off the night too. Typed again, the name
    /// was the suggested one, so it wasn't kept, and was gone after coming back.
    func testANameTypedAgainAfterTakingItsStopOffIsKept() async throws {
        let suggested = ImportCard(date: "2026-12-05", stops: [
            MatchedStop(id: "e", place: dante, alternatives: [], arrivedAt: at(5, 20), photoCount: 0,
                        eventTitle: "WV Holiday Bar Crawl", timeZone: newYork),
            MatchedStop(id: "p", place: smalls, alternatives: [], arrivedAt: at(5, 22), photoCount: 2,
                        eventTitle: nil, timeZone: newYork, photoIds: ["a", "b"]),
        ])
        var left = suggested
        left.removeStop("e")
        XCTAssertEqual(left.title, "")
        var back = suggested
        back.apply(left.edits(since: suggested))
        XCTAssertEqual(back.title, "")
        left.title = "WV Holiday Bar Crawl"
        back = suggested
        back.apply(left.edits(since: suggested))
        XCTAssertEqual(back.stops.map(\.id), ["p"])
        XCTAssertEqual(back.title, "WV Holiday Bar Crawl")
    }

    /// Your nights finished loading while the next one's places were looked up: a night you've logged
    /// came up anyway, and keeping it logged it twice.
    func testANightThatTurnsOutToBeLoggedDuringTheLookupIsPassedOver() async throws {
        final class Slow: ImportPlaceSearching {
            let all: [ImportPlace]
            var onLookup: () -> Void = {}
            init(_ all: [ImportPlace]) { self.all = all }
            func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] {
                onLookup()
                return all
            }
            func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] { all }
        }
        let places = Slow([dante, employeesOnly]), now = at(13, 12), defaults = self.defaults!
        let m = NightImportModel(calendar: NoCalendar(), photos: Library(found: photos(5, 21, dante) + photos(8, 21, dante)),
                                 places: places, skipped: SkippedNightStore(defaults: defaults, userId: { "user-a" }),
                                 now: { now }, timeZone: newYork)
        var logged: Set<String> = []
        m.loggedDates = { logged }
        places.onLookup = { logged = ["2026-12-08"] }
        await m.scan()
        XCTAssertEqual(try card(m).date, "2026-12-05")
    }

    /// Kept or put away, a night's changes are done with, and the next night starts as suggested.
    func testTheNextNightHasNoneOfTheLastOnesChanges() async throws {
        let edits = ImportEditStore(defaults: defaults, userId: { "user-a" })
        let m = model()
        await m.scan()
        m.setTitle("Tuesday")
        XCTAssertEqual(Array(edits.all.keys), ["2026-12-08"])
        await m.kept()
        XCTAssertTrue(edits.all.isEmpty)
        XCTAssertEqual(try card(m).title, "")
        m.removeStop(try card(m).stops[0].id)
        await m.skip()
        XCTAssertTrue(edits.all.isEmpty, "not a night out")
        XCTAssertEqual(SkippedNightStore(defaults: defaults, userId: { "user-a" }).dates, ["2026-12-05"])
    }

    /// A home's spot isn't written down.
    func testSomeonesPlaceIsStoredWithoutASpot() async throws {
        let m = try await saturday()
        let stop = try card(m).stops[0]
        m.change(stop.id, to: ImportCardView.houseParty(for: stop))
        let stored = ImportEditStore(defaults: defaults, userId: { "user-a" }).all["2026-12-05"]?.changed.first?.place
        XCTAssertEqual(stored?.subtype, PrivatePlace.subtype)
        XCTAssertNil(stored?.latitude)
    }
}
