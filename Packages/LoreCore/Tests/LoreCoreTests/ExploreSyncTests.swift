import XCTest
@testable import LoreCore

/// Regression tests for the Launch 1.1 Explore audit: each test is a bug that was on the screen,
/// and fails without its fix.
final class ExploreSyncTests: XCTestCase {
    private var nyc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ s: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = nyc.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    private let soho = ExploreCoordinate(latitude: 40.7233, longitude: -74.0030)
    private let williamsburg = ExploreCoordinate(latitude: 40.7160, longitude: -73.9570)

    private func night(_ id: String, owner: String? = "u-sam", kind: ExploreRouteKind = .friend,
                       date: String? = "2026-12-12", score: Double? = 8.0,
                       at: ExploreCoordinate? = nil) -> ExploreRoute {
        ExploreRoute(id: id, kind: kind, nightId: id, ownerId: owner, ownerDisplayName: "Sam Okafor",
                     title: "Night \(id)", score: score, nightDate: date,
                     stops: [ExploreStop(name: "Dante", coordinate: at ?? soho)])
    }

    // MARK: 1–3. The server layers

    /// An older answer landing after a newer one put the wrong layers on the map.
    func testOnlyTheNewestLayerRequestLands() {
        var requests = LatestRequest<ExploreModulesKey>()
        let first = requests.begin(ExploreModulesKey(center: soho))
        let second = requests.begin(ExploreModulesKey(center: williamsburg))
        XCTAssertFalse(requests.isCurrent(first), "the slower, older answer is dropped")
        XCTAssertTrue(requests.isCurrent(second))
        requests.finish(first)
        XCTAssertTrue(requests.isCurrent(second), "finishing a stale request changes nothing")
    }

    func testALayerRequestIsKeyedByWhatIsSent() {
        // The server gets the centre rounded to 2 decimals: two points that send the same thing
        // are the same request.
        let a = ExploreModulesKey(center: ExploreCoordinate(latitude: 40.7233, longitude: -74.0030))
        let b = ExploreModulesKey(center: ExploreCoordinate(latitude: 40.7241, longitude: -74.0012))
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, ExploreModulesKey(center: williamsburg))
        XCTAssertEqual(a.center.latitude, 40.72, accuracy: 0.0001)
    }

    /// The layers were asked for once, around where Explore opened, and never followed the map.
    func testLayersReloadWhenTheMapMovesFar() {
        var state = ExploreModulesState()
        XCTAssertTrue(state.needsReload(center: soho), "nothing has landed yet")
        state.land(.none, for: ExploreModulesKey(center: soho))
        XCTAssertFalse(state.needsReload(center: soho))
        let aFewBlocks = ExploreCoordinate(latitude: soho.latitude + 0.005, longitude: soho.longitude)
        XCTAssertFalse(state.needsReload(center: aFewBlocks), "a small pan asks for nothing")
        let astoria = ExploreCoordinate(latitude: 40.7645, longitude: -73.9235)
        XCTAssertGreaterThan(soho.distance(to: astoria), ExploreModulesState.reloadMeters)
        XCTAssertTrue(state.needsReload(center: astoria))
        XCTAssertFalse(state.needsReload(center: ExploreCoordinate(latitude: .nan, longitude: 0)),
                       "a centre that isn't a place asks for nothing")
    }

    // MARK: 5. Regions MapKit can show

    /// Nights on two continents: the padded fit was wider than the globe, and MapKit ends the
    /// app on a region like that.
    func testAFitOfFarApartNightsStaysOnTheGlobe() throws {
        let newYork = ExploreCoordinate(latitude: 40.72, longitude: -73.98)
        let sydney = ExploreCoordinate(latitude: -33.87, longitude: 151.21)
        let fit = try XCTUnwrap(ExploreRegion.fitting([newYork, sydney], padding: 1.6, minimumDelta: 0.03))
        XCTAssertLessThanOrEqual(fit.longitudeDelta, ExploreRegion.maxLongitudeDelta)
        XCTAssertLessThanOrEqual(fit.latitudeDelta, ExploreRegion.maxLatitudeDelta)
        // Explore then gives the fit more room (1.25 and 1.3): still showable once clamped.
        let roomy = ExploreRegion(center: fit.center, latitudeDelta: fit.latitudeDelta * 1.25 * 1.3,
                                  longitudeDelta: fit.longitudeDelta * 1.3).clamped
        XCTAssertLessThanOrEqual(roomy.latitudeDelta, 180)
        XCTAssertLessThanOrEqual(roomy.longitudeDelta, 360)
        XCTAssertLessThanOrEqual(roomy.center.latitude + roomy.latitudeDelta / 2, 90)
        XCTAssertGreaterThanOrEqual(roomy.center.latitude - roomy.latitudeDelta / 2, -90)
    }

    func testClampingLeavesAnOrdinaryRegionAlone() {
        XCTAssertEqual(ExploreRegion.newYork.clamped, ExploreRegion.newYork)
        let block = ExploreRegion(center: soho, latitudeDelta: 0.012, longitudeDelta: 0.012)
        XCTAssertEqual(block.clamped, block)
    }

    func testClampingMendsARegionMapKitWouldRefuse() {
        let zero = ExploreRegion(center: soho, latitudeDelta: 0, longitudeDelta: -1).clamped
        XCTAssertGreaterThan(zero.latitudeDelta, 0)
        XCTAssertGreaterThan(zero.longitudeDelta, 0)
        let broken = ExploreRegion(center: soho, latitudeDelta: .nan, longitudeDelta: .infinity).clamped
        XCTAssertEqual(broken, .newYork)
        let polar = ExploreRegion(center: ExploreCoordinate(latitude: 88, longitude: 190),
                                  latitudeDelta: 20, longitudeDelta: 20).clamped
        XCTAssertLessThanOrEqual(polar.center.latitude + polar.latitudeDelta / 2, 90)
        XCTAssertEqual(polar.center.longitude, -170, accuracy: 0.0001)
    }

    // MARK: 6–7. Blocks, and what the week's sections read

    /// A block made while Explore is open left that person's nights and face on the map.
    func testABlockedPersonsNightsLeaveTheMap() {
        let routes = [night("a", owner: "U-SAM"), night("b", owner: "u-maya"), night("c", owner: nil, kind: .crowd)]
        let kept = ExploreRouteFilter.visible(routes, blocked: ["u-sam"])
        XCTAssertEqual(kept.map(\.id), ["b", "c"], "ids match in any case; a route with no owner stays")
        XCTAssertEqual(ExploreRouteFilter.visible(routes, blocked: []).map(\.id), ["a", "b", "c"])
    }

    func testANightListedTwiceShowsOnce() {
        let routes = [night("a"), night("b"), night("a")]
        XCTAssertEqual(ExploreRouteFilter.visible(routes, blocked: []).map(\.id), ["a", "b"])
    }

    /// The feed's nights were merged into the week's index for ever: another account's nights on
    /// the same phone, a blocked person's, and nights that had left the feed all stayed.
    func testTheWeekIndexHoldsOnlyTheFeedsNightsAndNobodyBlocked() {
        func week(_ id: String, _ owner: String, _ date: String) -> WeekNight {
            WeekNight(id: id, ownerId: owner, ownerName: owner, isMine: false, title: id, nightDate: date)
        }
        let nights = [week("n2", "u-maya", "2026-12-12"), week("n1", "u-sam", "2026-12-12"),
                      week("n3", "U-BLOCKED", "2026-12-13"), week("N1", "u-sam", "2026-12-12"),
                      week("n0", "u-sam", "2026-12-14")]
        let indexed = WeekNightIndexing.nights(nights, blocked: ["u-blocked"])
        XCTAssertEqual(indexed.map(\.id), ["n0", "n1", "n2"],
                       "newest first; one date keeps one order (by id); a night once; nobody blocked")
        XCTAssertEqual(WeekNightIndexing.nights(nights.reversed(), blocked: ["u-blocked"]).map(\.id).first, "n0")
        XCTAssertEqual(WeekNightIndexing.nights([], blocked: ["u-blocked"]), [])
    }

    func testTheWeekIndexOrderDoesNotDependOnTheOrderGiven() {
        func week(_ id: String) -> WeekNight {
            WeekNight(id: id, ownerId: "u", ownerName: "u", isMine: false, title: id, nightDate: "2026-12-12")
        }
        let a = WeekNightIndexing.nights([week("c"), week("a"), week("b")])
        let b = WeekNightIndexing.nights([week("b"), week("c"), week("a")])
        XCTAssertEqual(a.map(\.id), b.map(\.id))
    }

    // MARK: 8–9. The open night, and opening a place

    /// The open night was refreshed away (deleted, or its owner blocked) and the sheet kept
    /// pointing at it.
    func testAnOpenNightThatIsGoneCloses() {
        let routes = [night("a"), night("b")]
        XCTAssertTrue(ExploreBrowse.keepsSelection(nil, in: routes), "nothing open stays nothing open")
        XCTAssertTrue(ExploreBrowse.keepsSelection("a", in: routes))
        XCTAssertFalse(ExploreBrowse.keepsSelection("gone", in: routes))
        XCTAssertFalse(ExploreBrowse.keepsSelection("a", in: []))
    }

    // MARK: 10–11. Late answers

    /// A recommendation's Apple Maps lookup came back after you'd opened something else and
    /// flew the map anyway. The week's toast had the same shape: an old timer hid a new toast.
    func testALateLookupOrTimerIsStaleOnceSomethingNewerBegan() {
        var lookups = LatestRequest<String>()
        let slow = lookups.begin("employees-only")
        _ = lookups.begin("")   // a night was opened: whatever was out is stale
        XCTAssertFalse(lookups.isCurrent(slow))

        var toasts = LatestRequest<String>()
        let first = toasts.begin("Saved Westlight")
        let second = toasts.begin("Saved Westlight")
        XCTAssertFalse(toasts.isCurrent(first), "the same words again are still a newer toast")
        XCTAssertTrue(toasts.isCurrent(second))
    }

    // MARK: 12–13. Popular places

    /// The tiles were keyed by position, so a new window's place wore the last one's photo; a
    /// place with no coordinate was a tile that did nothing; the category was thrown away.
    func testPopularPlacesKeepTheirOwnKeyAndType() {
        let modules = ExploreServerData.modules(
            spots: [PopularSpotRow(name: "Westlight", area: "Brooklyn, NY", category: "Drinks", latitude: 40.722, longitude: -73.957),
                    PopularSpotRow(name: "Somewhere", area: nil, category: "Dinner"),
                    PopularSpotRow(name: "westlight ", area: "Brooklyn, NY", category: "Drinks", latitude: 40.722, longitude: -73.957),
                    PopularSpotRow(name: "Lilia", area: "Brooklyn, NY", category: "Dinner", latitude: 40.718, longitude: -73.952)],
            heat: [], routes: [])
        XCTAssertEqual(modules.hotPlaces.count, 4, "the answer itself is kept whole")
        let listed = modules.listedHotPlaces()
        XCTAssertEqual(listed.map(\.name), ["Westlight", "Lilia"], "placed, each once, in the server's order")
        XCTAssertEqual(listed.map(\.placeType), [.cocktailBar, .restaurant])
        XCTAssertEqual(Set(listed.map(\.id)).count, listed.count)
        XCTAssertEqual(modules.listedHotPlaces(limit: 1).map(\.name), ["Westlight"])
        XCTAssertEqual(modules.listedHotPlaces(limit: -3), [])
    }

    func testAPopularPlacesKeyDoesNotDependOnItsPosition() {
        let westlight = ExploreServerModules.HotPlace(name: "Westlight", coordinate: williamsburg)
        let again = ExploreServerModules.HotPlace(name: "  WESTLIGHT", coordinate: williamsburg, area: "Brooklyn")
        XCTAssertEqual(westlight.id, again.id)
        XCTAssertNotEqual(westlight.id, ExploreServerModules.HotPlace(name: "Westlight", coordinate: soho).id,
                          "two places with one name are two tiles")
        XCTAssertEqual(ExploreServerModules.HotPlace(name: "Westlight", coordinate: nil).placeType, .other)
    }

    // MARK: 14. When a night happened

    func testANightFromAnotherYearCarriesTheYear() {
        let now = date("2026-12-13 21:00")
        XCTAssertEqual(exploreCardWhen(nightDate: "2026-12-12", now: now, calendar: nyc), "Last night")
        XCTAssertEqual(exploreCardWhen(nightDate: "2026-12-10", now: now, calendar: nyc), "Thu")
        XCTAssertEqual(exploreCardWhen(nightDate: "2026-11-06", now: now, calendar: nyc), "Nov 6")
        XCTAssertEqual(exploreCardWhen(nightDate: "2025-12-06", now: now, calendar: nyc), "Dec 6, 2025",
                       "a year-old night of yours is never read as this month's")
        XCTAssertNil(exploreCardWhen(nightDate: nil, now: now, calendar: nyc))
        XCTAssertNil(exploreCardWhen(nightDate: "soon", now: now, calendar: nyc))
    }

    func testANightDatedAfterTonightShowsItsDayNotABareWeekday() {
        let now = date("2026-12-13 21:00")   // Sunday
        XCTAssertEqual(exploreCardWhen(nightDate: "2026-12-15", now: now, calendar: nyc), "Dec 15",
                       "\"Tue\" would read as last Tuesday")
        XCTAssertEqual(exploreCardWhen(nightDate: "2027-01-02", now: now, calendar: nyc), "Jan 2, 2027")
        let mine = night("m", owner: nil, kind: .mine, date: "2025-06-14")
        XCTAssertEqual(exploreCardByline(route: mine, now: now, calendar: nyc), "You · Jun 14, 2025")
    }

    func testARecentNightAcrossNewYearKeepsItsWeekday() {
        let now = date("2027-01-02 21:00")
        XCTAssertEqual(exploreCardWhen(nightDate: "2026-12-30", now: now, calendar: nyc), "Wed")
        XCTAssertEqual(exploreCardWhen(nightDate: "2027-01-01", now: now, calendar: nyc), "Last night")
    }

    // MARK: 15. Scores

    func testAScoreIsAlwaysANumberBetweenZeroAndTen() {
        XCTAssertEqual(NightScoreText.text(8.94), "8.9")
        XCTAssertEqual(NightScoreText.text(9.96), "10.0")
        XCTAssertEqual(NightScoreText.text(10.4), "10.0")
        XCTAssertEqual(NightScoreText.text(-0.04), "0.0", "never \"-0.0\"")
        XCTAssertEqual(NightScoreText.text(-3), "0.0")
        XCTAssertNil(NightScoreText.text(nil))
        XCTAssertNil(NightScoreText.text(.nan), "never \"nan\" on a card")
        XCTAssertNil(NightScoreText.text(.infinity))
    }

    // MARK: 16. Try this night

    /// Explore offered "Try this night" on a night you'd marked Only me; the feed never did.
    func testYourPrivateNightDoesNotOfferTryThisNight() {
        XCTAssertFalse(ExploreTryOffer.isOffered(kind: .mine, stopCount: 2, ownNightIsPrivate: true))
        XCTAssertFalse(ExploreTryOffer.isOffered(kind: .mine, stopCount: 2, ownNightIsPrivate: nil),
                       "not until it's known to be public")
        XCTAssertTrue(ExploreTryOffer.isOffered(kind: .mine, stopCount: 2, ownNightIsPrivate: false))
        for kind in [ExploreRouteKind.friend, .pick, .crowd] {
            XCTAssertTrue(ExploreTryOffer.isOffered(kind: kind, stopCount: 2, ownNightIsPrivate: nil), "\(kind)")
            XCTAssertFalse(ExploreTryOffer.isOffered(kind: kind, stopCount: 0, ownNightIsPrivate: nil), "\(kind)")
        }
    }

    // MARK: 17. Loading is not "nobody posted"

    func testWhereALoadStands() {
        XCTAssertEqual(ExploreLoadPhase.make(hasLoaded: false, loadFailed: false), .loading)
        XCTAssertEqual(ExploreLoadPhase.make(hasLoaded: true, loadFailed: false), .loaded)
        XCTAssertEqual(ExploreLoadPhase.make(hasLoaded: true, loadFailed: true), .failed)
        XCTAssertEqual(ExploreLoadPhase.make(hasLoaded: false, loadFailed: true), .failed)
    }

    // MARK: 18. The map's redraw key

    /// An edited night kept its old pins: the key the map compares left out where the stops are.
    func testTheMapRedrawsWhenAStopMoves() {
        let before = night("a", at: soho)
        let after = night("a", at: williamsburg)
        let venue = ExploreStop(name: "Dante", coordinate: soho)
        let moved = ExploreStop(name: "Dante", coordinate: williamsburg)
        let base = ExploreMapSignature.focus(selected: before, revealCount: 1, dark: true, venues: [("a", venue)])
        XCTAssertEqual(base, ExploreMapSignature.focus(selected: before, revealCount: 1, dark: true, venues: [("a", venue)]))
        XCTAssertNotEqual(base, ExploreMapSignature.focus(selected: after, revealCount: 1, dark: true, venues: [("a", venue)]))
        XCTAssertNotEqual(base, ExploreMapSignature.focus(selected: before, revealCount: 1, dark: true, venues: [("a", moved)]),
                          "two places with one name are two pins")
        XCTAssertNotEqual(base, ExploreMapSignature.focus(selected: before, revealCount: 2, dark: true, venues: [("a", venue)]))
        XCTAssertNotEqual(base, ExploreMapSignature.focus(selected: before, revealCount: 1, dark: false, venues: [("a", venue)]))
        XCTAssertNotEqual(base, ExploreMapSignature.focus(selected: nil, revealCount: 1, dark: true, venues: [("a", venue)]))
    }

}
