import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The place page and Lists' pictures on the app side: loading friends' nights, the privacy check
/// on what's drawn, what shows when there's nothing, and Want to try after a visit. No network.
@MainActor
final class PlacePageAppTests: XCTestCase {

    private struct Offline: Error {}

    private let bar = PlaceRef(name: "Dante", latitude: 40.7289, longitude: -74.0016)

    private func friendNight(_ id: String, owner: String) -> PlaceNight {
        PlaceNight(id: id, owner: PlaceNight.Owner(id: owner, name: owner.capitalized), title: "Night \(id)",
                   date: "2026-12-05",
                   stops: [PlaceStop(stopId: nil, order: 0, name: "Dante", latitude: 40.7289, longitude: -74.0016)])
    }

    /// Two friends' nights at the bar, each with a photo; nothing goes over the network.
    private func makeStore() -> PlaceNightsStore {
        let store = PlaceNightsStore()
        let nights = [friendNight("n1", owner: "sam"), friendNight("n2", owner: "jake")]
        store.fetchFriends = { nights }
        store.fetchPhotos = { ids in ids.map { PlacePhotoRow(nightId: $0, stopId: nil, url: "stored-\($0)") } }
        store.fetchStops = { _ in [] }
        store.sign = { stored in Dictionary(uniqueKeysWithValues: stored.map { ($0, "signed-\($0)") }) }
        store.me = { "me" }
        return store
    }

    // MARK: The store

    func testABlockedFriendsNightAndPhotoGoAtOnce() async {
        let store = makeStore()
        let model = AppModel()
        await store.refresh()
        let all = store.index(for: model, blocked: [])
        XCTAssertEqual(all.visits(to: bar).map(\.id), ["n1", "n2"])
        await store.loadCovers(places: [bar], nightIds: [], index: all)
        XCTAssertEqual(store.cover(of: bar, blocked: [])?.url, "signed-stored-n1")
        XCTAssertNil(store.cover(of: bar, blocked: ["sam"]), "before the pictures load again")
        XCTAssertEqual(store.index(for: model, blocked: ["sam"]).visits(to: bar).map(\.id), ["n2"])
    }

    func testAFailedLoadSaysSoAndALaterFailureKeepsTheNights() async {
        let store = makeStore()
        let works = store.fetchFriends
        store.fetchFriends = { throw Offline() }
        await store.refresh()
        XCTAssertEqual(store.friendsLoad, .failed)
        store.fetchFriends = works
        await store.refresh()
        XCTAssertEqual(store.friendsLoad, .loaded)
        store.fetchFriends = { throw Offline() }
        await store.refresh(maxAge: 0)
        XCTAssertEqual(store.friendsLoad, .loaded)
        XCTAssertEqual(store.friendNights.count, 2)
    }

    func testAnAnswerForTheLastAccountIsDropped() async {
        let store = makeStore()
        let night = friendNight("n1", owner: "sam")
        store.fetchFriends = { [weak store] in
            // Signing out while the request is out.
            await store?.clear()
            return [night]
        }
        await store.refresh()
        XCTAssertTrue(store.friendNights.isEmpty)
        XCTAssertEqual(store.friendsLoad, .loading)
    }

    func testAFailedReadKeepsThePictures() async {
        let store = makeStore()
        let model = AppModel()
        await store.refresh()
        let index = store.index(for: model, blocked: [])
        await store.loadCovers(places: [bar], nightIds: ["N9"], index: index)
        XCTAssertEqual(store.face(of: bar, sourceNightId: "n9", index: index, blocked: []).url, "signed-stored-n9")
        store.fetchPhotos = { _ in throw Offline() }
        await store.loadCovers(places: [bar], nightIds: ["n9"], index: index)
        XCTAssertNotNil(store.cover(of: bar, blocked: []))
        do {
            _ = try await store.photos(of: index.visits(to: bar))
            XCTFail("the page has to know its photos didn't load")
        } catch {}
    }

    // MARK: The page

    private func labels(_ place: PlaceRef, store: PlaceNightsStore, saved: [SBWantToTry] = [],
                        size: DynamicTypeSize = .large) throws -> [String] {
        let wantToTry = WantToTryModel()
        wantToTry.fetch = { saved }
        let lists = UserListsModel()
        lists.live = false
        let page = PlaceSheet(place: place, model: AppModel(), isPresented: .constant(true), wantToTry: wantToTry,
                              lists: lists, placeNights: store)
        var found: [String] = []
        try ScreenElements.read(page, size: size) { found = ScreenElements.labels($0) }
        return found
    }

    func testAPlaceNobodyHasBeenToShowsNoEmptySection() throws {
        let empty = makeStore()
        empty.fetchFriends = { [] }
        for size in [DynamicTypeSize.large, .accessibility3] {
            let found = try labels(bar, store: empty, size: size)
            XCTAssertTrue(found.contains("Dante"), "\(found)")
            XCTAssertTrue(found.contains("Save"), "\(found)")
            XCTAssertTrue(found.contains(PlacePage.mapsTitle), "\(found)")
            XCTAssertFalse(found.contains(PlacePage.nightsTitle), "\(found)")
        }
    }

    func testAFriendsNightAndWhereItsSavedShow() throws {
        let row = SBWantToTry(id: "w1", userId: "me", placeName: "Dante", placeId: nil, lat: nil, lng: nil, note: nil,
                              sourceNightId: nil, createdAt: "2026-12-10T10:00:00Z", doneAt: nil)
        let found = try labels(bar, store: makeStore(), saved: [row])
        XCTAssertTrue(found.contains(PlacePage.nightsTitle), "\(found)")
        XCTAssertTrue(found.contains { $0.contains("Night n1") && $0.contains("Sam") }, "\(found)")
        XCTAssertTrue(found.contains("Saved to Want to try"), "\(found)")
    }

    func testSomeonesHomeHasNoMapsLinkOrSave() throws {
        let found = try labels(PlaceRef(name: "Sam's place", stopId: "h", isPrivate: true), store: makeStore())
        XCTAssertTrue(found.contains("Sam's place"), "\(found)")
        XCTAssertFalse(found.contains(PlacePage.mapsTitle), "\(found)")
        XCTAssertFalse(found.contains("Save"), "\(found)")
    }

    // MARK: Want to try after a visit

    private func want(_ id: String, _ name: String, lat: Double? = nil, lng: Double? = nil, night: String? = nil,
                      done: String? = nil) -> SBWantToTry {
        SBWantToTry(id: id, userId: "me", placeName: name, placeId: nil, lat: lat, lng: lng, note: nil,
                    sourceNightId: night, createdAt: "2026-12-01T10:00:00Z", doneAt: done)
    }

    func testAPlaceShowsOnceAfterItsTickedOffAndSavedAgain() {
        let model = WantToTryModel()
        model.items = [want("open", "Dante"), want("done", "dante", done: "2026-12-02T10:00:00Z"),
                       want("older", "Smalls", done: "2026-11-02T10:00:00Z"),
                       want("newer", "Smalls", done: "2026-12-02T10:00:00Z"),
                       want("night", "Smalls", night: "n1", done: "2026-12-03T10:00:00Z")]
        XCTAssertEqual(model.openItems(sortedBy: .added).map(\.id), ["open"])
        XCTAssertEqual(Set(model.doneItems(sortedBy: .added).map(\.id)), ["newer", "night"])
    }

    func testTwoBarsWithOneNameBothStayOnTheList() {
        let model = WantToTryModel()
        model.items = [want("village", "Dante", lat: 40.7289, lng: -74.0016),
                       want("brooklyn", "Dante", lat: 40.6870, lng: -73.9900, done: "2026-12-02T10:00:00Z")]
        XCTAssertEqual(model.openItems(sortedBy: .added).map(\.id), ["village"])
        XCTAssertEqual(model.doneItems(sortedBy: .added).map(\.id), ["brooklyn"])
    }
}
