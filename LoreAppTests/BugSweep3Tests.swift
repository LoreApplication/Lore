import SwiftUI
import UIKit
import XCTest
import LoreCore
@testable import LoreApp

/// December 23, sweep 3: the feed's week cards, Activity, follow requests, profiles and tap targets.
@MainActor
final class BugSweep3Tests: XCTestCase {

    private final class Cell<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    private let me = "5eed0000-0000-4000-8000-000000000001"
    private let nia = "5eed0000-0000-4000-8000-000000000002"
    private var session: TestSession!

    override func setUp() async throws { session = .signedIn(me) }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func night(_ id: String, date: String) -> SBNight {
        SBNight(id: id, userId: me, title: "Smalls", person: "", date: date, score: 9,
                createdAt: "2026-12-13T01:00:00Z", stops: [])
    }

    /// Gives the main actor turns until `done`, or it's time to give up.
    private func settle(until done: () -> Bool) async { await Until.eventually(done) }

    // MARK: Your own nights on the week cards

    func testYourOwnNightsAreReadAgainAndAFailureKeepsThem() async {
        let own = WeekOwnNights()
        let answer = Cell<[SBNight]?>([])
        own.fetch = {
            guard let rows = answer.value else { throw URLError(.notConnectedToInternet) }
            return rows
        }
        own.details = { $0 }
        let monday = at(2026, 12, 14, 12)
        await own.refresh(now: monday, calendar: calendar)
        XCTAssertTrue(own.loaded)
        XCTAssertTrue(own.posts.isEmpty)

        answer.value = [night("a", date: "2026-12-12")]
        await own.refresh(now: monday, calendar: calendar)
        XCTAssertEqual(own.posts.map(\.id), ["a"], "the night added since counts")

        answer.value = nil
        await own.refresh(now: monday, calendar: calendar)
        XCTAssertEqual(own.posts.map(\.id), ["a"], "offline keeps them")

        answer.value = []
        await own.refresh(now: monday, calendar: calendar)
        XCTAssertTrue(own.posts.isEmpty, "a deleted night goes")
    }

    /// Coming back to the feed asks again only when something may be different.
    func testComingBackReadsYourNightsAgainOnlyWhenNeeded() async throws {
        StubNetwork.start { _ in (200, "[]") }
        let own = WeekOwnNights()
        let asked = Cell(0), fails = Cell(false)
        own.fetch = {
            asked.value += 1
            if fails.value { throw URLError(.notConnectedToInternet) }
            return []
        }
        own.details = { $0 }
        let monday = at(2026, 12, 14, 12)
        func comeBack(after minutes: Double) async {
            await own.refreshIfNeeded(now: monday.addingTimeInterval(minutes * 60), calendar: calendar)
        }
        await comeBack(after: 0)
        await comeBack(after: 9)
        XCTAssertEqual(asked.value, 1)
        await own.refresh(now: monday.addingTimeInterval(9 * 60), calendar: calendar)
        XCTAssertEqual(asked.value, 2, "pulled to refresh")
        // A night changed on this phone.
        let id = "5eed0000-0000-4000-8000-0000000000a1"
        try await SupabaseAPI.shared.updateNight(id: id, title: "New", person: "", date: "2026-12-12")
        await comeBack(after: 9.5)
        XCTAssertEqual(asked.value, 3)
        await comeBack(after: 20)
        XCTAssertEqual(asked.value, 4, "ten minutes old")
        fails.value = true
        await comeBack(after: 31)
        await comeBack(after: 32)
        XCTAssertEqual(asked.value, 6, "one that failed is asked for again")
    }

    func testOnlyNightsAWeekCardCanShowAskForDetails() async {
        let own = WeekOwnNights()
        let rows = [night("yearAgo", date: "2025-12-14"), night("weekend", date: "2026-12-12"),
                    night("other", date: "2026-10-02")]
        own.fetch = { rows }
        let asked = Cell<[String]>([])
        own.details = { nights in
            asked.value = nights.map(\.id)
            return nights.map { n in
                var n = n
                n.users = SBProfileSlim(username: "tester", avatarUrl: nil)
                return n
            }
        }
        await own.refresh(now: at(2026, 12, 14, 12), calendar: calendar)
        XCTAssertEqual(asked.value, ["yearAgo", "weekend"])
        XCTAssertEqual(own.posts.map(\.id), ["yearAgo", "weekend", "other"], "all of them count for the rank")
        XCTAssertEqual(own.posts.first?.who, "tester", "it was \"someone\"")

        let thursday = at(2026, 12, 17, 12)
        XCTAssertFalse(WeekOwnNights.isShown("2026-12-12", now: thursday, calendar: calendar), "the recap is over")
        XCTAssertFalse(WeekOwnNights.isShown("2026-12-17", now: thursday, calendar: calendar), "today isn't a memory")
    }

    func testYourNightsGetTheirPhotosAndYourName() async {
        let id = "5eed0000-0000-4000-8000-0000000000a1", uid = me
        StubNetwork.start { rq in
            guard rq.url?.path == "/rest/v1/public_profiles" else { return (200, "[]") }
            return (200, #"[{"id":"\#(uid)","username":"tester"}]"#)
        }
        let full = await SupabaseAPI.shared.withCardDetails([night(id, date: "2025-12-14")])
        XCTAssertEqual(full.first?.users?.username, "tester")
        let photos = StubNetwork.requests.first { $0.path == "/rest/v1/night_photos" }
        XCTAssertEqual(photos?.query["night_id"], "in.(\(id))")
    }

    // MARK: The nights sheet's words

    func testTheNightsSheetSaysWhoseNightsAndWhen() {
        let now = at(2026, 12, 14, 12)
        func words(_ night: String, _ nights: [(date: String?, mine: Bool)]) -> LastNightSheet.Words {
            LastNightSheet.words(nightDate: night, nights: nights, now: now, calendar: calendar)
        }
        let memory = words("2025-12-14", [(date: "2025-12-14", mine: true)])
        XCTAssertEqual(memory.title, "Your night")
        XCTAssertFalse(memory.line.contains("people you follow"))
        XCTAssertFalse(memory.offersLog, "that night is logged already")

        let lastNight = words("2026-12-13", [(date: "2026-12-13", mine: false), (date: nil, mine: false)])
        XCTAssertEqual(lastNight.title, "Last night")
        XCTAssertTrue(lastNight.line.hasSuffix("2 nights from people you follow"))
        XCTAssertTrue(lastNight.offersLog)

        let weekend = words("2026-12-11", [(date: "2026-12-11", mine: false), (date: "2026-12-12", mine: true)])
        XCTAssertEqual(weekend.title, "The weekend")
        XCTAssertFalse(weekend.line.contains("people you follow"), "one of them is yours")
        XCTAssertFalse(weekend.offersLog)
        XCTAssertEqual(words("2026-12-07", [(date: "2026-12-09", mine: false), (date: "2026-12-12", mine: true)]).title, "The week")
    }

    // MARK: Hall of Fame offline

    /// An empty answer took the line off cards that were showing it.
    func testHallOfFameOfflineIsNoAnswer() async {
        let id = "5eed0000-0000-4000-8000-0000000000a1"
        StubNetwork.start { _ in (500, "") }
        let flags = await SupabaseAPI.shared.fetchHallOfFameFlags(nightIds: [id])
        let people = await SupabaseAPI.shared.fetchHallOfFamePeople(nightIds: [id])
        XCTAssertNil(flags)
        XCTAssertNil(people)

        StubNetwork.stop()
        StubNetwork.start { _ in (200, "[]") }
        let none = await SupabaseAPI.shared.fetchHallOfFameFlags(nightIds: [id])
        XCTAssertEqual(none, [], "the server's \"none\" still counts")
    }

    // MARK: Activity

    private func event(_ id: String, _ at: TimeInterval) -> ActivityEvent {
        ActivityEvent(id: id, kind: .like, createdAt: Date(timeIntervalSinceReferenceDate: at), actorId: nia,
                      actorUsername: "nia", nightId: "n1", nightTitle: "Smalls")
    }

    /// A comment that finished sending after Done opened the comments again.
    func testClosedCommentsStayClosed() {
        let post = night("a", date: "2026-12-12").toFeedPost()
        let open = Cell<FeedPost?>(post)
        let shown = ActivityView.openPost(Binding(get: { open.value }, set: { open.value = $0 }), post)
        shown.wrappedValue.comments = 3
        XCTAssertEqual(open.value?.comments, 3)
        open.value = nil
        shown.wrappedValue.comments = 4
        XCTAssertNil(open.value)
    }

    func testARefreshWhileActivityIsOpenIsSeen() async {
        let key = "activity.lastSeen.\(me)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        let model = ActivityModel()
        let page = Cell(ActivityPage(events: [event("a", 900)], serverCount: 1))
        model.fetch = { _ in page.value }
        await model.refresh()
        XCTAssertTrue(model.hasUnread, "not looked at yet")

        model.isOnScreen = true
        page.value = ActivityPage(events: [event("b", 950), event("a", 900)], serverCount: 2)
        await model.refresh()
        XCTAssertFalse(model.hasUnread, "it landed in front of you")
    }

    func testLoadingMoreWaitsForTheFirstPage() async {
        let key = "activity.lastSeen.\(me)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let model = ActivityModel()
        let full = ActivityInbox.pageSize
        let first = ActivityPage(events: [event("a", 900)], serverCount: full,
                                 oldest: Date(timeIntervalSinceReferenceDate: 800))
        let second = ActivityPage(events: [event("b", 600)], serverCount: 1)
        model.fetch = { before in
            if before == nil { try await Task.sleep(nanoseconds: 100_000_000) }
            return before == nil ? first : second
        }
        await model.refresh()
        let again = Task { await model.refresh() }
        await settle { model.loading }
        await model.loadMore()
        await again.value
        XCTAssertEqual(model.events.map(\.id), ["a", "b"], "it was turned away while the first page was out")
    }

    // MARK: Follow requests

    func testABlockHasTheRequestsReadAgain() async throws {
        StubNetwork.start { _ in (200, "[]") }
        let told = expectation(forNotification: SupabaseAPI.followRequestsChanged, object: nil)
        try await BlockList.shared.block(nia)
        await fulfillment(of: [told], timeout: 20)
        try await BlockList.shared.unblock(nia)
    }

    func testTheGearsDotFollowsAnAnswerGivenInActivity() async {
        let privacy = AccountPrivacyModel()
        let waiting = Cell(1)
        privacy.fetchIncomingCount = { waiting.value }
        await privacy.refreshRequests()
        XCTAssertEqual(privacy.incomingCount, 1)
        privacy.watchRequests()
        waiting.value = 0
        NotificationCenter.default.post(name: SupabaseAPI.followRequestsChanged, object: nil)
        await settle { privacy.incomingCount == 0 }
        XCTAssertEqual(privacy.incomingCount, 0)
    }

    func testThePlanetsDotFollowsAnAnswerGivenInActivity() async throws {
        let count = Cell(1)
        let view = Text("Lore").modifier(FollowRequestRecount(
            count: Binding(get: { count.value }, set: { count.value = $0 }), fetch: { 0 }))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        window.layoutIfNeeded()
        // The view hears it once SwiftUI has it on screen, and nothing says when that is: told before then, it's
        // told again.
        for _ in 0..<40 where count.value != 0 {
            NotificationCenter.default.post(name: SupabaseAPI.followRequestsChanged, object: nil)
            await Until.eventually(limit: 0.5) { count.value == 0 }
        }
        XCTAssertEqual(count.value, 0)
    }

    // MARK: The pinned header

    func testThePinnedHeaderWearsYourColorAndNameFont() throws {
        func drawn(_ font: NameFontChoice, _ accent: ProfileAccent) throws -> Data {
            let info = ProfileHeaderPinInfo(name: "Maya", initial: "M", photoURL: nil, stats: [],
                                            nameFont: font, accent: accent)
            let renderer = ImageRenderer(content: ProfileHeaderPinned(info: info, progress: 1, onTop: {})
                .frame(width: 393).environment(\.colorScheme, .light))
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        let plain = try drawn(.standard, .standard)
        XCTAssertNotEqual(plain, try drawn(.standard, .lagoon), "the header color")
        let other = try XCTUnwrap(NameFontChoice.allCases.first { $0 != .standard })
        XCTAssertNotEqual(plain, try drawn(other, .standard), "the name font")
    }

    // MARK: Edit profile

    func testANameOfOnlySpacesIsNoName() async throws {
        let uid = me
        StubNetwork.start { rq in
            guard rq.url?.path == "/rest/v1/users" else { return (500, "") }
            guard rq.httpMethod == "PATCH" else {
                return (200, #"[{"id":"\#(uid)","username":"tester","display_name":"Maya","bio":null,"taste_tags":[]}]"#)
            }
            return (204, "")
        }
        let profile = ProfileModel()
        await profile.load()
        profile.displayName = "   "
        profile.bio = " Late sets \n"
        let problem = await profile.save()
        XCTAssertNil(problem)
        let sent = try XCTUnwrap(StubNetwork.requests.last { $0.method == "PATCH" }?.json as? [String: Any])
        XCTAssertTrue(sent["display_name"] is NSNull, "your username shows instead")
        XCTAssertEqual(sent["bio"] as? String, "Late sets")
        XCTAssertEqual(profile.displayName, "")
    }

    // MARK: The Follow pill

    /// Its ink sat on the crimson accent, about 3.3:1.
    func testTheFollowPillsInkReadsOnItsFill() throws {
        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(content: FollowPill(state: .none, action: {}).environment(\.colorScheme, scheme))
            let image = try XCTUnwrap(renderer.uiImage?.cgImage)
            // Inside the capsule, left of the word: the pill has 14 pt of padding.
            let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: -8, y: -CGFloat(image.height) / 2,
                                           width: CGFloat(image.width), height: CGFloat(image.height)))
            let data = try XCTUnwrap(context.data)
            let pixel = (0..<4).map { data.load(fromByteOffset: $0, as: UInt8.self) }
            XCTAssertEqual(pixel[3], 255, "on the pill")
            let fill = (red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(RequestPill.foreground(filled: true))
                .resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
                .getRed(&r, green: &g, blue: &b, alpha: &a)
            XCTAssertGreaterThanOrEqual(Contrast.ratio((red: Double(r), green: Double(g), blue: Double(b)), fill), 4.5)
        }
    }

    // MARK: 44 pt to tap

    func testTheMenuBesideACommentIsFullSize() {
        let host = UIHostingController(rootView: ModerationMenu(target: .user(id: nia, name: "nia"), circled: false))
        let size = host.sizeThatFits(in: CGSize(width: 393, height: 800))
        XCTAssertGreaterThanOrEqual(size.width, 44)
        XCTAssertGreaterThanOrEqual(size.height, 44)
    }

    func testClearingASearchIsFullSize() throws {
        func check(_ label: String, _ fixture: PeopleSearchFixture) throws {
            try ScreenElements.read(PeopleSearchView(onClose: {}, fixture: fixture)) { elements in
                let button = try XCTUnwrap(ScreenElements.button(label, in: elements),
                                           "labels: \(ScreenElements.labels(elements))")
                XCTAssertGreaterThanOrEqual(button.accessibilityFrame.width, 44 - 0.01, label)
                XCTAssertGreaterThanOrEqual(button.accessibilityFrame.height, 44 - 0.01, label)
            }
        }
        try check("Clear search", PeopleSearchFixture(query: "Dante"))
        try check("Clear", PeopleSearchFixture(recent: [.query("Dante")]))
    }

    // MARK: A stop in Maps

    func testAStopOpensMapsInItsOwnNeighborhood() {
        func asked(_ url: URL) -> String? {
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "query" }?.value
        }
        XCTAssertEqual(asked(mapsURL("Dante", area: "West Village")), "Dante, West Village")
        XCTAssertEqual(asked(mapsURL("Dante", area: " ")), "Dante")
        XCTAssertEqual(asked(mapsURL("Dante")), "Dante")
    }

    // MARK: New Year's

    /// At 3 AM on January 1 the night, and the year, is still New Year's Eve's.
    func testTheYearIsStillGoingAfterMidnightOnNewYears() {
        XCTAssertTrue(YearReview.isCurrent(2026, now: at(2027, 1, 1, 3), calendar: calendar))
        XCTAssertFalse(YearReview.isCurrent(2027, now: at(2027, 1, 1, 3), calendar: calendar))
        XCTAssertFalse(YearReview.isCurrent(2026, now: at(2027, 1, 1, 9), calendar: calendar))
        XCTAssertTrue(YearReview.isCurrent(2027, now: at(2027, 1, 1, 9), calendar: calendar))
    }

    // MARK: Tags

    func testAFailedReloadKeepsTheTags() {
        let shown = NightTagFetch.loaded(["a": []])
        guard case .loaded(let kept) = NightTagFetch.idle.keeping(shown) else { return XCTFail("the tags went") }
        XCTAssertEqual(Array(kept.keys), ["a"])
        guard case .loaded(let new) = NightTagFetch.loaded([:]).keeping(shown) else { return XCTFail("no answer") }
        XCTAssertTrue(new.isEmpty, "the server's answer wins")
    }
}
