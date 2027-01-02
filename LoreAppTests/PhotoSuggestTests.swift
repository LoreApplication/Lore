import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Log a night's places from the day's photos (`PhotoSuggestModel`, `LNPhotoSuggestions`), its
/// "Add a place" and its dates, on fixture photos and places. No PhotoKit or MapKit. Which photos
/// are a day's and which are one place is tested in LoreCore (PhotoPlaceSuggestTests).
@MainActor
final class PhotoSuggestTests: XCTestCase {
    private let saturday = "2026-12-19"
    private let earlier = "2026-12-05"

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private typealias Spot = (lat: Double, lon: Double)
    private let pisellino: Spot = (40.7330, -74.0033)
    private let pacha: Spot = (40.7630, -73.9970)

    private func photo(_ id: String, _ taken: Date, _ s: Spot?) -> DraftPhoto {
        DraftPhoto(id: id, takenAt: taken, latitude: s?.lat, longitude: s?.lon, accuracy: 8)
    }

    private var places: [DraftPlaceCandidate] {
        [DraftPlaceCandidate(name: "Bar Pisellino", category: .drinks, latitude: pisellino.lat, longitude: pisellino.lon),
         DraftPlaceCandidate(name: "Pacha", category: .club, latitude: pacha.lat, longitude: pacha.lon)]
    }

    /// Dec 19: two photos at Pisellino at 9:10 PM and one at Pacha at 1 AM. Dec 5: Pacha at 11 PM.
    private func sources(access: DraftPhotoAccess = .allowed) -> FixtureNightDraftSources {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        return FixtureNightDraftSources(photos: [photo("p1", at(19, 21, 10), pisellino), photo("p2", at(19, 21, 15), pisellino),
                                                 photo("late", at(20, 1), pacha), photo("old", at(5, 23), pacha)],
                                        photoAccess: access, places: places, images: ["p1": image, "p2": image, "old": image])
    }

    // MARK: The model

    func testADaysPhotosBecomePlacesInOrder() async {
        let model = PhotoSuggestModel()
        await model.load(date: saturday, sources: sources())
        XCTAssertEqual(model.phase, .found)
        XCTAssertEqual(model.suggestions.map(\.place.name), ["Bar Pisellino", "Pacha"])
        XCTAssertEqual(model.suggestions.map(\.photoIds), [["p1", "p2"], ["late"]])
        XCTAssertEqual(Array(model.thumbnails.keys), ["p1"], "a photo that can't be drawn leaves the place art")
    }

    func testChangingTheDateStartsOver() async {
        let model = PhotoSuggestModel()
        let from = sources()
        await model.load(date: saturday, sources: from)
        await model.load(date: earlier, sources: from)
        XCTAssertEqual(model.date, earlier)
        XCTAssertEqual(model.suggestions.map(\.photoIds), [["old"]])
        await model.load(date: "2026-12-12", sources: from)
        XCTAssertEqual(model.phase, .nothing(.noPhotos))
        XCTAssertEqual(model.suggestions, [])
        XCTAssertEqual(model.thumbnails.count, 0)
    }

    /// Holds the first place lookup until it's told to go on.
    private final class HeldLookup: NightDraftSources {
        let inner: FixtureNightDraftSources
        private var held: CheckedContinuation<Void, Never>?
        private var holds = true
        var isHolding: Bool { held != nil }
        private(set) var lookups = 0
        init(_ inner: FixtureNightDraftSources) { self.inner = inner }
        func release() { held?.resume(); held = nil }

        var photoAccess: DraftPhotoAccess { inner.photoAccess }
        func visits() -> [DraftVisit] { inner.visits() }
        func photos(in window: DateInterval) -> [DraftPhoto] { inner.photos(in: window) }
        func events(in window: DateInterval) -> [ImportEvent] { inner.events(in: window) }
        func requestPhotoAccess() async -> DraftPhotoAccess { await inner.requestPhotoAccess() }
        func places(near latitude: Double, _ longitude: Double) async -> [DraftPlaceCandidate] {
            lookups += 1
            if holds {
                holds = false
                await withCheckedContinuation { held = $0 }
            }
            return await inner.places(near: latitude, longitude)
        }
        func streetName(near latitude: Double, _ longitude: Double) async -> String? { nil }
        func motion(in window: DateInterval) async -> [MotionSample] { [] }
        func thumbnail(for photoId: String) async -> UIImage? { nil }
        func image(for photoId: String) async -> UIImage? { nil }
    }

    /// The date is changed while the first one's places are still being looked up, and that answer
    /// comes in last: it's dropped.
    func testALateAnswerForTheLastDateIsDropped() async {
        let model = PhotoSuggestModel()
        let slow = HeldLookup(sources())
        let first = Task { await model.load(date: saturday, sources: slow) }
        while !slow.isHolding { await Task.yield() }
        await model.load(date: earlier, sources: slow)
        XCTAssertEqual(model.suggestions.map(\.photoIds), [["old"]])
        slow.release()
        await first.value
        XCTAssertEqual(model.date, earlier)
        XCTAssertEqual(model.phase, .found)
        XCTAssertEqual(model.suggestions.map(\.photoIds), [["old"]], "Saturday's places landed on Dec 5")
    }

    func testWithoutAccessNothingIsRead() async {
        for access in [DraftPhotoAccess.denied, .notAsked] {
            let model = PhotoSuggestModel()
            let from = sources(access: access)
            await model.load(date: saturday, sources: from)
            XCTAssertEqual(model.phase, .idle)
            XCTAssertEqual(model.suggestions, [])
            XCTAssertEqual(from.backgroundPhotoReads, 0)
        }
    }

    func testADayWithNothingToOfferSaysWhy() async {
        let model = PhotoSuggestModel()
        await model.load(date: saturday, sources: FixtureNightDraftSources(photos: [photo("a", at(19, 21), nil)]))
        XCTAssertEqual(model.phase, .nothing(.noLocations))
        // Offline, or nowhere near a place.
        await model.load(date: saturday, sources: FixtureNightDraftSources(photos: [photo("a", at(19, 21), pisellino)]))
        XCTAssertEqual(model.phase, .nothing(.noPlaces))
        await model.load(date: "", sources: sources())
        XCTAssertEqual(model.phase, .idle)
    }

    func testAStopOnTheNightIsNotLookedUpAgain() async {
        let model = PhotoSuggestModel()
        let there = PhotoSuggestStop(name: "Pisellino", minutes: 21 * 60 + 10, latitude: pisellino.lat, longitude: pisellino.lon)
        await model.load(date: saturday, stops: [there], sources: sources())
        XCTAssertEqual(model.suggestions.map(\.place.name), ["Pacha"])
    }

    /// Every place that day is a stop already: that isn't a day with no places in its photos, which
    /// is what the screen said once those stops were taken off.
    func testADayWhosePlacesAreAllOnTheNightIsNotEmpty() async {
        let model = PhotoSuggestModel()
        let stops = [PhotoSuggestStop(name: "A", minutes: 21 * 60 + 10, latitude: pisellino.lat, longitude: pisellino.lon),
                     PhotoSuggestStop(name: "B", minutes: 60, latitude: pacha.lat, longitude: pacha.lon)]
        await model.load(date: saturday, stops: stops, sources: sources())
        XCTAssertEqual(model.phase, .found)
        XCTAssertEqual(model.suggestions, [])
    }

    // MARK: The screen

    private final class Box { var flow = FlowState() }

    private let past = [LogPastPlace(name: "Via Carota", category: .dinner, area: nil, latitude: nil, longitude: nil,
                                     meta: "dinner · 2 nights")]

    private func screen(_ box: Box, _ from: NightDraftSources?) -> some View {
        XLLayoutProbe.flowPage(LogNightView(flow: Binding(get: { box.flow }, set: { box.flow = $0 }), auth: AuthModel(),
                                            onClose: {}, photoSource: from, pastPlaces: past, animatesIn: false, inSteps: false))
    }

    private func night(_ stops: [StopDraft] = []) -> Box {
        let box = Box()
        box.flow.date = saturday
        box.flow.stops = stops
        return box
    }

    /// "Add a place" leads, then the day's places, labeled as from your photos. The places you've
    /// already been aren't on it.
    func testAddAStopLeadsAndThePhotosPlacesFollow() throws {
        try ScreenElements.read(screen(night(), sources()), once: {
            ScreenElements.button("Add Pacha, 1 AM, 1 photo", in: $0) != nil
        }) { elements in
            let labels = ScreenElements.labels(elements)
            let add = try XCTUnwrap(ScreenElements.button("Add a place", in: elements), "\(labels)")
            let title = try XCTUnwrap(elements.first { $0.accessibilityLabel == "from your photos" }, "\(labels)")
            let first = try XCTUnwrap(ScreenElements.button("Add Bar Pisellino, 9:10 PM, 2 photos", in: elements), "\(labels)")
            let last = try XCTUnwrap(ScreenElements.button("Add Pacha, 1 AM, 1 photo", in: elements), "\(labels)")
            XCTAssertLessThan(add.accessibilityFrame.maxY, title.accessibilityFrame.minY + 1)
            XCTAssertLessThan(title.accessibilityFrame.minY, first.accessibilityFrame.minY)
            XCTAssertLessThan(first.accessibilityFrame.minY, last.accessibilityFrame.minY)
            for e in [add, first, last] { XCTAssertGreaterThanOrEqual(e.accessibilityFrame.height, 44) }
            XCTAssertFalse(labels.contains { $0.contains("Via Carota") }, "past places beside the photos': \(labels)")
        }
    }

    /// One tap: the place, at the time of its photos, with its photos.
    func testTappingAPlacePutsItOnTheNight() throws {
        let box = night()
        try ScreenElements.read(screen(box, sources()), once: {
            ScreenElements.button("Add Bar Pisellino, 9:10 PM, 2 photos", in: $0) != nil
        }) { elements in
            let row = try XCTUnwrap(ScreenElements.button("Add Bar Pisellino, 9:10 PM, 2 photos", in: elements))
            XCTAssertTrue(row.accessibilityActivate())
            spin { box.flow.stops.first?.photos.count == 2 }
        }
        let stop = try XCTUnwrap(box.flow.stops.first)
        XCTAssertEqual(box.flow.stops.count, 1)
        XCTAssertEqual(stop.name, "Bar Pisellino")
        XCTAssertEqual(stop.timeMinutes, 21 * 60 + 10)
        XCTAssertEqual(stop.latitude, pisellino.lat)
        XCTAssertEqual(stop.photos.count, 2)
        XCTAssertEqual(stop.photosInLibrary, 0)
    }

    /// With a stop on the night, the rest of that day's places are still there.
    func testTheRestStayOfferedUnderTheStops() throws {
        let stop = StopDraft(tmpId: "t1", name: "Bar Pisellino", category: .drinks, timeMinutes: 21 * 60 + 10,
                             latitude: pisellino.lat, longitude: pisellino.lon)
        try ScreenElements.read(screen(night([stop]), sources()), height: 2_400, once: {
            ScreenElements.button("Add Pacha, 1 AM, 1 photo", in: $0) != nil
        }) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertNotNil(ScreenElements.button("Add a place", in: elements), "\(labels)")
            XCTAssertTrue(labels.contains("also from your photos"), "\(labels)")
            XCTAssertNotNil(ScreenElements.button("Add Pacha, 1 AM, 1 photo", in: elements), "\(labels)")
            XCTAssertFalse(labels.contains { $0.hasPrefix("Add Bar Pisellino") }, "\(labels)")
        }
    }

    private final class LiveBox: ObservableObject { @Published var flow = FlowState() }
    private struct LiveScreen: View {
        @ObservedObject var box: LiveBox
        let from: NightDraftSources
        var body: some View {
            LogNightView(flow: $box.flow, auth: AuthModel(), onClose: {}, photoSource: from, animatesIn: false, inSteps: false)
        }
    }

    /// Regression: on a slow connection the photos' places take a while, and a stop added by hand
    /// meanwhile sat under a Rank button that stayed off until they were in.
    func testAStopYouAddCanBeRankedWhileThePhotosAreStillBeingRead() throws {
        let box = LiveBox()
        box.flow.date = saturday
        box.flow.title = "Smalls"
        let slow = HeldLookup(sources())
        defer { slow.release() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            box.flow.stops = [StopDraft(tmpId: "mine", name: "Smalls", category: .activity, timeMinutes: 23 * 60)]
        }
        try ScreenElements.read(XLLayoutProbe.flowPage(LiveScreen(box: box, from: slow)), once: {
            slow.isHolding
                && ScreenElements.button(LogNightView.rankTitle, in: $0)?.accessibilityTraits.contains(.notEnabled) == false
        }) { elements in
            XCTAssertTrue(slow.isHolding, "the places are still being looked up")
            let rank = try XCTUnwrap(ScreenElements.button(LogNightView.rankTitle, in: elements),
                                     "\(ScreenElements.labels(elements))")
            XCTAssertFalse(rank.accessibilityTraits.contains(.notEnabled))
        }
    }

    /// "+" goes straight to this screen (Noah, Dec 24), so what only the morning's draft used to offer has
    /// to be here: with photos off, a night from the calendar or the places Lore noticed fills it in.
    func testWithPhotosOffTheCalendarStillFillsItIn() throws {
        let box = LiveBox()
        box.flow.date = saturday
        let from = FixtureNightDraftSources(photoAccess: .denied, places: [
            DraftPlaceCandidate(name: "Employees Only", category: .drinks, latitude: 40.7339, longitude: -74.0055)])
        let start = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 23)))
        from.eventList = [ImportEvent(id: "e1", title: "WV Holiday Bar Crawl", startsAt: start,
                                      endsAt: start.addingTimeInterval(7_200), location: "Employees Only, 510 Hudson St",
                                      latitude: 40.7339, longitude: -74.0055)]
        try ScreenElements.read(XLLayoutProbe.flowPage(LiveScreen(box: box, from: from))) { _ in
            spin { !box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.map(\.name), ["Employees Only"])
        }
    }

    // MARK: Another date

    /// Saturday has a night Lore fills in by itself (Employees Only, from the calendar). No other date
    /// has anything.
    private func fillsSaturday() throws -> FixtureNightDraftSources {
        let from = FixtureNightDraftSources(photoAccess: .denied, places: [
            DraftPlaceCandidate(name: "Employees Only", category: .drinks, latitude: 40.7339, longitude: -74.0055)])
        from.eventList = [ImportEvent(id: "e1", title: "WV Holiday Bar Crawl", startsAt: at(19, 23), endsAt: at(20, 1),
                                      location: "Employees Only, 510 Hudson St", latitude: 40.7339, longitude: -74.0055)]
        return from
    }

    private func spin(_ seconds: TimeInterval = Until.limit, until done: () -> Bool) {
        Until.spin(limit: seconds, done)
    }

    private func saturdayBox() -> LiveBox {
        let box = LiveBox()
        box.flow.date = saturday
        return box
    }

    /// Regression (a new user, Dec 26): "+" filled in last night's bar, and changing the date to log an
    /// older night left it there.
    func testAStopLoreFilledInLeavesWithItsDate() throws {
        let box = saturdayBox()
        try ScreenElements.onScreen(XLLayoutProbe.flowPage(LiveScreen(box: box, from: try fillsSaturday()))) { _ in
            spin { !box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.map(\.name), ["Employees Only"])
            box.flow.date = earlier
            spin { box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.map(\.name), [], "last night's bar is still on Dec 5")
            // Back to Saturday, and it's back.
            box.flow.date = saturday
            spin { !box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.map(\.name), ["Employees Only"])
        }
    }

    /// What the person put on the night stays whatever the date: a stop of theirs, one of Lore's they
    /// moved, the name they typed and the people.
    func testWhatYouEnteredStaysWhenTheDateChanges() throws {
        let box = saturdayBox()
        try ScreenElements.onScreen(XLLayoutProbe.flowPage(LiveScreen(box: box, from: try fillsSaturday()))) { _ in
            spin { !box.flow.stops.isEmpty }
            box.flow.stops.append(StopDraft(tmpId: "mine", name: "Smalls", category: .activity, timeMinutes: 60))
            box.flow.title = "Jazz night"
            box.flow.person = "Sam"
            box.flow.date = earlier
            spin { box.flow.stops.count == 1 }
            XCTAssertEqual(box.flow.stops.map(\.name), ["Smalls"])
            XCTAssertEqual(box.flow.title, "Jazz night")
            XCTAssertEqual(box.flow.person, "Sam")
            box.flow.date = saturday
            spin { box.flow.stops.count == 2 }
            XCTAssertEqual(Set(box.flow.stops.map(\.name)), ["Smalls", "Employees Only"])

            let i = try XCTUnwrap(box.flow.stops.firstIndex { $0.name == "Employees Only" })
            box.flow.stops[i].timeMinutes = 22 * 60
            box.flow.date = earlier
            spin(1) { false }
            XCTAssertEqual(Set(box.flow.stops.map(\.name)), ["Smalls", "Employees Only"], "one you moved is yours")
        }
    }

    /// The date is changed while the first one is still being read: its stops never land on the new
    /// date, and going back uses the same read.
    func testADateChangedWhileItsStillBeingReadStaysEmpty() throws {
        let box = saturdayBox()
        let slow = HeldLookup(try fillsSaturday())
        defer { slow.release() }
        try ScreenElements.onScreen(XLLayoutProbe.flowPage(LiveScreen(box: box, from: slow))) { _ in
            spin { slow.isHolding }
            XCTAssertTrue(slow.isHolding)
            box.flow.date = earlier
            spin(0.5) { false }
            slow.release()
            spin(1) { false }
            XCTAssertEqual(box.flow.stops.map(\.name), [])
            let lookups = slow.lookups
            box.flow.date = saturday
            spin { !box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.map(\.name), ["Employees Only"])
            XCTAssertEqual(slow.lookups, lookups, "Saturday was looked up twice")
        }
    }

    /// The name and Only me go too, when Lore set them. The opener's own date isn't a change.
    func testWhatLoreSetForTheNightGoesWithItsDate() throws {
        let box = saturdayBox()
        var stop = StopDraft(tmpId: "eo", name: "Employees Only", category: .drinks, timeMinutes: 23 * 60)
        stop.fill = LogStopFill(night: saturday)
        box.flow.stops = [stop]
        box.flow.title = "Employees Only, then home"
        box.flow.onlyMe = true
        box.flow.filled = LogNightFill(night: saturday, title: "Employees Only, then home", onlyMe: true)
        try ScreenElements.onScreen(XLLayoutProbe.flowPage(LiveScreen(box: box, from: try fillsSaturday()))) { _ in
            XCTAssertEqual(box.flow.stops.count, 1)
            XCTAssertTrue(box.flow.onlyMe)
            box.flow.date = earlier
            spin { box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.count, 0)
            XCTAssertEqual(box.flow.title, "")
            XCTAssertFalse(box.flow.onlyMe)
            box.flow.date = saturday
            spin { !box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.map(\.tmpId), ["eo"])
            XCTAssertEqual(box.flow.title, "Employees Only, then home")
            XCTAssertTrue(box.flow.onlyMe)
        }
    }

    /// Regression: a fast double tap on a nearby place put it on the night twice.
    func testTwoTapsOnANearbyPlaceAddOneStop() {
        let eo = DraftPlaceCandidate(name: "Employees Only", category: .drinks, latitude: 40.7339, longitude: -74.0055)
        var stops = [StopDraft(tmpId: "mine", name: "Smalls", category: .activity, timeMinutes: 23 * 60)]
        XCTAssertTrue(AddStopSheet.add(eo, at: 60, as: "new", to: &stops))
        XCTAssertFalse(AddStopSheet.add(eo, at: 60, as: "new", to: &stops))
        XCTAssertEqual(stops.map(\.name), ["Smalls", "Employees Only"])
    }

    // MARK: What was chosen on the morning's draft

    private struct AnsweredScreen: View {
        @ObservedObject var box: LiveBox
        let from: NightDraftSources
        let answers: NightDraftEditStore
        var body: some View {
            LogNightView(flow: $box.flow, auth: AuthModel(), onClose: {}, photoSource: from, answers: answers, animatesIn: false, inSteps: false)
        }
    }

    private func answers(_ date: String) -> NightDraftEditStore {
        let store = NightDraftEditStore(defaults: UserDefaults(suiteName: "PhotoSuggest-\(UUID().uuidString)")!, userId: { "me" })
        store.save(NightDraftEdits(ownerId: "me", date: date, title: "Maya's birthday", onlyMe: true))
        return store
    }

    /// Regression (privacy): a place added before the photos were read left Only me from the morning's
    /// draft behind, and saving the night then deleted the choice. It was shared.
    func testOnlyMeFromTheMorningsDraftIsThereBeforeThePhotosAre() throws {
        let box = saturdayBox()
        let slow = HeldLookup(sources())
        defer { slow.release() }
        let screen = AnsweredScreen(box: box, from: slow, answers: answers(saturday))
        try ScreenElements.onScreen(XLLayoutProbe.flowPage(screen)) { _ in
            spin { slow.isHolding }
            XCTAssertTrue(slow.isHolding, "the places are still being looked up")
            XCTAssertTrue(box.flow.onlyMe)
            XCTAssertEqual(box.flow.title, "Maya's birthday")
            box.flow.stops = [StopDraft(tmpId: "mine", name: "Smalls", category: .activity, timeMinutes: 23 * 60)]
            slow.release()
            spin(1) { false }
            XCTAssertEqual(box.flow.stops.map(\.tmpId), ["mine"])
            XCTAssertTrue(box.flow.onlyMe, "a night kept to yourself would be shared")
        }
    }

    /// The same when the date is changed to that night with a place already on it.
    func testOnlyMeFromTheMorningsDraftComesWithItsDate() throws {
        let box = saturdayBox()
        box.flow.date = earlier
        box.flow.stops = [StopDraft(tmpId: "mine", name: "Smalls", category: .activity, timeMinutes: 23 * 60)]
        let screen = AnsweredScreen(box: box, from: sources(), answers: answers(saturday))
        try ScreenElements.onScreen(XLLayoutProbe.flowPage(screen)) { _ in
            spin(0.5) { false }
            XCTAssertFalse(box.flow.onlyMe, "another night's")
            box.flow.date = saturday
            spin { box.flow.onlyMe }
            XCTAssertTrue(box.flow.onlyMe)
        }
    }

    func testTheMorningsDraftNeverTurnsOnlyMeOffOrRenamesTheNight() {
        var flow = FlowState()
        flow.onlyMe = true
        flow.title = "Friday"
        let shared = LogNightView.carrying(NightDraftEdits(ownerId: "me", date: saturday, title: "Maya's birthday"),
                                           on: flow, restored: false)
        XCTAssertTrue(shared.onlyMe)
        XCTAssertEqual(shared.title, "Friday")
        let left = NightDraftEdits(ownerId: "me", date: saturday, title: "Maya's birthday", onlyMe: true)
        let restored = LogNightView.carrying(left, on: FlowState(), restored: true)
        XCTAssertTrue(restored.onlyMe)
        XCTAssertEqual(restored.title, "", "a name taken off stays off")
    }

    /// Turned off while logging, it isn't turned back on the next time the page opens. The rest is kept.
    func testTurningOnlyMeOffHoldsForTheMorningsDraftToo() {
        let store = answers(saturday)
        store.shareAgain(earlier)
        XCTAssertEqual(store.load(saturday)?.onlyMe, true, "another night's")
        store.shareAgain(saturday)
        XCTAssertEqual(store.load(saturday)?.onlyMe, false)
        XCTAssertEqual(store.load(saturday)?.title, "Maya's birthday")
    }

    private struct DraftedScreen: View {
        @ObservedObject var box: LiveBox
        let from: NightDraftSources
        let makeDraft: (String) -> AutoDraftModel
        var body: some View {
            LogNightView(flow: $box.flow, auth: AuthModel(), onClose: {}, photoSource: from, makeDraft: makeDraft,
                         animatesIn: false, inSteps: false)
        }
    }

    /// Regression (#412 review): the name typed and Only me turned on earlier on the morning's draft
    /// fill the log in too, and counted as Lore's: a new date cleared both.
    func testWhatYouSetOnTheMorningsDraftStaysWhenTheDateChanges() throws {
        let box = saturdayBox()
        let from = try fillsSaturday()
        let night = saturday
        let screen = DraftedScreen(box: box, from: from) { date in
            let model = AutoDraftModel(nightDate: date, sources: from)
            if date == night {
                model.title = "Maya's birthday"
                model.onlyMe = true
            }
            return model
        }
        try ScreenElements.onScreen(XLLayoutProbe.flowPage(screen)) { _ in
            spin { !box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.title, "Maya's birthday")
            XCTAssertTrue(box.flow.onlyMe)
            box.flow.date = earlier
            spin { box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.count, 0, "Lore's stop leaves")
            XCTAssertEqual(box.flow.title, "Maya's birthday")
            XCTAssertTrue(box.flow.onlyMe, "a night kept to yourself would be shared")
        }
    }

    // MARK: Taking a stop off

    /// The x on a stop's row takes it off, Undo puts it back, and one Lore found doesn't come back by
    /// itself.
    func testTheXOnARowTakesTheStopOffWithUndo() throws {
        let box = saturdayBox()
        try ScreenElements.onScreen(XLLayoutProbe.flowPage(LiveScreen(box: box, from: try fillsSaturday()))) { root in
            spin { !box.flow.stops.isEmpty }
            @MainActor func button(_ label: String) throws -> NSObject {
                spin { ScreenElements.button(label, in: ScreenElements.elements(in: root)) != nil }
                ScreenElements.waitUntilStill(root)
                let on = ScreenElements.elements(in: root)
                return try XCTUnwrap(ScreenElements.button(label, in: on), "\(label): \(ScreenElements.labels(on))")
            }
            let x = try button("Remove Employees Only")
            XCTAssertGreaterThanOrEqual(x.accessibilityFrame.width, 43.5)
            XCTAssertGreaterThanOrEqual(x.accessibilityFrame.height, 43.5)
            XCTAssertTrue(x.accessibilityActivate())
            spin { box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.count, 0)
            XCTAssertTrue(try button("Undo, put Employees Only back").accessibilityActivate())
            spin { !box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.map(\.name), ["Employees Only"])

            XCTAssertTrue(try button("Remove Employees Only").accessibilityActivate())
            box.flow.date = earlier
            spin(1) { false }
            box.flow.date = saturday
            spin(1) { false }
            XCTAssertEqual(box.flow.stops.count, 0, "taken off, and it came straight back")
        }
    }

    private final class Steps: ObservableObject { @Published var ranking = false }
    /// The form, gone while ranking and made again after it, as in the add flow.
    private struct RankAndBack: View {
        @ObservedObject var box: LiveBox
        @ObservedObject var steps: Steps
        let from: NightDraftSources
        @State private var memory = LogNightMemory()
        var body: some View {
            VStack {
                if steps.ranking {
                    Text("Ranking")
                } else {
                    LogNightView(flow: $box.flow, auth: AuthModel(), onClose: {}, photoSource: from, animatesIn: false,
                                 memory: $memory, inSteps: false)
                }
            }
        }
    }

    /// Regression (#412 review): the form forgot which stops you took off once you'd been to ranking
    /// and back, and a look at another date put them on the night again.
    func testAStopTakenOffStaysOffAfterRankingAndBack() throws {
        let box = saturdayBox()
        let steps = Steps()
        try ScreenElements.onScreen(XLLayoutProbe.flowPage(RankAndBack(box: box, steps: steps, from: try fillsSaturday()))) { root in
            spin { ScreenElements.button("Remove Employees Only", in: ScreenElements.elements(in: root)) != nil }
            ScreenElements.waitUntilStill(root)
            let on = ScreenElements.elements(in: root)
            let x = try XCTUnwrap(ScreenElements.button("Remove Employees Only", in: on), "\(ScreenElements.labels(on))")
            XCTAssertTrue(x.accessibilityActivate())
            spin { box.flow.stops.isEmpty }
            XCTAssertEqual(box.flow.stops.count, 0)

            @MainActor func shows(_ label: String) -> Bool { ScreenElements.labels(ScreenElements.elements(in: root)).contains(label) }
            steps.ranking = true
            spin { shows("Ranking") }
            steps.ranking = false
            spin { !shows("Ranking") && shows("Add a place") }
            // Time for it to read that night again.
            spin(0.5) { false }
            box.flow.date = earlier
            spin(1) { false }
            box.flow.date = saturday
            spin(2) { false }
            XCTAssertEqual(box.flow.stops.count, 0, "taken off, and it came back after ranking")
        }
    }

    /// A stop stays Lore's until something about it is the person's.
    func testChangingAFilledInStopMakesItYours() {
        func changed(_ change: (inout StopDraft) -> Void) -> Bool? {
            var s = StopDraft(tmpId: "t", name: "Smalls", category: .club, timeMinutes: 80)
            s.bestGuess = true
            s.fill = LogStopFill(night: saturday)
            change(&s)
            return s.fill?.checked
        }
        XCTAssertEqual(changed { _ in }, false)
        XCTAssertEqual(changed { $0.timeMinutes = 80 }, false)
        XCTAssertEqual(changed { $0.timeMinutes = 95 }, true)
        XCTAssertEqual(changed { $0.name = "Mezzrow" }, true)
        XCTAssertEqual(changed { $0.photos = [UIImage()] }, true)
        XCTAssertEqual(changed { $0.highlight = true }, true)
        XCTAssertEqual(changed { $0.take = .loved }, true)
        XCTAssertEqual(changed { $0.bestGuess = false }, true)
    }

    /// No photos that day, photos off, or not asked yet: it says so, offers your own places under
    /// their own name, and "Add a place" is there every time.
    func testWithNothingFromThePhotosYouCanStillLog() throws {
        let cases: [(NightDraftSources, String, String?)] = [
            (FixtureNightDraftSources(), "No photos from Sat, Dec 19.", nil),
            (sources(access: .denied), PhotoSuggestText.offTitle, PhotoSuggestText.settingsButton),
            (sources(access: .notAsked), PhotoSuggestText.askTitle, PhotoSuggestText.askButton),
        ]
        for (from, line, button) in cases {
            try ScreenElements.read(screen(night(), from), once: {
                ScreenElements.labels($0).contains { $0.contains(line) }
            }) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains { $0.contains(line) }, "\(line): \(labels)")
                XCTAssertNotNil(ScreenElements.button("Add a place", in: elements), "\(line): \(labels)")
                XCTAssertTrue(labels.contains("places you've been"), "\(line): \(labels)")
                XCTAssertNotNil(ScreenElements.button("Add Via Carota, dinner · 2 nights", in: elements), "\(line): \(labels)")
                if let button { XCTAssertNotNil(ScreenElements.button(button, in: elements), "\(line): \(labels)") }
            }
        }
    }

    /// Limited access says so instead of "no photos".
    func testLimitedAccessSaysWhichPhotosItMeans() throws {
        let some = FixtureNightDraftSources()
        some.photosLimited = true
        try ScreenElements.read(screen(night(), some)) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains("None of the photos you've shared with Lore are from Sat, Dec 19."), "\(labels)")
        }
    }

    /// Continue asks, then reads that day.
    func testAllowingPhotosBringsTheDaysPlaces() throws {
        let from = sources(access: .notAsked)
        try ScreenElements.read(screen(night(), from), once: {
            ScreenElements.button(PhotoSuggestText.askButton, in: $0) != nil
        }) { elements in
            let ask = try XCTUnwrap(ScreenElements.button(PhotoSuggestText.askButton, in: elements))
            XCTAssertEqual(from.photoAsks, 0, "it never asks by itself")
            XCTAssertTrue(ask.accessibilityActivate())
            spin { from.photoAsks > 0 && from.backgroundPhotoReads > 0 }
            XCTAssertEqual(from.photoAsks, 1)
            XCTAssertGreaterThan(from.backgroundPhotoReads, 0)
        }
    }

    // MARK: The dates at the top

    private func choices(_ box: LiveBox, now: Date) -> some View {
        struct Choices: View {
            @ObservedObject var box: LiveBox
            let now: Date
            var body: some View { LNNightChoices(date: $box.flow.date, now: now) }
        }
        return Choices(box: box, now: now)
    }

    /// One tap for last night and the two before it, the calendar for the rest, and the date chosen says so.
    func testTheRecentNightsAreOneTapAway() throws {
        let box = saturdayBox()
        try ScreenElements.onScreen(choices(box, now: at(20, 11)).padding(16)) { root in
            @MainActor func button(_ label: String) throws -> NSObject {
                let on = ScreenElements.elements(in: root)
                return try XCTUnwrap(ScreenElements.button(label, in: on), "\(label): \(ScreenElements.labels(on))")
            }
            for label in ["Last night", "Friday", "Thursday", "Another night"] {
                let frame = try button(label).accessibilityFrame
                XCTAssertGreaterThanOrEqual(frame.height, 43.5, label)
                XCTAssertGreaterThanOrEqual(frame.width, 43.5, label)
                XCTAssertLessThanOrEqual(frame.maxX, XLLayoutProbe.phone.width, label)
            }
            XCTAssertTrue(try button("Last night").accessibilityTraits.contains(.selected))
            XCTAssertTrue(try button("Thursday").accessibilityActivate())
            spin { (try? button("Thursday"))?.accessibilityTraits.contains(.selected) == true }
            XCTAssertEqual(box.flow.date, "2026-12-17")
            XCTAssertTrue(try button("Thursday").accessibilityTraits.contains(.selected))
            box.flow.date = earlier
            spin { (try? button("Another night"))?.accessibilityValue == "Dec 5, 2026" }
            XCTAssertEqual(try button("Another night").accessibilityValue, "Dec 5, 2026")
        }
    }

    /// The choices keep one row on the narrowest phone, tonight's included.
    func testTheDatesFitOneRowOnASmallPhone() {
        for now in [at(20, 11), at(19, 23)] {
            let size = UIHostingController(rootView: choices(saturdayBox(), now: now)
                .environment(\.dynamicTypeSize, .large)).sizeThatFits(in: CGSize(width: 375 - LN.edge * 2, height: 1_000))
            XCTAssertLessThan(size.height, 60, "\(now)")
        }
    }

    /// On a small phone the first stops are on the first screen, under the map and over the button.
    func testTheMapLeavesTheFirstStopsOnASmallPhonesScreen() throws {
        let stops = [StopDraft(tmpId: "a", name: "Bar Pisellino", category: .drinks, timeMinutes: 21 * 60 + 10,
                               latitude: pisellino.lat, longitude: pisellino.lon),
                     StopDraft(tmpId: "b", name: "Pacha", category: .club, timeMinutes: 60,
                               latitude: pacha.lat, longitude: pacha.lon)]
        try ScreenElements.read(screen(night(stops), nil), height: 667) { elements in
            let labels = ScreenElements.labels(elements)
            let second = try XCTUnwrap(elements.first { ($0.accessibilityLabel ?? "").hasPrefix("Stop 2: Pacha") }, "\(labels)")
            let rank = try XCTUnwrap(ScreenElements.button(LogNightView.rankTitle, in: elements), "\(labels)")
            XCTAssertLessThanOrEqual(second.accessibilityFrame.maxY, rank.accessibilityFrame.minY)
        }
    }

    /// The date is only at the top, and there's one name field, before and after the first stop.
    func testOneDateAndOneName() throws {
        let stop = StopDraft(tmpId: "a", name: "Smalls", category: .club, timeMinutes: 60)
        for box in [night(), night([stop])] {
            try ScreenElements.read(screen(box, nil)) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertFalse(labels.contains { $0.contains("dec 19") }, "\(labels)")
                XCTAssertEqual(labels.filter { $0 == "Name the night" }.count, 1, "\(labels)")
                let add = try XCTUnwrap(ScreenElements.button("Add a place", in: elements), "\(labels)")
                let name = try XCTUnwrap(elements.first { $0.accessibilityLabel == "Name the night" })
                XCTAssertLessThan(name.accessibilityFrame.minY, add.accessibilityFrame.minY, "the name comes first")
                if let row = elements.first(where: { ($0.accessibilityLabel ?? "").hasPrefix("Stop 1:") }) {
                    XCTAssertLessThan(row.accessibilityFrame.minY, add.accessibilityFrame.minY, "under the stops")
                }
            }
        }
    }

    /// The ribbon's hour labels grow upward with the text: the page keeps enough room over it that they
    /// never reach what's above.
    func testTheHourLabelsStayClearOfWhatsAboveThem() {
        for size in DynamicTypeSize.allCases where size.isAccessibilitySize {
            let label = UIHostingController(rootView: Text("11 PM").lnMono(10).fixedSize()
                .environment(\.dynamicTypeSize, size)).sizeThatFits(in: CGSize(width: 1_000, height: 1_000))
            XCTAssertGreaterThan(label.height, 0)
            XCTAssertLessThanOrEqual(label.height / 2 - NightRibbonView.labelY, NightRibbonView.labelOverhang, "\(size)")
        }
    }
}
