import XCTest
@testable import LoreCore

final class HomeWidgetTests: XCTestCase {
    private let newYork: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        newYork.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func id(_ n: Int) -> String { "00000000-0000-4000-8000-" + String(format: "%012d", n) }

    // MARK: A library

    private struct Stop { var name: String; var home = false; var place: (Double, Double)? = (40.7345, -74.0024) }

    private func library(_ nights: [(title: String, bucket: Bucket?, privacy: NightPrivacy?, stops: [Stop])]) -> AppDatabase {
        var db = emptyDatabase()
        for (n, night) in nights.enumerated() {
            let stopIds = night.stops.indices.map { "s\(n)-\($0)" }
            for (k, stop) in night.stops.enumerated() {
                db.items[stopIds[k]] = Venue(id: stopIds[k], name: stop.name, category: .drinks, eveningId: id(n),
                                             subtype: stop.home ? PrivatePlace.subtype : nil, timeMinutes: 1260 + k * 60,
                                             latitude: stop.home ? nil : stop.place?.0, longitude: stop.home ? nil : stop.place?.1)
            }
            db.evenings[id(n)] = Evening(id: id(n), title: night.title, person: "Sam and Ava", date: "2026-12-19",
                                         stopIds: stopIds, privacy: night.privacy)
            db.eveningRank.append(id(n))
            db.eveningBucket[id(n)] = night.bucket
        }
        return db
    }

    // MARK: Which nights

    func testOnlyLovedNightsBestFirst() {
        let db = library([("First", .loved, nil, [Stop(name: "Dante")]), ("Second", .loved, nil, [Stop(name: "Smalls")]),
                          ("So so", .fine, nil, [Stop(name: "Dante")]), ("No", .meh, nil, [Stop(name: "Dante")])])
        XCTAssertEqual(WidgetSnapshot.nights(from: db).map(\.title), ["First", "Second"])
        XCTAssertEqual(WidgetSnapshot.nights(from: emptyDatabase()), [])
    }

    func testAnOnlyMeNightIsNeverWritten() throws {
        let db = library([("Hidden", .loved, .onlyMe, [Stop(name: "Dante")]),
                          ("Hidden soon", .loved, .onlyMePending, [Stop(name: "Dante")]),
                          ("Shared", .loved, nil, [Stop(name: "Dante")])])
        let snapshot = WidgetSnapshot(nights: WidgetSnapshot.nights(from: db))
        XCTAssertEqual(snapshot.nights.map(\.title), ["Shared"])
        let written = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
        XCTAssertFalse(written.contains("Hidden"))
    }

    func testSomeonesPlaceAndPeopleAreNeverWritten() throws {
        let db = library([("Crawl", .loved, nil, [Stop(name: "Dante"), Stop(name: "Jo's place", home: true), Stop(name: "Smalls")]),
                          ("Party at jo's place", .loved, nil, [Stop(name: "Dante"), Stop(name: "Jo's place", home: true)]),
                          ("Just home", .loved, nil, [Stop(name: "Jo's place", home: true)])])
        let nights = WidgetSnapshot.nights(from: db)
        XCTAssertEqual(nights.map(\.title), ["Crawl"])
        XCTAssertEqual(nights.first?.stops, ["Dante", "Smalls"])
        XCTAssertEqual(nights.first?.stars.count, 2, "no gap where the home was")
        let written = String(decoding: try JSONEncoder().encode(nights), as: UTF8.self)
        for word in ["place", "Sam", "Ava", "40.73", "74.00"] { XCTAssertFalse(written.contains(word), word) }
    }

    func testAtMostTenNightsAndEightStops() {
        let stops = (0..<12).map { Stop(name: "Bar \($0)", place: (40.70 + Double($0) * 0.003, -74.0)) }
        let db = library((0..<14).map { ("Night \($0)", .loved, nil, stops) })
        let nights = WidgetSnapshot.nights(from: db)
        XCTAssertEqual(nights.count, 10)
        XCTAssertEqual(nights.first?.stops.count, 8)
        XCTAssertEqual(nights.first?.stars.count, 8)
    }

    func testANightWithNoKnownPlaceGetsTheCalmSky() throws {
        let night = try XCTUnwrap(WidgetSnapshot.nights(from: library([("Old one", .loved, nil, [Stop(name: "Dante", place: nil)])])).first)
        XCTAssertNil(night.sky, "never a moon that may not have been up")
        XCTAssertEqual(night.stars, [WidgetStar(x: 0.5, y: 0)])
        XCTAssertEqual(WidgetContent.night(night).sky, .calm)
    }

    func testTheSkyIsTheNightsOwnToAWholeDegree() throws {
        let night = try XCTUnwrap(WidgetSnapshot.nights(from: library([("A", .loved, nil, [Stop(name: "Dante")])])).first)
        XCTAssertEqual(night.sky?.latitude, 41)
        XCTAssertEqual(night.sky?.longitude, -74)
        XCTAssertEqual(night.sky?.time, at(19, 21))
    }

    // MARK: Which one, when

    private func night(_ n: Int) -> WidgetSnapshot.Night {
        WidgetSnapshot.Night(id: id(n), title: "Night \(n)", date: "2026-12-0\(n)", stops: ["Dante"], stars: WidgetStars.row(1), sky: nil)
    }

    private func plan(_ n: Int, starts: Date, expires: Date? = nil) -> WidgetSnapshot.Plan {
        WidgetSnapshot.Plan(id: id(n), title: "Plan \(n)", startsAt: starts, expiresAt: expires ?? starts.addingTimeInterval(2 * 86_400),
                            stops: ["Dante", "Smalls"])
    }

    func testTheNightChangesOnceADayAt5AM() {
        let snapshot = WidgetSnapshot(nights: [night(1), night(2), night(3)])
        func shown(_ date: Date) -> WidgetContent { .at(date, in: snapshot, calendar: newYork) }
        XCTAssertEqual(shown(at(20, 5)), shown(at(20, 23, 59)))
        XCTAssertEqual(shown(at(20, 23, 59)), shown(at(21, 4, 59)), "still the same evening")
        XCTAssertNotEqual(shown(at(21, 4, 59)), shown(at(21, 5)))
        XCTAssertEqual(Set((20...22).map { shown(at($0, 12)).title }).count, 3, "each has its day")
        XCTAssertEqual(shown(at(20, 12)), shown(at(23, 12)))
    }

    func testAPlanShowsTheDayBeforeAndTheDayOfOnly() {
        let friday = plan(1, starts: at(18, 21))
        let snapshot = WidgetSnapshot(nights: [night(1)], plans: [friday])
        func shown(_ date: Date) -> WidgetContent { .at(date, in: snapshot, calendar: newYork) }
        XCTAssertEqual(shown(at(17, 4, 59)), .night(night(1)))
        XCTAssertEqual(shown(at(17, 5)), .plan(friday, isTomorrow: true))
        XCTAssertEqual(shown(at(18, 5)), .plan(friday, isTomorrow: false))
        XCTAssertEqual(shown(at(19, 4, 59)), .plan(friday, isTomorrow: false), "still out")
        XCTAssertEqual(shown(at(19, 5)), .night(night(1)))
    }

    func testAPlanThatRanOutIsGoneAndTheSoonestLeads() {
        let over = plan(1, starts: at(18, 20), expires: at(18, 19)), later = plan(2, starts: at(19, 21)), sooner = plan(3, starts: at(18, 22))
        let sent = [later, sooner].map {
            SentPlan(id: $0.id, ownerId: "me", title: $0.title, startsAt: $0.startsAt, expiresAt: $0.expiresAt, stops: $0.stops, joiners: [])
        }
        let undated = JoinedPlan(id: id(4), title: "Sometime", startsAt: nil, expiresAt: at(20, 0), stops: [], ownerName: "Sam")
        let plans = WidgetSnapshot.plans(sent: sent, joined: [undated], now: at(18, 12))
        XCTAssertEqual(plans.map(\.title), ["Plan 3", "Plan 2"], "one with no time is on no day")
        let snapshot = WidgetSnapshot(plans: [over] + plans)
        XCTAssertEqual(WidgetContent.at(at(18, 19, 30), in: snapshot, calendar: newYork), .plan(sooner, isTomorrow: false))
    }

    func testTheWeekAheadHasAnEntryForEveryChange() {
        let snapshot = WidgetSnapshot(nights: [night(1), night(2)], plans: [plan(1, starts: at(18, 21), expires: at(18, 23))])
        let changes = WidgetContent.changes(from: at(17, 12), in: snapshot, calendar: newYork)
        XCTAssertEqual(Array(changes.prefix(4)), [at(17, 12), at(18, 5), at(18, 23), at(19, 5)])
        XCTAssertEqual(changes.count, 9)
        XCTAssertEqual(changes, changes.sorted())
        XCTAssertEqual(WidgetContent.changes(from: at(17, 12), in: nil, calendar: newYork).count, 8)
    }

    // MARK: Words

    func testNothingToShowIsOnePlainLine() {
        for snapshot in [nil, WidgetSnapshot()] {
            let content = WidgetContent.at(at(18, 12), in: snapshot, calendar: newYork)
            XCTAssertEqual(content, .quiet)
            XCTAssertEqual(content.spoken(now: at(18, 12), calendar: newYork), "Your best nights will show here.")
            XCTAssertNil(content.url)
            XCTAssertEqual(content.sky, .calm)
        }
    }

    func testTheLineOverAPlanSaysWhen() {
        let us = Locale(identifier: "en_US")
        func line(_ plan: WidgetSnapshot.Plan, tomorrow: Bool) -> String? {
            WidgetContent.plan(plan, isTomorrow: tomorrow).kicker(now: at(18, 12), calendar: newYork, locale: us)
        }
        XCTAssertEqual(line(plan(1, starts: at(18, 21)), tomorrow: false), "tonight \u{00B7} from 9 pm")
        XCTAssertEqual(line(plan(1, starts: at(18, 14)), tomorrow: false), "today \u{00B7} from 2 pm")
        XCTAssertEqual(line(plan(1, starts: at(19, 21)), tomorrow: true), "tomorrow \u{00B7} from 9 pm")
        XCTAssertEqual(line(plan(1, starts: at(19, 1)), tomorrow: false), "tonight \u{00B7} from 1 am")
    }

    func testANightReadsItsDateAndStops() throws {
        let content = WidgetContent.night(try XCTUnwrap(WidgetSnapshot.example.nights.first))
        XCTAssertEqual(content.spoken(now: at(28, 12), calendar: newYork, locale: Locale(identifier: "en_US")),
                       "WV Holiday Bar Crawl. Sat, Dec 19. Dante, Bar Pisellino, Employees Only, Smalls")
        let nextYear = newYork.date(from: DateComponents(year: 2027, month: 3, day: 1))!
        XCTAssertEqual(content.kicker(now: nextYear, calendar: newYork, locale: Locale(identifier: "en_US")), "Dec 19, 2026")
    }

    // MARK: Links

    func testATapOpensTheNightByItsOwnLink() throws {
        let url = try XCTUnwrap(WidgetContent.night(night(1)).url)
        XCTAssertEqual(NightLink.nightId(from: url), id(1))
        XCTAssertNil(PlanPageLink.planId(from: url))
    }

    func testATapOnAPlanOpensItsPageAndJoinsNothing() throws {
        let url = try XCTUnwrap(WidgetContent.plan(plan(1, starts: at(18, 21)), isTomorrow: false).url)
        XCTAssertEqual(PlanPageLink.planId(from: url), id(1))
        XCTAssertFalse(PlanLink.isPlanLink(url))
        XCTAssertNil(NightLink.nightId(from: url))
        for other in ["lore://plan?t=0123456789abcdef0123456789abcdef", "lore://plans", "lore://plans/nope", "lore://plans/\(id(1))/x",
                      "https://plans/\(id(1))"] {
            XCTAssertNil(PlanPageLink.planId(from: try XCTUnwrap(URL(string: other))), other)
        }
    }

    // MARK: The constellation

    func testTheShapeKeepsWhereTheStopsWereFromEachOther() {
        // North to south in a line: it lies along the widget, first stop on the left, a third of the way.
        let stars = WidgetStars.shape([(40.76, -74.0), (40.75, -74.0), (40.73, -74.0)])
        XCTAssertEqual(stars.map(\.x), [0, 0.33, 1])
        for star in stars { XCTAssertEqual(star.y, 0, accuracy: 0.011) }
        let back = WidgetStars.shape([(40.73, -74.0), (40.75, -74.0), (40.76, -74.0)])
        XCTAssertEqual(back.map(\.x), [0, 0.67, 1])
    }

    func testBarsNextDoorAreStillTwoStars() {
        let shapes: [[(latitude: Double, longitude: Double)?]] = [
            [(40.7345, -74.0024), (40.7345, -74.0024), (40.7289, -74.0016)],
            [(40.7345, -74.0024), (40.73451, -74.00241), (40.7346, -74.0024), (40.7000, -74.0)],
            (0..<8).map { _ in (40.7345, -74.0024) } + [(40.70, -74.0)],
        ]
        for places in shapes {
            let stars = WidgetStars.shape(places)
            XCTAssertEqual(stars.count, places.count)
            for (i, a) in stars.enumerated() {
                XCTAssertTrue(a.x.isFinite && a.y.isFinite)
                for b in stars.dropFirst(i + 1) {
                    let dx = a.x - b.x, dy = a.y - b.y
                    XCTAssertGreaterThan((dx * dx + dy * dy).squareRoot(), 0.05)
                }
            }
        }
    }

    func testUnknownOrIdenticalPlacesAreAnEvenRow() {
        XCTAssertEqual(WidgetStars.shape([(40.7, -74.0), nil, (40.8, -74.0)]), WidgetStars.row(3))
        XCTAssertEqual(WidgetStars.shape([(40.7, -74.0), (40.7, -74.0)]), WidgetStars.row(2))
        XCTAssertEqual(WidgetStars.shape([]), [])
        XCTAssertEqual(WidgetStars.row(1).count, 1)
    }

    func testTheStarsStayInTheirBox() {
        let shapes = [WidgetStars.row(1), WidgetStars.row(5), WidgetSnapshot.example.nights[0].stars]
        for stars in shapes {
            for (w, h) in [(90.0, 40.0), (240.0, 40.0), (40.0, 90.0)] {
                for p in WidgetStars.points(stars, width: w, height: h) {
                    XCTAssertTrue((-0.001...w + 0.001).contains(p.x) && (-0.001...h + 0.001).contains(p.y), "\(p)")
                }
            }
        }
        XCTAssertEqual(WidgetStars.points(WidgetStars.row(3), width: 0, height: 10), [])
        XCTAssertEqual(WidgetStars.points([], width: 10, height: 10), [])
    }

    // MARK: The file

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("HomeWidgetTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testTheFileKeepsNightsAndPlansApartAndSaysWhenItChanged() throws {
        let store = WidgetSnapshotStore(folder: try folder())
        XCTAssertNil(store.read())
        XCTAssertTrue(store.update { $0.nights = [night(1)] })
        XCTAssertFalse(store.update { $0.nights = [night(1)] }, "nothing new to draw")
        let friday = plan(1, starts: at(18, 21))
        XCTAssertTrue(store.update { $0.plans = [friday] })
        XCTAssertEqual(store.read(), WidgetSnapshot(nights: [night(1)], plans: [friday]))
        XCTAssertTrue(store.update { $0.nights = [] })
        XCTAssertEqual(store.read()?.plans, [friday])
    }

    func testClearingLeavesNoFile() throws {
        let folder = try folder()
        let store = WidgetSnapshotStore(folder: folder)
        store.update { $0.nights = [night(1)] }
        XCTAssertTrue(store.clear())
        XCTAssertNil(store.read())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        XCTAssertFalse(store.clear())
    }

    func testWithNoAppGroupNothingIsKept() {
        let store = WidgetSnapshotStore(folder: nil)
        XCTAssertFalse(store.update { $0.nights = [night(1)] })
        XCTAssertNil(store.read())
        XCTAssertFalse(store.clear())
    }

    func testAFileThatCantBeReadIsTheQuietSky() throws {
        let folder = try folder()
        try Data("{".utf8).write(to: folder.appendingPathComponent(WidgetSnapshotStore.fileName))
        XCTAssertEqual(WidgetContent.at(at(18, 12), in: WidgetSnapshotStore(folder: folder).read(), calendar: newYork), .quiet)
    }
}
