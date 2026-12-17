import Foundation
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

// Bug bash demo data: a small, believable Lore world for the weekend bug bash.
//
// LOCAL ONLY. The data goes into the in-memory fake backend from the "[Do not merge] Bug bash
// harness" PR (#144, BugBashFakeBackend.swift), which answers every request the test host makes
// on the simulator. Nothing is ever written to a real database. `seed` refuses to run unless the
// app's Supabase base is the fake's own host (https://lore-test.invalid, see TestHost in
// SupabaseAPI.swift) and the fake is running, so a session it hands out can never be sent to
// the live project. See scripts/bugbash/README.md for the accounts and how to use them.

enum BBDemo {
    /// Every demo account's password. It only works against the in-memory fake.
    static let password = "bugbash1"

    /// The live project's ref. A base that names it is refused, whatever its host claims.
    static let liveProjectRef = "uuvmkntzriiwnrqbjdtg"

    enum Refusal: Error, Equatable, CustomStringConvertible {
        /// The base points at the live Supabase project.
        case liveProject(String)
        /// The base isn't the in-memory fake's host, so the app's requests wouldn't reach the fake.
        case notTheFake(String)
        /// The fake isn't started, so nothing would catch the app's requests.
        case fakeNotRunning
        /// The fake refused a row while seeding (a bug in this file or a change in the fake).
        case seedFailed(String)

        var description: String {
            switch self {
            case .liveProject(let b): return "Refusing to seed: \(b) is a hosted Supabase project, not this machine."
            case .notTheFake(let b): return "Refusing to seed: \(b) isn't the in-memory fake (\(TestHost.supabaseBase))."
            case .fakeNotRunning: return "Refusing to seed: the in-memory fake isn't running."
            case .seedFailed(let s): return "The fake refused a demo row: \(s)"
            }
        }
    }

    /// Nil when `base` is the in-memory fake's host; otherwise why it can't be seeded.
    static func refusal(forBase base: String) -> Refusal? {
        if base.lowercased().contains(liveProjectRef) || base.lowercased().contains("supabase.co") {
            return .liveProject(base)
        }
        guard let url = URL(string: base), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              BBNetGuard.isFakeHost(url) else { return .notTheFake(base) }
        return nil
    }

    // MARK: Accounts

    struct Account {
        let username: String
        let displayName: String
        let isPrivate: Bool
        /// What this account is for in the bug bash plan.
        let role: String
        var email: String { "\(username)@example.com" }
    }

    static let accounts: [Account] = [
        Account(username: "casey", displayName: "Casey", isPrivate: false,
                role: "Main tester. 12 ranked nights (scores, Year in review, weekly recap unlocked), follows maya, riley and dana, has blocked spammy"),
        Account(username: "maya", displayName: "Maya", isPrivate: false,
                role: "Casey's inviter and close friend. Tagged casey on a night casey hasn't ranked; ranked her own copy of casey's best night"),
        Account(username: "riley", displayName: "Riley", isPrivate: false,
                role: "Mutual follow with casey; liked and commented on casey's best night. Use for Report and Block"),
        Account(username: "sam", displayName: "Sam", isPrivate: false,
                role: "Follows casey; casey doesn't follow back (Follow from search or Suggested)"),
        Account(username: "jordan", displayName: "Jordan", isPrivate: true,
                role: "Private account casey doesn't follow: nights hidden, Follow sends a request"),
        Account(username: "dana", displayName: "Dana", isPrivate: true,
                role: "Private account with two requests waiting (priya, sam). Log in as dana to Accept and Decline"),
        Account(username: "priya", displayName: "Priya", isPrivate: false,
                role: "Has asked to follow dana; follows maya"),
        Account(username: "leo", displayName: "Leo", isPrivate: false,
                role: "Brand-new account: no nights, onboarding not done, Get started card, empty states. Asked to follow jordan"),
        Account(username: "spammy", displayName: "Spammy", isPrivate: false,
                role: "Already blocked by casey (Settings → Blocked people → Unblock)"),
    ]

    static func account(_ username: String) -> Account? { accounts.first { $0.username == username } }

    /// Fixed invite codes, so a tester can sign up a fresh account with a friend's code.
    static let inviteCodes = ["casey": "CASEY234", "maya": "MAYA2345", "leo": "LEOLEO23"]

    // MARK: World

    struct World {
        /// username → user id
        var ids: [String: String] = [:]
        /// A short key → night id, for the nights the plan and tests point at.
        var nights: [String: String] = [:]
        func id(_ username: String) -> String { ids[username] ?? "" }
    }

    struct Stop {
        let name: String
        let category: String
        let area: String
        let minutes: Int
        var star = false
    }

    struct Night {
        let key: String
        let title: String
        let person: String
        let daysAgo: Int
        let bucket: String
        let stops: [Stop]
    }

    /// Casey's nights, best first (rank_index 0 is the best). Buckets run loved, fine, meh, as the
    /// ranking keeps them.
    static let caseyNights: [Night] = [
        Night(key: "casey-best", title: "Birthday at Lilia", person: "Maya", daysAgo: 2, bucket: "loved", stops: [
            Stop(name: "Lilia", category: "Dinner", area: "Williamsburg", minutes: 19 * 60, star: true),
            Stop(name: "Bar Goto", category: "Drinks", area: "Lower East Side", minutes: 21 * 60 + 30),
            Stop(name: "Le Bain", category: "Club", area: "Meatpacking", minutes: 23 * 60 + 30)]),
        Night(key: "casey-jazz", title: "Jazz and dumplings", person: "Alex", daysAgo: 9, bucket: "loved", stops: [
            Stop(name: "Joe's Shanghai", category: "Dinner", area: "Chinatown", minutes: 19 * 60),
            Stop(name: "Smalls Jazz Club", category: "Activity", area: "West Village", minutes: 21 * 60 + 30, star: true)]),
        Night(key: "casey-rooftop", title: "Rooftop with Maya", person: "Maya", daysAgo: 16, bucket: "loved", stops: [
            Stop(name: "Lucali", category: "Dinner", area: "Carroll Gardens", minutes: 18 * 60),
            Stop(name: "Westlight", category: "Drinks", area: "Williamsburg", minutes: 20 * 60 + 30, star: true)]),
        Night(key: "casey-karaoke", title: "Karaoke till 2", person: "Sam and Kim", daysAgo: 23, bucket: "loved", stops: [
            Stop(name: "Veselka", category: "Dinner", area: "East Village", minutes: 20 * 60),
            Stop(name: "Sing Sing", category: "Activity", area: "East Village", minutes: 22 * 60, star: true)]),
        Night(key: "casey-tuesday", title: "Quiet Tuesday", person: "Alex", daysAgo: 30, bucket: "fine", stops: [
            Stop(name: "Via Carota", category: "Dinner", area: "West Village", minutes: 19 * 60),
            Stop(name: "Dante", category: "Drinks", area: "West Village", minutes: 21 * 60)]),
        Night(key: "casey-comedy", title: "Comedy and pizza", person: "Riley", daysAgo: 37, bucket: "fine", stops: [
            Stop(name: "Joe's Pizza", category: "Dinner", area: "Greenwich Village", minutes: 19 * 60),
            Stop(name: "Comedy Cellar", category: "Activity", area: "Greenwich Village", minutes: 21 * 60, star: true)]),
        Night(key: "casey-coffee", title: "Coffee crawl", person: "Priya", daysAgo: 44, bucket: "fine", stops: [
            Stop(name: "Devoción", category: "Coffee", area: "Williamsburg", minutes: 10 * 60),
            Stop(name: "Abraço", category: "Coffee", area: "East Village", minutes: 12 * 60)]),
        Night(key: "casey-work", title: "Work drinks", person: "Team", daysAgo: 51, bucket: "fine", stops: [
            Stop(name: "The Dead Rabbit", category: "Drinks", area: "Financial District", minutes: 18 * 60)]),
        Night(key: "casey-museum", title: "Museum date", person: "Jules", daysAgo: 58, bucket: "fine", stops: [
            Stop(name: "The Met", category: "Activity", area: "Upper East Side", minutes: 14 * 60),
            Stop(name: "Sant Ambroeus", category: "Coffee", area: "Upper East Side", minutes: 16 * 60 + 30)]),
        Night(key: "casey-loud", title: "Too loud", person: "Sam", daysAgo: 65, bucket: "meh", stops: [
            Stop(name: "Webster Hall", category: "Club", area: "East Village", minutes: 23 * 60)]),
        Night(key: "casey-burgers", title: "Rainy burgers", person: "Alex", daysAgo: 72, bucket: "meh", stops: [
            Stop(name: "Shake Shack", category: "Dinner", area: "Madison Square", minutes: 19 * 60)]),
        Night(key: "casey-line", title: "Long line, short night", person: "Kim", daysAgo: 79, bucket: "meh", stops: [
            Stop(name: "Marquee", category: "Club", area: "Chelsea", minutes: 23 * 60 + 30)]),
    ]

    /// Friends' nights. Each has one stop; their order is their rank.
    static let friendNights: [(owner: String, night: Night)] = [
        ("maya", Night(key: "maya-crawl", title: "Maya's birthday crawl", person: "Casey", daysAgo: 5, bucket: "loved", stops: [
            Stop(name: "Dhamaka", category: "Dinner", area: "Lower East Side", minutes: 19 * 60, star: true),
            Stop(name: "Attaboy", category: "Drinks", area: "Lower East Side", minutes: 22 * 60)])),
        ("maya", Night(key: "maya-gallery", title: "Gallery hop", person: "Ines", daysAgo: 12, bucket: "fine", stops: [
            Stop(name: "David Zwirner", category: "Activity", area: "Chelsea", minutes: 17 * 60)])),
        ("maya", Night(key: "maya-brunch", title: "Too much brunch", person: "Ines", daysAgo: 20, bucket: "meh", stops: [
            Stop(name: "Sadelle's", category: "Dinner", area: "SoHo", minutes: 11 * 60)])),
        ("riley", Night(key: "riley-show", title: "Riley's late show", person: "Pat", daysAgo: 4, bucket: "loved", stops: [
            Stop(name: "Comedy Cellar", category: "Activity", area: "Greenwich Village", minutes: 22 * 60, star: true)])),
        ("riley", Night(key: "riley-tacos", title: "Taco Tuesday", person: "Pat", daysAgo: 11, bucket: "fine", stops: [
            Stop(name: "Los Tacos No. 1", category: "Dinner", area: "Chelsea", minutes: 19 * 60)])),
        ("sam", Night(key: "sam-karaoke", title: "Sam's karaoke marathon", person: "Kim", daysAgo: 3, bucket: "loved", stops: [
            Stop(name: "Sing Sing", category: "Activity", area: "East Village", minutes: 22 * 60, star: true)])),
        ("jordan", Night(key: "jordan-supper", title: "Jordan's secret supper", person: "Lee", daysAgo: 6, bucket: "loved", stops: [
            Stop(name: "Dhamaka", category: "Dinner", area: "Lower East Side", minutes: 20 * 60)])),
        ("dana", Night(key: "dana-opera", title: "Dana at the opera", person: "Mo", daysAgo: 8, bucket: "loved", stops: [
            Stop(name: "The Met Opera", category: "Activity", area: "Lincoln Square", minutes: 19 * 60 + 30)])),
        ("priya", Night(key: "priya-dumplings", title: "Priya's dumpling run", person: "Raj", daysAgo: 7, bucket: "fine", stops: [
            Stop(name: "Nom Wah", category: "Dinner", area: "Chinatown", minutes: 13 * 60)])),
        ("spammy", Night(key: "spammy-night", title: "BUY FOLLOWERS NOW", person: "-", daysAgo: 1, bucket: "meh", stops: [
            Stop(name: "Nowhere", category: "Other", area: "", minutes: 12 * 60)])),
    ]

    // MARK: Seeding

    /// Fills the in-memory fake with the demo world. Throws, and seeds nothing, unless `base` is
    /// the fake's own host and the fake is running.
    @discardableResult
    static func seed(_ fake: BBFake = .shared, base: String = SupabaseAPI.shared.baseURL,
                     today: Date = Date()) throws -> World {
        if let refusal = refusal(forBase: base) { throw refusal }
        guard fake.isActive else { throw Refusal.fakeNotRunning }

        var w = World()
        // Accounts. maya invited casey; casey invited leo.
        w.ids["maya"] = fake.addUser(username: "maya", email: "maya@example.com", password: password,
                                     inviteCode: inviteCodes["maya"], displayName: "Maya")
        for a in accounts where a.username != "maya" {
            let inviter = a.username == "leo" ? w.ids["casey"] : w.ids["maya"]
            w.ids[a.username] = fake.addUser(username: a.username, email: a.email, password: password,
                                             isPrivate: a.isPrivate, inviteCode: inviteCodes[a.username],
                                             displayName: a.displayName, invitedBy: inviter)
        }

        // Casey's nights, with every stop's place in its category worked out the way the
        // ranking keeps it: bucket first (loved, fine, meh), then the night's own order.
        var nextCategoryRank: [String: Int] = [:]
        let caseyCounts = Dictionary(grouping: caseyNights, by: \.bucket).mapValues(\.count)
        var caseyInBucket: [String: Int] = [:]
        for (i, n) in caseyNights.enumerated() {
            let p = caseyInBucket[n.bucket, default: 0]
            caseyInBucket[n.bucket] = p + 1
            let stops = n.stops.map { s -> BBFake.SeedStop in
                let r = nextCategoryRank[s.category, default: 0]
                nextCategoryRank[s.category] = r + 1
                return BBFake.SeedStop(name: s.name, category: s.category, bucket: n.bucket, rank: r,
                                       highlight: s.star, time: s.minutes, area: s.area)
            }
            w.nights[n.key] = fake.addNight(owner: w.id("casey"), title: n.title, person: n.person,
                                             date: day(n.daysAgo, from: today), bucket: n.bucket,
                                             rankIndex: i,
                                             score: score(bucket: n.bucket, position: p, of: caseyCounts[n.bucket] ?? 1),
                                             stops: stops)
        }

        // Friends' nights.
        var friendRank: [String: Int] = [:]
        for (owner, n) in friendNights {
            var i = friendRank[owner, default: 0]
            // Maya's #2 is her copy of casey's best night, posted below.
            if owner == "maya" && i == 1 { i = 2 }
            friendRank[owner] = i + 1
            let stops = n.stops.enumerated().map { j, s in
                BBFake.SeedStop(name: s.name, category: s.category, bucket: n.bucket, rank: i + j,
                                highlight: s.star, time: s.minutes, area: s.area.isEmpty ? nil : s.area)
            }
            // Maya has two loved nights (her crawl, then her copy of casey's best); everyone else
            // has one night per bucket.
            let crowded = owner == "maya" && n.bucket == "loved"
            w.nights[n.key] = fake.addNight(owner: w.id(owner), title: n.title, person: n.person,
                                             date: day(n.daysAgo, from: today), bucket: n.bucket,
                                             rankIndex: i, score: score(bucket: n.bucket, position: 0, of: crowded ? 2 : 1),
                                             stops: stops)
        }

        // Follows and requests.
        for (a, b) in [("casey", "maya"), ("casey", "riley"), ("casey", "dana"),
                       ("maya", "casey"), ("riley", "casey"), ("sam", "casey"),
                       ("priya", "maya"), ("leo", "casey"), ("maya", "dana")] {
            fake.addFollow(w.id(a), w.id(b))
        }
        fake.addRequest(w.id("priya"), w.id("dana"))
        fake.addRequest(w.id("sam"), w.id("dana"))
        fake.addRequest(w.id("leo"), w.id("jordan"))

        // Tags: casey tagged maya on the best night; maya tagged casey on her crawl (which casey
        // hasn't ranked, so the feed offers "Rank it too").
        fake.addTag(night: w.nights["casey-best"]!, tagged: w.id("maya"), by: w.id("casey"))
        fake.addTag(night: w.nights["casey-rooftop"]!, tagged: w.id("maya"), by: w.id("casey"))
        fake.addTag(night: w.nights["maya-crawl"]!, tagged: w.id("casey"), by: w.id("maya"))

        // The rest goes through the fake's own PostgREST, as each account, so its row level
        // security and insert rules apply.
        // Maya's own ranked copy of casey's best night (compare with friends).
        w.nights["maya-copy-of-casey-best"] = UUID().uuidString.lowercased()
        try post(fake, base, "nights", as: w.id("maya"), [
            "id": w.nights["maya-copy-of-casey-best"]!, "user_id": w.id("maya"),
            "title": "Birthday at Lilia", "person": "Casey", "date": day(2, from: today),
            "bucket": "loved", "rank_index": 1, "score": score(bucket: "loved", position: 1, of: 2),
            "tagged_from_night_id": w.nights["casey-best"]!])
        let best = w.nights["casey-best"]!
        try post(fake, base, "night_likes", as: w.id("maya"), ["night_id": best, "user_id": w.id("maya")])
        try post(fake, base, "night_likes", as: w.id("riley"), ["night_id": best, "user_id": w.id("riley")])
        try post(fake, base, "night_comments", as: w.id("maya"),
                 ["night_id": best, "user_id": w.id("maya"), "body": "Best night of the year!"])
        try post(fake, base, "night_comments", as: w.id("riley"),
                 ["night_id": best, "user_id": w.id("riley"), "body": "Le Bain at 11:30 is a choice"])
        try post(fake, base, "want_to_do", as: w.id("casey"),
                 ["user_id": w.id("casey"), "place_name": "Dhamaka", "note": "Maya says get the goat"])
        try post(fake, base, "want_to_do", as: w.id("casey"),
                 ["user_id": w.id("casey"), "place_name": "Bemelmans Bar"])
        try post(fake, base, "blocks", as: w.id("casey"),
                 ["blocker_id": w.id("casey"), "blocked_id": w.id("spammy")])
        return w
    }

    /// A saved night score inside its bucket's band (RankingConfig.standard: loved 6.8-10,
    /// fine 3.4-6.7, meh 0-3.3), best first: the `position`-th of `count` in that bucket.
    /// The app writes one on every save; without it a friend's night shows 0.0 in the feed.
    static func score(bucket: String, position: Int, of count: Int) -> Double {
        let c = RankingConfig.standard
        let (low, high): (Double, Double) = bucket == "loved" ? (c.lovedLow, c.lovedHigh)
            : bucket == "fine" ? (c.fineLow, c.fineHigh) : (c.mehLow, c.mehHigh)
        let step = count > 1 ? (high - low) / Double(count - 1) : 0
        return ((high - step * Double(position)) * 10).rounded() / 10
    }

    /// "yyyy-MM-dd", `daysAgo` days before `today`, in the phone's time zone (as FlowState.date).
    static func day(_ daysAgo: Int, from today: Date) -> String {
        let cal = Calendar.current
        let d = cal.date(byAdding: .day, value: -daysAgo, to: today) ?? today
        let f = DateFormatter()
        f.calendar = cal
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    /// One POST to the fake's PostgREST as `uid`, answered in process. Never touches the network.
    private static func post(_ fake: BBFake, _ base: String, _ table: String, as uid: String,
                             _ row: [String: Any]) throws {
        guard let url = URL(string: base + "/rest/v1/" + table) else { throw Refusal.notTheFake(base) }
        var rq = URLRequest(url: url)
        rq.httpMethod = "POST"
        rq.setValue("Bearer \(fake.session(for: uid).access)", forHTTPHeaderField: "Authorization")
        rq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = try JSONSerialization.data(withJSONObject: row)
        let reply = fake.handle(rq, body: body)
        guard reply.status == 201 else {
            throw Refusal.seedFailed("\(table) \(reply.status) \(String(data: reply.data, encoding: .utf8) ?? "")")
        }
    }

    // MARK: The phone

    /// Stores a session for `username` the way sign-in does (as the #144 flows' signIn).
    static func signIn(_ fake: BBFake = .shared, _ w: World, as username: String) {
        let uid = w.id(username)
        let s = fake.session(for: uid)
        let d = UserDefaults.standard
        d.set(s.access, forKey: "sb.access")
        d.set(s.refresh, forKey: "sb.refresh")
        d.set(uid, forKey: "sb.uid")
        d.set(username, forKey: "sb.username")
        d.removeObject(forKey: "sb.blocked")
        d.removeObject(forKey: "sb.invite")
    }

    /// Marks onboarding done for every account but leo, who is the brand-new one.
    static func prepareDevice(_ w: World) {
        for (name, id) in w.ids where name != "leo" {
            UserDefaults.standard.set(true, forKey: "onboardingDone.\(id)")
        }
    }

    /// Forgets what `prepareDevice` and the app stored per demo account.
    static func forgetDevice(_ w: World) {
        for id in w.ids.values { UserDefaults.standard.removeObject(forKey: "onboardingDone.\(id)") }
    }

    /// BBScreen pins SwiftUI's Dynamic Type to .large (for the screenshots). A manual session
    /// passes the simulator's text size here so `--xl` and Settings → Larger Text take effect.
    @MainActor
    static func followTextSize(_ s: BBScreen, category: UIContentSizeCategory) {
        let size = DynamicTypeSize(category) ?? .large
        if s.box.size != size { s.box.size = size }
    }

    // MARK: Manual session

    struct ManualSession: Equatable {
        var minutes: Double
        var account: String
    }

    /// The file `run-bugbash-sim.sh --manual` writes: "<minutes> [account]".
    static var manualSessionFile: URL { BB.outDir.appendingPathComponent("manual-session.txt") }

    /// A manual session is asked for by LORE_BUGBASH_MANUAL_MINUTES (xcodebuild passes
    /// TEST_RUNNER_LORE_BUGBASH_MANUAL_MINUTES through) or by the file above. Nil otherwise, so
    /// ordinary test runs and CI skip it. Minutes are kept to 1...180; an unknown account is casey.
    static func manualSession(environment env: [String: String], fileText: String?) -> ManualSession? {
        let raw = env["LORE_BUGBASH_MANUAL_MINUTES"].map { "\($0) \(env["LORE_BUGBASH_AS"] ?? "")" } ?? fileText
        guard let raw else { return nil }
        let parts = raw.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
        guard let first = parts.first, let minutes = Double(first), minutes > 0 else { return nil }
        let who = parts.count > 1 && account(parts[1].lowercased()) != nil ? parts[1].lowercased() : "casey"
        return ManualSession(minutes: min(minutes, 180), account: who)
    }
}

/// What LoreApp's WindowGroup shows: the app when signed in, the login screen when not, with the
/// Appearance setting applied. Used by the demo tour and the manual session, so logging out and
/// in as another demo account works.
struct BBDemoAppRoot: View {
    @ObservedObject var auth: AuthModel
    /// True in a manual session: Settings → Appearance (and the simulator's own dark mode under
    /// Match system) apply to the window. The tour sets light and dark itself.
    let followsAppearanceSetting: Bool
    @AppStorage(AppearancePreference.storageKey)
    private var appearanceRaw = AppearancePreference.defaultValue.rawValue

    init(auth: AuthModel, followsAppearanceSetting: Bool = false) {
        _auth = ObservedObject(wrappedValue: auth)
        self.followsAppearanceSetting = followsAppearanceSetting
    }

    var body: some View {
        Group {
            if auth.isLoggedIn {
                RootView(auth: auth)
            } else {
                LoginView(auth: auth)
            }
        }
        .tint(Theme.accent)
        .foregroundColor(Theme.text)
        .onChange(of: appearanceRaw, initial: true) { _, raw in
            if followsAppearanceSetting { AppearancePreference(stored: raw).applyToWindows() }
        }
    }
}
