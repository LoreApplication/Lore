import XCTest
@testable import LoreCore

/// The place page (PlacePage.swift): which nights were at a place, who may see them, which photos
/// lead, what shows when a part is empty, and the Apple Maps link.
final class PlacePageTests: XCTestCase {

    // Two bars called Dante, a borough apart.
    private let village = (lat: 40.7289, lng: -74.0016)
    private let brooklyn = (lat: 40.6870, lng: -73.9900)

    private func stop(_ id: String?, _ name: String, at spot: (lat: Double, lng: Double)? = nil, order: Int = 0,
                      subtype: String? = nil, area: String? = nil) -> PlaceStop {
        PlaceStop(stopId: id, order: order, name: name, category: "Drinks", subtype: subtype, area: area,
                  latitude: spot?.lat, longitude: spot?.lng)
    }

    private func night(_ id: String, _ date: String, owner: String? = nil, isPrivate: Bool = false,
                       _ stops: [PlaceStop]) -> PlaceNight {
        PlaceNight(id: id, owner: owner.map { PlaceNight.Owner(id: $0, name: $0.capitalized) },
                   title: "Night \(id)", date: date, isPrivate: isPrivate, stops: stops)
    }

    private func dante(_ spot: (lat: Double, lng: Double)?) -> PlaceRef {
        PlaceRef(name: "Dante", latitude: spot?.lat, longitude: spot?.lng)
    }

    // MARK: Matching

    func testTwoBarsWithOneNameAreNeverMixed() {
        let index = PlaceIndex(nights: [night("a", "2026-12-01", [stop("s1", "Dante", at: village)]),
                                        night("b", "2026-12-02", [stop("s2", "DANTE", at: brooklyn)]),
                                        night("c", "2026-12-03", [stop("s3", "Dante")])])
        XCTAssertEqual(index.visits(to: dante(village)).map(\.id), ["a"])
        XCTAssertEqual(index.visits(to: dante(brooklyn)).map(\.id), ["b"])
        XCTAssertEqual(index.visits(to: dante(nil)).map(\.id), [], "a name alone can't say which Dante")
        XCTAssertNil(index.filled(dante(nil)).coordinate)
        let opened = PlaceRef(name: "Dante", stopId: "s3")
        XCTAssertEqual(index.visits(to: opened).map(\.id), ["c"], "the visit it was opened from always shows")
    }

    func testANameWithNoSpotMatchesWhenThereIsOnlyOneSuchPlace() {
        let index = PlaceIndex(nights: [
            night("a", "2026-12-01", [stop("s1", "Dante", at: village, area: "Greenwich Village")]),
            night("b", "2026-12-05", [stop("s2", "Dante", at: (village.lat + 0.0005, village.lng))]),
            night("c", "2026-12-03", [stop("s3", "dante ")]),
        ])
        XCTAssertEqual(index.visits(to: dante(nil)).map(\.id), ["b", "c", "a"], "newest first")
        XCTAssertEqual(index.filled(dante(nil)).area, "Greenwich Village")
        XCTAssertNotNil(index.filled(dante(nil)).coordinate, "the page learns where it is from the nights")
    }

    func testSavedPlacesAreTheSameByIdOrBySpot() {
        XCTAssertTrue(PlaceMatch.same(PlaceRef(name: "Dante", placeId: "p1"), PlaceRef(name: "Dante NYC", placeId: "p1")))
        XCTAssertFalse(PlaceMatch.same(PlaceRef(name: "Dante", placeId: "p1"), PlaceRef(name: "Dante", placeId: "p2")))
        XCTAssertFalse(PlaceMatch.same(dante(village), dante(brooklyn)))
        XCTAssertTrue(PlaceMatch.same(dante(village), dante(nil)))
        XCTAssertFalse(PlaceMatch.same(dante(village), PlaceRef(name: "Smalls", latitude: village.lat, longitude: village.lng)),
                       "next door isn't the same bar")
        XCTAssertTrue(PlaceMatch.same(PlaceRef(name: "Joe\u{2019}s  Pub"), PlaceRef(name: "joe's pub")))
    }

    func testAHalfOrZeroSpotIsNoSpot() {
        XCTAssertNil(PlaceRef(name: "Dante", latitude: 40.7, longitude: nil).coordinate)
        XCTAssertNil(PlaceRef(name: "Dante", latitude: 0, longitude: 0).coordinate)
    }

    func testSomeonesHomeIsNeverMatchedToABar() {
        let home = stop("h", "Dante", subtype: PrivatePlace.subtype)
        let index = PlaceIndex(nights: [night("a", "2026-12-01", [home]),
                                        night("b", "2026-12-02", [stop("s", "Dante", at: village)])])
        XCTAssertEqual(index.visits(to: dante(village)).map(\.id), ["b"])
        let ref = PlaceRef(name: "Dante", latitude: village.lat, longitude: village.lng, stopId: "h", isPrivate: true)
        XCTAssertEqual(index.visits(to: ref).map(\.id), ["a"])
        XCTAssertNil(ref.coordinate, "no map of someone's home")
        XCTAssertNil(AppleMapsLink.url(for: ref))
    }

    // MARK: Privacy

    func testOnlyNightsThisPersonMaySeeAreUsed() {
        let bar = [stop("s", "Dante", at: village)]
        let nights = [
            night("friend", "2026-12-01", owner: "sam", bar),
            night("private", "2026-12-02", owner: "sam", isPrivate: true, bar),
            night("blocked", "2026-12-03", owner: "JAKE", bar),
            night("mine", "2026-12-04", owner: "ME", bar),
            night("home", "2026-12-05", owner: "sam", [stop("h", "Dante", subtype: PrivatePlace.subtype)]),
        ]
        let seen = PlacePrivacy.friendsNights(nights, me: "me", blocked: ["jake"])
        XCTAssertEqual(seen.map(\.id), ["friend"])
        XCTAssertEqual(PlacePrivacy.friendsNights(nights, me: "me", blocked: ["jake", "sam"]), [])
    }

    // MARK: Photos

    func testPhotosAreThoseTakenThereNewestFirst() {
        let index = PlaceIndex(nights: [
            night("old", "2026-11-01", [stop("s1", "Dante", at: village), stop("s2", "Smalls", order: 1)]),
            night("new", "2026-12-01", owner: "sam", [stop(nil, "Dante", at: village)]),
        ])
        let rows = [PlacePhotoRow(nightId: "OLD", stopId: "S1", url: "old-1"),
                    PlacePhotoRow(nightId: "old", stopId: "s1", url: "old-2"),
                    PlacePhotoRow(nightId: "old", stopId: "s2", url: "smalls"),
                    PlacePhotoRow(nightId: "old", stopId: nil, url: "somewhere"),
                    PlacePhotoRow(nightId: "new", stopId: "x1", url: "new-1"),
                    PlacePhotoRow(nightId: "new", stopId: nil, url: "new-2"),
                    PlacePhotoRow(nightId: "other", stopId: nil, url: "other")]
        let stops = [PlaceStopRow(id: "x1", nightId: "new", name: "Dante", order: 0)]
        let photos = PlacePhotos.newestFirst(visits: index.visits(to: dante(village)), rows: rows, stops: stops)
        XCTAssertEqual(photos.map(\.url), ["new-2", "new-1", "old-2", "old-1"])
        XCTAssertEqual(photos.map(\.ownerId), ["sam", "sam", nil, nil])
    }

    /// Ava's photo on Sam's night is hers, so blocking her takes it off the place too.
    func testAPhotoAFriendAddedIsTheirs() {
        let ava = "53535353-5353-4353-8353-535353535353"
        let index = PlaceIndex(nights: [night("n", "2026-12-01", owner: "sam", [stop("s", "Dante", at: village)])])
        let rows = [PlacePhotoRow(nightId: "n", stopId: nil, url: "\(ava)/n/a.jpg")]
        XCTAssertEqual(PlacePhotos.newestFirst(visits: index.visits(to: dante(village)), rows: rows, stops: []).map(\.ownerId), [ava])
    }

    func testAOneStopNightAfterItsHomeIsTakenOffKeepsItsWholeNightPhotosOut() {
        let two = night("n", "2026-12-01", owner: "sam",
                        [stop("s", "Dante", at: village), stop("h", "Sam's place", order: 1, subtype: PrivatePlace.subtype)])
        let index = PlaceIndex(nights: PlacePrivacy.friendsNights([two], me: "me", blocked: []))
        let rows = [PlacePhotoRow(nightId: "n", stopId: nil, url: "maybe-home")]
        XCTAssertEqual(PlacePhotos.newestFirst(visits: index.visits(to: dante(village)), rows: rows, stops: []), [])
    }

    // MARK: What shows

    func testTheTopNeverLooksUnfinished() {
        XCTAssertEqual(PlacePage.top(photoCount: 2, loading: true, hasSpot: true), .photos)
        XCTAssertEqual(PlacePage.top(photoCount: 0, loading: true, hasSpot: true), .loading)
        XCTAssertEqual(PlacePage.top(photoCount: 0, loading: false, hasSpot: true), .map)
        XCTAssertEqual(PlacePage.top(photoCount: 0, loading: false, hasSpot: false), .mark)
        XCTAssertTrue(PlacePage.showsSmallMap(.photos, hasSpot: true))
        XCTAssertFalse(PlacePage.showsSmallMap(.map, hasSpot: true), "one map, not two")
        XCTAssertFalse(PlacePage.showsSmallMap(.photos, hasSpot: false))
    }

    func testYourNightsComeBeforeFriends() {
        let bar = [stop("s", "Dante", at: village)]
        let index = PlaceIndex(nights: [night("f", "2026-12-09", owner: "sam", bar), night("a", "2026-12-01", bar),
                                        night("b", "2026-12-05", bar)])
        let nights = PlacePage.nights(index.visits(to: dante(village)))
        XCTAssertEqual(nights.map(\.id), ["b", "a", "f"])
        let us = Locale(identifier: "en_US")
        let now = storedDayDate("2026-12-23") ?? Date()
        XCTAssertEqual(PlacePage.nightLine(nights[0], now: now, locale: us), "Dec 5")
        XCTAssertEqual(PlacePage.nightLine(nights[2], now: now, locale: us), "Sam \u{00B7} Dec 9")
        XCTAssertEqual(PlacePage.nights(index.visits(to: PlaceRef(name: "Smalls"))), [])
    }

    func testStandingWaitsForScoresAndNeverSaysLast() {
        var db = emptyDatabase()
        for (i, name) in ["Dante", "Smalls", "Attaboy"].enumerated() {
            db.items["v\(i)"] = Venue(id: "v\(i)", name: name, category: .drinks, eveningId: "n", bucket: .loved)
            db.catRanks[.drinks, default: []].append("v\(i)")
        }
        let scores = ["v0": 9.4, "v1": 8.8, "v2": 7.0]
        func standing(_ id: String, visible: Bool = true) -> PlacePage.Standing? {
            PlacePage.standing(stopIds: [id], db: db, scores: scores, scoresVisible: visible)
        }
        XCTAssertNil(standing("v0", visible: false))
        XCTAssertNil(PlacePage.standing(stopIds: [], db: db, scores: scores, scoresVisible: true), "never been")
        XCTAssertEqual(standing("v0")?.line, "#1 of your bars")
        XCTAssertEqual(standing("v1")?.line, "#2 of your bars")
        XCTAssertNil(standing("v2")?.line)
        XCTAssertEqual(standing("v2")?.score, 7.0)
    }

    func testTheSaveButtonSaysWhereItIsSaved() {
        let lists = [(name: "Next bar crawl", places: [dante(village)]), (name: "Dates", places: [dante(brooklyn)])]
        let on = PlacePage.savedOn(dante(village), wantToTry: [dante(nil)], lists: lists)
        XCTAssertEqual(on, ["Want to try", "Next bar crawl"])
        XCTAssertEqual(PlacePage.saveTitle(savedOn: on), "Saved")
        XCTAssertEqual(PlacePage.saveSpoken(savedOn: on), "Saved to Want to try, Next bar crawl")
        XCTAssertEqual(PlacePage.saveTitle(savedOn: []), "Save")
    }

    // MARK: Apple Maps

    func testTheAppleMapsLink() throws {
        let and = try XCTUnwrap(AppleMapsLink.url(for: PlaceRef(name: "Death & Co", latitude: 40.7259, longitude: -73.9846)))
        XCTAssertEqual(and.absoluteString, "https://maps.apple.com/?q=Death%20%26%20Co&ll=40.725900,-73.984600")
        // Lore's own reader of Maps links gets the same place back.
        XCTAssertEqual(MapsLink.parse(and)?.name, "Death & Co")
        let plus = try XCTUnwrap(AppleMapsLink.url(for: PlaceRef(name: "Bar + Block", area: "SoHo")))
        XCTAssertTrue(plus.absoluteString.contains("Bar%20%2B%20Block"), plus.absoluteString)
        XCTAssertTrue(plus.absoluteString.contains("SoHo"))
        XCTAssertNil(AppleMapsLink.url(for: PlaceRef(name: " ")))
    }

    func testAPlacesKindComesFromItsNights() {
        let index = PlaceIndex(nights: [night("a", "2026-12-01", [stop("s", "Nowhere Special", at: village, subtype: "Wine bar")])])
        XCTAssertEqual(index.type(of: PlaceRef(name: "Nowhere Special")), .wineBar)
        XCTAssertEqual(index.type(of: PlaceRef(name: "Never Heard Of It")), .other)
    }
}
