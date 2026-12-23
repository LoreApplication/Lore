import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// Regression tests for the December 23 bug bash, app side. Offline: fakes and `StubNetwork` only.
@MainActor
final class BugBashDec23Tests: XCTestCase {
    private var session: TestSession!
    private let uid = "66666666-6666-4666-8666-666666666666"
    private let night = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
    private let suite = "BugBashDec23Tests"

    override func setUp() async throws {
        session = .signedIn(uid)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    // MARK: Someone's place

    private func ranked(subtype: String?) -> AddStopWithRankParams {
        AddStopWithRankParams(nightId: night, stopId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", name: "Sam's place",
                              category: .other, subtype: subtype, area: nil, highlight: false, sortOrder: 2,
                              timeMinutes: 23 * 60, latitude: nil, longitude: nil, bucket: .loved, categoryRank: 0)
    }

    /// `add_stop_with_rank` has no `place_kind`, so someone's place added in Edit Night was saved as a
    /// public venue and its name shown to everyone who could see the night.
    func testSomeonesPlaceAddedToASavedNightIsSavedAsPrivate() async throws {
        StubNetwork.start { _ in (201, "[]") }
        try await SupabaseAPI.shared.saveRankedNewStop(ranked(subtype: PrivatePlace.subtype))
        let sent = StubNetwork.requests
        XCTAssertEqual(sent.map(\.path), ["/rest/v1/stops"])
        let body = sent.first?.json
        let row = try XCTUnwrap(body as? [String: Any] ?? (body as? [[String: Any]])?.first)
        XCTAssertEqual(row["place_kind"] as? String, "private")
        XCTAssertEqual(row["bucket"] as? String, "loved", "still never without its rank")
        XCTAssertEqual(row["category_rank"] as? Int, 0)
        XCTAssertNil(row["latitude"])
    }

    func testAPublicPlaceStillGoesThroughTheRPC() async throws {
        // What the real function answers: the saved stop as a one-row table. Anything else is
        // "the server didn't confirm this stop was saved".
        let saved = #"[{"id": "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", "night_id": "\#(night)", "bucket": "loved", "category_rank": 0, "sort_order": 2}]"#
        StubNetwork.start { _ in (200, saved) }
        try await SupabaseAPI.shared.saveRankedNewStop(ranked(subtype: "Jazz bar"))
        XCTAssertEqual(StubNetwork.requests.map(\.path), ["/rest/v1/rpc/add_stop_with_rank"])
    }

    private func review(_ id: String, _ name: String, photos: [String] = []) -> AutoDraftModel.ReviewStop {
        let at = Date(timeIntervalSince1970: 1_797_000_000)
        return AutoDraftModel.ReviewStop(id: id, name: name, category: .drinks, area: nil, latitude: 40.7337,
                                         longitude: -74.0059, arrival: at, departure: at.addingTimeInterval(3600),
                                         fromVisit: true, photoIds: photos, isSure: true)
    }

    /// Stops filled in from the camera roll kept the pin of a street with no place on it, often home.
    func testAStopWithNoPlaceKeepsNoMapSpot() {
        var stop = review("s1", "Bar Pisellino")
        XCTAssertEqual(stop.savedSpot.latitude, 40.7337)
        XCTAssertEqual(stop.savedSpot.longitude, -74.0059)
        stop.isUnplaced = true
        XCTAssertNil(stop.savedSpot.latitude)
        XCTAssertNil(stop.savedSpot.longitude)
        stop.isUnplaced = false
        stop.isPrivatePlace = true
        XCTAssertNil(stop.savedSpot.latitude)
        XCTAssertNil(stop.savedSpot.longitude)
    }

    // MARK: The morning draft

    /// Runs `onImage` the first time a photo is asked for: an edit made while photos load.
    private final class SlowPhotos: NightDraftSources {
        let inner = FixtureNightDraftSources()
        var onImage: () -> Void = {}
        private(set) var asked: [String] = []
        var photoAccess: DraftPhotoAccess { inner.photoAccess }
        func visits() -> [DraftVisit] { [] }
        func photos(in window: DateInterval) -> [DraftPhoto] { [] }
        func requestPhotoAccess() async -> DraftPhotoAccess { .allowed }
        func places(near latitude: Double, _ longitude: Double) async -> [DraftPlaceCandidate] { [] }
        func streetName(near latitude: Double, _ longitude: Double) async -> String? { nil }
        func motion(in window: DateInterval) async -> [MotionSample] { [] }
        func thumbnail(for photoId: String) async -> UIImage? { nil }
        func image(for photoId: String) async -> UIImage? {
            asked.append(photoId)
            if asked.count == 1 { onImage() }
            return UIImage()
        }
    }

    func testAnEditMadeWhilePhotosLoadIsInTheNight() async throws {
        let photos = SlowPhotos()
        let draft = AutoDraftModel(nightDate: "2026-12-12",
                                   readyStops: [review("s1", "Bar Pisellino", photos: ["p1"]),
                                                review("s2", "Dante", photos: ["p2"])], sources: photos)
        photos.onImage = {
            draft.pickSearched("s2", ImportPlace(name: "Smalls", category: .activity, latitude: 40.7344, longitude: -74.0027))
        }
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.stops.map(\.name), ["Bar Pisellino", "Smalls"])
        XCTAssertEqual(flow.stops.map(\.photos.count), [1, 1])
        XCTAssertEqual(photos.asked, ["p1", "p2"], "each photo is read once")
    }

    // MARK: Links

    func testAMapsLinkKeepsTheWholeName() throws {
        let items = URLComponents(url: mapsURL("Death & Co + friends"), resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first { $0.name == "query" }?.value, "Death & Co + friends")
        XCTAssertEqual(items?.count, 2)
        XCTAssertFalse(mapsURL("Death & Co + friends").absoluteString.contains("+"), "a + is read as a space")
    }

    // MARK: First run's Not now on location

    func testNotNowOnLocationStandsUntilANightIsLogged() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertFalse(LocationFirstRunNotNow.stands(userId: uid, defaults: defaults))
        LocationFirstRunNotNow.record(userId: uid, defaults: defaults)
        XCTAssertTrue(LocationFirstRunNotNow.stands(userId: uid, defaults: defaults))
        XCTAssertFalse(LocationFirstRunNotNow.stands(userId: "someone-else", defaults: defaults))
        LocationFirstRunNotNow.nightLogged(userId: uid, defaults: defaults)
        XCTAssertFalse(LocationFirstRunNotNow.stands(userId: uid, defaults: defaults))
        LocationFirstRunNotNow.record(userId: nil, defaults: defaults)
        XCTAssertFalse(LocationFirstRunNotNow.stands(userId: nil, defaults: defaults))
    }

    // MARK: Reads past the server's 1,000 rows

    func testFollowsPastOneThousandAreAllRead() async throws {
        func rows(_ range: Range<Int>) -> String {
            "[" + range.map { #"{"following_id":"f\#($0)"}"# }.joined(separator: ",") + "]"
        }
        let first = rows(0..<1000), second = rows(1000..<1003)
        StubNetwork.start { rq in
            guard rq.url?.path == "/rest/v1/follows" else { return (500, "") }
            return (200, StubNetwork.query(rq)["offset"] == "1000" ? second : first)
        }
        let ids = try await SupabaseAPI.shared.fetchFollowedIds()
        XCTAssertEqual(ids.count, 1003)
        XCTAssertEqual(StubNetwork.requests.count, 2)
        XCTAssertEqual(StubNetwork.requests.map { $0.query["order"] }, ["following_id.asc", "following_id.asc"])
    }

    // MARK: Maps import

    private final class FindsEverything: ImportPlaceSearching {
        func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] { [] }
        func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] {
            [ImportPlace(name: "Zebra Lantern", category: .drinks, latitude: 40.72, longitude: -74.0)]
        }
    }

    /// A place that was found but couldn't be saved was counted as having no match.
    func testAPlaceThatCouldNotBeSavedIsNotCalledUnmatched() async throws {
        StubNetwork.start { _ in (500, "") }
        let store = MapsImportStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), userId: uid)
        let model = MapsImportModel(store: store, lookup: FindsEverything(), lookupSpacing: 0)
        await model.run([SavedSpot(name: "Zebra Lantern", latitude: 40.72, longitude: -74.0)])
        XCTAssertEqual(model.phase, .stopped(added: 0, waiting: 1))
        XCTAssertEqual(store.reviewCount, 1, "still in Review")
    }
}
