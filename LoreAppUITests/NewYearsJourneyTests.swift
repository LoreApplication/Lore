import XCTest

// MARK: - 11. New Year's

/// The night Lore launches on, and the morning after (`-LoreNewYearsNow` sets the clock everything New
/// Year's reads). January 1, 2028, so the made-up nights, dated from the real today, are never on it.
class NewYearsJourney: SimTestCase {
    static let cardTitle = "Add your New Year's Eve"
    static let nightName = "New Year's Eve"

    func clock(_ time: String) -> [String] { ["-LoreNewYearsNow", time] }
    var eveAtEight: [String] { clock("2027-12-31T20:00:00") }
    var morning: [String] { clock("2028-01-01T11:00:00") }

    /// New night out is up. Not its title: the feed's card says the same words.
    var addAStop: XCUIElement { button("log.addAStop") }

    /// A new account, from the name to the end of first run.
    func join(_ username: String, ending: XCUIElement? = nil) {
        wait(button("Already on Lore? Log in"), "Sign up as the first screen")
        type(username.capitalized, into: field("firstRun.name"))
        wait(text(containing: "@\(username) is yours"), "the username filled in from the name")
        tap(button("firstRun.email"), "Use email instead")
        type("\(username)@fake.lore", into: field("you@email.com"))
        type(Seed.password, into: field("Password"))
        tap(button("Sign up"), "Sign up")
        tap(button("I'm 18 or older"), "I'm 18 or older")
        walkFirstRun(shots: "first-run", ending: ending)
    }

    /// Away and back, as someone does all morning. Long enough for anything that opens by itself.
    func leaveAndComeBack() {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        log("left Lore and came back")
        Thread.sleep(forTimeInterval: 5)
        handleSystemAlerts(force: true)
    }
}

final class JoinsOnNewYearsEveTests: NewYearsJourney {
    /// December 31, 8 PM: nothing to log yet, so sign-up ends on the feed and nothing opens over it.
    func testJoiningThatEveningEndsOnTheTabs() {
        launch("new", extraArguments: eveAtEight)
        join("casey")
        shot("after-first-run")
        wait(button("tip.feed"), "what the feed is for, once")
        XCTAssertFalse(text(containing: Self.cardTitle).exists, "the card waits for January 1")
        shot("feed")
        goToTab("profile")
        // Casey's own page: what was just made, and nobody else's.
        wait(text(containing: "casey"), "casey's own page")
        // A profile opens on Nights until your people are a table (`ownProfileOpening`).
        tap(button("People"), "the People tab")
        wait(button("firstPerson"), "the one thing to do next")
        XCTAssertFalse(text(containing: "Riley").exists, "no made-up page first")
        let tip = button("tip.you")
        wait(tip, "what a profile is for, once")
        shot("your-own-page")
        tap(tip, "the profile's tip")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(tip.exists, "a tap puts it away")
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(addAStop.exists, "nobody is asked to log a night that hasn't happened")
        goToTab("feed")
        goToTab("profile")
        XCTAssertFalse(tip.exists, "never twice")
    }
}

final class JoinsOnNewYearsDayTests: NewYearsJourney {
    /// January 1: "Did you go out last night?" is about New Year's Eve, and a no is an answer. The feed's
    /// card doesn't ask again, and the night doesn't open by itself.
    func testANoAboutNewYearsEveIsNotAskedAgain() {
        allowsPermissions = false
        launch("new", extraArguments: morning)
        join("riley")
        wait(button("tab.feed"), "the feed")
        XCTAssertFalse(text(containing: Self.cardTitle).waitForExistence(timeout: 5), "it was just answered")
        shot("feed")
        leaveAndComeBack()
        XCTAssertFalse(addAStop.exists, "nor by itself")
    }
}

final class BuildsNewYearsEveTests: NewYearsJourney {
    /// January 1, 11 AM, the first night this account ever logs: Lore opens on it, five stops run past
    /// midnight (one has no place), it's ranked with nothing to compare to, and six friends go on it.
    func testTheFirstNightIsNewYearsEve() {
        launch("empty", extraArguments: morning)
        wait(addAStop, "Lore opening on New Year's Eve by itself", timeout: 40)
        shot("opens-on-the-night")
        for stop in ["Ramen House", "Corner Bar", "Jazz Cellar", "Wine Bar", "Rooftop party"] { addStop(stop) }
        dismissKeyboard()
        let last = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Stop 5:")).firstMatch
        wait(last, "the fifth stop")
        XCTAssertTrue(last.label.contains("Rooftop party") && last.label.contains("AM"),
                      "past midnight, and still last: \(last.label)")
        shot("five-stops")

        openWhoSearch()
        addPersonOnLore("maya", shownName: "Maya Chen")
        addPersonOnLore("leo", shownName: "Leo Park")
        for name in ["Sam Okafor", "Jess Lin", "Theo Marsh", "Nia Cole"] { addPersonNotOnLore(name) }
        dismissKeyboard()
        shot("six-friends")
        tap(button("Save"))

        // Lore doesn't name a night by itself.
        nameNight(Self.nightName)
        let rank = rankAndReveal()
        XCTAssertTrue(rank.contains("Your first night"), "A first night says so, got \"\(rank)\"")
        shot("reveal")
        // The notifications card slides up over the page, and on a big phone at the largest text it covers the row.
        let notNow = button("nudge.close")
        if exists(notNow, within: 4) { tap(notNow, "Not now on the notifications card") }
        // The four who aren't on Lore: one row sends it to them.
        tap(wait(button("reveal.who"), "the row that sends the night"), "Send the night")
        let send = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Send the night to")).firstMatch
        wait(send, "Send the night to the four not on Lore")
        shot("send-the-night")
        tap(button("Skip"), "Skip the invite step")
        closeReveal()
        wait(text(containing: Self.nightName), "\(Self.nightName) on Profile → Nights")
        shot("on-profile")
        XCTAssertFalse(text(containing: "didn't save").exists, "Nothing failed to save")

        goToTab("feed")
        leaveAndComeBack()
        XCTAssertFalse(text(containing: Self.cardTitle).exists, "logged, so nothing asks again")
        XCTAssertFalse(addAStop.exists)
        shot("feed-after")
    }
}

final class FriendBuiltNewYearsEveTests: NewYearsJourney {
    /// January 1, and Maya already built the night with you on it: hers opens, not an empty one of yours.
    func testAFriendsNewYearsEveOpensFirst() {
        launch("empty", extraArguments: morning + ["-LoreFakeFriendsNewYearsEve", "YES"])
        wait(text(containing: "Maya added you to last night"), "Maya's night", timeout: 40)
        XCTAssertFalse(addAStop.exists)
        shot("mayas-night")
        tap(button("invite.close"), "Close")
        leaveAndComeBack()
        XCTAssertFalse(addAStop.exists, "nothing opens a second one by itself")
        goToTab("feed")
        wait(text(containing: Self.cardTitle), "yours is still there to log, on the feed")
        shot("feed-card")
    }
}
