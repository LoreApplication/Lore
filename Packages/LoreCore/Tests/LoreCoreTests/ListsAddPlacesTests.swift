import XCTest
@testable import LoreCore

/// "+ Add places" inside a list: what the picker offers, searching it, and what's already on.
final class ListsAddPlacesTests: XCTestCase {

    private func database() -> AppDatabase {
        var db = emptyDatabase()
        func add(_ id: String, _ name: String, _ category: LoreCore.Category, ranked: Bool = true,
                 area: String? = nil, lat: Double? = nil, lng: Double? = nil) {
            db.items[id] = Venue(id: id, name: name, category: category, eveningId: "n", area: area,
                                 latitude: lat, longitude: lng)
            if ranked { db.catRanks[category, default: []].append(id) }
        }
        add("c", "Le Bain", .club)
        add("d", "Via Carota", .dinner, area: "West Village")
        add("b", "Attaboy", .drinks, area: "Lower East Side", lat: 40.7, lng: -73.9)
        add("u", "Café Loup", .drinks, ranked: false)
        add("a", "attaboy ", .drinks, ranked: false)
        return db
    }

    private func sections(saved: [ListSavedPlace] = []) -> [ListPlaceSection] {
        ListAddPlaces.sections(db: database(), scores: [:], saved: saved)
    }

    func testOffersTopTensThenOtherNightsThenWantToTryEachPlaceOnce() {
        let out = sections(saved: [
            ListSavedPlace(name: "Smalls", placeId: "p1", latitude: 40.1, longitude: -74.1),
            ListSavedPlace(name: "VIA  CAROTA"),
            ListSavedPlace(name: "Date night", sourceNightId: "n1"),
        ])
        XCTAssertEqual(out.map(\.title), ["Top bars", "Top restaurants", "Top clubs", "From your nights", "Want to try"])
        XCTAssertEqual(out.map { $0.places.map(\.name) },
                       [["Attaboy"], ["Via Carota"], ["Le Bain"], ["Café Loup"], ["Smalls"]])
        XCTAssertEqual(out.first?.places.first?.latitude, 40.7)
        XCTAssertEqual(out.last?.places.first?.placeId, "p1")
    }

    func testOnlyTheTopTenSitOnATopShelfAndTheRestFollow() {
        var db = emptyDatabase()
        for i in 1...12 {
            db.items["v\(i)"] = Venue(id: "v\(i)", name: "Bar \(i + 100)", category: .drinks, eveningId: "n")
            db.catRanks[.drinks, default: []].append("v\(i)")
        }
        let out = ListAddPlaces.sections(db: db, scores: [:], saved: [])
        XCTAssertEqual(out.map(\.places.count), [10, 2])
    }

    func testNothingLoggedOrSavedOffersNothing() {
        XCTAssertEqual(ListAddPlaces.sections(db: emptyDatabase(), scores: [:], saved: []), [])
    }

    func testHalfASpotIsNoSpot() {
        let place = ListPlaceCandidate(name: "Smalls", latitude: 40)
        XCTAssertNil(place.latitude)
        XCTAssertNil(place.longitude)
    }

    func testSearchMatchesEveryWordInNameOrAreaWhateverCaseOrAccents() {
        let all = sections()
        XCTAssertEqual(ListAddPlaces.filter(all, query: "  "), all)
        XCTAssertEqual(ListAddPlaces.filter(all, query: "cafe").flatMap(\.places).map(\.name), ["Café Loup"])
        XCTAssertEqual(ListAddPlaces.filter(all, query: "village carota").flatMap(\.places).map(\.name), ["Via Carota"])
        XCTAssertEqual(ListAddPlaces.filter(all, query: "zzz"), [])
    }

    func testATypedNameIsOfferedOnlyWhenItIsNew() {
        let all = sections()
        XCTAssertEqual(ListAddPlaces.typedPlace("  Smalls  Jazz ", in: all)?.name, "Smalls Jazz")
        XCTAssertNil(ListAddPlaces.typedPlace("ATTABOY", in: all), "tap the row instead")
        XCTAssertNil(ListAddPlaces.typedPlace("   ", in: all))
        XCTAssertNil(ListAddPlaces.typedPlace(String(repeating: "a", count: 201), in: all))
    }

    func testAlreadyAddedIsPerListAndNeverASavedNight() {
        let place = ListPlaceCandidate(name: "Café Loup")
        let entries = [ListEntry(listId: "l1", placeName: " cafe  LOUP"),
                       ListEntry(listId: "l2", placeName: "Café Loup", sourceNightId: "n1")]
        XCTAssertTrue(ListAddPlaces.isAdded(place, to: "l1", entries: entries))
        XCTAssertFalse(ListAddPlaces.isAdded(place, to: "l2", entries: entries))
        XCTAssertFalse(ListAddPlaces.isAdded(place, to: "l3", entries: entries))
    }

    func testPlacesOnTheListThatNothingElseOffersLeadThePicker() {
        let all = sections()
        let entries = [ListEntry(listId: "l1", placeName: "Smalls"),
                       ListEntry(listId: "l1", placeName: "attaboy"),
                       ListEntry(listId: "l1", placeName: "Date night", sourceNightId: "n1"),
                       ListEntry(listId: "l2", placeName: "Dante")]
        let out = ListAddPlaces.includingOnList(all, listId: "l1", entries: entries)
        XCTAssertEqual(out.first?.title, "Also on this list")
        XCTAssertEqual(out.first?.places.map(\.name), ["Smalls"])
        XCTAssertEqual(Array(out.dropFirst()), all)
        XCTAssertNil(ListAddPlaces.typedPlace("smalls", in: out), "it has a row to untick")
        XCTAssertEqual(ListAddPlaces.includingOnList(all, listId: "l3", entries: entries), all)
    }

    func testTheCopyPointsAtAddingFromTheList() {
        XCTAssertEqual(ListAddPlaces.buttonTitle, "+ Add places")
        XCTAssertFalse(ListsOverview.emptyListLine.contains("top 10"))
        XCTAssertFalse(ListsOverview.newListHelp.contains("top 10"))
        XCTAssertEqual(ListAddPlaces.typedTitle("Smalls"), "Add “Smalls”")
    }
}
