import XCTest

// MARK: - 8. A friend who isn't on Lore joins from Noah's invite

/// The invite loop end to end, on two phones that share one fake server (`keepsServerState`):
///
/// 1. Noah logs a night and adds Sam from his contacts. Sam isn't on Lore, so Save goes on to
///    "Send the night to Sam". The simulator can't text, so the test reads the text Lore built
///    (`outbox.jsonl`): it has the invite link with Noah's code and Sam's own claim token.
/// 2. A fresh install (every launch wipes the phone) opens that link as `lore://invite/CODE?t=TOKEN`,
///    which is what the invite page's "Open in Lore" opens. Sign up comes up holding the night
///    (open sign-up: no code box; the link's code is sent with the sign-up).
/// 3. Sam signs up and answers the 18+ check. The night is claimed (he's tagged on it, by Noah) and opens
///    at once; first run's steps follow when he closes it.
/// 4. Sam sees the night in his feed as one he was at and adds his side: his photos come first (skipped),
///    then ranking, and it's in his Nights.
/// 5. Noah opens Lore again: Sam is tagged on the night, and is in Your people.
///
/// It takes several minutes (three launches, two rankings), so it runs in the nightly matrix,
/// not the PR smoke set. Run it alone with Actions → Sim tests → Run workflow, tests =
/// InvitedFriendJourneyTests (docs/sim-testing.md).
final class InvitedFriendJourneyTests: SimTestCase {
    static let nightTitle = "West Village crawl"
    /// On Noah's phone only: a friend who isn't on Lore yet (no account has this number).
    static let contactName = "Sam Okafor"
    static let contactPhone = "+12125550177"
    static let samName = "Sam"
    static let samUsername = "samokafor"
    static let samEmail = "sam.okafor@fake.lore"

    private var noahsPhone: [String] { ["-LoreFakeContacts", "\(Self.contactName):\(Self.contactPhone)"] }

    func testFriendJoinsFromTheInviteLinkAndGetsTheNight() throws {
        keepsServerState = true

        // 1. Noah's phone: log the night, add Sam from contacts, send him the night.
        launch("noah", extraArguments: noahsPhone)
        waitForFeed()
        openNewNight()
        addStop("Dante")
        type(Self.nightTitle, into: field("night.name"))
        dismissKeyboard()
        addStop("Bar Pisellino")
        shot("noah-night")
        _ = rankAndReveal()
        openWhoWasThere()
        openWhoSearch()

        type("Sam", into: field("Search people"))
        let contactRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@",
                                                          "\(Self.contactName), in your contacts")).firstMatch
        // Keyboard up: on a small phone at large text the row is under it (tapWhoResult).
        tapWhoResult(contactRow, "\(Self.contactName) from Your contacts")
        // Matched by number (match_contacts): not on Lore, so on the night by name, with the number.
        waitWhile(text(containing: "Checking who's on Lore"), "matching the contact", timeout: 20)
        dismissKeyboard()
        shot("noah-who-was-there")
        tap(button("Save"))

        let send = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Send the night to")).firstMatch
        wait(send, "Send the night to Sam", timeout: 20)
        shot("noah-send-the-night")
        tap(send, "Send the night to Sam")
        let message = waitForInviteText()
        log("invite text: \(message.replacingOccurrences(of: "\n", with: " / "))")
        XCTAssertTrue(message.contains(Self.nightTitle), "The text names the night: \(message)")
        XCTAssertTrue(message.contains("Noah"), "The text says who it's from: \(message)")
        XCTAssertTrue(message.contains("Your spot is saved"), "The link holds Sam's spot: \(message)")
        let invite = try XCTUnwrap(Self.inviteLink(in: message),
                                   "No invite link with a code and a claim token in: \(message)")
        log("invite link: code \(invite.code), token \(invite.token.prefix(6))…")
        closeShareSheet()
        waitForAddFlowToClose()
        shot("noah-after-sending")
        app.terminate()

        // 2. Sam's phone, Lore just installed: the link opens it on Sign up with the code filled in.
        launch("new")
        let deepLink = try XCTUnwrap(URL(string: "lore://invite/\(invite.code)?t=\(invite.token)"))
        app.open(deepLink)
        log("open \(deepLink.absoluteString.prefix(40))…")
        handleSystemAlerts(force: true)
        // Open sign-up: no code box. The link's code goes with the sign-up (Noah is credited), and
        // the spot it holds turns the button into "Sign up and get the night".
        // Step 1 first: his name, and the username.
        let name = field("firstRun.name")
        wait(name, "the name page", timeout: 30)
        type(Self.samName, into: name)
        type(Self.samUsername, into: field("Username"), clearing: true)
        wait(text(containing: "@\(Self.samUsername) is yours"), "the username is free")
        dismissKeyboard()
        tap(button("firstRun.next"), "Continue")
        wait(button("Sign up and get the night"), "sign-up holding Sam's spot from the link", timeout: 30)
        shot("sam-sign-up-from-link")

        // 3. Sign up, 18+, and the night is claimed.
        type(Self.samEmail, into: field("you@email.com"))
        type(Seed.password, into: field("Password"))
        dismissKeyboard()
        let signUp = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@",
                                                      "Sign up", "Sign up and")).firstMatch
        tap(signUp, "Sign up")
        // On a slow runner the password box can lose its keys (run 50276132696: Sign up stayed put
        // under "Use at least 6 characters for your password."). Type it again once and sign up.
        let adult = button("I'm 18 or older")
        if !exists(adult, within: 8), exists(text(containing: "Use at least 6 characters for your password"), within: 1) {
            log("the password box lost its keys: typing it again")
            type(Seed.password, into: field("Password"), clearing: true)
            dismissKeyboard()
            tap(signUp, "Sign up")
        }
        tap(adult, "I'm 18 or older")
        // The night first, the moment the account exists: no step and no permission before it.
        let later = button("Later")
        wait(later, "Noah's night, before anything else", timeout: 40)
        XCTAssertFalse(button("firstRun.next").exists, "first run's steps come after the night")
        XCTAssertTrue(text(containing: Self.nightTitle).exists, "the night itself")
        shot("sam-night-first")
        tap(later, "Later")
        wait(button("firstRun.next"), "then first run's steps", timeout: 20)
        let claimLine = settleNewAccount() ?? "Noah added you to a night (sheet)"
        log("claim shown: \(claimLine)")

        // 4. The night is in Sam's feed as one he was at; he adds it and it's in his Nights.
        goToTab("feed")
        // The guide's card leads a new account's feed: at large text the night can sit below what the
        // lazy feed has built.
        let night = text(containing: Self.nightTitle)
        if !night.waitForExistence(timeout: 20) { scrollTo(night, "Noah's night in Sam's feed") }
        let wasThere = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@",
                                                        "+ Add to my night", "You were there.")).firstMatch
        // Monday to Wednesday the night is also a recap tile, and its card sits under the recap,
        // where the lazy feed may not have built it yet.
        scrollTo(wasThere, "the night marked as one Sam was at (he's tagged on it)")
        shot("sam-feed-tagged")
        tap(wasThere, "add the night (\(wasThere.label))")
        // A problem here is kept for the end, so Noah's side is still checked in the same run.
        let addProblem = addTheNightToSamsNights()
        app.terminate()

        // 5. Noah's phone again: Sam is tagged on the night and in Your people.
        launch("noah", extraArguments: noahsPhone)
        waitForFeed()
        goToTab("profile")
        // By his display name, the one he signed up with. Only an account's row says "together": someone
        // not on Lore reads "Sam, not on Lore yet, invite" (PeopleListCopy).
        let face = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@",
                                                    "\(Self.samName), ", "together")).firstMatch
        wait(face, "Sam (his account) in Your people", timeout: 30)
        // `exists` is not enough: at large text his row can sit below the fold.
        if !isSamOnScreen(face) { scrollTo(face, "Sam (his account) in Your people") }
        shot("noah-your-people")
        // His account and no other Sam's. On the web a tap opens his card, then "View full
        // profile". At large text People opens on the list, and a row opens his whole profile
        // (the small sheet never fits accessibility sizes).
        tap(face, "Sam in Your people")
        // Web: his card, with the night they share and "View full profile". List / large text:
        // his whole profile straight away ("More options for @samokafor"), and no card.
        let viewFull = button("View full profile")
        let samMenu = app.buttons.matching(NSPredicate(format: "label CONTAINS %@",
                                                       "More options for @\(Self.samUsername)")).firstMatch
        let opened = Date().addingTimeInterval(20)
        while Date() < opened && !viewFull.exists && !samMenu.exists {
            handleSystemAlerts()
            Thread.sleep(forTimeInterval: 0.3)
        }
        if viewFull.exists {
            wait(text(containing: "1 night together"), "Sam's card, with the night they share", timeout: 20)
            tapWhenSettled(viewFull, "View full profile")
        }
        wait(text(containing: "@\(Self.samUsername)"), "Sam's own profile", timeout: 30)
        shot("noah-sams-profile")
        tap(button("Done"), "Done on Sam's profile")
        XCTAssertTrue(button("Done").waitForNonExistence(timeout: 10), "Sam's profile closed")
        openNightFromProfile(Self.nightTitle)
        describeScreen("the night's page")
        // Him once, by his display name: the name Noah typed gave way to the account.
        wait(text(containing: "You and \(Self.samName)"), "Sam tagged on the night", timeout: 30)
        shot("noah-night-with-sam")
        if let addProblem { fail(addProblem) }
    }

    /// Sam's "Add yours" on the night he was added to: ranking it as his own, so it's in his
    /// Nights. Nil when it worked, else what went wrong (with screenshots).
    private func addTheNightToSamsNights() -> String? {
        // "+ Add to my night" opens the night; with nothing to add from it, Rank it too takes over.
        let deadline = Date().addingTimeInterval(30)
        var names = Set<String>()
        var photosFirst = false
        while Date() < deadline {
            names = buttonNames()
            // His photos come first (`SidePhotosPage`). A fresh phone hasn't been asked for them.
            if !photosFirst, let onward = ["side.skip", "side.next"].map({ button($0) }).first(where: isThereAndEnabled) {
                photosFirst = true
                shot("sam-photos-first")
                XCTAssertTrue(text(containing: "Your photos from this night").exists, "adding your side begins with your photos")
                tap(onward, "on without photos")
                continue
            }
            if names.contains("rank.bucket.loved") || names.contains("rank.compare.new") || names.contains("reveal.done") { break }
            if text(containing: "New night out").exists { break }
            handleSystemAlerts()
            Thread.sleep(forTimeInterval: 1)
        }
        shot("sam-after-add")
        XCTAssertTrue(photosFirst, "the photos page came up once, before the stops or ranking")
        let ranking = names.contains("rank.bucket.loved") || names.contains("rank.compare.new") || names.contains("reveal.done")
        guard ranking else {
            describeScreen("after + Add to my night")
            let blank = text(containing: "New night out").exists
            let problem = blank
                ? "Add to my night → Rank it too opened an empty New night out, not ranking \(Self.nightTitle)"
                : "Add to my night didn't lead to ranking \(Self.nightTitle) within 30 s"
            log("FINDING: \(problem)")
            return problem
        }
        rankUntil({ $0.contains("reveal.done") })
        shot("sam-reveal")
        tap(button("reveal.done"), "Done")
        goToTab("profile")
        // His only night, so his #1: the card at the top of Profile. With one night its label is
        // "#1 night. West Village crawl, with noah. …" (no "of N", heroChipTotal), else a row.
        // Profile v2: the top-night shelf above People · Nights · Gallery, "#1 all time, Dec
        // 2026: West Village crawl" (ProfileShelf.swift).
        let samsNight = app.buttons.matching(NSPredicate(
            format: "(label BEGINSWITH %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@) AND label CONTAINS %@",
            "#1 night", "Number ", "#1 all time, ", Self.nightTitle)).firstMatch
        guard samsNight.waitForExistence(timeout: 30) else {
            describeScreen("Sam's profile")
            return "\(Self.nightTitle) isn't in Sam's Nights after ranking it"
        }
        shot("sam-nights")
        return nil
    }

    // MARK: Steps

    /// The text Lore handed to Messages or the share sheet (the fake writes each one to
    /// `outbox.jsonl`), once it's there.
    private func waitForInviteText(timeout: TimeInterval = 30) -> String {
        let file = outDir.appendingPathComponent("outbox.jsonl")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let lines = try? String(contentsOf: file, encoding: .utf8) {
                for line in lines.split(separator: "\n").reversed() {
                    if let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                       let message = json["message"] as? String {
                        return message
                    }
                }
            }
            handleSystemAlerts()
            Thread.sleep(forTimeInterval: 1)
        }
        fail("No invite text within \(Int(timeout)) s (outbox.jsonl is empty)")
    }

    /// The code and claim token in an invite text's link (`invite.html?code=…&t=…`).
    static func inviteLink(in text: String) -> (code: String, token: String)? {
        for word in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) where word.hasPrefix("https://") {
            guard let items = URLComponents(string: String(word))?.queryItems,
                  let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty,
                  let token = items.first(where: { $0.name == "t" })?.value,
                  token.count == 32, token.allSatisfy(\.isHexDigit) else { continue }
            return (code, token)
        }
        return nil
    }

    /// iOS's share sheet (the simulator can't text): Copy, as someone pasting the link into
    /// another app would, else close it.
    private func closeShareSheet() {
        // A cell in the share sheet's action list on most iOS versions, a button on some.
        let copy = app.descendants(matching: .any).matching(NSPredicate(
            format: "elementType IN %@ AND (label == %@ OR identifier == %@)",
            [XCUIElement.ElementType.button, .cell].map { NSNumber(value: $0.rawValue) }, "Copy", "Copy")).firstMatch
        if copy.waitForExistence(timeout: 10) {
            copy.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            log("share sheet: Copy")
            return
        }
        describeScreen("share sheet without Copy")
        let close = app.buttons.matching(NSPredicate(format: "label IN %@ OR identifier IN %@",
                                                     ["Close", "close", "Cancel"], ["header.closeButton"])).firstMatch
        if close.exists {
            close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            log("share sheet: close")
        } else {
            app.swipeDown(velocity: .fast)
            log("share sheet: swipe down")
        }
    }

    /// After the last invite: out of "Who was there?" and the page after ranking.
    private func waitForAddFlowToClose(timeout: TimeInterval = 30) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isUsable(button("tab.profile")) && !text(containing: "Send the night").exists { return }
            // Back on "Who was there?" after the invite step.
            if button("who.done").exists && !text(containing: "Send the night").exists {
                tap(button("who.done"), "Done on Who was there?")
                continue
            }
            if button("moment.done").exists { tap(button("moment.done"), "Done on the new tier's page"); continue }
            // Then the page after ranking, whose Done closes it.
            if button("reveal.done").exists {
                closeReveal()
                continue
            }
            handleSystemAlerts()
            Thread.sleep(forTimeInterval: 1)
        }
        // Still on "Send the night to Sam" (the share sheet didn't report back): leave it.
        if button("Skip").exists { tap(button("Skip"), "Skip the rest") }
        wait(button("tab.profile"), "the add flow to close")
    }

    /// Sam's row is on this screen, so a tap lands on him.
    private func isSamOnScreen(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let f = element.frame
        return !f.isEmpty && app.frame.contains(CGPoint(x: f.midX, y: f.midY))
    }

    /// There, with its middle on the screen. Not `isHittable`: XCTest fails the test outright
    /// when it can't work out an element's activation point (a button on another tab, say: the
    /// new account's empty Profile has its own "Log last night →").
    private func isUsable(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let f = element.frame
        return !f.isEmpty && app.frame.contains(CGPoint(x: f.midX, y: f.midY))
    }

    /// Waits until `element` is gone (a spinner).
    private func waitWhile(_ element: XCUIElement, _ what: String, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while element.exists && Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
        if element.exists { log("still \(what) after \(Int(timeout)) s") }
    }

    /// From sign-up to the tabs: answers what a new account meets on the way (the claimed
    /// night's "You were added to …", the first-run intro and what follows it) until the tab
    /// bar can be used. Returns the claimed night's line if it showed.
    private func settleNewAccount(timeout: TimeInterval = 150) -> String? {
        var claimLine: String?
        var steps = 0
        var coverLogged = false
        let deadline = Date().addingTimeInterval(timeout)
        func noteClaim(_ alert: XCUIElement) -> Bool {
            let label = alert.label
            guard label.contains("You were added") || label.contains("added you") else { return false }
            if claimLine == nil {
                claimLine = label
                shot("sam-night-claimed")
            }
            return true
        }
        while Date() < deadline && steps < 40 {
            steps += 1
            handleSystemAlerts()
            let alert = app.alerts.firstMatch
            if alert.exists {
                _ = noteClaim(alert)
                log("alert \"\(alert.label)\"")
                let ok = alert.buttons["OK"]
                (ok.exists ? ok : alert.buttons.firstMatch).tap()
                continue
            }
            // #323's sheet in place of the alert: "Noah added you to a night", Add yours / Later.
            // At large text the sheet's buttons and the intro's can be below the fold: they count
            // when their own screen is up (its text is there), and `tap` scrolls to them. Else
            // the tabs looked usable under the cover, and every tap after this missed.
            let later = button("Later")
            if isUsable(later) || (later.exists && text(containing: "added you to a night").exists) {
                if claimLine == nil { claimLine = "Noah added you to a night (sheet)"; shot("sam-night-claimed") }
                tap(later, "Later")
                continue
            }
            // First run (a full-screen cover with no way out but through): the quiet way on after
            // a no, else the step's main button. `exists`, not `isUsable`: at large text on a small
            // phone these end the scrolling page, below the fold, and `tap` scrolls to them.
            if let step = ["firstRun.quiet", "perm.notNow", "perm.next", "perm.cta", "firstRun.next"]
                .map({ button($0) }).first(where: isThereAndEnabled) {
                tap(step, "a first-run step")
                continue
            }
            // "Who can follow you?": Anyone on Lore is already picked, and Continue is firstRun.next.
            // If that button is still coming up, wait rather than treating the tabs as ready.
            if button("firstRun.anyone").exists {
                Thread.sleep(forTimeInterval: 0.5)
                continue
            }
            let close = button("Close")
            if isUsable(close) {
                tap(close, "Close (\(text(containing: "New night out").exists ? "New night out" : "first-run step"))")
                Thread.sleep(forTimeInterval: 1)
                continue
            }
            if isUsable(button("tab.feed")) {
                // Under a cover or a sheet the tab bar is still on screen, but can't be tapped:
                // say what covers it (steps.log) and keep answering.
                if !button("tab.feed").isHittable {
                    if !coverLogged { describeScreen("tabs covered after sign-up"); coverLogged = true }
                    Thread.sleep(forTimeInterval: 1)
                    continue
                }
                // The claim can land a moment after the tabs come up.
                let late = app.alerts.firstMatch
                if claimLine == nil, late.waitForExistence(timeout: 10) { continue }
                return claimLine
            }
            Thread.sleep(forTimeInterval: 1)
        }
        describeScreen("settling the new account")
        wait(button("tab.feed"), "the tabs after sign-up", timeout: 5)
        return claimLine
    }
}
