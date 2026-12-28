import XCTest
@testable import LoreCore

/// Who can see what, in words. The rules themselves are held by supabase/tests/who_can_see_what.sql.
final class WhoCanSeeTests: XCTestCase {
    private let accounts: [Bool?] = [nil, false, true]

    private func line(_ standing: NightStanding, _ isPrivate: Bool?, _ tagged: [String]?) -> String {
        NightAudience.line(standing, isPrivateAccount: isPrivate, tagged: tagged)
    }

    // MARK: Your night

    func testAnAccountAnyoneCanFollowNamesTheFriendsOnIt() {
        XCTAssertEqual(line(.shared(saved: true), false, []), "Your followers can see this.")
        XCTAssertEqual(line(.shared(saved: true), false, ["Ava"]), "Your followers and Ava can see this.")
        XCTAssertEqual(line(.shared(saved: true), false, ["Ava", "Jo"]), "Your followers, Ava and Jo can see this.")
        XCTAssertEqual(line(.shared(saved: true), false, ["Ava", "Jo", "Sam", "Kai"]),
                       "Your followers, Ava, Jo and 2 more can see this.")
        XCTAssertEqual(line(.shared(saved: true), false, [""]), "Your followers can see this.", "nobody is named with nothing")
    }

    /// Being tagged doesn't open a private account's night: only following it does.
    func testAPrivateAccountNeverPromisesATaggedFriendCanSeeIt() {
        let said = line(.shared(saved: true), true, ["Ava"])
        XCTAssertFalse(said.contains("Ava"))
        XCTAssertEqual(said, "Your followers can see this. Friends on it can too, if they follow you.")
        XCTAssertEqual(line(.shared(saved: true), true, []), "Your followers can see this.")
    }

    /// Offline, or before the server has said: no name, and nothing about the account.
    func testWhatIsNotKnownIsLeftOut() {
        XCTAssertEqual(line(.shared(saved: true), nil, ["Ava"]), "Your followers can see this.")
        for account in accounts {
            XCTAssertEqual(line(.shared(saved: true), account, nil), "Your followers can see this.")
        }
    }

    /// A night still on the phone isn't said to be on anyone's screen, or private when it was shared.
    func testAWaitingNightSaysSo() {
        for account in accounts {
            XCTAssertEqual(line(.shared(saved: false), account, ["Ava"]), "Your followers can see this once it saves.")
            XCTAssertEqual(line(.onlyMe, account, ["Ava"]), "Only you can see this.")
            XCTAssertEqual(line(.onlyMeWaiting, account, ["Ava"]), OnlyMeCopy.waiting)
            XCTAssertEqual(line(.switching, account, ["Ava"]), OnlyMeCopy.switching)
        }
    }

    func testATapAsksForTheOtherOne() {
        XCTAssertEqual(NightStanding.onlyMe.tapAsksForOnlyMe, false)
        XCTAssertEqual(NightStanding.shared(saved: true).tapAsksForOnlyMe, true)
        XCTAssertEqual(NightStanding.shared(saved: false).tapAsksForOnlyMe, true)
        XCTAssertNil(NightStanding.switching.tapAsksForOnlyMe)
        XCTAssertNil(NightStanding.onlyMeWaiting.tapAsksForOnlyMe)
    }

    /// The switch used to say "Nobody else can see this night" while it was off.
    func testTheSwitchWhileLoggingSaysWhatItIsNow() {
        for account in accounts {
            XCTAssertEqual(NightAudience.logLine(onlyMe: true, isPrivateAccount: account), OnlyMeCopy.line)
            let off = NightAudience.logLine(onlyMe: false, isPrivateAccount: account)
            XCTAssertTrue(off.hasPrefix("Your followers will see this night."), off)
            XCTAssertEqual(off.contains("friends on Lore you add"), account == false, off)
        }
    }

    // MARK: Someone else's night

    func testBeingOnSomeonesNightSaysWhoSeesYou() {
        XCTAssertEqual(OnFriendsNight.line(owner: "Sam", myAccountIsPrivate: false),
                       "Sam's followers, and anyone with this night's link, can see you were there.")
        // Its link never names a private account; the owner's followers still see it.
        XCTAssertEqual(OnFriendsNight.line(owner: "Sam", myAccountIsPrivate: true), "Sam's followers can see you were there.")
        XCTAssertEqual(OnFriendsNight.line(owner: "Sam", myAccountIsPrivate: nil), "Sam's followers can see you were there.")
        for nobody in [nil, "", " "] {
            XCTAssertEqual(OnFriendsNight.line(owner: nobody, myAccountIsPrivate: true), "Their followers can see you were there.")
        }
    }

    func testTheListsDetailLeavesOutWhatItDoesNotHave() {
        XCTAssertEqual(OnFriendsNight.detail(owner: "Sam", date: "Dec 20"), "Added by Sam · Dec 20")
        XCTAssertEqual(OnFriendsNight.detail(owner: "Sam", date: nil), "Added by Sam")
        XCTAssertEqual(OnFriendsNight.detail(owner: " ", date: nil), "")
    }

    // MARK: Settings

    func testYourNightsFitTheAccount() {
        XCTAssertTrue(WhoCanSeeCopy.nights(isPrivateAccount: false).hasPrefix("Anyone on Lore can follow you"))
        let isPrivate = WhoCanSeeCopy.nights(isPrivateAccount: true)
        XCTAssertFalse(isPrivate.contains("Anyone"))
        XCTAssertTrue(isPrivate.contains("unless they join Lore with your invite"), "redeem_invite asks nobody")
        XCTAssertTrue(WhoCanSeeCopy.nights(isPrivateAccount: nil).hasPrefix("Your followers can see your nights. A"))
        for account in accounts { XCTAssertTrue(WhoCanSeeCopy.nights(isPrivateAccount: account).contains(OnlyMeCopy.title)) }
    }

    func testAPrivateAccountIsToldItIsStillSeenOnSomeonesNight() {
        XCTAssertTrue(WhoCanSeeCopy.tagged(isPrivateAccount: true).contains("even though your account is private"))
        XCTAssertFalse(WhoCanSeeCopy.tagged(isPrivateAccount: true).contains("link"))
        XCTAssertTrue(WhoCanSeeCopy.tagged(isPrivateAccount: false).contains("anyone with its link"))
        XCTAssertFalse(WhoCanSeeCopy.tagged(isPrivateAccount: nil).contains("link"))
    }

    func testBadgesAreSaidOnlyForAnAccountAnyoneCanFollow() {
        for account in accounts {
            XCTAssertEqual(WhoCanSeeCopy.profile(isPrivateAccount: account).contains("badges"), account == false)
        }
    }

    func testExploreFollowsTheSwitchAndTheAccount() {
        for account in accounts {
            XCTAssertTrue(WhoCanSeeCopy.explore(isPrivateAccount: account, counts: true).contains("Turn this off"))
            XCTAssertFalse(WhoCanSeeCopy.explore(isPrivateAccount: account, counts: false).contains("Turn this off"))
            let unknown = WhoCanSeeCopy.explore(isPrivateAccount: account, counts: nil)
            XCTAssertFalse(unknown.contains("Top %"), "the switch isn't known: nothing about what it does")
            for counts in [nil, true, false] as [Bool?] {
                let said = WhoCanSeeCopy.explore(isPrivateAccount: account, counts: counts)
                XCTAssertTrue(said.contains("never name anyone"), said)
                XCTAssertEqual(said.contains("Private accounts don't count"), account == true, said)
            }
        }
    }

    func testTheAnswersStayShort() {
        var all = [WhoCanSeeCopy.links, WhoCanSeeCopy.hiddenNote]
        for account in accounts {
            all += [WhoCanSeeCopy.profile(isPrivateAccount: account), WhoCanSeeCopy.nights(isPrivateAccount: account), WhoCanSeeCopy.tagged(isPrivateAccount: account)]
            all += [nil, true, false].map { WhoCanSeeCopy.explore(isPrivateAccount: account, counts: $0) }
        }
        for line in all { XCTAssertLessThanOrEqual(line.count, 215, line) }
    }
}
