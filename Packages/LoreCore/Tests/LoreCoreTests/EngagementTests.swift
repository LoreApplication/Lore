import XCTest
@testable import LoreCore

/// Engagement rules: feed spread, hint picking and placement, dismissals, copy, the one morning
/// prompt a day, and suggestion merging.
final class EngagementTests: XCTestCase {

    // MARK: Per-author spread (never more than 2 in a row, Ben's pick Dec 13)

    func testSpreadLeavesAPageWithNoLongRunsAlone() {
        XCTAssertNil(feedAuthorSpread(["a", "b", "a", "c", "b", "d"]))
        XCTAssertNil(feedAuthorSpread(["a", "a", "b", "b", "a", "a"]))
        XCTAssertNil(feedAuthorSpread([]))
    }

    func testThirdInARowWaitsUntilJustAfterSomeoneElse() {
        // a a a b c: the third "a" waits for one night by someone else.
        let authors = ["a", "a", "a", "b", "c"]
        let order = feedAuthorSpread(authors)
        XCTAssertEqual(order, [0, 1, 3, 2, 4])
        XCTAssertEqual(order.map { $0.map { authors[$0] } }, ["a", "a", "b", "a", "c"])
    }

    func testThreeInARowAnywhereOnThePageIsBrokenUp() {
        // Not just the top 10: a run of 3 at places 11-13 moves too.
        let authors = ["b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "a", "a", "a", "z"]
        let order = feedAuthorSpread(authors)!
        let shown = order.map { authors[$0] }
        XCTAssertEqual(Array(shown.suffix(4)), ["a", "a", "z", "a"])
        XCTAssertEqual(feedLongestAuthorRun(shown), 2)
    }

    func testALongRunIsWovenThroughEveryoneElse() {
        // Same as the server's pgTAP case: a a a a b c -> a a b a a c.
        let authors = ["a", "a", "a", "a", "b", "c"]
        XCTAssertEqual(feedAuthorSpread(authors), [0, 1, 4, 2, 3, 5])
        // Six by one person and two by others: a a b a a c a a.
        let many = ["a", "a", "a", "a", "a", "a", "b", "c"]
        let shown = feedAuthorSpread(many)!.map { many[$0] }
        XCTAssertEqual(shown, ["a", "a", "b", "a", "a", "c", "a", "a"])
        XCTAssertEqual(feedLongestAuthorRun(shown), 2)
    }

    func testWithNoOneElseLeftTheRestStillShow() {
        // Nothing is ever dropped: with only one person left, their nights stay in order.
        XCTAssertNil(feedAuthorSpread(["a", "a", "a"]))
        let order = feedAuthorSpread(["a", "a", "a", "b", "a", "a"])!
        XCTAssertEqual(Set(order), Set(0..<6))
        XCTAssertEqual(order, [0, 1, 3, 2, 4, 5])
    }

    func testARunFromThePageAboveCounts() {
        // The feed already ends "a a": this page's first "a" waits for "b".
        XCTAssertEqual(feedAuthorSpread(["a", "b", "c"], after: ["x", "a", "a"]), [1, 0, 2])
        // One "a" above: two more are fine.
        XCTAssertNil(feedAuthorSpread(["a", "b"], after: ["x", "a"]))
    }

    func testSpreadIsCaseInsensitiveAndKeepsEveryNight() {
        let authors = ["A", "a", "a", "a", "b"]
        let order = feedAuthorSpread(authors)!
        XCTAssertEqual(Set(order), Set(0..<5))
        XCTAssertEqual(order, [0, 1, 4, 2, 3])
    }

    func testMaxRunZeroTurnsTheSpreadOff() {
        XCTAssertNil(feedAuthorSpread(["a", "a", "a", "b"], maxRun: 0))
        XCTAssertEqual(feedSpreadMaxRun, 2)
    }

    func testLongestRun() {
        XCTAssertEqual(feedLongestAuthorRun([]), 0)
        XCTAssertEqual(feedLongestAuthorRun(["a", "B", "b", "b", "a"]), 3)
    }

    // MARK: Hint kinds

    func testHintKindAcceptsBothSpellings() {
        XCTAssertEqual(HintKind(serverValue: "new_neighbourhood"), .newNeighborhood)
        XCTAssertEqual(HintKind(serverValue: "new_neighborhood"), .newNeighborhood)
        XCTAssertEqual(HintKind(serverValue: "friends_favourite"), .friendsFavorite)
        XCTAssertEqual(HintKind(serverValue: "FRIENDS_OUT"), .friendsOut)
        XCTAssertNil(HintKind(serverValue: "something_new"))
    }

    func testOptOutCoversTrendNewNeighborhoodAndPopularOnly() {
        XCTAssertTrue(HintKind.trend.isAnonymousTrend)
        XCTAssertTrue(HintKind.newNeighborhood.isAnonymousTrend)
        XCTAssertTrue(HintKind.popular.isAnonymousTrend)
        XCTAssertFalse(HintKind.friendsFavorite.isAnonymousTrend)
        XCTAssertFalse(HintKind.friendsOut.isAnonymousTrend)
    }

    // MARK: Picking hints

    private let friends = HintCandidate(id: "f", kind: .friendsOut)
    private let trendA = HintCandidate(id: "t1", kind: .trend)
    private let trendB = HintCandidate(id: "t2", kind: .newNeighborhood)
    private let fav = HintCandidate(id: "fav", kind: .friendsFavorite)
    private let pop = HintCandidate(id: "pop", kind: .popular)

    func testFriendsCardLeadsAndTrendsFollow() {
        let pick = pickFeedHints([trendA, friends, trendB, fav], dismissed: [], trendsOn: true,
                                 wereYouOutShowing: false, lastNightLoaded: true)
        XCTAssertEqual(pick, FeedHintPick(lead: "f", inline: ["t1", "t2"]))
    }

    func testWereYouOutHidesTheFriendsCard() {
        let pick = pickFeedHints([friends, trendA], dismissed: [], trendsOn: true,
                                 wereYouOutShowing: true, lastNightLoaded: true)
        XCTAssertNil(pick.lead)
        XCTAssertEqual(pick.inline, ["t1"])
    }

    func testFriendsCardNeedsLastNightsNightsLoaded() {
        let pick = pickFeedHints([friends], dismissed: [], trendsOn: true,
                                 wereYouOutShowing: false, lastNightLoaded: false)
        XCTAssertNil(pick.lead)
    }

    func testColdStartOnlyWithoutRisingTrendsFavoritesFirst() {
        let pick = pickFeedHints([pop, fav], dismissed: [], trendsOn: true,
                                 wereYouOutShowing: false, lastNightLoaded: false)
        XCTAssertEqual(pick.inline, ["fav", "pop"])
        let withTrend = pickFeedHints([pop, fav, trendA], dismissed: [], trendsOn: true,
                                      wereYouOutShowing: false, lastNightLoaded: false)
        XCTAssertEqual(withTrend.inline, ["t1"])
    }

    /// Reciprocity: trends off hides trend, new-neighborhood and popular cards from you.
    func testTrendsOffHidesAnonymousCardsButKeepsFriendsFavorites() {
        let pick = pickFeedHints([friends, trendA, trendB, pop, fav], dismissed: [], trendsOn: false,
                                 wereYouOutShowing: false, lastNightLoaded: true)
        XCTAssertEqual(pick, FeedHintPick(lead: "f", inline: ["fav"]))
    }

    func testDismissedHintsStayOut() {
        let pick = pickFeedHints([friends, trendA, trendB], dismissed: ["f", "t1"], trendsOn: true,
                                 wereYouOutShowing: false, lastNightLoaded: true)
        XCTAssertEqual(pick, FeedHintPick(lead: nil, inline: ["t2"]))
    }

    func testAtMostTwoInlineHints() {
        let more = (0..<5).map { HintCandidate(id: "t\($0)", kind: .trend) }
        XCTAssertEqual(pickFeedHints(more, dismissed: [], trendsOn: true, wereYouOutShowing: false,
                                     lastNightLoaded: false).inline.count, 2)
    }

    // MARK: Placement

    func testFirstHintAfterFirstNightSecondAboutEightFurther() {
        let layout = feedLayout(nightCount: 20, inlineHints: 2, hasLead: true)
        XCTAssertEqual(layout.hintAfterNight, [0: 0, 8: 1])
        XCTAssertNil(layout.hintAtTop)
        XCTAssertEqual(layout.suggestionsAfterNight, 1)
    }

    func testNoTwoExtraCardsInARow() {
        for nights in 0...25 {
            for hints in 0...2 {
                for lead in [false, true] {
                    let layout = feedLayout(nightCount: nights, inlineHints: hints, hasLead: lead)
                    var afterNight = Set(layout.hintAfterNight.keys)
                    if let s = layout.suggestionsAfterNight {
                        XCTAssertFalse(afterNight.contains(s), "\(nights) \(hints) \(lead)")
                        afterNight.insert(s)
                    }
                    XCTAssertTrue(afterNight.allSatisfy { $0 < max(nights, 1) })
                    // A lead and a top hint are never stacked.
                    XCTAssertFalse(lead && layout.hintAtTop != nil)
                    // Nothing right after night 0 when a lead sits above it is fine: night 0 is between.
                    if nights == 0 { XCTAssertTrue(layout.hintAfterNight.isEmpty) }
                }
            }
        }
    }

    func testShortFeedGetsOneHintAndSecondOnlyFromFiveNights() {
        XCTAssertEqual(feedLayout(nightCount: 3, inlineHints: 2, hasLead: false).hintAfterNight, [0: 0])
        XCTAssertEqual(feedLayout(nightCount: 5, inlineHints: 2, hasLead: false).hintAfterNight, [0: 0, 4: 1])
        XCTAssertEqual(feedLayout(nightCount: 1, inlineHints: 1, hasLead: false).suggestionsAfterNight, nil)
    }

    func testNoNightsShowsOneHintAtTopOnlyWithoutLead() {
        XCTAssertEqual(feedLayout(nightCount: 0, inlineHints: 2, hasLead: false).hintAtTop, 0)
        XCTAssertNil(feedLayout(nightCount: 0, inlineHints: 2, hasLead: true).hintAtTop)
    }

    // MARK: Dismissals

    func testDismissalIsPerUserPerDayPerHint() {
        var d = HintDismissals()
        d.dismiss(userId: "U1", day: "2026-12-12", hintId: "trend|bar||")
        XCTAssertTrue(d.isDismissed(userId: "u1", day: "2026-12-12", hintId: "trend|bar||"))
        XCTAssertFalse(d.isDismissed(userId: "u2", day: "2026-12-12", hintId: "trend|bar||"))
        XCTAssertFalse(d.isDismissed(userId: "u1", day: "2026-12-13", hintId: "trend|bar||"))
        XCTAssertFalse(d.isDismissed(userId: "u1", day: "2026-12-12", hintId: "trend|other||"))
        XCTAssertEqual(d.dismissedIds(userId: "u1", day: "2026-12-12"), ["trend|bar||"])
    }

    func testPruneKeepsOnlyToday() {
        var d = HintDismissals()
        d.dismiss(userId: "u1", day: "2026-12-11", hintId: "a")
        d.dismiss(userId: "u1", day: "2026-12-12", hintId: "b")
        d.dismiss(userId: "u2", day: "2026-12-12", hintId: "c")
        let pruned = d.pruned(today: "2026-12-12")
        XCTAssertEqual(pruned.keys.count, 2)
        XCTAssertFalse(pruned.isDismissed(userId: "u1", day: "2026-12-11", hintId: "a"))
        XCTAssertTrue(pruned.isDismissed(userId: "u2", day: "2026-12-12", hintId: "c"))
    }

    func testHintIdIsStableAcrossCaseAndSpacing() {
        XCTAssertEqual(hintId(kind: .trend, placeName: "Bar  Pisellino", neighborhood: "West Village", nightDate: nil),
                       hintId(kind: .trend, placeName: "bar pisellino", neighborhood: "west village", nightDate: nil))
        XCTAssertNotEqual(hintId(kind: .trend, placeName: "A", neighborhood: nil, nightDate: nil),
                          hintId(kind: .popular, placeName: "A", neighborhood: nil, nightDate: nil))
    }

    // MARK: Copy

    /// "Were you out?" is about you only: no friends and no count (docs/emotion-guardrails.md, Feed).
    func testWereYouOutWording() {
        XCTAssertEqual(wereYouOutTitle, "Were you out last night?")
        XCTAssertEqual(wereYouOutLine, "Every kind of night counts.")
        for text in [wereYouOutTitle, wereYouOutLine] {
            XCTAssertFalse(text.lowercased().contains("friend"), text)
        }
    }

    /// Friends' nights are warm stories, not "they went out" (no 👀, no "went out").
    func testFriendsOutHintWording() {
        XCTAssertEqual(friendsOutHintTitle(friendCount: 1), "A fresh story from last night")
        XCTAssertEqual(friendsOutHintTitle(friendCount: 3), "Fresh stories from last night")
        XCTAssertEqual(friendsOutHintSubtitle(friendCount: 1), "Tap to see their night")
        XCTAssertEqual(friendsOutHintSubtitle(friendCount: 4), "Tap to see their nights")
        for n in 1...12 {
            XCTAssertFalse(friendsOutHintTitle(friendCount: n).contains("went out"))
            XCTAssertFalse(friendsOutHintTitle(friendCount: n).contains("👀"))
        }
    }

    func testNoCopyCarriesACount() {
        for n in 1...12 {
            for text in [wereYouOutTitle, friendsOutHintTitle(friendCount: n)] {
                XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits), text)
            }
        }
    }

    func testPromptDayLabel() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let morning = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 9))!
        let afternoon = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 14))!
        XCTAssertEqual(promptDayLabel(now: morning, calendar: cal), "Saturday morning")
        XCTAssertEqual(promptDayLabel(now: afternoon, calendar: cal), "Saturday afternoon")
    }

    // MARK: Trend cards

    /// Emotion audit Dec 13, P3: "6 people loved it lately" was an exact stranger count. The venue
    /// is still named only at 5 or more, but the line never carries the number, even when the
    /// server's subtitle does.
    func testVenueNamedOnlyAtFiveOrMoreAndNeverWithAnExactCount() {
        let named = trendCardText(kind: .trend, title: "Trending in the West Village",
                                  subtitle: "6 people loved it last weekend", placeName: "Bar Pisellino",
                                  neighborhood: "West Village", count: 6)
        XCTAssertTrue(named.namesVenue)
        XCTAssertEqual(named.headline, "Bar Pisellino")
        XCTAssertEqual(named.line, "Loved lately")
        XCTAssertNil(named.line.rangeOfCharacter(from: .decimalDigits))
        XCTAssertEqual(named.source, "From anonymous nights on Lore")

        let areaOnly = trendCardText(kind: .trend, title: "Trending in the West Village",
                                     subtitle: "3 people loved it", placeName: "Bar Pisellino",
                                     neighborhood: "West Village", count: 3)
        XCTAssertFalse(areaOnly.namesVenue)
        XCTAssertEqual(areaOnly.headline, "West Village")
        XCTAssertEqual(areaOnly.line, "A few people loved a spot there lately")
        XCTAssertNil(areaOnly.line.rangeOfCharacter(from: .decimalDigits))
    }

    func testNoVenueMeansNeighborhoodOnly() {
        let t = trendCardText(kind: .newNeighborhood, title: "", subtitle: "", placeName: nil,
                              neighborhood: "Fort Greene", count: nil)
        XCTAssertEqual(t.overline, "New neighborhood for you")
        XCTAssertEqual(t.headline, "Fort Greene")
        XCTAssertFalse(t.namesVenue)
    }

    func testColdStartCardsKeepTheirSourceLines() {
        let fav = trendCardText(kind: .friendsFavorite, title: "", subtitle: "Loved on 4 nights you can see",
                                placeName: "Dante", neighborhood: nil, count: 2)
        XCTAssertTrue(fav.namesVenue)
        XCTAssertEqual(fav.overline, "Your friends' favorites")
        XCTAssertEqual(fav.source, "From your friends' nights")
        XCTAssertEqual(fav.line, "Loved on 4 nights you can see")
        let pop = trendCardText(kind: .popular, title: "", subtitle: "", placeName: "Joe's Pizza",
                                neighborhood: nil, count: 23)
        XCTAssertEqual(pop.overline, "Popular on Lore this month")
        // Strangers' nights: bucketed, not "23 people" (P3).
        XCTAssertEqual(pop.line, "20+ people loved it lately")
        XCTAssertEqual(pop.source, "From public nights on Lore")
    }

    func testStrangerCountsAreBucketed() {
        XCTAssertEqual(lovedLatelyLine(count: nil), "Loved lately")
        XCTAssertEqual(lovedLatelyLine(count: 0), "Loved lately")
        XCTAssertEqual(lovedLatelyLine(count: 3), "Loved lately")
        XCTAssertEqual(lovedLatelyLine(count: 9), "Loved lately")
        XCTAssertEqual(lovedLatelyLine(count: 10), "10+ people loved it lately")
        XCTAssertEqual(lovedLatelyLine(count: 19), "10+ people loved it lately")
        XCTAssertEqual(lovedLatelyLine(count: 20), "20+ people loved it lately")
        XCTAssertEqual(lovedLatelyLine(count: 250), "20+ people loved it lately")
        // Every anonymous kind ignores a server line with a number in it.
        for kind in HintKind.allCases where kind.isAnonymousTrend {
            let t = trendCardText(kind: kind, title: "", subtitle: "14 people loved it", placeName: "Dante",
                                  neighborhood: "West Village", count: 14)
            XCTAssertEqual(t.line, "10+ people loved it lately", "\(kind)")
        }
        // Friends' favorites keep the server's line (nights the person can already see).
        let fav = trendCardText(kind: .friendsFavorite, title: "", subtitle: "", placeName: "Dante",
                                neighborhood: nil, count: 4)
        XCTAssertEqual(fav.line, "Loved lately")
    }

    // MARK: One morning prompt a day

    private let night = "2026-12-11"

    func testWereYouOutWhenOfferedAndNothingElseAsked() {
        XCTAssertEqual(morningPrompt(MorningPromptState(nightDate: night, wereYouOutOffered: true)), .wereYouOut)
        XCTAssertEqual(morningPrompt(MorningPromptState(nightDate: night)), .none)
    }

    func testLocationDebriefWins() {
        let s = MorningPromptState(nightDate: night, debriefVisitApplies: true, shownToday: .wereYouOut,
                                   reminderDelivered: true, wereYouOutOffered: true)
        XCTAssertEqual(morningPrompt(s), .debrief)
    }

    func testAnsweringEitherSuppressesTheOther() {
        // Answered (the debrief asked, or "Were you out?" was answered): nothing asks again, not
        // even the location debrief.
        let s = MorningPromptState(nightDate: night, answeredNight: night, debriefVisitApplies: true,
                                   wereYouOutOffered: true)
        XCTAssertEqual(morningPrompt(s), .none)
        // The same record stops the reminder and the debrief through the existing rule.
        XCTAssertEqual(lastNightPrompt(nightDate: night, nightLogged: false, debriefShown: true,
                                       locationAuthorized: true, visitNightDate: night), .none)
        // An answer about an older night doesn't count for this one.
        XCTAssertEqual(morningPrompt(MorningPromptState(nightDate: night, answeredNight: "2026-12-10",
                                                        wereYouOutOffered: true)), .wereYouOut)
    }

    func testOnePromptPerDay() {
        XCTAssertEqual(morningPrompt(MorningPromptState(nightDate: night, shownToday: .debrief,
                                                        wereYouOutOffered: true)), .debrief)
        XCTAssertEqual(morningPrompt(MorningPromptState(nightDate: night, reminderDelivered: true,
                                                        wereYouOutOffered: true)), .reminder)
        // Once the card has shown today it keeps the day, even after the reminder's time.
        XCTAssertEqual(morningPrompt(MorningPromptState(nightDate: night, shownToday: .wereYouOut,
                                                        reminderDelivered: true, wereYouOutOffered: true)),
                       .wereYouOut)
    }

    func testLoggedOrStayedInAsksNothing() {
        XCTAssertEqual(morningPrompt(MorningPromptState(nightDate: night, nightLogged: true,
                                                        debriefVisitApplies: true, wereYouOutOffered: true)), .none)
        XCTAssertEqual(morningPrompt(MorningPromptState(nightDate: night, stayedIn: true,
                                                        wereYouOutOffered: true)), .none)
    }

    func testAnswerValuesMatchTheServer() {
        XCTAssertEqual(WereYouOutAnswer.allCases.map(\.rawValue), ["out", "stayed_in", "not_this_time"])
    }

    // MARK: Stayed in

    func testNightInKindsMatchTheServerAndTheChips() {
        XCTAssertEqual(NightInKind.allCases.map(\.rawValue),
                       ["movie_tv", "cooked", "takeout", "games", "friends_over", "early_night"])
        XCTAssertEqual(NightInKind.allCases.map { "\($0.emoji) \($0.label)" },
                       ["🎬 Movie/TV", "🍝 Cooked", "🥡 Takeout", "🎮 Games", "👯 Friends over", "😴 Early night"])
    }

    /// No streak on the Stayed-in confirmation: it shows only on the reveal, and a night in is
    /// never framed as saving one (docs/emotion-guardrails.md, Streak).
    func testConfirmationHasNoStreak() {
        let copy = stayedInConfirmation()
        XCTAssertEqual(copy.title, "Recharged.")
        XCTAssertEqual(copy.subtitle, "Nights in count too.")
        XCTAssertNil(copy.detail)
        XCTAssertFalse((copy.title + copy.subtitle).lowercased().contains("streak"))
    }

    // MARK: Suggested follows

    private func s(_ id: String, _ tier: String?, mutuals: Int = 0, score: Double = 0,
                   reason: String? = nil) -> SuggestionInput {
        SuggestionInput(userId: id, tier: tier, mutualCount: mutuals, score: score, reason: reason)
    }

    func testTiersThenMutualCountThenContacts() {
        let server = [
            s("hana", "mutual", mutuals: 14, score: 114, reason: "14 mutual friends"),
            s("kemi", "out_together", score: 360, reason: "You were out together 3×"),
            s("lee", "mutual", mutuals: 1, score: 101),
            s("nora", "out_with_friends", score: 240, reason: "Out with Sam and Ben 2×"),
            s("diego", "mutual", mutuals: 6, score: 106),
        ]
        let merged = mergeSuggestions(server: server, contactIds: ["maya", "diego", "tom"])
        XCTAssertEqual(merged.map(\.userId), ["kemi", "nora", "hana", "diego", "lee", "maya", "tom"])
        XCTAssertEqual(merged.map(\.reason), [
            "You were out together 3×", "Out with Sam and Ben 2×", "14 mutual friends",
            "6 mutual friends · In your contacts", "1 mutual friend", "In your contacts", "In your contacts",
        ])
    }

    func testContactWithMutualsIsPlacedByItsCount() {
        // A contact the server also suggests as a contact, but with mutuals, ranks by mutuals.
        let server = [s("a", "mutual", mutuals: 2), s("c", "contacts", mutuals: 9), s("b", "mutual", mutuals: 5)]
        let merged = mergeSuggestions(server: server, contactIds: ["c"])
        XCTAssertEqual(merged.map(\.userId), ["c", "b", "a"])
        XCTAssertEqual(merged.first?.tier, .mutuals)
        XCTAssertTrue(merged.first!.inContacts)
    }

    func testContactsWithoutMutualsGoLastInContactOrder() {
        let server = [s("x", "contacts", mutuals: 0)]
        let merged = mergeSuggestions(server: server, contactIds: ["z", "y", "x"])
        XCTAssertEqual(merged.map(\.userId), ["x", "z", "y"])
        XCTAssertTrue(merged.allSatisfy { $0.reason == "In your contacts" })
    }

    func testContactsOnlyWhenTheServerHasNothing() {
        let merged = mergeSuggestions(server: [], contactIds: ["a", "b"])
        XCTAssertEqual(merged.map(\.userId), ["a", "b"])
        XCTAssertEqual(merged.map(\.tier), [.contacts, .contacts])
    }

    func testBlockedAndDuplicatesAreLeftOut() {
        let merged = mergeSuggestions(server: [s("a", "mutual", mutuals: 3), s("A", "mutual", mutuals: 3),
                                               s("blocked", "out_together")],
                                      contactIds: ["Blocked", "a"], blocked: ["BLOCKED"])
        XCTAssertEqual(merged.map(\.userId), ["a"])
    }

    func testUnknownTierFallsBackOnMutuals() {
        XCTAssertEqual(SuggestionTier(server: nil, mutualCount: 3), .mutuals)
        XCTAssertEqual(SuggestionTier(server: "something", mutualCount: 0), .contacts)
        XCTAssertEqual(SuggestionTier(server: "out_together", mutualCount: 0), .outTogether)
    }
}

/// The feed additions ship off; the Anonymous trends switch ships on.
final class FeatureFlagsTests: XCTestCase {
    func testAdditionsShipOff() {
        let f = FeatureFlags.shipped
        XCTAssertFalse(f.hintCards)
        XCTAssertFalse(f.wereYouOut)
        XCTAssertFalse(f.stayedIn)
        XCTAssertNotEqual(FeatureFlags.allOn, .shipped)
    }

    /// Explore's trends are on by default at launch, so the way to turn them off ships with them.
    func testAnonymousTrendsSwitchShips() {
        XCTAssertTrue(FeatureFlags.shipped.anonymousTrends)
        XCTAssertTrue(FeatureFlags.allOn.anonymousTrends)
    }
}
