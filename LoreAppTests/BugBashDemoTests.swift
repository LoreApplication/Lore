import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

// Bug bash demo data (BugBashDemoData.swift): its safety checks, that the app's own API reads the
// world back the way the bug bash plan describes it, a screenshot tour of the demo world (light,
// dark, AX3), and an opt-in manual session for poking around by hand on the simulator.
// Everything runs against the in-memory fake from #144; BBNetGuard fails a test that sends a
// request anywhere else.

@MainActor
final class BugBashDemoTests: XCTestCase {

    private let fake = BBFake.shared
    private let live = "https://uuvmkntzriiwnrqbjdtg.supabase.co"

    nonisolated override func setUp() {
        super.setUp()
        BBNetGuard.wipeStoredSession()
    }

    nonisolated override func tearDown() {
        BBNetGuard.wipeStoredSession()
        super.tearDown()
    }

    /// Guard first, then the fake (URLProtocol asks the newest class first), as #144's flows do.
    private func begin() {
        _ = BB.accessibilityOn
        UIView.setAnimationsEnabled(false)
        BBNetGuard.wipeStoredSession()
        fake.reset()
        BBNetGuard.install()
        fake.start()
    }

    private func end() {
        BBNetGuard.wipeStoredSession()
        BB.spin(0.3)
        fake.stop()
        let offHost = BBNetGuard.takeOffHost()
        BBNetGuard.uninstall()
        BBNetGuard.wipeStoredSession()
        UIView.setAnimationsEnabled(true)
        BBReport.shared.write()
        XCTAssertEqual(offHost, [], "a request went to a host other than the in-memory fake")
    }

    private func run(_ work: @escaping () async -> Void, timeout: TimeInterval = 8) {
        var finished = false
        Task { @MainActor in
            await work()
            finished = true
        }
        BB.wait(timeout) { finished }
    }

    // MARK: Refusing anything that isn't the fake

    func testRefusesAnyBaseButTheFake() {
        XCTAssertEqual(BBDemo.refusal(forBase: live), .liveProject(live))
        XCTAssertEqual(BBDemo.refusal(forBase: live + "/rest/v1"), .liveProject(live + "/rest/v1"))
        XCTAssertEqual(BBDemo.refusal(forBase: "https://abcdefgh.supabase.co"), .liveProject("https://abcdefgh.supabase.co"))
        // The live ref hidden behind the fake's name is still the live project.
        let sneaky = "https://lore-test.invalid@uuvmkntzriiwnrqbjdtg.supabase.co"
        XCTAssertEqual(BBDemo.refusal(forBase: sneaky), .liveProject(sneaky))
        for other in ["https://example.com", "http://lore-test.invalid", "https://lore-test.invalid.example.com",
                      "https://user@lore-test.invalid", "lore-test.invalid", ""] {
            XCTAssertEqual(BBDemo.refusal(forBase: other), .notTheFake(other), other)
        }
        XCTAssertNil(BBDemo.refusal(forBase: "https://lore-test.invalid"))
        XCTAssertNil(BBDemo.refusal(forBase: SupabaseAPI.shared.baseURL), "under tests the app's base is the fake's host")
    }

    func testSeedRefusesTheLiveProjectAndSeedsNothing() {
        begin(); defer { end() }
        XCTAssertThrowsError(try BBDemo.seed(fake, base: live)) { error in
            XCTAssertEqual(error as? BBDemo.Refusal, .liveProject(live))
        }
        XCTAssertTrue(fake.rows("users").isEmpty, "a refused seed must write nothing")
        XCTAssertTrue(fake.logSnapshot.isEmpty, "a refused seed must make no request")
    }

    func testSeedRefusesWhenTheFakeIsNotRunning() {
        fake.stop()
        fake.reset()
        XCTAssertFalse(fake.isActive)
        XCTAssertThrowsError(try BBDemo.seed(fake)) { error in
            XCTAssertEqual(error as? BBDemo.Refusal, .fakeNotRunning)
        }
        XCTAssertTrue(fake.rows("users").isEmpty)
    }

    func testDemoScoresSpreadAcrossTheirBand() {
        XCTAssertEqual(BBDemo.score(bucket: "loved", position: 0, of: 4), 10.0)
        XCTAssertEqual(BBDemo.score(bucket: "loved", position: 3, of: 4), 6.8)
        XCTAssertEqual(BBDemo.score(bucket: "fine", position: 0, of: 1), 6.7)
        XCTAssertEqual(BBDemo.score(bucket: "fine", position: 4, of: 5), 3.4)
        XCTAssertEqual(BBDemo.score(bucket: "meh", position: 2, of: 3), 0.0)
        XCTAssertEqual(BBDemo.score(bucket: "meh", position: 0, of: 3), 3.3)
    }

    func testManualSessionIsOffUnlessAskedFor() {
        XCTAssertNil(BBDemo.manualSession(environment: [:], fileText: nil))
        XCTAssertNil(BBDemo.manualSession(environment: [:], fileText: ""))
        XCTAssertNil(BBDemo.manualSession(environment: [:], fileText: "soon"))
        XCTAssertNil(BBDemo.manualSession(environment: [:], fileText: "0"))
        XCTAssertEqual(BBDemo.manualSession(environment: [:], fileText: "20\n"), .init(minutes: 20, account: "casey"))
        XCTAssertEqual(BBDemo.manualSession(environment: [:], fileText: "15 dana"), .init(minutes: 15, account: "dana"))
        XCTAssertEqual(BBDemo.manualSession(environment: [:], fileText: "15 nobody"), .init(minutes: 15, account: "casey"))
        XCTAssertEqual(BBDemo.manualSession(environment: [:], fileText: "999 leo"), .init(minutes: 180, account: "leo"))
        XCTAssertEqual(BBDemo.manualSession(environment: ["LORE_BUGBASH_MANUAL_MINUTES": "5", "LORE_BUGBASH_AS": "Maya"],
                                            fileText: "30 leo"), .init(minutes: 5, account: "maya"))
    }

    /// `--xl` sets the simulator's text size, but BBScreen pins SwiftUI's to .large; the manual
    /// session has to hand the system size to the screen or `--xl` changes nothing.
    func testManualSessionFollowsTheSimulatorTextSize() {
        let s = BBScreen(Text("Text size probe"))
        defer { s.close() }
        XCTAssertEqual(s.box.size, .large)
        BBDemo.followTextSize(s, category: .accessibilityExtraLarge)
        XCTAssertEqual(s.box.size, .accessibility3)
        BBDemo.followTextSize(s, category: .extraSmall)
        XCTAssertEqual(s.box.size, .xSmall)
        BBDemo.followTextSize(s, category: .large)
        XCTAssertEqual(s.box.size, .large)
    }

    // MARK: The world, read back through the app

    func testDemoWorldReadsBackThroughTheApp() throws {
        begin(); defer { end() }
        let w = try BBDemo.seed(fake)
        XCTAssertEqual(Set(w.ids.keys), Set(BBDemo.accounts.map(\.username)))
        XCTAssertTrue(fake.unhandledSnapshot.isEmpty, "seeding used a route the fake doesn't know: \(fake.unhandledSnapshot)")
        // Every night has a saved score inside its bucket's band, as the app writes on save
        // (a night without one shows 0.0 in a friend's feed).
        for row in fake.rows("nights") {
            let score = Double(BBFake.str(row["score"]) ?? "") ?? -1
            let bucket = BBFake.str(row["bucket"]) ?? ""
            let band: ClosedRange<Double> = bucket == "loved" ? 6.8...10 : bucket == "fine" ? 3.4...6.7 : 0...3.3
            XCTAssertTrue(band.contains(score), "\(BBFake.str(row["title"]) ?? "?"): \(bucket) night scored \(score)")
        }

        // Casey: 12 ranked nights in plan order, scores unlocked.
        BBDemo.signIn(fake, w, as: "casey")
        let model = AppModel()
        model.loadFromServer()
        BB.wait(8) { model.db.evenings.count >= BBDemo.caseyNights.count }
        XCTAssertEqual(model.db.eveningRank.compactMap { model.db.evenings[$0]?.title }, BBDemo.caseyNights.map(\.title))
        XCTAssertTrue(model.nightScoresVisible, "12 ranked nights unlock night scores")
        XCTAssertNil(model.syncMessage)

        // Casey's feed: the people casey follows, minus private accounts casey doesn't follow and the blocked one.
        var feed: [String] = []
        run({ feed = (try? await SupabaseAPI.shared.fetchFeed(followedIds: [w.id("maya"), w.id("riley"), w.id("dana")], offset: 0))?.map(\.title) ?? ["failed"] })
        XCTAssertTrue(feed.contains("Maya's birthday crawl"), "\(feed)")
        XCTAssertTrue(feed.contains("Riley's late show"), "\(feed)")
        XCTAssertTrue(feed.contains("Dana at the opera"), "casey follows dana (private), so sees her nights: \(feed)")
        XCTAssertFalse(feed.contains("Jordan's secret supper"), "\(feed)")
        XCTAssertFalse(feed.contains("BUY FOLLOWERS NOW"), "\(feed)")
        var blocked: Set<String> = []
        run({ blocked = (try? await SupabaseAPI.shared.fetchBlockedIds()) ?? [] })
        XCTAssertEqual(blocked, [w.id("spammy")])

        // Dana: two requests waiting.
        BBDemo.signIn(fake, w, as: "dana")
        var waiting: [String] = []
        run({ waiting = (try? await SupabaseAPI.shared.fetchFollowRequests())?.incoming.map { $0.profile.username } ?? ["failed"] })
        XCTAssertEqual(Set(waiting), ["priya", "sam"])

        // Leo: nothing yet.
        BBDemo.signIn(fake, w, as: "leo")
        let leo = AppModel()
        leo.loadFromServer()
        BB.spin(1.5)
        XCTAssertTrue(leo.db.evenings.isEmpty)

        // Every account can log in with the shared demo password, through the real login.
        BBNetGuard.wipeStoredSession()
        let auth = AuthModel()
        var loginError: String? = "not run"
        run({ loginError = await auth.signIn(email: "maya@example.com", password: BBDemo.password) })
        XCTAssertNil(loginError)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(auth.currentUsername, "maya")
    }

    // MARK: Screenshot tour

    /// The demo world in the real app shell: Feed and Profile in light, dark and AX3, dana's
    /// requests, and leo's first run. Deviations are recorded as findings in BugBash/report.md
    /// (as #144's flows do); only the harness breaking fails this test.
    func testDemoTour() throws {
        begin(); defer { end() }
        let f = BBFlow("demo-tour")
        let w = try BBDemo.seed(fake)
        BBDemo.prepareDevice(w); defer { BBDemo.forgetDevice(w) }
        BBDemo.signIn(fake, w, as: "casey")
        let auth = AuthModel()
        let s = BBScreen(BBDemoAppRoot(auth: auth))
        defer { s.close() }

        f.step("Open the app as casey (demo data)")
        BB.wait(10) { s.has("Maya's birthday crawl") }
        let feed = f.shot(s, "casey-feed", ax3: true)
        f.expect(s.has("Maya's birthday crawl") && s.has("Riley's late show"), "Casey's feed shows friends' nights",
                 expected: "maya's and riley's nights", actual: s.summary(), shot: feed)
        f.expect(!s.has("Jordan's secret supper") && !s.has("BUY FOLLOWERS NOW"), "Private and blocked accounts stay out of the feed",
                 expected: "no jordan, no spammy", actual: s.summary(), severity: "high", shot: feed)
        f.expect(s.has("Rank it too"), "A night casey was tagged on offers \"Rank it too\"",
                 expected: "\"You were there. Rank it too →\" on Maya's birthday crawl", actual: s.summary(), severity: "low", shot: feed)
        s.window.overrideUserInterfaceStyle = .dark
        BB.spin(0.8)
        s.scrollToTop()
        f.shot(s, "casey-feed-dark")
        s.window.overrideUserInterfaceStyle = .light
        BB.spin(0.5)

        f.tap(s, "Profile", exact: true)
        BB.wait(5) { s.has("Nights logged") || s.has("Spots ranked") }
        BB.spin(1)
        let profile = f.shot(s, "casey-profile", ax3: true)
        f.expect(s.has("Nights logged"), "Profile shows casey's stats", expected: "Nights logged tile", actual: s.summary(), shot: profile)
        s.window.overrideUserInterfaceStyle = .dark
        BB.spin(0.8)
        s.scrollToTop()
        f.shot(s, "casey-profile-dark")
        s.window.overrideUserInterfaceStyle = .light
        s.close()

        // Dana's follow requests.
        BBDemo.signIn(fake, w, as: "dana")
        let rq = BBScreen(BBSheetHost(flag: BBFlag()) { FollowRequestsView(isPresented: $0) })
        BB.wait(5) { rq.has("@priya") }
        f.step("As dana: Profile → Follow requests")
        let rqs = f.shot(rq, "dana-requests", ax3: true)
        f.expect(rq.has("@priya") && rq.has("@sam"), "Dana sees both waiting requests", expected: "@priya and @sam with Accept/Decline",
                 actual: rq.summary(), shot: rqs)
        rq.close()

        // Leo's first run: onboarding.
        BBDemo.signIn(fake, w, as: "leo")
        let leoAuth = AuthModel()
        let l = BBScreen(BBDemoAppRoot(auth: leoAuth))
        defer { l.close() }
        BB.wait(6) { l.has("Your nights out, ranked") }
        f.step("As leo (new account): open the app")
        let onboarding = f.shot(l, "leo-onboarding", ax3: true)
        f.expect(l.has("Your nights out, ranked"), "A new account sees onboarding", expected: "\"Your nights out, ranked\"",
                 actual: l.summary(), shot: onboarding)
    }

    // MARK: Manual session (opt-in)

    /// Holds the demo world open on the simulator so a person can click around by hand, as any
    /// demo account (password `BBDemo.password`), with nothing leaving the simulator except Apple's
    /// own map and place search. Skipped unless `scripts/bugbash/run-bugbash-sim.sh --manual`
    /// (or LORE_BUGBASH_MANUAL_MINUTES) asks for it. Ends when the time is up or the session
    /// file is deleted.
    func testManualSession() throws {
        let fileText = try? String(contentsOf: BBDemo.manualSessionFile, encoding: .utf8)
        guard let session = BBDemo.manualSession(environment: ProcessInfo.processInfo.environment, fileText: fileText) else {
            throw XCTSkip("manual session not requested (scripts/bugbash/run-bugbash-sim.sh --manual)")
        }
        let viaFile = ProcessInfo.processInfo.environment["LORE_BUGBASH_MANUAL_MINUTES"] == nil
        begin(); defer { end() }
        // A person is driving, so keep UIKit's transitions (begin() turns them off for the flows),
        // and start from Match system so `--dark` shows even if an earlier session chose Light.
        UIView.setAnimationsEnabled(true)
        UserDefaults.standard.removeObject(forKey: AppearancePreference.storageKey)
        let w = try BBDemo.seed(fake)
        BBDemo.prepareDevice(w); defer { BBDemo.forgetDevice(w) }
        BBDemo.signIn(fake, w, as: session.account)
        let s = BBScreen(BBDemoAppRoot(auth: AuthModel(), followsAppearanceSetting: true))
        defer { s.close() }
        // BBScreen is iPhone 16 sized; cover the whole simulator screen whatever the model.
        if let screen = s.window.windowScene?.screen {
            s.window.frame = screen.bounds
            s.host.view.frame = s.window.bounds
        }
        // BBScreen pins Dynamic Type to .large for the screenshots. Here it follows the
        // simulator's text size instead (`--xl`, or Settings → Larger Text during the session).
        func followSystemTextSize() {
            BBDemo.followTextSize(s, category: UIApplication.shared.preferredContentSizeCategory)
        }
        followSystemTextSize()
        print("BUGBASH manual session: signed in as \(session.account) for \(Int(session.minutes)) min. "
              + "Every demo account's password is \(BBDemo.password); emails are <username>@example.com.")
        let deadline = Date().addingTimeInterval(session.minutes * 60)
        while Date() < deadline {
            BB.spin(1)
            followSystemTextSize()
            if viaFile && !FileManager.default.fileExists(atPath: BBDemo.manualSessionFile.path) { break }
        }
        let offHost = BBNetGuard.hostsSeen.filter { $0 != BBNetGuard.fakeHost }
        if !offHost.isEmpty { print("BUGBASH manual session: requests to other hosts were failed on the simulator: \(Set(offHost))") }
    }
}
