import XCTest
@testable import LoreCore

final class AccountChangesTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let two = UsernameChange.Status(username: "sam", changesLeft: 2)

    // MARK: Username

    func testReadsWhatTheServerAnswers() throws {
        let some = try JSONDecoder().decode(UsernameChange.Status.self, from: Data(
            #"{"username":"sam","changes_left":2,"next_change_at":null}"#.utf8))
        XCTAssertEqual(some, two)
        let none = try JSONDecoder().decode(UsernameChange.Status.self, from: Data(
            #"{"username":"sam","changes_left":0,"next_change_at":"2027-01-27T21:04:05.123456+00:00"}"#.utf8))
        XCTAssertEqual(none.changesLeft, 0)
        XCTAssertEqual(UsernameChange.note(none, typed: "sam", state: .empty, timeZone: utc),
                       "You can change it again after January 27.")
    }

    func testTheLineSaysHowOftenBeforeAnythingIsTyped() {
        XCTAssertEqual(UsernameChange.note(two, typed: "sam", state: .empty),
                       "You can change it twice in 30 days. No one else can take your old one.")
        XCTAssertTrue(UsernameChange.note(.init(username: "sam", changesLeft: 1), typed: "sam", state: .empty)
            .hasPrefix("You can change it once more for now."))
        XCTAssertTrue(UsernameChange.note(.init(username: "sam", changesLeft: 4), typed: "sam", state: .empty)
            .hasPrefix("You can change it 4 times in 30 days."), "the number is the server's")
        XCTAssertEqual(UsernameChange.note(.init(username: "sam", changesLeft: 0), typed: "sam", state: .empty),
                       "You can't change it again yet.")
    }

    func testTheLineFollowsTheCheck() {
        func note(_ typed: String, _ state: FirstRunHandle.State) -> String { UsernameChange.note(two, typed: typed, state: state) }
        XCTAssertEqual(note("sa", .short), "Use 3 to 20 letters, numbers, dots or underscores.")
        XCTAssertEqual(note("sam.nyc", .checking), "Checking…")
        XCTAssertEqual(note("sam.nyc", .free(insteadOf: nil)), "@sam.nyc is free. Tap Save to change it.")
        XCTAssertEqual(note("ava", .taken), "That username's taken. Try another.")
        XCTAssertEqual(note("", .empty), "Choose a username.")
        XCTAssertTrue(note("sam.nyc", .unknown).hasPrefix("Couldn't check"))
    }

    func testWhatStopsSave() {
        func problem(_ typed: String, _ state: FirstRunHandle.State, _ status: UsernameChange.Status? = nil) -> String? {
            UsernameChange.problem(status ?? two, typed: typed, state: state)
        }
        XCTAssertNil(problem("sam", .taken), "your own, unchanged")
        XCTAssertNil(problem("sam.nyc", .free(insteadOf: nil)))
        XCTAssertNil(problem("sam.nyc", .unknown), "the server has the last word")
        XCTAssertNil(problem("sam.nyc", .checking), "a quick Save doesn't wait for the check")
        XCTAssertEqual(problem("ava", .taken), UsernameChange.Answer.taken.problem)
        XCTAssertEqual(problem("", .empty), "Choose a username.")
        XCTAssertNotNil(problem("sa", .short))
        XCTAssertNotNil(problem("Sam Park", .free(insteadOf: nil)))
        XCTAssertNotNil(problem("sam.nyc", .free(insteadOf: nil), .init(username: "sam", changesLeft: 0)))
        XCTAssertNil(problem("sam", .empty, .init(username: "sam", changesLeft: 0)), "the rest of the page still saves")
        XCTAssertEqual(problem(PostFilter.rot13("avttre"), .free(insteadOf: nil)), PostFilter.refusal)
        // A username from before sign-up had these rules is still theirs.
        XCTAssertNil(problem("SAM-1", .empty, .init(username: "SAM-1", changesLeft: 2)))
    }

    /// 1.0 let you have capitals and the field doesn't, so typing yours back in read as someone else's.
    func testYourOwnNameWithoutItsCapitalsIsNotTaken() {
        let mine = UsernameChange.Status(username: "SamNYC", changesLeft: 2)
        XCTAssertNil(UsernameChange.problem(mine, typed: "samnyc", state: .taken))
        XCTAssertTrue(UsernameChange.note(mine, typed: "samnyc", state: .taken).hasPrefix("You can change it twice"))
        XCTAssertNotNil(UsernameChange.problem(mine, typed: "samny", state: .taken))
    }

    func testEveryAnswerButSavedHasALine() {
        for a in [UsernameChange.Answer.taken, .invalid, .limit] { XCTAssertNotNil(a.problem) }
        XCTAssertNil(UsernameChange.Answer.saved.problem)
        XCTAssertNil(UsernameChange.Answer(rawValue: "something new"))
    }

    // MARK: How you log in

    func testOnlyAppleMeansNoEmailLogIn() {
        XCTAssertTrue(AccountLogIn.onlyApple(providers: ["apple"]))
        XCTAssertFalse(AccountLogIn.onlyApple(providers: ["email", "apple"]))
        XCTAssertFalse(AccountLogIn.onlyApple(providers: ["email"]))
        XCTAssertFalse(AccountLogIn.onlyApple(providers: []), "can't tell: the rows show, and the server answers")
    }

    func testTheLineUnderAccount() {
        XCTAssertNil(AccountLogIn(email: "sam@example.com").footer)
        XCTAssertEqual(AccountLogIn(email: "sam@example.com", pendingEmail: "sam@new.com").footer,
                       "sam@new.com isn't confirmed yet. Open the link in the email we sent there, or send a new one.")
        XCTAssertTrue(AccountLogIn(email: "x@privaterelay.appleid.com", onlyApple: true).footer!.contains("no Lore password"))
    }

    func testAnUnconfirmedEmailIsLeftOutAfterADay() {
        let now = ISO8601DateFormatter().date(from: "2026-12-28T20:00:00Z")!
        func pending(_ sent: String?) -> String? { AccountLogIn.pending(newEmail: "sam@new.com", sentAt: sent, now: now) }
        XCTAssertEqual(pending("2026-12-28T19:00:00.123456Z"), "sam@new.com")
        XCTAssertNil(pending("2026-12-27T19:00:00Z"), "a typo doesn't stay there for good")
        XCTAssertNil(pending(nil), "a new password ended its link")
        XCTAssertNil(AccountLogIn.pending(newEmail: nil, sentAt: "2026-12-28T19:00:00Z", now: now))
    }

    // MARK: Email

    func testEmailIsCheckedBeforeTheServerIsAsked() {
        func problem(_ typed: String, password: String = "secret1") -> String? {
            EmailChange.problem(current: "sam@example.com", typed: typed, password: password)
        }
        XCTAssertNil(problem("sam@new.com"))
        XCTAssertNil(problem(" sam@new.com "), "QuickType adds a space")
        XCTAssertEqual(problem(" "), "Enter your new email.")
        XCTAssertEqual(problem("Sam@Example.com"), "That's already your email.")
        for bad in ["sam", "sam@", "@new.com", "sam@new", "sam@new.", "sam@.com", "a b@new.com", "a@b@new.com"] {
            XCTAssertEqual(problem(bad), "That email address doesn't look right. Check it and try again.", bad)
        }
        XCTAssertEqual(problem("sam@new.com", password: ""), "Enter your password.")
    }

    func testTheLinkOnlySaysWhatTheServerSays() {
        func notice(_ account: AccountLogIn?, failed: Bool = false, signedIn: Bool = true) -> String {
            EmailChange.linkNotice(failed: failed, signedIn: signedIn, account: account)
        }
        let changed = AccountLogIn(email: "sam@new.com")
        let waiting = AccountLogIn(email: "sam@old.com", pendingEmail: "sam@new.com")
        XCTAssertEqual(notice(changed), "You log in to Lore with sam@new.com.")
        XCTAssertEqual(notice(changed, failed: true),
                       "That link has expired or was already used. You log in to Lore with sam@new.com.", "tapped twice")
        XCTAssertTrue(notice(waiting).hasPrefix("sam@new.com isn't confirmed yet."))
        XCTAssertTrue(notice(waiting, failed: true).contains("You still log in with sam@old.com."))
        XCTAssertTrue(notice(nil).hasPrefix("Couldn't check your email."))
        XCTAssertEqual(notice(nil, signedIn: false), "If you just confirmed a new email, log in with it.")
        XCTAssertTrue(notice(nil, failed: true, signedIn: false).contains("log in with your old one"))
    }

    // MARK: Password

    func testPasswordIsCheckedBeforeTheServerIsAsked() {
        func problem(_ current: String, _ new: String, _ confirm: String) -> String? {
            PasswordChange.problem(current: current, new: new, confirm: confirm, minimum: 6)
        }
        XCTAssertNil(problem("old-one", "new-one", "new-one"))
        XCTAssertEqual(problem("", "new-one", "new-one"), "Enter your current password.")
        XCTAssertEqual(problem("old-one", "short", "short"), "Use at least 6 characters.")
        XCTAssertEqual(problem("old-one", "new-one", "new-0ne"), "The two passwords don't match.")
        XCTAssertEqual(problem("old-one", "old-one", "old-one"), PasswordChange.same)
    }
}
