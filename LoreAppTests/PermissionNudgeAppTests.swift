import XCTest
import SwiftUI
import CoreLocation
import LoreCore
@testable import LoreApp

/// The permission row on its screens and in Core Location. When it shows is LoreCore's
/// (PermissionNudgeTests). Fixture sources: nothing is asked of the phone.
@MainActor
final class PermissionNudgeAppTests: XCTestCase {
    private let suite = "PermissionNudgeAppTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func store(_ user: String? = "u1") -> PermissionNudgeStore {
        PermissionNudgeStore(defaults: defaults, userId: { user })
    }

    private func sources(location: NudgeLocationAccess) -> FixtureNightDraftSources {
        let from = FixtureNightDraftSources()
        from.locationAccess = location
        from.clock = AutoDraftShots.morning
        from.nudgeStore = store()
        return from
    }

    private func logScreen(_ from: FixtureNightDraftSources) -> some View {
        var flow = FlowState()
        flow.date = AutoDraftShots.nightDate
        return XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {},
                                                   photoSource: from, animatesIn: false, inSteps: false))
    }

    // MARK: New night out

    func testANightWithNothingInItsPhotosAsksForLocationOnce() throws {
        let from = sources(location: .notAsked)
        try ScreenElements.read(logScreen(from), once: {
            ScreenElements.button(PermissionNudgeCopy.locationButton, in: $0) != nil
        }) { elements in
            let labels = ScreenElements.labels(elements)
            let button = try XCTUnwrap(ScreenElements.button(PermissionNudgeCopy.locationButton, in: elements), "\(labels)")
            XCTAssertEqual(from.nudgeAsks, [], "it never asks by itself")
            XCTAssertTrue(button.accessibilityActivate())
            Until.spin { !from.nudgeAsks.isEmpty }
            XCTAssertEqual(from.nudgeAsks, [.location])
        }
        // iOS heard a no: the next look at the screen doesn't ask again.
        from.locationAccess = .denied
        try ScreenElements.read(logScreen(from)) { elements in
            XCTAssertNil(ScreenElements.button("Open Settings", in: elements))
        }
    }

    func testAfterANoItOpensSettingsAndClosingStaysClosed() throws {
        let from = sources(location: .denied)
        try ScreenElements.onScreen(logScreen(from)) { root in
            Until.spin { ScreenElements.button("Open Settings", in: ScreenElements.elements(in: root)) != nil }
            let elements = ScreenElements.elements(in: root)
            let settings = try XCTUnwrap(ScreenElements.button("Open Settings", in: elements))
            let close = try XCTUnwrap(ScreenElements.button(PermissionNudgeCopy.close, in: elements))
            XCTAssertTrue(settings.accessibilityActivate())
            XCTAssertEqual(from.settingsOpened, 1)
            XCTAssertEqual(from.nudgeAsks, [])
            XCTAssertTrue(close.accessibilityActivate())
            Until.spin { ScreenElements.button("Open Settings", in: ScreenElements.elements(in: root)) == nil }
        }
        try ScreenElements.read(logScreen(from)) { elements in
            XCTAssertNil(ScreenElements.button("Open Settings", in: elements))
            XCTAssertNotNil(ScreenElements.button("Add a place", in: elements), "the screen is otherwise as it was")
        }
    }

    // MARK: Added people

    func testAddingSomeoneOffersNotificationsByName() throws {
        let sam = SBFriend(id: "s", username: "sam.k", displayName: "Sam Park", avatarUrl: nil)
        let services = PermissionNudgeServices(answers: { PermissionNudgeAnswers(notifications: .notAsked) },
                                               ask: { _ in }, store: store())
        try ScreenElements.read(AddedPeopleNudge(people: [sam], services: services)) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains { $0.contains("Want to know when Sam tags you?") }, "\(labels)")
        }
        try ScreenElements.read(AddedPeopleNudge(people: [], services: services)) { elements in
            XCTAssertNil(ScreenElements.button(PermissionNudgeCopy.notificationsButton, in: elements))
        }
    }

    // MARK: The page about Always

    /// Its one button goes to iOS's prompts, there's no way past them (App Review 5.1.1(iv)), and it says no is fine.
    func testThePageSaysWhyAndGoesToIOSsPrompt() throws {
        var continued = 0
        try ScreenElements.read(AlwaysLocationPage(asksMotion: true, onContinue: { continued += 1 }),
                                height: XLLayoutProbe.phone.height) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains(PermissionNudgeCopy.alwaysPageDetail), "\(labels)")
            let go = try XCTUnwrap(ScreenElements.button(PermissionNudgeCopy.alwaysPageButton, in: elements))
            XCTAssertTrue(labels.contains(PermissionNudgeCopy.alwaysPageNext(asksMotion: true)), "\(labels)")
            XCTAssertTrue(go.accessibilityActivate())
            XCTAssertNil(ScreenElements.button(PermissionNudgeCopy.close, in: elements))
        }
        XCTAssertEqual(continued, 1)
    }

    /// Motion waits until iOS's location prompt is answered.
    func testMotionIsAskedAfterAlwaysIsAnswered() async {
        var order: [String] = []
        var checks = 0
        await AlwaysThenMotion.ask(always: { order.append("always") },
                                   isActive: { checks += 1; if checks == 3 { order.append("answered") }; return checks >= 3 },
                                   motion: { order.append("motion") }, step: 1_000)
        XCTAssertEqual(order, ["always", "answered", "motion"])
    }

    /// A row left unanswered is still an ask: the page about Always waits for another day.
    func testARowOnScreenHoldsThePageBack() throws {
        let whileUsing = NudgeLocationAccess.whileUsing(canAskAlways: true)
        func offers() -> Bool {
            PermissionNudgeRule.offersAlways(location: whileUsing, log: store().log, anotherMoment: false,
                                             now: AutoDraftShots.morning.addingTimeInterval(600))
        }
        XCTAssertTrue(offers())
        try ScreenElements.read(logScreen(sources(location: .notAsked))) { _ in }
        XCTAssertFalse(offers())
    }

    // MARK: Kept per account

    func testAnswersArePerAccountAndNotKeptSignedOut() {
        store("u1").finishOnboarding(at: AutoDraftShots.morning)
        XCTAssertNotEqual(store("u1").log, PermissionNudgeLog())
        XCTAssertEqual(store("u2").log, PermissionNudgeLog())
        store(nil).finishOnboarding()
        XCTAssertEqual(store(nil).log, PermissionNudgeLog())
    }

    // MARK: Core Location

    func testTheRowAsksWhileUsingThenAlwaysAndAlwaysOnlyOnce() {
        let location = LocationManager.shared
        let (realVisits, realSignedIn, realStore) = (location.visits, location.isSignedIn, location.alwaysAskStore)
        defer {
            location.visits = realVisits
            location.isSignedIn = realSignedIn
            location.alwaysAskStore = realStore
        }
        let fake = FakeVisitMonitor()
        location.visits = fake
        location.isSignedIn = { true }
        location.alwaysAskStore = AlwaysLocationAskStore(defaults: defaults)

        fake.authorizationStatus = .notDetermined
        XCTAssertEqual(location.nudgeAccess, .notAsked)
        location.askFromNudge()
        XCTAssertEqual(fake.permissionRequests, 1)
        XCTAssertEqual(fake.alwaysRequests, 0)

        fake.authorizationStatus = .authorizedWhenInUse
        XCTAssertEqual(location.nudgeAccess, .whileUsing(canAskAlways: true))
        location.authorizationChanged(.authorizedWhenInUse)
        XCTAssertEqual(fake.alwaysRequests, 1, "Always straight after")
        XCTAssertEqual(location.nudgeAccess, .whileUsing(canAskAlways: false))
        location.askFromNudge()
        XCTAssertEqual(fake.alwaysRequests, 1, "iOS shows it once")

        fake.authorizationStatus = .denied
        XCTAssertEqual(location.nudgeAccess, .denied)
        fake.authorizationStatus = .authorizedAlways
        XCTAssertEqual(location.nudgeAccess, .always)
    }

    /// While Using from before first run asked for Always: the row's button is the one ask left.
    func testAnOlderAccountOnWhileUsingIsAskedForAlwaysFromTheRow() {
        let location = LocationManager.shared
        let (realVisits, realSignedIn, realStore) = (location.visits, location.isSignedIn, location.alwaysAskStore)
        defer {
            location.visits = realVisits
            location.isSignedIn = realSignedIn
            location.alwaysAskStore = realStore
        }
        let fake = FakeVisitMonitor()
        fake.authorizationStatus = .authorizedWhenInUse
        location.visits = fake
        location.isSignedIn = { true }
        location.alwaysAskStore = AlwaysLocationAskStore(defaults: defaults)
        location.sessionDidStart()
        XCTAssertEqual(fake.alwaysRequests, 0, "nothing comes up by itself")
        location.askFromNudge()
        XCTAssertEqual(fake.alwaysRequests, 1)
    }

    // MARK: Motion

    /// Turned on from the row, motion is read again for the same draft.
    func testMotionTurnedOnReadsTheNightAgain() async {
        let from = FixtureNightDraftSources()
        from.motionAccess = .denied
        let draft = AutoDraftModel(nightDate: AutoDraftShots.nightDate, readyStops: AutoDraftShots.stops(), sources: from)
        await draft.permissionAnswered(.motion)
        XCTAssertEqual(draft.phase, .ready, "still off: the draft is left alone")
        XCTAssertEqual(from.backgroundPhotoReads, 0)
        await draft.nudges.ask(.motion)
        await draft.permissionAnswered(.motion)
        XCTAssertGreaterThan(from.backgroundPhotoReads, 0)
    }
}
