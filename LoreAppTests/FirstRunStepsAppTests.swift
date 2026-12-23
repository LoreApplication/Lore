import XCTest
import LoreCore
@testable import LoreApp

/// First run's steps 1 to 3 in the app: the username that fills itself in, and the photo scan
/// that keeps found nights on the phone. No network, and made-up photos.
@MainActor
final class FirstRunStepsAppTests: XCTestCase {
    private func model(taken: Set<String>) -> FirstRunHandleModel {
        FirstRunHandleModel(pause: 0) { !taken.contains($0) }
    }

    func testTheUsernameFillsInWithTheFirstFreeOne() async {
        let m = model(taken: ["maya"])
        m.nameChanged("Maya")
        XCTAssertFalse(m.state.canContinue, "not while it's checking")
        await m.settle()
        XCTAssertEqual(m.handle, "maya.nyc")
        XCTAssertEqual(m.state, .free(insteadOf: "maya"))
    }

    func testATypedUsernameIsLeftAlone() async {
        let m = model(taken: ["night"])
        m.typed("Night")
        await m.settle()
        XCTAssertEqual(m.state, .taken)
        XCTAssertFalse(m.suggestions.isEmpty)
        m.nameChanged("Maya")
        XCTAssertEqual(m.handle, "night", "the name no longer changes it")
        m.typed(m.suggestions[0])
        await m.settle()
        XCTAssertTrue(m.state.canContinue)
    }

    func testOfflineDoesNotStopSignUp() async {
        let m = FirstRunHandleModel(pause: 0) { _ in nil }
        m.nameChanged("Maya")
        await m.settle()
        XCTAssertEqual(m.state, .unknown)
        XCTAssertTrue(m.state.canContinue)
    }

    private struct Photos: ImportPhotoReading {
        var access: ImportAccess
        var answer: ImportAccess
        var found: [ImportPhoto] = []
        func requestAccess() async -> ImportAccess { answer }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] { found }
    }

    func testANoShowsWhatYouGoWithoutAndAYesLater() async {
        let store = FoundNightsStore(userId: { nil })
        let refused = FirstRunNightsModel(photos: Photos(access: .notAsked, answer: .denied), store: store, tick: 0)
        XCTAssertEqual(refused.phase, .ask)
        await refused.find()
        XCTAssertEqual(refused.phase, .refused)
        await refused.refresh()
        XCTAssertEqual(refused.phase, .refused, "nothing changed in Settings")

        let back = FirstRunNightsModel(photos: Photos(access: .allowed, answer: .allowed), store: store, tick: 0)
        await back.find()
        XCTAssertEqual(back.phase, .found)
        XCTAssertEqual(back.nights, [])
    }

    /// The friend's night someone came for survives iOS closing Lore, for a day.
    func testAFriendsNightIsKeptUntilItOpens() throws {
        let suite = "held-night-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var clock = Date(timeIntervalSince1970: 1_798_000_000)
        let held = HeldNight(defaults: defaults, now: { clock })
        XCTAssertNil(held.current())
        held.keep("night-1")
        XCTAssertEqual(held.current(), "night-1")
        clock += HeldNight.lasts + 1
        XCTAssertNil(held.current(), "a day later it's old news")
        held.keep("night-2")
        held.keep(nil)
        XCTAssertNil(held.current())
    }

    func testFoundNightsStayOnThePhoneUntilRanked() throws {
        let suite = "first-run-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FoundNightsStore(defaults: defaults, userId: { "u1" })
        store.save(FoundNights(dates: ["2026-12-12", "2026-12-05"]))
        XCTAssertEqual(store.waiting(logged: ["2026-12-12"]).dates, ["2026-12-05"])
        XCTAssertEqual(FoundNightsStore(defaults: defaults, userId: { "u2" }).waiting(logged: []).dates, [])
    }
}
