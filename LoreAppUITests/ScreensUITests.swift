import XCTest

/// One-off tour of the signed-in Lore screens. Temporary: it exists so a GitHub
/// Actions run can attach screenshots. It does not change the app.
final class ScreensUITests: XCTestCase {
    private let app = XCUIApplication()
    private var notes: [String] = []
    private var taken: [String] = []
    private var index = 0
    private var shotSlugs = Set<String>()
    private var password = ""
    private var signedInEmail = ""
    private var friendUsername = ""

    /// Same public anon key the app already ships. Not a secret.
    private let supabaseBase = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    private let supabaseAnon = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InV1dm1rbnR6cmlpd25ycWJqZHRnIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODI2NjY4NDksImV4cCI6MjA5ODI0Mjg0OX0.cQlz33AjVf8l7aCg7lvb01L2c6QjxFGbi_SJQxzkCyA"

    override func setUpWithError() throws {
        continueAfterFailure = true
        executionTimeAllowance = 1200
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    }

    func testTour() {
        let account = makeAccount(prefix: "shot")
        let friend = makeAccount(prefix: "pal")
        password = account.password
        signedInEmail = account.email
        friendUsername = friend.username
        if let problem = createOnServer(account, inviteCode: tourInviteCode) {
            // Nothing after this can sign in, so stop here with the reason.
            notes.append("account: \(scrub(problem))")
            _ = dropAllFollows()
            XCTFail("Could not create the throwaway account: \(scrub(problem))")
            finish(minimum: 0)
            return
        }
        // redeem_invite also made the throwaway follow whoever owns the real code. Drop
        // that before the app opens, or the feed screenshots show a real person's nights.
        if let problem = dropAllFollows() {
            notes.append("unfollow the code's owner: \(scrub(problem))")
            XCTFail("The throwaway still follows the invite code's owner: \(scrub(problem))")
            finish(minimum: 0)
            return
        }
        if shotInviteCode.isEmpty {
            notes.append("friend account: the profile insert did not return the throwaway's own invite code")
        } else if let problem = createOnServer(friend, inviteCode: shotInviteCode) {
            notes.append("friend account: \(scrub(problem))")
        } else if let problem = follow() {
            notes.append("follow: \(scrub(problem))")
        } else {
            notes.append("throwaway ready, follows @\(friend.username)")
        }

        app.launch()
        _ = app.staticTexts["Lore"].waitForExistence(timeout: 20)
        shot("signin")

        guard openSignUp() else {
            notes.append("could not open the sign-up form")
            XCTFail("Could not open the sign-up form")
            finish(minimum: 1)
            return
        }
        shot("signup")

        fill("you@example.com", account.email)
        fill("Enter your invite code", "LOREDEV")
        fill("yourname", account.username)
        dismissKeyboard()
        shot("signup-filled")
        // The password row sits at the bottom of this form and does not take keyboard
        // focus, and typeText aborts the test when it doesn't. Sign-up also cannot
        // finish: it calls username_is_available, which the server does not expose.
        // The throwaway account already exists, so sign in on the short login screen.
        notes.append("Skipped submitting sign-up. The password field on that form does not take keyboard focus, and the form calls username_is_available, which this server does not expose. Signed in through the login screen instead.")
        if !inApp() {
            guard signInFresh() else {
                notes.append("sign-in did not enter the app: \(scrub(signupMessage()))")
                XCTFail("Could not leave the sign-in screen")
                finish(minimum: 2)
                return
            }
        }

        handleAlerts(capture: true)
        // A new account gets the first-run onboarding as a full-screen cover. The feed
        // is still in the accessibility tree underneath it, so its buttons "exist" but
        // are not hittable until the cover is gone.
        finishOnboarding()

        let findFriends = app.buttons[feedFindFriends]
        let invite = app.buttons[feedInvite]
        let debrief = app.buttons.matching(NSPredicate(format: "label == 'Nothing to log' OR label == 'Looks good'")).firstMatch
        waitUntil(20) { (findFriends.exists && findFriends.isHittable) || debrief.exists || self.app.staticTexts["Log last night"].exists }
        if debrief.exists || app.staticTexts["Log last night"].exists {
            shot("morning-debrief")
            if app.buttons["Nothing to log"].exists { app.buttons["Nothing to log"].tap() }
            else if app.buttons["Looks good"].exists { app.buttons["Looks good"].tap() }
        }

        waitUntil(20) {
            self.app.staticTexts["You're all caught up."].exists
                || self.app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Example content'")).firstMatch.exists
                || self.app.staticTexts["Follow friends to see their nights"].exists
                || self.app.staticTexts["No nights from the people you follow yet."].exists
        }
        dismissBanner()
        shot("feed")
        app.swipeUp()
        shot("feed-post")

        if scrollUpUntilHittable(findFriends) {
            findFriends.tap()
            let sheet = app.navigationBars["Find Friends"]
            if sheet.waitForExistence(timeout: 8) {
                waitUntil(8) { !self.app.activityIndicators.firstMatch.exists }
                shot("find-friends")
                let done = sheet.buttons["Done"]
                if done.exists { done.tap() } else { app.swipeDown() }
                if !sheet.waitForNonExistence(timeout: 6) {
                    notes.append("Find Friends sheet did not close")
                }
            } else {
                notes.append("Find Friends sheet did not open")
            }
        } else {
            notes.append("could not open Find Friends: \(findFriends.exists ? "covered or offscreen" : "missing")")
            XCTFail("Find Friends never became hittable")
        }

        if scrollUpUntilHittable(invite) {
            invite.tap()
            if waitForShareSheet(timeout: 10) {
                shot("invite-share")
            } else {
                notes.append("invite share sheet did not appear")
            }
            dismissShareSheet()
            if !waitHittable(invite, timeout: 6) {
                relaunchToFeed()
            }
        } else {
            notes.append("could not open the invite share sheet")
        }

        guard tapTab("Profile") else {
            notes.append("could not open Profile")
            finish(minimum: 4)
            return
        }
        pause(0.8)
        dismissBanner()
        shot("profile")

        openEditProfile()
        addTwoNights()

        if app.staticTexts["Pizza in Brooklyn"].waitForExistence(timeout: 8)
            || app.navigationBars["Nights"].waitForExistence(timeout: 4) {
            dismissBanner()
            shot("nights")
            openNightRecap()
            openSearch()
        } else {
            notes.append("nights list did not show the new night")
        }

        if !onProfile() { backToProfile() }
        if onProfile() {
            pause(0.5)
            shotOnce("profile-after-nights")
            openWantToDo()
            openMap()
            openSpots()
        }

        notes.append("No Settings screen exists. Account actions are Edit profile and Log out on Profile.")
        notes.append("Captured: \(taken.joined(separator: ", "))")
        finish(minimum: 8)
    }

    // MARK: - Account

    private struct Account {
        var email: String
        var username: String
        var password: String
        var userId: String = ""
        var token: String = ""
    }

    private func makeAccount(prefix: String) -> Account {
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        var chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var rng = SystemRandomNumberGenerator()
        chars.shuffle(using: &rng)
        let body = (0..<20).map { _ in chars.randomElement(using: &rng)! }
        return Account(
            email: "lorescreens\(suffix)@example.com",
            username: "\(prefix)\(suffix)",
            password: String(body) + "aA1"
        )
    }

    /// The server rejects a profile with no redeemed invite (users_require_invite), so
    /// the first throwaway account needs a real code. CI passes the
    /// LORE_TOUR_INVITE_CODE secret as TEST_RUNNER_LORE_TOUR_INVITE_CODE, which
    /// xcodebuild hands to this process without the prefix. The friend account
    /// redeems the first account's own new code (`shotInviteCode`), never the real one,
    /// so it does not follow the real code's owner either.
    private let tourInviteCode = ProcessInfo.processInfo.environment["LORE_TOUR_INVITE_CODE"]?
        .trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
    private var shotInviteCode = ""

    /// nil means the account exists and has a profile row. Same order as the app's
    /// signUp: auth signup, redeem_invite, then the profile insert.
    private func createOnServer(_ account: Account, inviteCode: String) -> String? {
        guard !inviteCode.isEmpty else {
            return "no invite code. Set LORE_TOUR_INVITE_CODE (CI secret of the same name)."
        }
        let (status, obj) = post("/auth/v1/signup", body: [
            "email": account.email,
            "password": account.password
        ], token: nil)
        guard status == 200, let dict = obj as? [String: Any],
              let token = dict["access_token"] as? String,
              let user = dict["user"] as? [String: Any],
              let uid = user["id"] as? String else {
            return "signup HTTP \(status) \(scrub(message(from: obj)))"
        }
        let isShot = account.username.hasPrefix("shot")
        if isShot {
            // Set before redeem_invite, so a later failure can still drop its follow.
            signedInToken = token
            signedInId = uid
        }
        let (redeemStatus, redeemed) = post("/rest/v1/rpc/redeem_invite", body: ["code": inviteCode], token: token)
        guard redeemStatus == 200, redeemed as? Bool == true else {
            return "redeem_invite HTTP \(redeemStatus) returned \(redeemed.map { "\($0)" } ?? "nothing"); the invite code was not accepted"
        }
        // The server replaces this invite_code with its own random one and returns it.
        let (profileStatus, profileObj) = post("/rest/v1/users?select=invite_code", body: [
            "id": uid,
            "username": account.username,
            "invite_code": "SCREEN01"
        ], token: token)
        guard profileStatus == 201 || profileStatus == 200 else {
            return "profile HTTP \(profileStatus) \(scrub(message(from: profileObj)))"
        }
        if isShot {
            if let code = (profileObj as? [[String: Any]])?.first?["invite_code"] as? String, !code.isEmpty {
                shotInviteCode = code
            }
        } else {
            friendId = uid
        }
        return nil
    }

    /// Deletes every follow the throwaway has, then checks none is left. Run before the
    /// friend follow: redeem_invite made the throwaway follow the real code's owner,
    /// even a private account, and the feed would show that person's nights.
    private func dropAllFollows() -> String? {
        guard !signedInToken.isEmpty, !signedInId.isEmpty else { return "missing ids" }
        let filter = "follower_id=eq.\(signedInId)"
        let (status, obj) = send("DELETE", "/rest/v1/follows?\(filter)", body: nil, token: signedInToken)
        guard status == 200 || status == 204 else {
            return "delete HTTP \(status) \(scrub(message(from: obj)))"
        }
        let (checkStatus, rows) = send("GET", "/rest/v1/follows?\(filter)&select=following_id", body: nil, token: signedInToken)
        guard checkStatus == 200, let left = rows as? [Any] else {
            return "check HTTP \(checkStatus) \(scrub(message(from: rows)))"
        }
        return left.isEmpty ? nil : "\(left.count) follow(s) left after the delete"
    }

    private var signedInToken = ""
    private var signedInId = ""
    private var friendId = ""

    private func follow() -> String? {
        guard !signedInToken.isEmpty, !signedInId.isEmpty, !friendId.isEmpty else {
            return "missing ids"
        }
        let (status, obj) = post("/rest/v1/follows", body: [
            "follower_id": signedInId,
            "following_id": friendId
        ], token: signedInToken)
        guard status == 201 || status == 200 || status == 204 || status == 409 else {
            return "HTTP \(status) \(scrub(message(from: obj)))"
        }
        return nil
    }

    private func message(from obj: Any?) -> String {
        guard let dict = obj as? [String: Any] else { return "" }
        let keys = ["msg", "message", "error_description", "error", "hint"]
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty { return value }
        }
        return ""
    }

    private func post(_ path: String, body: [String: Any], token: String?) -> (Int, Any?) {
        send("POST", path, body: body, token: token)
    }

    private func send(_ method: String, _ path: String, body: [String: Any]?, token: String?) -> (Int, Any?) {
        guard let url = URL(string: supabaseBase + path) else { return (0, nil) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(supabaseAnon, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token ?? supabaseAnon)", forHTTPHeaderField: "Authorization")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        let sem = DispatchSemaphore(value: 0)
        var status = 0
        var obj: Any?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let data, !data.isEmpty {
                // RPCs like redeem_invite answer with a bare JSON boolean.
                obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 30)
        return (status, obj)
    }

    // MARK: - Sign in

    /// Right after a cold launch the first tap on the link can be dropped (seen locally:
    /// the tap registered and the form stayed on log in), so tap again until it switches.
    private func openSignUp() -> Bool {
        let form = app.staticTexts["Create your account."]
        if form.exists { return true }
        let link = app.buttons["Don't have an account? Sign up"]
        for _ in 0..<3 {
            guard waitHittable(link, timeout: 6) else { break }
            link.tap()
            if form.waitForExistence(timeout: 3) { return true }
        }
        return form.exists
    }

    private func signupMessage() -> String {
        let interesting = app.staticTexts.allElementsBoundByIndex.map(\.label).filter { label in
            let lower = label.lowercased()
            return lower.contains("username") || lower.contains("invite") || lower.contains("could")
                || lower.contains("http") || lower.contains("taken") || lower.contains("valid")
                || lower.contains("required") || lower.contains("password") || lower.contains("error")
                || lower.contains("function")
        }
        return interesting.first ?? "(no error text)"
    }

    /// A clean launch of the sign-in screen. The account already exists on the server.
    private func signInFresh() -> Bool {
        app.terminate()
        pause(0.4)
        app.launch()
        guard app.staticTexts["Welcome back."].waitForExistence(timeout: 20) else {
            notes.append("login screen did not come back")
            return false
        }
        fill("you@example.com", signedInEmail)
        _ = enterSecret(password, into: app.secureTextFields.firstMatch)
        dismissKeyboard()
        let login = app.buttons["Log in"]
        guard login.waitForExistence(timeout: 6) else {
            notes.append("Log in button missing")
            return false
        }
        login.tap()
        let ok = waitUntil(30) { self.inApp() || self.systemAlertExists() }
        handleAlerts(capture: false)
        if inApp() { return true }
        if ok && systemAlertExists() { dismissSystemAlert() }
        if waitUntil(12, { self.inApp() }) { return true }
        shot("signin-result")
        return false
    }

    /// Accessibility identifiers on the feed's top buttons (FeedView).
    private let feedFindFriends = "feed.findFriends"
    private let feedInvite = "feed.invite"

    /// Walks the three onboarding steps, capturing each, then waits for the cover to
    /// go. Falls back to Skip if a step's button can't be pressed.
    private func finishOnboarding() {
        let next = app.buttons["onboarding.next"]
        guard next.waitForExistence(timeout: 10) else { return }
        let steps = [("Your nights out, ranked", "onboarding"),
                     ("The morning after", "onboarding-log"),
                     ("Bring your friends", "onboarding-friends")]
        for (title, slug) in steps {
            guard app.staticTexts[title].waitForExistence(timeout: 5), waitHittable(next, timeout: 5) else {
                notes.append("onboarding step '\(title)' did not show")
                break
            }
            shotOnce(slug)
            next.tap()
        }
        // The last tap closes the cover. Only fall back once it has had time to go, so
        // nothing taps a button that is mid-dismissal and then gone.
        if next.waitForNonExistence(timeout: 4) { return }
        let skip = app.buttons["onboarding.skip"]
        if waitHittable(skip, timeout: 3) { skip.tap() } else if waitHittable(next, timeout: 2) { next.tap() }
        if !next.waitForNonExistence(timeout: 8) {
            notes.append("onboarding cover did not close")
        }
    }

    @discardableResult
    private func waitHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"),
                                              object: element)
        return XCTWaiter().wait(for: [ready], timeout: timeout) == .completed
    }

    /// The feed's top buttons scroll away once the feed has been swiped. Swipe back
    /// down until the element can be tapped. A sheet or cover over it fails this too.
    private func scrollUpUntilHittable(_ element: XCUIElement) -> Bool {
        guard element.waitForExistence(timeout: 8) else { return false }
        for _ in 0..<4 {
            if waitHittable(element, timeout: 2) { return true }
            app.swipeDown()
        }
        return waitHittable(element, timeout: 2)
    }

    private func shareSheetHosts() -> [XCUIApplication] {
        [app,
         XCUIApplication(bundleIdentifier: "com.apple.SharingUIService"),
         XCUIApplication(bundleIdentifier: "com.apple.springboard")]
    }

    private func waitForShareSheet(timeout: TimeInterval) -> Bool {
        waitUntil(timeout) {
            self.shareSheetHosts().contains { $0.buttons["Close"].exists }
                || self.app.otherElements["ActivityListView"].exists
        }
    }

    private func inApp() -> Bool {
        let pred = NSPredicate(format: "label == 'Invite friends to Lore' OR label == 'Nothing to log' OR label == 'Looks good' OR label == 'Log last night' OR label BEGINSWITH 'Good morning' OR label == 'Did you go out last night?'")
        return app.buttons.matching(pred).firstMatch.exists || app.staticTexts.matching(pred).firstMatch.exists
    }

    // MARK: - Nights

    private func addTwoNights() {
        guard beginNight(title: "Pizza in Brooklyn", person: "Maya") else {
            notes.append("could not start the first night")
            return
        }
        tagFriends()
        dismissKeyboard()
        shotOnce("add-night")
        guard tapContains("Add the stops", timeout: 6) else {
            notes.append("Add the stops was not available")
            closeSheet()
            return
        }
        _ = app.textFields["Search a place…"].waitForExistence(timeout: 6)
        addStop("Lucali")
        addStop("Lilia")
        let rank = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rank this night'")).firstMatch
        _ = waitUntil(25) { rank.exists && rank.isEnabled }
        if !rank.isHittable { app.swipeUp(); pause(0.4) }
        shot("add-stops")
        guard rank.exists, rank.isEnabled else {
            notes.append("Rank this night stayed disabled")
            closeSheet()
            return
        }
        rank.tap()
        finishRanking(compareSlug: "compare")

        guard beginNight(title: "Late set", person: "Sam") else {
            notes.append("could not start the second night")
            return
        }
        guard tapContains("Add the stops", timeout: 6) else { closeSheet(); return }
        _ = app.textFields["Search a place…"].waitForExistence(timeout: 6)
        if tapExact("Drinks", timeout: 3) { pause(0.3) }
        addStop("Smalls Jazz Club")
        let rank2 = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rank this night'")).firstMatch
        _ = waitUntil(25) { rank2.exists && rank2.isEnabled }
        guard rank2.exists, rank2.isEnabled else {
            notes.append("second night could not be ranked")
            closeSheet()
            return
        }
        rank2.tap()
        finishRanking(compareSlug: "compare-nights")
    }

    private func beginNight(title: String, person: String) -> Bool {
        guard tapAddNight() else { return false }
        guard app.staticTexts["New night out"].waitForExistence(timeout: 6) else {
            notes.append("add-night sheet did not open")
            return false
        }
        fill("e.g. Tacos and a long walk", title)
        fill("A name or nickname", person)
        return true
    }

    private func tagFriends() {
        guard tapContains("Tag friends on Lore", timeout: 5) else {
            notes.append("Tag friends control was not on the night form")
            return
        }
        let showedFriend = waitUntil(12) {
            self.app.staticTexts["No one to tag yet"].exists
                || self.app.staticTexts["@\(self.friendUsername)"].exists
                || self.app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", self.friendUsername)).firstMatch.exists
                || self.app.staticTexts["Couldn't load who you follow"].exists
        }
        pause(0.4)
        shot("tag-friends")
        if showedFriend && (app.staticTexts["@\(friendUsername)"].exists
            || app.buttons.matching(NSPredicate(format: "label CONTAINS %@", friendUsername)).firstMatch.exists) {
            _ = tapContains("@\(friendUsername)", timeout: 3) || tapContains(friendUsername, timeout: 3)
            pause(0.3)
        } else {
            notes.append("friend picker had no follow to select")
        }
        if app.buttons["Done"].firstMatch.exists { app.buttons["Done"].firstMatch.tap() }
        else if app.buttons["Cancel"].firstMatch.exists { app.buttons["Cancel"].firstMatch.tap() }
        _ = app.staticTexts["New night out"].waitForExistence(timeout: 4)
    }

    private func addStop(_ name: String) {
        let field = app.textFields["Search a place…"]
        guard field.waitForExistence(timeout: 4) else {
            notes.append("missing place search")
            return
        }
        if !field.isHittable { app.swipeDown(); pause(0.3) }
        field.tap()
        field.typeText(name)
        let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        let found = suggestion.waitForExistence(timeout: 6) && suggestion.isHittable && suggestion.frame.minY > field.frame.minY
        if found {
            suggestion.tap()
        } else {
            tapStopPlus()
        }
        pause(0.6)
    }

    private func tapStopPlus() {
        let query = app.buttons.matching(NSPredicate(format: "label == 'plus'"))
        let field = app.textFields["Search a place…"]
        var best: XCUIElement?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for i in 0..<query.count {
            let el = query.element(boundBy: i)
            guard el.exists, el.isHittable else { continue }
            let distance = abs(el.frame.midY - field.frame.midY)
            if distance < bestDistance {
                bestDistance = distance
                best = el
            }
        }
        if let best {
            best.tap()
        } else {
            notes.append("could not tap the add-stop button")
        }
    }

    private func finishRanking(compareSlug: String) {
        for _ in 0..<8 {
            if app.buttons["See it in your rankings"].exists {
                pause(0.4)
                shotOnce("reveal")
                app.buttons["See it in your rankings"].tap()
                pause(0.8)
                return
            }
            if app.staticTexts["Which was better?"].exists {
                pause(0.3)
                shotOnce(compareSlug)
                tapChoiceCard()
                pause(0.7)
                continue
            }
            if app.staticTexts["Overall, how did it feel?"].exists || app.staticTexts["Your gut take?"].exists {
                let slug = app.staticTexts["Overall, how did it feel?"].exists ? "rank-night" : "rank-stop"
                pause(0.3)
                shotOnce(slug)
                if app.buttons["Loved it"].exists { app.buttons["Loved it"].tap() }
                pause(0.7)
                continue
            }
            pause(0.5)
        }
        notes.append("ranking did not reach the reveal")
        closeSheet()
    }

    private func tapChoiceCard() {
        let skip: Set<String> = ["Undo", "Skip", "Too tough", "Loved it", "It was fine", "Not great"]
        let buttons = app.buttons.allElementsBoundByIndex.filter { el in
            el.exists && el.isHittable && el.frame.height > 44 && !skip.contains(el.label) && el.label.count > 1
        }
        if let top = buttons.min(by: { $0.frame.minY < $1.frame.minY }) {
            top.tap()
        }
    }

    private func openNightRecap() {
        let title = app.staticTexts.matching(NSPredicate(format: "label == %@", "Pizza in Brooklyn")).firstMatch
        guard title.waitForExistence(timeout: 4) else {
            notes.append("could not tap the night")
            return
        }
        title.tap()
        guard app.navigationBars["Night"].waitForExistence(timeout: 6)
                || app.buttons["Share this night"].waitForExistence(timeout: 6) else {
            notes.append("night recap did not open")
            return
        }
        pause(0.8)
        shot("night-recap")
        guard tapContains("Share this night", timeout: 5) else {
            notes.append("Share this night was not on the recap")
            tapExact("Done", timeout: 3)
            return
        }
        guard app.navigationBars["Share card"].waitForExistence(timeout: 8) else {
            notes.append("share card did not open")
            return
        }
        pause(1.0)
        shot("share-card")
        openPhotoPicker()
        tapExact("Done", timeout: 4)
        _ = app.buttons["Share this night"].waitForExistence(timeout: 4)
        tapExact("Done", timeout: 4)

        if tapExact("pencil", timeout: 4) || tapExact("Edit", timeout: 2) {
            if app.navigationBars["Edit night"].waitForExistence(timeout: 6) {
                pause(0.5)
                shot("edit-night")
                if tapContains("Re-rank night", timeout: 4) {
                    if app.staticTexts["Re-rank this night"].waitForExistence(timeout: 6) {
                        pause(0.4)
                        shot("rerank")
                        tapExact("xmark", timeout: 3)
                    }
                } else {
                    notes.append("Re-rank night was not on the editor")
                }
                tapExact("Cancel", timeout: 4)
            }
        } else {
            notes.append("could not open edit night")
        }
    }

    private func openPhotoPicker() {
        if !app.staticTexts["From your library"].exists {
            app.swipeUp()
            pause(0.4)
        }
        let adds = app.buttons.matching(NSPredicate(format: "label == 'Add' OR label CONTAINS 'Add'"))
        var tapped = false
        if app.staticTexts["From your library"].exists {
            for i in 0..<adds.count {
                let el = adds.element(boundBy: i)
                if el.exists && el.isHittable {
                    el.tap()
                    tapped = true
                    break
                }
            }
        }
        if !tapped {
            notes.append("could not open the share-card photo picker")
            return
        }
        let opened = app.buttons["Cancel"].waitForExistence(timeout: 8)
            || app.navigationBars["Photos"].waitForExistence(timeout: 2)
            || app.staticTexts["Recents"].waitForExistence(timeout: 2)
        pause(0.8)
        if opened { shot("photo-picker") }
        else { notes.append("photo picker did not appear"); return }
        if app.buttons["Cancel"].firstMatch.exists { app.buttons["Cancel"].firstMatch.tap() }
        else { app.swipeDown() }
        _ = app.navigationBars["Share card"].waitForExistence(timeout: 4)
    }

    private func openSearch() {
        guard tapExact("magnifyingglass", timeout: 4) || tapExact("Search", timeout: 2) else {
            notes.append("could not open search")
            return
        }
        guard app.navigationBars["Search"].waitForExistence(timeout: 6) else {
            notes.append("search sheet did not open")
            return
        }
        pause(0.4)
        shot("search")
        let field = app.textFields["Search nights, people, places…"]
        if field.waitForExistence(timeout: 3) {
            field.tap()
            field.typeText("Lucali")
            pause(0.8)
            dismissKeyboard()
            shot("search-results")
        }
        tapExact("Done", timeout: 4)
    }

    private func openEditProfile() {
        guard tapExact("pencil", timeout: 4) || tapExact("Edit", timeout: 2) else {
            notes.append("could not open edit profile")
            return
        }
        guard app.navigationBars["Edit profile"].waitForExistence(timeout: 6) else {
            notes.append("edit profile did not open")
            return
        }
        fill("Your name", "Alex")
        let bio = app.textFields["A line about your taste…"]
        if bio.waitForExistence(timeout: 2) {
            bio.tap()
            bio.typeText("Late nights and pizza.")
        }
        if app.buttons["Dive bars"].exists { app.buttons["Dive bars"].tap() }
        dismissKeyboard()
        pause(0.3)
        shot("edit-profile")
        if tapExact("Save profile", timeout: 3) {
            let stillOpen = app.navigationBars["Edit profile"].waitForExistence(timeout: 6)
            if stillOpen { tapExact("Cancel", timeout: 3) }
        } else {
            tapExact("Cancel", timeout: 3)
        }
        _ = app.buttons["Log out"].waitForExistence(timeout: 6)
    }

    private func openWantToDo() {
        guard scrollTo(label: "Want to do") else {
            notes.append("Want to do was not on Profile")
            return
        }
        guard app.navigationBars["Want to do"].waitForExistence(timeout: 6) else { return }
        _ = waitUntil(12) {
            self.app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Nothing saved yet'")).firstMatch.exists
                || self.app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Couldn't load'")).firstMatch.exists
                || !self.app.activityIndicators.firstMatch.exists
        }
        pause(0.4)
        shot("want-to-do")
        let field = app.textFields["Search or type a name…"]
        if field.waitForExistence(timeout: 3) {
            field.tap()
            field.typeText("Lucali")
            pause(0.4)
            if app.buttons["Add to list"].isEnabled { app.buttons["Add to list"].tap() }
            pause(1.5)
            shotOnce("want-to-do-added")
        }
        tapExact("Done", timeout: 4)
    }

    private func openMap() {
        guard scrollTo(label: "Map of places") else {
            notes.append("Map of places was not on Profile")
            return
        }
        guard app.navigationBars["Places"].waitForExistence(timeout: 8) else {
            notes.append("map did not open")
            return
        }
        _ = waitUntil(18) { !self.app.activityIndicators.firstMatch.exists }
        pause(1.2)
        shot("map")
        if app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'No places' OR label CONTAINS 'Coordinates are not' OR label CONTAINS 'Couldn't load'")).firstMatch.exists {
            notes.append("map opened without pins: \(scrub(app.staticTexts.allElementsBoundByIndex.map(\.label).first { $0.contains("place") || $0.contains("Coordinate") || $0.contains("Couldn't") } ?? ""))")
        }
        tapExact("Done", timeout: 4)
    }

    private func openSpots() {
        guard scrollTo(label: "Spots ranked") else {
            notes.append("Spots ranked was not on Profile")
            return
        }
        guard app.navigationBars["Spots"].waitForExistence(timeout: 6) else {
            notes.append("spots list did not open")
            return
        }
        pause(0.5)
        shot("spots")
        let spot = app.staticTexts.matching(NSPredicate(format: "label == %@", "Lucali")).firstMatch
        if spot.waitForExistence(timeout: 3) {
            spot.tap()
            if app.navigationBars["Spot"].waitForExistence(timeout: 6) {
                pause(0.4)
                shot("spot-detail")
                tapExact("Done", timeout: 3)
            }
        } else {
            notes.append("no Lucali row on the spots list")
        }
        backToProfile()
    }

    // MARK: - Navigation

    private func onProfile() -> Bool {
        app.staticTexts["Your taste, by the numbers"].exists && app.buttons["Log out"].exists
    }

    private func backToProfile() {
        for _ in 0..<3 {
            if onProfile() { return }
            let back = app.navigationBars.buttons["Back"]
            if back.exists {
                back.tap()
            } else if app.buttons["Back"].exists {
                app.buttons["Back"].tap()
            } else {
                app.swipeRight()
            }
            pause(0.5)
        }
        if !onProfile() { tapTab("Profile") }
    }

    private func relaunchToFeed() {
        notes.append("relaunched to leave a system sheet")
        app.terminate()
        app.launch()
        handleAlerts(capture: false)
        let invite = app.buttons[feedInvite]
        let nothing = app.buttons["Nothing to log"]
        waitUntil(10) { (invite.exists && invite.isHittable) || nothing.exists }
        if nothing.exists { nothing.tap() }
        _ = waitHittable(invite, timeout: 10)
    }

    @discardableResult
    private func tapTab(_ label: String) -> Bool {
        let query = app.buttons.matching(NSPredicate(format: "label == %@", label))
        var best: XCUIElement?
        var bestY: CGFloat = -1
        for i in 0..<query.count {
            let el = query.element(boundBy: i)
            guard el.exists else { continue }
            if el.frame.maxY > bestY {
                bestY = el.frame.maxY
                best = el
            }
        }
        if let best {
            if best.isHittable { best.tap() } else { best.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            return true
        }
        return false
    }

    private func tapAddNight() -> Bool {
        let query = app.buttons.matching(NSPredicate(format: "label == 'plus' OR label == 'Add'"))
        var best: XCUIElement?
        var bestY: CGFloat = -1
        for i in 0..<query.count {
            let el = query.element(boundBy: i)
            guard el.exists, el.isHittable else { continue }
            if el.frame.maxY > bestY {
                bestY = el.frame.maxY
                best = el
            }
        }
        if let best {
            best.tap()
            if app.staticTexts["New night out"].waitForExistence(timeout: 5) { return true }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.90)).tap()
        if app.staticTexts["New night out"].waitForExistence(timeout: 4) { return true }
        notes.append("could not find the add-night button. buttons: \(buttonLabels())")
        return false
    }

    @discardableResult
    private func scrollTo(label: String) -> Bool {
        let pred = NSPredicate(format: "label == %@ OR label CONTAINS %@", label, label)
        for _ in 0..<4 {
            let el = app.buttons.matching(pred).firstMatch
            if el.exists {
                if !el.isHittable { app.swipeUp(); pause(0.3) }
                if el.isHittable { el.tap(); return true }
                el.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                return true
            }
            let text = app.staticTexts.matching(pred).firstMatch
            if text.exists && text.isHittable {
                text.tap()
                return true
            }
            app.swipeUp()
            pause(0.3)
        }
        return false
    }

    private func closeSheet() {
        if app.buttons["xmark"].firstMatch.exists { app.buttons["xmark"].firstMatch.tap(); return }
        if app.buttons["Cancel"].firstMatch.exists { app.buttons["Cancel"].firstMatch.tap(); return }
        if app.buttons["Done"].firstMatch.exists { app.buttons["Done"].firstMatch.tap() }
    }

    private func dismissShareSheet() {
        for host in shareSheetHosts() where host.buttons["Close"].exists {
            let close = host.buttons["Close"]
            close.tap()
            _ = close.waitForNonExistence(timeout: 4)
            return
        }
        app.swipeDown()
    }

    private func dismissBanner() {
        if app.buttons["Dismiss"].exists { app.buttons["Dismiss"].tap() }
    }

    private func handleAlerts(capture: Bool) {
        guard systemAlertExists() else { return }
        if capture { shotOnce("location-prompt") }
        dismissSystemAlert()
    }

    private func systemAlertExists() -> Bool {
        XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists
    }

    private func dismissSystemAlert() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard alert.exists else { return }
        for label in ["Don’t Allow", "Don't Allow", "Allow Once", "OK", "Not Now", "Cancel", "Allow While Using App"] {
            let button = alert.buttons[label]
            if button.exists {
                button.tap()
                pause(0.4)
                return
            }
        }
        if alert.buttons.firstMatch.exists { alert.buttons.firstMatch.tap() }
    }

    // MARK: - Input

    @discardableResult
    private func fill(_ placeholder: String, _ text: String) -> Bool {
        let field = app.textFields[placeholder]
        guard field.waitForExistence(timeout: 5) else {
            notes.append("missing field \(placeholder)")
            return false
        }
        field.tap()
        field.typeText(text)
        return true
    }

    private func enterSecret(_ secret: String, into field: XCUIElement) -> Bool {
        guard field.waitForExistence(timeout: 6) else {
            notes.append("missing password field")
            return false
        }
        // typeText throws and ends the test if the field never becomes the keyboard focus.
        field.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) {
            field.tap()
        }
        guard app.keyboards.firstMatch.waitForExistence(timeout: 2) else {
            notes.append("password field did not take keyboard focus")
            return false
        }
        field.typeText(secret)
        return true
    }

    private func dismissKeyboard() {
        guard app.keyboards.firstMatch.exists else { return }
        for key in ["Done", "Return", "Go", "Hide keyboard"] {
            let button = app.keyboards.buttons[key]
            if button.exists && button.isHittable {
                button.tap()
                pause(0.25)
                if !app.keyboards.firstMatch.exists { return }
            }
        }
        if let title = ["Welcome back.", "Create your account.", "New night out", "Taste tags", "The itinerary"].first(where: { app.staticTexts[$0].exists }) {
            let label = app.staticTexts[title]
            if label.isHittable { label.tap(); pause(0.25) }
        }
    }

    /// `tap()` asks XCTest to scroll the control into view. A coordinate tap on a
    /// button hidden under the keyboard does not press it.
    @discardableResult
    private func tapVisible(_ label: String, timeout: TimeInterval) -> Bool {
        let el = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        guard el.waitForExistence(timeout: timeout) else { return false }
        el.tap()
        return true
    }

    @discardableResult
    private func tapExact(_ label: String, timeout: TimeInterval) -> Bool {
        tapVisible(label, timeout: timeout)
    }

    @discardableResult
    private func tapContains(_ label: String, timeout: TimeInterval) -> Bool {
        let pred = NSPredicate(format: "label == %@ OR label CONTAINS %@", label, label)
        let start = Date()
        var swipes = 0
        while Date().timeIntervalSince(start) < timeout {
            let button = app.buttons.matching(pred).firstMatch
            if button.exists && button.isHittable {
                button.tap()
                return true
            }
            let text = app.staticTexts.matching(pred).firstMatch
            if text.exists && text.isHittable {
                text.tap()
                return true
            }
            if (button.exists || text.exists), swipes < 3 {
                app.swipeUp()
                swipes += 1
            }
            pause(0.3)
        }
        return false
    }

    // MARK: - Screenshots

    private func shot(_ slug: String) {
        dismissBanner()
        pause(0.35)
        index += 1
        let name = String(format: "%02d", index) + "-" + slug
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        taken.append(name)
    }

    private func shotOnce(_ slug: String) {
        guard shotSlugs.insert(slug).inserted else { return }
        shot(slug)
    }

    private func finish(minimum: Int) {
        let note = XCTAttachment(string: notes.joined(separator: "\n"))
        note.name = "notes"
        note.lifetime = .keepAlways
        add(note)
        if index < minimum {
            XCTFail("Only \(index) screenshots. \(notes.suffix(4).joined(separator: " | "))")
        }
    }

    private func buttonLabels() -> String {
        scrub(app.buttons.allElementsBoundByIndex.prefix(25).map(\.label).joined(separator: ", "))
    }

    private func scrub(_ text: String) -> String {
        var out = text
        if !password.isEmpty {
            out = out.replacingOccurrences(of: password, with: "•••")
        }
        if out.contains("eyJ") { return "(redacted token)" }
        if out.count > 280 { return String(out.prefix(280)) }
        return out
    }

    private func pause(_ seconds: TimeInterval) {
        let exp = expectation(description: "pause")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exp.fulfill() }
        wait(for: [exp], timeout: seconds + 5)
    }

    @discardableResult
    private func waitUntil(_ timeout: TimeInterval, _ check: () -> Bool) -> Bool {
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            if check() { return true }
            pause(0.4)
        }
        return false
    }
}
