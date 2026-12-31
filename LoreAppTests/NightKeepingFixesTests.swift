import XCTest
import LoreCore
@testable import LoreApp

/// December 24 bug bash, nights: a reminder after a flight, a night's name, what a place carries on
/// to the next night, the profile's counts, the Hall of Fame swap, and a stop added to a night that
/// is still being saved. Offline.
@MainActor
final class NightKeepingFixesTests: XCTestCase {

    // MARK: The morning reminder

    func testANightLoggedBeforeAFlightIsStillThatNight() throws {
        let name = "reminder-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { UserDefaults().removePersistentDomain(forName: name) }
        var tokyo = Calendar(identifier: .gregorian), newYork = Calendar(identifier: .gregorian)
        tokyo.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        newYork.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // Logged at 6 PM in Tokyo: 4 AM the same day in New York.
        let at = try XCTUnwrap(tokyo.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 18)))
        LastNightReminderScheduler.nightLogged(date: "2026-12-05", id: "N1", now: at, calendar: tokyo, defaults: defaults)
        var night = Evening(id: "n1", title: "Golden Gai", person: "", date: "2026-12-05", stopIds: [])
        night.loggedAt = at
        XCTAssertEqual(LastNightReminderScheduler.loggedNightDates([night], calendar: newYork, defaults: defaults), ["2026-12-05"])
        // Its date changed since: what was kept is about the old one.
        night.date = "2026-12-03"
        XCTAssertFalse(LastNightReminderScheduler.loggedNightDates([night], calendar: newYork, defaults: defaults).contains("2026-12-05"))
    }

    /// `RootView` keeps the answer: anything it depends on makes a different key.
    func testTheKeptLoggedNightsAreAskedAgain() throws {
        typealias Key = LastNightReminderScheduler.LoggedNightsKey
        let name = "reminder-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { UserDefaults().removePersistentDomain(forName: name) }
        var newYork = Calendar(identifier: .gregorian), tokyo = newYork
        newYork.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        tokyo.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let model = AppModel()
        let first = Key(revision: model.dbRevision, calendar: newYork, defaults: defaults)
        XCTAssertEqual(first, Key(revision: model.dbRevision, calendar: newYork, defaults: defaults))
        XCTAssertNotEqual(first, Key(revision: model.dbRevision, calendar: tokyo, defaults: defaults))
        // A night added, its date changed, then deleted.
        var keys = [first]
        for change in [{ model.db.evenings["n1"] = Evening(id: "n1", title: "", person: "", date: "2026-12-05", stopIds: []) },
                       { model.db.evenings["n1"]?.date = "2026-12-04" }, { model.db.evenings["n1"] = nil }] {
            change()
            let next = Key(revision: model.dbRevision, calendar: newYork, defaults: defaults)
            XCTAssertFalse(keys.contains(next))
            keys.append(next)
        }
        LastNightReminderScheduler.nightLogged(date: "2026-12-05", id: "n1", calendar: newYork, defaults: defaults)
        XCTAssertNotEqual(keys.last, Key(revision: model.dbRevision, calendar: newYork, defaults: defaults))
    }

    // MARK: Edit Night

    func testANightAlwaysHasAName() {
        func saved(_ typed: String, was: String?) -> String {
            EditNightView.titleToSave(typed, was: was, date: "2026-12-19", username: "noah")
        }
        XCTAssertEqual(saved("  Smalls ", was: "Old"), "Smalls")
        XCTAssertEqual(saved("   ", was: "Karaoke"), "", "whitespace is not a name")
        XCTAssertEqual(saved("", was: ""), "", "no default name is generated")
        XCTAssertFalse(NightName.isNamed(saved("   ", was: "Karaoke")))
        XCTAssertEqual(saved("Noah's Saturday night", was: "Noah's Saturday night"), "Noah's Saturday night",
                       "an existing generated name stays until the person changes it")
    }

    // MARK: Places you've been

    func testAPastPlaceKeepsItsKind() throws {
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "A night", person: "", date: "2026-12-05", stopIds: ["s1"])
        db.items["s1"] = Venue(id: "s1", name: "The Standard", category: .drinks, eveningId: "n1", bucket: nil,
                               subtype: "Hotel", area: nil, price: nil)
        XCTAssertEqual(try XCTUnwrap(LogPastPlace.from(db).first).subtype, "Hotel")
    }

    // MARK: The profile

    private func night(_ id: String, _ title: String, _ date: String) -> StatNight {
        StatNight(id: "x:\(id)", nightId: id, title: title, person: "", date: date, day: statDay(date), score: nil, stops: [])
    }

    func testANightRenamedAndMovedIsCountedOnce() {
        let id = "0de00000-0000-4000-8000-0000000000a1"
        let merged = StatNight.merged(local: [night(id, "New name", "2026-12-20")],
                                      server: [night(id.uppercased(), "Old name", "2026-12-19")])
        XCTAssertEqual(merged.map(\.title), ["New name"])
        // An id made on the phone can be an older night's too.
        XCTAssertEqual(StatNight.merged(local: [night("id1", "New", "2026-12-20")],
                                        server: [night("id1", "Old", "2026-12-19")]).count, 2)
    }

    // MARK: The Hall of Fame swap

    private func store(_ days: [String], limit: Int) throws -> HallOfFameStore {
        let name = "hall-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        let s = HallOfFameStore(defaults: defaults)
        s.currentUser = { "0de00000-0000-4000-8000-0000000000a9" }
        s.fetch = { days.enumerated().map { HallOfFameMark(nightId: "n\($0.offset)", day: $0.element) } }
        s.write = { _, _ in .saved }
        s.limit = limit
        return s
    }

    /// A night whose date moved into a full year left it over the limit, and "Take out" did nothing.
    func testAYearOverTheLimitCanStillBeMadeRoomIn() async throws {
        let s = try store(["2026-01-01", "2026-02-01", "2026-03-01"], limit: 2)
        await s.load()
        XCTAssertFalse(s.takeOut("n0", toFit: "new", day: "2026-12-01"), "one more has to go: the list stays up")
        for _ in 0..<100 where HallOfFame.isMarked("n0", in: s.marks) { await Task.yield() }
        XCTAssertEqual(Set(s.marks.map(\.nightId)), ["n1", "n2"])
        let went = expectation(description: "in")
        XCTAssertTrue(s.takeOut("n1", toFit: "new", day: "2026-12-01") { if $0 { went.fulfill() } })
        await fulfillment(of: [went], timeout: 5)
        XCTAssertEqual(Set(s.marks.map(\.nightId)), ["n2", "new"])
    }

    // MARK: The week's plan

    func testAPlanPastMidnightHasRealTimes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("late-plan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LogDraftStore(folder: folder, ownerId: { "me" })
        let plan = NightPlan(start: WeekPlace(name: "Dante"), next: [WeekPlace(name: "Smalls"), WeekPlace(name: "Joe's Pizza")])
        let draft = WeekDraft(plan: plan, favorites: [:], weekday: "Saturday", dateLabel: "Sat, Dec 19", hour: 22, photos: [:])
        XCTAssertTrue(WeekDraftWriter.save(draft, date: "2026-12-19", store: store))
        let times = try XCTUnwrap(store.savedDraft()).stops.map(\.timeMinutes)
        XCTAssertEqual(times, [22 * 60, 23 * 60 + 15, 30], "12:30 AM, not 24:30")
    }

    // MARK: Linking friends' nights

    /// Answers once the test says so.
    private final class SlowNight: OverlapService, @unchecked Sendable {
        let onFetch: () -> Void
        init(onFetch: @escaping () -> Void) { self.onFetch = onFetch }
        func addStopToMyNight(sourceNightId: String, stopId: String) async throws -> AddedToNight { throw OverlapServiceError.missingFunction }
        func fetchSharedNight(nightId: String) async throws -> OverlapNight? { onFetch(); return OverlapDemo.diverging }
        func setStopPeople(nightId: String, stops: [StopPeopleWrite]) async throws {}
        func linkMyNight(nightId: String) async -> Int { 1 }
        func leaveSharedNight(nightId: String) async throws -> Int { 0 }
    }

    func testTheNextAccountNeverSeesTheLastOnesMoment() async throws {
        let session = TestSession.signedIn(OverlapDemo.me)
        defer { session.end() }
        let name = "moment-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { UserDefaults().removePersistentDomain(forName: name) }
        let model = AppModel()
        model.overlapService = SlowNight { session.signIn(OverlapDemo.sam) }
        await model.linkAndCelebrate(nightId: OverlapDemo.diverging.nightId, meId: OverlapDemo.me,
                                     seen: OverlapSeen(defaults: defaults), autoLink: true)
        XCTAssertNil(model.overlapMoment)
    }
}
