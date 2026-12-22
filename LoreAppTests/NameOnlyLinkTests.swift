import XCTest
import LoreCore
@testable import LoreApp

/// Name-only people in the app: "Link" and Undo change your own nights (no network: the writes
/// are swapped for a recorder), the night someone claimed is tidied, "Is this the Theo…?" is
/// asked once, and the ask to a friend.
@MainActor
final class NameOnlyLinkTests: XCTestCase {

    private let sam = SBFriend(id: "0de00000-0000-4000-8000-0000000000c1", username: "samokafor",
                               displayName: "Sam Okafor", avatarUrl: nil)
    private let theoLam = SBFriend(id: "0de00000-0000-4000-8000-0000000000c3", username: "theol",
                                   displayName: "Theo Lam", avatarUrl: nil)
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "NameOnlyLinkTests-\(UUID().uuidString)")
    }

    /// Records every write instead of making it.
    private final class Recorder {
        var persons: [String: String] = [:]
        var tags: [String] = []
        var invites: [String] = []
        var untags: [String] = []
        var uninvites: [String] = []
        var cleared: [String] = []

        var writer: NameOnlyLinkWriter {
            NameOnlyLinkWriter(
                person: { night, person in self.persons[night] = person; return nil },
                tag: { night, friend in self.tags.append("\(night)|\(friend)"); return nil },
                invite: { night, name, hash in self.invites.append("\(night)|\(name)|\(hash ?? "-")"); return "tok-\(night)" },
                untag: { night, friend in self.untags.append("\(night)|\(friend)"); return nil },
                uninvite: { token in self.uninvites.append(token) },
                clearInvites: { night, name in self.cleared.append("\(night)|\(name)") })
        }
    }

    private func model() -> AppModel {
        let m = AppModel()
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "Jazz at midnight, pizza at 3", person: "Sam Okafor and théo",
                                    date: "2026-09-12", stopIds: [])
        db.evenings["n2"] = Evening(id: "n2", title: "Rooftop till sunrise", person: "Theo and Kemi",
                                    date: "2026-10-04", stopIds: [])
        db.evenings["n3"] = Evening(id: "n3", title: "Karaoke for Kemi", person: "Sam Okafor, Theo and Kemi",
                                    date: "2026-11-21", stopIds: [])
        db.nightTags["n1"] = [NightTag(friend: sam, stopId: nil)]
        db.nightTags["n3"] = [NightTag(friend: sam, stopId: nil)]
        m.db = db
        return m
    }

    private func theoPlan(_ m: AppModel, excluding: String? = nil) -> NameOnlyLinkPlan {
        let entries = nameOnlyEntries(evenings: Array(m.db.evenings.values), nightTags: m.db.nightTags)
        return nameOnlyLinkPlans(for: .account(theoLam), entries: entries, nightTags: m.db.nightTags,
                                 excludingNight: excluding)[0]
    }

    func testLinkingAnAccountTagsEveryNightAndUndoPutsThemBack() async {
        let m = model()
        let rec = Recorder()
        let plan = theoPlan(m, excluding: "n3")
        XCTAssertEqual(plan.nightIds, ["n2", "n1"])
        let undo = m.linkNameOnly(plan, to: .account(theoLam), writer: rec.writer)
        XCTAssertEqual(m.db.evenings["n2"]?.person, "Theo Lam and Kemi")
        XCTAssertEqual(m.db.evenings["n1"]?.person, "Sam Okafor and Theo Lam", "théo is the same Theo")
        XCTAssertEqual(m.db.nightTags["n2"]?.map(\.friend.id), [theoLam.id])
        XCTAssertEqual(m.db.evenings["n3"]?.person, "Sam Okafor, Theo and Kemi", "the night on screen isn't touched")
        await undo.writes?.value
        XCTAssertEqual(rec.persons, ["n2": "Theo Lam and Kemi", "n1": "Sam Okafor and Theo Lam"])
        XCTAssertEqual(Set(rec.tags), ["n2|\(theoLam.id)", "n1|\(theoLam.id)"])
        XCTAssertTrue(rec.invites.isEmpty, "an account is tagged, not invited")
        XCTAssertEqual(Set(rec.cleared), ["n2|Theo", "n1|théo"], "their waiting invite rows there go")

        let undoing = m.undoLinkNameOnly(undo, writer: rec.writer)
        XCTAssertEqual(m.db.evenings["n2"]?.person, "Theo and Kemi")
        XCTAssertEqual(m.db.evenings["n1"]?.person, "Sam Okafor and théo")
        XCTAssertEqual(m.db.nightTags["n2"]?.count, 0)
        XCTAssertEqual(m.db.nightTags["n1"]?.map(\.friend.id), [sam.id], "Sam's own tag stays")
        await undoing?.value
        XCTAssertEqual(rec.persons["n1"], "Sam Okafor and théo")
        XCTAssertEqual(Set(rec.untags), ["n2|\(theoLam.id)", "n1|\(theoLam.id)"])
    }

    /// An Undo that didn't untag them on the server says so: they can still see the night.
    func testAnUndoThatCouldNotUntagSaysSo() async {
        let m = model()
        let rec = Recorder()
        let line = "Undo didn't untag your friend. No connection. Try again."
        var writer = rec.writer
        writer.untag = { _, _ in line }
        let undo = m.linkNameOnly(theoPlan(m), to: .account(theoLam), writer: writer)
        await undo.writes?.value
        await m.undoLinkNameOnly(undo, writer: writer)?.value
        XCTAssertEqual(m.syncMessage?.contains(line), true)
    }

    func testLinkingAContactLeavesTheTextAndMakesAnInviteRowPerNight() async {
        let m = model()
        let rec = Recorder()
        let entries = nameOnlyEntries(evenings: Array(m.db.evenings.values), nightTags: m.db.nightTags)
        let plan = nameOnlyLinkPlans(for: .contact(name: "Theo Lam"), entries: entries, nightTags: m.db.nightTags)[0]
        let hash = PhoneHash.sha256Hex("+15552010144")
        let store = NameOnlyAnswerStore(defaults: defaults)
        let undo = m.linkNameOnly(plan, to: .contact(name: "Theo Lam"), phoneHash: hash, answers: store, writer: rec.writer)
        XCTAssertEqual(m.db.evenings["n3"]?.person, "Sam Okafor, Theo and Kemi", "the night keeps its name for him")
        XCTAssertNil(m.db.nightTags["n2"], "no tag for someone not on Lore")
        await undo.writes?.value
        XCTAssertTrue(rec.persons.isEmpty, "nothing to rewrite")
        XCTAssertEqual(Set(rec.invites), ["n3|Theo|\(hash)", "n2|Theo|\(hash)", "n1|théo|\(hash)"],
                       "each night's own spelling, and the number's hash, never the number")
        XCTAssertEqual(undo.tokens.count, 3)
        XCTAssertEqual(store.invitedNights(phoneHash: hash), ["n1", "n2", "n3"], "not offered again for these nights")
        XCTAssertTrue(store.invitedNights(phoneHash: PhoneHash.sha256Hex("+15552010999")).isEmpty)
        await m.undoLinkNameOnly(undo, answers: store, writer: rec.writer)?.value
        XCTAssertTrue(store.invitedNights(phoneHash: hash).isEmpty, "Undo forgets them")
        XCTAssertEqual(Set(rec.uninvites), ["tok-n1", "tok-n2", "tok-n3"])
        XCTAssertTrue(rec.persons.isEmpty)
    }

    func testAClaimTidiesItsNightAndAsksOnceAboutTheOthers() async {
        let m = model()
        m.db.nightTags["n3", default: []].append(NightTag(friend: theoLam, stopId: nil))
        let rec = Recorder()
        let store = NameOnlyAnswerStore(defaults: defaults)
        let claim = ClaimedNightInvite(id: "c1", nightId: "n3", displayName: "Theo", claimedBy: theoLam.id)
        await m.refreshJoinedOffers(claims: [claim], answers: store, writer: rec.writer)
        XCTAssertEqual(m.db.evenings["n3"]?.person, "Sam Okafor, Theo Lam and Kemi", "the claimed night's Theo is him")
        XCTAssertEqual(rec.persons["n3"], "Sam Okafor, Theo Lam and Kemi")
        XCTAssertEqual(m.joinedOffers.count, 1)
        XCTAssertEqual(m.joinedOffers.first?.plan.nightIds, ["n2", "n1"])
        XCTAssertEqual(m.joinedOffers.first.map(joinedLinkQuestion), "Is this the Theo from your other 2 nights?")
        XCTAssertEqual(m.db.evenings["n2"]?.person, "Theo and Kemi", "nothing else links on its own")

        m.answerJoinedOffer(m.joinedOffers[0], link: false, answers: store, writer: rec.writer)
        XCTAssertTrue(m.joinedOffers.isEmpty)
        XCTAssertEqual(m.db.evenings["n2"]?.person, "Theo and Kemi", "Someone else changes nothing")
        await m.refreshJoinedOffers(claims: [claim], answers: store, writer: rec.writer)
        XCTAssertTrue(m.joinedOffers.isEmpty, "never asked twice")
    }

    func testLinkFromTheJoinedCardTagsTheOtherNights() async {
        let m = model()
        m.db.nightTags["n3", default: []].append(NightTag(friend: theoLam, stopId: nil))
        let rec = Recorder()
        let store = NameOnlyAnswerStore(defaults: defaults)
        await m.refreshJoinedOffers(claims: [ClaimedNightInvite(id: "c1", nightId: "n3", displayName: "Theo",
                                                                claimedBy: theoLam.id)],
                                    answers: store, writer: rec.writer)
        m.answerJoinedOffer(m.joinedOffers[0], link: true, answers: store, writer: rec.writer)
        XCTAssertEqual(m.db.evenings["n2"]?.person, "Theo Lam and Kemi")
        XCTAssertEqual(m.db.nightTags["n1"]?.map(\.friend.id), [sam.id, theoLam.id])
        XCTAssertEqual(store.answered.count, 1)
    }

    func testARemovedClaimIsLeftAlone() async {
        let m = model()
        let store = NameOnlyAnswerStore(defaults: defaults)
        let rec = Recorder()
        await m.refreshJoinedOffers(claims: [ClaimedNightInvite(id: "c1", nightId: "n3", displayName: "Theo",
                                                                claimedBy: theoLam.id)],
                                    answers: store, writer: rec.writer)
        XCTAssertEqual(m.db.evenings["n3"]?.person, "Sam Okafor, Theo and Kemi", "you took his tag off: nothing changes")
        XCTAssertTrue(rec.persons.isEmpty)
        XCTAssertTrue(m.joinedOffers.isEmpty)
    }

    func testSomeoneElseIsRememberedPerPersonAndName() {
        let plan = NameOnlyLinkPlan(name: "Théo", nights: [])
        XCTAssertEqual(WhoWasThereView.declineId(plan, .account(theoLam)), "decline|lore:\(theoLam.id)|theo")
        XCTAssertEqual(WhoWasThereView.declineId(plan, .contact(name: "Theo  Lam")), "decline|card:theo lam|theo")
    }

    /// Regression (first CI render, XL): the joined card's buttons sat beside the circle's column,
    /// so "Someone else" broke as "Some-one else" over three lines. At accessibility sizes they
    /// now start at the card's edge (and stack when they don't fit side by side).
    func testTheCardsButtonsUseTheFullWidthAtXL() {
        XCTAssertEqual(NameOnlyLinkCard.buttonsIndent(hasIcon: true, circle: 40, accessibilitySize: false), 40 + Theme.spaceMD)
        XCTAssertEqual(NameOnlyLinkCard.buttonsIndent(hasIcon: true, circle: 64, accessibilitySize: true), 0)
        XCTAssertEqual(NameOnlyLinkCard.buttonsIndent(hasIcon: false, circle: 40, accessibilitySize: false), 0)
    }

    /// Regression (Ben's #244 review): the clock badge covered the "L" of Theo Lam's "TL" (read
    /// as "TI") and nicked Kemi's "KA". With a badge the initials move up and left, and the
    /// badge is smaller, so two serif capitals stay clear of it at every circle size.
    func testTheBadgeClearsTwoInitials() {
        for circle in [CGFloat(44), 56, 64, 88] {
            let type = WhoIconMetrics.initialsSize(circle: circle)
            let shift = WhoIconMetrics.initialsOffset(circle: circle, badged: true)
            // Two capitals: about 0.62 of the type size wide each, 0.7 of it tall.
            let right = circle / 2 + type * 0.62 + shift
            let bottom = circle / 2 + type * 0.35 + shift
            let side = WhoIconMetrics.badgeSize(circle: circle)
            let center = circle - side / 2
            let gap = ((center - right) * (center - right) + (center - bottom) * (center - bottom)).squareRoot() - side / 2
            XCTAssertGreaterThan(gap, 1, "badge clear of the initials at \(circle)")
            XCTAssertEqual(WhoIconMetrics.initialsOffset(circle: circle, badged: false), 0)
        }
    }

    func testAnswersAreKeptAndCapped() {
        let store = NameOnlyAnswerStore(defaults: defaults)
        store.answer("a")
        store.answer("a")
        XCTAssertEqual(defaults.stringArray(forKey: NameOnlyAnswerStore.key), ["a"])
        for i in 0..<250 { store.answer("x\(i)") }
        XCTAssertEqual(store.answered.count, 200)
        XCTAssertTrue(store.answered.contains("x249"))
    }
}
