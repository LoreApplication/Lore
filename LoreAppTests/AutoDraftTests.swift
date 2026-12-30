import XCTest
import SwiftUI
import UIKit
import Photos
import LoreCore
@testable import LoreApp

/// "The night writes itself": the morning draft in the debrief (`AutoDraftModel`), on fixture
/// visits, photos and places (`FixtureNightDraftSources`). No Core Location, PhotoKit or MapKit.
@MainActor
final class AutoDraftTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private let night = "2026-12-12"

    private func at(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: mi))!
    }

    private let leBain = (lat: 40.7410, lon: -74.0080)
    private let pacha = (lat: 40.7630, lon: -73.9970)
    private let home = (lat: 40.7200, lon: -73.9500)
    private let grill = (lat: 40.7350, lon: -74.0300)

    private func north(_ p: (lat: Double, lon: Double), _ meters: Double) -> (lat: Double, lon: Double) {
        (p.lat + meters / 111_320, p.lon)
    }

    private func visit(_ p: (lat: Double, lon: Double), _ from: Date, _ to: Date?) -> DraftVisit {
        DraftVisit(arrival: from, departure: to, latitude: p.lat, longitude: p.lon)
    }

    private func place(_ name: String, _ category: LoreCore.Category, _ p: (lat: Double, lon: Double)) -> DraftPlaceCandidate {
        DraftPlaceCandidate(name: name, category: category, latitude: p.lat, longitude: p.lon, area: "New York, NY")
    }

    /// A short dinner (18 minutes, "Were you here?"), Le Bain, Pacha, then home.
    private var visits: [DraftVisit] {
        [visit(grill, at(12, 22, 5), at(12, 22, 23)),
         visit(leBain, at(12, 22, 58), at(13, 0, 55)),
         visit(pacha, at(13, 1, 8), at(13, 3, 40)),
         visit(home, at(13, 4, 20), nil)]
    }

    private var photos: [DraftPhoto] {
        (0..<6).map { DraftPhoto(id: "bain-\($0)", takenAt: at(12, 23, 10 + $0 * 5),
                                 latitude: leBain.lat, longitude: leBain.lon) }
        + (0..<8).map { DraftPhoto(id: "pacha-\($0)", takenAt: at(13, 1, 30).addingTimeInterval(Double($0) * 600),
                                   latitude: pacha.lat, longitude: pacha.lon) }
    }

    private var places: [DraftPlaceCandidate] {
        [place("The Standard Grill", .dinner, north(grill, 20)),
         place("Le Bain", .club, north(leBain, 25)),
         place("The Standard, High Line", .other, leBain),
         place("Pacha", .club, north(pacha, 30))]
    }

    private var images: [String: UIImage] {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        return Dictionary(uniqueKeysWithValues: photos.map { ($0.id, image) })
    }

    private func sources(visits: [DraftVisit]? = nil, photoAccess: DraftPhotoAccess = .allowed,
                         grants: DraftPhotoAccess = .allowed, places: [DraftPlaceCandidate]? = nil) -> FixtureNightDraftSources {
        FixtureNightDraftSources(visits: visits ?? self.visits, photos: photos, photoAccess: photoAccess,
                                 grants: grants, places: places ?? self.places, images: images)
    }

    private func model(_ sources: FixtureNightDraftSources) -> AutoDraftModel {
        AutoDraftModel(nightDate: night, sources: sources, calendar: calendar, now: { self.at(13, 10, 42) })
    }

    // MARK: Building the draft

    func testSaturdayNightDraftsItself() async {
        let draft = model(sources())
        await draft.build()
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(draft.stops.map(\.name), ["The Standard Grill", "Le Bain", "Pacha"])
        XCTAssertEqual(draft.stops.map(\.isSure), [false, true, true], "18 minutes at dinner: Were you here?")
        XCTAssertEqual(draft.summary, "Le Bain 11 PM → Pacha 1:10 AM · 12 photos", "6 + 6: what New night out takes")
        XCTAssertEqual(draft.sourceLine, "Sat, Dec 12 · from your phone's visits and photos")
        XCTAssertEqual(draft.stops[1].alternatives.map(\.name), ["The Standard, High Line"])
        XCTAssertEqual(draft.meta(of: draft.stops[1]), "Club · 1 h 57 min · 6 photos")
        XCTAssertEqual(draft.thumbnails.count, AutoDraftModel.stripCount + 1, "every square the strip can show is loaded")
    }

    /// BUG-DEC23-46: the library was only read from 6 PM, so the afternoon's photos never made a stop.
    func testTheAfternoonsPhotosAreOnTheDraftFromTwoPM() async {
        func taken(_ hour: Int, _ minute: Int) -> DraftPhoto {
            DraftPhoto(id: "\(hour):\(minute)", takenAt: at(12, hour, minute), latitude: 40.7300, longitude: -73.9800)
        }
        let from = sources(places: places + [place("Veselka", .dinner, (lat: 40.7300, lon: -73.9800))])
        from.photoList += [taken(13, 59), taken(14, 0), taken(14, 10), taken(14, 20)]
        let draft = model(from)
        await draft.build()
        XCTAssertEqual(draft.stops.map(\.name), ["Veselka", "The Standard Grill", "Le Bain", "Pacha"])
        XCTAssertEqual(draft.stops.first?.photoIds, ["14:0", "14:10", "14:20"], "from 2 PM on the dot")
        XCTAssertEqual(NightDraftDismissalStore.windowPhotoIds(nightDate: night, sources: from, calendar: calendar).count,
                       photos.count + 3, "and Not a night out remembers the same photos")
    }

    /// Launch audit #16: photos were allowed after answering, and the draft built from them asked
    /// everything again and put back the stop taken off.
    func testADraftBuiltAgainKeepsWhatWasAnswered() async throws {
        let from = sources(photoAccess: .denied)
        let draft = model(from)
        await draft.build()
        let dinner = try XCTUnwrap(draft.stops.first { $0.name == "The Standard Grill" })
        draft.answer(dinner.id, wasThere: true)
        let club = try XCTUnwrap(draft.stops.first { $0.name == "Pacha" })
        draft.remove(club.id)

        from.photoAccess = .allowed
        await draft.build()
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(draft.stops.map(\.name), ["The Standard Grill", "Le Bain"])
        XCTAssertEqual(draft.stops.first?.confirmed, true)
        XCTAssertFalse(draft.stops.contains { $0.asking })
        XCTAssertFalse(draft.photoIds.isEmpty, "the new photos are on it")
    }

    func testAConfirmedStopTheNewDraftDoesntHaveStaysOn() {
        func stop(_ id: String, _ name: String, _ hour: Int, confirmed: Bool = false) -> AutoDraftModel.ReviewStop {
            AutoDraftModel.ReviewStop(id: id, name: name, category: .drinks, area: nil, latitude: leBain.lat, longitude: leBain.lon,
                                      arrival: at(12, hour), departure: at(12, hour, 30), fromVisit: true, photoIds: [],
                                      isSure: false, confirmed: confirmed)
        }
        let kept = AutoDraftModel.keepingAnswers([stop("draft-0", "Le Bain", 20, confirmed: true)], takenOff: [],
                                                 in: [stop("draft-0", "Pacha", 23)], build: 2)
        XCTAssertEqual(kept.map(\.name), ["Le Bain", "Pacha"])
        XCTAssertEqual(kept.map(\.confirmed), [true, false])
        XCTAssertEqual(Set(kept.map(\.id)).count, 2, "both were draft-0")
    }

    func testOnlyShortOrUnmatchedStopsFallBackToThePlainPrompt() async {
        // Only the 18-minute dinner, and nowhere matched for anything else.
        let draft = model(sources(visits: [visit(grill, at(12, 22, 5), at(12, 22, 23))], photoAccess: .denied))
        await draft.build()
        XCTAssertEqual(draft.phase, .nothing)
    }

    func testANightWithNoPlaceAtAnyStopDraftsAsSomeonesPlace() async throws {
        let draft = model(sources(places: []))
        await draft.build()
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertFalse(draft.stops.isEmpty)
        XCTAssertTrue(draft.stops.allSatisfy { $0.isPrivatePlace && $0.asking && $0.asked == nil })
        XCTAssertEqual(Set(draft.stops.map(\.name)), [PrivatePlace.defaultName], "no name from the street")
        draft.answer(draft.stops[0].id, wasThere: true)
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.stops.map(\.subtype), [PrivatePlace.subtype])
        XCTAssertNil(flow.stops.first?.latitude)
        XCTAssertNil(flow.stops.first?.longitude)
    }

    /// Location and photos off, but the calendar had Employees Only at 11: a "Were you here?"
    /// draft named by the calendar, titled by the event.
    func testTheCalendarAloneDraftsAnAskedStop() async throws {
        let eo = (lat: 40.7339, lon: -74.0055)
        let none = sources(visits: [], photoAccess: .denied,
                           places: [DraftPlaceCandidate(name: "Employees Only", category: .drinks,
                                                        latitude: eo.lat, longitude: eo.lon)])
        none.eventList = [ImportEvent(id: "e1", title: "WV Holiday Bar Crawl", startsAt: at(12, 23), endsAt: at(13, 1),
                                      location: "Employees Only, 510 Hudson St", latitude: eo.lat, longitude: eo.lon)]
        XCTAssertTrue(AutoDraftModel.hasMaterial(nightDate: night, sources: none, calendar: calendar, now: at(13, 10)))
        let draft = model(none)
        await draft.build()
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(draft.stops.map(\.name), ["Employees Only"])
        XCTAssertEqual(draft.stops.map(\.isSure), [false], "a plan, not proof: Were you here?")
        XCTAssertEqual(draft.sourceLine, "Sat, Dec 12 · from your calendar")
        draft.answer(draft.stops[0].id, wasThere: true)
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(flow.stops.map(\.name), ["Employees Only"])
    }

    /// #288 audit: the night took the first event's title even when the person answered No to
    /// that event's "Were you here?". A plan they didn't go to doesn't name the night.
    func testAnEventAnsweredNoDoesNotTitleTheNight() async throws {
        let eo = (lat: 40.7339, lon: -74.0055)
        let event = ImportEvent(id: "e1", title: "WV Holiday Bar Crawl", startsAt: at(12, 20), endsAt: at(12, 21, 30),
                                location: "Employees Only, 510 Hudson St", latitude: eo.lat, longitude: eo.lon)

        let no = sources()
        no.eventList = [event]
        let skipped = model(no)
        await skipped.build()
        XCTAssertEqual(skipped.stops.first?.name, "Employees Only", "the plan is asked about first")
        XCTAssertEqual(skipped.stops.first?.isSure, false)
        let skippedFirst = try XCTUnwrap(skipped.stops.first)
        skipped.answer(skippedFirst.id, wasThere: false)
        let made = await skipped.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.title, "Le Bain, then Pacha", "named by the stops, not the skipped plan")

        let yes = sources()
        yes.eventList = [event]
        let went = model(yes)
        await went.build()
        let wentFirst = try XCTUnwrap(went.stops.first)
        went.answer(wentFirst.id, wasThere: true)
        let madeYes = await went.makeFlow()
        let flowYes = try XCTUnwrap(madeYes)
        XCTAssertEqual(flowYes.title, "WV Holiday Bar Crawl")
    }

    /// "Log last night" must not wait on EventKit on the main thread: the check that decides
    /// whether to offer a draft, and the draft itself, read the calendar the background way, and
    /// get the same answer as the blocking read.
    func testLogLastNightReadsTheCalendarOffTheMainThread() async {
        let eo = (lat: 40.7339, lon: -74.0055)
        let none = sources(visits: [], photoAccess: .denied,
                           places: [DraftPlaceCandidate(name: "Employees Only", category: .drinks,
                                                        latitude: eo.lat, longitude: eo.lon)])
        none.eventList = [ImportEvent(id: "e1", title: "WV Holiday Bar Crawl", startsAt: at(12, 23), endsAt: at(13, 1),
                                      location: "Employees Only, 510 Hudson St", latitude: eo.lat, longitude: eo.lon)]
        let offered = await AutoDraftModel.hasMaterialAsync(nightDate: night, sources: none, calendar: calendar,
                                                            now: at(13, 10))
        XCTAssertTrue(offered, "a calendar-only night still gets its draft")
        XCTAssertEqual(none.backgroundEventReads, 1)
        XCTAssertEqual(none.blockingEventReads, 0, "the tap must not read the calendar on the main thread")
        let draft = model(none)
        await draft.build()
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(none.backgroundEventReads, 2)
        XCTAssertEqual(none.blockingEventReads, 0, "building the draft doesn't block on the calendar either")
    }

    func testTheOffMainCheckAgreesWhenThereIsNothingToDraft() async {
        let none = sources(visits: [], photoAccess: .denied)
        let offered = await AutoDraftModel.hasMaterialAsync(nightDate: night, sources: none, calendar: calendar,
                                                            now: at(13, 10))
        XCTAssertFalse(offered)
        XCTAssertEqual(none.blockingEventReads, 0)
    }

    func testWithoutLocationOrPhotosThereIsNoDraft() async {
        let none = sources(visits: [], photoAccess: .denied)
        XCTAssertFalse(AutoDraftModel.hasMaterial(nightDate: night, sources: none, calendar: calendar,
                                                  now: at(13, 10)))
        let draft = model(none)
        await draft.build()
        XCTAssertEqual(draft.phase, .nothing)
    }

    func testPhotosAloneCanDraftTheNight() async {
        let photosOnly = sources(visits: [])
        XCTAssertTrue(AutoDraftModel.hasMaterial(nightDate: night, sources: photosOnly, calendar: calendar,
                                                 now: at(13, 10)))
        let draft = model(photosOnly)
        await draft.build()
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(draft.stops.map(\.name), ["Le Bain", "Pacha"])
        XCTAssertEqual(draft.sourceLine, "Sat, Dec 12 · from your photos")
    }

    func testAStopWithNoPlaceGetsItsStreetAndAsks() async {
        // A long stay at a friend's apartment: no place nearby, so it's dashed with the street.
        let friend = (lat: 40.7500, lon: -73.9800)
        let draft = model(sources(visits: visits + [visit(friend, at(12, 19), at(12, 21))]))
        await draft.build()
        XCTAssertEqual(draft.stops.first?.name, "W 13th St")
        XCTAssertEqual(draft.stops.first?.isSure, false)
        XCTAssertEqual(draft.stops.first?.category, .other)
    }

    // MARK: Photos, asked in context

    func testPhotosAreAskedForOnTheDraftAndThenUsed() async {
        let src = sources(photoAccess: .notAsked)
        let draft = model(src)
        await draft.build()
        XCTAssertEqual(draft.photoAccess, .notAsked, "the card shows the photo ask")
        XCTAssertEqual(draft.photoIds, [], "no photos read before access")
        XCTAssertEqual(src.photoAsks, 0, "building the draft never shows iOS's prompt by itself")

        await draft.allowPhotos()
        XCTAssertEqual(src.photoAsks, 1)
        XCTAssertEqual(draft.photoAccess, .allowed)
        XCTAssertEqual(draft.photoIds.count, 12, "6 at Le Bain and 6 of Pacha's 8")
    }

    /// One visit, whose first place lookup waits until the test lets it go.
    private final class SlowFirstLookup: NightDraftSources {
        let visit: DraftVisit
        let old: DraftPlaceCandidate, new: DraftPlaceCandidate
        var photoAccess: DraftPhotoAccess = .notAsked
        private(set) var held: CheckedContinuation<Void, Never>?
        private var lookups = 0

        init(visit: DraftVisit, old: DraftPlaceCandidate, new: DraftPlaceCandidate) {
            self.visit = visit
            self.old = old
            self.new = new
        }

        func visits() -> [DraftVisit] { [visit] }
        func photos(in window: DateInterval) -> [DraftPhoto] { [] }
        func requestPhotoAccess() async -> DraftPhotoAccess {
            photoAccess = .allowed
            return .allowed
        }
        func places(near latitude: Double, _ longitude: Double) async -> [DraftPlaceCandidate] {
            lookups += 1
            guard lookups == 1 else { return [new] }
            await withCheckedContinuation { held = $0 }
            return [old]
        }
        func streetName(near latitude: Double, _ longitude: Double) async -> String? { nil }
        func thumbnail(for photoId: String) async -> UIImage? { nil }
        func image(for photoId: String) async -> UIImage? { nil }
    }

    /// Photos turned on while the first draft was still looking places up: that older draft came in
    /// last and put its stops over the newer one's, and over anything answered on it.
    func testAnOlderBuildNeverReplacesANewerOne() async {
        let src = SlowFirstLookup(visit: visit(leBain, at(12, 22, 58), at(13, 0, 55)),
                                  old: place("Old Guess", .drinks, leBain), new: place("Le Bain", .club, leBain))
        let draft = AutoDraftModel(nightDate: night, sources: src, calendar: calendar, now: { self.at(13, 10, 42) })
        let first = Task { await draft.build() }
        while src.held == nil { await Task.yield() }
        await draft.allowPhotos()
        XCTAssertEqual(draft.stops.map(\.name), ["Le Bain"])
        src.held?.resume()
        await first.value
        XCTAssertEqual(draft.stops.map(\.name), ["Le Bain"])
        XCTAssertEqual(draft.phase, .ready)
    }

    func testDeniedPhotosKeepTheVisitsDraft() async {
        let src = sources(photoAccess: .notAsked, grants: .denied)
        let draft = model(src)
        await draft.build()
        await draft.allowPhotos()
        XCTAssertEqual(draft.photoAccess, .denied)
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(draft.summary, "Le Bain 11 PM → Pacha 1:10 AM")
    }

    /// #335 finding 75: nothing said photo access was off. The note's button opens Settings, and
    /// photos turned on there join the draft.
    func testPhotosTurnedOnInSettingsJoinTheDraft() async {
        let src = sources(photoAccess: .denied)
        let draft = model(src)
        await draft.build()
        XCTAssertEqual(draft.photoAccess, .denied, "the card shows the note")

        await draft.refreshPhotoAccess()
        XCTAssertEqual(draft.photoIds, [], "still off: nothing changes")

        src.photoAccess = .allowed
        await draft.refreshPhotoAccess()
        XCTAssertEqual(draft.photoAccess, .allowed)
        XCTAssertEqual(draft.photoIds.count, 12)
        XCTAssertEqual(src.photoAsks, 0, "iOS's prompt never comes up")
    }

    /// The note adds to the card.
    func testTheCardSaysPhotoAccessIsOff() {
        func height(_ draft: AutoDraftModel) -> CGFloat {
            let card = VStack(alignment: .leading, spacing: 0) {
                NightDraftCard(draft: draft, onReview: { _ in }, onNotANightOut: {})
            }
            return UIHostingController(rootView: card)
                .sizeThatFits(in: CGSize(width: 345, height: CGFloat.greatestFiniteMagnitude)).height
        }
        XCTAssertGreaterThan(height(AutoDraftShots.draft(photoAccess: .denied, withPhotos: false)),
                             height(AutoDraftShots.draft(photoAccess: .allowed, withPhotos: false)) + 60)
    }

    /// Noah, Dec 24: with nothing to draft there's no "Did you go out last night?" screen any more.
    func testADraftThatComesToNothingSaysSoAndAsksNothing() throws {
        var told = 0
        let card = NightDraftCard(draft: AutoDraftShots.nothing(), onReview: { _ in }, onNotANightOut: {},
                                  onNothing: { told += 1 })
        try ScreenElements.read(card) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertFalse(labels.contains { $0.contains("Log last night") || $0.contains("Nothing to log") }, "\(labels)")
        }
        XCTAssertGreaterThan(told, 0)
    }

    /// The morning's draft is worked out before it comes up, and only comes up when there is one.
    func testTheDraftIsReadyBeforeItComesUp() async {
        let none = await model(sources(visits: [], photoAccess: .denied)).isReady(within: 5)
        XCTAssertFalse(none)
        let some = AutoDraftShots.draft()
        let ready = await some.isReady(within: 5)
        XCTAssertTrue(ready)
    }

    func testPhotoLibraryStatusMapping() {
        XCTAssertEqual(DeviceNightDraftSources.access(.notDetermined), .notAsked)
        XCTAssertEqual(DeviceNightDraftSources.access(.authorized), .allowed)
        XCTAssertEqual(DeviceNightDraftSources.access(.limited), .allowed, "limited access works too")
        XCTAssertEqual(DeviceNightDraftSources.access(.denied), .denied)
        XCTAssertEqual(DeviceNightDraftSources.access(.restricted), .denied)
    }

    // MARK: Editing on the card

    func testWereYouHereYesKeepsTheStopAndNoTakesItOff() async {
        let draft = model(sources())
        await draft.build()
        XCTAssertEqual(draft.includedStops.map(\.name), ["Le Bain", "Pacha"])
        draft.answer("draft-0", wasThere: true)
        XCTAssertEqual(draft.includedStops.map(\.name), ["The Standard Grill", "Le Bain", "Pacha"])
        XCTAssertEqual(draft.summary, "The Standard Grill 10:05 PM → Le Bain 11 PM → Pacha 1:10 AM · 12 photos")

        let other = model(sources())
        await other.build()
        other.answer("draft-0", wasThere: false)
        XCTAssertEqual(other.stops.map(\.name), ["Le Bain", "Pacha"])
    }

    func testChangeFixesAWrongMatch() async {
        let draft = model(sources())
        await draft.build()
        let bain = draft.stops[1]
        draft.change(bain.id, to: bain.alternatives[0])
        XCTAssertEqual(draft.stops[1].name, "The Standard, High Line")
        XCTAssertEqual(draft.stops[1].category, .other)
        XCTAssertEqual(draft.stops[1].alternatives.map(\.name), ["Le Bain"], "the old match can be picked back")
        XCTAssertTrue(draft.stops[1].included)
        XCTAssertEqual(draft.stops[1].photoIds.count, 6, "the photos stay with the stop")
    }

    func testRemoveTakesAStopOff() async {
        let draft = model(sources())
        await draft.build()
        draft.remove("draft-2")
        XCTAssertEqual(draft.includedStops.map(\.name), ["Le Bain"])
        XCTAssertEqual(draft.summary, "Le Bain 11 PM · 6 photos")
    }

    // MARK: Into the log flow

    func testReviewAndPostFillsInNewNightOut() async throws {
        let draft = model(sources())
        await draft.build()
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.phase, "log", "it opens on the log screen, like +")
        XCTAssertEqual(flow.date, night)
        XCTAssertEqual(flow.title, "Le Bain, then Pacha")
        XCTAssertEqual(flow.stops.map(\.name), ["Le Bain", "Pacha"], "the unanswered short stop stays out")
        XCTAssertEqual(flow.stops.map(\.timeMinutes), [23 * 60, 70])
        XCTAssertEqual(flow.stops.map(\.category), [.club, .club])
        XCTAssertEqual(flow.stops.map { $0.photos.count }, [6, 6], "at most 6 photos a stop")
        XCTAssertEqual(flow.stops.map(\.photosInLibrary), [0, 2], "Pacha's other 2 stay in the library")
        XCTAssertEqual(flow.stops.map(\.pending), [false, false], "no lookup left to wait for")
        XCTAssertEqual(flow.stops[0].latitude ?? 0, 40.7410 + 25 / 111_320, accuracy: 0.00001)
        XCTAssertNil(flow.taggedFromNightId)
        XCTAssertTrue(LogDraftSession.keepsDraft(flow), "the filled-in night autosaves like any new night")
        XCTAssertFalse(draft.opening)
    }

    /// Regression (#412 review): Only me turned on, or a name typed, on the morning draft counted as
    /// Lore's, so changing the date in the log turned one off and cleared the other.
    func testTheNameAndOnlyMeYouSetStayWhenTheDateChanges() async throws {
        let draft = model(sources())
        await draft.build()
        draft.title = "Maya's birthday"
        draft.onlyMe = true
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(LogDateChange.title(flow.title, from: flow.filled, on: "2026-12-05"), "Maya's birthday")
        XCTAssertTrue(LogDateChange.onlyMe(flow.onlyMe, from: flow.filled, on: "2026-12-05"))

        // The name Lore made up still goes with its night. Only me doesn't.
        let unnamed = model(sources())
        await unnamed.build()
        unnamed.onlyMe = true
        let second = await unnamed.makeFlow()
        let auto = try XCTUnwrap(second)
        XCTAssertEqual(auto.title, "Le Bain, then Pacha")
        XCTAssertEqual(LogDateChange.title(auto.title, from: auto.filled, on: "2026-12-05"), "")
        XCTAssertTrue(LogDateChange.onlyMe(auto.onlyMe, from: auto.filled, on: "2026-12-05"))
    }

    /// Regression (#412 review): a stop answered Yes, changed or moved on the morning draft still
    /// counted as Lore's, so changing the date in the log took it off.
    func testStopsYouAnsweredForStayWhenTheDateChanges() async throws {
        func staying(_ edit: (AutoDraftModel) -> Void) async throws -> [String] {
            let draft = model(sources())
            await draft.build()
            edit(draft)
            let made = await draft.makeFlow()
            return try XCTUnwrap(made).stops.filter { LogDateChange.stays($0.fill, on: "2026-12-05") }.map(\.name)
        }
        let untouched = try await staying { _ in }
        XCTAssertEqual(untouched, [], "Lore's own stops leave with their night")
        let yes = try await staying { $0.answer("draft-0", wasThere: true) }
        XCTAssertEqual(yes, ["The Standard Grill"])
        let changed = try await staying { $0.change("draft-1", to: $0.stops[1].alternatives[0]) }
        XCTAssertEqual(changed, ["The Standard, High Line"])
        let moved = try await staying { $0.setTime("draft-2", 2 * 60) }
        XCTAssertEqual(moved, ["Pacha"])
    }

    func testNothingLeftMeansNoFlow() async {
        let draft = model(sources())
        await draft.build()
        draft.remove("draft-1")
        draft.remove("draft-2")
        let flow = await draft.makeFlow()
        XCTAssertNil(flow, "only the unanswered short stop is left")
    }

    // MARK: Kept when iOS closes Lore

    /// Lore was closed part way through: a new model, with only what's on the phone.
    private func left(_ store: NightDraftEditStore, _ from: FixtureNightDraftSources? = nil) -> AutoDraftModel {
        AutoDraftModel(nightDate: night, sources: from ?? sources(), calendar: calendar, now: { self.at(13, 10, 42) },
                       dismissals: NightDraftDismissalStore(defaults: store.defaults), edits: store)
    }

    private func editStore(_ user: String? = "user-a", _ suite: String = "NightDraftEdits-\(UUID().uuidString)") -> NightDraftEditStore {
        NightDraftEditStore(defaults: UserDefaults(suiteName: suite)!, userId: { user })
    }

    func testEveryChangeSurvivesLoreBeingClosed() async throws {
        let store = editStore()
        let first = left(store)
        await first.build()
        XCTAssertNil(store.load(night), "nothing changed, nothing kept")
        func id(_ name: String) throws -> String { try XCTUnwrap(first.stops.first { $0.name == name }).id }
        first.remove(try id("The Standard Grill"))
        first.change(try id("Le Bain"), to: place("The Standard, High Line", .other, leBain))
        first.setTime(try id("Pacha"), 2 * 60)
        first.add(StopDraft(tmpId: "vb", name: "Von Bar", category: .drinks, timeMinutes: 21 * 60,
                            latitude: 40.7256, longitude: -73.9925))
        first.title = "WV Holiday Bar Crawl"
        first.onlyMe = true

        let second = left(store)
        XCTAssertTrue(second.isEdited)
        await second.build()
        XCTAssertEqual(second.stops.map(\.name), ["Von Bar", "The Standard, High Line", "Pacha"])
        XCTAssertEqual(second.stops.map(\.arrival), first.stops.map(\.arrival))
        XCTAssertEqual(second.stops.map(\.photoIds), first.stops.map(\.photoIds))
        XCTAssertFalse(second.stops.contains { $0.asking })
        XCTAssertTrue(second.stops[1].alternatives.contains { $0.name == "Le Bain" }, "the guess can be picked again")
        XCTAssertEqual(second.title, "WV Holiday Bar Crawl")
        XCTAssertTrue(second.onlyMe)
        // Closed and opened once more, and it is still the same night.
        let third = left(store)
        await third.build()
        XCTAssertEqual(third.stops.map(\.name), second.stops.map(\.name))
        XCTAssertEqual(third.stops.map(\.arrival), second.stops.map(\.arrival))
        XCTAssertNil(NightDraftEditStore(defaults: store.defaults, userId: { "user-b" }).load(night), "not another account's")
        XCTAssertNil(store.load("2026-12-13"), "nor another night's")
    }

    /// Someone's place comes back once, and where it is isn't written down.
    func testSomeonesPlaceComesBackWithoutItsSpotBeingKept() async throws {
        let store = editStore()
        let first = left(store)
        await first.build()
        first.makeSomeonesPlace(try XCTUnwrap(first.stops.first { $0.name == "Pacha" }).id, name: "Sam's place")
        first.remove(try XCTUnwrap(first.stops.first { $0.name == "Le Bain" }).id)
        let kept = try XCTUnwrap(store.defaults.data(forKey: NightDraftEditStore.key))
        let text = String(decoding: kept, as: UTF8.self)
        XCTAssertFalse(text.contains("40.7") || text.contains("73.9") || text.contains("74.0"), text)
        let second = left(store)
        await second.build()
        XCTAssertEqual(second.stops.map(\.name), ["The Standard Grill", "Sam's place"])
        XCTAssertNil(second.stops[1].savedSpot.latitude)
        XCTAssertEqual(second.stops[1].photoIds.count, 8)
    }

    func testADraftPutAwayKeepsNothing() async throws {
        let store = editStore()
        let draft = left(store)
        await draft.build()
        draft.title = "Friday"
        XCTAssertNotNil(store.load(night))
        store.clear(date: "2026-12-11")
        XCTAssertNotNil(store.load(night), "another night was logged")
        draft.notANightOut()
        XCTAssertNil(store.load(night))
        draft.title = "Saturday"
        XCTAssertNil(store.load(night), "put away for good")
    }

    /// Signed out while the draft was open: nothing more is written for either account.
    func testNothingIsKeptForSomeoneElse() async {
        var user: String? = "user-a"
        let store = NightDraftEditStore(defaults: UserDefaults(suiteName: "NightDraftEdits-\(UUID().uuidString)")!, userId: { user })
        let draft = left(store)
        await draft.build()
        draft.title = "Friday"
        store.clear()
        user = "user-b"
        draft.title = "Friday night"
        XCTAssertNil(store.defaults.data(forKey: NightDraftEditStore.key))
    }

    // MARK: The visit log

    func testVisitsAreLoggedOnlyWhileSignedInAndClearedAtLogOut() {
        let location = LocationManager.shared
        let realSignedIn = location.isSignedIn
        defer {
            location.isSignedIn = realSignedIn
            location.clearPending()
        }
        location.clearPending()
        location.isSignedIn = { false }
        location.logVisit(latitude: leBain.lat, longitude: leBain.lon, arrival: at(12, 23), departure: nil)
        XCTAssertEqual(location.visitLog, [], "signed out: dropped")

        location.isSignedIn = { true }
        location.logVisit(latitude: leBain.lat, longitude: leBain.lon, arrival: Date().addingTimeInterval(-3600),
                          departure: nil, accuracy: -1)
        XCTAssertNil(location.visitLog.first?.accuracy, "negative: Core Location doesn't know")
        location.logVisit(latitude: leBain.lat, longitude: leBain.lon, arrival: Date().addingTimeInterval(-3590),
                          departure: Date(), accuracy: 24)
        XCTAssertEqual(location.visitLog.count, 1, "arrival, then departure: one visit")
        XCTAssertEqual(location.visitLog.first?.accuracy, 24)
        XCTAssertNotNil(location.visitLog.first?.departure)
        location.logVisit(latitude: pacha.lat, longitude: pacha.lon, arrival: .distantPast, departure: Date())
        XCTAssertEqual(location.visitLog.count, 1, "a visit with no known arrival is dropped")

        location.clearPending()
        XCTAssertEqual(location.visitLog, [], "log out forgets the visits")
    }

    // MARK: Layout

    /// The draft scrolls at the largest text sizes instead of cutting text off, like the rest of
    /// the debrief (#123).
    func testDraftScrollsAtAccessibilitySizes() {
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        let view = MorningDebriefView(model: AppModel(), auth: auth, isPresented: .constant(true),
                                      onEditNight: { _ in }, draft: AutoDraftShots.draft())
            .environment(\.dynamicTypeSize, .accessibility5)
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        var heights: [CGFloat] = []
        func walk(_ v: UIView) {
            if let s = v as? UIScrollView, !(s is UITextView), s.bounds.height > 1,
               s.contentSize.width <= s.bounds.width + 1 {
                heights.append(s.contentSize.height)
            }
            v.subviews.forEach(walk)
        }
        walk(host.view)
        window.isHidden = true
        window.rootViewController = nil
        XCTAssertGreaterThan(heights.max() ?? 0, 852, "the whole draft is there to scroll to")
    }

    /// Regression (first screenshot run): the photo strip's fixed 64pt (88pt at XL) tiles made
    /// the card wider than the screen, so at accessibility sizes every line was cut off at both
    /// edges. The card now fits the screen's column at every text size.
    func testTheDraftCardFitsTheScreenWidth() {
        let column: CGFloat = 393 - 2 * Theme.spaceXL
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            for draft in [AutoDraftShots.draft(), AutoDraftShots.draft(photoAccess: .notAsked, withPhotos: false),
                          AutoDraftShots.draft(photoAccess: .denied, withPhotos: false)] {
                let card = VStack(alignment: .leading, spacing: 0) {
                    NightDraftCard(draft: draft, onReview: { _ in }, onNotANightOut: {})
                }
                .environment(\.dynamicTypeSize, size)
                let fitted = UIHostingController(rootView: card)
                    .sizeThatFits(in: CGSize(width: column, height: .greatestFiniteMagnitude))
                XCTAssertLessThanOrEqual(fitted.width, column + 0.5, "\(size): the card is wider than the screen")
            }
        }
    }

    func testPhotoStripSquares() {
        XCTAssertTrue(AutoDraftModel.stripTiles(photoCount: 14, accessibilitySize: false) == (4, 10, 0))
        XCTAssertTrue(AutoDraftModel.stripTiles(photoCount: 5, accessibilitySize: false) == (5, 0, 0))
        XCTAssertTrue(AutoDraftModel.stripTiles(photoCount: 2, accessibilitySize: false) == (2, 0, 3),
                      "a few photos keep their size, with empty squares after them")
        XCTAssertTrue(AutoDraftModel.stripTiles(photoCount: 14, accessibilitySize: true) == (2, 12, 0))
        XCTAssertTrue(AutoDraftModel.stripTiles(photoCount: 3, accessibilitySize: true) == (3, 0, 0))
    }

    func testScreenshotFixturesMatchTheBrief() async {
        let draft = AutoDraftShots.draft()
        XCTAssertEqual(draft.phase, .ready)
        XCTAssertEqual(draft.includedStops.map(\.name), ["Le Bain", "Pacha"])
        XCTAssertEqual(draft.photoIds.count, 12)
        XCTAssertEqual(AutoDraftShots.nothing().phase, .nothing)
        XCTAssertEqual(AutoDraftShots.flow.stops.map(\.name), ["Le Bain", "Pacha"])
    }
}

/// Ben's screenshot audit of #226, Dec 13.
@MainActor
final class AutoDraftAuditDec13Tests: XCTestCase {
    /// The card said "14 photos" (Le Bain 6, Pacha 8) while New night out takes 6 a stop, so 12
    /// came through and nothing said 2 stayed behind. The card now counts what carries over, each
    /// stop's line too, and the log shows "+2 more in your library" on Pacha.
    func testTheCardCountsOnlyThePhotosThatCarryOver() async throws {
        let draft = AutoDraftShots.draft()
        XCTAssertEqual(draft.summary, "Le Bain 11 PM → Pacha 1:10 AM · 12 photos")
        XCTAssertEqual(draft.photoIds.count, 12)
        let pacha = try XCTUnwrap(draft.stops.first { $0.id == "pacha" })
        XCTAssertEqual(draft.meta(of: pacha), "Club · 2 h 30 min · 6 photos")
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.stops.map { $0.photos.count }, [6, 6])
        XCTAssertEqual(flow.stops.reduce(0) { $0 + $1.photos.count }, draft.photoIds.count,
                       "the card's count is what New night out gets")
        XCTAssertEqual(flow.stops.map(\.photosInLibrary), [0, 2])
        XCTAssertEqual(NightDraftText.moreInLibrary(flow.stops[1].photosInLibrary), "+2 more in your library")
        XCTAssertEqual(AutoDraftShots.flow.stops.map(\.photosInLibrary), [0, 2], "the log screenshot shows it too")
    }

    /// "Rank it →" opens the drafted night straight on ranking, so the rank is part of the post;
    /// everything there was to edit is on the draft itself.
    func testRankItGoesStraightToRanking() async throws {
        XCTAssertEqual(NightDraftCard.rankAction, "Rank it\u{00A0}→")
        let made = await AutoDraftShots.draft().makeFlow()
        let flow = try XCTUnwrap(made)

        let ranking = NightDraftCard.ranked(flow)
        XCTAssertEqual(ranking.phase, "rank")
        XCTAssertEqual(ranking.stops.map(\.name), ["Le Bain", "Pacha"])
        XCTAssertEqual(ranking.date, flow.date)
        XCTAssertFalse(ranking.title.isEmpty, "the night has its drafted name to rank under")
        XCTAssertNil(ranking.taggedFromNightId, "a new night of yours, not \"Rank it too\"")
        XCTAssertFalse(ranking.isImport)
        // The rank step ranks it as a new night: a gut take on the first stop first.
        let session = RankSession(flow: ranking, db: emptyDatabase())
        XCTAssertEqual(session.ranker?.stops.count, 2)
        XCTAssertEqual(session.ranker?.step, .gut(stop: 0))
    }

    /// Everything about the night is changed on the draft: no form behind it.
    func testTheDraftIsWhereTheNightIsEdited() throws {
        try ScreenElements.read(VStack { NightDraftCard(draft: AutoDraftShots.draft(), onReview: { _ in },
                                                        onNotANightOut: {}) },
                                height: 2_400) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertNotNil(ScreenElements.button(AddPlaceSheet.action, in: elements), "\(labels)")
            XCTAssertTrue(labels.contains(NightNameField.label), "\(labels)")
            XCTAssertFalse(labels.contains("Edit details"), "\(labels)")
        }
    }

    func testAPlaceWithNoPhotoGoesOnTheDraftInOrder() async throws {
        let draft = AutoDraftShots.draft()
        draft.add(StopDraft(tmpId: "vb", name: "Von Bar", category: .drinks, timeMinutes: 60,
                            latitude: 40.7256, longitude: -73.9925))
        XCTAssertEqual(draft.includedStops.map(\.name), ["Le Bain", "Von Bar", "Pacha"], "1 AM, before 1:10")
        draft.add(StopDraft(tmpId: "home", name: "Sam's place", category: .other, subtype: PrivatePlace.subtype,
                            timeMinutes: 4 * 60))
        draft.title = " Von\nand on "
        draft.onlyMe = true
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.stops.map(\.timeMinutes), [23 * 60, 60, 70, 4 * 60])
        XCTAssertEqual(flow.stops[1].latitude, 40.7256)
        XCTAssertNil(flow.stops[3].latitude, "a home has no spot")
        XCTAssertEqual(flow.stops[3].subtype, PrivatePlace.subtype)
        XCTAssertEqual(flow.title, "Von and on")
        XCTAssertTrue(flow.onlyMe)
    }

    func testAStopOnTheDraftMovesToAnotherTime() throws {
        let draft = AutoDraftShots.draft()
        XCTAssertFalse(draft.isEdited)
        draft.setTime("pacha", 22 * 60 + 30)
        XCTAssertEqual(draft.includedStops.map(\.name), ["Pacha", "Le Bain"])
        let pacha = try XCTUnwrap(draft.stops.first { $0.id == "pacha" })
        XCTAssertEqual(draft.timelineMinutes(of: pacha), 22 * 60 + 30)
        XCTAssertEqual(draft.meta(of: pacha), "Club · 2 h 30 min · 6 photos", "as long a stay as before")
        XCTAssertTrue(draft.isEdited, "closing it keeps it")

        // Photos allowed after that: the draft is built again, and the time stands.
        let fresh = try XCTUnwrap(AutoDraftShots.stops().first { $0.id == "pacha" })
        let kept = AutoDraftModel.keepingAnswers([pacha], takenOff: [], in: [fresh], build: 2)
        XCTAssertEqual(kept.map(\.arrival), [pacha.arrival])
    }

    func testADraftWithEveryStopTakenOffCanStillBeFilled() async {
        let draft = AutoDraftShots.draft()
        for id in draft.stops.map(\.id) { draft.remove(id) }
        let none = await draft.makeFlow()
        XCTAssertNil(none)
        draft.add(StopDraft(tmpId: "vb", name: "Von Bar", category: .drinks, timeMinutes: 22 * 60))
        XCTAssertEqual(draft.includedStops.map(\.name), ["Von Bar"])
    }

    /// "Were you here?": neither answer is pre-selected (a filled Yes read as answered).
    func testWereYouHereStartsWithNeitherAnswerChosen() throws {
        let draft = AutoDraftShots.draft()
        let grill = try XCTUnwrap(draft.stops.first { $0.id == "grill" })
        XCTAssertTrue(grill.asking)
        XCTAssertNil(DraftStopRow.selectedAnswer(grill))
    }

    /// The close X, the photo ask's icon and New night out's stop icons: the circle grows with the
    /// text (capped) and the symbol is sized from it, so the symbol stays inside at every size.
    func testIconsStayInsideTheirCircles() {
        for (base, cap) in [(CGFloat(36), CGFloat(56)), (36, 60), (TimelineNodeMetrics.base, TimelineNodeMetrics.cap)] {
            for scale: CGFloat in [0.8, 1, 1.5, 2.3, 3.1] {
                let circle = IconCircleMetrics.circle(base: base, scale: scale, cap: cap)
                XCTAssertGreaterThanOrEqual(circle, base)
                XCTAssertLessThanOrEqual(circle, cap)
                XCTAssertLessThanOrEqual(IconCircleMetrics.glyph(circle: circle), circle * 0.5,
                                         "base \(base), scale \(scale)")
            }
        }
        XCTAssertEqual(IconCircleMetrics.circle(base: 36, scale: 1, cap: 56), 36, "default size unchanged")
        XCTAssertEqual(IconCircleMetrics.glyph(circle: 36), 16)
    }

    /// At XL "Not a night out" and "Log another night" stack with room between them.
    func testStackedSecondaryActionsHaveRoom() {
        XCTAssertGreaterThanOrEqual(NightDraftCard.stackedActionSpacing, 8)
    }

    /// "Search a place" and "Full" read at 4.5:1 (they were 1.8:1 / 2.7:1 and 2.3:1).
    func testPlaceholderAndFullReadAtAA() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            func hex(_ c: Color) -> UInt32 {
                let ui = UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
                return byte(r) << 16 | byte(g) << 8 | byte(b)
            }
            let mode = style == .dark ? "dark" : "light"
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(Theme.textSecondary), hex(Theme.surface)), 4.5,
                                        "Search a place on its field, \(mode)")
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(NightPhotosSection.tileInk(full: true)),
                                                                hex(Theme.accentWash)), 4.5, "Full, \(mode)")
        }
    }

    /// The screenshot harness greets "Riley", capitalized.
    func testTheHarnessGreetingIsCapitalized() {
        XCTAssertEqual(AutoDraftShots.username, "Riley")
        XCTAssertEqual(MorningDebriefView.greetingLabel(name: AutoDraftShots.username), "Good morning, Riley")
    }

    /// The new render cases are the states they're named for.
    func testRenderCases() {
        XCTAssertEqual(AutoDraftShots.changed().stops.first { $0.id == "bain" }?.name, "The Standard, High Line")
        XCTAssertEqual(AutoDraftShots.answered(wasThere: true).includedStops.map(\.name),
                       ["The Standard Grill", "Le Bain", "Pacha"])
        XCTAssertEqual(AutoDraftShots.answered(wasThere: false).stops.map(\.name), ["Le Bain", "Pacha"])
        let denied = AutoDraftShots.draft(photoAccess: .denied, withPhotos: false)
        XCTAssertEqual(denied.photoAccess, .denied)
        XCTAssertEqual(denied.photoIds, [])
        XCTAssertEqual(AutoDraftShots.limited().summary, "Le Bain 11 PM → Pacha 1:10 AM · 3 photos")
        for name in ["autodraft-changed", "autodraft-yes", "autodraft-no", "autodraft-photos-denied",
                     "autodraft-photos-limited"] {
            XCTAssertTrue(AutoDraftShots.screens.contains(name), name)
        }
    }
}
