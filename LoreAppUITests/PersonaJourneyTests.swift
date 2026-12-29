import XCTest

// Persona journeys: real people using Lore end to end on the fake server. One class each, so
// `-parallel-testing-enabled` spreads them over simulator clones. Every journey checks what the
// person would see and saves screenshots at the key steps (SimTestCase).
//
// Names, titles and invite codes come from LoreApp/FakeServerSeed.swift.
enum Seed {
    static let headline = "Dumplings, then dancing"
    static let topNight = "Best night of the year"
    static let inviteCode = "LOREFAKE"
    static let password = "lorefake1"
}

extension SimTestCase {
    /// Waits for the feed's top night, which means sign-in, follows and the feed all loaded.
    /// Monday to Wednesday the weekend recap leads. At Accessibility XL it fills the screen, and
    /// the lazy feed hasn't built the top night below it yet, so waiting alone times out: scroll
    /// down until the headline exists. Existence is enough: the headline can sit under the tab
    /// bar and not be hittable.
    func waitForFeed(timeout: TimeInterval = 40) {
        let headline = text(containing: Seed.headline)
        let deadline = Date().addingTimeInterval(timeout)
        // Let the feed load before scrolling, so a slow load isn't scrolled past.
        if headline.waitForExistence(timeout: min(8, timeout)) { return }
        var swipes = 0
        while Date() < deadline {
            handleSystemAlerts()
            if headline.exists {
                log("scrolled the feed to \(Seed.headline) after \(swipes) swipes")
                return
            }
            app.swipeUp(velocity: .slow)
            swipes += 1
            if headline.waitForExistence(timeout: 1) {
                log("scrolled the feed to \(Seed.headline) after \(swipes) swipes")
                return
            }
        }
        wait(headline, "the feed's top night (\(Seed.headline))", timeout: 3)
    }

    /// "+" to New night out, always, with nothing before it.
    func openNewNight() {
        tap(button("tab.add"), "+ Log a night")
        wait(text(containing: "New night out"), "New night out")
    }

    /// Picks `count` photos for the `index`th stop with the system photo picker (no library
    /// permission needed: Lore uses the out-of-process picker).
    func addPhotos(toStop index: Int, count: Int) {
        // Log a night v2: a stop's photos are in its sheet (tap its row).
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Stop \(index + 1):")).firstMatch
        tap(wait(row, "stop \(index + 1)'s row"), "stop \(index + 1)")
        let tiles = app.buttons.matching(NSPredicate(format: "identifier == %@", "photos.add"))
        wait(tiles.firstMatch, "the photo tile of stop \(index + 1)")
        let tile = tiles.firstMatch
        tap(tile, "photos for stop \(index + 1)")
        // The system picker's grid: images called "Photo, <date>" (the label varies by iOS).
        let photos = app.images.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@",
                                                     "PXGGridLayout-Info", "Photo,"))
        // A tap on a list still moving from the swipe that revealed the tile only stops it, and
        // the picker never opens (SE, Accessibility XL: stop 2's tile). The tile is then still
        // there to tap (an open picker covers it, even while its grid loads): tap it again, as a
        // person would.
        if !exists(photos.firstMatch, within: 8), !pickerLoadingView.exists, tile.exists, tile.isHittable {
            log("the picker didn't open: tapping the tile again")
            tile.tap()
        }
        if !photos.firstMatch.waitForExistence(timeout: 15) {
            // Nothing to close or swipe while the picker is still loading.
            waitWhilePickerLoads(photos.firstMatch)
        }
        if !photos.firstMatch.exists {
            handleSystemAlerts(force: true)
            describeScreen("photo picker")
            // At large text iOS's "Private Access to Photos" header pushes the grid off screen:
            // close the header, then scroll the picker.
            if let close = app.buttons.matching(NSPredicate(format: "label == 'Close'")).allElementsBoundByIndex
                .first(where: { $0.isHittable && $0.frame.minY > 100 && $0.frame.minY < 400 }) {
                close.tap()
                log("closed the picker's Private Access header")
            }
            let grid = app.scrollViews["photosView_content_scroll_view"]
            for _ in 0..<4 where !photos.firstMatch.exists {
                (grid.exists ? grid : app).swipeUp(velocity: .default)
            }
            wait(photos.firstMatch, "a photo in the picker", timeout: 45)
        }
        // iOS's "Private Access to Photos" header (and its dimming overlay) sits over the grid
        // the first time: close it, then tap each photo where it is (XCTest calls the covered
        // grid "not hittable").
        if let close = app.buttons.matching(NSPredicate(format: "label == 'Close'")).allElementsBoundByIndex
            .first(where: { $0.exists && $0.frame.minY > 100 && $0.frame.minY < 400 }) {
            close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            log("closed the picker's Private Access header")
            Thread.sleep(forTimeInterval: 1)
        }
        // Taps each photo, then the picker's Done / Add.
        func pickAndConfirm() {
            for i in 0..<count {
                let photo = photos.element(boundBy: i)
                guard photo.exists else { break }
                photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                log("picked photo \(i + 1)")
                Thread.sleep(forTimeInterval: 0.5)
            }
            shot("photo-picker")
            // The picker's Done / Add sits in its top bar (not a navigation bar on iOS 26). Not our
            // own photo tile, which is also called Add.
            let confirm = app.buttons.matching(NSPredicate(
                format: "(label == 'Done' OR label == 'Add') AND identifier != 'photos.add'")).allElementsBoundByIndex
                .first { $0.exists && $0.frame.minY < 200 && $0.frame.minY > 20 }
            if let confirm {
                let label = confirm.label
                confirm.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                log("tap picker \(label)")
            } else {
                describeScreen("picker without Done/Add")
            }
        }
        pickAndConfirm()
        // Back on the form once the picker has gone and the photos loaded.
        let removeButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Remove photo")).firstMatch
        // On a slow runner the grid can take taps before it selects anything ("Select up to 6
        // photos." still showing, run 50256090053 on Pro Max): pick again, from the open picker or
        // a reopened one. A photo must still end up on the stop.
        if !exists(removeButton, within: 30) {
            log("no photo on the stop yet: picking again")
            if !photos.firstMatch.exists, tile.exists, tile.isHittable {
                tile.tap()
                if !photos.firstMatch.waitForExistence(timeout: 15) { waitWhilePickerLoads(photos.firstMatch) }
            }
            pickAndConfirm()
        }
        wait(removeButton, "a picked photo on the stop", timeout: 30)
        // Close the stop's sheet with its Done (at accessibility sizes a swipe only scrolls it).
        let done = button("stop.done")
        if exists(done, within: 3) {
            tap(done, "Done on the stop's sheet")
        } else {
            app.swipeDown(velocity: .fast)
        }
        Thread.sleep(forTimeInterval: 1)
    }

    /// The system picker's placeholder while its own process starts.
    private var pickerLoadingView: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR label IN %@",
                                                            "PUPickerUnavailableView",
                                                            ["Loading...", "Loading…"])).firstMatch
    }

    /// The picker's first start on a slow runner can take over a minute (SE, run 50756627645).
    /// Returns as soon as `photo` is there, or the picker isn't loading.
    private func waitWhilePickerLoads(_ photo: XCUIElement, timeout: TimeInterval = 60) {
        let started = Date()
        let deadline = started.addingTimeInterval(timeout)
        while !photo.exists && pickerLoadingView.exists && Date() < deadline {
            handleSystemAlerts()
            _ = photo.waitForExistence(timeout: 1)
        }
        noteSlow(started, "the picker loading")
    }

    /// "Who was there?" (#200): search for someone on Lore and add them from the "On Lore" row.
    func addPersonOnLore(_ query: String, shownName: String) {
        openWhoSearch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(shownName), on Lore")).firstMatch
        searchPeople(query, finding: row)
        tapWhoResult(row, "add \(shownName) (on Lore)")
    }

    /// "Who was there?": add a name that isn't on Lore (they get the night when they join), with
    /// the last row of the results, "Add “Grandma Rose” as just a name" (WhoJustANameRow).
    func addPersonNotOnLore(_ name: String) {
        openWhoSearch()
        let row = button("Add \(name) as just a name")
        searchPeople(name, finding: row)
        tapWhoResult(row, "add \(name) (not on Lore)")
    }

    /// Types `query` into the people search, whose box is empty again after each person added. On a slow
    /// runner it once kept the start of the last name ("Sam Jess Lin", iPhone 15 dark AX XL, Dec 25
    /// 2026): that is logged as a finding, and typed again into the cleared box, as in `addStop`. The
    /// row must still be exactly the person asked for.
    private func searchPeople(_ query: String, finding row: XCUIElement) {
        let box = field("Search people")
        type(query, into: box)
        guard !exists(row, within: 5) else { return }
        log("FINDING: the people search holds \"\(box.value as? String ?? "")\", not \"\(query)\"; typing it again")
        type(query, into: box, clearing: true)
    }

    /// Taps a result under "Who was there?"'s search, with the keyboard still up. The keyboard's
    /// Done can't put it away here: Done adds the typed text as a name (WhoWasThereView.submit),
    /// so "maya" would go on the night as a name and the results would clear. On a small phone
    /// the results sit under the keyboard, and the middle of the screen (where `reveal` swipes)
    /// is the Save button, so this scrolls the list itself until the row can be tapped.
    func tapWhoResult(_ row: XCUIElement, _ what: String) {
        wait(row, what)
        let list = app.scrollViews.containing(NSPredicate(format: "label == %@", "Search people")).firstMatch
        for i in 0..<6 where !row.isHittable {
            (list.exists ? list : app).swipeUp(velocity: .slow)
            if row.isHittable { log("revealed \(what) after \(i + 1) swipes of the list") }
        }
        row.tap()
        log("tap \(what)")
    }

    /// After Save on the full search: people not on Lore get an invite step; skip it, as
    /// someone sending the link later would. Back on "Who was there?", Done closes the flow.
    /// Returns once the add flow has closed.
    func finishWhoWasThere(landingOn title: String) {
        let deadline = Date().addingTimeInterval(40)
        Thread.sleep(forTimeInterval: 1.5)
        // The screen's own title, not an untagged night's "Who was there? Add people" row (E1).
        let whoScreen = app.staticTexts.matching(NSPredicate(format: "label == %@", "Who was there?")).firstMatch
        while Date() < deadline {
            let done = button("who.done")
            if done.exists {
                tap(done, "Done on Who was there?")
                Thread.sleep(forTimeInterval: 1.5)
                continue
            }
            // Launch 1.1: a new tier of your web (#363) has its own page first, one Done.
            let momentDone = button("moment.done")
            if momentDone.exists {
                tap(momentDone, "Done on the new tier's page")
                Thread.sleep(forTimeInterval: 1.5)
                continue
            }
            // Once ever, after the first night: the page about Always and motion.
            if button("always.continue").exists {
                passAlwaysPage()
                continue
            }
            // Then the end page (#366): the card, the web moment and rewards, one Done.
            let endDone = button("share.done")
            if endDone.exists {
                tap(endDone, "Done on the end page")
                // One tap closes it. The share card once lay over Done on nights with photos, and
                // this loop tapped it until time ran out, then found the title on the card itself.
                let closes = Date().addingTimeInterval(10)
                while endDone.exists && Date() < closes { Thread.sleep(forTimeInterval: 0.5) }
                if endDone.exists {
                    XCTFail("Done on the end page didn't close the add flow")
                    return
                }
                continue
            }
            if text(containing: title).exists && !whoScreen.exists { return }
            let skip = button("Skip")
            if skip.exists && !whoScreen.exists {
                tap(skip, "Skip the invite step")
            } else {
                Thread.sleep(forTimeInterval: 1)
            }
        }
        wait(text(containing: title), "\(title) on Profile → Nights")
    }

    /// Taps a switch on its right edge, where the knob is (the middle of a SwiftUI toggle row is
    /// its label, which doesn't toggle).
    func flip(_ toggle: XCUIElement) {
        reveal(toggle)
        let before = toggle.value as? String
        let name = toggle.label
        let inner = toggle.switches.firstMatch
        if inner.exists && inner.isHittable {
            inner.tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        log("flip \(name) from \(before ?? "?")")
        let deadline = Date().addingTimeInterval(10)
        while (toggle.value as? String) == before && Date() < deadline { Thread.sleep(forTimeInterval: 0.3) }
    }

    /// Buttons on screen with no VoiceOver label at all (no label and no identifier VoiceOver
    /// could read), as "type @ frame".
    func unlabeledButtons() -> [String] {
        guard let root = try? app.snapshot() else { return [] }
        let screen = app.frame
        var out: [String] = []
        let kinds: [XCUIElement.ElementType] = [.button, .switch, .link]
        // A SwiftUI Menu shows up as its labelled button ("More options for @maya") with a
        // nameless button of exactly the same frame inside it (the menu's own control). VoiceOver
        // reads the labelled one and doesn't stop inside it, so that inner one isn't reported.
        // A SwiftUI Toggle is the same: its named switch ("Only me") holds the nameless switch it draws,
        // of another size: 63 wide in one of 61 at default text, much narrower than its row at the
        // largest. VoiceOver stops on the named one only
        // (OnlyMeRowVoiceOverTests), so a switch inside a named switch isn't reported either.
        // Any other nameless control is, nested or not.
        func sameFrame(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1
                && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
        }
        func isOwnControl(_ node: XCUIElementSnapshot, of named: XCUIElementSnapshot?) -> Bool {
            guard let named else { return false }
            if sameFrame(named.frame, node.frame) { return true }
            return named.elementType == .switch && node.elementType == .switch
                && named.frame.insetBy(dx: -4, dy: -4).contains(node.frame)
        }
        func walk(_ node: XCUIElementSnapshot, namedControl: XCUIElementSnapshot?) {
            if node.elementType == .keyboard { return }
            let isControl = kinds.contains(node.elementType)
            let nameless = node.label.trimmingCharacters(in: .whitespaces).isEmpty
            if isControl, nameless, node.frame.width > 1, node.frame.height > 1, screen.intersects(node.frame),
               !isOwnControl(node, of: namedControl) {
                out.append("\(node.elementType.rawValue) id=\(node.identifier) @ \(Int(node.frame.minX)),\(Int(node.frame.minY)) \(Int(node.frame.width))x\(Int(node.frame.height))"
                           + (namedControl.map { " inside \($0.elementType.rawValue) \"\($0.label)\" \($0.frame)" } ?? ""))
            }
            let named = isControl && !nameless ? node : nil
            for child in node.children { walk(child, namedControl: named) }
        }
        walk(root, namedControl: nil)
        return out
    }
}

// MARK: - 1. A new user's first night

final class NewUserFirstNightTests: SimTestCase {
    /// Open sign-up: someone who found Lore on their own signs up with no code (there is no
    /// invite code box), skips ahead from the intro, logs a night with two stops, ranks it, sees
    /// it land at #1, and finds it on Profile → Nights. Nobody brought them, so they follow nobody.
    func testNewUserSignsUpLogsRanksAndSeesTheReveal() {
        launch("new")
        // A new install opens on Sign up (growth canvas C2), with Log in a tap away.
        wait(button("Already on Lore? Log in"), "Sign up as the first screen")
        let codeBox = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ OR label == %@", "From a friend", "Invite code")).firstMatch
        XCTAssertFalse(codeBox.waitForExistence(timeout: 2), "No invite code box: sign-up is open")
        firstNightJourney(email: "casey@fake.lore", username: "casey", credited: false)
    }

    /// The same journey for someone who arrives through Maya's invite link (`lore://invite/CODE`,
    /// what the invite page's "Open in Lore" opens). They type no code: the link's code goes with
    /// the sign-up, so Maya is credited and the new account follows her.
    func testNewUserFromAFriendsLinkIsCreditedToTheInviter() throws {
        launch("new")
        wait(button("Already on Lore? Log in"), "Sign up as the first screen")
        let link = try XCTUnwrap(URL(string: "lore://invite/\(Seed.inviteCode)"))
        app.open(link)
        log("open \(link.absoluteString)")
        handleSystemAlerts(force: true)
        wait(button("Already on Lore? Log in"), "Sign up, after the link opened Lore")
        // Someone who has an account can still get to Log in, and back.
        tap(button("Already on Lore? Log in"), "Log in, with an invite waiting")
        wait(button("Forgot password?"), "the log in form stays up")
        tap(button("Don't have an account? Sign up"), "back to Sign up")
        firstNightJourney(email: "riley@fake.lore", username: "riley", credited: true)
    }

    /// Sign up (no code typed), 18+, the intro, a two-stop night, the rank and the reveal, Who was
    /// there (Maya is on Lore for this account only when `credited`), the share card, and Nights.
    private func firstNightJourney(email: String, username: String, credited: Bool) {
        // Step 1: your name, and the username fills itself in with the first free one.
        type(username.capitalized, into: field("firstRun.name"))
        wait(text(containing: "@\(username) is yours"), "the username filled in from the name")
        shot(credited ? "sign-up-name-from-link" : "sign-up-name")
        tap(button("firstRun.next"), "Continue")
        type(email, into: field("you@email.com"))
        type(Seed.password, into: field("Password"))
        shot(credited ? "sign-up-filled-from-link" : "sign-up-filled")
        tap(button("Sign up"), "Sign up")
        // 18+ at sign up (#246): on the fake server the gate shows Lore's own card.
        tap(button("I'm 18 or older"), "I'm 18 or older")

        walkFirstRun(shots: credited ? "onboarding-from-link" : "onboarding")
        tap(button("tab.feed"), "Feed")
        tap(button("tab.add"), "+")

        wait(text(containing: "New night out"), "New night out")
        wait(text(containing: "Which night comes to mind?"), "a first night can be any night")
        addStop("Taco Spot")
        type("First night out", into: field("night.name"))
        dismissKeyboard()
        addStop("Corner Bar")
        shot(credited ? "first-night-filled-from-link" : "first-night-filled")

        let rank = rankAndReveal()
        XCTAssertTrue(rank.contains("#1"), "A first night is #1, got \"\(rank)\"")
        XCTAssertTrue(text(containing: "Your next night gets ranked against this one.").exists, "what comes next, not a count")
        shot(credited ? "reveal-from-link" : "reveal")

        tap(button("reveal.done"), "Done")
        wait(text(containing: "Who was there?"), "Who was there?")
        // The invite loop's "Who was there?": the share option, and Done always works.
        wait(button("who.done"), "Done on Who was there?")
        shot(credited ? "share-the-night-from-link" : "share-the-night")
        // Who was there's search lists the people you follow. Maya's invite link made the new
        // account follow her; a cold sign-up follows nobody.
        openWhoSearch()
        type("maya", into: field("Search people"))
        let inviter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Maya Chen, on Lore")).firstMatch
        if credited {
            XCTAssertTrue(exists(inviter, within: 10), "The inviter is found on Lore: the link credited her")
        } else {
            XCTAssertFalse(exists(inviter, within: 5), "A cold sign-up follows nobody, so no inviter is found")
        }
        shot(credited ? "who-was-there-search-from-link" : "who-was-there-search")
        // Skip steps aside while a name is typed, so it never covers the results.
        tap(button("Clear search"), "Clear search")
        tap(button("Skip"))
        // Back on "Who was there?": Done always works.
        skipWhoWasThere()

        wait(text(containing: "First night out"), "the new night on Profile → Nights")
        shot(credited ? "nights-after-first-night-from-link" : "nights-after-first-night")
    }
}

// MARK: - 2. A power user with 60 nights

final class PowerUserTests: SimTestCase {
    /// Browses a long feed and likes a night, checks Profile counts 60 nights, edits the #1
    /// night's name and re-ranks it, and sees the new name in the list.
    func testPowerUserBrowsesEditsAndReranks() {
        launch("power")
        waitForFeed()
        shot("feed")
        react(.legendary, "React Legendary on the top night")
        for _ in 0..<6 { app.swipeUp(velocity: .fast) }
        log("scrolled the feed")
        shot("feed-scrolled")

        goToTab("profile")
        // Profile should open at its top (photo, name, "60 nights · …"). Both tabs share one scroll
        // view, so after scrolling the feed it opened part way down. Recorded as a finding, not a
        // failure.
        let photo = button("Profile photo")
        if !exists(photo, within: 10) || !photo.isHittable {
            log("FINDING: after scrolling the feed, Profile opens scrolled down (profile photo not on screen)")
        }
        // "60 nights · 9 people" (ProfileHeaderLine), or just "60 nights".
        let count = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[0-9,]+ nights( · .*)?$")).firstMatch
        wait(count, "the nights count under the name")
        XCTAssertTrue(count.label.contains("60 nights"), "Profile should count 60 nights, says \"\(count.label)\"")
        shot("profile")
        // Your nights sits under the #1 card and Your people. It used to build every card at once
        // (a VStack, not lazy): with 60 nights, ~900 accessibility elements. Recorded so the cost
        // shows in every run.
        let firstRow: XCUIElement
        let gallery = app.buttons.matching(NSPredicate(format: "label == %@", "Gallery")).firstMatch
        if exists(gallery, within: 3) {
            // Profile v2 (People · Nights · Gallery): Profile opens on People once it has someone,
            // so open Nights: the #1, Lately, then the next few ranked nights' cards. The #2
            // night's carries its rank ("Rank 2", NightRankColumn).
            scrollToProfileNightsTab()
            tap(button("Nights"), "Profile's Nights tab")
            firstRow = element("Rank 2")
            scrollTo(firstRow, "the #2 night's card in Nights")
        } else {
            // The #1 night is the card above; the list starts at Number 2.
            firstRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Number 2,")).firstMatch
            scrollTo(firstRow, "the first row of Your nights")
        }
        shot("nights-list")
        let started = Date()
        let size = probe("nights-list size")
        let took = Date().timeIntervalSince(started)
        if took > 5 {
            log(String(format: "FINDING: Profile with 60 nights: %d accessibility elements, %.1f s to read them", size, took))
        }

        editNightFromProfile(Seed.topNight)
        let title = field("night.name")
        type("Best night, edited", into: title, clearing: true)
        dismissKeyboard()
        let rerank = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Re-rank night")).firstMatch
        tap(rerank, "Re-rank night")
        wait(button("rank.bucket.loved"), "the re-rank's gut take")
        shot("rerank")
        let save = button("Save changes")
        rankUntil({ !$0.contains("rank.bucket.loved") && !$0.contains("rank.compare.new") && $0.contains("Save changes") })
        tap(save)
        wait(text(containing: "Best night, edited"), "the edited name in the list")
        XCTAssertFalse(text(containing: Seed.topNight).exists, "The old name is gone")
        shot("nights-after-edit")
    }
}

// MARK: - 3. Four stops, photos, a friend and a name that isn't on Lore

final class MultiStopNightTests: SimTestCase {
    func testFourStopNightWithPhotosAndTags() {
        launch("regular")
        waitForFeed()
        openNewNight()
        for stop in ["Ramen House", "Corner Bar", "Jazz Cellar", "Bagel Place"] { addStop(stop) }
        shot("four-stops")
        addPhotos(toStop: 0, count: 2)
        addPhotos(toStop: 1, count: 1)
        // Under the stops.
        type("Four stop Friday", into: field("night.name"))
        dismissKeyboard()
        shot("photos-added")

        _ = rankAndReveal()
        shot("reveal")
        tap(button("reveal.done"), "Done")
        wait(text(containing: "Who was there?"), "Who was there?")
        openWhoSearch()
        addPersonOnLore("maya", shownName: "Maya Chen")
        addPersonNotOnLore("Grandma Rose")
        dismissKeyboard()
        shot("who-was-there")
        tap(button("Save"))
        finishWhoWasThere(landingOn: "Four stop Friday")
        openNightFromProfile("Four stop Friday")
        describeScreen("the night's page")
        wait(text(containing: "Grandma Rose"), "the typed name on the night")
        wait(text(containing: "maya"), "Maya's tag on the night")
        XCTAssertFalse(text(containing: "didn't save").exists, "Nothing failed to save")
        shot("night-with-tags")
    }
}

// MARK: - 4. A private account

final class PrivateAccountTests: SimTestCase {
    /// The Private account switch and Follow requests are on Settings > Privacy > Who can see what,
    /// behind Profile's gear, which says how many people are waiting.
    func testPrivateAccountHandlesRequestsAndSwitchesPublic() {
        launch("private")
        goToTab("profile")
        // Omar and Zoe are waiting: the gear says so to VoiceOver (settingsButtonLabel).
        let gear = wait(button("Settings, 2 follow requests"), "the Settings gear with 2 follow requests", timeout: 30)
        tap(gear, "Settings")
        // 1.1 moved the switch and the requests off the Settings list, onto Who can see what.
        let who = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Who can see what")).firstMatch
        scrollTo(who, "Who can see what in Settings")
        tap(who, "Who can see what")
        let toggle = app.switches.matching(NSPredicate(format: "label CONTAINS %@", "Private account")).firstMatch
        // The page is a lazy list: at large text the switch isn't built until it scrolls near.
        scrollTo(toggle, "the Private account switch on Who can see what")
        XCTAssertEqual(toggle.value as? String, "1", "The account starts private")
        shot("private-on")

        let requests = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Follow requests")).firstMatch
        // The row sits under the switch: at the largest text sizes it starts below the fold.
        scrollTo(requests, "the Follow requests row on Who can see what")
        tap(requests, "Follow requests")
        wait(text(containing: "Omar Farouk"), "Omar's request")
        let accept = app.buttons.matching(NSPredicate(format: "label == %@", "Accept"))
        XCTAssertEqual(accept.count, 2, "Two people are waiting")
        shot("requests")
        tap(accept.firstMatch, "Accept")
        let deadline = Date().addingTimeInterval(15)
        while accept.count > 1 && Date() < deadline { Thread.sleep(forTimeInterval: 0.3) }
        XCTAssertEqual(accept.count, 1, "One request left after accepting")
        shot("request-accepted")
        // The requests sheet's Done, not Settings' own Done under it.
        tap(app.navigationBars["Follow requests"].buttons["Done"], "Done on Follow requests")
        // The sheet must be gone before looking for the switch under it: on a missed tap the
        // sheet stays, and the swipes and the flip then land on it (iPhone 15 light, run 50792972354).
        let requestsSheet = app.navigationBars["Follow requests"]
        for _ in 0..<2 where !requestsSheet.waitForNonExistence(timeout: 8) {
            log("Follow requests still open after Done: tapping Done again")
            if requestsSheet.buttons["Done"].exists { requestsSheet.buttons["Done"].tap() }
        }
        XCTAssertFalse(requestsSheet.exists, "Follow requests closed after Done")

        flip(toggle)
        XCTAssertEqual(toggle.value as? String, "0", "Switched to public")
        XCTAssertFalse(text(containing: "Couldn't change").exists)
        shot("private-off")
        flip(toggle)
        XCTAssertEqual(toggle.value as? String, "1", "Private again")
        shot("private-again")
    }
}

// MARK: - 5. Offline mid-log, then back online

final class OfflineMidLogTests: SimTestCase {
    func testNightLoggedOfflineIsKeptAndTheAppRecovers() {
        launch("regular")
        waitForFeed()
        openNewNight()
        addStop("Wine Bar")
        type("Offline night", into: field("night.name"))
        dismissKeyboard()
        setOffline(true)
        addStop("Slice Shop")
        shot("logging-offline")

        _ = rankAndReveal()
        tap(button("reveal.done"), "Done")
        wait(text(containing: "Who was there?"), "Who was there?")
        skipWhoWasThere()

        wait(text(containing: "didn't save to the server"), "the didn't-save banner", timeout: 40)
        XCTAssertTrue(text(containing: "No connection").exists, "The banner says why")
        // Where the add flow lands (Profile; with Profile v2 its Nights tab, which comes up as the
        // add flow's sheet finishes closing), next to the banner.
        XCTAssertTrue(exists(text(containing: "Offline night"), within: 5), "The night is kept on the phone")
        shot("offline-banner")

        setOffline(false)
        tap(button("Dismiss"), "dismiss the banner")
        goToTab("feed")
        waitForFeed()
        react(.legendary, "React Legendary, back online")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(text(containing: "Couldn't save your reaction").exists, "Back online, writes work")
        shot("back-online")

        // Back online, does the night logged offline reach the server? The banner said "Try
        // again", but nothing retries it. Recorded as a finding in steps.log, not a failure.
        goToTab("profile")
        editNightFromProfile("Offline night")
        // Edit night loads the night's stops from the server; stops it can't find say so.
        let notOnServer = text(containing: "isn't on the server")
        if exists(notOnServer, within: 15) {
            log("FINDING: back online, the night logged offline is still only on this phone (no retry; lost on relaunch)")
        } else {
            log("offline night reached the server after reconnecting")
        }
        shot("offline-night-after-reconnect")
        tap(button("Cancel"))
    }
}

// MARK: - 5b. Opened offline, after having used the app

final class OfflineOpenTests: SimTestCase {
    /// Lore is used once, closed, and opened with no connection: your nights and the feed are there, a
    /// night can be logged and ranked, and it goes once the connection is back.
    func testOpeningOfflineShowsYourNightsAndFeedAndANightLoggedThenIsSentLater() {
        keepsServerState = true
        launch("regular")
        waitForFeed()
        seeMyNight(Seed.topNight, "your nights, online")
        // Written as they change; a moment for the photos.
        Thread.sleep(forTimeInterval: 2)
        app.terminate()

        keepsPhone = true
        setOffline(true)
        launch("regular")
        waitForFeed()
        wait(app.staticTexts["offline.line"].firstMatch, "the quiet line")
        XCTAssertTrue(text(containing: "Showing your last update").exists)
        XCTAssertFalse(text(containing: "Couldn't load your nights").exists)
        shot("feed-opened-offline")
        seeMyNight(Seed.topNight, "your nights, offline")
        shot("profile-opened-offline")

        openNewNight()
        addStop("Wine Bar")
        type("Ranked offline", into: field("night.name"))
        dismissKeyboard()
        _ = rankAndReveal()
        tap(button("reveal.done"), "Done")
        wait(text(containing: "Who was there?"), "Who was there?")
        skipWhoWasThere()
        XCTAssertTrue(exists(text(containing: "Ranked offline"), within: 10), "The night is in your nights")
        XCTAssertTrue(exists(text(containing: "saved on this phone"), within: 10), "The line says where it is")
        XCTAssertFalse(text(containing: "didn't save to the server").exists)
        shot("logged-after-opening-offline")

        setOffline(false)
        goToTab("feed")
        let line = app.staticTexts["offline.line"].firstMatch
        XCTAssertTrue(line.waitForNonExistence(timeout: 60), "Back online, the line goes")
        shot("back-online")
        seeMyNight("Ranked offline", "still there with the server's nights in")
    }

    /// Profile → Nights has a card for this night.
    private func seeMyNight(_ title: String, _ what: String) {
        goToTab("profile")
        if exists(app.buttons.matching(NSPredicate(format: "label == %@", "Gallery")).firstMatch, within: 3) {
            scrollToProfileNightsTab()
            tap(button("Nights"), "Profile's Nights tab")
        }
        wait(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch, what)
    }
}

// MARK: - 6. Every permission denied

final class PermissionsDeniedTests: SimTestCase {
    /// Location (at launch) and contacts (Explore's people search) are denied. The app still loads
    /// the feed, says contacts are off, and logs a night with photos (the picker needs no library
    /// access).
    func testAppWorksWithLocationContactsAndPhotosDenied() {
        allowsPermissions = false
        launch("regular")
        waitForFeed()
        shot("feed-location-denied")

        // With the Explore tab (LaunchFlags.exploreTab) people are found from Explore's search,
        // not a Find Friends button on the feed. Before typing, the search offers your contacts:
        // "Check my contacts" ("Continue" before iOS has asked) when it has nothing else to show,
        // else "Friends from your contacts".
        goToTab("explore")
        tap(element("Search people, places, nights"), "Explore's search")
        let contacts = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@ OR label BEGINSWITH %@",
                                                        "Check my contacts", "Continue",
                                                        "Friends from your contacts")).firstMatch
        wait(contacts, "the search's contacts button")
        // People you may know loading can swap one for the other: tap the one that settled.
        Thread.sleep(forTimeInterval: 1)
        tap(contacts, "contacts in Explore's search")
        wait(text(containing: "Contact access is off"), "the contacts-off message", timeout: 30)
        shot("contacts-denied")
        tap(button("Cancel"), "Cancel the search")

        openNewNight()
        addStop("Taco Spot")
        type("Denied night", into: field("night.name"))
        dismissKeyboard()
        addPhotos(toStop: 0, count: 1)
        _ = rankAndReveal()
        tap(button("reveal.done"), "Done")
        wait(text(containing: "Who was there?"), "Who was there?")
        skipWhoWasThere()
        wait(text(containing: "Denied night"), "the night on Profile → Nights")
        XCTAssertFalse(text(containing: "didn't save").exists)
        shot("logged-with-permissions-denied")
    }
}

// MARK: - 7. Largest text, VoiceOver labels

final class LargestTextAccessibilityTests: SimTestCase {
    func testLargestTextKeyControlsAreLabelledAndReachable() {
        launch("regular", textSize: "ax-xxxl")
        waitForFeed(timeout: 60)
        var report: [String] = []

        for id in ["tab.feed", "tab.add", "tab.profile"] {
            let tab = wait(button(id), id)
            XCTAssertFalse(tab.label.isEmpty, "\(id) has a VoiceOver label")
            XCTAssertTrue(tab.isHittable, "\(id) can be tapped at the largest size")
        }
        // Monday to Wednesday the weekend recap leads, so the first card can be screens down,
        // where the lazy feed hasn't built it yet: scroll to it rather than wait for it.
        scrollTo(button("feed.react"), "the first card's reactions", swipes: 30)
        XCTAssertTrue(button("Comments").exists, "Comments has a label")
        shot("feed-largest")
        report += unlabeledButtons().map { "feed: \($0)" }

        goToTab("profile")
        // Omar's follow request is waiting, and the gear says so (settingsButtonLabel).
        wait(button("Settings, 1 follow request"), "Settings, with Omar's follow request")
        wait(button("Edit profile"), "Edit profile")
        shot("profile-largest")
        report += unlabeledButtons().map { "profile: \($0)" }

        openNewNight()
        XCTAssertTrue(button("Close").exists, "New night out's X is labelled Close")
        XCTAssertTrue(button("Another night").exists, "The calendar can be opened")
        // Log a night v2 (#366): the stop search is in "Add a stop"'s sheet.
        tap(wait(button("log.addAStop"), "Add a stop"), "Add a stop")
        let search = field("log.stopSearch")
        XCTAssertEqual(search.label, "Search a place")
        addStop("Taco Spot")
        // The Rank bar steps aside while the keyboard is up.
        dismissKeyboard()
        reveal(button("Rank this night\u{00A0}→"))
        shot("log-largest")
        report += unlabeledButtons().map { "log: \($0)" }

        _ = rankAndReveal()
        reveal(button("reveal.done"))
        shot("reveal-largest")
        report += unlabeledButtons().map { "reveal: \($0)" }
        tap(button("reveal.done"), "Done")
        wait(button("who.done"), "Who was there?")
        shot("who-was-there-largest")
        report += unlabeledButtons().map { "who was there: \($0)" }
        skipWhoWasThere()

        let file = Self.resultsRoot.appendingPathComponent(Self.cell)
            .appendingPathComponent("unlabeled-buttons.txt")
        try? report.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(report.isEmpty, "Buttons VoiceOver can't name:\n" + report.joined(separator: "\n"))
    }
}

/// Sign-up from a night's link, and "Who can follow you?" (Dec 28 2026).
final class SignUpChoicesTests: SimTestCase {
    private func signUp(_ username: String) {
        type(username.capitalized, into: field("firstRun.name"))
        wait(text(containing: "@\(username) is yours"), "the username filled in from the name")
        tap(button("firstRun.next"), "Continue")
        type("\(username)@fake.lore", into: field("you@email.com"))
        type(Seed.password, into: field("Password"))
        tap(button("Sign up"), "Sign up")
        tap(button("I'm 18 or older"), "I'm 18 or older")
    }

    /// The night was deleted, set to Only me, or is a private account's: one line, then the usual start.
    func testANightThatIsGoneGoesOnToTheSteps() throws {
        launch("new")
        wait(button("Already on Lore? Log in"), "Sign up as the first screen")
        app.open(try XCTUnwrap(URL(string: "lore://night/6b1f0000-0000-4000-8000-00000000dead")))
        handleSystemAlerts(force: true)
        signUp("riley")
        // It's up for three seconds. `wait` stops looking for longer than that to answer system alerts,
        // so this looks all the time.
        XCTAssertTrue(text(containing: "isn't available to you right now").waitForExistence(timeout: 30),
                      "what happened to the night")
        shot("night-gone")
        walkFirstRun(shots: "steps-after-a-gone-night")
    }

    /// No connection at "People you approve": it says so and stays on the question, and goes on once it's
    /// saved.
    func testPeopleYouApproveWithNoConnection() {
        launch("new")
        signUp("casey")
        tap(button("firstRun.next"), "Looks good")
        tap(button("firstRun.startFresh"), "Start fresh")
        wait(button("firstRun.anyone"), "Who can follow you?")
        XCTAssertTrue(button("firstRun.anyone").isSelected, "Anyone on Lore is picked already")
        tap(button("firstRun.approved"), "People you approve")
        shot("people-you-approve")
        setOffline(true)
        tap(button("firstRun.next"), "Continue")
        wait(text(containing: "This isn't saved yet"), "that it isn't saved", timeout: 20)
        XCTAssertTrue(button("firstRun.approved").exists, "still on the question")
        shot("not-saved")
        setOffline(false)
        tap(button("firstRun.next"), "Try again")
        XCTAssertTrue(button("firstRun.approved").waitForNonExistence(timeout: 20), "saved: on to the next step")
    }
}
