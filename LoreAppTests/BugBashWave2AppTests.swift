import XCTest
import LoreCore
@testable import LoreApp

/// December 23 bug bash, wave 2: first run, the morning draft and a deleted night.
@MainActor
final class BugBashWave2AppTests: XCTestCase {

    // MARK: First run's steps 4 to 6

    /// They were only in memory: Lore closed during first run never showed them again.
    func testPermissionStepsLeftAreKeptPerAccount() {
        let ann = "0de00000-0000-4000-8000-0000000000d1", bo = "0de00000-0000-4000-8000-0000000000d2"
        let keys = [ann, bo].map { "onboardingPermissionStepsLeft.\($0)" }
        let session = TestSession.signedIn(ann, also: keys)
        defer { session.end() }

        XCTAssertFalse(Onboarding.permissionStepsLeft, "an account from before this never gets them again")
        Onboarding.permissionStepsLeft = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: keys[0]), "on disk, for the next launch")
        session.signIn(bo)
        XCTAssertFalse(Onboarding.permissionStepsLeft, "someone else's first run is their own")
        session.signIn(ann)
        XCTAssertTrue(Onboarding.permissionStepsLeft)
        Onboarding.permissionStepsLeft = false
        XCTAssertFalse(Onboarding.permissionStepsLeft)
    }

    // MARK: The draft on screen

    private let night = "2026-12-12"

    private func reviewStop(_ id: String, sure: Bool) -> AutoDraftModel.ReviewStop {
        AutoDraftModel.ReviewStop(id: id, name: "Le Bain", category: .club, area: nil, latitude: 40.741, longitude: -74.008,
                                  arrival: Date(timeIntervalSince1970: 1_797_130_800),
                                  departure: Date(timeIntervalSince1970: 1_797_138_000),
                                  fromVisit: true, photoIds: [], isSure: sure)
    }

    private func draft(_ stops: [AutoDraftModel.ReviewStop]) -> AutoDraftModel {
        AutoDraftModel(nightDate: night, readyStops: stops, sources: FixtureNightDraftSources())
    }

    func testTheDraftOnScreenKeepsItsAnswers() {
        let open = draft([reviewStop("a", sure: true), reviewStop("b", sure: false)])
        XCTAssertTrue(open.staysOnScreen(asking: night), "the same night: nothing to replace")
        XCTAssertFalse(open.staysOnScreen(asking: "2026-12-13"), "another night, nothing answered")
        open.answer("b", wasThere: true)
        XCTAssertTrue(open.staysOnScreen(asking: "2026-12-13"), "an answer would be lost")

        let trimmed = draft([reviewStop("a", sure: true), reviewStop("b", sure: true)])
        trimmed.remove("a")
        XCTAssertTrue(trimmed.staysOnScreen(asking: "2026-12-13"), "so would a stop taken off")
        XCTAssertFalse(draft([]).staysOnScreen(asking: night), "a draft with nothing to offer can be made again")
    }

    /// The phone has moved on to another time zone by morning; the draft still reads as the night did.
    func testTheDraftKeepsTheNightsOwnTimeZone() async {
        var la = Calendar(identifier: .gregorian)
        la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var tokyo = la
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        func at(_ day: Int, _ hour: Int) -> Date {
            la.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
        }
        let visit = DraftVisit(arrival: at(12, 22), departure: at(13, 1), latitude: 40.741, longitude: -74.008,
                               timeZoneId: "America/Los_Angeles")
        let sources = FixtureNightDraftSources(visits: [visit], places: [
            DraftPlaceCandidate(name: "Le Bain", category: .club, latitude: 40.741, longitude: -74.008)
        ])
        let morning = at(13, 10)
        XCTAssertTrue(AutoDraftModel.hasMaterial(nightDate: night, sources: sources, calendar: tokyo, now: morning))
        let model = AutoDraftModel(nightDate: night, sources: sources, calendar: tokyo, now: { morning })
        await model.build()
        let flow = await model.makeFlow()
        XCTAssertEqual(flow?.stops.map(\.timeMinutes), [22 * 60])
    }

    // MARK: Hall of Fame and a deleted night

    private final class DeleteServer: NightExitServer {
        func deleteNight(id: String) async throws { throw URLError(.notConnectedToInternet) }
        func removeDeletedNightFiles() async {}
        func deleteNightLater(id: String) {}
        func leaveNight(id: String) async throws {}
        func rejoinNight(id: String) async throws -> Bool { false }
        func leftNights() async throws -> [LeftNightRow] { [] }
    }

    func testADeletedNightGivesItsHallOfFameSpotBack() async {
        let suite = "BugBashWave2AppTests"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let user = "0de00000-0000-4000-8000-0000000000d3"
        let gone = "0de00000-0000-4000-8000-0000000000e1", next = "0de00000-0000-4000-8000-0000000000e2"
        let store = HallOfFameStore(defaults: UserDefaults(suiteName: suite)!)
        var writes: [String] = []
        store.currentUser = { user }
        store.limit = 1
        store.write = { id, _ in writes.append(id); return .notOnServer }   // never saved
        _ = await store.mark(nightId: gone, day: "2026-12-18")
        let full = await store.mark(nightId: next, day: "2026-12-19")
        XCTAssertFalse(full, "the year is full")

        store.forget(nightId: gone.uppercased())
        XCTAssertTrue(store.marks.isEmpty)
        let marked = await store.mark(nightId: next, day: "2026-12-19")
        XCTAssertTrue(marked, "the spot is free again")

        // Nothing about the deleted night is waiting to be sent after a relaunch.
        writes = []
        let relaunched = HallOfFameStore(defaults: UserDefaults(suiteName: suite)!)
        relaunched.currentUser = { user }
        relaunched.fetch = { nil }
        relaunched.write = { id, _ in writes.append(id); return .notOnServer }
        await relaunched.load()
        XCTAssertEqual(writes, [next])
    }

    func testDeletingANightDropsItsMark() async {
        let suite = "BugBashWave2AppTests.delete"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = HallOfFameStore(defaults: UserDefaults(suiteName: suite)!)
        store.currentUser = { "0de00000-0000-4000-8000-0000000000d3" }
        store.write = { _, _ in .notOnServer }
        let id = "id2001"   // only ever on this phone
        _ = await store.mark(nightId: id, day: "2026-12-18")
        XCTAssertTrue(store.isMarked(id))

        let m = AppModel()
        m.db.evenings[id] = Evening(id: id, title: "Night", person: "", date: "2026-12-18", stopIds: [])
        m.nightExitServer = DeleteServer()
        m.hallOfFame = store
        let failure = await m.deleteNight(id)
        XCTAssertNil(failure)
        XCTAssertFalse(store.isMarked(id))
    }

    // MARK: The greeting

    func testTheGreetingFollowsTheHour() {
        XCTAssertEqual(MorningDebriefView.greetingLabel(name: "maya_f", evening: true), "Good evening, maya_f")
        XCTAssertEqual(MorningDebriefView.greetingLabel(name: "", evening: true), "Good evening")
        XCTAssertEqual(MorningDebriefView.greetingLabel(name: ""), "Good morning")
    }

    /// The screenshots of the draft said "Good evening" when the run was after 5 PM.
    @MainActor
    func testTheDraftScreenshotsAreAlwaysInTheMorning() {
        XCTAssertFalse(AutoDraftShotScreen.debrief(AutoDraftShots.draft(), auth: AuthModel()).isEvening)
        let evening = AutoDraftShots.morning.addingTimeInterval(9 * 3600)   // 6 PM
        let debrief = MorningDebriefView(model: AppModel(), auth: AuthModel(), isPresented: .constant(true),
                                         onEditNight: { _ in }, onStartNight: {}, now: { evening })
        XCTAssertTrue(debrief.isEvening, "the app still goes by the hour")
    }

    // MARK: Weekly streak where the clocks change at midnight

    func testTheStreakSurvivesAWeekThatStartsAtOneAM() {
        var chile = Calendar(identifier: .gregorian)
        chile.timeZone = TimeZone(identifier: "America/Santiago")!
        chile.firstWeekday = 1
        let days = ["2026-08-29", "2026-09-04", "2026-09-09", "2026-09-18"]
            .compactMap { storedDayDate($0, timeZone: chile.timeZone) }
        let r = NightStats.weekStreaks(days: days, now: days[3].addingTimeInterval(12 * 3600), calendar: chile)
        XCTAssertEqual(r?.current, 4)
        XCTAssertEqual(r?.longest, 4)
    }

    // MARK: Place search

    private final class FakeCompleter: PlaceCompleting { var queryFragment = "" }

    private func suggestion(_ name: String) -> PlaceResult {
        PlaceResult(name: name, category: .other, tag: nil, area: nil, price: nil, completion: nil)
    }

    func testAnAnswerForEarlierTextIsNotCurrent() {
        let searcher = VenueSearcher(completer: FakeCompleter())
        searcher.update(query: "Dante")
        XCTAssertTrue(searcher.isCurrent("Dante"))
        searcher.update(query: "Pacha")
        XCTAssertFalse(searcher.isCurrent("Dante"), "it was on its way when the text changed")
        XCTAssertTrue(searcher.isCurrent("Pacha"))
        searcher.update(query: "")
        XCTAssertFalse(searcher.isCurrent(""), "a cleared field takes no answer")
    }

    func testOtherTextDropsTheLastPlaces() {
        let searcher = VenueSearcher(completer: FakeCompleter())
        searcher.update(query: "Dante")
        searcher.showSuggestions([suggestion("Dante")])
        searcher.update(query: "Dante N")
        XCTAssertEqual(searcher.results.map(\.name), ["Dante"], "typed further: they stay until the next answer")
        searcher.update(query: "Pacha")
        XCTAssertTrue(searcher.results.isEmpty, "nothing here is about Pacha")
        XCTAssertTrue(searcher.isSearching)
    }

    // MARK: An invite waiting to be claimed

    private let token = "0123456789abcdef0123456789abcdef"

    func testAnInviteOpenedSignedOutGoesToTheFirstAccountThatTries() async {
        let suite = "BugBashWave2AppTests.claim"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = PendingClaimStore(defaults: UserDefaults(suiteName: suite)!)
        store.save(token, openedBy: nil)
        XCTAssertTrue(store.waitsForNextSignIn)
        // Bo signs up offline: the try fails and the invite is kept, for Bo.
        let kept = await NightClaimRunner.run(store: store, account: "bo") { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(kept, .keptForLater)
        XCTAssertFalse(store.waitsForNextSignIn)
        var asked = false
        let other = await NightClaimRunner.run(store: store, account: "ann") { _ in asked = true; return .claimed(nightTitle: "Friday") }
        XCTAssertEqual(other, .nothing)
        XCTAssertFalse(asked, "never claimed by another account")
        let mine = await NightClaimRunner.run(store: store, account: "BO") { _ in .claimed(nightTitle: "Friday") }
        XCTAssertEqual(mine, .claimed(notice: "You were added to Friday"))
        XCTAssertNil(store.current())
    }

    /// An earlier account's id was still on the phone (a restored backup). Its data is cleared for the
    /// next person, but the invite that person had just opened went with it.
    func testClearingAnEarlierAccountKeepsTheNewInvite() {
        let ann = "0de00000-0000-4000-8000-0000000000d1"
        let session = TestSession.signedIn(ann, also: [PendingClaimStore.tokenKey, PendingClaimStore.savedKey,
                                                       PendingClaimStore.accountKey, SupabaseAPI.signOutUnfinishedKey])
        defer { session.end() }
        let store = PendingClaimStore()
        SupabaseAPI.shared.clearSession()
        store.save(token)
        UserDefaults.standard.set(true, forKey: SupabaseAPI.signOutUnfinishedKey)
        AuthModel().finishInterruptedSignOut()
        XCTAssertEqual(store.current(), token, "opened after Ann was signed out: it is the next person's")

        // One Ann opened, signed in, goes with the rest of what Ann left.
        store.save(token, openedBy: ann)
        UserDefaults.standard.set(true, forKey: SupabaseAPI.signOutUnfinishedKey)
        AuthModel().finishInterruptedSignOut()
        XCTAssertNil(store.current())
    }
}
