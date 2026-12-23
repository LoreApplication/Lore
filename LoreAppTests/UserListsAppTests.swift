import XCTest
import LoreCore
@testable import LoreApp

/// Lists v2 on the app side (behind `LaunchFlags.listsV2`): the model's offline behavior and the
/// row decoding. The name and matching rules are LoreCore's (UserListsTests). No network.
@MainActor
final class UserListsAppTests: XCTestCase {

    func testListsV2IsOnAtLaunch() {
        XCTAssertTrue(LaunchFlags.listsV2)
        XCTAssertTrue(LaunchFlags.profileV2, "Lists v2 only shows with Profile v2")
    }

    func testAListRowDecodes() throws {
        let json = #"{"id":"l1","user_id":"u1","name":"Next bar crawl","created_at":"2026-12-17T10:00:00Z"}"#
        let list = try JSONDecoder().decode(SBUserList.self, from: Data(json.utf8))
        XCTAssertEqual(list.name, "Next bar crawl")
        XCTAssertEqual(list.userId, "u1")
    }

    func testAnItemRowDecodesAPlaceAndANight() throws {
        let place = #"{"id":"i1","list_id":"l1","user_id":"u1","place_name":"Trick Dog","place_id":null,"lat":37.76,"lng":-122.41,"source_night_id":null,"created_at":"2026-12-17T10:00:00Z"}"#
        let item = try JSONDecoder().decode(SBListItem.self, from: Data(place.utf8))
        XCTAssertEqual(item.listId, "l1")
        XCTAssertNil(item.sourceNightId)
        XCTAssertEqual(item.lat ?? 0, 37.76, accuracy: 1e-9)
        let night = #"{"id":"i2","list_id":"l1","user_id":"u1","place_name":"Date night","source_night_id":"n1","created_at":"2026-12-17T10:00:00Z"}"#
        XCTAssertEqual(try JSONDecoder().decode(SBListItem.self, from: Data(night.utf8)).sourceNightId, "n1")
    }

    func testTheModelCountsItemsPerListAndBuildsEntries() {
        let model = UserListsModel()
        let a = SBUserList(id: "l1", userId: "u1", name: "A", createdAt: "2026-12-17T10:00:00Z")
        let b = SBUserList(id: "l2", userId: "u1", name: "B", createdAt: "2026-12-17T10:00:00Z")
        model.lists = [a, b]
        model.items = [
            SBListItem(id: "i1", listId: "l1", userId: "u1", placeName: "Trick Dog", placeId: nil, lat: nil, lng: nil,
                       sourceNightId: nil, createdAt: "2026-12-17T10:00:00Z"),
            SBListItem(id: "i2", listId: "l1", userId: "u1", placeName: "Date night", placeId: nil, lat: nil, lng: nil,
                       sourceNightId: "n1", createdAt: "2026-12-17T10:00:00Z"),
        ]
        XCTAssertEqual(model.items(in: a).count, 2)
        XCTAssertEqual(model.items(in: b).count, 0)
        XCTAssertEqual(model.entries, [ListEntry(listId: "l1", placeName: "Trick Dog"),
                                       ListEntry(listId: "l1", placeName: "Date night", sourceNightId: "n1")])
    }

    func testSavingAPlaceAlreadyOnTheListSaysSoWithoutAnyRequest() async {
        let model = UserListsModel()
        let list = SBUserList(id: "l1", userId: "u1", name: "Next bar crawl", createdAt: "2026-12-17T10:00:00Z")
        model.lists = [list]
        model.items = [SBListItem(id: "i1", listId: "l1", userId: "u1", placeName: "Trick Dog", placeId: nil,
                                  lat: nil, lng: nil, sourceNightId: nil, createdAt: "2026-12-17T10:00:00Z")]
        let line = await model.save(placeName: " trick  dog", to: list)
        XCTAssertEqual(line, "Already on Next bar crawl")
        XCTAssertEqual(model.items.count, 1)
    }

    func testAFullListRefusesWithoutAnyRequest() async {
        let model = UserListsModel()
        let list = SBUserList(id: "l1", userId: "u1", name: "Big", createdAt: "2026-12-17T10:00:00Z")
        model.lists = [list]
        model.items = (0..<UserLists.maxItemsPerList).map {
            SBListItem(id: "i\($0)", listId: "l1", userId: "u1", placeName: "Place \($0)", placeId: nil, lat: nil,
                       lng: nil, sourceNightId: nil, createdAt: "2026-12-17T10:00:00Z")
        }
        let line = await model.save(placeName: "One more", to: list)
        XCTAssertEqual(line, "A list can hold up to 500 places.")
        XCTAssertEqual(model.items.count, UserLists.maxItemsPerList)
    }

    func testASaveInFlightBlocksOnlyThatPlaceOnThatList() async {
        let model = UserListsModel()
        let list = SBUserList(id: "l1", userId: "u1", name: "A", createdAt: "2026-12-17T10:00:00Z")
        model.lists = [list]
        model.saving = [UserListsModel.savingKey(listId: "l1", placeName: "Trick Dog", sourceNightId: nil)]
        let line = await model.save(placeName: " trick  dog", to: list)
        XCTAssertEqual(line, "Saving…")
        XCTAssertNotEqual(UserListsModel.savingKey(listId: "l1", placeName: "Smalls", sourceNightId: nil),
                          UserListsModel.savingKey(listId: "l1", placeName: "Trick Dog", sourceNightId: nil))
        XCTAssertTrue(model.items.isEmpty)
    }

    func testABadNameIsRefusedBeforeAnyRequest() async {
        let model = UserListsModel()
        let blank = await model.create("   ")
        XCTAssertNil(blank.list)
        XCTAssertEqual(blank.message, "Give your list a name.")
        model.lists = [SBUserList(id: "l1", userId: "u1", name: "Next bar crawl", createdAt: "2026-12-17T10:00:00Z")]
        let dupe = await model.create("next BAR crawl")
        XCTAssertNil(dupe.list)
        XCTAssertEqual(dupe.message, "You already have a list with that name.")
        XCTAssertEqual(model.lists.count, 1)
    }
}
