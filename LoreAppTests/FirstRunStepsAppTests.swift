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

    // MARK: Found nights: add them, take some off, or start fresh

    private func newStore() throws -> FoundNightsStore {
        let suite = "found-nights-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return FoundNightsStore(defaults: defaults, userId: { "u1" })
    }

    private func nights(_ count: Int, _ store: FoundNightsStore, offer: PastNightsOffer? = nil,
                        access: ImportAccess = .allowed, answer: ImportAccess = .allowed) -> FirstRunNightsModel {
        FirstRunNightsModel(photos: MadeUpNightPhotos(count: count, access: access, answer: answer), store: store,
                            now: { MadeUpNightPhotos.noon }, tick: 0, offer: offer)
    }

    func testOnlyTheNightsLeftOnTheListAreAdded() async throws {
        let store = try newStore()
        let m = nights(5, store)
        await m.find()
        XCTAssertEqual(m.nights.count, 5)
        let gone = m.nights[1].date
        m.remove(gone)
        m.remove(m.nights[2].date)
        m.undo()
        m.addNights()
        XCTAssertTrue(m.added)
        XCTAssertEqual(store.waiting(logged: []).dates, m.nights.map(\.date).filter { $0 != gone })
        XCTAssertEqual(store.offer(logged: []), PastNightsOffer.none, "one row for them, not two")

        let again = nights(5, store)
        await again.find()
        XCTAssertFalse(again.nights.contains { $0.date == gone }, "taken off stays off")
    }

    /// Regression (#412 review): a night taken off came back after Back to step 2 and another look.
    func testANightTakenOffStaysOffAfterBack() async throws {
        let store = try newStore()
        let m = nights(5, store)
        await m.find()
        let gone = m.nights[1].date
        m.remove(gone)
        m.wentBack()
        XCTAssertEqual(store.waiting(logged: []).dates, [], "none are added")
        XCTAssertEqual(store.offer(logged: []), PastNightsOffer.none, "nor set aside")

        let again = nights(5, store)
        await again.find()
        XCTAssertEqual(again.nights.map(\.date), m.nights.map(\.date).filter { $0 != gone })
    }

    func testStartFreshBeforeALookThenTakingOneFromTheProfile() async throws {
        let store = try newStore()
        let m = nights(4, store, access: .notAsked)
        m.startFresh()
        XCTAssertEqual(m.phase, .ask, "nothing asked for photos")
        XCTAssertEqual(store.waiting(logged: []).dates, [])
        XCTAssertEqual(store.offer(logged: []), .notLooked)

        let sheet = nights(4, store, offer: .notLooked, access: .notAsked)
        sheet.closed()
        XCTAssertEqual(store.offer(logged: []), .notLooked, "closed before a look: still there")
        await sheet.start()
        XCTAssertEqual(sheet.phase, .ask, "it says what a look does before iOS asks")
        await sheet.find()
        XCTAssertEqual(sheet.nights.count, 4)
        sheet.remove(sheet.nights[0].date)
        sheet.closed()
        XCTAssertEqual(store.offer(logged: []), .waiting(FoundNights(dates: sheet.nights.dropFirst().map(\.date))))
    }

    func testStartFreshAfterALookWaitsOnTheProfile() async throws {
        let store = try newStore()
        let m = nights(4, store)
        await m.find()
        let dates = m.nights.map(\.date)
        XCTAssertEqual(dates.count, 4)
        m.remove(dates[3])
        m.startFresh()
        XCTAssertEqual(store.waiting(logged: []).dates, [], "none are added")
        let offer = store.offer(logged: [dates[0]])
        XCTAssertEqual(offer, .waiting(FoundNights(dates: [dates[1], dates[2]])))

        let sheet = nights(4, store, offer: offer)
        XCTAssertFalse(sheet.canGoBack, "it closes instead")
        await sheet.start()
        XCTAssertEqual(sheet.phase, .found)
        XCTAssertEqual(sheet.list.kept, [dates[1], dates[2]])
        XCTAssertFalse(sheet.nights.contains { $0.stops.isEmpty }, "with their stops")
        sheet.addNights()
        sheet.closed()
        XCTAssertEqual(store.waiting(logged: []).dates, [dates[1], dates[2]])
        XCTAssertEqual(store.offer(logged: []), PastNightsOffer.none)
    }

    /// Photos turned off since: the nights still open, by their dates, and nothing asks.
    func testWaitingNightsOpenWithoutPhotos() async throws {
        let sheet = nights(4, try newStore(), offer: .waiting(FoundNights(dates: ["2026-12-12"])),
                           access: .denied, answer: .denied)
        await sheet.start()
        XCTAssertEqual(sheet.phase, .found)
        XCTAssertEqual(sheet.nights, [SuggestedNight(date: "2026-12-12", stops: [])])
    }

    func testANoToPhotosThenOnLeavesTheLookForLater() async throws {
        let store = try newStore()
        let m = nights(4, store, access: .denied, answer: .denied)
        XCTAssertEqual(m.phase, .ask, "starting fresh is still a choice")
        await m.find()
        XCTAssertEqual(m.phase, .refused)
        m.startFresh()
        XCTAssertEqual(store.offer(logged: []), .notLooked)
        store.change { $0.putAway() }
        XCTAssertEqual(store.offer(logged: []), PastNightsOffer.none)
    }

    func testTheAskOffersBothAndEachFoundNightCanBeTakenOff() throws {
        let m = nights(5, FoundNightsStore(userId: { nil }))
        let page = FirstRunNightsView(model: m, now: MadeUpNightPhotos.noon, onBack: {}, onDone: {})
        try ScreenElements.read(page) { elements in
            for title in [FirstRunCopy.nightsAction, FirstRunCopy.startFresh] {
                XCTAssertNotNil(ScreenElements.button(title, in: elements), "\(ScreenElements.labels(elements))")
            }
        }
        let looked = expectation(description: "looked")
        Task {
            await m.find()
            looked.fulfill()
        }
        wait(for: [looked], timeout: 10)
        let name = FoundNightName(date: try XCTUnwrap(m.nights.first).date)
        try ScreenElements.read(page) { elements in
            let labels = ScreenElements.labels(elements)
            let remove = try XCTUnwrap(ScreenElements.button(FirstRunCopy.removeLabel(name), in: elements), "\(labels)")
            XCTAssertGreaterThanOrEqual(remove.accessibilityFrame.height, 44)
            for title in ["See all 5", "Add 5 nights", FirstRunCopy.startFresh] {
                XCTAssertNotNil(ScreenElements.button(title, in: elements), "\(title): \(labels)")
            }
        }
    }
}

/// Three photos a night, over 40 minutes, at a made-up spot, every five days back from `noon`.
struct MadeUpNightPhotos: ImportPhotoReading {
    static let noon = Date(timeIntervalSince1970: 1_797_786_000)   // 2026-12-20, 12:00 in New York
    let count: Int
    var access = ImportAccess.allowed
    var answer = ImportAccess.allowed

    func requestAccess() async -> ImportAccess { answer }
    func photos(from start: Date, to end: Date) async -> [ImportPhoto] {
        (0..<count).flatMap { i -> [ImportPhoto] in
            // 10 PM, five days apart, each about a kilometer from the last: nowhere looks like home.
            let taken = Self.noon.addingTimeInterval(TimeInterval(10 * 3600 - (i + 1) * 5 * 86_400))
            return (0..<3).map { n in
                ImportPhoto(id: "made-up-\(i)-\(n)", takenAt: taken.addingTimeInterval(TimeInterval(n * 1200)),
                            latitude: 40.70 + Double(i) * 0.01, longitude: -73.99, accuracy: 10)
            }
        }
    }
}
