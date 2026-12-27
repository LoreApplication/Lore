import XCTest
import Photos
import UIKit
import LoreCore
@testable import LoreApp

/// Deepvision v2 in the app: video clips in the morning draft (read, never carried into the log
/// flow), a lone photo from inside a vehicle left off the "Add past nights" card, and what the
/// person says a stop was waiting for its night to be kept before it's told to Lore's crowd data
/// (`DeepvisionFeedbackOutbox`), which is on in every build since Dec 20.
/// Made-up places and photo ids: no photo library, no Vision, no Apple Maps, no network.
@MainActor
final class DeepvisionV2AppTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var calendar: Calendar { storedDayCalendar(timeZone: newYork) }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private let night = "2026-12-05"

    // Two bars a few doors apart, and one a mile away.
    private let spot = (lat: 40.73310, lon: -74.00370)
    private let farSpot = (lat: 40.74650, lon: -73.98800)
    private var cornerBar: ImportPlace {
        ImportPlace(name: "Corner Bar", category: .drinks, subtype: "Bar", area: "New York, NY",
                    latitude: spot.lat + 0.00018, longitude: spot.lon)
    }
    private var sideBar: ImportPlace {
        ImportPlace(name: "Side Street Bar", category: .drinks, subtype: "Bar", area: "New York, NY",
                    latitude: spot.lat - 0.00030, longitude: spot.lon)
    }
    private var lateRoom: ImportPlace {
        ImportPlace(name: "Late Room", category: .drinks, subtype: "Bar", area: "New York, NY",
                    latitude: farSpot.lat + 0.00018, longitude: farSpot.lon)
    }
    private func candidate(_ place: ImportPlace) -> DraftPlaceCandidate {
        DraftPlaceCandidate(name: place.name, category: place.category, latitude: place.latitude,
                            longitude: place.longitude, area: place.area)
    }

    // MARK: Fakes

    private final class Library: ImportPhotoReading {
        var access: ImportAccess = .allowed
        var found: [ImportPhoto]
        init(_ found: [ImportPhoto]) { self.found = found }
        func requestAccess() async -> ImportAccess { .allowed }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] { found }
    }

    private final class NoCalendar: ImportEventReading {
        var access: ImportAccess = .denied
        func requestAccess() async -> ImportAccess { .denied }
        func events(from start: Date, to end: Date) async -> [ImportEvent] { [] }
    }

    private final class Maps: ImportPlaceSearching {
        var all: [ImportPlace]
        init(_ all: [ImportPlace]) { self.all = all }
        func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] { all }
        func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] { all }
    }

    /// What the photos show, by id, and what was asked.
    private final class Looks: PhotoSceneReading, @unchecked Sendable {
        private let lock = NSLock()
        private let byId: [String: PhotoScene]
        private var asks: [(ids: [String], alone: Bool)] = []
        init(_ byId: [String: PhotoScene]) { self.byId = byId }
        func scenes(of mediaIds: [String], alone: Bool) async -> [PhotoScene] {
            note(mediaIds, alone)
            return mediaIds.compactMap { byId[$0] }
        }
        private func note(_ ids: [String], _ alone: Bool) {
            lock.lock(); defer { lock.unlock() }
            asks.append((ids, alone))
        }
        var asked: [(ids: [String], alone: Bool)] { lock.lock(); defer { lock.unlock() }; return asks }
    }

    /// What was handed to the server call.
    private final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [DeepvisionFeedbackBatch] = []
        func add(_ batch: DeepvisionFeedbackBatch) { lock.lock(); defer { lock.unlock() }; all.append(batch) }
        var batches: [DeepvisionFeedbackBatch] { lock.lock(); defer { lock.unlock() }; return all }
    }

    /// An outbox that is on, whose "server" is `sent`. `arrived` is fulfilled at each send.
    private func outbox(_ sent: Sent, arrived: XCTestExpectation? = nil) -> DeepvisionFeedbackOutbox {
        DeepvisionFeedbackOutbox(isOn: true, send: { batch in
            sent.add(batch)
            arrived?.fulfill()
        })
    }

    private func importModel(_ photos: [ImportPhoto], places: [ImportPlace]) -> NightImportModel {
        let suite = "DeepvisionV2AppTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let now = at(13, 12)
        return NightImportModel(calendar: NoCalendar(), photos: Library(photos), places: Maps(places),
                                skipped: SkippedNightStore(defaults: defaults, userId: { "user-a" }), now: { now },
                                timeZone: newYork)
    }

    private func barPhotos() -> [ImportPhoto] {
        (0..<3).map { ImportPhoto(id: "bar-\($0)", takenAt: at(5, 22, $0 * 15), latitude: spot.lat, longitude: spot.lon,
                                  accuracy: 10, altitude: PhotoAltitude(meters: 31.4, accuracy: 3)) }
    }

    private func card(_ model: NightImportModel, file: StaticString = #filePath, line: UInt = #line) throws -> ImportCard {
        guard case .card(let card) = model.phase else {
            XCTFail("no card, the phase is \(model.phase)", file: file, line: line)
            throw XCTSkip("no card")
        }
        return card
    }

    // MARK: "Add past nights": a lone photo from a ride

    func testALonePhotoThatShowsTheInsideOfAVehicleIsLeftOffTheCard() async throws {
        let ride = ImportPhoto(id: "ride", takenAt: at(5, 23, 20), latitude: farSpot.lat, longitude: farSpot.lon, accuracy: 10)
        // Not looked at: the lone photo is a stop like any other.
        let plain = importModel(barPhotos() + [ride], places: [cornerBar, lateRoom])
        await plain.scan()
        XCTAssertEqual(try card(plain).stops.map(\.place.name), ["Corner Bar", "Late Room"])

        // Looked at, and it's plainly the back seat: not a stop.
        let looks = Looks(["ride": PhotoScene(photoId: "ride", scores: [.vehicle: 0.9])])
        let seeing = importModel(barPhotos() + [ride], places: [cornerBar, lateRoom])
        seeing.photoScenes = looks
        await seeing.scan()
        XCTAssertEqual(try card(seeing).stops.map(\.place.name), ["Corner Bar"])
        XCTAssertTrue(looks.asked.contains { $0.ids == ["ride"] && $0.alone },
                      "a photo that would be a stop by itself is looked at past the faces in it")
        XCTAssertTrue(looks.asked.contains { $0.ids == ["bar-0", "bar-1", "bar-2"] && !$0.alone },
                      "the bar's photos are looked at for the scene")
    }

    func testALonePhotoThatShowsARoomIsStillAStop() async throws {
        let late = ImportPhoto(id: "late", takenAt: at(5, 23, 20), latitude: farSpot.lat, longitude: farSpot.lon, accuracy: 10)
        let model = importModel(barPhotos() + [late], places: [cornerBar, lateRoom])
        model.photoScenes = Looks(["late": PhotoScene(photoId: "late", scores: [.bar: 0.8])])
        await model.scan()
        XCTAssertEqual(try card(model).stops.map(\.place.name), ["Corner Bar", "Late Room"])
    }

    // MARK: A closer look at a stop the guess can't call

    // Four bars the same few steps from where the photos were: nothing on the phone tells them
    // apart, and none holds enough of the belief to skip a closer look. (Two neck and neck do: the
    // person's one tap settles those.)
    private var northBar: ImportPlace {
        ImportPlace(name: "North Bar", category: .drinks, subtype: "Bar", area: "New York, NY",
                    latitude: spot.lat + 0.00018, longitude: spot.lon)
    }
    private var southBar: ImportPlace {
        ImportPlace(name: "South Bar", category: .drinks, subtype: "Bar", area: "New York, NY",
                    latitude: spot.lat - 0.00018, longitude: spot.lon)
    }
    private var tiedBars: [ImportPlace] {
        [northBar, southBar,
         ImportPlace(name: "Upper Bar", category: .drinks, subtype: "Bar", area: "New York, NY",
                     latitude: spot.lat + 0.00019, longitude: spot.lon),
         ImportPlace(name: "West Bar", category: .drinks, subtype: "Bar", area: "New York, NY",
                     latitude: spot.lat - 0.00020, longitude: spot.lon)]
    }
    /// What the listings say: North Bar shut at 8 PM, South Bar is open until 2 AM.
    private var listedHours: [PlaceEnrichment] {
        [PlaceEnrichment(name: "North Bar", latitude: northBar.latitude, longitude: northBar.longitude,
                         hours: .daily(from: 11, to: 20, source: .listed)),
         PlaceEnrichment(name: "South Bar", latitude: southBar.latitude, longitude: southBar.longitude,
                         hours: .daily(from: 17, to: 26, source: .listed))]
    }

    /// A provider that counts the closer looks it's asked for and answers with what it was given.
    /// The first look is the phone's own, as the app's provider's is. Never the network.
    private final class Lookups: PlaceEnrichmentProvider, @unchecked Sendable {
        private let lock = NSLock()
        private let listed: [PlaceEnrichment]
        private var asks: [PlaceEnrichmentAsk] = []
        init(_ listed: [PlaceEnrichment] = []) { self.listed = listed }
        func enrichments(for places: [PlaceEnrichmentRequest], during stay: DateInterval) async -> [PlaceEnrichment] {
            DeepvisionPlaceEnricher.onDevice(places)
        }
        func closerLook(_ ask: PlaceEnrichmentAsk) async -> [PlaceEnrichment] {
            note(ask)
            return listed.filter { known in ask.places.contains { $0.name == known.name } }
        }
        private func note(_ ask: PlaceEnrichmentAsk) {
            lock.lock(); defer { lock.unlock() }
            asks.append(ask)
        }
        var asked: [PlaceEnrichmentAsk] { lock.lock(); defer { lock.unlock() }; return asks }
    }

    func testTheCloserLookIsOn() {
        XCTAssertTrue(LaunchFlags.deepvisionPlaces)
    }

    func testAStopTheGuessCantCallGetsOneCloserLookOnTheCardAndListedHoursSettleIt() async throws {
        // With only the phone to go on it's a tie, and the first by name is shown.
        let plain = importModel(barPhotos(), places: tiedBars)
        await plain.scan()
        XCTAssertEqual(try card(plain).stops.first?.place.name, "North Bar")

        let lookups = Lookups(listedHours)
        let model = importModel(barPhotos(), places: tiedBars)
        model.enricher = lookups
        await model.scan()
        XCTAssertEqual(lookups.asked.count, 1, "one closer look for the one unsure stop")
        XCTAssertEqual(lookups.asked.first?.places.map(\.name), ["North Bar", "South Bar", "Upper Bar"], "its top places, three at most")
        XCTAssertEqual(try card(model).stops.first?.place.name, "South Bar", "the one that was open at 10 PM")
    }

    func testAStopTheGuessIsSureOfOnTheCardIsNeverAskedAbout() async throws {
        let lookups = Lookups(listedHours)
        let model = importModel(barPhotos(), places: [cornerBar])
        model.enricher = lookups
        await model.scan()
        XCTAssertEqual(try card(model).stops.first?.place.name, "Corner Bar")
        XCTAssertEqual(lookups.asked.count, 0, "a confident stop makes no call")
    }

    /// Two bars neck and neck are each surer than the gate's threshold: the card asks the person
    /// instead, with both as one-tap choices.
    func testTwoTiedBarsAreLeftToThePerson() async throws {
        let lookups = Lookups(listedHours)
        let model = importModel(barPhotos(), places: [northBar, southBar])
        model.enricher = lookups
        await model.scan()
        XCTAssertEqual(lookups.asked.count, 0)
        XCTAssertEqual(ImportCardView.unsureChoices(try card(model).stops[0]).map(\.place.name), ["North Bar", "South Bar"])
    }

    /// Photos with no bar or restaurant near them, between two stops that have one: someone's
    /// place, and Google Places is never asked about it.
    func testAStopWithNoPlaceNearItIsAHousePartyAndNothingIsAskedAboutIt() async throws {
        let home = (0..<3).map { ImportPhoto(id: "home-\($0)", takenAt: at(5, 21, $0 * 15), latitude: 40.7200,
                                             longitude: -74.0150, accuracy: 10) }
        let lookups = Lookups(listedHours)
        let model = importModel(home + barPhotos(), places: [cornerBar])
        model.enricher = lookups
        await model.scan()
        let stops = try card(model).stops
        XCTAssertEqual(stops.map(\.place.name), [DeepvisionConfig.defaultHousePartyLabel, "Corner Bar"])
        XCTAssertEqual(stops.first?.place.subtype, PrivatePlace.subtype)
        XCTAssertEqual(stops.first?.photoIds, ["home-0", "home-1", "home-2"])
        XCTAssertEqual(lookups.asked.count, 0)

        // Nothing but a home all evening is suggested too, with nothing asked of Google Places.
        let nightIn = importModel(home, places: [cornerBar])
        nightIn.enricher = lookups
        await nightIn.scan()
        XCTAssertEqual(try card(nightIn).stops.map(\.place.subtype), [PrivatePlace.subtype])
        XCTAssertEqual(lookups.asked.count, 0)
    }

    func testACloserLookThatComesToNothingLeavesTheCardsGuessAsItWas() async throws {
        // Capped, offline, no key on the server: nothing comes back.
        let lookups = Lookups()
        let model = importModel(barPhotos(), places: tiedBars)
        model.enricher = lookups
        await model.scan()
        XCTAssertEqual(lookups.asked.count, 1)
        XCTAssertEqual(try card(model).stops.first?.place.name, "North Bar", "the phone's own guess stands")
    }

    func testTheMorningDraftTakesACloserLookOnlyAtAStopItCantCall() async throws {
        let media = (0..<3).map {
            DraftPhoto(id: "p\($0)", takenAt: at(5, 22, $0 * 10), latitude: spot.lat, longitude: spot.lon, accuracy: 10)
        }
        let now = at(6, 10)

        // Four bars neck and neck: one closer look, and the listed hours settle it.
        let unsure = FixtureNightDraftSources(photos: media, places: tiedBars.map(candidate))
        unsure.closerLooks = listedHours
        let draft = AutoDraftModel(nightDate: night, sources: unsure, calendar: calendar, now: { now })
        await draft.build()
        XCTAssertEqual(unsure.closerLookAsks.count, 1)
        XCTAssertEqual(unsure.closerLookAsks.first?.places.map(\.name), ["North Bar", "South Bar", "Upper Bar"])
        XCTAssertEqual(draft.stops.first?.name, "South Bar", "the one that was open at 10 PM")

        // Nothing comes back: the phone's own guess stands.
        let quiet = FixtureNightDraftSources(photos: media, places: tiedBars.map(candidate))
        let plain = AutoDraftModel(nightDate: night, sources: quiet, calendar: calendar, now: { now })
        await plain.build()
        XCTAssertEqual(quiet.closerLookAsks.count, 1)
        XCTAssertEqual(plain.stops.first?.name, "North Bar")

        // One bar right there: sure, and never asked about.
        let sure = FixtureNightDraftSources(photos: media, places: [candidate(cornerBar)])
        sure.closerLooks = listedHours
        let easy = AutoDraftModel(nightDate: night, sources: sure, calendar: calendar, now: { now })
        await easy.build()
        XCTAssertEqual(easy.stops.first?.name, "Corner Bar")
        XCTAssertEqual(sure.closerLookAsks.count, 0, "a confident stop makes no call")
    }

    // MARK: "Add past nights": the answer waits for the night to be kept

    func testPickingAnotherPlaceOnTheCardIsHeldAndSentOnceTheNightIsSaved() async throws {
        let sent = Sent()
        let arrived = expectation(description: "the feedback is sent")
        let box = outbox(sent, arrived: arrived)
        let model = importModel(barPhotos(), places: [cornerBar, sideBar])
        model.feedback = box
        await model.scan()
        let shown = try card(model)
        let stop = try XCTUnwrap(shown.stops.first)
        XCTAssertEqual(stop.place.name, "Corner Bar", "the nearer of the two")
        XCTAssertEqual(box.heldCount, 0, "nothing is held until the person says something")

        model.change(stop.id, to: sideBar)
        XCTAssertEqual(try card(model).stops.first?.place.name, "Side Street Bar")
        XCTAssertEqual(box.heldCount, 1)
        XCTAssertEqual(sent.batches.count, 0, "and nothing is sent while the night is only a card")

        // The night was ranked and saved with that stop on it.
        box.nightSaved(date: shown.date, venues: ["Side Street Bar"])
        await fulfillment(of: [arrived], timeout: 5)
        XCTAssertEqual(box.heldCount, 0, "sent once")
        let batch = try XCTUnwrap(sent.batches.first)
        XCTAssertEqual(batch.nightDate, night)
        let answer = try XCTUnwrap(batch.stops.first)
        XCTAssertEqual(batch.stops.count, 1)
        XCTAssertEqual(answer.venue, "Side Street Bar")
        XCTAssertEqual(answer.guess, "Corner Bar")
        XCTAssertTrue(answer.choice.pickedByHand)
        XCTAssertNotEqual(answer.choice, .searched, "it was one of the places Lore had found")
        XCTAssertEqual(answer.latitude, 40.7331, accuracy: 0.000_000_1, "where the photos were, rounded to about 11 m")
        XCTAssertEqual(answer.longitude, -74.0037, accuracy: 0.000_000_1)
        XCTAssertEqual(answer.venueLatitude, sideBar.latitude, "the place's own pin")
        XCTAssertEqual(answer.altitudeMeters, 31)
        XCTAssertEqual(answer.accuracyMeters, 10)
        XCTAssertEqual(answer.minutes, 22 * 60, "to the quarter hour")
    }

    func testKeepingTheGuessOnTheCardIsAConfirmation() async throws {
        let box = outbox(Sent())
        let model = importModel(barPhotos(), places: [cornerBar, sideBar])
        model.feedback = box
        await model.scan()
        let stop = try XCTUnwrap(try card(model).stops.first)
        model.change(stop.id, to: stop.place)
        XCTAssertEqual(box.heldCount, 1)
        // Changing it afterwards replaces the answer: the last thing said is what counts.
        model.change(stop.id, to: sideBar)
        XCTAssertEqual(box.heldCount, 1)
    }

    func testAPlaceFoundWithSearchIsMarkedSearched() async throws {
        let sent = Sent()
        let arrived = expectation(description: "the feedback is sent")
        let box = outbox(sent, arrived: arrived)
        let model = importModel(barPhotos(), places: [cornerBar, sideBar])
        model.feedback = box
        await model.scan()
        let shown = try card(model)
        let typed = ImportPlace(name: "Back Room", category: .drinks, subtype: "Bar", area: "New York, NY",
                                latitude: spot.lat + 0.0004, longitude: spot.lon + 0.0003)
        model.change(shown.stops[0].id, to: typed)
        box.nightSaved(date: shown.date, venues: ["Back Room"])
        await fulfillment(of: [arrived], timeout: 5)
        XCTAssertEqual(sent.batches.first?.stops.first?.choice, .searched)
        XCTAssertNil(sent.batches.first?.stops.first?.rank)
    }

    /// Closed and read again, the night starts over: an answer from the time before may be about a stop
    /// that's grouped differently now, or that becomes a house party.
    func testANightReadAgainForgetsWhatWasAnsweredBefore() async throws {
        let box = outbox(Sent())
        let model = importModel(barPhotos(), places: [cornerBar, sideBar])
        model.feedback = box
        await model.scan()
        model.change(try card(model).stops[0].id, to: sideBar)
        XCTAssertEqual(box.heldCount, 1)
        await model.scan()
        _ = try card(model)
        XCTAssertEqual(box.heldCount, 0)
    }

    /// "Sam's apartment", typed on an earlier night and guessed again here, is never told.
    func testAPlaceOnlyYouKnowIsNotToldFromTheCardOrTheDraft() async throws {
        let sams = KnownPlace(name: "Sam's apartment", category: .other, latitude: spot.lat, longitude: spot.lon)
        let box = outbox(Sent())
        let model = importModel(barPhotos(), places: [cornerBar, sideBar])
        model.feedback = box
        model.loggedPlaces = { [sams] }
        await model.scan()
        let stop = try XCTUnwrap(try card(model).stops.first)
        let home = try XCTUnwrap(([stop.place] + stop.alternatives).first { $0.name == sams.name })
        model.change(stop.id, to: home)
        XCTAssertEqual(box.heldCount, 0)

        let drafted = DraftStop(source: .visit, arrival: at(5, 22), departure: at(5, 23, 30), latitude: spot.lat, longitude: spot.lon)
        let match = try XCTUnwrap(NightDraftRules.pickVenue(for: drafted, candidates: [candidate(cornerBar)], calendar: calendar,
                                                            history: PlaceHistory(logged: [sams])))
        let asked = try XCTUnwrap(AutoDraftModel.asked(about: AssessedDraftStop(stop: drafted, match: match, isSure: false),
                                                       nightDate: night, heights: [], timeZone: newYork))
        XCTAssertEqual(asked.onlyYours, [sams.name])
        XCTAssertNil(asked.answer(picked: ImportPlace(known: sams)))
    }

    func testASkippedNightSendsNothing() async throws {
        let sent = Sent()
        let box = outbox(sent)
        let model = importModel(barPhotos(), places: [cornerBar, sideBar])
        model.feedback = box
        await model.scan()
        let shown = try card(model)
        model.change(shown.stops[0].id, to: sideBar)
        XCTAssertEqual(box.heldCount, 1)
        await model.skip()
        XCTAssertEqual(box.heldCount, 0, "a skipped night's answers are forgotten")
        box.nightSaved(date: shown.date, venues: ["Side Street Bar"])
        XCTAssertEqual(sent.batches.count, 0)
    }

    func testAnAnswerIsDroppedWhenItsPlaceIsNoLongerOnTheSavedNight() async throws {
        let sent = Sent()
        let box = outbox(sent)
        let model = importModel(barPhotos(), places: [cornerBar, sideBar])
        model.feedback = box
        await model.scan()
        let shown = try card(model)
        model.change(shown.stops[0].id, to: sideBar)
        // Changed again in New night out before saving: the saved night has another place.
        box.nightSaved(date: shown.date, venues: ["Somewhere Else"])
        XCTAssertEqual(box.heldCount, 0)
        XCTAssertEqual(sent.batches.count, 0)
    }

    // MARK: On, and off

    func testFeedbackIsOnInEveryBuildAndAnOutboxTurnedOffHoldsAndSendsNothing() async {
        XCTAssertTrue(LaunchFlags.deepvisionFeedback,
                      "a new kind of data on Lore's server: on since Dec 20, and the privacy policy says so")
        let answer = DeepvisionFeedbackContext(nightDate: night, pin: ImportSpot(latitude: spot.lat, longitude: spot.lon),
                                               arrival: at(5, 22), timeZone: newYork, guess: "Corner Bar")
            .answer(picked: sideBar)
        XCTAssertNotNil(answer)

        // The app's own outbox follows the flag: it holds the answer until the night is kept.
        // Put away again here, so nothing waits in it for another test (and nothing is sent).
        let shared = DeepvisionFeedbackOutbox.shared
        shared.discard(nightDate: night)
        let before = shared.heldCount
        shared.hold(answer)
        XCTAssertEqual(shared.heldCount, before + 1)
        shared.discard(nightDate: night)
        XCTAssertEqual(shared.heldCount, before, "a night put away takes its answers with it")

        // Turned off, an outbox holds nothing and sends nothing.
        let sent = Sent()
        let never = expectation(description: "nothing is sent")
        never.isInverted = true
        let off = DeepvisionFeedbackOutbox(isOn: false, send: { batch in
            sent.add(batch)
            never.fulfill()
        })
        off.hold(answer)
        XCTAssertEqual(off.heldCount, 0)
        off.nightSaved(date: night, venues: ["Side Street Bar"])
        await fulfillment(of: [never], timeout: 0.3)
        XCTAssertEqual(sent.batches.count, 0)
    }

    func testLoggingOutForgetsWhatWasHeld() {
        let box = outbox(Sent())
        box.hold(DeepvisionFeedbackContext(nightDate: night, pin: ImportSpot(latitude: spot.lat, longitude: spot.lon),
                                           arrival: at(5, 22), timeZone: newYork, guess: "Corner Bar")
            .answer(picked: sideBar))
        XCTAssertEqual(box.heldCount, 1)
        box.removeAll()
        XCTAssertEqual(box.heldCount, 0)
    }

    // MARK: The morning draft: answers

    private func asking(feedback: DeepvisionFeedbackOutbox,
                        dismissals: NightDraftDismissalStore = .shared) -> AutoDraftModel {
        let places = [cornerBar, sideBar, lateRoom].map(candidate)
        let choices = places.enumerated().map { i, p in
            DeepvisionOption(place: p, distance: 20 + Double(i) * 4, score: -1 - Double(i), confidence: 0.2)
        }
        let asked = DeepvisionFeedbackContext(nightDate: night, pin: ImportSpot(latitude: spot.lat, longitude: spot.lon),
                                              altitude: 31.4, accuracy: 12, arrival: at(5, 22, 37), timeZone: newYork,
                                              guess: cornerBar.name, options: places.map(\.name))
        let review = AutoDraftModel.ReviewStop(
            id: "draft-0", name: cornerBar.name, category: cornerBar.category, area: nil, latitude: cornerBar.latitude,
            longitude: cornerBar.longitude, arrival: at(5, 22, 37), departure: at(5, 23, 30), fromVisit: true, photoIds: [],
            isSure: false, alternatives: Array(places.dropFirst()), options: choices,
            stopSpot: ImportSpot(latitude: spot.lat, longitude: spot.lon), asked: asked)
        return AutoDraftModel(nightDate: night, readyStops: [review], sources: FixtureNightDraftSources(),
                              calendar: calendar, feedback: feedback, dismissals: dismissals)
    }

    /// The card's "Not a night out" does both: the night stays dismissed (#370), and what was
    /// answered on its draft is forgotten (Deepvision).
    func testNotANightOutDismissesTheNightAndForgetsItsAnswers() {
        let suite = "DeepvisionV2AppTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = NightDraftDismissalStore(defaults: defaults)
        let box = outbox(Sent())
        let draft = asking(feedback: box, dismissals: store)
        draft.choose("draft-0", candidate(sideBar))
        XCTAssertEqual(box.heldCount, 1)
        draft.notANightOut()
        XCTAssertEqual(box.heldCount, 0)
        XCTAssertNotNil(store.all.byNight[night])
    }

    func testTappingTheThirdChoiceOnTheDraftIsSentAsOptionThree() async throws {
        let sent = Sent()
        let arrived = expectation(description: "the feedback is sent")
        let box = outbox(sent, arrived: arrived)
        let draft = asking(feedback: box)
        draft.choose("draft-0", candidate(lateRoom))
        XCTAssertEqual(draft.stops.first?.name, "Late Room")
        XCTAssertEqual(box.heldCount, 1)
        box.nightSaved(date: night, venues: ["Late Room"])
        await fulfillment(of: [arrived], timeout: 5)
        let answer = try XCTUnwrap(sent.batches.first?.stops.first)
        XCTAssertEqual(answer.choice, .option3)
        XCTAssertEqual(answer.rank, 3)
        XCTAssertEqual(answer.venue, "Late Room")
        XCTAssertEqual(answer.guess, "Corner Bar")
        XCTAssertEqual(answer.altitudeMeters, 31)
        XCTAssertEqual(answer.accuracyMeters, 15, "rounded up to 5 m")
        XCTAssertEqual(answer.minutes, 22 * 60 + 30)
        XCTAssertEqual(answer.latitude, 40.7331, accuracy: 0.000_000_1)
    }

    func testYesAndATapOnTheGuessAreConfirmationsAndTheSecondChoiceIsOptionTwo() async throws {
        for step in ["yes", "guess", "second"] {
            let sent = Sent()
            let arrived = expectation(description: "the feedback is sent (\(step))")
            let box = outbox(sent, arrived: arrived)
            let draft = asking(feedback: box)
            switch step {
            case "yes": draft.answer("draft-0", wasThere: true)
            case "guess": draft.choose("draft-0", candidate(cornerBar))
            default: draft.choose("draft-0", candidate(sideBar))
            }
            let name = step == "second" ? "Side Street Bar" : "Corner Bar"
            box.nightSaved(date: night, venues: [name])
            await fulfillment(of: [arrived], timeout: 5)
            let answer = try XCTUnwrap(sent.batches.first?.stops.first)
            XCTAssertEqual(answer.choice, step == "second" ? .option2 : .confirmed, step)
            XCTAssertEqual(answer.guess, step == "second" ? "Corner Bar" : nil, step)
        }
    }

    func testNoSomeonesPlaceAndNotANightOutSendNothing() {
        let sent = Sent()
        let box = outbox(sent)
        // "No": the stop goes, and there's nothing to say about it.
        let no = asking(feedback: box)
        no.answer("draft-0", wasThere: false)
        XCTAssertEqual(box.heldCount, 0)

        // Someone's place never leaves the phone, even after a Yes.
        let home = asking(feedback: box)
        home.answer("draft-0", wasThere: true)
        XCTAssertEqual(box.heldCount, 1)
        home.makeSomeonesPlace("draft-0")
        XCTAssertEqual(box.heldCount, 0, "the Yes no longer stands")
        box.nightSaved(date: night, venues: home.stops.map(\.name))
        XCTAssertEqual(box.heldCount, 0)
        XCTAssertEqual(sent.batches.count, 0, "the place that was confirmed isn't on the saved night")

        // Picked, then taken off the draft.
        let gone = asking(feedback: box)
        gone.choose("draft-0", candidate(sideBar))
        gone.remove("draft-0")
        XCTAssertEqual(box.heldCount, 0)

        // "Not a night out": the draft is put away, and so are its answers.
        let away = asking(feedback: box)
        away.choose("draft-0", candidate(sideBar))
        XCTAssertEqual(box.heldCount, 1)
        away.putAway()
        XCTAssertEqual(box.heldCount, 0)
    }

    func testADraftWithNoOutboxWorksAsBefore() {
        let places = [cornerBar, sideBar].map(candidate)
        let review = AutoDraftModel.ReviewStop(
            id: "draft-0", name: cornerBar.name, category: cornerBar.category, area: nil, latitude: cornerBar.latitude,
            longitude: cornerBar.longitude, arrival: at(5, 22), departure: at(5, 23), fromVisit: true, photoIds: [],
            isSure: false, alternatives: [places[1]])
        let draft = AutoDraftModel(nightDate: night, readyStops: [review], sources: FixtureNightDraftSources())
        draft.change("draft-0", to: places[1])
        XCTAssertEqual(draft.stops.first?.name, "Side Street Bar")
        draft.putAway()
    }

    // MARK: The morning draft: video clips

    func testTheMorningDraftAsksTheLibraryForPhotosAndVideoClips() {
        let predicate = DeviceNightDraftSources.mediaPredicate(in: DateInterval(start: at(5, 17), end: at(6, 7))).predicateFormat
        XCTAssertTrue(predicate.contains("creationDate"), predicate)
        XCTAssertTrue(predicate.contains("mediaType == \(PHAssetMediaType.image.rawValue)"), predicate)
        XCTAssertTrue(predicate.contains("mediaType == \(PHAssetMediaType.video.rawValue)"), predicate)
        XCTAssertFalse(predicate.contains("mediaType == \(PHAssetMediaType.audio.rawValue)"), predicate)
    }

    func testAClipHelpsFindTheStopAndIsReadButNeverGoesToTheLogFlow() async throws {
        // Two photos and a clip: with the clip, enough for a photo stop.
        let media = [DraftPhoto(id: "p0", takenAt: at(5, 22, 0), latitude: spot.lat, longitude: spot.lon, accuracy: 10),
                     DraftPhoto(id: "clip", takenAt: at(5, 22, 10), latitude: spot.lat, longitude: spot.lon, accuracy: 10,
                                altitude: PhotoAltitude(meters: 31.4, accuracy: 3), isVideo: true),
                     DraftPhoto(id: "p1", takenAt: at(5, 22, 20), latitude: spot.lat, longitude: spot.lon, accuracy: 10)]
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        let sources = FixtureNightDraftSources(photos: media, places: [candidate(cornerBar)],
                                               images: ["p0": image, "clip": image, "p1": image])
        sources.photoScenes = ["clip": PhotoScene(photoId: "clip", scores: [.bar: 0.8])]
        XCTAssertTrue(AutoDraftModel.hasMaterial(nightDate: night, sources: sources, calendar: calendar, now: at(6, 10)),
                      "a clip counts toward there being something to draft from")
        let now = at(6, 10)
        let draft = AutoDraftModel(nightDate: night, sources: sources, calendar: calendar, now: { now })
        await draft.build()
        XCTAssertEqual(draft.phase, .ready)
        let stop = try XCTUnwrap(draft.stops.first)
        XCTAssertEqual(draft.stops.count, 1)
        XCTAssertEqual(stop.name, "Corner Bar")
        XCTAssertEqual(stop.photoIds, ["p0", "p1"], "the clip isn't one of the stop's photos")
        XCTAssertEqual(stop.clipCount, 1)
        XCTAssertEqual(sources.sceneAsks, [["p0", "p1", "clip"]], "but it's looked at with them")
        XCTAssertEqual(stop.asked?.altitude, 31.4, "and it says how high up the stop was")
        XCTAssertEqual(stop.asked?.guess, "Corner Bar")

        // Nothing of the clip is shown as a photo or handed to New night out.
        XCTAssertEqual(draft.photoIds, ["p0", "p1"])
        XCTAssertNil(draft.thumbnails["clip"])
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.stops.count, 1)
        XCTAssertEqual(flow.stops[0].photos.count, 2)
    }

    // MARK: The readers

    func testTheSceneReaderLooksAtAFewPhotosOffTheMainThreadAndKeepsTheirOrder() async {
        let reader = PhotoSceneReader(budget: 30, look: { id, alone, _ in
            XCTAssertFalse(Thread.isMainThread)
            if id == "p0" { usleep(50_000) }
            return id == "p2" ? nil : PhotoScene(photoId: id, scores: alone ? [.vehicle: 0.9] : [.dining: 0.7])
        })
        let seen = await reader.scenes(of: ["p0", "p1", "p2"], alone: false)
        XCTAssertEqual(seen.map(\.photoId), ["p0", "p1"], "in the order taken; one that can't be opened is left out")
        XCTAssertEqual(seen.first?[.dining], 0.7)
        let lone = await reader.scenes(of: ["p0"], alone: true)
        XCTAssertEqual(lone.first?[.vehicle], 0.9)
        let none = await reader.scenes(of: [], alone: false)
        XCTAssertEqual(none, [])
        // Nine photos: only the few spread across the stay are looked at.
        let many = await reader.scenes(of: (0..<9).map { "q\($0)" }, alone: false)
        XCTAssertEqual(many.count, PhotoSharpness.maxMeasured)
    }

    func testTheSceneReaderStopsAtItsBudgetWithWhatItHas() async {
        let reader = PhotoSceneReader(budget: 0.2, look: { id, _, job in
            if id == "slow" {
                // A still's scene is kept as soon as it's seen, then the clip's frames take too long.
                job.keep(PhotoScene(photoId: id, scores: [.bar: 0.6]))
                usleep(1_500_000)
                return PhotoScene(photoId: id, scores: [.bar: 0.6, .club: 0.9])
            }
            return PhotoScene(photoId: id, scores: [.dining: 0.5])
        })
        let started = Date()
        let seen = await reader.scenes(of: ["quick", "slow"], alone: false)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.2, "it doesn't wait for the slow one")
        XCTAssertEqual(seen.map(\.photoId), ["quick", "slow"])
        XCTAssertEqual(seen.last?[.club], 0, "what came after the budget is dropped")
        XCTAssertEqual(seen.last?[.bar], 0.6)
        XCTAssertLessThanOrEqual(PhotoSceneReader().budget, 0.8)
    }

    func testAPhotoThatIsGoneReadsAsNothing() {
        XCTAssertNil(PhotoSceneReader.lookAt("no-such-photo", alone: true, job: PhotoSceneJob()))
        XCTAssertEqual(PhotoTextReader.readPhoto("no-such-photo", job: PhotoTextJob()), [])
        XCTAssertNil(PhotoTextReader.sharpness("no-such-photo"))
    }

    func testWordsReadSoFarAreKeptByPhotoWhileItsClipIsStillBeingRead() {
        let job = PhotoTextJob()
        job.expect(["p0", "p1"])
        job.add(["LATE ROOM"], for: "p1")
        job.add(["CORNER BAR"], for: "p0")
        job.add(["NOT EXPECTED"], for: "p9")
        job.add(["LATE ROOM", "OPEN TIL 4"], for: "p1")
        XCTAssertEqual(job.stop(), [["CORNER BAR"], ["LATE ROOM", "OPEN TIL 4"]], "in the order taken, the latest read of each")
        job.add(["TOO LATE"], for: "p0")
        XCTAssertEqual(job.stop(), [["CORNER BAR"], ["LATE ROOM", "OPEN TIL 4"]])
    }
}
