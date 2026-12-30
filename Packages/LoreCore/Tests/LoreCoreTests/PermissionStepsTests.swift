import XCTest
@testable import LoreCore

/// First run's permission steps (4 to 6 of 6): order, skip paths, Follow all,
/// normalising for the hashed match, the notification re-ask and the backdrop's contrast.
final class PermissionStepsTests: XCTestCase {

    private let fresh = PermissionStepsFlow(contacts: .notAsked, location: .notAsked, notifications: .notAsked)

    // MARK: Step order

    func testStepsAreFourFiveSixOfSix() {
        XCTAssertEqual(PermissionStep.allCases.map(\.rawValue), [4, 5, 6])
        XCTAssertEqual(PermissionStep.totalSteps, 6)
        XCTAssertEqual(PermissionStep.people.progressLabel, "Step 4 of 6")
        XCTAssertEqual(PermissionScreen.peopleFound.step, .people)
        XCTAssertEqual(PermissionScreen.placesPrime.step, .places)
        XCTAssertEqual(PermissionScreen.notifyDone(on: true).step, .notifications)
        XCTAssertNil(PermissionScreen.finished.step)
    }

    func testHappyPathRunsPeoplePlacesNotifications() {
        var s = fresh.first
        XCTAssertEqual(s, .peoplePrime)
        s = fresh.next(after: s, .contactsAnswered(.allowed, onLore: 4))
        XCTAssertEqual(s, .peopleFound)
        s = fresh.next(after: s, .next)
        XCTAssertEqual(s, .placesPrime)
        s = fresh.next(after: s, .locationAnswered(granted: true))
        XCTAssertEqual(s, .notifyPrime)
        s = fresh.next(after: s, .notificationsAnswered(granted: true))
        XCTAssertEqual(s, .notifyDone(on: true))
        s = fresh.next(after: s, .next)
        XCTAssertEqual(s, .finished)
    }

    // MARK: Skip paths

    private let all = PermissionStepsFlow(contacts: .notAsked, location: .notAsked,
                                          notifications: .notAsked)

    /// Lore never requires a permission: a no to every one still ends on the profile.
    func testANoToEverythingStillReachesTheEnd() {
        var s = all.first
        s = all.next(after: s, .contactsAnswered(.denied, onLore: 0))
        XCTAssertEqual(s, .peopleLater)
        s = all.next(after: s, .next)
        XCTAssertEqual(s, .placesPrime)
        s = all.next(after: s, .locationAnswered(granted: false))
        XCTAssertEqual(s, .placesLater)
        s = all.next(after: s, .next)
        XCTAssertEqual(s, .notifyPrime)
        s = all.next(after: s, .notificationsAnswered(granted: false))
        XCTAssertEqual(s, .notifyDone(on: false))
        XCTAssertEqual(all.next(after: s, .next), .finished)
    }

    /// A screen that asks can't be passed without an answer from iOS.
    func testNoAskCanBeSkipped() {
        for s in [PermissionScreen.peoplePrime, .placesPrime, .notifyPrime] {
            XCTAssertEqual(all.next(after: s, .next), s)
        }
    }

    /// Noah, Dec 27 2026: While Using, then Always, then motion was three asks in a row. Location is one
    /// ask at sign-up; the other two wait for the first night.
    func testLocationIsOneAskAtSignUp() {
        XCTAssertEqual(all.next(after: .placesPrime, .locationAnswered(granted: true)), .notifyPrime)
        for line in [PermissionStepsCopy.placesTitle, PermissionStepsCopy.placesSubtitle, PermissionStepsCopy.placesLaterSubtitle] {
            for word in ["always", "motion", "closed"] { XCTAssertFalse(line.lowercased().contains(word), line) }
        }
    }

    func testChangingYourMindMovesTheStepOn() {
        XCTAssertEqual(all.next(after: .peopleLater, .contactsAnswered(.allowed, onLore: 2)), .peopleFound)
        XCTAssertEqual(all.next(after: .placesLater, .locationAnswered(granted: true)), .notifyPrime)
        XCTAssertEqual(all.next(after: .notifyDone(on: false), .notificationsAnswered(granted: true)), .notifyDone(on: true))
    }

    func testLimitedAccessAlwaysShowsResultsWithAddMore() {
        XCTAssertEqual(fresh.next(after: .peoplePrime, .contactsAnswered(.limited, onLore: 0)), .peopleFound)
        XCTAssertEqual(fresh.next(after: .peoplePrime, .contactsAnswered(.limited, onLore: 2)), .peopleFound)
    }

    /// Dec 28 2026: "Who'd you go out with last weekend?" is gone, so nobody on Lore means on to places.
    func testNobodyOnLoreGoesOnToPlaces() {
        XCTAssertEqual(fresh.next(after: .peoplePrime, .contactsAnswered(.allowed, onLore: 0)), .placesPrime)
    }

    /// Already allowed: skipped. Already refused: what you'd go without, as iOS won't ask again.
    func testStepsIOSAlreadyAnswered() {
        let refused = PermissionStepsFlow(contacts: .denied, location: .denied, notifications: .denied)
        XCTAssertEqual(refused.first, .peopleLater)
        XCTAssertEqual(refused.next(after: .peopleLater, .next), .placesLater)
        XCTAssertEqual(refused.next(after: .placesLater, .next), .notifyDone(on: false))

        let locationDone = PermissionStepsFlow(contacts: .notAsked, location: .allowed, notifications: .notAsked)
        XCTAssertEqual(locationDone.next(after: .peopleLater, .next), .notifyPrime)

        let allDone = PermissionStepsFlow(contacts: .allowed, location: .allowed, notifications: .allowed)
        XCTAssertEqual(allDone.next(after: .peopleFound, .next), .finished)
    }

    func testContactsAlreadyAllowedStillRunsTheStep() {
        let allowed = PermissionStepsFlow(contacts: .allowed, location: .notAsked, notifications: .notAsked)
        XCTAssertEqual(allowed.first, .peoplePrime)
    }

    func testEventsThatDontBelongLeaveTheScreen() {
        XCTAssertEqual(fresh.next(after: .peopleFound, .notificationsAnswered(granted: true)), .peopleFound)
        XCTAssertEqual(fresh.next(after: .finished, .next), .finished)
    }

    // MARK: Follow all

    func testFollowAllFollowsEveryoneNotFollowedYet() {
        var found = FoundOnLore(ids: ["A", "b", "c", "a"], followed: ["B", "zzz"])
        XCTAssertEqual(found.ids, ["a", "b", "c"], "lowercased, each once")
        XCTAssertEqual(found.followed, ["b"], "someone not in the list isn't counted")
        XCTAssertEqual(found.followAllTargets, ["a", "c"])
        XCTAssertFalse(found.allFollowed)

        found.markFollowed(found.followAllTargets)
        XCTAssertTrue(found.allFollowed)
        XCTAssertTrue(found.followAllTargets.isEmpty, "a second tap follows nobody twice")

        found.markUnfollowed("C")
        XCTAssertFalse(found.allFollowed)
        XCTAssertEqual(found.followAllTargets, ["c"])
    }

    func testFollowAllWithNobodyHereIsNeverAllFollowed() {
        let empty = FoundOnLore(ids: [])
        XCTAssertFalse(empty.allFollowed)
        XCTAssertEqual(empty.followAllTargets, [])
    }

    // MARK: Normalising for the hashed match

    func testNormalisingTestVectors() {
        let vectors: [(String, String?)] = [
            ("(555) 201-0001", "+15552010001"),
            ("555.201.0001", "+15552010001"),
            ("1 555 201 0001", "+15552010001"),
            ("+1 (555) 201-0001", "+15552010001"),
            ("\u{202A}+1 555\u{2011}201\u{2011}0001\u{202C}", "+15552010001"),
            ("+44 20 7946 0958", "+442079460958"),
            ("201-0001", nil),                  // too short
            ("+1 055 201 0001", nil),           // a US area code never starts with 0
            ("(555) 101-0001", nil),            // nor an exchange with 1
            ("+1 555 201 000", nil),
            ("call 555 201 0001", nil),
            ("", nil),
        ]
        for (raw, want) in vectors {
            XCTAssertEqual(ContactHashRequest.normalised(raw), want, raw)
        }
    }

    func testHashRequestSendsEachNumberOnceAndOnlyHashes() {
        // A stand-in hash so the mapping is easy to read; the app's real SHA-256 vectors are in
        // LoreAppTests/PermissionStepsAppTests.
        let req = ContactHashRequest(contacts: [
            (id: "card-1", phones: ["(555) 201-0001", "+1 555 201 0001", "201-0001"]),
            (id: "card-2", phones: ["555-201-0001"]),
            (id: "card-3", phones: ["+44 20 7946 0958", "not a number"]),
            (id: "card-4", phones: []),
        ], hash: { "h(" + $0 + ")" })
        XCTAssertEqual(req.hashes, ["h(+15552010001)", "h(+442079460958)"])
        XCTAssertEqual(req.contactIdsByHash["h(+15552010001)"], ["card-1", "card-2"])
        XCTAssertEqual(req.contactIdsByHash["h(+442079460958)"], ["card-3"])
        for h in req.hashes {
            XCTAssertFalse(h.contains("card"), "no contact id goes in what is sent")
        }
    }

    func testHashRequestBatchesOf300() {
        let contacts = (0..<650).map { i in
            (id: "c\(i)", phones: [String(format: "555%07d", 2_000_000 + i)])
        }
        let req = ContactHashRequest(contacts: contacts, hash: { $0 })
        XCTAssertEqual(req.hashes.count, 650)
        XCTAssertEqual(req.batches.map(\.count), [300, 300, 50])
        XCTAssertEqual(req.batches.flatMap { $0 }, req.hashes)
        XCTAssertTrue(ContactHashRequest(contacts: [], hash: { $0 }).batches.isEmpty)
    }

    // MARK: The backdrop

    func testStarFieldGrowsAsFacesLandWithoutMovingStars() {
        XCTAssertEqual(OnboardingBackdropSpec.starCount(landedFaces: 0), OnboardingBackdropSpec.baseStars)
        XCTAssertGreaterThan(OnboardingBackdropSpec.starCount(landedFaces: 3), OnboardingBackdropSpec.starCount(landedFaces: 2))
        XCTAssertEqual(OnboardingBackdropSpec.starCount(landedFaces: 1000), OnboardingBackdropSpec.maxStars)
        let few = OnboardingBackdropSpec.stars(count: 10)
        let more = OnboardingBackdropSpec.stars(count: 40)
        XCTAssertEqual(Array(more.prefix(10)), few)
        XCTAssertEqual(OnboardingBackdropSpec.stars(count: 40), more, "the same sky every time")
        for s in more {
            XCTAssertTrue((0...1).contains(s.x) && (0...1).contains(s.y))
            XCTAssertLessThanOrEqual(s.brightness, 1)
        }
        XCTAssertLessThan(OnboardingBackdropSpec.driftDegreesPerSecond, 1)
    }

    /// The steps' own inks (the mockup's tokens, PermStyle in the app): text, text2 and the
    /// headline gradient's three stops, light then dark, over the worst backdrop pixel.
    func testTextOverTheBackdropStaysAtLeast4_5To1() {
        let modes: [(bg: UInt32, star: UInt32, inks: [UInt32])] = [
            (0xFFFFFF, 0x1A1614, [0x1A1614, 0x6B635C, 0xB83F73, 0xB0541E, 0x7444C0]),
            (0x141312, 0xF3EEE6, [0xF3EEE6, 0x9E968E, 0xF9A8C9, 0xFFCBA4, 0xCDB4F6]),
        ]
        for mode in modes {
            let worst = OnboardingBackdropSpec.worstTextBackdrop(star: mode.star, background: mode.bg)
            for ink in mode.inks {
                XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(ink, worst), 4.5,
                                            String(format: "%06X on %06X", ink, worst))
            }
        }
    }

    // MARK: Copy

    /// Noah, Dec 27 2026: people wondered whether sharing contacts messages everyone. Each step says why it
    /// asks and what doesn't happen in a line or two, and what comes next.
    func testEachStepSaysWhyAndWhatDoesNotHappen() {
        XCTAssertEqual(PermissionStepsCopy.peopleSubtitle, "See which friends are already here. Nobody gets a message.")
        XCTAssertEqual(PermissionStepsCopy.notifySubtitle,
                       "Reminders, and when someone follows or tags you or ranks your night. Turn them off any time.")
        XCTAssertEqual(PermissionStepsCopy.asksNext, "Your iPhone asks next. You can say no.")
        for line in [PermissionStepsCopy.peopleSubtitle, PermissionStepsCopy.placesSubtitle] {
            XCTAssertLessThanOrEqual(line.count, 80, line)
        }
        // The approved notifications line is longer than the other steps, and still two short sentences.
        XCTAssertLessThanOrEqual(PermissionStepsCopy.notifySubtitle.count, 120)
        for line in [PermissionStepsCopy.peopleSubtitle, PermissionStepsCopy.placesSubtitle, PermissionStepsCopy.notifySubtitle] {
            // Coded numbers do go to the server to find friends, so no step may say nothing leaves.
            for claim in ["nothing is shared", "stays on your phone", "never leaves"] {
                XCTAssertFalse(line.lowercased().contains(claim), line)
            }
        }
    }

    /// iOS shows this one. Numbers from a check aren't kept, but adding someone not on Lore to a night
    /// keeps the name and a hash of the number, and it says so.
    func testTheContactsTextSaysWhatIsKept() throws {
        var root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let project = try String(contentsOf: root.appendingPathComponent("LoreApp.xcodeproj/project.pbxproj"), encoding: .utf8)
        let lines = project.components(separatedBy: "\n").filter { $0.contains("NSContactsUsageDescription") }
        XCTAssertEqual(lines.count, 2, "Debug and Release")
        XCTAssertEqual(Set(lines).count, 1, "the same in both")
        XCTAssertTrue(lines.allSatisfy { $0.contains("Lore keeps the name you added and a hashed code of their number") }, "\(lines)")
        XCTAssertFalse(lines.contains { $0.contains("never stored") }, "\(lines)")
        XCTAssertTrue(ContactsCopy.matching.hasPrefix("Lore checks your contacts' numbers on its server to find friends. It doesn't keep or post them."))
        let policy = try String(contentsOf: root.appendingPathComponent("docs/privacy-policy.md"), encoding: .utf8)
        XCTAssertTrue(policy.contains("we keep the name you added and a hashed code of their number with that night"))
    }

    /// The page before iOS's notifications prompt names what Lore sends. It promised "One a day, at most"
    /// and "That's it". A friend logging a night no longer pushes.
    func testTheNotificationsPageDoesNotPromiseLessThanItSends() {
        let page = [PermissionStepsCopy.notifyTitle, PermissionStepsCopy.notifyTitleEmphasis,
                    PermissionStepsCopy.notifySubtitle].joined(separator: " ").lowercased()
        for promise in ["one a day", "at most", "that's it", "one push"] { XCTAssertFalse(page.contains(promise), promise) }
        XCTAssertFalse(page.contains("friends' nights"))
        XCTAssertTrue(page.contains("reminder"))
        XCTAssertTrue(page.contains("follow"))
        XCTAssertTrue(page.contains("tag"))
        XCTAssertTrue(page.contains("rank"))
    }

    /// The preview showed a score and a push Lore never sends.
    func testThePreviewIsWhatLoreSends() throws {
        XCTAssertEqual(PermissionStepsCopy.pushTitle, LastNightReminderCopy.title)
        XCTAssertEqual(PermissionStepsCopy.pushBody, LastNightReminderCopy.body)
        XCTAssertEqual(PermissionStepsCopy.pushAlso, "sam tagged you in a night")
        var root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let push = try String(contentsOf: root.appendingPathComponent("supabase/functions/push-notify/lib.ts"), encoding: .utf8)
        XCTAssertTrue(push.contains("${who(t)} tagged you in a night"))
        XCTAssertFalse(PermissionStepsCopy.pushAlso.contains("logged a night"))
        // The preview is right under it on the page: one line of 44 letters.
        XCTAssertLessThanOrEqual(PermissionStepsCopy.notifyOnSubtitle.count, 44)
        XCTAssertLessThanOrEqual(PermissionStepsCopy.pushAlso.count, 44)
    }

    /// App Review 5.1.1(ii): the text on iOS's prompt says what the data is for. Always says it works
    /// while Lore is closed; Photos says videos and what's in the picture are read too.
    func testTheAlwaysAndPhotosTextsSayWhatIsRead() throws {
        var root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let project = try String(contentsOf: root.appendingPathComponent("LoreApp.xcodeproj/project.pbxproj"), encoding: .utf8)
        for (key, says) in [("NSLocationAlwaysAndWhenInUseUsageDescription", ["notice the places you stop, even while it's closed"]),
                            ("NSPhotoLibraryUsageDescription", ["photos and videos", "what they show", "never uploaded unless"])] {
            let lines = project.components(separatedBy: "\n").filter { $0.contains(key) }
            XCTAssertEqual(lines.count, 2, "\(key): Debug and Release")
            XCTAssertEqual(Set(lines).count, 1, "\(key): the same in both")
            for words in says { XCTAssertTrue(lines.allSatisfy { $0.contains(words) }, "\(key): \(words)") }
        }
    }

    func testCopyHasNoEmojiOrBannedWords() {
        XCTAssertGreaterThan(PermissionStepsCopyStrings.all.count, 25)
        for line in PermissionStepsCopyStrings.all {
            XCTAssertFalse(line.unicodeScalars.contains { $0.properties.isEmojiPresentation }, line)
            XCTAssertFalse(line.lowercased().contains("crew"), line)
        }
    }
}

/// The lines the copy test reads.
private enum PermissionStepsCopyStrings {
    static let all: [String] = [
        PermissionStepsCopy.peopleTitle, PermissionStepsCopy.peopleTitleEmphasis, PermissionStepsCopy.peopleSubtitle,
        PermissionStepsCopy.peopleAction,
        PermissionStepsCopy.placesLaterTitle, PermissionStepsCopy.placesLaterSubtitle,
        PermissionStepsCopy.changedMind,
        PermissionStepsCopy.laterTitle, PermissionStepsCopy.laterSubtitle, PermissionStepsCopy.asksNext,
        PermissionStepsCopy.foundTitle, PermissionStepsCopy.foundSubtitle, PermissionStepsCopy.foundSubtitleLimited,
        PermissionStepsCopy.followAll, PermissionStepsCopy.allFollowed, PermissionStepsCopy.addMoreTitle,
        PermissionStepsCopy.addMoreDetail,
        PermissionStepsCopy.placesTitle, PermissionStepsCopy.placesSubtitle,
        PermissionStepsCopy.notifyTitle, PermissionStepsCopy.notifySubtitle, PermissionStepsCopy.pushTitle,
        PermissionStepsCopy.pushBody, PermissionStepsCopy.pushAlso, PermissionStepsCopy.notifyOnSubtitle,
        PermissionStepsCopy.peopleChecking,
        PermissionStepsCopy.notifyOnTitle, PermissionStepsCopy.notifyOffTitle, PermissionStepsCopy.notifyOffSubtitle,
        PermissionStepsCopy.openProfile, PermissionStepsCopy.goOnWithout,
    ]
}
