import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The Home Screen widget's file is one account's: it goes when that account leaves the phone, and
/// nothing late can write it back. (Deleting the account: LaunchPushDeleteAndCancelTests. Switching
/// accounts with a reset link: PasswordResetSessionTests.) A folder of the test's own stands in for the
/// App Group, so this needs no signing.
@MainActor
final class HomeWidgetAppTests: XCTestCase {
    private var session: TestSession!
    private var real: WidgetSnapshotStore!
    private var realVisits: VisitMonitoring!
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let other = "99999999-9999-4999-8999-9999999999f1"

    static func temporaryStore() throws -> WidgetSnapshotStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("HomeWidget-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return WidgetSnapshotStore(folder: folder)
    }

    override func setUp() async throws {
        session = .signedIn(uid, access: "old-access", refresh: "refresh-1", also: [SupabaseAPI.signOutUnfinishedKey])
        StubNetwork.start { _ in (500, "") }
        realVisits = LocationManager.shared.visits
        LocationManager.shared.visits = FakeVisitMonitor()
        real = HomeWidget.store
        HomeWidget.store = try Self.temporaryStore()
        HomeWidget.update(owner: uid) { $0 = .example }
        XCTAssertEqual(HomeWidget.store.read(), .example)
    }

    override func tearDown() async throws {
        if let folder = HomeWidget.store.folder { try? FileManager.default.removeItem(at: folder) }
        HomeWidget.store = real
        LocationManager.shared.visits = realVisits
        StubNetwork.stop()
        PlanPageRouter.shared.planId = nil
        session.end()
    }

    func testLogOutClearsTheWidgetAndAPlanItAskedFor() async {
        PlanPageRouter.shared.planId = uid
        await AuthModel().logOut()
        XCTAssertNil(HomeWidget.store.read())
        XCTAssertNil(PlanPageRouter.shared.planId)
        HomeWidget.update(owner: uid) { $0 = .example }
        XCTAssertNil(HomeWidget.store.read(), "a late change after log out writes nothing")
    }

    func testASignOutCutShortClearsItNextTime() {
        SupabaseAPI.shared.clearSession()
        UserDefaults.standard.set(true, forKey: SupabaseAPI.signOutUnfinishedKey)
        AuthModel().finishInterruptedSignOut()
        XCTAssertNil(HomeWidget.store.read())
    }

    func testOpeningSignedOutClearsIt() {
        HomeWidget.clearIfSignedOut()
        XCTAssertEqual(HomeWidget.store.read(), .example, "still signed in")
        SupabaseAPI.shared.clearSession()
        HomeWidget.clearIfSignedOut()
        XCTAssertNil(HomeWidget.store.read())
    }

    func testTheLastAccountCantWriteUnderTheNext() {
        HomeWidget.clear()
        session.signIn(other)
        HomeWidget.update(owner: uid) { $0 = .example }
        XCTAssertNil(HomeWidget.store.read())
        HomeWidget.update(owner: nil) { $0 = .example }
        XCTAssertNil(HomeWidget.store.read())
    }

    // MARK: Plans

    private func source(fails: Bool = false) -> WeekPlansSource {
        struct Offline: Error {}
        let start = Date().addingTimeInterval(3600), end = Date().addingTimeInterval(86_400)
        return WeekPlansSource(
            sent: { [SentPlan(id: "AAAAAAAA-0000-4000-8000-000000000001", ownerId: "me", title: "Saturday in the West Village",
                              startsAt: start, expiresAt: end, stops: ["Dante"], joiners: [])] },
            joined: {
                if fails { throw Offline() }
                return [JoinedPlan(id: "aaaaaaaa-0000-4000-8000-000000000002", title: "Dinner at Dante", startsAt: nil, expiresAt: end,
                                   stops: ["Dante"], ownerName: "Sam")]
            },
            remove: { _, _ in }, leave: { _ in }, cancel: { _ in })
    }

    /// Before the plans are read an empty list means "not known", and must not take a plan off the widget.
    func testPlansGoToTheWidgetOnlyOnceRead() async {
        let plans = WeekPlans(source: source())
        XCTAssertNil(plans.forWidget)
        await plans.refresh()
        XCTAssertEqual(plans.forWidget?.map(\.title), ["Saturday in the West Village"])
        _ = await plans.cancel(planId: "AAAAAAAA-0000-4000-8000-000000000001")
        XCTAssertEqual(plans.forWidget, [])
        plans.clear()
        XCTAssertNil(plans.forWidget)

        let half = WeekPlans(source: source(fails: true))
        await half.refresh()
        XCTAssertNil(half.forWidget)
    }

    func testATapFindsAPlanYouSentOrJoined() async {
        let plans = WeekPlans(source: source())
        await plans.refresh()
        XCTAssertEqual(plans.open("aaaaaaaa-0000-4000-8000-000000000001"), .sent("AAAAAAAA-0000-4000-8000-000000000001"))
        XCTAssertEqual(plans.open("aaaaaaaa-0000-4000-8000-000000000002"), .joined("aaaaaaaa-0000-4000-8000-000000000002"))
        XCTAssertNil(plans.open("aaaaaaaa-0000-4000-8000-000000000003"))
    }

    // MARK: The picture

    func testBothSizesDrawAtEveryTextSize() throws {
        let night = WidgetContent.night(try XCTUnwrap(WidgetSnapshot.example.nights.first))
        for content in [night, .quiet] {
            for size in [DynamicTypeSize.large, .accessibility5] {
                for (wide, width) in [(false, CGFloat(126)), (true, CGFloat(306))] {
                    let view = HomeWidgetView(content: content, now: Date(), wide: wide).dynamicTypeSize(size)
                        .frame(width: width, height: 126)
                    let image = ImageRenderer(content: view.background(HomeWidgetSky(content: content))).uiImage
                    XCTAssertEqual(image?.size, CGSize(width: width, height: 126), "\(size)")
                }
            }
        }
    }
}
