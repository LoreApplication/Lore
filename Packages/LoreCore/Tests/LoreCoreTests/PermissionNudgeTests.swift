import XCTest
@testable import LoreCore

/// The one row that asks for a permission after onboarding (Noah, Dec 23): only when it's what is
/// holding the screen back, one at a time, and quiet once it's answered.
final class PermissionNudgeTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let day: TimeInterval = 24 * 60 * 60
    /// Dec 13 2026, 9 AM.
    private var now: Date { storedDayDate("2026-12-13", timeZone: utc)!.addingTimeInterval(9 * 3600) }
    private let night = PermissionNudgeMoment.emptyNight(date: "2026-12-12")
    private let sam = PermissionNudgeMoment.addedPeople(["Sam"])

    private func nudge(_ moment: PermissionNudgeMoment, _ answers: PermissionNudgeAnswers,
                       _ log: PermissionNudgeLog = PermissionNudgeLog(), at date: Date? = nil) -> PermissionNudge? {
        PermissionNudgeRule.nudge(for: moment, answers: answers, log: log, now: date ?? now, timeZone: utc)
    }

    // MARK: When

    func testNothingWhenNothingIsMissing() {
        for moment in [night, .morningDraft(hasStops: true, unsureVisit: true),
                       .morningDraft(hasStops: false, unsureVisit: false), sam] {
            XCTAssertNil(nudge(moment, PermissionNudgeAnswers()), "\(moment)")
        }
        XCTAssertNil(nudge(night, PermissionNudgeAnswers(photos: .limited)), "the photos they picked are a yes")
    }

    func testANightAsksForPhotosFirstThenLocation() {
        let both = PermissionNudgeAnswers(photos: .notAsked, location: .notAsked)
        XCTAssertEqual(nudge(night, both)?.permission, .photos)
        XCTAssertEqual(nudge(night, PermissionNudgeAnswers(location: .notAsked))?.permission, .location)
        XCTAssertEqual(nudge(.morningDraft(hasStops: false, unsureVisit: false),
                             PermissionNudgeAnswers(location: .denied))?.permission, .location)
    }

    func testANightNeverAsksForWhatItCouldNotUse() {
        let rest = PermissionNudgeAnswers(motion: .notAsked, notifications: .notAsked)
        XCTAssertNil(nudge(night, rest))
        XCTAssertNil(nudge(.morningDraft(hasStops: true, unsureVisit: false), rest))
        // A draft with stops didn't need location.
        XCTAssertNil(nudge(.morningDraft(hasStops: true, unsureVisit: false), PermissionNudgeAnswers(location: .denied)))
    }

    /// Lore keeps two weeks of stops: it wouldn't have known an older night with location on either.
    func testAnOlderNightDoesNotAskForLocation() {
        let off = PermissionNudgeAnswers(location: .denied)
        XCTAssertNotNil(nudge(.emptyNight(date: "2026-11-29"), off))
        XCTAssertNil(nudge(.emptyNight(date: "2026-11-28"), off))
        XCTAssertEqual(nudge(.emptyNight(date: "2026-06-01"), PermissionNudgeAnswers(photos: .denied))?.permission, .photos)
    }

    /// Keeping While Using when iOS offered Always is an answer.
    func testAlwaysIsOnlyAskedWhileIOSStillOffersIt() {
        // Its page after the first night comes first: until then no row asks for it.
        XCTAssertNil(nudge(night, PermissionNudgeAnswers(location: .whileUsing(canAskAlways: true))))
        var offered = PermissionNudgeLog()
        offered.offerAlways(at: now)
        let ask = nudge(night, PermissionNudgeAnswers(location: .whileUsing(canAskAlways: true)), offered)
        XCTAssertEqual(ask?.button, PermissionNudgeCopy.alwaysButton)
        XCTAssertEqual(ask?.asksIOS, true)
        XCTAssertNil(nudge(night, PermissionNudgeAnswers(location: .whileUsing(canAskAlways: false))))
    }

    func testMotionOnlyForAnUnsureStopTheLocationFound() {
        let unsure = PermissionNudgeMoment.morningDraft(hasStops: true, unsureVisit: true)
        XCTAssertEqual(nudge(unsure, PermissionNudgeAnswers(motion: .notAsked))?.permission, .motion)
        XCTAssertNil(nudge(unsure, PermissionNudgeAnswers(location: .denied, motion: .notAsked)))
        XCTAssertNil(nudge(.morningDraft(hasStops: false, unsureVisit: false), PermissionNudgeAnswers(motion: .notAsked)))
    }

    func testNotificationsNeedSomeoneToHearFrom() {
        let off = PermissionNudgeAnswers(notifications: .notAsked)
        XCTAssertEqual(nudge(sam, off)?.title, "Want to know when Sam tags you?")
        XCTAssertEqual(nudge(.addedPeople(["Sam", "Ava"]), off)?.title, "Want to know when Sam or Ava tags you?")
        XCTAssertEqual(nudge(.addedPeople(["Sam", "Ava", "Jo"]), off)?.title, "Want to know when your friends tag you?")
        XCTAssertNil(nudge(.addedPeople([]), off))
    }

    func testAfterANoTheButtonOpensSettings() {
        let off = PermissionNudgeAnswers(photos: .denied, location: .denied, motion: .denied, notifications: .denied)
        let on = PermissionNudgeAnswers(photos: .notAsked, location: .notAsked, motion: .notAsked, notifications: .notAsked)
        for moment in [night, sam] {
            XCTAssertEqual(nudge(moment, off)?.asksIOS, false)
            XCTAssertEqual(nudge(moment, off)?.button, "Open Settings")
            XCTAssertEqual(nudge(moment, on)?.asksIOS, true)
        }
        XCTAssertEqual(nudge(.morningDraft(hasStops: true, unsureVisit: true),
                             PermissionNudgeAnswers(motion: .denied))?.button, "Open Settings")
    }

    // MARK: Quiet

    func testClosingIsQuietForAMonthThenOnceMore() {
        let off = PermissionNudgeAnswers(location: .denied)
        var log = PermissionNudgeLog()
        log.close(.location, in: night, at: now)
        XCTAssertNil(nudge(night, off, log))
        let later = now.addingTimeInterval(30 * day)
        let laterNight = PermissionNudgeMoment.emptyNight(date: storedDayString(later, timeZone: utc))
        XCTAssertNil(nudge(laterNight, off, log, at: later.addingTimeInterval(-1)))
        XCTAssertNotNil(nudge(laterNight, off, log, at: later))
        log.close(.location, in: laterNight, at: later)
        let year = later.addingTimeInterval(365 * day)
        XCTAssertNil(nudge(.emptyNight(date: storedDayString(year, timeZone: utc)), off, log, at: year), "twice is for good")
    }

    /// Closing photos never brings location up in its place, or notifications at the end of the flow.
    func testClosingOneQuietsTheRestUntilTomorrow() {
        let off = PermissionNudgeAnswers(photos: .denied, location: .denied, notifications: .denied)
        var log = PermissionNudgeLog()
        log.close(.photos, in: night, at: now)
        XCTAssertNil(nudge(night, off, log))
        XCTAssertNil(nudge(sam, off, log))
        XCTAssertEqual(nudge(night, off, log, at: now.addingTimeInterval(day))?.permission, .location)
    }

    /// Photos allowed from the row: the same night doesn't go on to ask for location. Adding Sam later is
    /// another moment.
    func testAnsweringIOSIsTheOnlyAskOfThatMoment() {
        var log = PermissionNudgeLog()
        log.ask(.photos, in: night, at: now)
        let rest = PermissionNudgeAnswers(location: .denied, motion: .notAsked, notifications: .notAsked)
        XCTAssertNil(nudge(night, rest, log))
        XCTAssertNil(nudge(.morningDraft(hasStops: true, unsureVisit: true),
                           PermissionNudgeAnswers(motion: .notAsked), log))
        XCTAssertEqual(nudge(sam, rest, log)?.permission, .notifications)
        // A no in iOS's prompt doesn't come straight back as "Open Settings".
        XCTAssertNil(nudge(night, PermissionNudgeAnswers(photos: .denied), log, at: now.addingTimeInterval(2 * day)))
    }

    func testWhatOnboardingHeardRestsForADay() {
        var log = PermissionNudgeLog()
        log.finishOnboarding(at: now)
        XCTAssertNil(nudge(night, PermissionNudgeAnswers(location: .denied), log))
        XCTAssertNotNil(nudge(night, PermissionNudgeAnswers(location: .denied), log, at: now.addingTimeInterval(day)))
        XCTAssertNotNil(nudge(night, PermissionNudgeAnswers(photos: .notAsked), log), "never asked, so nothing was refused")
    }

    // MARK: The page about Always

    private func offers(_ location: NudgeLocationAccess = .whileUsing(canAskAlways: true),
                        _ log: PermissionNudgeLog = PermissionNudgeLog(), busy: Bool = false, at date: Date? = nil) -> Bool {
        PermissionNudgeRule.offersAlways(location: location, log: log, anotherMoment: busy, now: date ?? now)
    }

    func testAlwaysIsOfferedOnlyOnWhileUsingBeforeIOSHasAsked() {
        XCTAssertTrue(offers())
        for location: NudgeLocationAccess in [.notAsked, .always, .denied, .whileUsing(canAskAlways: false)] {
            XCTAssertFalse(offers(location), "\(location)")
        }
    }

    func testAlwaysIsOfferedOnceEver() {
        var log = PermissionNudgeLog()
        log.offerAlways(at: now)
        XCTAssertFalse(offers(log: log, at: now.addingTimeInterval(400 * day)))
    }

    private func offers(log: PermissionNudgeLog, at date: Date) -> Bool {
        offers(.whileUsing(canAskAlways: true), log, at: date)
    }

    /// Something else asked, or is about to: the next night, not this one.
    func testAlwaysWaitsForANightWithNoOtherAsk() {
        XCTAssertFalse(offers(busy: true))
        var shown = PermissionNudgeLog()
        shown.show(at: now)
        XCTAssertFalse(offers(log: shown, at: now.addingTimeInterval(60)), "a row was there, even unanswered")
        XCTAssertTrue(offers(log: shown, at: now.addingTimeInterval(day)))
        var photos = PermissionNudgeLog()
        photos.ask(.photos, in: night, at: now)
        XCTAssertFalse(offers(log: photos, at: now.addingTimeInterval(60)))
        XCTAssertTrue(offers(log: photos, at: now.addingTimeInterval(day)))
    }

    func testAlwaysIsNeverOfferedAfterAnAnswerAboutLocation() {
        var log = PermissionNudgeLog()
        log.close(.location, in: night, at: now)
        XCTAssertFalse(offers(log: log, at: now.addingTimeInterval(100 * day)))
    }

    /// Regression (#412 review): someone on While Using who had closed or answered the location row
    /// before the page existed got neither the page nor the row, ever.
    func testWithNoPageToComeTheRowAsksAboutAlwaysAgainAfterAMonth() {
        let whileUsing = PermissionNudgeAnswers(location: .whileUsing(canAskAlways: true))
        var closed = PermissionNudgeLog(), answered = PermissionNudgeLog()
        closed.close(.location, in: night, at: now)
        answered.ask(.location, in: night, at: now)
        let soon = now.addingTimeInterval(29 * day), later = now.addingTimeInterval(30 * day)
        let laterNight = PermissionNudgeMoment.emptyNight(date: storedDayString(later, timeZone: utc))
        for log in [closed, answered] {
            XCTAssertFalse(offers(log: log, at: later), "the page never comes")
            XCTAssertNil(nudge(.emptyNight(date: storedDayString(soon, timeZone: utc)), whileUsing, log, at: soon))
            XCTAssertEqual(nudge(laterNight, whileUsing, log, at: later)?.button, PermissionNudgeCopy.alwaysButton)
        }
        // With the page still to come, the row waits for it.
        XCTAssertNil(nudge(laterNight, whileUsing, at: later))
    }

    /// Both asks and the reason for each are on the page before iOS's prompts.
    func testThePageSaysBothAsksAreComing() {
        XCTAssertEqual(PermissionNudgeCopy.alwaysPageNext(asksMotion: true),
                       "Your iPhone asks about location, then motion, which tells a stop from the ride there. You can say no to either.")
        XCTAssertFalse(PermissionNudgeCopy.alwaysPageNext(asksMotion: false).contains("motion"))
        for motion in [true, false] {
            XCTAssertTrue(PermissionNudgeCopy.alwaysPageNext(asksMotion: motion).contains("You can say no"))
        }
        XCTAssertTrue(PermissionNudgeCopy.alwaysPageDetail.hasSuffix("Friends never see where you are."))
    }

    /// iOS's prompt from the page is location's first answer: its row is quiet for 30 days, then once more.
    func testThePromptFromThePageCountsForTheRow() {
        var log = PermissionNudgeLog()
        log.offerAlways(at: now)
        log.answerAlways(at: now)
        let whileUsing = PermissionNudgeAnswers(location: .whileUsing(canAskAlways: true))
        let soon = now.addingTimeInterval(29 * day), later = now.addingTimeInterval(30 * day)
        XCTAssertNil(nudge(.emptyNight(date: storedDayString(soon, timeZone: utc)), whileUsing, log, at: soon))
        let laterNight = PermissionNudgeMoment.emptyNight(date: storedDayString(later, timeZone: utc))
        XCTAssertNotNil(nudge(laterNight, whileUsing, log, at: later))
        log.close(.location, in: laterNight, at: later)
        XCTAssertNil(nudge(laterNight, whileUsing, log, at: later.addingTimeInterval(40 * day)))
    }

    /// Every button of ours that comes right before one of iOS's prompts (App Review 5.1.1(iv)).
    func testNoPrePromptButtonUsesAllowEnableOrTurnOn() {
        // Not a page about a permission: it names what the tap does, beside a way to start without it.
        // (Sign-up's "Find a night" and "Find your friends" are held in `SimpleStartTests`.)
        for word in ["allow", "enable", "turn on"] {
            XCTAssertFalse(FirstRunCopy.nightsAction.lowercased().contains(word), FirstRunCopy.nightsAction)
        }
        let buttons = [FirstRunCopy.continueAction, PermissionStepsCopy.peopleAction,
                       PermissionStepsCopy.placesAction,
                       PermissionStepsCopy.notifyAction, PhotoSuggestText.askButton,
                       PermissionNudgeCopy.locationButton, PermissionNudgeCopy.alwaysButton,
                       PermissionNudgeCopy.motionButton, PermissionNudgeCopy.notificationsButton,
                       PermissionNudgeCopy.alwaysPageButton]
        for button in buttons {
            for word in ["allow", "enable", "turn on"] {
                XCTAssertFalse(button.lowercased().contains(word), button)
            }
            XCTAssertEqual(button, "Continue")
        }
    }

    /// The daily "added to" push is off, so the row never says photos, lines or stops come to the lock
    /// screen. It names what still pushes: tags and follows.
    func testTheNotificationRowPromisesOnlyWhatStillPushes() {
        let lines = [PermissionNudgeCopy.notificationsDetail, PermissionNudgeCopy.notificationsOffDetail]
        for line in lines + [PermissionNudgeCopy.notificationsTitle(["Sam"]),
                             PermissionNudgeCopy.notificationsTitle(["Sam", "Ava"]),
                             PermissionNudgeCopy.notificationsTitle(["Sam", "Ava", "Jo"])] {
            for gone in ["take", "one notification a day", "roundup", "adds to", "add to"] {
                XCTAssertFalse(line.lowercased().contains(gone), line)
            }
        }
        for line in lines { XCTAssertTrue(line.contains("tags or follows you"), line) }
    }

    func testTheLogSurvivesBeingSaved() throws {
        // As saved before the page about Always existed.
        XCTAssertEqual(try JSONDecoder().decode(PermissionNudgeLog.self, from: Data(#"{"acts":[]}"#.utf8)),
                       PermissionNudgeLog())
        var log = PermissionNudgeLog()
        log.show(at: now)
        log.offerAlways(at: now)
        log.finishOnboarding(at: now)
        log.close(.motion, in: night, at: now)
        XCTAssertEqual(try JSONDecoder().decode(PermissionNudgeLog.self, from: JSONEncoder().encode(log)), log)
    }
}
