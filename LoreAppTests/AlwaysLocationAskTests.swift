import XCTest
import SwiftUI
import CoreLocation
@testable import LoreApp

/// BB-25: visit detection only delivers in the background with Always location, and the app only
/// ever asked for While Using, so the debrief's "Looks like you were at…" never came. Lore now
/// explains Always in a short sheet ("Let Lore notice your nights out") before iOS's Always
/// prompt: only while location is While Using, never once it's Always or denied, and after
/// "Not now" not again for 7 days, then at most once more.
@MainActor
final class AlwaysLocationAskTests: XCTestCase {

    private let suiteName = "AlwaysLocationAskTests"
    private var defaults: UserDefaults!
    private var fake: FakeVisitMonitor!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var uid: String? = "11111111-1111-4111-8111-111111111111"
    private var signedIn = true

    private var realVisits: VisitMonitoring!
    private var realIsSignedIn: (() -> Bool)!
    private var realUserId: (() -> String?)!
    private var realStore: AlwaysLocationAskStore!
    private var realNow: (() -> Date)!

    private let day: TimeInterval = 24 * 60 * 60
    private var location: LocationManager { LocationManager.shared }

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
        realVisits = location.visits
        realIsSignedIn = location.isSignedIn
        realUserId = location.currentUserId
        realStore = location.alwaysAskStore
        realNow = location.now

        fake = FakeVisitMonitor()
        fake.authorizationStatus = .authorizedWhenInUse
        location.visits = fake
        location.isSignedIn = { [unowned self] in signedIn }
        location.currentUserId = { [unowned self] in uid }
        location.alwaysAskStore = AlwaysLocationAskStore(defaults: defaults)
        location.now = { [unowned self] in clock }
    }

    override func tearDown() async throws {
        location.visits = realVisits
        location.isSignedIn = realIsSignedIn
        location.currentUserId = realUserId
        location.alwaysAskStore = realStore
        location.now = realNow
        location.refreshAlwaysAsk()
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    // MARK: The rule

    func testOnlyWhileUsingIsAsked() {
        XCTAssertTrue(AlwaysLocationAsk.shouldAsk(status: .authorizedWhenInUse, systemPromptShown: false,
                                                  notNows: [], now: clock))
        for status: CLAuthorizationStatus in [.authorizedAlways, .denied, .restricted, .notDetermined] {
            XCTAssertFalse(AlwaysLocationAsk.shouldAsk(status: status, systemPromptShown: false,
                                                       notNows: [], now: clock),
                           "status \(status.rawValue) never gets the Always ask")
        }
    }

    func testNotAskedOnceIOSHasShownItsPrompt() {
        XCTAssertFalse(AlwaysLocationAsk.shouldAsk(status: .authorizedWhenInUse, systemPromptShown: true,
                                                   notNows: [], now: clock))
    }

    func testNotNowWaitsSevenDaysThenAsksOnceMore() {
        let first = clock
        XCTAssertFalse(AlwaysLocationAsk.shouldAsk(status: .authorizedWhenInUse, systemPromptShown: false,
                                                   notNows: [first], now: first.addingTimeInterval(6 * day)))
        XCTAssertFalse(AlwaysLocationAsk.shouldAsk(status: .authorizedWhenInUse, systemPromptShown: false,
                                                   notNows: [first],
                                                   now: first.addingTimeInterval(7 * day - 1)))
        XCTAssertTrue(AlwaysLocationAsk.shouldAsk(status: .authorizedWhenInUse, systemPromptShown: false,
                                                  notNows: [first], now: first.addingTimeInterval(7 * day)))
        // A second "Not now" is the last: never again, however long it's been.
        let second = first.addingTimeInterval(8 * day)
        XCTAssertFalse(AlwaysLocationAsk.shouldAsk(status: .authorizedWhenInUse, systemPromptShown: false,
                                                   notNows: [first, second],
                                                   now: second.addingTimeInterval(365 * day)))
    }

    func testCalmMomentOnlyOnATabWithNothingOpen() {
        XCTAssertTrue(AlwaysLocationAsk.isCalmMoment(appActive: true, onboardingDone: true,
                                                     somethingPresented: false, atTabRoot: true))
        XCTAssertFalse(AlwaysLocationAsk.isCalmMoment(appActive: false, onboardingDone: true,
                                                      somethingPresented: false, atTabRoot: true),
                       "Not while iOS's own alert is up or Lore is in the background.")
        XCTAssertFalse(AlwaysLocationAsk.isCalmMoment(appActive: true, onboardingDone: false,
                                                      somethingPresented: false, atTabRoot: true),
                       "Not during onboarding.")
        XCTAssertFalse(AlwaysLocationAsk.isCalmMoment(appActive: true, onboardingDone: true,
                                                      somethingPresented: true, atTabRoot: true),
                       "Never on top of another sheet or cover.")
        XCTAssertFalse(AlwaysLocationAsk.isCalmMoment(appActive: true, onboardingDone: true,
                                                      somethingPresented: false, atTabRoot: false),
                       "Not on a pushed screen (Nights, Spots).")
    }

    // MARK: LocationManager with the fake

    func testWhileUsingGrantMakesTheAskDue() {
        fake.authorizationStatus = .notDetermined
        location.refreshAlwaysAsk()
        XCTAssertFalse(location.alwaysAskDue, "Not before When In Use is answered.")

        fake.authorizationStatus = .authorizedWhenInUse
        location.authorizationChanged(.authorizedWhenInUse)

        XCTAssertTrue(location.alwaysAskDue)
        XCTAssertEqual(fake.alwaysRequests, 0, "iOS's Always prompt waits for Continue.")
    }

    func testNextSessionStartMakesTheAskDue() {
        location.sessionDidStart()
        XCTAssertTrue(location.alwaysAskDue)
        XCTAssertEqual(fake.permissionRequests, 0, "While Using is already answered.")
    }

    func testAlwaysOrDeniedIsNeverAsked() {
        for status: CLAuthorizationStatus in [.authorizedAlways, .denied, .restricted] {
            fake.authorizationStatus = status
            location.authorizationChanged(status)
            location.sessionDidStart()
            XCTAssertFalse(location.alwaysAskDue, "status \(status.rawValue)")
        }
        XCTAssertEqual(fake.alwaysRequests, 0)
    }

    func testUpgradeElsewhereTakesTheAskAway() {
        location.authorizationChanged(.authorizedWhenInUse)
        XCTAssertTrue(location.alwaysAskDue)

        // Changed to Always in Settings while the ask was waiting.
        fake.authorizationStatus = .authorizedAlways
        location.authorizationChanged(.authorizedAlways)
        XCTAssertFalse(location.alwaysAskDue)
    }

    func testSignedOutIsNeverAsked() {
        signedIn = false
        location.authorizationChanged(.authorizedWhenInUse)
        XCTAssertFalse(location.alwaysAskDue)
    }

    func testContinueShowsIOSPromptOnceForThePhone() {
        location.refreshAlwaysAsk()
        XCTAssertTrue(location.alwaysAskDue)

        location.alwaysAskContinue()

        XCTAssertEqual(fake.alwaysRequests, 1)
        XCTAssertFalse(location.alwaysAskDue)
        XCTAssertTrue(AlwaysLocationAskStore(defaults: defaults).systemPromptShown)

        // They kept While Using. iOS won't show its prompt again, so neither does Lore,
        // not later and not for another account on this phone.
        clock = clock.addingTimeInterval(30 * day)
        location.sessionDidStart()
        XCTAssertFalse(location.alwaysAskDue)
        uid = "22222222-2222-4222-8222-222222222222"
        location.sessionDidStart()
        XCTAssertFalse(location.alwaysAskDue)
        XCTAssertEqual(fake.alwaysRequests, 1)
    }

    func testContinueDoesNothingIfPermissionChangedMeanwhile() {
        location.refreshAlwaysAsk()
        fake.authorizationStatus = .denied

        location.alwaysAskContinue()

        XCTAssertEqual(fake.alwaysRequests, 0)
        XCTAssertFalse(AlwaysLocationAskStore(defaults: defaults).systemPromptShown)
    }

    func testNotNowCooldownThenOneMoreAsk() {
        location.refreshAlwaysAsk()
        XCTAssertTrue(location.alwaysAskDue)

        location.alwaysAskNotNow()
        XCTAssertFalse(location.alwaysAskDue)

        clock = clock.addingTimeInterval(3 * day)
        location.sessionDidStart()
        XCTAssertFalse(location.alwaysAskDue, "Three days after Not now: still quiet.")

        clock = clock.addingTimeInterval(4 * day)
        location.sessionDidStart()
        XCTAssertTrue(location.alwaysAskDue, "Seven days after Not now: asked once more.")

        location.alwaysAskNotNow()
        clock = clock.addingTimeInterval(60 * day)
        location.sessionDidStart()
        location.authorizationChanged(.authorizedWhenInUse)
        XCTAssertFalse(location.alwaysAskDue, "After the second Not now, never again.")
        XCTAssertEqual(fake.alwaysRequests, 0, "Not now never shows iOS's prompt.")
    }

    func testNotNowIsPerAccount() {
        location.alwaysAskNotNow()
        location.refreshAlwaysAsk()
        XCTAssertFalse(location.alwaysAskDue)

        uid = "22222222-2222-4222-8222-222222222222"
        location.sessionDidStart()
        XCTAssertTrue(location.alwaysAskDue, "Another account on this phone hasn't said Not now.")
    }

    func testStopMonitoringAtLogOutClearsTheAsk() {
        location.refreshAlwaysAsk()
        XCTAssertTrue(location.alwaysAskDue)
        location.stopMonitoring()
        XCTAssertFalse(location.alwaysAskDue)
    }

    // MARK: The sheet

    func testCopy() {
        XCTAssertEqual(AlwaysLocationAskView.title, "Let Lore notice your nights out")
        XCTAssertEqual(AlwaysLocationAskView.bodyCopy,
                       "With location set to Always, Lore can spot the places you visit and offer to log them the next morning. It only looks for places you stop at and never tracks your route.")
        XCTAssertEqual(AlwaysLocationAskView.continueAction, "Continue")
        XCTAssertEqual(AlwaysLocationAskView.notNowAction, "Not now")
    }

    func testCopyScalesWithDynamicType() {
        let parts: [(String, Font)] = [(AlwaysLocationAskView.title, AlwaysLocationAskView.titleFont),
                                       (AlwaysLocationAskView.bodyCopy, AlwaysLocationAskView.bodyFont)]
        for (copy, font) in parts {
            let text = Text(copy).font(font).fixedSize(horizontal: false, vertical: true)
            let standard = XLLayoutProbe.fittingSize(text, width: 345, size: .large)
            let xl = XLLayoutProbe.fittingSize(text, width: 345, size: .accessibility3)
            XCTAssertGreaterThan(xl.height, standard.height * 1.5,
                                 "\"\(copy)\" should grow at XL text (\(standard.height) -> \(xl.height))")
        }
    }

    func testSheetSizes() {
        XCTAssertEqual(AlwaysLocationAskView.detents(at: .accessibility1), [.large],
                       "At accessibility sizes the sheet takes the whole screen.")
        XCTAssertEqual(AlwaysLocationAskView.detents(at: .accessibility5), [.large])
        XCTAssertTrue(AlwaysLocationAskView.detents(at: .large).contains(.fraction(0.6)))
        XCTAssertTrue(ScreenWithActions<EmptyView, EmptyView>.actionsScroll(at: .accessibility3),
                      "At XL the buttons follow the copy instead of covering it.")
    }

    /// Standard text: the copy and both buttons fit the 60% sheet without scrolling.
    func testFitsTheSheetAtStandardSize() {
        // 60% of the phone, less the home indicator.
        let sheetHeight = XLLayoutProbe.phone.height * 0.6 - 34
        let sheet = AlwaysLocationAskView(onContinue: {}, onNotNow: {})
            .frame(height: sheetHeight)
            .frame(maxHeight: .infinity, alignment: .top)
        guard let main = XLLayoutProbe.scrollViews(sheet, size: .large).first else {
            XCTFail("the sheet should draw its scroll view")
            return
        }
        XCTAssertLessThanOrEqual(main.contentHeight, main.frame.height + 1,
                                 "at standard text the sheet should fit without scrolling")
    }

    /// AX5: everything scrolls, and the copy is taller than the screen rather than squeezed.
    func testScrollsAtLargestText() {
        let sheet = AlwaysLocationAskView(onContinue: {}, onNotNow: {})
        guard let main = XLLayoutProbe.scrollViews(sheet, size: .accessibility5).first else {
            XCTFail("the sheet should draw its scroll view at AX5")
            return
        }
        XCTAssertGreaterThan(main.contentHeight, main.frame.height,
                             "AX5: the sheet's content should be taller than the screen, not squeezed into it")
    }
}
