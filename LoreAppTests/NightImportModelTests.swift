import XCTest
import SwiftUI
import EventKit
import Photos
import LoreCore
@testable import LoreApp

/// "Add past nights" in the app: asking for access, stepping through suggestions, and a kept
/// night going through the same ranking and save as any other. Every source is a fake, so nothing
/// reads this Mac's calendar or photos or asks Apple Maps. The clustering and matching rules are
/// tested in LoreCore's NightImportTests.
@MainActor
final class NightImportModelTests: XCTestCase {

    // MARK: Fakes

    private final class FakeCalendar: ImportEventReading {
        var access: ImportAccess
        var answer: ImportAccess = .allowed
        var found: [ImportEvent] = []
        private(set) var asked = 0
        private(set) var reads = 0
        init(_ access: ImportAccess = .allowed, _ found: [ImportEvent] = []) {
            self.access = access
            self.found = found
        }
        func requestAccess() async -> ImportAccess { asked += 1; access = answer; return answer }
        func events(from start: Date, to end: Date) async -> [ImportEvent] { reads += 1; return found }
    }

    private final class FakePhotos: ImportPhotoReading {
        var access: ImportAccess
        var found: [ImportPhoto]
        private(set) var asked = 0
        private(set) var reads = 0
        init(_ access: ImportAccess = .allowed, _ found: [ImportPhoto] = []) {
            self.access = access
            self.found = found
        }
        func requestAccess() async -> ImportAccess { asked += 1; access = .allowed; return .allowed }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] { reads += 1; return found }
    }

    private final class FakePlaces: ImportPlaceSearching {
        struct Offline: Error {}
        var all: [ImportPlace] = []
        var offline = false
        /// What was looked up by name, with its city.
        private(set) var names: [String] = []
        private(set) var near: [ImportSpot?] = []
        private(set) var spots = 0
        func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] {
            if offline { throw Offline() }
            spots += 1
            return all
        }
        func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] {
            if offline { throw Offline() }
            names.append([name, city].compactMap { $0 }.joined(separator: ", "))
            self.near.append(near)
            return all
        }
    }

    // MARK: Made-up data

    private let dante = ImportPlace(name: "Dante", category: .drinks, subtype: "Bar", area: "New York, NY",
                                    latitude: 40.7288, longitude: -74.0018)
    private let reggio = ImportPlace(name: "Caffe Reggio", category: .dinner, subtype: "Restaurant",
                                     area: "New York, NY", latitude: 40.7291, longitude: -74.0018)
    private let westlight = ImportPlace(name: "Westlight", category: .drinks, subtype: "Bar", area: "Brooklyn, NY",
                                        latitude: 40.7222, longitude: -73.9569)

    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "NightImportModelTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private let newYork = TimeZone(identifier: "America/New_York")!

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func photos(_ day: Int, _ hour: Int, at p: ImportPlace) -> [ImportPhoto] {
        (0..<3).map { ImportPhoto(id: "\(day)-\(hour)-\($0)", takenAt: at(day, hour, $0 * 15),
                                  latitude: p.latitude, longitude: p.longitude, accuracy: 10) }
    }
    private func event(_ title: String, _ day: Int, location: String) -> ImportEvent {
        ImportEvent(id: title, title: title, startsAt: at(day, 19), endsAt: at(day, 21), location: location)
    }
    private func store(_ user: String? = "user-a") -> SkippedNightStore {
        SkippedNightStore(defaults: defaults, userId: { user })
    }
    private func model(_ calendar: FakeCalendar = FakeCalendar(.denied), _ library: FakePhotos = FakePhotos(.denied),
                       _ places: FakePlaces) -> NightImportModel {
        let now = at(13, 12)
        return NightImportModel(calendar: calendar, photos: library, places: places, skipped: store(), now: { now },
                                timeZone: newYork)
    }
    private func places(_ all: ImportPlace...) -> FakePlaces {
        let p = FakePlaces()
        p.all = all
        return p
    }
    private func card(_ m: NightImportModel, file: StaticString = #filePath, line: UInt = #line) throws -> ImportCard {
        guard case .card(let card) = m.phase else {
            XCTFail("no card, the phase is \(m.phase)", file: file, line: line)
            throw XCTSkip("no card")
        }
        return card
    }

    // MARK: Access

    func testNothingIsAskedOrReadUntilAButtonIsTapped() async {
        let calendar = FakeCalendar(.notAsked), library = FakePhotos(.notAsked), maps = places(dante)
        let m = model(calendar, library, maps)
        XCTAssertFalse(m.canScan)
        await m.scan()
        XCTAssertEqual(m.phase, .sources)
        XCTAssertEqual([calendar.asked, library.asked, calendar.reads, library.reads, maps.spots], [0, 0, 0, 0, 0])
    }

    func testOneSourceIsEnoughAndTheOtherIsNeverRead() async throws {
        let calendar = FakeCalendar(.notAsked, [event("Dinner", 5, location: "Dante")])
        calendar.answer = .denied
        let library = FakePhotos(.notAsked, photos(8, 21, at: dante))
        let m = model(calendar, library, places(dante))
        await m.askForCalendar()
        XCTAssertEqual(m.calendarAccess, .denied)
        XCTAssertFalse(m.canScan)
        XCTAssertEqual(library.asked, 0, "asking for one never asks for the other")
        await m.askForPhotos()
        await m.scan()
        XCTAssertEqual(try card(m).date, "2026-12-08")
        XCTAssertEqual(calendar.reads, 0)
    }

    func testAccessStatuses() {
        XCTAssertEqual(CalendarEventReader.access(.fullAccess), .allowed)
        XCTAssertEqual(CalendarEventReader.access(.writeOnly), .notAsked, "adding events isn't reading them")
        XCTAssertEqual(CalendarEventReader.access(.denied), .denied)
        XCTAssertEqual(CalendarEventReader.access(.restricted), .denied)
        // Was `.allowed`, so the screen said "On" to someone who had shared a few photos.
        XCTAssertEqual(PhotoLibraryReader.access(.limited), .limited)
        XCTAssertEqual(PhotoLibraryReader.access(.authorized), .allowed)
        XCTAssertEqual(PhotoLibraryReader.access(.notDetermined), .notAsked)
        XCTAssertEqual(PhotoLibraryReader.access(.denied), .denied)
        XCTAssertEqual([ImportAccess.notAsked, .allowed, .denied, .limited].map(\.canRead), [false, true, false, true])
    }

    func testAFewSharedPhotosAreReadAndTheScreenSaysItsOnlyThose() async throws {
        let library = FakePhotos(.limited, photos(5, 21, at: dante))
        let m = model(FakeCalendar(.denied), library, places(dante))
        XCTAssertTrue(m.canScan)
        await m.scan()
        XCTAssertEqual(try card(m).date, "2026-12-05")
        let line = ImportSourcesView.sourceLine("detail", access: .limited)
        XCTAssertTrue(line.contains("the photos you picked"), line)
        XCTAssertEqual(ImportSourcesView.sourceLine("detail", access: .allowed), "detail")
    }

    /// "Add events only" can't be read, and once asked, Allow would do nothing.
    func testCalendarStillUnreadableAfterAskingOffersSettings() async {
        let calendar = FakeCalendar(.notAsked)
        calendar.answer = .notAsked
        let m = model(calendar, FakePhotos(.denied), places(dante))
        m.refreshAccess()
        XCTAssertEqual(m.calendarAccess, .notAsked, "not asked yet, so Allow still works")
        await m.askForCalendar()
        XCTAssertEqual(m.calendarAccess, .denied)
        m.refreshAccess()
        XCTAssertEqual(m.calendarAccess, .denied)
        calendar.access = .allowed
        m.refreshAccess()
        XCTAssertEqual(m.calendarAccess, .allowed, "turned on in Settings")
    }

    /// iOS closes the app when access changes in Settings. The next launch picks up here, once.
    func testComingBackFromSettingsReopensOnceAndOnlySoon() {
        let left = at(13, 12)
        func resume(_ user: String? = "user-a") -> ImportResumeStore {
            ImportResumeStore(defaults: defaults, userId: { user })
        }
        XCTAssertFalse(resume().take(now: left), "never left for Settings")
        resume().leftForSettings(now: left)
        XCTAssertFalse(resume("user-b").take(now: left.addingTimeInterval(60)), "another account")
        XCTAssertTrue(resume().take(now: left.addingTimeInterval(60)))
        XCTAssertFalse(resume().take(now: left.addingTimeInterval(61)), "only once")
        resume().leftForSettings(now: left)
        XCTAssertFalse(resume().take(now: left.addingTimeInterval(ImportResumeStore.window + 1)), "too long ago")
        resume().leftForSettings(now: left)
        resume().clear()
        XCTAssertFalse(resume().take(now: left.addingTimeInterval(60)), "came back without being closed")
    }

    /// Without these strings iOS closes the app when it asks.
    func testUsageStringsAreInTheApp() throws {
        for key in ["NSCalendarsFullAccessUsageDescription", "NSPhotoLibraryUsageDescription"] {
            let text = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: key) as? String, key)
            XCTAssertTrue(text.contains("suggest"), "\(key) says what it's for: \(text)")
            XCTAssertTrue(text.contains("never uploaded"), "\(key) says what Lore doesn't do: \(text)")
        }
        let calendar = Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") as? String
        XCTAssertTrue(calendar?.contains("afternoon and evening plans") == true, "a night starts at 2 PM")
    }

    // MARK: Stepping through

    func testSkipAndKeepMoveOn() async throws {
        let maps = places(dante)
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 21, at: dante) + photos(8, 21, at: dante)
                                                        + photos(10, 21, at: dante)), maps)
        await m.scan()
        XCTAssertEqual(try card(m).date, "2026-12-10")
        await m.skip()
        XCTAssertEqual(try card(m).date, "2026-12-08")
        XCTAssertEqual(store().dates, ["2026-12-10"])
        await m.kept()
        XCTAssertEqual(m.keptCount, 1)
        XCTAssertEqual(try card(m).date, "2026-12-05")
        await m.skip()
        XCTAssertEqual(m.phase, .done)
    }

    /// "Not a night out" tapped by mistake: Undo brings the night back as it was left, and the one
    /// that had come up is next. Answering that one instead is the end of the Undo.
    func testUndoBringsBackANightJustSkipped() async throws {
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 21, at: dante) + photos(8, 21, at: dante)),
                      places(dante))
        await m.scan()
        XCTAssertNil(m.undoableSkip)
        m.setTitle("Mara's birthday")
        await m.skip()
        XCTAssertEqual(try card(m).date, "2026-12-05")
        XCTAssertEqual(m.undoableSkip, "2026-12-08")

        await m.undoSkip()
        XCTAssertEqual(try card(m).date, "2026-12-08")
        XCTAssertEqual(try card(m).title, "Mara's birthday")
        XCTAssertTrue(store().dates.isEmpty)
        XCTAssertNil(m.undoableSkip)

        await m.skip()
        await m.kept()
        XCTAssertNil(m.undoableSkip)
        XCTAssertEqual(m.phase, .done)
        XCTAssertEqual(store().dates, ["2026-12-08"])
    }

    /// The last night too, from the page that says that was all of them.
    func testUndoFromTheLastPage() async throws {
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 21, at: dante)), places(dante))
        await m.scan()
        await m.skip()
        XCTAssertEqual(m.phase, .done)
        await m.undoSkip()
        XCTAssertEqual(try card(m).date, "2026-12-05")
    }

    func testSkippedNightsComeBackOnlyWhenAskedFor() async throws {
        let library = FakePhotos(.allowed, photos(5, 21, at: dante))
        let first = model(FakeCalendar(.denied), library, places(dante))
        await first.scan()
        await first.skip()
        let second = model(FakeCalendar(.denied), library, places(dante))
        await second.scan()
        XCTAssertEqual(second.phase, .done)
        XCTAssertTrue(second.hasSkipped)
        XCTAssertTrue(store("user-b").dates.isEmpty, "skips are per account")
        await second.showSkippedAgain()
        XCTAssertEqual(try card(second).date, "2026-12-05")
        XCTAssertFalse(second.hasSkipped)
    }

    /// Your nights may finish loading after the scan.
    func testANightLoggedSinceTheScanIsPassedOver() async throws {
        var logged: Set<String> = ["2026-12-10"]
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 21, at: dante) + photos(8, 21, at: dante)
                                                        + photos(10, 21, at: dante)), places(dante))
        m.loggedDates = { logged }
        await m.scan()
        XCTAssertEqual(try card(m).date, "2026-12-08")
        logged.insert("2026-12-05")
        await m.skip()
        XCTAssertEqual(m.phase, .done)
    }

    /// Dec 24: a calendar night whose photos have no location came up with "No photos will be added".
    func testACalendarNightComesUpWithItsPhotosChecked() async throws {
        let taken = [20, 21].map { ImportPhoto(id: "p\($0)", takenAt: at(5, $0), latitude: 0, longitude: 0) }
            + [ImportPhoto(id: "clip", takenAt: at(5, 20, 30), latitude: 0, longitude: 0, isVideo: true)]
        let m = model(FakeCalendar(.allowed, [event("Dinner", 5, location: "Dante, New York, NY")]),
                      FakePhotos(.allowed, taken), places(dante))
        await m.scan()
        let night = try card(m)
        XCTAssertEqual(night.stops.map(\.photoIds), [["p20", "clip", "p21"]])
        XCTAssertEqual(night.allAddedPhotoIds, ["p20", "p21"], "a clip still waits to be checked")
        XCTAssertEqual(night.addedPhotosLine, "2 photos will be added")
        m.togglePhoto("p20")
        XCTAssertEqual(try card(m).allAddedPhotoIds, ["p21"], "and any can be left out before Keep")
    }

    func testANightWithNoPlacesIsSuggestedAsSomeonesPlace() async throws {
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 21, at: dante)), places(westlight))
        await m.scan()
        XCTAssertEqual(try card(m).stops.map(\.place.subtype), [PrivatePlace.subtype])
    }

    func testAFailedLookupKeepsTheNightAndTriesAgain() async throws {
        let maps = places(dante)
        maps.offline = true
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 21, at: dante)), maps)
        await m.scan()
        XCTAssertEqual(m.phase, .lookupFailed)
        XCTAssertTrue(store().dates.isEmpty)
        maps.offline = false
        await m.retry()
        XCTAssertEqual(try card(m).date, "2026-12-05")
    }

    /// One night Apple Maps can't look up must not hold up every night behind it.
    func testANightThatKeepsFailingCanWait() async throws {
        let maps = places(dante)
        maps.offline = true
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 21, at: dante) + photos(8, 21, at: dante)), maps)
        await m.scan()
        XCTAssertEqual(m.phase, .lookupFailed)
        XCTAssertTrue(m.canTryAnother)
        maps.offline = false
        await m.tryAnother()
        XCTAssertEqual(try card(m).date, "2026-12-05")
        await m.skip()
        XCTAssertEqual(try card(m).date, "2026-12-08", "the night that failed comes back last")
        XCTAssertFalse(m.canTryAnother, "no other night is waiting")
    }

    /// Your nights can finish loading while a card is up. Keeping it then would log it twice.
    func testACardForANightThatTurnsOutLoggedIsPassedOver() async throws {
        var logged: Set<String> = []
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 21, at: dante) + photos(8, 21, at: dante)),
                      places(dante))
        m.loggedDates = { logged }
        await m.scan()
        await m.passOverLogged()
        XCTAssertEqual(try card(m).date, "2026-12-08", "not logged, so it stays")
        logged = ["2026-12-08"]
        XCTAssertTrue(m.cardIsLogged)
        await m.passOverLogged()
        XCTAssertEqual(try card(m).date, "2026-12-05")
        XCTAssertTrue(store().dates.isEmpty, "passed over, not skipped")
        XCTAssertEqual(m.keptCount, 0)
    }

    /// The last screen leads back to a source that's still off, and the next look reads it.
    func testTheLastScreenGoesBackToTheSources() async throws {
        let library = FakePhotos(.notAsked, photos(5, 21, at: dante))
        let m = model(FakeCalendar(.allowed), library, places(dante))
        await m.scan()
        XCTAssertEqual(m.phase, .done)
        XCTAssertEqual(ImportNightsView.moreSources(calendar: m.calendarAccess, photos: m.photoAccess), "Add your photos")
        m.showSources()
        XCTAssertEqual(m.phase, .sources)
        await m.askForPhotos()
        await m.scan()
        XCTAssertEqual(try card(m).date, "2026-12-05")
        XCTAssertNil(ImportNightsView.moreSources(calendar: .allowed, photos: .allowed))
        XCTAssertEqual(ImportNightsView.moreSources(calendar: .denied, photos: .allowed), "Add your calendar")
        XCTAssertEqual(ImportNightsView.moreSources(calendar: .allowed, photos: .limited), "Share more photos")
    }

    // MARK: How far back

    /// Photos at Westlight on the 5th, months back from December 2026.
    private func monthsBack(_ n: Int) -> [ImportPhoto] {
        let night = storedDayCalendar(timeZone: newYork).date(byAdding: .month, value: -n, to: at(5, 21))!
        return (0..<3).map { ImportPhoto(id: "\(n)-\($0)", takenAt: night.addingTimeInterval(Double($0) * 900),
                                         latitude: westlight.latitude, longitude: westlight.longitude, accuracy: 10) }
    }
    /// A night on each day, at one place then the other: five at one spot would look like home.
    private func nights(_ days: [Int], _ a: ImportPlace, _ b: ImportPlace) -> [ImportPhoto] {
        days.enumerated().flatMap { photos($1, 21, at: $0.isMultiple(of: 2) ? a : b) }
    }
    /// Skips every card and says which nights came up.
    private func skipThrough(_ m: NightImportModel) async -> [String] {
        var dates: [String] = []
        while case .card(let card) = m.phase {
            dates.append(card.date)
            await m.skip()
        }
        return dates
    }

    /// Five nights in the past 3 months are enough. The older one waits for "Look further back".
    func testItStopsAtThreeMonthsWhenThatsEnough() async {
        let recent = nights([1, 3, 5, 8, 10], dante, westlight)
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, recent + monthsBack(5)), places(dante, westlight))
        await m.scan()
        let first = await skipThrough(m)
        XCTAssertEqual(first, ["2026-12-10", "2026-12-08", "2026-12-05", "2026-12-03", "2026-12-01"])
        XCTAssertEqual(m.phase, .done)
        XCTAssertTrue(m.hasOlder)
        await m.lookFurtherBack()
        let older = await skipThrough(m)
        XCTAssertEqual(older, ["2026-07-05"])
        XCTAssertEqual(m.phase, .done)
        XCTAssertFalse(m.hasOlder)
        await m.lookFurtherBack()
        XCTAssertEqual(m.phase, .done, "nothing older is left")
    }

    /// "Want to look further back?" is answered by the main button, with Done as a link under it.
    /// With nothing older left, Done is the main button.
    func testTheMainButtonAnswersTheLastScreensTitle() async throws {
        let recent = nights([1, 3, 5, 8, 10], dante, westlight)
        let m = model(FakeCalendar(.allowed), FakePhotos(.allowed, recent + monthsBack(5)), places(dante, westlight))
        await m.scan()
        _ = await skipThrough(m)
        XCTAssertTrue(m.hasOlder)
        /// The button's width on the last screen: the main button fills the row, a link doesn't.
        func width(_ label: String) throws -> CGFloat? {
            var found: CGFloat?
            try ScreenElements.read(ImportNightsView(model: AppModel(), auth: AuthModel(), isPresented: .constant(true),
                                                     imports: m)) { elements in
                found = ScreenElements.button(label, in: elements)?.accessibilityFrame.width
            }
            return found
        }
        XCTAssertGreaterThan(try XCTUnwrap(width(ImportNightsView.olderAction)), 300)
        XCTAssertLessThan(try XCTUnwrap(width("Done")), 300)
        await m.lookFurtherBack()
        _ = await skipThrough(m)
        XCTAssertFalse(m.hasOlder)
        XCTAssertNil(try width(ImportNightsView.olderAction))
        XCTAssertGreaterThan(try XCTUnwrap(width("Done")), 300)
    }

    /// Too few nights in the past 3 months, so it goes further back by itself, up to 2 years.
    func testItGoesFurtherBackWhenOnlyAFewTurnUp() async {
        let library = FakePhotos(.allowed, photos(10, 21, at: dante) + monthsBack(5) + monthsBack(20) + monthsBack(30))
        let m = model(FakeCalendar(.denied), library, places(dante, westlight))
        await m.scan()
        let found = await skipThrough(m)
        XCTAssertEqual(found, ["2026-12-10", "2026-07-05", "2025-04-05"], "30 months ago is past the limit")
        XCTAssertFalse(m.hasOlder)
    }

    /// A night whose places can't be named isn't shown, so it doesn't count as one that turned up:
    /// here, plans at a place Apple Maps doesn't know.
    func testNightsWithNoPlaceDontCountTowardEnough() async {
        let plans = [1, 3, 5, 8, 10].map { event("Dinner \($0)", $0, location: "Nowhere") }
        let m = model(FakeCalendar(.allowed, plans), FakePhotos(.allowed, monthsBack(5)), places(westlight))
        await m.scan()
        let found = await skipThrough(m)
        XCTAssertEqual(found, ["2026-07-05"])
    }

    /// Photos with no bar or restaurant near them are a night at someone's place. Those are shown,
    /// so they do count, and older nights wait for "Look further back".
    func testNightsAtSomeonesPlaceCountTowardEnough() async throws {
        func home(_ latitude: Double) -> ImportPlace {
            ImportPlace(name: "Home", category: .other, subtype: nil, area: nil, latitude: latitude, longitude: -75.5)
        }
        let recent = nights([1, 3, 5, 8, 10], home(41.5), home(41.9))
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, recent + monthsBack(5)), places(westlight))
        await m.scan()
        XCTAssertEqual(try card(m).stops.map(\.place.subtype), [PrivatePlace.subtype])
        let found = await skipThrough(m)
        XCTAssertEqual(found, ["2026-12-10", "2026-12-08", "2026-12-05", "2026-12-03", "2026-12-01"])
        XCTAssertTrue(m.hasOlder)
    }

    /// The last night so far can't be looked up. Older ones can still be tried.
    func testAFailedNightDoesntHoldUpOlderOnes() async throws {
        let maps = places(dante, westlight)
        let recent = nights([1, 3, 5, 8], dante, westlight)
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, recent + monthsBack(5) + monthsBack(8)), maps)
        m.nightsAhead = 0   // its own lookup, when its turn comes, is what fails here
        await m.scan()
        for _ in 0..<3 { await m.skip() }
        maps.offline = true
        await m.skip()
        XCTAssertEqual(m.phase, .lookupFailed)
        XCTAssertTrue(m.canTryAnother, "it's the last one so far, but there's an older one")
        maps.offline = false
        await m.tryAnother()
        XCTAssertEqual(try card(m).date, "2026-04-05")
        await m.skip()
        XCTAssertEqual(try card(m).date, "2026-07-05", "the night that failed comes back last")
        XCTAssertFalse(m.canTryAnother)
    }

    /// VoiceOver moves to the top for a new night, not on every change to this one.
    func testEditingACardIsStillTheSameScreen() async throws {
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 21, at: dante) + photos(8, 21, at: dante)),
                      places(dante))
        await m.scan()
        let first = m.phase.screenId
        m.setTitle("Friday dinner")
        XCTAssertEqual(m.phase.screenId, first)
        await m.skip()
        XCTAssertNotEqual(m.phase.screenId, first)
    }

    /// The event's own name stays on the phone: only the place in its location is looked up.
    func testOnlyThePlaceNameIsLookedUpForAnEvent() async throws {
        let maps = places(dante)
        let m = model(FakeCalendar(.allowed, [event("Sarah's birthday", 5, location: "Dante, 79 MacDougal St")]),
                      FakePhotos(.denied), maps)
        await m.scan()
        XCTAssertEqual(maps.names, ["Dante"])
        XCTAssertEqual(maps.spots, 0)
        XCTAssertEqual(try card(m).reason, "Sarah's birthday")
    }

    /// A dinner on a trip is looked up in its own city, and its place says where that is.
    func testATripIsLookedUpInItsOwnCity() async throws {
        let mohawk = ImportPlace(name: "Mohawk", category: .drinks, subtype: "Bar", area: "Austin, TX",
                                 latitude: 30.2696, longitude: -97.7365)
        let maps = places(mohawk)
        let m = model(FakeCalendar(.allowed, [event("Friday dinner", 4, location: "Mohawk, 912 Red River St, Austin, TX 78701")]),
                      FakePhotos(.denied), maps)
        await m.scan()
        XCTAssertEqual(maps.names, ["Mohawk, Austin, TX"], "never the street or the event's name")
        XCTAssertEqual(try card(m).stops.map(\.place), [mohawk])
    }

    func testThePlaceSearchStaysAroundWhereYouWereUnlessACityIsNamed() {
        let austin = ImportSpot(latitude: 30.27, longitude: -97.74)
        let around = AppleMapsImportPlaces.request(named: "Mohawk", city: nil, near: austin)
        XCTAssertEqual(around.naturalLanguageQuery, "Mohawk")
        XCTAssertEqual(around.region.center.latitude, 30.27, accuracy: 0.001)
        let named = AppleMapsImportPlaces.request(named: "Mohawk", city: "Austin, TX", near: nil)
        XCTAssertEqual(named.naturalLanguageQuery, "Mohawk, Austin, TX")
    }

    func testAnEventAndItsPhotosAreOneStop() async throws {
        let m = model(FakeCalendar(.allowed, [event("Dinner", 5, location: "Dante")]),
                      FakePhotos(.allowed, photos(5, 20, at: dante)), places(dante, reggio))
        await m.scan()
        let c = try card(m)
        XCTAssertEqual(c.stops.map(\.place.name), ["Dante"])
        XCTAssertEqual(c.reason, "Dinner · 3 photos")
    }

    // MARK: Changing the card

    func testChangingAndRemovingStops() async throws {
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 20, at: dante) + photos(5, 23, at: westlight)),
                      places(dante, reggio, westlight))
        await m.scan()
        var c = try card(m)
        XCTAssertEqual(c.stops.map(\.place.name), ["Dante", "Westlight"])
        m.change(c.stops[0].id, to: reggio)
        m.removeStop(c.stops[1].id)
        m.setTitle("Village night")
        c = try card(m)
        XCTAssertEqual(c.stops.map(\.place.name), ["Caffe Reggio"])
        XCTAssertEqual(c.title, "Village night")
        XCTAssertEqual(c.stops[0].photoIds, ["5-20-0", "5-20-1", "5-20-2"], "a changed place keeps its photos")
        // A place from Search, not among the alternatives, replaces it too.
        let searched = ImportPlace(name: "Bar Pisellino", category: .drinks, latitude: 40.7330, longitude: -74.0047)
        m.change(c.stops[0].id, to: searched)
        XCTAssertEqual(try card(m).stops.map(\.place.name), ["Bar Pisellino"])
        XCTAssertEqual(try card(m).stops[0].alternatives.first, reggio, "the guess it replaced can be picked again")
    }

    /// One bad bar on a great night: its take is its own, and goes into the flow with it.
    func testAStopCanHaveItsOwnTake() async throws {
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 20, at: dante) + photos(5, 23, at: westlight)
                                                        + photos(8, 21, at: dante)),
                      places(dante, reggio, westlight))
        await m.scan()
        m.setTake(try card(m).stops[0].id, .meh)
        await m.skip()
        XCTAssertTrue(try card(m).takes.isEmpty, "a take belongs to its own card")
        let ids = try card(m).stops.map(\.id)
        m.setTake(ids[0], .meh)
        m.setTake("gone", .meh)
        XCTAssertEqual(try card(m).takes, [ids[0]: .meh])
        m.change(ids[0], to: reggio)
        XCTAssertEqual(try card(m).takes, [ids[0]: .meh], "changing the place corrects Lore's guess, not the take")
        XCTAssertEqual(FlowState(importing: try card(m), username: "").stops.map(\.take), [.meh, nil])
        m.setTake(ids[0], nil)
        XCTAssertTrue(try card(m).takes.isEmpty, "back to the same as the night")
        m.setTake(ids[1], .fine)
        m.removeStop(ids[1])
        XCTAssertTrue(try card(m).takes.isEmpty, "it goes with its stop")
    }

    /// "You can re-rank any night from Nights." comes after a last card, so not when there were none.
    func testTheLastScreenKnowsWhetherThereWereCards() async {
        let m = model(FakeCalendar(.denied), FakePhotos(.allowed, photos(5, 21, at: dante)), places(dante))
        await m.scan()
        await m.skip()
        XCTAssertEqual(m.phase, .done)
        XCTAssertTrue(m.showedCard)
        let none = model(FakeCalendar(.denied), FakePhotos(.allowed), places(dante))
        await none.scan()
        XCTAssertEqual(none.phase, .done)
        XCTAssertFalse(none.showedCard)
    }

    // MARK: The night's name

    /// The calendar's name is filled in, ready to change. Photos alone have no name to give.
    func testTheEventsNameIsFilledInAndCanBeChanged() async throws {
        let calendar = FakeCalendar(.allowed, [event("Friday dinner", 4, location: "Dante")])
        let m = model(calendar, FakePhotos(.allowed, photos(8, 21, at: westlight)), places(dante, westlight))
        await m.scan()
        XCTAssertEqual(try card(m).title, "", "the usual name, for a night from photos")
        XCTAssertFalse(try card(m).namedFromCalendar)
        await m.skip()
        XCTAssertEqual(try card(m).title, "Friday dinner")
        XCTAssertTrue(try card(m).namedFromCalendar)
        m.setTitle("Friday dinner with Sam")
        XCTAssertEqual(try card(m).title, "Friday dinner with Sam")
        XCTAssertFalse(try card(m).namedFromCalendar)
        m.setTitle("")
        XCTAssertEqual(try card(m).title, "", "cleared stays cleared")
    }

    /// Two events in one night: the first one names it, until its stop is removed.
    func testTheNameGoesWithTheStopItCameFrom() async throws {
        let dinner = event("Friday dinner", 4, location: "Dante")
        let party = ImportEvent(id: "2", title: "Rooftop birthday", startsAt: at(4, 22), endsAt: at(4, 23),
                                location: "Westlight")
        func cardWithBoth() async throws -> NightImportModel {
            // Edits to a suggested night are kept for next time: each of these starts without any.
            ImportEditStore(defaults: defaults, userId: { "user-a" }).save(nil, for: "2026-12-04")
            let m = model(FakeCalendar(.allowed, [dinner, party]), FakePhotos(.denied), places(dante, westlight))
            await m.scan()
            XCTAssertEqual(try card(m).stops.map(\.place.name), ["Dante", "Westlight"])
            XCTAssertEqual(try card(m).title, "Friday dinner")
            return m
        }
        let m = try await cardWithBoth()
        m.removeStop(try card(m).stops[0].id)
        XCTAssertEqual(try card(m).title, "Rooftop birthday")
        m.removeStop(try card(m).stops[0].id)
        XCTAssertEqual(try card(m).title, "")

        let renamed = try await cardWithBoth()
        renamed.setTitle("Big Friday")
        renamed.removeStop(try card(renamed).stops[0].id)
        XCTAssertEqual(try card(renamed).title, "Big Friday", "a name the person typed stays")
    }

    // MARK: Into the add flow

    /// `title` nil leaves the name the card starts with.
    private func importCard(title: String? = nil) -> ImportCard {
        var card = ImportCard(date: "2026-12-05", stops: [
            MatchedStop(id: "1", place: reggio, alternatives: [], arrivedAt: at(5, 20, 10), photoCount: 3,
                        eventTitle: "Sarah's birthday", photoIds: ["r1", "r2", "r3"]),
            MatchedStop(id: "2", place: westlight, alternatives: [dante], arrivedAt: at(6, 0, 40), photoCount: 2,
                        eventTitle: nil, photoIds: ["w1", "w2"]),
        ])
        if let title { card.title = title }
        return card
    }

    func testAKeptNightFillsInTheFlow() {
        let flow = FlowState(importing: importCard(), username: "maya")
        XCTAssertEqual(flow.phase, "rank")
        XCTAssertEqual(flow.date, "2026-12-05")
        XCTAssertEqual(flow.title, "Sarah's birthday", "the event's name, unless it was changed on the card")
        XCTAssertEqual(flow.stops.map(\.name), ["Caffe Reggio", "Westlight"])
        XCTAssertEqual(flow.stops.map(\.category), [.dinner, .drinks])
        XCTAssertEqual(flow.stops.map(\.timeMinutes), [20 * 60, 30])
        XCTAssertEqual(flow.stops.map(\.area), ["New York, NY", "Brooklyn, NY"])
        XCTAssertEqual(flow.stops[1].latitude, westlight.latitude)
        XCTAssertFalse(flow.stops.contains(where: \.pending))
        XCTAssertNil(flow.taggedFromNightId)

        XCTAssertEqual(FlowState(importing: importCard(title: " "), username: "maya").title,
                       "Maya's Saturday night", "a cleared name gets the usual one")
        XCTAssertEqual(FlowState(importing: importCard(title: " Two\nbars "), username: "").title, "Two bars")
        XCTAssertEqual(FlowState(importing: importCard(title: "Two bars"), username: "").title, "Two bars")
    }

    /// "Rank every stop" is the full ranking: it finishes only with every stop, and the night,
    /// ranked. (One take for the night is the usual way: ImportedNightRankTests.)
    func testRankEveryStopRanksEveryStopOfAKeptNight() throws {
        let flow = FlowState(importing: importCard(), username: "maya")
        let session = RankSession(flow: flow, db: AppDatabase())
        session.rankEveryStop()
        XCTAssertEqual(session.progress.total, 3)
        session.beginSearch(.loved)
        XCTAssertFalse(session.finished)
        session.beginSearch(.fine)
        XCTAssertFalse(session.finished, "the night itself is ranked too")
        session.beginSearch(.loved)
        XCTAssertTrue(session.finished)
        let night = try XCTUnwrap(session.work.evenings[session.eveningId])
        XCTAssertEqual(night.date, "2026-12-05")
        let saved = night.stopIds.compactMap { session.work.items[$0] }
        XCTAssertEqual(saved.map(\.name), ["Caffe Reggio", "Westlight"], "12:30 AM comes after 8 PM")
        XCTAssertEqual(saved.map(\.bucket), [.loved, .fine])
        for stop in saved { XCTAssertEqual(session.work.catRanks[stop.category], [stop.id]) }
        XCTAssertEqual(session.work.eveningRank, [night.id])
    }

    /// Usernames are lowercase, and a night's name starts with a capital.
    func testTheUsualNameStartsWithACapital() {
        func name(_ username: String) -> String { autoTitle(date: "2026-12-05", username: username) }
        XCTAssertEqual(name("sam"), "Sam's Saturday night")
        XCTAssertEqual(name(" james "), "James' Saturday night")
        XCTAssertEqual(name("jordanLee"), "JordanLee's Saturday night", "only the first letter changes")
        XCTAssertEqual(name("_sam"), "_sam's Saturday night")
        XCTAssertEqual(name(""), "Your Saturday night")
    }

    /// Keeping one must not replace a night the person is in the middle of logging.
    func testASuggestedNightNeverBecomesTheDraft() {
        XCTAssertFalse(LogDraftSession.keepsDraft(FlowState(importing: importCard(), username: "")))
        XCTAssertTrue(LogDraftSession.keepsDraft(FlowState()))
    }

    // MARK: Screens

    private func cardView(_ card: ImportCard) -> some View {
        XLLayoutProbe.flowPage(
            ImportCardView(card: card, defaultTitle: "Maya's Saturday night", title: .constant(""),
                           onChangeStop: { _, _ in }, onRemoveStop: { _ in }, onTake: { _, _ in }, onKeep: {},
                           onSkip: {}, onClose: {}, photos: NoImages()))
    }
    /// Nothing reads this Mac's photos.
    private struct NoImages: ImportPhotoImages {
        func thumbnail(_ id: String) async -> UIImage? { nil }
        func image(_ id: String) async -> UIImage? { nil }
    }
    private var sources: some View {
        XLLayoutProbe.flowPage(ImportSourcesView(calendar: .denied, photos: .notAsked, onCalendar: {}, onPhotos: {},
                                                 onFind: {}, onClose: {}))
    }

    /// #335 finding 75: a source that's off says so, with "Open Settings" beside it.
    func testASourceThatIsOffSaysSoWithOpenSettings() {
        XCTAssertEqual(ImportSourcesView.sourceLine("When and where", access: .denied),
                       "Off for Lore. Turn it on in the Settings app.")
        XCTAssertEqual(ImportSourcesView.deniedAction, "Open Settings")
    }

    func testButtonsSitBelowTheContent() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            XLLayoutProbe.assertButtonsBelowScroll(cardView(importCard()), size: size, buttonArea: 90, "card at \(size)")
            XLLayoutProbe.assertButtonsBelowScroll(sources, size: size, "sources at \(size)")
        }
    }

    func testButtonsScrollWithTheContentAtAccessibilitySizes() throws {
        let bottom = XLLayoutProbe.phone.height - XLLayoutProbe.pagePadding
        for (name, screen) in [("card", AnyView(cardView(importCard()))), ("sources", AnyView(sources))] {
            let main = try XCTUnwrap(XLLayoutProbe.scrollViews(screen, size: .accessibility3).first, name)
            XCTAssertGreaterThan(main.frame.maxY, bottom - 40, "\(name): a pinned bar takes the bottom (\(main.frame))")
            XCTAssertGreaterThan(main.contentHeight, main.frame.height, "\(name) should scroll")
        }
    }

    func testCardCopy() {
        XCTAssertEqual(ImportCardView.dateLine("2026-12-05"), "Saturday, Dec 5, 2026")
        XCTAssertEqual(ImportCardView.stopLine(importCard().stops[0]), "8 PM · 3 photos")
        XCTAssertEqual(ImportNightsView.doneDetail(kept: 1), "You added 1 night. It's in your rankings.")
        // A night that didn't save is never counted as being in your rankings.
        XCTAssertEqual(ImportNightsView.doneDetail(kept: 3, unsaved: 1),
                       "You added 2 nights. They're in your rankings. 1 night hasn't saved yet. Lore keeps it on this phone and sends it when you're back online.")
        let none = ImportNightsView.doneDetail(kept: 1, unsaved: 1)
        XCTAssertFalse(none.contains("rankings"), none)
        // Finding nothing and skipping everything read differently.
        XCTAssertEqual(ImportNightsView.doneTitle(kept: 0), "Nothing to suggest")
        XCTAssertEqual(ImportNightsView.doneTitle(kept: 0, hasSkipped: true), "All caught up")
        XCTAssertNotEqual(ImportNightsView.doneDetail(kept: 0), ImportNightsView.doneDetail(kept: 0, hasSkipped: true))
        XCTAssertEqual(ImportNightsView.doneDetail(kept: 0),
                       "Lore looked through the past 2 years and didn't find any nights out. You can log any night yourself with the + button.")
        // Stopped with older nights left: never "All caught up".
        XCTAssertEqual(ImportNightsView.doneTitle(kept: 2, hasOlder: true), "Want to look further back?")
        XCTAssertEqual(ImportNightsView.doneDetail(kept: 2, hasOlder: true),
                       "You added 2 nights. They're in your rankings. Lore has older nights to suggest too.")
        XCTAssertEqual(ImportNightsView.doneDetail(kept: 0, hasSkipped: true, hasOlder: true),
                       "Lore has older nights to suggest too.")
        XCTAssertTrue(ImportSourcesView.subtitle.contains("the past 3 months"), ImportSourcesView.subtitle)
        XCTAssertTrue(ImportSourcesView.privacyNote.contains("Apple Maps"), "says what leaves the phone")
        XCTAssertTrue(ImportSourcesView.photosDetail.contains("stay on your phone"), ImportSourcesView.photosDetail)
        XCTAssertEqual([ImportCardView.keepAction, AddPlaceSheet.action, ImportCardView.skipAction],
                       ["Keep and rank →", "Add a place", "Not a night out"])
        XCTAssertEqual(ImportCardView.mapCaption, "Tap a photo to see them all")
        XCTAssertEqual(ImportSourcesView.title, "Add past nights")
    }
}
