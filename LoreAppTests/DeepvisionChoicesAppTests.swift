import XCTest
import Photos
import LoreCore
@testable import LoreApp

/// What real nights of photos changed in the app: a stop Lore isn't sure of offers its top three
/// places as one-tap choices ("Add past nights" and the morning draft), a stop from the morning
/// after says "Next day", and video clips count as where you were without being added as photos.
/// Made-up places and photo ids: no photo library, no Apple Maps, no network.
@MainActor
final class DeepvisionChoicesAppTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    // Three restaurants on one block and a hotel.
    private let trattoria = ImportPlace(name: "Trattoria Nove", category: .dinner, latitude: 40.7331, longitude: -74.0037)
    private let handroll = ImportPlace(name: "Handroll Counter", category: .dinner, latitude: 40.7331, longitude: -74.0042)
    private let bistro = ImportPlace(name: "Bistro Vert", category: .dinner, latitude: 40.7334, longitude: -74.0039)
    private let hotel = ImportPlace(name: "The Marlow", category: .other, subtype: PlaceKind.hotelSubtype,
                                    latitude: 40.7333, longitude: -74.0040)

    private func options(_ places: [ImportPlace]) -> [DeepvisionOption<ImportPlace>] {
        places.enumerated().map { i, p in
            DeepvisionOption(place: p, distance: 20 + Double(i) * 4, score: -1 - Double(i), confidence: 0.2 - Double(i) * 0.02)
        }
    }

    private func stop(_ id: String = "1", decision: DeepvisionVerdict.Decision, places: [ImportPlace], at date: Date? = nil,
                      ids: [String] = ["a"], nextDay: Bool = false) -> MatchedStop {
        MatchedStop(id: id, place: places[0], alternatives: Array(places.dropFirst()), arrivedAt: date ?? at(5, 22, 31),
                    photoCount: ids.count, eventTitle: nil, timeZone: newYork, photoIds: ids,
                    verdict: DeepvisionVerdict(confidence: 0.2, decision: decision, fired: [.gps]),
                    topOptions: options(Array(places.prefix(3))), isNextDay: nextDay)
    }

    // MARK: "Add past nights"

    func testAnUnsureStopOffersItsTopThreeOnTheCard() {
        let unsure = stop(decision: .ask, places: [handroll, trattoria, bistro, hotel])
        XCTAssertEqual(ImportCardView.unsureChoices(unsure).map(\.place), [handroll, trattoria, bistro])
        let likely = stop(decision: .likely, places: [handroll, trattoria])
        XCTAssertEqual(ImportCardView.unsureChoices(likely).map(\.place), [handroll, trattoria])
        // Sure of it, or nothing to choose between: the card stays as it was.
        XCTAssertEqual(ImportCardView.unsureChoices(stop(decision: .confident, places: [handroll, trattoria])), [])
        XCTAssertEqual(ImportCardView.unsureChoices(stop(decision: .locked, places: [handroll, trattoria])), [])
        XCTAssertEqual(ImportCardView.unsureChoices(stop(decision: .ask, places: [handroll])), [])
    }

    func testAChoiceSaysItsKindAndDistanceAndVoiceOverSaysWhatATapDoes() {
        let unsure = stop(decision: .ask, places: [handroll, hotel, bistro])
        let choices = ImportCardView.unsureChoices(unsure)
        XCTAssertTrue(choices[1].detail().hasPrefix("Hotel · "), "a hotel is called a hotel, not Other")
        XCTAssertTrue(choices[0].detail().hasPrefix("Dinner · "))
        XCTAssertTrue(ImportCardView.choiceLabel(choices[0], for: unsure).hasPrefix("Keep Handroll Counter, Dinner"),
                      "the guess itself: tapping it keeps it")
        XCTAssertTrue(ImportCardView.choiceLabel(choices[1], for: unsure).hasPrefix("Choose The Marlow, Hotel"))
        XCTAssertFalse(ImportCardView.unsurePrompt.isEmpty)
    }

    func testOneTapOnAChoiceSettlesTheStop() {
        var card = ImportCard(date: "2026-12-05", stops: [stop(decision: .ask, places: [handroll, trattoria, bistro])])
        card.stops[0].choose(trattoria)
        XCTAssertEqual(card.stops[0].place, trattoria)
        XCTAssertEqual(ImportCardView.unsureChoices(card.stops[0]), [], "picked by hand: nothing left to ask")
        XCTAssertTrue(card.stops[0].alternatives.contains(handroll), "\"Not here?\" still has the old guess")

        // Tapping the guess confirms it.
        var kept = stop(decision: .ask, places: [handroll, trattoria, bistro])
        kept.choose(handroll)
        XCTAssertEqual(kept.place, handroll)
        XCTAssertEqual(ImportCardView.unsureChoices(kept), [])
    }

    func testAStopFromTheMorningAfterSaysNextDayWithItsRealTime() {
        let brunch = stop(decision: .ask, places: [bistro, trattoria], at: at(6, 12, 16), nextDay: true)
        XCTAssertEqual(ImportCardView.stopLine(brunch), "Next day · 12:15 PM · 1 photo")
        let night = stop(decision: .ask, places: [bistro, trattoria], at: at(5, 22, 31))
        XCTAssertEqual(ImportCardView.stopLine(night), "10:30 PM · 1 photo")
        // In the saved night it takes the last slot before 7 AM, after every other stop.
        XCTAssertEqual(brunch.timeMinutes(), 6 * 60 + 45)
    }

    // MARK: Video clips

    func testTheLibraryIsAskedForPhotosAndVideoClips() {
        let predicate = PhotoLibraryReader.mediaPredicate(from: at(5, 17), to: at(6, 7)).predicateFormat
        XCTAssertTrue(predicate.contains("creationDate"), predicate)
        XCTAssertTrue(predicate.contains("mediaType == \(PHAssetMediaType.image.rawValue)"), predicate)
        XCTAssertTrue(predicate.contains("mediaType == \(PHAssetMediaType.video.rawValue)"), predicate)
        XCTAssertFalse(predicate.contains("mediaType == \(PHAssetMediaType.audio.rawValue)"), predicate)
    }

    func testAClipStartsUncheckedSoItsFrameIsOnlyAddedIfAsked() {
        let s = stop(decision: .confident, places: [handroll], ids: ["photo-1", "clip-1", "photo-2"])
        var card = ImportCard(date: "2026-12-05", stops: [s], clipIds: ["clip-1", "clip-from-another-night"])
        XCTAssertTrue(card.isChecked("photo-1"))
        XCTAssertFalse(card.isChecked("clip-1"))
        XCTAssertEqual(card.addedPhotoIds(card.stops[0]), ["photo-1", "photo-2"])
        XCTAssertEqual(card.unchecked, ["clip-1"], "only this night's clips")
        card.togglePhoto("clip-1")
        XCTAssertEqual(card.addedPhotoIds(card.stops[0]), ["photo-1", "clip-1", "photo-2"])
        // No clips: every photo starts checked, as before.
        XCTAssertEqual(ImportCard(date: "2026-12-05", stops: [s]).unchecked, [])
    }

    // MARK: The morning draft

    private func candidate(_ place: ImportPlace) -> DraftPlaceCandidate {
        DraftPlaceCandidate(name: place.name, category: place.category, latitude: place.latitude,
                            longitude: place.longitude, subtype: place.subtype)
    }

    private func draft(sure: Bool = false) -> AutoDraftModel {
        let places = [handroll, trattoria, hotel].map(candidate)
        let choices = places.enumerated().map { i, p in
            DeepvisionOption(place: p, distance: 20 + Double(i) * 4, score: -1 - Double(i), confidence: 0.2)
        }
        let review = AutoDraftModel.ReviewStop(
            id: "draft-0", name: handroll.name, category: handroll.category, area: nil, latitude: handroll.latitude,
            longitude: handroll.longitude, arrival: at(5, 22), departure: at(5, 23), fromVisit: true, photoIds: [],
            isSure: sure, alternatives: Array(places.dropFirst()), options: choices)
        return AutoDraftModel(nightDate: "2026-12-05", readyStops: [review], sources: FixtureNightDraftSources())
    }

    func testTheDraftOffersTopChoicesAndOneTapPicksOne() throws {
        let model = draft()
        let asking = try XCTUnwrap(model.stops.first)
        XCTAssertEqual(asking.options.map(\.place.name), ["Handroll Counter", "Trattoria Nove", "The Marlow"])
        XCTAssertTrue(asking.asking)
        XCTAssertTrue(DraftStopRow.choiceLabel(asking.options[0], for: asking).hasPrefix("Keep Handroll Counter, Dinner"))
        XCTAssertTrue(DraftStopRow.choiceLabel(asking.options[2], for: asking).hasPrefix("Choose The Marlow, Hotel"))

        model.choose("draft-0", candidate(hotel))
        let picked = try XCTUnwrap(model.stops.first)
        XCTAssertEqual(picked.name, "The Marlow")
        XCTAssertEqual(picked.category, .other)
        XCTAssertTrue(picked.confirmed)
        XCTAssertTrue(picked.included)
        XCTAssertEqual(picked.options, [], "picked: nothing left to ask")
        XCTAssertEqual(picked.alternatives.first?.name, "Handroll Counter", "\"Change\" still has the old guess")
    }

    func testTappingTheDraftsOwnGuessKeepsIt() throws {
        let model = draft()
        model.choose("draft-0", candidate(handroll))
        let kept = try XCTUnwrap(model.stops.first)
        XCTAssertEqual(kept.name, "Handroll Counter")
        XCTAssertTrue(kept.confirmed)
        XCTAssertEqual(kept.options, [])
        XCTAssertEqual(kept.alternatives.map(\.name), ["Trattoria Nove", "The Marlow"], "nothing was swapped")
    }

    func testAnsweringOrChangingADraftStopClearsItsChoices() throws {
        let yes = draft()
        yes.answer("draft-0", wasThere: true)
        XCTAssertEqual(yes.stops.first?.options, [])
        let changed = draft(sure: true)
        changed.change("draft-0", to: candidate(trattoria))
        XCTAssertEqual(changed.stops.first?.name, "Trattoria Nove")
        XCTAssertEqual(changed.stops.first?.options, [])
        let home = draft()
        home.makeSomeonesPlace("draft-0")
        XCTAssertEqual(home.stops.first?.options.map(\.place.name), ["Handroll Counter", "Trattoria Nove", "The Marlow"],
                       "someone's place keeps the choices on the card")
        home.choose("draft-0", candidate(trattoria))
        XCTAssertEqual(home.stops.first?.name, "Trattoria Nove")
        XCTAssertEqual(home.stops.first?.isPrivatePlace, false)
    }
}
