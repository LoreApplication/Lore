import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

// Bug bash harness, part 3: the flows Ben asked for, step by step through the real views and
// view models, against the in-memory backend (BugBashFakeBackend.swift).
//
// Deviations are recorded as findings (BugBash/report.json, report.md), not as test failures:
// this suite is a data collector for the "[Do not merge] Bug bash harness" PR. The only thing
// that fails a test here is the harness itself breaking.

/// The add flow's steps (one-screen log, rank, reveal, who was there), switched the way
/// AddFlowView switches them, with the flow state in an object the test can read. AddFlowView
/// keeps it in @State, which a test can't reach.
final class BBFlowBox: ObservableObject {
    @Published var flow = FlowState()
    @Published var tags = TagDraft()
    @Published var done = false
}

struct BBAddFlowHost: View {
    @ObservedObject var box: BBFlowBox
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel

    var body: some View {
        VStack {
            switch box.flow.phase {
            case "log":
                LogNightView(flow: $box.flow, auth: auth, onClose: { box.done = true })
            case "rank":
                RankStepView(flow: $box.flow, tags: box.tags, model: model)
            case "reveal":
                if let result = box.flow.result {
                    RevealStepView(result: result, onDone: { box.flow.phase = "who" })
                }
            case "who":
                WhoWasThereView(person: $box.flow.person, tagged: $box.tags.night,
                                onSave: { person, friends in
                                    if let id = box.flow.result?.nightId {
                                        model.addPeople(nightId: id, person: person, friends: friends)
                                    }
                                    box.done = true
                                },
                                onSkip: { box.done = true })
            default:
                EmptyView()
            }
        }
        .padding(18)
        .background(Theme.background)
    }
}

struct BBEditHost: View {
    @ObservedObject var flag: BBFlag
    let nightId: String
    @ObservedObject var model: AppModel
    var body: some View {
        if flag.on {
            EditNightView(eveningId: nightId, model: model, isPresented: $flag.on)
        } else {
            Text("Edit Night closed").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct BBSheetHost<Content: View>: View {
    @ObservedObject var flag: BBFlag
    let content: (Binding<Bool>) -> Content
    var body: some View {
        if flag.on { content($flag.on) } else { Text("Closed").frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
}

@MainActor
final class BugBashFlowTests: XCTestCase {

    private let fake = BBFake.shared

    // MARK: Per-test setup

    // No stored session or keychain item may outlive a test, or come into one: a crash with a fake
    // session stored once made the relaunched test host call the live project with it. setUp and
    // tearDown run off the main actor, so they only clear storage; begin() and end() (called from
    // each test, on the main actor) clear it again around the fake.
    nonisolated override func setUp() {
        super.setUp()
        BBNetGuard.wipeStoredSession()
    }

    nonisolated override func tearDown() {
        BBNetGuard.wipeStoredSession()
        super.tearDown()
    }

    private func begin() {
        _ = BB.accessibilityOn
        UIView.setAnimationsEnabled(false)
        BBNetGuard.wipeStoredSession()
        fake.reset()
        // The guard first: URLProtocol asks the newest class first, so the fake answers while it
        // runs and the guard fails (and records) anything else.
        BBNetGuard.install()
        fake.start()
    }

    private func end() {
        // Error reports queued during the flow go to the fake while a fake session is still here.
        if SupabaseAPI.shared.isLoggedIn {
            ErrorReporter.shared.flush()
            BB.spin(1.5)
        }
        BBNetGuard.wipeStoredSession()
        BB.spin(0.3)
        fake.stop()
        let offHost = BBNetGuard.takeOffHost()
        BBNetGuard.uninstall()
        BBNetGuard.wipeStoredSession()
        if !offHost.isEmpty {
            BBReport.shared.harnessNotes.append("requests to a host other than the fake (failed on the simulator): \(offHost.joined(separator: ", "))")
        }
        UIView.setAnimationsEnabled(true)
        BBReport.shared.write()
        XCTAssertEqual(offHost, [], "the test host sent a request to a host other than the fake")
    }

    // MARK: World

    struct World {
        var me = ""
        var maya = ""
        var jordan = ""
        var sam = ""
        var riley = ""
        var mayaNight = ""
        var jordanNight = ""
        var samNight = ""
        var rileyNight = ""
    }

    private func seedWorld(withMe: Bool = true) -> World {
        var w = World()
        w.maya = fake.addUser(username: "maya", email: "maya@example.com", inviteCode: "MAYA2345", displayName: "Maya")
        w.jordan = fake.addUser(username: "jordan", email: "jordan@example.com", isPrivate: true, displayName: "Jordan")
        w.sam = fake.addUser(username: "sam", email: "sam@example.com", displayName: "Sam")
        w.riley = fake.addUser(username: "riley", email: "riley@example.com", displayName: "Riley")
        w.mayaNight = fake.addNight(owner: w.maya, title: "Maya's rooftop night", person: "Ines", date: "2026-12-06",
                                    bucket: "loved", rankIndex: 0, stops: [.init(name: "Westlight", category: "Drinks", bucket: "loved", rank: 0)])
        w.jordanNight = fake.addNight(owner: w.jordan, title: "Jordan's secret supper", person: "Lee", date: "2026-12-04",
                                      bucket: "loved", rankIndex: 0, stops: [.init(name: "Dhamaka", category: "Dinner", bucket: "loved", rank: 0)])
        w.samNight = fake.addNight(owner: w.sam, title: "Sam's karaoke marathon", person: "Kim", date: "2026-12-03",
                                   bucket: "fine", rankIndex: 0, stops: [.init(name: "Sing Sing", category: "Activity", bucket: "fine", rank: 0)])
        w.rileyNight = fake.addNight(owner: w.riley, title: "Riley's late show", person: "Pat", date: "2026-12-02",
                                     bucket: "fine", rankIndex: 0, stops: [.init(name: "Comedy Cellar", category: "Activity", bucket: "fine", rank: 0)])
        if withMe {
            w.me = fake.addUser(username: "casey", email: "casey@example.com", password: "hunter22", displayName: "Casey", invitedBy: w.maya)
            fake.addFollow(w.me, w.maya)
        }
        return w
    }

    /// Stores a session the way sign-in does, without the login screen.
    private func signIn(_ uid: String, _ username: String) {
        let s = fake.session(for: uid)
        let d = UserDefaults.standard
        d.set(s.access, forKey: "sb.access")
        d.set(s.refresh, forKey: "sb.refresh")
        d.set(uid, forKey: "sb.uid")
        d.set(username, forKey: "sb.username")
        d.removeObject(forKey: "sb.blocked")
        d.removeObject(forKey: "sb.invite")
        BB.spin(0.1)
    }

    private func loadedModel(nights: Int) -> AppModel {
        let model = AppModel()
        model.loadFromServer()
        BB.wait(6) { model.db.evenings.count >= nights }
        return model
    }

    private func run(_ work: @escaping () async -> Void, timeout: TimeInterval = 8) {
        var finished = false
        Task { @MainActor in
            await work()
            finished = true
        }
        BB.wait(timeout) { finished }
    }

    private func str(_ v: Any?) -> String { BBFake.str(v) ?? "null" }

    // MARK: Harness self-check

    /// Can a button be pressed and a field typed into? Everything else depends on it.
    func test00HarnessSelfCheck() {
        begin(); defer { end() }
        let f = BBFlow("harness")
        final class Probe: ObservableObject { @Published var taps = 0; @Published var text = "" }
        struct ProbeView: View {
            @ObservedObject var p: Probe
            var body: some View {
                VStack(spacing: 20) {
                    Button("Probe button") { p.taps += 1 }
                    TextField("Probe field", text: $p.text).padding().border(Color.gray)
                    Text("Typed: \(p.text)")
                }.padding(40)
            }
        }
        let p = Probe()
        let s = BBScreen(ProbeView(p: p))
        defer { s.close() }
        f.harness("accessibility runtime on: \(BB.accessibilityOn); elements seen: \(s.elements().count)")
        let tapped = s.tap("Probe button")
        BB.wait(1) { p.taps > 0 }
        f.harness("tap via accessibilityActivate: \(tapped.rawValue), action ran: \(p.taps > 0)")
        let typed = s.type("hello", into: "Probe field")
        BB.wait(1) { p.text == "hello" }
        f.harness("typing: field took text \(typed), binding updated: \(p.text == "hello")")
        f.shot(s, "probe")
        // Nothing may leave the simulator. The app's own requests go to the fake's host...
        XCTAssertEqual(URL(string: SupabaseAPI.shared.baseURL)?.host, BBNetGuard.fakeHost)
        var answered = false
        var status = -1
        let fakeURL = URL(string: SupabaseAPI.shared.baseURL + "/rest/v1/nights?select=id")!
        URLSession.shared.dataTask(with: fakeURL) { _, resp, _ in
            status = (resp as? HTTPURLResponse)?.statusCode ?? -2
            answered = true
        }.resume()
        BB.wait(3) { answered }
        f.harness("the app's Supabase base is \(SupabaseAPI.shared.baseURL); a request to it was answered by the fake: \(fake.requests(pathContains: "/rest/v1/nights").count == 1) (status \(status))")
        XCTAssertEqual(fake.requests(pathContains: "/rest/v1/nights").count, 1, "the fake must catch every request")
        // ...and one to the live project is failed on the simulator and recorded, never sent.
        var failedHere = false
        var liveDone = false
        let live = URL(string: "https://uuvmkntzriiwnrqbjdtg.supabase.co/rest/v1/nights?select=id")!
        URLSession.shared.dataTask(with: live) { _, resp, err in
            failedHere = resp == nil && (err as? URLError)?.code == .notConnectedToInternet
            liveDone = true
        }.resume()
        BB.wait(3) { liveDone }
        let caught = BBNetGuard.takeOffHost()
        f.harness("a request to the live project was failed on the simulator: \(failedHere), recorded: \(caught)")
        XCTAssertTrue(failedHere, "a request to the live project must fail on the simulator")
        XCTAssertEqual(caught, ["GET uuvmkntzriiwnrqbjdtg.supabase.co/rest/v1/nights"])
    }

    // MARK: 1. Sign up (and log in)

    func test01SignUp() {
        begin(); defer { end() }
        let f = BBFlow("signup")
        let w = seedWorld(withMe: false)
        let auth = AuthModel()
        let s = BBScreen(LoginView(auth: auth))
        defer { s.close() }

        f.step("Open Lore logged out")
        f.shot(s, "login")
        f.expect(s.has("Welcome back."), "Login screen shows when logged out",
                 expected: "\"Lore / Welcome back.\" with email and password", actual: s.summary())

        f.tap(s, "Don't have an account? Sign up", exact: true)
        let form = f.shot(s, "signup-form", ax3: true)
        f.expect(s.has("Create your account.") && s.has("Invite code"), "Sign-up form opens",
                 expected: "Create your account, with Email, Invite code, Username, Phone, Password",
                 actual: s.summary(), shot: form)

        func submit() {
            f.tap(s, "Sign up", exact: true)
            BB.wait(8) { !s.has("Please wait") }
            BB.spin(0.3)
        }
        func fill(email: String, code: String, user: String, password: String) {
            f.type(s, email, into: LoginView.emailPlaceholder, what: "Email")
            f.type(s, code, into: "From a friend", what: "Invite code")
            f.type(s, user, into: "yourname", what: "Username")
            f.type(s, password, into: "#secure", what: "Password")
        }

        f.step("Leave every field empty")
        submit()
        let empty = f.shot(s, "empty-submit")
        f.expect(s.has("An invite code is required to join."), "Empty sign-up says what's missing",
                 expected: "\"An invite code is required to join.\"", actual: s.summary(), shot: empty)

        fill(email: "casey@example.com", code: "NOPE2345", user: "casey", password: "hunter22")
        submit()
        let bad = f.shot(s, "bad-invite-code")
        f.expect(s.has("That invite code isn't valid."), "A wrong invite code is refused in plain words",
                 expected: "\"That invite code isn't valid. Ask a friend for their code.\"", actual: s.summary(), shot: bad)

        fill(email: "casey@example.com", code: "MAYA2345", user: "maya", password: "hunter22")
        submit()
        let taken = f.shot(s, "username-taken")
        f.expect(s.has("Username 'maya' is already taken."), "A taken username is refused before an account is made",
                 expected: "\"Username 'maya' is already taken.\" and no login created", actual: s.summary(), shot: taken)
        f.expect(!fake.authUserExists(email: "casey@example.com"), "No login is created for a taken username",
                 expected: "No auth user", actual: "An auth user exists for casey@example.com")

        fill(email: "casey@example.com", code: "MAYA2345", user: "casey", password: "abc")
        submit()
        let weak = f.shot(s, "short-password")
        f.expect(s.has("6 characters"), "A too-short password gets a message that says why",
                 expected: "A line such as \"Password should be at least 6 characters.\" (Supabase Auth's own message), or a check before sending",
                 actual: s.has("Something went wrong.") ? "\"Something went wrong.\" The app reads only `message`/`error`/`error_description` from the error body; Supabase Auth sends its text in `msg` (no X-Supabase-Api-Version header is sent)." : s.summary(),
                 severity: "medium", confidence: "medium-high",
                 note: "GoTrue's pre-2024 error shape is {code, error_code, msg} (supabase/auth commit e4beea1). SBErrorBody has no `msg` key. Same root cause as the email and wrong-password findings.",
                 shot: weak)

        fill(email: "casey@example.com ", code: "MAYA2345", user: "casey", password: "hunter22")
        submit()
        let space = f.shot(s, "email-trailing-space")
        f.expect(auth.isLoggedIn || s.has("validate email") || s.has("email address"), "An email with a trailing space (QuickType adds one) still signs up, or says the email is the problem",
                 expected: "The email is trimmed and the account is created, or a message about the email",
                 actual: auth.isLoggedIn ? "Signed up" : "\(s.has("Something went wrong.") ? "\"Something went wrong.\"" : s.summary()) The email isn't trimmed before /auth/v1/signup, and Auth rejects \"casey@example.com \" as an invalid format.",
                 severity: "medium", confidence: "medium",
                 note: "Signing in trims nothing either. The fake rejects whitespace like GoTrue's checkmail format check.", shot: space)
        if auth.isLoggedIn { f.harness("trailing-space email signed up; later steps of this flow are skipped"); return }

        fill(email: "casey@example.com", code: "maya2345", user: "casey", password: "hunter22")
        submit()
        BB.wait(6) { auth.isLoggedIn }
        let done = f.shot(s, "signed-up")
        f.expect(auth.isLoggedIn, "A good sign-up logs in", expected: "Logged in as casey",
                 actual: "Still on the form. \(s.summary())", severity: "high", shot: done)
        let me = fake.rows("users", where: "username", is: "casey").first
        f.expect(me != nil, "The profile row is created", expected: "users row for casey", actual: "No users row", severity: "high")
        if let id = me.map({ str($0["id"]) }) {
            f.expect(fake.rows("follows", where: "follower_id", is: id).contains { str($0["following_id"]) == w.maya },
                     "The new account follows the friend whose code it used",
                     expected: "casey follows maya (redeem_invite)", actual: "No follow row")
            f.expect(SupabaseAPI.shared.myInviteCode == str(me?["invite_code"]), "The phone keeps the server's invite code",
                     expected: "Cached invite code = server's \(str(me?["invite_code"]))",
                     actual: "Cached \(SupabaseAPI.shared.myInviteCode ?? "nil")", severity: "low")
        }
        if auth.isLoggedIn {
            let root = BBScreen(RootView(auth: auth))
            BB.spin(2)
            f.step("App switches to the signed-in app (first run)")
            f.shot(root, "first-run", ax3: true)
            root.close()
        }

        // A connection that drops partway through sign-up.
        SupabaseAPI.shared.clearSession()
        let auth2 = AuthModel()
        let s2 = BBScreen(LoginView(auth: auth2))
        defer { s2.close() }
        f.step("Log out. On a new sign-up form, the connection drops right after the login is created (redeem_invite never answers)")
        s2.tap("Don't have an account? Sign up", exact: true)
        fake.inject("POST", "/rest/v1/rpc/redeem_invite", status: 0)
        f.type(s2, "dana@example.com", into: LoginView.emailPlaceholder, what: "Email")
        f.type(s2, "MAYA2345", into: "From a friend", what: "Invite code")
        f.type(s2, "dana", into: "yourname", what: "Username")
        f.type(s2, "hunter22", into: "#secure", what: "Password")
        f.tap(s2, "Sign up", exact: true)
        BB.wait(8) { !s2.has("Please wait") }
        let dropped = f.shot(s2, "signup-connection-dropped")
        let halfIn = SupabaseAPI.shared.isLoggedIn
        f.expect(!halfIn, "A sign-up that fails partway doesn't leave a half-made session on the phone",
                 expected: "No stored session; the error is shown; trying again finishes the account",
                 actual: "The new login's session stays stored (SupabaseAPI.isLoggedIn = \(halfIn)) while the form shows the error. A fresh AuthModel (next launch) reports isLoggedIn = \(AuthModel().isLoggedIn), with no profile row.",
                 severity: "high", confidence: "high",
                 note: "SupabaseAPI.signUp saves the session right after /auth/v1/signup and never clears it if redeem_invite or the users insert fails.",
                 shot: dropped)
        f.step("Tap Sign up again with the same details")
        f.tap(s2, "Sign up", exact: true)
        BB.wait(8) { !s2.has("Please wait") }
        let retry = f.shot(s2, "signup-retry")
        let danaRow = fake.rows("users", where: "username", is: "dana").first
        f.expect(auth2.isLoggedIn && danaRow != nil, "Trying again after a dropped sign-up finishes the account",
                 expected: "Signed in as dana with a profile row",
                 actual: "\(s2.has("Something went wrong.") ? "\"Something went wrong.\"" : s2.summary()). The login already exists (Auth: \"User already registered\"), so sign-up can't finish and there's no way to add the profile.",
                 severity: "high", confidence: "high", shot: retry)
        if halfIn {
            let relaunch = BBScreen(RootView(auth: AuthModel()))
            BB.spin(2.5)
            f.step("Relaunch the app (new AuthModel)")
            let r = f.shot(relaunch, "relaunch-after-failed-signup")
            f.expect(false || !AuthModel().isLoggedIn, "After a failed sign-up a relaunch doesn't open the app as a profile-less account",
                     expected: "Login screen", actual: "The app opens signed in as \"dana\" with no users row. \(relaunch.summary(15))",
                     severity: "high", confidence: "high", shot: r)
            relaunch.close()
        }

        // Logging in.
        SupabaseAPI.shared.clearSession()
        let auth3 = AuthModel()
        let s3 = BBScreen(LoginView(auth: auth3))
        defer { s3.close() }
        f.step("Log in as casey with the wrong password")
        f.type(s3, "casey@example.com", into: LoginView.emailPlaceholder, what: "Email")
        f.type(s3, "wrongpass1", into: "#secure", what: "Password")
        f.tap(s3, "Log in", exact: true)
        BB.wait(6) { !s3.has("Please wait") }
        let wrong = f.shot(s3, "login-wrong-password")
        f.expect(s3.has("Invalid login credentials") || s3.has("Wrong password") || s3.has("wrong password"), "A wrong password says so",
                 expected: "\"Invalid login credentials\" (or similar)",
                 actual: s3.has("Something went wrong.") ? "\"Something went wrong.\" Auth's text is in `msg`, which SBErrorBody doesn't read." : s3.summary(),
                 severity: "medium", confidence: "medium-high",
                 note: "Current Supabase Auth answers a bad password with 400 {code, error_code: invalid_credentials, msg}. Older servers used {error, error_description}, which the app does read.",
                 shot: wrong)
        f.type(s3, "hunter22", into: "#secure", what: "Password")
        f.tap(s3, "Log in", exact: true)
        BB.wait(6) { auth3.isLoggedIn }
        f.shot(s3, "login-ok")
        f.expect(auth3.isLoggedIn && auth3.currentUsername == "casey", "Logging in with the right password works",
                 expected: "Logged in as casey", actual: "isLoggedIn \(auth3.isLoggedIn), username \(auth3.currentUsername). \(s3.summary())",
                 severity: "high")
    }

    // MARK: 2. Logging a night

    private func runRanking(_ f: BBFlow, _ s: BBScreen, _ box: BBFlowBox,
                            plan: [(name: String, bucket: String, wins: Bool)], shots: Bool = true) {
        var item = -1
        var rounds = 0
        var comparesShot = 0
        while box.flow.phase == "rank" && rounds < 40 {
            rounds += 1
            if s.has("Which was better?") {
                guard item >= 0 else { BB.spin(0.3); continue }
                let p = plan[min(item, plan.count - 1)]
                if shots && comparesShot < 2 { f.shot(s, "compare-\(p.name.prefix(12))"); comparesShot += 1 }
                if p.wins {
                    f.step("Which was better? Pick \(p.name)")
                    if s.tap(where: { $0.isButton && $0.label.contains(p.name) }) != .ok { f.harness("couldn't pick \(p.name). \(s.summary(15))"); return }
                } else {
                    f.step("Which was better? Pick the other one, not \(p.name)")
                    let skip = ["Undo", "Skip", "Too tough", "Close", "Back"]
                    if s.tap(where: { $0.isButton && !$0.label.contains(p.name) && !skip.contains($0.label) && $0.label.count > 2 }) != .ok {
                        f.harness("couldn't pick the opponent of \(p.name). \(s.summary(15))"); return
                    }
                }
            } else if s.has("Your gut take?") || s.has("Overall, how did it feel?") {
                item += 1
                guard item < plan.count else { f.harness("ranking asked for more items than planned"); return }
                let p = plan[item]
                if shots && item < 2 || item == plan.count - 1 { f.shot(s, "triage-\(p.name.prefix(12))", ax3: item == 0) }
                f.step("Gut take for \(p.name): \(p.bucket)")
                if s.tap(p.bucket) != .ok { f.harness("couldn't tap \(p.bucket). \(s.summary(15))"); return }
            } else {
                BB.spin(0.3)
            }
        }
        BB.wait(3) { box.flow.phase != "rank" }
    }

    private func draft(_ name: String, _ c: LoreCore.Category, _ minutes: Int, area: String? = nil, star: Bool = false) -> StopDraft {
        StopDraft(tmpId: IDGen.next(), name: name, category: c, highlight: star, area: area, timeMinutes: minutes)
    }

    func test02LogNight() {
        begin(); defer { end() }
        let f = BBFlow("lognight")
        let w = seedWorld()
        signIn(w.me, "casey")
        let auth = AuthModel()
        let model = loadedModel(nights: 0)
        BB.spin(1)

        // First night.
        let box = BBFlowBox()
        let s = BBScreen(BBAddFlowHost(box: box, model: model, auth: auth))
        defer { s.close() }
        f.step("Tap + (Log a night)")
        f.shot(s, "log-empty", ax3: true)
        f.expect(s.isDisabled("Rank this night →") == true, "Rank is off with no stops",
                 expected: "\"Rank this night →\" disabled", actual: "\(String(describing: s.isDisabled("Rank this night →")))", severity: "low")
        f.step("Add three stops (as picked from search: Lilia 7pm, Bar Goto 9pm starred, Le Bain 11:30pm); leave the name empty")
        f.harness("stops are put on the flow as search results would; MapKit search isn't run in tests (network)")
        box.flow.stops = [draft("Lilia", .dinner, 19 * 60, area: "Williamsburg"),
                          draft("Bar Goto", .drinks, 21 * 60, area: "Lower East Side", star: true),
                          draft("Le Bain", .club, 23 * 60 + 30, area: "Meatpacking")]
        BB.spin(0.8)
        f.shot(s, "log-stops", ax3: true)
        f.tap(s, "Rank this night →")
        if !BB.wait(2, { box.flow.phase == "rank" }) { f.harness("didn't reach ranking; stopping"); return }
        let auto = autoTitle(date: box.flow.date, username: "casey")
        f.expect(box.flow.title == auto, "An empty night name gets an automatic one",
                 expected: "\"\(auto)\"", actual: "\"\(box.flow.title)\"", severity: "low")
        runRanking(f, s, box, plan: [("Lilia", "Loved it", true), ("Bar Goto", "Loved it", true),
                                     ("Le Bain", "It was fine", true), (box.flow.title, "Loved it", true)])
        let reached = BB.wait(3) { box.flow.phase == "reveal" }
        let reveal = f.shot(s, "reveal-first", ax3: true)
        f.expect(reached && s.has("#1") && s.has("Your first ranked night"), "The first night's reveal",
                 expected: "#1, \"Your first ranked night\", the night's name", actual: s.summary(), shot: reveal)
        let firstId = box.flow.result?.nightId ?? model.db.eveningRank.first ?? ""
        BB.wait(6) { self.fake.rows("stops", where: "night_id", is: firstId).count == 3 }
        let nightRow = fake.rows("nights", where: "id", is: firstId).first
        let stopRows = fake.rows("stops", where: "night_id", is: firstId)
        f.expect(nightRow != nil && str(nightRow?["bucket"]) == "loved" && str(nightRow?["rank_index"]) == "0",
                 "The night saves with its rank", expected: "nights row, bucket loved, rank_index 0",
                 actual: nightRow.map { "bucket \(str($0["bucket"])), rank_index \(str($0["rank_index"]))" } ?? "no nights row", severity: "high")
        f.expect(stopRows.count == 3 && stopRows.allSatisfy { BBFake.str($0["bucket"]) != nil && BBFake.str($0["category_rank"]) != nil },
                 "Every stop saves with its rank", expected: "3 stops rows, each with bucket and category_rank",
                 actual: stopRows.map { "\(str($0["name"])): \(str($0["bucket"]))/\(str($0["category_rank"]))" }.joined(separator: ", "), severity: "high")
        let goto = stopRows.first { str($0["name"]) == "Bar Goto" }
        f.expect(BBFake.bool(goto?["highlight"]), "The starred stop saves as the highlight",
                 expected: "Bar Goto highlight = true", actual: "highlight = \(str(goto?["highlight"]))")
        let order = stopRows.sorted { (Int(str($0["sort_order"])) ?? 0) < (Int(str($1["sort_order"])) ?? 0) }.map { str($0["name"]) }
        f.expect(order == ["Lilia", "Bar Goto", "Le Bain"], "Stops save in timeline order",
                 expected: "Lilia, Bar Goto, Le Bain", actual: order.joined(separator: ", "))
        f.expect(model.syncMessage == nil, "No sync error after saving", expected: "no banner", actual: model.syncMessage ?? "")

        f.tap(s, "Done", exact: true)
        BB.wait(2) { box.flow.phase == "who" }
        BB.spin(1.5)
        let who = f.shot(s, "who-was-there", ax3: true)
        f.expect(box.flow.phase == "who" && s.has("Who was there?") && s.has("Maya"), "Done on the reveal asks who was there, with friends to tag",
                 expected: "\"Who was there?\" with a Maya chip (casey follows maya)", actual: s.summary(), shot: who)
        if !f.type(s, "Sam", into: "A name or nickname", what: "Or type a name") { box.flow.person = "Sam"; f.harness("set the person directly") }
        f.tap(s, "Save", exact: true)
        BB.wait(2) { box.done }
        BB.wait(5) { BBFake.str(self.fake.rows("nights", where: "id", is: firstId).first?["person"]) == "Sam" }
        f.expect(box.done && str(fake.rows("nights", where: "id", is: firstId).first?["person"]) == "Sam",
                 "Who was there saves the person", expected: "flow closes; night person \"Sam\" on the server",
                 actual: "closed \(box.done), person \(str(fake.rows("nights", where: "id", is: firstId).first?["person"]))", severity: "high")

        // Second night: a name, a compare, a tagged friend, and a climb.
        let box2 = BBFlowBox()
        let s2 = BBScreen(BBAddFlowHost(box: box2, model: model, auth: auth))
        defer { s2.close() }
        f.step("Log a second night named \"Birthday dinner\"")
        if !f.type(s2, "Birthday dinner", into: "e.g. Tacos and a long walk", what: "Name the night"),
           !s2.type("Birthday dinner", into: "#0") {
            box2.flow.title = "Birthday dinner"; f.harness("set the name directly")
        }
        box2.flow.stops = [draft("Via Carota", .dinner, 19 * 60 + 30, area: "West Village"),
                           draft("Dante", .drinks, 22 * 60, area: "West Village")]
        BB.spin(0.5)
        f.shot(s2, "log-second")
        f.tap(s2, "Rank this night →")
        BB.wait(2) { box2.flow.phase == "rank" }
        f.expect(box2.flow.title == "Birthday dinner", "The typed name is kept", expected: "Birthday dinner", actual: box2.flow.title, severity: "high")
        runRanking(f, s2, box2, plan: [("Via Carota", "Loved it", true), ("Dante", "It was fine", false),
                                       (box2.flow.title, "Loved it", true)])
        BB.wait(3) { box2.flow.phase == "reveal" }
        let climb = f.shot(s2, "reveal-climb", ax3: true)
        f.expect(s2.has("#1") && s2.has("Your new best night, out of 2") && s2.has("Was #1"),
                 "Beating the old #1 shows the climb", expected: "#1, \"Your new best night, out of 2\", climb card with the old night \"Was #1\" now #2",
                 actual: s2.summary(), shot: climb)
        let secondId = box2.flow.result?.nightId ?? ""
        BB.wait(6) { BBFake.str(self.fake.rows("nights", where: "id", is: firstId).first?["rank_index"]) == "1" }
        f.expect(str(fake.rows("nights", where: "id", is: firstId).first?["rank_index"]) == "1"
                 && str(fake.rows("nights", where: "id", is: secondId).first?["rank_index"]) == "0",
                 "The server order follows the new ranking", expected: "new night rank_index 0, first night 1",
                 actual: "new \(str(fake.rows("nights", where: "id", is: secondId).first?["rank_index"])), first \(str(fake.rows("nights", where: "id", is: firstId).first?["rank_index"]))",
                 severity: "high")
        let lilia = fake.rows("stops", where: "name", is: "Lilia").first
        let carota = fake.rows("stops", where: "name", is: "Via Carota").first
        f.expect(str(carota?["category_rank"]) == "0" && str(lilia?["category_rank"]) == "1",
                 "Dinner order on the server: Via Carota above Lilia", expected: "Via Carota 0, Lilia 1",
                 actual: "Via Carota \(str(carota?["category_rank"])), Lilia \(str(lilia?["category_rank"]))", severity: "high")
        f.tap(s2, "Done", exact: true)
        BB.wait(2) { box2.flow.phase == "who" }
        BB.spin(1.5)
        f.step("Who was there: tap the Maya chip, type Jordan, Save")
        f.tap(s2, "Maya", exact: true)
        if !f.type(s2, "Jordan", into: "A name or nickname", what: "Or type a name") { box2.flow.person = "Jordan" }
        f.shot(s2, "who-tagged")
        f.tap(s2, "Save", exact: true)
        BB.wait(2) { box2.done }
        BB.wait(6) { self.fake.rows("night_tags", where: "night_id", is: secondId).contains { BBFake.str($0["tagged_user_id"]) == w.maya } }
        f.expect(fake.rows("night_tags", where: "night_id", is: secondId).contains { str($0["tagged_user_id"]) == w.maya },
                 "The @maya tag saves with the night", expected: "night_tags row for maya", actual: "none", severity: "high")
        f.expect(str(fake.rows("nights", where: "id", is: secondId).first?["person"]).contains("Jordan"),
                 "The typed person saves", expected: "person contains Jordan", actual: str(fake.rows("nights", where: "id", is: secondId).first?["person"]))
        f.expect(model.syncMessage == nil, "No sync error after the second night", expected: "no banner", actual: model.syncMessage ?? "")

        // Reload as on next launch: the same order comes back.
        let reloaded = loadedModel(nights: 2)
        f.step("Relaunch: load the library from the server")
        f.expect(reloaded.db.eveningRank == model.db.eveningRank && reloaded.db.catRanks[.dinner] == model.db.catRanks[.dinner],
                 "The ranking survives a relaunch", expected: "Same night order and Dinner order as on the phone",
                 actual: "phone \(model.db.eveningRank.map { model.db.evenings[$0]?.title ?? $0 }), server \(reloaded.db.eveningRank.map { reloaded.db.evenings[$0]?.title ?? $0 })",
                 severity: "high")
        let nights = BBScreen(NavigationStack { ScrollView { NightsView(model: reloaded) }.navigationTitle("Nights") })
        BB.spin(2)
        let list = f.shot(nights, "nights-list-after-relaunch", ax3: true)
        f.expect(nights.has("@maya") || nights.has("Maya"), "After a relaunch, the Nights list still shows who was tagged",
                 expected: "\"Birthday dinner\" shows @maya as tagged",
                 actual: "No tagged friend on the card. fetchNightTags embeds `tagged:users!night_tags_tagged_user_id_fkey(...)`, and `users` row level security (users_select_own) only returns your own row, so every other person's embed is null and the tag is dropped.",
                 severity: "medium", confidence: "medium-high",
                 note: "Tags made in this session still show (they're local). Reading names from public_profiles instead, as fetchTaggableFriends does, would fix it.", shot: list)
        nights.close()
    }

    // MARK: 3. Edit Night

    func test03EditNight() {
        begin(); defer { end() }
        let f = BBFlow("editnight")
        let w = seedWorld()
        let a = fake.addNight(owner: w.me, title: "Tacos and a long walk", person: "Sam", date: "2026-12-05", bucket: "loved", rankIndex: 0,
                              stops: [.init(name: "Los Tacos No. 1", category: "Dinner", bucket: "loved", rank: 0, time: 19 * 60),
                                      .init(name: "Bar Goto", category: "Drinks", bucket: "loved", rank: 0, time: 21 * 60),
                                      .init(name: "Le Bain", category: "Club", bucket: "fine", rank: 0, time: 23 * 60 + 30)])
        let b = fake.addNight(owner: w.me, title: "Quiet Tuesday", person: "Alex", date: "2026-12-01", bucket: "fine", rankIndex: 1,
                              stops: [.init(name: "Via Carota", category: "Dinner", bucket: "fine", rank: 1, time: 19 * 60),
                                      .init(name: "Dante", category: "Drinks", bucket: "fine", rank: 1, time: 21 * 60)])
        fake.addTag(night: a, tagged: w.maya, by: w.me)
        signIn(w.me, "casey")
        let model = loadedModel(nights: 2)
        f.expect(model.db.eveningRank == [a, b], "The library loads in rank order", expected: "Tacos first, Quiet Tuesday second",
                 actual: model.db.eveningRank.map { model.db.evenings[$0]?.title ?? $0 }.joined(separator: ", "), severity: "high")

        let flag = BBFlag()
        let s = BBScreen(BBEditHost(flag: flag, nightId: a, model: model))
        defer { s.close() }
        f.step("Open Edit Night on \"Tacos and a long walk\"")
        BB.spin(1.5)
        let open = f.shot(s, "open", ax3: true)
        f.expect(s.fieldText("e.g. Tacos and a long walk") == "Tacos and a long walk" && s.fieldText("A name or nickname") == "Sam",
                 "Fields open filled in", expected: "Name and Who with? filled",
                 actual: "name \(s.fieldText("e.g. Tacos and a long walk") ?? "nil"), person \(s.fieldText("A name or nickname") ?? "nil")", shot: open)
        if model.rerankEnabled {
            f.expect(s.has("#1 of 2 nights"), "The ranking line", expected: "\"#1 of 2 nights\"", actual: s.summary(), severity: "low")
        }
        f.expect(s.has("Tagged on Lore") && s.has("maya"), "Edit Night shows the friend tagged on this night",
                 expected: "\"Tagged on Lore\" with @maya (night_tags row exists)",
                 actual: "No tagged row. fetchNightTags' users embed comes back null for anyone but you under users_select_own, so the tag is dropped.",
                 severity: "medium", confidence: "medium-high", shot: open)

        f.type(s, "Tacos, then a long walk", into: "e.g. Tacos and a long walk", what: "What was the night?")
        f.type(s, "Sam and Alex", into: "A name or nickname", what: "Who with?")
        f.tap(s, "Highlight Bar Goto")
        f.tap(s, "Remove Le Bain")
        let edited = f.shot(s, "edited")
        f.expect(!s.has("Le Bain"), "A removed stop leaves the list", expected: "Le Bain gone", actual: s.summary(), shot: edited)
        f.tap(s, "Save changes")
        BB.wait(3) { !flag.on }
        f.expect(!flag.on, "Save closes Edit Night", expected: "closed", actual: "still open. \(s.summary(15))")
        run({ await model.serverWritesDone() })
        let nightRow = fake.rows("nights", where: "id", is: a).first
        f.expect(str(nightRow?["title"]) == "Tacos, then a long walk" && str(nightRow?["person"]) == "Sam and Alex",
                 "The new name and person save", expected: "title and person updated on the server",
                 actual: "title \(str(nightRow?["title"])), person \(str(nightRow?["person"]))", severity: "high")
        let stops = fake.rows("stops", where: "night_id", is: a)
        f.expect(!stops.contains { str($0["name"]) == "Le Bain" } && stops.count == 2, "The removed stop is deleted on the server",
                 expected: "2 stops left", actual: stops.map { str($0["name"]) }.joined(separator: ", "), severity: "high")
        f.expect(BBFake.bool(stops.first { str($0["name"]) == "Bar Goto" }?["highlight"]), "The new highlight saves",
                 expected: "Bar Goto highlight true", actual: "\(str(stops.first { str($0["name"]) == "Bar Goto" }?["highlight"]))")
        f.expect(model.syncMessage == nil, "No sync error after Save", expected: "no banner", actual: model.syncMessage ?? "")
        let reloaded = loadedModel(nights: 2)
        f.expect(reloaded.db.evenings[a]?.title == "Tacos, then a long walk" && reloaded.db.evenings[a]?.stopIds.count == 2,
                 "Edits survive a relaunch", expected: "new title, 2 stops", actual: "\(reloaded.db.evenings[a]?.title ?? "nil"), \(reloaded.db.evenings[a]?.stopIds.count ?? -1) stops", severity: "high")

        // Cancel keeps nothing.
        let flagC = BBFlag()
        let sc = BBScreen(BBEditHost(flag: flagC, nightId: b, model: model))
        defer { sc.close() }
        f.step("Open Edit Night on \"Quiet Tuesday\", change the name, then Cancel")
        f.type(sc, "Should not save", into: "e.g. Tacos and a long walk", what: "What was the night?")
        f.tap(sc, "Cancel", exact: true)
        BB.wait(2) { !flagC.on }
        BB.spin(0.5)
        f.expect(model.db.evenings[b]?.title == "Quiet Tuesday" && str(fake.rows("nights", where: "id", is: b).first?["title"]) == "Quiet Tuesday",
                 "Cancel keeps the night as it was", expected: "title unchanged", actual: "phone \(model.db.evenings[b]?.title ?? ""), server \(str(fake.rows("nights", where: "id", is: b).first?["title"]))")

        // Re-rank the second night above the first.
        guard model.rerankEnabled else { f.harness("re-rank is off (allowRerank 0); skipped"); return }
        let flagR = BBFlag()
        let sr = BBScreen(BBEditHost(flag: flagR, nightId: b, model: model))
        defer { sr.close() }
        f.step("Open Edit Night on \"Quiet Tuesday\" and tap Re-rank night")
        f.tap(sr, "Re-rank night")
        BB.wait(3) { sr.isPresentingSomething }
        BB.spin(0.8)
        f.shot(sr, "rerank-open", ax3: true)
        f.step("Gut take: Loved it, then pick Quiet Tuesday over the other night")
        sr.tap("Loved it")
        BB.spin(0.6)
        var rounds = 0
        while sr.has("Which was better?") && rounds < 6 {
            rounds += 1
            if rounds == 1 { f.shot(sr, "rerank-compare") }
            sr.tap(where: { $0.isButton && $0.label.contains("Quiet Tuesday") })
            BB.spin(0.5)
        }
        BB.wait(3) { !sr.isPresentingSomething }
        run({ await model.serverWritesDone() })
        f.shot(sr, "rerank-done")
        f.expect(model.db.eveningRank.first == b && str(fake.rows("nights", where: "id", is: b).first?["rank_index"]) == "0"
                 && str(fake.rows("nights", where: "id", is: a).first?["rank_index"]) == "1",
                 "Re-ranking a night moves it on the phone and the server", expected: "Quiet Tuesday #1 (rank_index 0), Tacos #2",
                 actual: "phone first: \(model.db.evenings[model.db.eveningRank.first ?? ""]?.title ?? "-"); server B \(str(fake.rows("nights", where: "id", is: b).first?["rank_index"])), A \(str(fake.rows("nights", where: "id", is: a).first?["rank_index"]))",
                 severity: "high")
        f.harness("Edit Night's \"Add a stop\" isn't driven: both ways in (typed name + Add stop, or a search row) call MapKit, which needs the network")
    }

    // MARK: 4. The reveal with scores unlocked

    func test04Reveal() {
        begin(); defer { end() }
        let f = BBFlow("reveal")
        let w = seedWorld()
        // Ten ranked nights with one stop each: night and stop scores are unlocked.
        let buckets = ["loved", "loved", "loved", "fine", "fine", "fine", "fine", "meh", "meh", "meh"]
        var ranks: [String: Int] = [:]
        for i in 0..<10 {
            let b = buckets[i]
            let r = ranks[b, default: 0]
            ranks[b] = r + 1
            fake.addNight(owner: w.me, title: "Night \(i + 1)", person: "Friend \(i + 1)", date: String(format: "2026-11-%02d", 20 - i),
                          bucket: b, rankIndex: i, stops: [.init(name: "Place \(i + 1)", category: "Drinks", bucket: b, rank: i)])
        }
        signIn(w.me, "casey")
        let auth = AuthModel()
        let model = loadedModel(nights: 10)
        f.expect(model.nightScoresVisible, "Ten ranked nights unlock night scores", expected: "scores visible",
                 actual: "nightScoresVisible false (\(model.nightsToUnlockScores) to go)", severity: "low")
        let box = BBFlowBox()
        box.flow.person = ""
        box.flow.title = "Jazz and dumplings"
        box.flow.phase = "log"
        box.flow.stops = [draft("Smalls", .drinks, 21 * 60)]
        let s = BBScreen(BBAddFlowHost(box: box, model: model, auth: auth))
        defer { s.close() }
        f.step("Log \"Jazz and dumplings\", one stop (Smalls)")
        f.tap(s, "Rank this night →")
        BB.wait(2) { box.flow.phase == "rank" }
        // Loved, better than #3 and #2 is no, ends between the loved nights.
        runRanking(f, s, box, plan: [("Smalls", "Loved it", true), ("Jazz and dumplings", "Loved it", true)])
        BB.wait(3) { box.flow.phase == "reveal" }
        let shot = f.shot(s, "reveal-scored", ax3: true)
        guard let result = box.flow.result else { f.harness("no reveal result; stopping"); return }
        let pos = result.position
        let scoreText = String(format: "%.1f", result.nightScore)
        f.expect(s.has("#\(pos)") && s.has(scoreText), "The reveal shows the rank and the score",
                 expected: "#\(pos) and the score \(scoreText)", actual: s.summary(), shot: shot)
        let id = model.db.eveningRank[pos - 1]
        BB.wait(5) { BBFake.str(self.fake.rows("nights", where: "id", is: id).first?["score"]) != nil }
        let saved = fake.rows("nights", where: "id", is: id).first
        let serverScore = Double(str(saved?["score"])) ?? -1
        f.expect(abs(serverScore - result.nightScore) < 0.05 && str(saved?["rank_index"]) == "\(pos - 1)",
                 "The server gets the same score and place the reveal shows",
                 expected: "score \(scoreText), rank_index \(pos - 1)", actual: "score \(str(saved?["score"])), rank_index \(str(saved?["rank_index"]))",
                 severity: "high")
        let shown = model.eveningScores[id] ?? -1
        f.expect(abs(shown - result.nightScore) < 0.05, "The Nights list score matches the reveal",
                 expected: scoreText, actual: String(format: "%.1f", shown))
        f.tap(s, "Share the card")
        BB.wait(3) { s.isPresentingSomething }
        BB.spin(1.5)
        f.shot(s, "share-card")
        f.expect(s.isPresentingSomething, "Share the card opens the card editor", expected: "card editor sheet", actual: "nothing opened", severity: "low")
    }

    // MARK: 5. Spots

    func test05Spots() {
        begin(); defer { end() }
        let f = BBFlow("spots")
        let w = seedWorld()
        fake.addNight(owner: w.me, title: "Tacos and a long walk", person: "Sam", date: "2026-12-05", bucket: "loved", rankIndex: 0,
                      stops: [.init(name: "Los Tacos No. 1", category: "Dinner", bucket: "loved", rank: 0, area: "Chelsea"),
                              .init(name: "Bar Goto", category: "Drinks", bucket: "loved", rank: 0, area: "Lower East Side")])
        fake.addNight(owner: w.me, title: "Quiet Tuesday", person: "Alex", date: "2026-12-01", bucket: "fine", rankIndex: 1,
                      stops: [.init(name: "Via Carota", category: "Dinner", bucket: "fine", rank: 1, area: "West Village"),
                              .init(name: "Dante", category: "Drinks", bucket: "meh", rank: 1)])
        signIn(w.me, "casey")
        let model = loadedModel(nights: 2)
        let s = BBScreen(NavigationStack { ScrollView { SpotsView(model: model) }.navigationTitle("Spots") })
        defer { s.close() }
        f.step("Profile → Spots")
        BB.spin(1.5)
        let shot = f.shot(s, "spots", ax3: true)
        f.expect(s.has("DINNER") && s.has("DRINKS") && s.has("Los Tacos No. 1") && s.has("Via Carota"), "Spots lists each category's places",
                 expected: "DINNER · 2 and DRINKS · 2 with their places", actual: s.summary(), shot: shot)
        f.expect(model.db.catRanks[.dinner]?.compactMap { model.db.items[$0]?.name } == ["Los Tacos No. 1", "Via Carota"],
                 "Dinner is in ranked order", expected: "Los Tacos No. 1, Via Carota",
                 actual: (model.db.catRanks[.dinner] ?? []).compactMap { model.db.items[$0]?.name }.joined(separator: ", "))
        f.expect(s.has("to go") || s.has("more") || s.has("spots"), "Spots says how many more to rank before scores show",
                 expected: "A score-unlock hint (4 of 10 stops ranked)", actual: s.summary(), severity: "low")
        f.tap(s, "Save to Want to try")
        BB.wait(4) { !self.fake.rows("want_to_do").isEmpty }
        f.shot(s, "saved-to-list")
        f.expect(fake.rows("want_to_do").count == 1, "The bookmark saves the place to Want to try",
                 expected: "1 want_to_do row", actual: "\(fake.rows("want_to_do").count) rows: \(fake.rows("want_to_do").map { str($0["place_name"]) })")
        f.step("Tap a spot (Via Carota)")
        let tapped = s.tap(where: { $0.label.contains("Via Carota") })
        BB.wait(3) { s.isPresentingSomething }
        if s.isPresentingSomething {
            BB.spin(1)
            let d = f.shot(s, "spot-detail", ax3: true)
            f.expect(s.has("Quiet Tuesday"), "The spot's page shows the night it was on", expected: "\"Quiet Tuesday\"", actual: s.summary(), shot: d)
        } else {
            f.harness("tapping a spot row (onTapGesture) through accessibility didn't open the sheet (\(tapped.rawValue)); drawing SpotDetailView directly")
            if let v = model.db.items.values.first(where: { $0.name == "Via Carota" }) {
                let flag = BBFlag()
                let d = BBScreen(BBSheetHost(flag: flag) { SpotDetailView(spot: v, model: model, isPresented: $0) })
                BB.spin(1.5)
                let shotD = f.shot(d, "spot-detail", ax3: true)
                f.expect(d.has("Quiet Tuesday"), "The spot's page shows the night it was on", expected: "\"Quiet Tuesday\"", actual: d.summary(), shot: shotD)
                d.close()
            }
        }
    }

    // MARK: 6. Friends: follow, accept, block, private account

    func test06Friends() {
        begin(); defer { end() }
        let f = BBFlow("friends")
        let w = seedWorld()
        fake.addFollow(w.me, w.riley)
        fake.addFollow(w.riley, w.me)
        signIn(w.me, "casey")

        let s = BBScreen(NavigationStack { FindFriendsView().navigationTitle("Find friends") })
        defer { s.close() }
        f.step("Profile → Find friends")
        f.shot(s, "find-friends", ax3: true)
        f.type(s, "sam", into: "Search", what: "the search box")
        BB.wait(4) { s.has("@sam") }
        f.shot(s, "search-sam")
        f.expect(s.has("@sam"), "Searching a username finds them", expected: "@sam in results", actual: s.summary())
        f.tap(s, "Follow", exact: true)
        BB.wait(4) { s.has("Following") }
        let followed = f.shot(s, "followed-sam")
        f.expect(fake.rows("follows", where: "follower_id", is: w.me).contains { str($0["following_id"]) == w.sam } && s.has("Following"),
                 "Follow on a public account follows straight away", expected: "pill says Following; follows row", actual: s.summary(), severity: "high", shot: followed)

        f.type(s, "jor", into: "Search", what: "the search box")
        BB.wait(4) { s.has("@jordan") }
        f.tap(s, "Follow", exact: true)
        BB.wait(4) { s.has("Requested") }
        let req = f.shot(s, "requested-jordan")
        f.expect(s.has("Requested") && fake.rows("follow_requests", where: "requester_id", is: w.me).count == 1,
                 "Follow on a private account sends a request", expected: "pill says Requested; follow_requests row", actual: s.summary(), severity: "high", shot: req)

        f.type(s, "a_", into: "Search", what: "the search box")
        BB.spin(1.5)
        let wild = f.shot(s, "search-underscore")
        f.expect(!s.has("@maya") && !s.has("@sam"), "Searching \"a_\" only finds usernames containing \"a_\"",
                 expected: "No users found for \"a_\"", actual: "Results include names without \"a_\": the query goes into `ilike.*a_*` unescaped, so _ matches any character. \(s.summary(12))",
                 severity: "low", confidence: "high", note: "Same for %. Escape LIKE wildcards in searchUsers.", shot: wild)

        let jp = BBScreen(FriendProfileSheet(root: FriendRef(id: w.jordan, username: "jordan", displayName: "Jordan", avatarURL: nil)))
        BB.spin(2)
        f.step("Open @jordan's profile")
        let jshot = f.shot(jp, "jordan-private-profile", ax3: true)
        f.expect(jp.has("Private account") && jp.has("Request sent") && !jp.has("Jordan's secret supper"),
                 "A private account you've asked to follow hides its nights", expected: "Private account, \"Request sent…\", no nights",
                 actual: jp.summary(), severity: "high", shot: jshot)
        jp.close()

        // Jordan accepts.
        signIn(w.jordan, "jordan")
        let rq = BBScreen(BBSheetHost(flag: BBFlag()) { FollowRequestsView(isPresented: $0) })
        BB.wait(4) { rq.has("@casey") }
        f.step("As jordan: Profile → Follow requests")
        let rqs = f.shot(rq, "jordan-requests", ax3: true)
        f.expect(rq.has("ASKING TO FOLLOW YOU") && rq.has("@casey"), "Jordan sees casey's request", expected: "casey under ASKING TO FOLLOW YOU",
                 actual: rq.summary(), shot: rqs)
        f.tap(rq, "Accept", exact: true)
        BB.wait(4) { self.fake.rows("follow_requests").isEmpty }
        BB.spin(0.8)
        let acc = f.shot(rq, "jordan-accepted")
        f.expect(fake.rows("follows", where: "follower_id", is: w.me).contains { str($0["following_id"]) == w.jordan } && !rq.has("@casey"),
                 "Accept turns the request into a follow and clears the row", expected: "casey follows jordan; row gone",
                 actual: rq.summary(), severity: "high", shot: acc)
        rq.close()

        // Back as casey: jordan's nights and the feed.
        signIn(w.me, "casey")
        let jp2 = BBScreen(FriendProfileSheet(root: FriendRef(id: w.jordan, username: "jordan", displayName: "Jordan", avatarURL: nil)))
        BB.wait(4) { jp2.has("Jordan's secret supper") }
        f.step("As casey: open @jordan's profile again")
        let j2 = f.shot(jp2, "jordan-after-accept")
        f.expect(jp2.has("Following") && jp2.has("Jordan's secret supper"), "After the accept, casey sees jordan's nights",
                 expected: "Following, and \"Jordan's secret supper\"", actual: jp2.summary(), severity: "high", shot: j2)
        jp2.close()

        let feed = BBScreen(ScrollView { FeedView(showScores: false) })
        BB.wait(5) { feed.has("Jordan's secret supper") }
        f.step("Feed")
        let fs = f.shot(feed, "feed", ax3: true)
        f.expect(feed.has("Jordan's secret supper") && feed.has("Sam's karaoke marathon") && feed.has("Maya's rooftop night"),
                 "The feed shows nights from everyone casey follows", expected: "jordan's, sam's, maya's and riley's nights",
                 actual: feed.summary(), severity: "high", shot: fs)
        feed.close()

        // Block riley through Report.
        let flag = BBFlag()
        let rep = BBScreen(BBSheetHost(flag: flag) { ReportSheet(target: .user(id: w.riley, name: "riley"), isPresented: $0) })
        f.step("Report @riley (Spam), then Block from the report sheet")
        f.shot(rep, "report", ax3: true)
        f.tap(rep, "Spam", exact: true)
        f.tap(rep, "Send report")
        BB.wait(4) { rep.has("Report sent.") }
        f.shot(rep, "report-sent")
        f.expect(fake.rows("reports").count == 1, "The report is sent", expected: "1 reports row", actual: "\(fake.rows("reports").count)")
        f.tap(rep, "Block @riley")
        BB.wait(4) { !flag.on }
        f.expect(fake.rows("blocks", where: "blocker_id", is: w.me).count == 1
                 && !fake.rows("follows").contains { (str($0["follower_id"]) == w.me && str($0["following_id"]) == w.riley) || (str($0["follower_id"]) == w.riley && str($0["following_id"]) == w.me) },
                 "Blocking removes the follows both ways", expected: "blocks row; no follows between casey and riley",
                 actual: "blocks \(fake.rows("blocks").count); follows \(fake.rows("follows").map { "\(str($0["follower_id"]).prefix(4))→\(str($0["following_id"]).prefix(4))" })", severity: "high")
        rep.close()

        let feed2 = BBScreen(ScrollView { FeedView(showScores: false) })
        BB.wait(5) { feed2.has("Jordan's secret supper") }
        let f2 = f.shot(feed2, "feed-after-block")
        f.expect(!feed2.has("Riley's late show"), "A blocked account's nights leave the feed", expected: "no Riley's late show",
                 actual: feed2.summary(), severity: "high", shot: f2)
        feed2.close()

        f.type(s, "ril", into: "Search", what: "the search box")
        BB.spin(2)
        let sr = f.shot(s, "search-blocked")
        f.expect(!s.has("@riley"), "A blocked account doesn't show in search", expected: "No users found", actual: s.summary(), shot: sr)

        let rp = BBScreen(FriendProfileSheet(root: FriendRef(id: w.riley, username: "riley", displayName: "Riley", avatarURL: nil)))
        BB.spin(2)
        f.step("Open @riley's profile (blocked)")
        let rps = f.shot(rp, "blocked-profile")
        f.expect(!rp.has("Couldn't load this profile"), "A blocked account's profile says it's blocked",
                 expected: "Something like \"You blocked @riley\" with a way to unblock",
                 actual: "\"Couldn't load this profile.\" with Try again (friend_profile returns no row across a block, which reads as a load failure). \(rp.summary(10))",
                 severity: "low", confidence: "medium", note: "Reachable from a feed card or tag opened before the block, or from Follow requests.", shot: rps)
        rp.close()

        // Riley's side: can't follow back.
        signIn(w.riley, "riley")
        let rs = BBScreen(NavigationStack { FindFriendsView() })
        f.step("As riley: search \"cas\" and tap Follow")
        rs.type("cas", into: "Search")
        BB.wait(4) { rs.has("@casey") }
        rs.tap("Follow", exact: true)
        BB.spin(1.5)
        let rsh = f.shot(rs, "blocked-side-follow")
        f.expect(!fake.rows("follows").contains { str($0["follower_id"]) == w.riley && str($0["following_id"]) == w.me },
                 "The blocked person can't follow back", expected: "No follow; a plain message", actual: rs.summary(), severity: "high", shot: rsh)
        rs.close()

        // Unblock.
        signIn(w.me, "casey")
        let bl = BBScreen(BBSheetHost(flag: BBFlag()) { BlockedUsersView(isPresented: $0) })
        BB.wait(4) { bl.has("@riley") }
        f.step("Settings → Blocked people → Unblock @riley")
        f.shot(bl, "blocked-list", ax3: true)
        f.tap(bl, "Unblock @riley")
        BB.wait(4) { self.fake.rows("blocks").isEmpty }
        let ub = f.shot(bl, "unblocked")
        f.expect(fake.rows("blocks").isEmpty && !bl.has("@riley"), "Unblock removes the block and the row", expected: "no blocks; empty list",
                 actual: bl.summary(), shot: ub)
        f.expect(!SupabaseAPI.shared.isBlocked(w.riley), "The phone forgets the block too", expected: "isBlocked false", actual: "still blocked locally")
        bl.close()

        // Unfollow jordan (private) from the profile: confirm first.
        let jp3 = BBScreen(FriendProfileSheet(root: FriendRef(id: w.jordan, username: "jordan", displayName: "Jordan", avatarURL: nil)))
        BB.wait(4) { jp3.has("Following") }
        f.step("Open @jordan, tap Following (private account: asks first)")
        f.tap(jp3, "Following", exact: true)
        BB.spin(1)
        let conf = f.shot(jp3, "unfollow-confirm")
        if jp3.has("Unfollow @jordan?"), f.tap(jp3, "Unfollow", exact: true) {
            BB.wait(4) { !self.fake.rows("follows").contains { BBFake.str($0["follower_id"]) == w.me && BBFake.str($0["following_id"]) == w.jordan } }
            f.shot(jp3, "unfollowed")
            f.expect(!fake.rows("follows").contains { str($0["follower_id"]) == w.me && str($0["following_id"]) == w.jordan } && !jp3.has("Jordan's secret supper"),
                     "Unfollowing a private account hides its nights again", expected: "no follow; nights hidden", actual: jp3.summary(), shot: conf)
        } else {
            f.harness("the unfollow confirmation didn't show or isn't reachable. \(jp3.summary(10))")
        }
        jp3.close()
    }

    // MARK: 7. Settings

    func test07Settings() {
        begin(); defer { end() }
        let f = BBFlow("settings")
        let w = seedWorld()
        signIn(w.me, "casey")
        let auth = AuthModel()
        let profile = ProfileModel()
        let privacy = AccountPrivacyModel()
        let flag = BBFlag()
        let s = BBScreen(BBSheetHost(flag: flag) { SettingsView(auth: auth, profile: profile, privacy: privacy, isPresented: $0) })
        defer { s.close() }
        BB.wait(4) { s.has("casey@example.com") && privacy.available }
        f.step("Profile → gear (Settings)")
        let open = f.shot(s, "settings", ax3: true)
        f.expect(s.has("casey@example.com"), "Settings shows the signed-in email", expected: "casey@example.com", actual: s.summary(), shot: open)
        f.expect(privacy.available, "The Private account switch is usable", expected: "enabled", actual: privacy.note ?? "not available")

        f.tap(s, "Private account")
        BB.wait(4) { privacy.isPrivate }
        let priv = f.shot(s, "private-on")
        f.expect(privacy.isPrivate && BBFake.bool(fake.rows("users", where: "id", is: w.me).first?["is_private"]),
                 "Private account turns on", expected: "switch on; users.is_private true; footer about approving followers",
                 actual: "switch \(privacy.isPrivate), server \(str(fake.rows("users", where: "id", is: w.me).first?["is_private"])), \(privacy.failure ?? "")", severity: "high", shot: priv)

        f.step("As sam: follow casey while casey is private")
        signIn(w.sam, "sam")
        var answer: FollowState? = nil
        run({ answer = try? await SupabaseAPI.shared.follow(w.me) })
        f.expect(answer == .requested, "Following a private account asks", expected: "requested", actual: "\(String(describing: answer))", severity: "high")
        signIn(w.me, "casey")
        run({ await privacy.refreshRequests() })
        BB.spin(0.5)
        f.shot(s, "private-with-request")
        f.step("As casey: turn Private account off")
        f.tap(s, "Private account")
        BB.wait(4) { !privacy.isPrivate }
        BB.spin(0.5)
        f.shot(s, "private-off")
        f.expect(fake.rows("follows").contains { str($0["follower_id"]) == w.sam && str($0["following_id"]) == w.me } && fake.rows("follow_requests").isEmpty,
                 "Going public lets waiting requests in", expected: "sam follows casey; no requests left",
                 actual: "follows \(fake.rows("follows").count), requests \(fake.rows("follow_requests").count)", severity: "medium")

        fake.privateEnforced = false
        f.step("Server without the private-account rules applied (LORE2): turn Private account on")
        f.tap(s, "Private account")
        BB.wait(4) { privacy.failure != nil }
        let unavailable = f.shot(s, "private-unavailable")
        f.expect(!privacy.isPrivate && s.has("Private accounts aren't switched on yet."), "When the server can't do private accounts, the switch says so and stays off",
                 expected: "switch off; \"Private accounts aren't switched on yet.\"", actual: "switch \(privacy.isPrivate). \(s.summary(15))", shot: unavailable)
        fake.privateEnforced = true

        f.tap(s, "Blocked people")
        BB.wait(3) { s.isPresentingSomething }
        BB.spin(1)
        let bl = f.shot(s, "blocked-people-empty")
        f.expect(s.has("You haven't blocked anyone."), "Blocked people with nobody blocked", expected: "empty-state line", actual: s.summary(), shot: bl)
        s.tap("Done", exact: true)
        BB.wait(2) { !s.isPresentingSomething }

        f.tap(s, "Edit profile")
        BB.wait(3) { s.isPresentingSomething }
        BB.wait(3) { profile.loaded }
        BB.spin(0.8)
        f.shot(s, "edit-profile", ax3: true)
        f.type(s, "Casey R.", into: "Your name", what: "Your name")
        f.tap(s, "Save profile")
        BB.wait(4) { BBFake.str(self.fake.rows("users", where: "id", is: w.me).first?["display_name"]) == "Casey R." }
        f.expect(str(fake.rows("users", where: "id", is: w.me).first?["display_name"]) == "Casey R.", "Edit profile saves the name",
                 expected: "display_name Casey R.", actual: str(fake.rows("users", where: "id", is: w.me).first?["display_name"]))
        if s.isPresentingSomething { s.tap("Cancel", exact: true); BB.wait(2) { !s.isPresentingSomething } }

        f.tap(s, "Log out", exact: true)
        BB.spin(1)
        let lo = f.shot(s, "log-out-confirm")
        if s.has("Log out of Lore?"), f.tap(s, "Log out", exact: true) {
            BB.wait(3) { !auth.isLoggedIn }
            f.expect(!auth.isLoggedIn && !SupabaseAPI.shared.isLoggedIn, "Log out signs out", expected: "logged out, session cleared",
                     actual: "isLoggedIn \(auth.isLoggedIn)", severity: "high", shot: lo)
        } else {
            f.harness("the log-out confirmation didn't show or isn't reachable through accessibility. \(s.summary(10))")
        }
    }

    // MARK: 8. Delete account

    func test08DeleteAccount() {
        begin(); defer { end() }
        let f = BBFlow("delete")
        let w = seedWorld()
        let night = fake.addNight(owner: w.me, title: "Tacos and a long walk", person: "Sam", date: "2026-12-05", bucket: "loved", rankIndex: 0,
                                  stops: [.init(name: "Los Tacos No. 1", category: "Dinner", bucket: "loved", rank: 0)])
        fake.addFollow(w.sam, w.me)
        fake.addTag(night: w.mayaNight, tagged: w.me, by: w.maya)
        fake.addStorageObject(bucket: "night-photos", name: "\(w.me)/\(night)/1.jpg")
        fake.addStorageObject(bucket: "avatars", name: "\(w.me)/avatar_1.jpg")
        signIn(w.me, "casey")
        let auth = AuthModel()
        let flag = BBFlag()
        let s = BBScreen(BBSheetHost(flag: flag) { DeleteAccountView(auth: auth, isPresented: $0) })
        defer { s.close() }
        f.step("Settings → Delete account")
        f.shot(s, "warning", ax3: true)
        f.tap(s, "Continue →")
        BB.wait(3) { s.has("Last check") }
        let confirm = f.shot(s, "confirm", ax3: true)
        f.expect(s.isDisabled("Delete my account") == true, "Delete stays off until the username is typed",
                 expected: "disabled", actual: "\(String(describing: s.isDisabled("Delete my account")))", severity: "high", shot: confirm)

        f.step("The file listing fails once (server error)")
        fake.inject("POST", "/rest/v1/rpc/list_my_account_files", status: 500, body: #"{"code":"XX000","message":"boom"}"#)
        f.type(s, "@Casey ", into: "Your username", what: "the confirm field")
        f.tap(s, "Delete my account")
        BB.wait(6) { !s.has("Deleting") }
        let failed = f.shot(s, "delete-failed")
        f.expect(auth.isLoggedIn && fake.authUserExists(id: w.me) && s.has("nothing was deleted"),
                 "A failed delete keeps everything and says so", expected: "Still signed in; \"Couldn't delete your account, so nothing was deleted. Try again.\"",
                 actual: "signed in \(auth.isLoggedIn), account \(fake.authUserExists(id: w.me)). \(s.summary(12))", severity: "high", shot: failed)

        f.step("Tap Delete my account again")
        f.tap(s, "Delete my account")
        BB.wait(8) { !auth.isLoggedIn }
        let gone = f.shot(s, "deleted")
        f.expect(!auth.isLoggedIn && !SupabaseAPI.shared.isLoggedIn, "Deleting signs out and returns to login", expected: "logged out",
                 actual: "isLoggedIn \(auth.isLoggedIn). \(s.summary(10))", severity: "high", shot: gone)
        let leftovers = ["users", "nights", "stops", "follows", "night_tags", "invites"].map { t -> String in
            let n = fake.rows(t).filter { r in r.values.contains { BBFake.str($0)?.lowercased() == w.me.lowercased() } }.count
                + (t == "stops" ? fake.rows("stops", where: "night_id", is: night).count : 0)
            return "\(t): \(n)"
        }
        let files = fake.storage.values.flatMap { $0 }.filter { $0.hasPrefix(w.me) }
        f.expect(!fake.authUserExists(id: w.me) && leftovers.allSatisfy { $0.hasSuffix(": 0") } && files.isEmpty,
                 "Everything of the account is gone on the server", expected: "no login, rows or files left",
                 actual: "login \(fake.authUserExists(id: w.me)); \(leftovers.joined(separator: ", ")); files \(files)", severity: "high")
        f.expect(UserDefaults.standard.string(forKey: "sb.uid") == nil, "The phone forgets the account", expected: "no stored session",
                 actual: "sb.uid still set")

        f.step("Sign up again with the same email")
        let auth2 = AuthModel()
        var err: String? = "not run"
        run({ err = await auth2.signUp(email: "casey@example.com", password: "hunter22", username: "casey", phone: nil, inviteCode: "MAYA2345") })
        f.expect(err == nil && auth2.isLoggedIn, "The email and username are free again", expected: "new account created",
                 actual: err ?? "not logged in", severity: "medium")
    }
}
