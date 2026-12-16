import XCTest
@testable import LoreCore

/// Name-only people ("Theo" with no account and no card): one Theo in your own nights, linked
/// once to Theo Lam, offered to you when he joins, and the ask to a friend for his number.
final class NameOnlyPeopleTests: XCTestCase {

    private let sam = SBFriend(id: "sam-id", username: "samokafor", displayName: "Sam Okafor", avatarUrl: nil)
    private let nia = SBFriend(id: "nia-id", username: "niabrooks", displayName: "Nia Brooks", avatarUrl: nil)
    private let theoLam = SBFriend(id: "theo-id", username: "theol", displayName: "Theo Lam", avatarUrl: nil)

    private func night(_ id: String, _ date: String, _ title: String, person: String) -> Evening {
        Evening(id: id, title: title, person: person, date: date, stopIds: [])
    }

    /// Three nights with a name-only Theo (one spelled "théo"), one with Theodora, one without.
    private var nights: [Evening] {
        [night("n1", "2026-09-12", "Jazz at midnight, pizza at 3", person: "Sam Okafor and théo"),
         night("n2", "2026-10-04", "Rooftop till sunrise", person: "Theo, Nia Brooks and Theodora"),
         night("n3", "2026-11-21", "Karaoke for Kemi", person: "Sam Okafor, Theo and Kemi"),
         night("n4", "2026-12-05", "Last call at Smalls", person: "Nia Brooks")]
    }

    private var tags: [String: [NightTag]] {
        ["n1": [NightTag(friend: sam, stopId: nil)],
         "n2": [NightTag(friend: nia, stopId: nil)],
         "n3": [NightTag(friend: sam, stopId: nil)],
         "n4": [NightTag(friend: nia, stopId: nil)]]
    }

    // MARK: The key

    func testOneKeyIgnoresCaseAccentsAndSpacing() {
        XCTAssertEqual(nameOnlyKey("Théo"), nameOnlyKey(" theo "))
        XCTAssertEqual(nameOnlyKey("THEO  LAM"), nameOnlyKey("theo lam"))
        XCTAssertNotEqual(nameOnlyKey("Theo"), nameOnlyKey("Theodora"))
    }

    func testEntriesAreTheNamesThatArentTaggedAccounts() {
        let e = nameOnlyEntries(evenings: nights, nightTags: tags)
        XCTAssertEqual(e.map(\.nightId), ["n3", "n3", "n2", "n2", "n1"], "newest night first; n4 is only Nia's tag")
        XCTAssertEqual(e.map(\.name), ["Theo", "Kemi", "Theo", "Theodora", "théo"])
        XCTAssertFalse(e.contains { $0.name == "Sam Okafor" || $0.name == "Nia Brooks" }, "tagged accounts aren't name-only")
    }

    func testANightsLongListTailIsNotAPerson() {
        let e = nameOnlyEntries(evenings: [night("n", "2026-12-01", "Wrong bar, best night", person: "Theo and 2 more")],
                                nightTags: [:])
        XCTAssertEqual(e.map(\.name), ["Theo"])
    }

    // MARK: Matching

    func testMatchesTheSameNameTheFirstNameOrTheHandle() {
        XCTAssertTrue(nameOnlyMatches("Theo", fullName: "Theo Lam"))
        XCTAssertTrue(nameOnlyMatches("théo", fullName: "Theo Lam"))
        XCTAssertTrue(nameOnlyMatches("theo lam", fullName: "Theo Lam"))
        XCTAssertTrue(nameOnlyMatches("theol", fullName: "Theo Lam", handle: "@theol"))
        XCTAssertFalse(nameOnlyMatches("Theodora", fullName: "Theo Lam"), "a longer name is someone else")
        XCTAssertFalse(nameOnlyMatches("Lam", fullName: "Theo Lam"), "a last name alone isn't enough")
        XCTAssertFalse(nameOnlyMatches("Theo Park", fullName: "Theo Lam"))
        XCTAssertFalse(nameOnlyMatches("  ", fullName: "Theo Lam"))
    }

    // MARK: 2. Upgrade once

    func testAddingTheoLamOffersTheTheoOnYourOtherNights() {
        let entries = nameOnlyEntries(evenings: nights, nightTags: tags)
        let plans = nameOnlyLinkPlans(for: .contact(name: "Theo Lam"), entries: entries, nightTags: tags, excludingNight: "new")
        XCTAssertEqual(plans.count, 1, "Theo and théo are one Theo")
        XCTAssertEqual(plans[0].nightIds, ["n3", "n2", "n1"])
        XCTAssertEqual(plans[0].name, "Theo", "the newest spelling")
        XCTAssertEqual(nameOnlyLinkTitle(plans[0]), "Link Theo on 3 other nights?")
        XCTAssertEqual(nameOnlyLinkDetail(plans[0]), "Karaoke for Kemi, Rooftop till sunrise and 1 more.")
        XCTAssertEqual(nameOnlyLinkedLine(plans[0], target: .contact(name: "Theo Lam")), "Theo is Theo Lam on 3 more nights.")
    }

    func testTheNightBeingEditedAndNightsAlreadyLinkedAreLeftOut() {
        var t = tags
        t["n2", default: []].append(NightTag(friend: theoLam, stopId: nil))
        let entries = nameOnlyEntries(evenings: nights, nightTags: t)
        let plans = nameOnlyLinkPlans(for: .account(theoLam), entries: entries, nightTags: t, excludingNight: "n3")
        XCTAssertEqual(plans.map(\.nightIds), [["n1"]], "n3 is on screen; Theo Lam is already tagged on n2")
        XCTAssertEqual(nameOnlyLinkTitle(plans[0]), "Link théo on 1 other night?")
        XCTAssertEqual(nameOnlyLinkDetail(plans[0]), "Jazz at midnight, pizza at 3.")
        XCTAssertEqual(nameOnlyLinkedLine(plans[0], target: .account(theoLam)), "théo is Theo Lam on 1 more night.")
    }

    func testNightsWhereTheContactIsAlreadyInvitedAreLeftOut() {
        let n = [night("a", "2026-12-01", "Oysters, then a secret disco", person: "Theo Lam"),
                 night("b", "2026-11-01", "Birthday that ended on a ferry", person: "Theo")]
        let entries = nameOnlyEntries(evenings: n, nightTags: [:])
        XCTAssertEqual(nameOnlyLinkPlans(for: .contact(name: "Theo Lam"), entries: entries, nightTags: [:]).map(\.nightIds),
                       [["b"], ["a"]], "one plan per name")
        XCTAssertEqual(nameOnlyLinkPlans(for: .contact(name: "Theo Lam"), entries: entries, nightTags: [:],
                                         alreadyLinked: ["b"]).map(\.nightIds), [["a"]])
        XCTAssertEqual(nameOnlyLinkDetail(NameOnlyLinkPlan(name: "Theo", nights: entries)),
                       "Oysters, then a secret disco and Birthday that ended on a ferry.")
    }

    func testAnAccountAlsoTakesAnOldNightThatNamedItInFull() {
        let n = [night("a", "2026-12-01", "Oysters, then a secret disco", person: "Theo Lam and Sam Okafor")]
        let t = ["a": [NightTag(friend: sam, stopId: nil)]]
        let plans = nameOnlyLinkPlans(for: .account(theoLam), entries: nameOnlyEntries(evenings: n, nightTags: t), nightTags: t)
        XCTAssertEqual(plans.map(\.name), ["Theo Lam"])
    }

    func testNobodyMatchingMeansNoOffer() {
        let entries = nameOnlyEntries(evenings: nights, nightTags: tags)
        XCTAssertTrue(nameOnlyLinkPlans(for: .contact(name: "Maya Chen"), entries: entries, nightTags: tags).isEmpty)
    }

    func testLinkingToAnAccountTagsThemAndTakesTheNameOut() {
        let r = personLinking(person: "Sam Okafor, Theo and Kemi", tagged: [sam], name: "theo", to: .account(theoLam))
        XCTAssertEqual(r?.tagged.map(\.id), ["sam-id", "theo-id"])
        XCTAssertEqual(r?.person, "Sam Okafor, Theo Lam and Kemi", "tagged names first, Kemi still by name")
        let only = personLinking(person: "Théo", tagged: [], name: "Theo", to: .account(theoLam))
        XCTAssertEqual(only?.person, "Theo Lam", "nobody else by name: the tags' names")
        XCTAssertEqual(only?.tagged, [theoLam])
    }

    func testLinkingToAContactKeepsTheText() {
        let r = personLinking(person: "Theo, Nia Brooks and Theodora", tagged: [nia], name: "Theo", to: .contact(name: "Theo Lam"))
        XCTAssertEqual(r?.person, "Theo, Nia Brooks and Theodora", "the night keeps its name; it gets an invite row")
        XCTAssertEqual(r?.tagged, [nia])
    }

    func testLinkingANightWithoutTheNameDoesNothing() {
        XCTAssertNil(personLinking(person: "Nia Brooks", tagged: [nia], name: "Theo", to: .account(theoLam)))
        XCTAssertNil(personLinking(person: "Theodora", tagged: [], name: "Theo", to: .contact(name: "Theo Lam")))
    }

    func testTheChangesForEachNight() {
        var evenings: [String: Evening] = [:]
        for e in nights { evenings[e.id] = e }
        let plan = NameOnlyLinkPlan(name: "Theo", nights: nameOnlyEntries(evenings: nights, nightTags: tags)
            .filter { $0.key == "theo" })
        let account = nameOnlyLinkChanges(plan, to: .account(theoLam), evenings: evenings, nightTags: tags)
        XCTAssertEqual(account.map(\.nightId), ["n3", "n2", "n1"])
        XCTAssertEqual(account[0], NameOnlyLinkChange(nightId: "n3", name: "Theo", oldPerson: "Sam Okafor, Theo and Kemi",
                                                      newPerson: "Sam Okafor, Theo Lam and Kemi", tag: theoLam))
        XCTAssertEqual(account[2].newPerson, "Sam Okafor and Theo Lam", "théo on n1 is the same Theo")
        let contact = nameOnlyLinkChanges(plan, to: .contact(name: "Theo Lam"), evenings: evenings, nightTags: tags)
        XCTAssertEqual(contact.map(\.name), ["Theo", "Theo", "théo"], "each night's own spelling, for its invite row")
        XCTAssertTrue(contact.allSatisfy { $0.tag == nil && $0.newPerson == $0.oldPerson },
                      "a contact gets an invite row, not a tag, and the text stays")
        evenings["n2"]?.person = "Nia Brooks"
        evenings["n1"] = nil
        XCTAssertEqual(nameOnlyLinkChanges(plan, to: .contact(name: "Theo Lam"), evenings: evenings, nightTags: tags)
            .map(\.nightId), ["n3"], "a night edited since, or gone, is skipped")
    }

    // MARK: 3. When Theo joins

    private func claim(_ night: String, _ name: String = "Theo", by: String = "theo-id", id: String = "c1") -> ClaimedNightInvite {
        ClaimedNightInvite(id: id, nightId: night, displayName: name, claimedBy: by)
    }

    private var tagsAfterClaim: [String: [NightTag]] {
        var t = tags
        t["n3", default: []].append(NightTag(friend: theoLam, stopId: nil))
        return t
    }

    func testAClaimOffersTheTheoOnYourOtherNights() {
        let offers = joinedLinkOffers(claims: [claim("n3")], evenings: nights, nightTags: tagsAfterClaim)
        XCTAssertEqual(offers.count, 1)
        XCTAssertEqual(offers[0].friend, theoLam)
        XCTAssertEqual(offers[0].plan.nightIds, ["n2", "n1"], "not the night he claimed, and Theodora isn't him")
        XCTAssertEqual(joinedLinkTitle(offers[0]), "Theo Lam joined from Karaoke for Kemi")
        XCTAssertEqual(joinedLinkQuestion(offers[0]), "Is this the Theo from your other 2 nights?")
    }

    func testNothingIsOfferedWithoutTheTagOrOtherNightsOrOnceAnswered() {
        XCTAssertTrue(joinedLinkOffers(claims: [claim("n3")], evenings: nights, nightTags: tags).isEmpty,
                      "you removed the claimed tag: nothing to ask")
        let lone = [night("x", "2026-12-01", "Rooftop till sunrise", person: "Theo")]
        XCTAssertTrue(joinedLinkOffers(claims: [claim("x")], evenings: lone,
                                       nightTags: ["x": [NightTag(friend: theoLam, stopId: nil)]]).isEmpty,
                      "no other nights with a Theo")
        let offer = joinedLinkOffers(claims: [claim("n3")], evenings: nights, nightTags: tagsAfterClaim)[0]
        XCTAssertTrue(joinedLinkOffers(claims: [claim("n3")], evenings: nights, nightTags: tagsAfterClaim,
                                       answered: [offer.id]).isEmpty, "Link or Someone else is final")
    }

    func testOneOfferPerAccountAndTheNameYouGaveLeads() {
        var t = tagsAfterClaim
        t["n2", default: []].append(NightTag(friend: theoLam, stopId: nil))
        let offers = joinedLinkOffers(claims: [claim("n3", id: "a"), claim("n2", id: "b")], evenings: nights, nightTags: t)
        XCTAssertEqual(offers.count, 1)
        XCTAssertEqual(offers[0].plan.nightIds, ["n1"])
        let single = joinedLinkOffers(claims: [claim("n4", "Theodora", by: "theo-id")],
                                      evenings: nights,
                                      nightTags: ["n4": [NightTag(friend: theoLam, stopId: nil)]])
        XCTAssertEqual(single.first?.plan.name, "Theodora", "the name you gave leads over his first name")
    }

    func testAnAutoTitleIsntRepeated() {
        var n = nights
        n[2] = night("n3", "2026-11-21", "Riley's Friday night", person: "Sam Okafor, Theo and Kemi")
        let offer = joinedLinkOffers(claims: [claim("n3")], evenings: n, nightTags: tagsAfterClaim)[0]
        XCTAssertEqual(joinedLinkTitle(offer), "Theo Lam joined from your night")
        let one = JoinedLinkOffer(claim: offer.claim, friend: theoLam, nightTitle: "",
                                  plan: NameOnlyLinkPlan(name: "Theo", nights: Array(offer.plan.nights.prefix(1))))
        XCTAssertEqual(joinedLinkQuestion(one), "Is this the Theo from your other night?")
    }

    func testTheClaimedNightDropsTheNameItGaveThem() {
        XCTAssertEqual(personAfterClaim(person: "Sam Okafor, Theo and Kemi", tagged: [sam, theoLam], displayName: "Theo"),
                       "Sam Okafor, Theo Lam and Kemi")
        XCTAssertEqual(personAfterClaim(person: "Theo", tagged: [theoLam], displayName: "theo"), "Theo Lam")
        XCTAssertNil(personAfterClaim(person: "Sam Okafor", tagged: [sam, theoLam], displayName: "Theo"), "nothing to tidy")
    }

    // MARK: 4. Ask a friend

    func testAsksTheFriendWhoWasOutWithTheoMost() {
        let both = askForNumberFriend(for: "Theo", tagged: [nia, sam], evenings: nights, nightTags: tags, excludingNight: "new")
        XCTAssertEqual(both, sam, "Sam was on 2 of your nights with Theo, Nia on 1")
        XCTAssertEqual(askForNumberFriend(for: "Dev", tagged: [nia, sam], evenings: nights, nightTags: tags), nia,
                       "no history: the first tagged")
        XCTAssertNil(askForNumberFriend(for: "Theo", tagged: [], evenings: nights, nightTags: tags))
    }

    func testTheAskIsShortAndUsesFirstNames() {
        XCTAssertEqual(askForNumberTitle(friend: sam, name: "Theo"), "Ask Sam for Theo’s number")
        XCTAssertEqual(askForNumberMessage(friend: sam, name: "Theo"),
                       "Hey Sam, do you have Theo’s number? I logged our night on Lore and want to send it to Theo.")
    }

    // MARK: 1 and 5. Search: your Theo first, "just a name" last

    private let none = WhoPeople(person: "", tagged: [])

    func testYourOwnTheoIsReusedSoNoSecondOneIsOffered() {
        let past = whoPastPeople(evenings: nights, nightTags: tags)
        XCTAssertEqual(past.filter { $0.friend == nil && nameOnlyKey($0.name) == "theo" }.count, 1,
                       "Theo and théo are one person")
        XCTAssertEqual(past.first { nameOnlyKey($0.name) == "theo" }?.nights, 3)
        let r = whoSearch("theo", friends: [], past: past, contacts: [], onNight: none)
        XCTAssertEqual(r.recent.map(\.name), ["Theo", "Theodora"])
        XCTAssertEqual(r.exactRecent?.name, "Theo", "Return adds your Theo")
        XCTAssertNil(r.addName, "no second Theo")
        let accent = whoSearch("THÉO", friends: [], past: past, contacts: [], onNight: none)
        XCTAssertNil(accent.addName)
        XCTAssertEqual(accent.exactRecent?.name, "Theo")
    }

    func testJustANameIsTheLastResortUnderAContact() {
        let card = WhoContact(id: "c", name: "Theo Lam", phone: "(555) 201-0144")
        let r = whoSearch("Theo", friends: [], past: [], contacts: [card], onNight: none)
        XCTAssertEqual(r.contacts.map(\.id), ["c"])
        XCTAssertEqual(r.addName, "Theo", "offered last, under the card")
        XCTAssertEqual(whoAddTitle("Theo"), "Add “Theo” as just a name")
        XCTAssertNil(whoSearch("Theo Lam", friends: [], past: [], contacts: [card], onNight: none).addName,
                     "the card has exactly that name")
        XCTAssertNil(whoSearch("th", friends: [], past: [], contacts: [card], onNight: none).addName,
                     "under 3 letters with results: still typing")
    }

    func testJustANameNeverDuplicatesAnAccountsExactName() {
        let r = whoSearch("sam okafor", friends: [sam], past: [], contacts: [], onNight: none)
        XCTAssertEqual(r.onLore, [sam])
        XCTAssertNil(r.addName)
    }
}
