import XCTest
@testable import LoreCore

/// Regression tests for the third pass over the December 22 launch audit: the rules. The app side
/// is in LoreAppTests/LaunchAuditWave3AppTests. (#1 has its own file, WhoSaveTests.)
final class LaunchAuditWave3Tests: XCTestCase {

    // MARK: #16, a draft built again keeps its answers

    private func spot(_ id: String, lat: Double = 40.7300, lon: Double = -74.0000, from: Double, to: Double) -> DraftRebuild.Spot {
        DraftRebuild.Spot(id: id, latitude: lat, longitude: lon,
                          arrival: Date(timeIntervalSince1970: from * 60), departure: Date(timeIntervalSince1970: to * 60))
    }

    func testARebuiltStopIsFoundByWhereAndWhen() {
        let old = [spot("draft-0", from: 0, to: 60), spot("draft-1", lat: 40.7400, from: 90, to: 150)]
        // Photos moved the first by 50 m and ten minutes, and a new stop came in before it.
        let new = [spot("draft-0", lat: 40.7600, from: -60, to: -20),
                   spot("draft-1", lat: 40.73045, from: 10, to: 55),
                   spot("draft-2", lat: 40.7400, from: 92, to: 149)]
        XCTAssertEqual(DraftRebuild.matches(old: old, new: new), ["draft-0": "draft-1", "draft-1": "draft-2"])
    }

    func testTheSamePlaceLaterOrAnotherPlaceAtThatTimeIsAnotherStop() {
        let old = [spot("a", from: 0, to: 60)]
        XCTAssertEqual(DraftRebuild.matches(old: old, new: [spot("later", from: 91, to: 120)]), [:])
        XCTAssertEqual(DraftRebuild.matches(old: old, new: [spot("near", from: 90, to: 120)]), ["a": "near"])
        XCTAssertEqual(DraftRebuild.matches(old: old, new: [spot("far", lat: 40.7320, from: 0, to: 60)]), [:])
        XCTAssertEqual(DraftRebuild.matches(old: [], new: old), [:])
    }

    func testTwoOldStopsNeverShareANewOne() {
        let old = [spot("a", from: 0, to: 20), spot("b", from: 30, to: 60)]
        XCTAssertEqual(DraftRebuild.matches(old: old, new: [spot("x", from: 28, to: 62)]), ["b": "x"])
    }

    /// A draft put back after Lore was closed knows only when each stop was.
    func testAStopWithNoPlaceKeptIsFoundByWhenItBegan() {
        func timed(_ id: String, _ from: Double, _ to: Double) -> DraftRebuild.Spot {
            DraftRebuild.Spot(id: id, latitude: 0, longitude: 0, arrival: Date(timeIntervalSince1970: from * 60),
                              departure: Date(timeIntervalSince1970: to * 60), hasPlace: false)
        }
        let new = [spot("draft-0", from: 0, to: 60), spot("draft-1", lat: 40.7600, from: 60, to: 90)]
        XCTAssertEqual(DraftRebuild.matches(old: [timed("a", 60, 90)], new: new), ["a": "draft-1"], "not the one before it")
        XCTAssertEqual(DraftRebuild.matches(old: [timed("a", 0, 60), timed("b", 60, 90)], new: new), ["a": "draft-0", "b": "draft-1"])
        XCTAssertEqual(DraftRebuild.matches(old: [timed("a", 95, 120)], new: new), [:], "it's gone, and takes no other")
    }

    // MARK: #18 and #19, Explore's map

    func testTheMapIsLeftWhereThePersonMovedIt() {
        XCTAssertTrue(ExploreFirstFrame.frames(focusOpen: false, atPlace: false))
        XCTAssertFalse(ExploreFirstFrame.frames(focusOpen: false, atPlace: false, movedByHand: true))
    }

    func testTheMapOpensWhereItWillStayWhenItCan() {
        func before(knows: Bool = true, night: Bool = false, moved: Bool = false) -> Bool {
            ExploreFirstFrame.framesBeforeLoad(knowsWhere: knows, opensOnNight: night, focusOpen: false,
                                               atPlace: false, movedByHand: moved)
        }
        XCTAssertTrue(before())
        XCTAssertFalse(before(knows: false), "nothing to frame yet")
        XCTAssertFalse(before(night: true), "the night is about to open")
        XCTAssertFalse(before(moved: true))
    }

    // MARK: #35, your places, on a long history

    /// How it was worked out before: every stop against every place so far.
    private func loggedPlacesOneByOne(_ db: AppDatabase) -> [KnownPlace] {
        var out: [KnownPlace] = []
        for v in db.items.values.sorted(by: { $0.id < $1.id }) {
            guard let lat = v.latitude, let lon = v.longitude else { continue }
            if let i = out.firstIndex(where: {
                distanceMeters($0.latitude, $0.longitude, lat, lon) <= 60 && PlaceGuess.sameName($0.name, v.name)
            }) {
                out[i].count += 1
            } else {
                out.append(KnownPlace(name: v.name, category: v.category, subtype: v.subtype, area: v.area,
                                      latitude: lat, longitude: lon))
            }
        }
        return out
    }

    func testLoggedPlacesMatchTheOldAnswerOnBothSidesOfEveryPatch() {
        var seed: UInt64 = 42
        func random() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 33) / Double(1 << 31)
        }
        for (lat, lon) in [(40.7300, -74.0000), (0.0, 0.0), (-33.8700, 151.2000), (69.9995, 25.7800), (70.0005, 25.7800)] {
            var db = AppDatabase()
            for i in 0..<300 {
                let id = String(format: "%04d", i)
                // About 400 m across, so many pairs sit just inside and just outside 60 m.
                db.items[id] = Venue(id: id, name: ["Dante", "Bar Pisellino", "Lilia"][i % 3], category: .drinks, eveningId: "e",
                                     latitude: lat + (random() - 0.5) * 0.0036, longitude: lon + (random() - 0.5) * 0.0036)
            }
            let now = PlaceHistory.loggedPlaces(db)
            XCTAssertEqual(now, loggedPlacesOneByOne(db), "around \(lat), \(lon)")
            XCTAssertEqual(now.reduce(0) { $0 + $1.count }, loggedPlacesOneByOne(db).reduce(0) { $0 + $1.count })
        }
    }

    func testLoggedPlacesLoadOffTheMainThreadWithTheSameAnswer() async {
        var db = AppDatabase()
        db.items["a"] = Venue(id: "a", name: "Dante", category: .drinks, eveningId: "e", latitude: 40.7289, longitude: -74.0016)
        let loaded = await PlaceHistory.loadLoggedPlaces(db)
        XCTAssertEqual(loaded, PlaceHistory.loggedPlaces(db))
        XCTAssertEqual(loaded.map(\.name), ["Dante"])
    }

    // MARK: #57, Activity's pages

    private func row(_ id: String, kind: String = "like", at time: String) -> String {
        #"{"id":"\#(id)","kind":"\#(kind)","created_at":"\#(time)","actor_id":"u-nia","actor_username":"nia"}"#
    }

    func testARowThisBuildCantReadDoesntEndTheList() throws {
        let json = "[" + [row("1", at: "2026-12-13T20:00:00Z"), row("2", at: "2026-12-12T20:00:00Z"),
                          row("3", kind: "somethingNew", at: "2026-12-11T20:00:00Z")].joined(separator: ",") + "]"
        let page = try ActivityPage.decode(Data(json.utf8))
        XCTAssertEqual(page.events.map(\.id), ["1", "2"])
        XCTAssertEqual(page.serverCount, 3)
        // The page was full, and the next one starts after the row that couldn't be read.
        XCTAssertEqual(ActivityInbox.nextCursor(after: page, pageSize: 3), ActivityEvent.parseTimestamp("2026-12-11T20:00:00Z"))
        XCTAssertNil(ActivityInbox.nextCursor(after: page, pageSize: 4), "a short page is the last")
    }

    func testRowsFromSomeoneBlockedDontEndTheListEither() throws {
        let json = "[" + [row("1", at: "2026-12-13T20:00:00Z"), row("2", at: "2026-12-12T20:00:00Z")].joined(separator: ",") + "]"
        let page = try ActivityPage.decode(Data(json.utf8)).leavingOut { _ in true }
        XCTAssertEqual(page.events, [])
        XCTAssertEqual(ActivityInbox.nextCursor(after: page, pageSize: 2), ActivityEvent.parseTimestamp("2026-12-12T20:00:00Z"))
    }

    // MARK: #23 and #86, photos that couldn't be read

    func testMissedPhotosAreSaid() {
        XCTAssertEqual(PickedPhotoCopy.missed(1), "1 photo couldn't be loaded. Check your connection and pick it again.")
        XCTAssertEqual(PickedPhotoCopy.missed(3), "3 photos couldn't be loaded. Check your connection and pick them again.")
        XCTAssertEqual(PickedPhotoCopy.missedInImport(1), "1 photo couldn't be read from your library. You can add it on the night.")
        XCTAssertEqual(PickedPhotoCopy.missedInImport(2), "2 photos couldn't be read from your library. You can add them on the night.")
    }

    // MARK: Copy that waits for an answer

    func testNoOneCalledIsOnlySaidOnceASearchRan() {
        XCTAssertFalse(PeopleSearch.showsNoResults(query: "s", found: 0), "one letter isn't searched")
        XCTAssertTrue(PeopleSearch.showsNoResults(query: String(repeating: "s", count: PeopleSearch.minimumQueryLength), found: 0))
        XCTAssertFalse(PeopleSearch.showsNoResults(query: "sam", found: 1))
    }

    func testNightsTogetherSayNothingAboutThereBeingNoneWhileTheyLoad() {
        XCTAssertEqual(PeopleSharedCopy.waitingKicker(friendFirstName: "Dana"), "you & dana")
        XCTAssertEqual(PeopleSharedCopy.kicker(friendFirstName: "Dana", nights: 0), "you & dana · no nights yet")
        for line in [PeopleSharedCopy.loading, PeopleSharedCopy.failed] { XCTAssertFalse(line.lowercased().contains("no nights")) }
    }

    // MARK: #100, #101 and #104, dates

    func testRecencyReadsADateWhateverThePhonesCalendarIs() {
        let day = storedDayDate("2026-12-11")!
        let half = RankingConfig.standard.recencyFadeDays / 2
        guard half > 0 else { return }
        XCTAssertEqual(RankingEngine.recencyFactor(for: "2026-12-11", now: day), 1)
        XCTAssertEqual(RankingEngine.recencyFactor(for: "2026-12-11", now: day.addingTimeInterval(half * 86_400)), 0.5, accuracy: 0.001)
        XCTAssertEqual(RankingEngine.recencyFactor(for: "2026-02-31", now: day), 0, "not a date")
    }

    func testAWeeksDayIsReadAtNoonUTC() {
        XCTAssertEqual(WeekRhythm.weekday(ofNightDate: "2026-12-05"), "Saturday")
        XCTAssertEqual(WeekRhythm.weekday(ofNightDate: "2026-12-05T03:00:00Z"), "Saturday")
        XCTAssertEqual(WeekRhythm.weekday(ofNightDate: "sometime"), "")
    }
}
