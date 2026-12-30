import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The "Was this a night out?" card with its photo map (Noah's design A): the photos reaching the
/// card, when the map shows, "Change" and what's inside it, "Not a night out", and the checked
/// photos going up with a kept night. Made-up places and photo ids only; nothing reads this Mac's
/// photos, asks Apple Maps or uploads anything.
@MainActor
final class ImportPhotoMapCardTests: XCTestCase {

    // MARK: Fakes and made-up data

    /// No pictures: every pin falls back to its category, and nothing touches Photos.
    private struct NoImages: ImportPhotoImages {
        func thumbnail(_ id: String) async -> UIImage? { nil }
        func image(_ id: String) async -> UIImage? { nil }
    }

    /// Draws a small picture for any id, and keeps a list of the full-size reads: those are the
    /// photos that would be uploaded.
    private final class RecordingImages: ImportPhotoImages {
        private(set) var fullSize: [String] = []
        func thumbnail(_ id: String) async -> UIImage? { picture() }
        func image(_ id: String) async -> UIImage? {
            fullSize.append(id)
            return picture()
        }
        private func picture() -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
                UIColor.systemTeal.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }
        }
    }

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

    private let newYork = TimeZone(identifier: "America/New_York")!
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private let dante = ImportPlace(name: "Dante", category: .drinks, subtype: "Bar", area: "New York, NY",
                                    latitude: 40.7288, longitude: -74.0018)
    private let pisellino = ImportPlace(name: "Bar Pisellino", category: .drinks, area: "New York, NY",
                                        latitude: 40.7330, longitude: -74.0047)
    private let viaCarota = ImportPlace(name: "Via Carota", category: .dinner, area: "New York, NY",
                                        latitude: 40.7332, longitude: -74.0043)
    private let employeesOnly = ImportPlace(name: "Employees Only", category: .drinks, area: "New York, NY",
                                            latitude: 40.7335, longitude: -74.0062)
    /// A place with no location, as a missing one comes in.
    private let nowhere = ImportPlace(name: "Somewhere", category: .drinks, latitude: 0, longitude: 0)

    private func stop(_ id: String, _ place: ImportPlace, _ hour: Int, ids: [String] = [],
                      alternatives: [ImportPlace] = [], unsure: Bool = false) -> MatchedStop {
        MatchedStop(id: id, place: place, alternatives: alternatives, arrivedAt: at(5, hour), photoCount: ids.count,
                    eventTitle: nil, photoIds: ids,
                    verdict: DeepvisionVerdict(confidence: unsure ? 0.2 : 0.9, decision: unsure ? .ask : .confident,
                                               fired: [.gps]))
    }

    /// Lore isn't sure of Bar Pisellino.
    private var night: ImportCard {
        ImportCard(date: "2026-12-05", stops: [
            stop("1", dante, 21, ids: ["d1", "d2", "d3"]),
            stop("2", pisellino, 22, ids: ["p1", "p2", "p3", "p4"], alternatives: [viaCarota], unsure: true),
            stop("3", employeesOnly, 23, ids: ["e1", "e2"]),
        ])
    }

    private func view(_ card: ImportCard, expanded: String? = nil,
                      onChange: @escaping (String, ImportPlace) -> Void = { _, _ in },
                      onRemove: @escaping (String) -> Void = { _ in },
                      onSkip: @escaping () -> Void = {},
                      photos: ImportPhotoImages = NoImages()) -> ImportCardView {
        ImportCardView(card: card, title: .constant(""),
                       onChangeStop: onChange, onRemoveStop: onRemove, onTake: { _, _ in }, onKeep: {},
                       onSkip: onSkip, onClose: {}, photos: photos, expandedStop: expanded)
    }

    // MARK: The photos reach the card

    func testEachStopCarriesItsOwnPhotoIdsFromTheLibrary() async throws {
        let taken = (0..<3).map { ImportPhoto(id: "dante-\($0)", takenAt: at(5, 21, $0 * 5),
                                              latitude: dante.latitude, longitude: dante.longitude, accuracy: 10) }
            + (0..<2).map { ImportPhoto(id: "eo-\($0)", takenAt: at(5, 23, $0 * 5),
                                        latitude: employeesOnly.latitude, longitude: employeesOnly.longitude,
                                        accuracy: 10) }
        let now = at(13, 12)
        let m = NightImportModel(calendar: NoCalendar(), photos: Library(found: taken.reversed()),
                                 places: Places(all: [dante, employeesOnly]),
                                 skipped: SkippedNightStore(defaults: UserDefaults(suiteName: "ImportPhotoMap-\(UUID())")!,
                                                            userId: { "u" }),
                                 now: { now }, timeZone: newYork)
        await m.scan()
        guard case .card(let card) = m.phase else { return XCTFail("no card: \(m.phase)") }
        XCTAssertEqual(card.stops.map(\.place.name), ["Dante", "Employees Only"])
        XCTAssertEqual(card.stops.map(\.photoIds), [["dante-0", "dante-1", "dante-2"], ["eo-0", "eo-1"]],
                       "in the order they were taken")
        XCTAssertEqual(card.stops.map(\.photoCount), [3, 2])
        // The photos stay on the phone: a kept night's stops carry none of them.
        let flow = FlowState(importing: card, username: "dante")
        XCTAssertEqual(flow.stops.map(\.photos.count), [0, 0])
    }

    // MARK: The map

    func testTheMapHidesWithNoPhotosAndNoLocations() {
        XCTAssertTrue(ImportCardView.showsMap(night))
        let lost = ImportCard(date: "2026-12-05", stops: [stop("1", nowhere, 21)])
        XCTAssertFalse(ImportCardView.showsMap(lost))
        XCTAssertFalse(ImportCardView.showsMap(ImportCard(date: "2026-12-05", stops: [])))
        // Somewhere on the map, even without photos: its pin shows the category.
        let noPhotos = ImportCard(date: "2026-12-05", stops: [stop("1", dante, 21)])
        XCTAssertTrue(ImportCardView.showsMap(noPhotos))
        XCTAssertEqual(importMapPins(noPhotos.stops).map(\.photoId), [nil])
    }

    func testTheMapIsHiddenFromVoiceOverAndShrinksAtXL() throws {
        XCTAssertEqual(ImportCardView.mapHeight, 236)
        XCTAssertEqual(ImportCardView.mapHeightXL, 200, "shorter, but tall enough to tell the pins apart")
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view(night), size: size, height: 4_500) { elements in
                let labels = ScreenElements.labels(elements)
                // The list says it all instead.
                for name in ["Dante", "Bar Pisellino", "Employees Only"] {
                    XCTAssertTrue(labels.contains { $0.hasPrefix(name) && $0.contains("photos") }, "\(name): \(labels)")
                }
            }
        }
    }

    // MARK: Header and stops

    func testTheHeaderSaysTheDateAndWhy() {
        var card = night
        XCTAssertEqual(ImportCardView.headerLine(card), "Saturday, Dec 5, 2026 · 9 photos")
        card.stops[0].eventTitle = "Dante's birthday"
        XCTAssertEqual(ImportCardView.headerLine(card), "Saturday, Dec 5, 2026 · Dante's birthday · 9 photos")
        XCTAssertEqual(ImportCardView.headerLine(ImportCard(date: "2026-12-05", stops: [])), "Saturday, Dec 5, 2026")
    }

    func testAStopWithItsOwnTakeSaysSoWhenClosed() {
        let s = stop("1", dante, 21, ids: ["a", "b", "c"])
        XCTAssertEqual(ImportCardView.stopLine(s, take: nil), "9 PM · 3 photos")
        XCTAssertEqual(ImportCardView.stopLine(s, take: .meh), "9 PM · 3 photos · Not great")
    }

    func testChangeIsOnEveryClosedStopAndBigEnough() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view(night), size: size, height: 4_500) { elements in
                for name in ["Dante", "Bar Pisellino", "Employees Only"] {
                    let link = try XCTUnwrap(ScreenElements.button("Change \(name)", in: elements),
                                             "\(ScreenElements.labels(elements))")
                    XCTAssertGreaterThanOrEqual(link.accessibilityFrame.height, 44 - 0.01, "\(name) at \(size)")
                    XCTAssertGreaterThanOrEqual(link.accessibilityFrame.width, 44 - 0.01, "\(name) at \(size)")
                }
                XCTAssertNil(ScreenElements.button("Remove Dante", in: elements), "only an open card can remove")
            }
        }
    }

    // MARK: One-tap fixes on the closed card

    /// A stop Lore isn't sure of shows its next likeliest places on the closed card, so a wrong guess
    /// is one tap to fix. The rest stay under "Change".
    func testTheNextLikeliestPlacesAreOneTapOnTheClosedCard() throws {
        var card = night
        card.stops[1].alternatives = [viaCarota, employeesOnly, dante]
        var changed: [(String, ImportPlace)] = []
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view(card, onChange: { changed.append(($0, $1)) }), size: size,
                                    height: 4_500) { elements in
                let labels = ScreenElements.labels(elements)
                let pill = try XCTUnwrap(ScreenElements.button("Change to Via Carota", in: elements), "\(labels)")
                XCTAssertGreaterThanOrEqual(pill.accessibilityFrame.height, 44 - 0.01, "\(size)")
                XCTAssertNotNil(ScreenElements.button("Change to Employees Only", in: elements), "\(labels)")
                XCTAssertNil(ScreenElements.button("Change to Dante", in: elements), "two, not every place nearby")
                XCTAssertTrue(pill.accessibilityActivate())
            }
        }
        XCTAssertEqual(changed.map(\.0), ["2", "2"])
        XCTAssertEqual(changed.map(\.1), [viaCarota, viaCarota])
        XCTAssertEqual(ImportCardView.quickAlternatives(card.stops[1]), [viaCarota, employeesOnly])
    }

    /// A sure stop is its name, time, photos and Change: every stop had two more pills, a wall of them.
    /// A house party and Search are inside Change on every stop, sure or not.
    func testASureStopHasNoPillsUntilItIsOpened() throws {
        var card = night
        card.stops[0].alternatives = [viaCarota]
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view(card), size: size, height: 4_500) { elements in
                let buttons = elements.filter { $0.accessibilityTraits.contains(.button) }.compactMap(\.accessibilityLabel)
                XCTAssertEqual(buttons.filter { $0.hasPrefix("Change ") }.sorted(),
                               ["Change Bar Pisellino", "Change Dante", "Change Employees Only", "Change to Via Carota"], "\(size)")
                XCTAssertFalse(buttons.contains { $0.contains(PrivatePlace.defaultName) || $0.contains("Search") }, "\(buttons)")
            }
            try ScreenElements.read(view(card, expanded: "1"), size: size, height: 4_500) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertNotNil(ScreenElements.button("Change to \(PrivatePlace.defaultName)", in: elements), "\(labels)")
                XCTAssertNotNil(ScreenElements.button("Search for another place", in: elements), "\(labels)")
            }
        }
        XCTAssertEqual(ImportCardView.quickAlternatives(card.stops[0]), [])
    }

    func testThePillsGoOnceTheStopIsSettled() {
        var picked = stop("1", dante, 21, ids: ["d1", "d2"], alternatives: [viaCarota], unsure: true)
        XCTAssertEqual(ImportCardView.quickAlternatives(picked), [viaCarota])
        picked.choose(viaCarota)
        XCTAssertEqual(ImportCardView.quickAlternatives(picked), [], "picked by hand: nothing left to ask")
        let fromCalendar = stop("4", dante, 19, alternatives: [viaCarota], unsure: true)
        XCTAssertEqual(ImportCardView.quickAlternatives(fromCalendar), [], "no photos: nothing was guessed")
    }

    /// One tap makes the stop a house party, and the saved night has no spot for it. The guess is
    /// still a tap away.
    func testAHousePartyIsSavedWithItsPhotosAndNoSpot() {
        var card = night
        card.stops[1].choose(DeepvisionHouseParty.place(latitude: pisellino.latitude, longitude: pisellino.longitude))
        XCTAssertEqual(ImportCardView.listedAlternatives(card.stops[1]), [pisellino, viaCarota])
        let flow = FlowState(importing: card, username: "sam")
        XCTAssertEqual(flow.stops[1].name, DeepvisionConfig.defaultHousePartyLabel)
        XCTAssertEqual(flow.stops[1].subtype, PrivatePlace.subtype)
        XCTAssertNil(flow.stops[1].latitude)
        XCTAssertNil(flow.stops[1].longitude)
        XCTAssertNotNil(flow.stops[0].latitude, "the bar before it keeps its own")
    }

    /// A house party picked, then changed: it's on the list once, not as a second pill too.
    func testAHousePartyThatWasChangedIsListedOnce() throws {
        var card = night
        card.stops[1].choose(ImportCardView.houseParty(for: card.stops[1]))
        XCTAssertFalse(ImportCardView.listsHouseParty(card.stops[1]))
        card.stops[1].choose(viaCarota)
        XCTAssertFalse(ImportCardView.listsHouseParty(card.stops[1]), "the list has it")
        XCTAssertTrue(ImportCardView.listsHouseParty(card.stops[0]))
        try ScreenElements.read(view(card, expanded: "2"), height: 4_500) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertEqual(labels.filter { $0 == "Change to \(PrivatePlace.defaultName)" }.count, 1, "\(labels)")
        }
    }

    func testTwoListingsOfOneNameAreOnePill() {
        let again = ImportPlace(name: viaCarota.name, category: viaCarota.category,
                                latitude: viaCarota.latitude + 0.0002, longitude: viaCarota.longitude)
        let guessed = stop("1", pisellino, 21, ids: ["a"], alternatives: [viaCarota, again, employeesOnly], unsure: true)
        XCTAssertEqual(ImportCardView.quickAlternatives(guessed), [viaCarota, employeesOnly])
    }

    /// At the largest text every one-tap answer stays inside the card and is big enough to tap.
    func testTheAnswersStayOnTheCardAtTheLargestText() throws {
        var card = night
        card.stops[1].alternatives = [ImportPlace(name: "The Extraordinarily Long Named Cocktail Lounge and Restaurant",
                                                  category: .drinks, latitude: viaCarota.latitude,
                                                  longitude: viaCarota.longitude)]
        try ScreenElements.read(view(card), size: .accessibility5, height: 9_000) { elements in
            let answers = elements.filter {
                let label = $0.accessibilityLabel ?? ""
                return $0.accessibilityTraits.contains(.button)
                    && label.hasPrefix("Change to ")
            }
            XCTAssertEqual(answers.count, 1, "\(ScreenElements.labels(elements))")
            for answer in answers {
                let frame = answer.accessibilityFrame
                XCTAssertGreaterThanOrEqual(frame.height, 44 - 0.01, answer.accessibilityLabel ?? "")
                XCTAssertGreaterThanOrEqual(frame.width, 44 - 0.01, answer.accessibilityLabel ?? "")
                XCTAssertGreaterThanOrEqual(frame.minX, 0, answer.accessibilityLabel ?? "")
                XCTAssertLessThanOrEqual(frame.maxX, XLLayoutProbe.phone.width, answer.accessibilityLabel ?? "")
            }
        }
    }

    func testEachStopsButtonsHaveTheirOwnIdentifiers() {
        XCTAssertEqual(ImportCardView.choiceId(stop: 2, rank: 1), "stop.2.choice.1")
        XCTAssertNotEqual(ImportCardView.housePartyId(stop: 1), ImportCardView.housePartyId(stop: 2))
        XCTAssertNotEqual(ImportCardView.searchId(stop: 1), ImportCardView.searchId(stop: 2))
    }

    // MARK: Inside "Change"

    func testPickingAPillSwapsThePlace() throws {
        var changed: [(String, ImportPlace)] = []
        let v = view(night, expanded: "2", onChange: { changed.append(($0, $1)) })
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(v, size: size, height: 4_500) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains(ImportCardView.alternativesPrompt), "\(labels)")
                let pill = try XCTUnwrap(ScreenElements.button("Change to Via Carota", in: elements), "\(labels)")
                XCTAssertGreaterThanOrEqual(pill.accessibilityFrame.height, 44 - 0.01)
                let search = try XCTUnwrap(ScreenElements.button("Search for another place", in: elements))
                XCTAssertGreaterThanOrEqual(search.accessibilityFrame.height, 44 - 0.01)
                let take = elements.first { $0.accessibilityLabel == "Your take on Bar Pisellino" }
                XCTAssertEqual(take?.accessibilityValue, ImportCardView.sameTake, "the take menu is in the open card")
                XCTAssertNil(elements.first { $0.accessibilityLabel == "Your take on Dante" }, "only in the open card")
                XCTAssertTrue(pill.accessibilityActivate())
            }
        }
        XCTAssertEqual(changed.map(\.0), ["2", "2"])
        XCTAssertEqual(changed.map(\.1), [viaCarota, viaCarota])

        // The model takes the pick the same way as before: the guess becomes an alternative.
        var card = night
        card.stops[1].choose(viaCarota)
        XCTAssertEqual(card.stops[1].place, viaCarota)
        XCTAssertEqual(card.stops[1].alternatives, [pisellino])
    }

    func testTheOpenCardRemovesTheStop() throws {
        var removed: [String] = []
        try ScreenElements.read(view(night, expanded: "3", onRemove: { removed.append($0) }), height: 4_500) { elements in
            let x = try XCTUnwrap(ScreenElements.button("Remove Employees Only", in: elements),
                                  "\(ScreenElements.labels(elements))")
            XCTAssertGreaterThanOrEqual(x.accessibilityFrame.height, 44 - 0.01)
            XCTAssertGreaterThanOrEqual(x.accessibilityFrame.width, 44 - 0.01)
            XCTAssertNil(ScreenElements.button("Remove Dante", in: elements), "only the open card")
            XCTAssertTrue(x.accessibilityActivate())
        }
        XCTAssertEqual(removed, ["3"])
    }

    func testASearchedPlaceReplacesTheStop() {
        let s = stop("2", pisellino, 22, alternatives: [viaCarota])
        var found = StopDraft(tmpId: "t", name: "Employees Only", category: .drinks, pending: true)
        XCTAssertNil(ImportPlaceSearchSheet.place(from: found, near: s), "not until search has looked it up")
        found.pending = false
        found.area = "New York, NY"
        found.latitude = employeesOnly.latitude
        found.longitude = employeesOnly.longitude
        XCTAssertEqual(ImportPlaceSearchSheet.place(from: found, near: s), employeesOnly)
        // A typed name search couldn't place stays where the photos were taken.
        let typed = StopDraft(tmpId: "u", name: " Dante ", category: .drinks)
        let placed = ImportPlaceSearchSheet.place(from: typed, near: s)
        XCTAssertEqual(placed?.name, "Dante")
        XCTAssertEqual(placed?.latitude, pisellino.latitude)

        var card = night
        card.stops[1].choose(employeesOnly)
        XCTAssertEqual(card.stops[1].place, employeesOnly)
        XCTAssertEqual(card.stops[1].alternatives, [pisellino, viaCarota], "the guess can be picked again")
    }

    // MARK: Not a night out

    func testNotANightOutIsTheOldSkip() throws {
        XCTAssertEqual(ImportCardView.skipAction, "Not a night out")
        var skipped = 0
        let images = RecordingImages()
        try ScreenElements.read(view(night, onSkip: { skipped += 1 }, photos: images), height: 4_500) { elements in
            XCTAssertNil(ScreenElements.button("Skip", in: elements))
            let link = try XCTUnwrap(ScreenElements.button("Not a night out", in: elements),
                                     "\(ScreenElements.labels(elements))")
            XCTAssertGreaterThanOrEqual(link.accessibilityFrame.height, 44 - 0.01)
            XCTAssertTrue(link.accessibilityActivate())
        }
        XCTAssertEqual(skipped, 1)
        XCTAssertEqual(images.fullSize, [], "nothing is read to upload: the pins use thumbnails only")
    }

    /// The same as Skip: the night is put away and not suggested again, and the next one shows.
    func testNotANightOutPutsTheNightAway() async throws {
        let taken = [5, 8].flatMap { day in
            (0..<3).map { ImportPhoto(id: "\(day)-\($0)", takenAt: at(day, 21, $0 * 15),
                                      latitude: dante.latitude, longitude: dante.longitude, accuracy: 10) }
        }
        let defaults = UserDefaults(suiteName: "ImportPhotoMap-\(UUID())")!
        let store = SkippedNightStore(defaults: defaults, userId: { "u" })
        let now = at(13, 12)
        let m = NightImportModel(calendar: NoCalendar(), photos: Library(found: taken), places: Places(all: [dante]),
                                 skipped: store, now: { now }, timeZone: newYork)
        await m.scan()
        guard case .card(let first) = m.phase else { return XCTFail("no card") }
        XCTAssertEqual(first.date, "2026-12-08")
        await m.skip()
        XCTAssertEqual(store.dates, ["2026-12-08"])
        guard case .card(let next) = m.phase else { return XCTFail("no next card") }
        XCTAssertEqual(next.date, "2026-12-05")
    }

    // MARK: The night's photos go up with it

    func testEveryPhotoStartsChecked() {
        let card = night
        XCTAssertTrue(card.stops.flatMap(\.photoIds).allSatisfy(card.isChecked))
        XCTAssertEqual(card.addedPhotoCount, 9)
        XCTAssertEqual(card.addedPhotosLine, "9 photos will be added")
        XCTAssertEqual(card.addedPhotoIds(card.stops[1]), ["p1", "p2", "p3", "p4"])
    }

    func testUncheckingAPhotoTakesItOutOfTheUpload() {
        var card = night
        card.togglePhoto("p2")
        XCTAssertFalse(card.isChecked("p2"))
        XCTAssertEqual(card.addedPhotoIds(card.stops[1]), ["p1", "p3", "p4"])
        XCTAssertEqual(card.addedPhotosLine, "8 photos will be added")
        card.togglePhoto("p2")
        XCTAssertEqual(card.addedPhotoIds(card.stops[1]), ["p1", "p2", "p3", "p4"], "checked again")
        card.togglePhoto("not on this night")
        XCTAssertEqual(card.unchecked, [])
        for id in card.stops.flatMap(\.photoIds) { card.togglePhoto(id) }
        XCTAssertEqual(card.addedPhotosLine, "No photos will be added")
        card.togglePhoto("e1")
        XCTAssertEqual(card.addedPhotosLine, "1 photo will be added")
    }

    /// The model keeps the checks on its card, like the night's other edits.
    func testTheModelUnchecksOnItsCard() async throws {
        let taken = (0..<3).map { ImportPhoto(id: "dante-\($0)", takenAt: at(5, 21, $0 * 15),
                                              latitude: dante.latitude, longitude: dante.longitude, accuracy: 10) }
        let now = at(13, 12)
        let m = NightImportModel(calendar: NoCalendar(), photos: Library(found: taken), places: Places(all: [dante]),
                                 skipped: SkippedNightStore(defaults: UserDefaults(suiteName: "ImportPhotoMap-\(UUID())")!,
                                                            userId: { "u" }),
                                 now: { now }, timeZone: newYork)
        await m.scan()
        m.togglePhoto("dante-1")
        guard case .card(let card) = m.phase else { return XCTFail("no card") }
        XCTAssertEqual(card.addedPhotoIds(card.stops[0]), ["dante-0", "dante-2"])
    }

    /// A stop takes as many photos as New night out does; the rest stay in the library, and the
    /// card counts only the ones that go.
    func testAStopCarriesUpToTheStopPhotoCap() {
        let many = (1...8).map { "m\($0)" }
        let card = ImportCard(date: "2026-12-05", stops: [stop("1", dante, 21, ids: many)])
        XCTAssertEqual(card.addedPhotoIds(card.stops[0]).count, NightDraftRules.maxPhotosPerStop)
        XCTAssertEqual(card.photosLeftInLibrary(card.stops[0]), 2)
        XCTAssertEqual(card.addedPhotosLine, "6 photos will be added")
    }

    /// The row under the map: a tap leaves a photo out, and another puts it back.
    func testATapLeavesAPhotoOutAndPutsItBack() {
        var card = night
        XCTAssertTrue(card.tapPhoto("p2"))
        XCTAssertFalse(card.isAdded("p2"))
        XCTAssertEqual(card.addedPhotoCount, 8)
        XCTAssertTrue(card.tapPhoto("p2"))
        XCTAssertTrue(card.isAdded("p2"))
        XCTAssertEqual(card, night, "just as it was")
    }

    /// With more photos than a stop takes, the ones shown as in are exactly the ones that go.
    func testATapOnAFullStopOnlyMovesTheTappedPhoto() {
        let many = (1...8).map { "m\($0)" }
        var card = ImportCard(date: "2026-12-05", stops: [stop("1", dante, 21, ids: many)])
        let shown = card.addedPhotoIds(card.stops[0])
        let out = many.filter { !shown.contains($0) }
        XCTAssertFalse(card.tapPhoto(out[0]), "no room")
        XCTAssertEqual(card.addedPhotoIds(card.stops[0]), shown)
        XCTAssertTrue(card.tapPhoto(shown[0]))
        XCTAssertEqual(card.addedPhotoIds(card.stops[0]), Array(shown.dropFirst()))
        XCTAssertTrue(card.tapPhoto(out[0]))
        XCTAssertEqual(Set(card.addedPhotoIds(card.stops[0])), Set(shown.dropFirst()).union([out[0]]))
    }

    /// Keep reads exactly the checked photos, and the night's upload (the same staging as a
    /// logged night's) puts each on its own stop.
    func testAKeptNightUploadsExactlyTheCheckedPhotosToTheirStops() async throws {
        var card = night
        card.togglePhoto("p2")
        card.togglePhoto("e1")
        let images = RecordingImages()
        let photos = await card.loadAddedPhotos(from: images)
        XCTAssertEqual(images.fullSize, ["d1", "d2", "d3", "p1", "p3", "p4", "e2"])
        XCTAssertEqual(photos.mapValues(\.count), ["1": 3, "2": 3, "3": 1])

        let flow = FlowState(importing: card, username: "sam", photos: photos)
        XCTAssertEqual(flow.stops.map(\.photos.count), [3, 3, 1])
        let session = RankSession(flow: flow, db: emptyDatabase())
        session.beginSearch(.loved)
        // Its loved places are compared with each other.
        for _ in 0..<8 where !session.finished { session.answerCompare(newIsBetter: false) }
        XCTAssertTrue(session.finished)
        let groups = RankStepView.stopPhotoGroups(flow: flow, work: session.work, eveningId: session.eveningId)
        let stopIds = try XCTUnwrap(session.work.evenings[session.eveningId]?.stopIds)
        XCTAssertEqual(groups.map(\.localStopId), stopIds, "each group is its own stop's")
        XCTAssertEqual(groups.map(\.stopName), ["Dante", "Bar Pisellino", "Employees Only"])
        XCTAssertEqual(groups.map(\.jpegs.count), [3, 3, 1])
        XCTAssertEqual(groups.map(\.sortOrder), [0, 1, 2])
    }

    func testNothingIsUploadedWithoutPhotos() async {
        var card = night
        for id in card.stops.flatMap(\.photoIds) { card.togglePhoto(id) }
        let images = RecordingImages()
        let photos = await card.loadAddedPhotos(from: images)
        XCTAssertEqual(images.fullSize, [])
        let flow = FlowState(importing: card, username: "sam", photos: photos)
        let session = RankSession(flow: flow, db: emptyDatabase())
        session.beginSearch(.loved)
        XCTAssertEqual(RankStepView.stopPhotoGroups(flow: flow, work: session.work, eveningId: session.eveningId).count, 0)
    }

    func testThePhotoTilesAndThePagersCheckAreBigEnough() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view(night), size: size, height: 4_500) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("9 photos will be added"), "\(labels)")
                let tile = try XCTUnwrap(ScreenElements.button("Photo 1 of 9", in: elements), "\(labels)")
                XCTAssertEqual(tile.accessibilityValue, ImportPhotoPage.checkedLabel)
                XCTAssertGreaterThanOrEqual(tile.accessibilityFrame.height, 44 - 0.01) // 0.01 pt allows float rounding; target stays 44
                XCTAssertGreaterThanOrEqual(tile.accessibilityFrame.width, 44 - 0.01) // 0.01 pt allows float rounding; target stays 44
            }
        }
        var toggled: [String] = []
        let page = ImportPhotoPage(id: "p2", photos: NoImages(), checked: true, onToggle: { toggled.append("p2") })
        try ScreenElements.read(page, height: 800) { elements in
            let check = try XCTUnwrap(ScreenElements.button("Add this photo to the night", in: elements),
                                      "\(ScreenElements.labels(elements))")
            XCTAssertEqual(check.accessibilityValue, "On")
            XCTAssertGreaterThanOrEqual(check.accessibilityFrame.height, 44 - 0.01) // 0.01 pt allows float rounding; target stays 44
            XCTAssertTrue(check.accessibilityActivate())
        }
        XCTAssertEqual(toggled, ["p2"])
    }
}
