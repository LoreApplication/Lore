import XCTest
import LoreCore
@testable import LoreApp

/// December 24 bug bash, people: contact cards that share a first name, Undo on "Who was there?",
/// "Add to my night" when the server says no, "Noah added you" past a night that can't be opened,
/// asks from someone blocked, phone numbers abroad, invites for Only me nights, and tags the phone
/// only knows from the server. Offline: the servers are stand-ins.
@MainActor
final class TagAndInviteFixesTests: XCTestCase {

    // MARK: "From contacts"

    private func card(_ id: String, _ full: String, _ phone: String?) -> ContactPickResult {
        let first = full.split(separator: " ").first.map(String.init) ?? full
        return ContactPickResult(contact: PickedContact(id: id, givenName: first, fullName: full, phones: phone.map { [$0] } ?? []),
                                 outcome: .invite(name: first))
    }

    private func empty() -> WhoNightState { WhoNightState(people: WhoPeople(person: "", tagged: [])) }

    func testASecondSamFromContactsGoesOnByTheirFullName() {
        var s = empty()
        XCTAssertNil(s.apply([card("1", "Sam King", "+15552010003"), card("2", "Sam Okafor", "+15552010004")]))
        XCTAssertEqual(s.people.pending, ["Sam", "Sam Okafor"])
        XCTAssertEqual(s.pending[whoKey("Sam")]?.phone, "+15552010003", "the first Sam keeps their own number")
        XCTAssertEqual(s.pending[whoKey("Sam Okafor")]?.phone, "+15552010004")
        s.remove(WhoIcon(pending: "Sam Okafor"))
        XCTAssertEqual(s.results.map(\.id), ["1"], "taking the second one off takes their card too")
    }

    func testACardGivesATypedNameItsNumber() {
        var s = empty()
        s.people.addPending("Sam")
        XCTAssertNil(s.apply([card("1", "Sam King", "+15552010003")]))
        XCTAssertEqual(s.people.pending, ["Sam"])
        XCTAssertEqual(s.pending[whoKey("Sam")]?.phone, "+15552010003")
    }

    func testSomeoneWhoCantBeAddedIsSaidSo() {
        var s = empty()
        s.apply([card("1", "Sam", "+15552010003")])
        XCTAssertEqual(s.apply([card("2", "Sam", "+15552010004")]), "Sam is already on this night.")
        XCTAssertEqual(s.results.map(\.id), ["1"])
        XCTAssertNil(s.apply([card("1", "Sam", "+15552010003")]), "the same card again is no problem")
    }

    /// Undo used to put the whole screen back as it was, so someone added since went with it.
    func testUndoPutsBackOnlyThePersonTakenOff() {
        var s = empty()
        s.apply([card("1", "Sam King", "+15552010003")])
        let before = s
        let sam = WhoIcon(pending: "Sam")
        s.remove(sam)
        s.apply([card("2", "Maya Fields", "+15552010001")])
        s.putBack(sam, from: before)
        XCTAssertEqual(Set(s.people.pending), ["Maya", "Sam"])
        XCTAssertEqual(s.pending[whoKey("Sam")]?.phone, "+15552010003")
        XCTAssertEqual(Set(s.results.map(\.id)), ["1", "2"])
    }

    /// Only the numbers of US cards get a US form: the last ten digits of a UK number are someone
    /// else's in the US.
    func testANumberAbroadIsNeverMatchedAsAUSOne() {
        XCTAssertEqual(Set(ContactSync.normalizeVariants("+44 7700 900123")), ["447700900123", "+447700900123"])
        XCTAssertEqual(Set(ContactSync.normalizeVariants(" +44 7700 900123")), ["447700900123", "+447700900123"],
                       "a space in front changes nothing")
        XCTAssertTrue(ContactSync.normalizeVariants("+1 (415) 555-0123").contains("+14155550123"))
        XCTAssertTrue(ContactSync.normalizeVariants("415 555 0123").contains("+14155550123"))
    }

    // MARK: "Add to my night"

    private let me = OverlapDemo.me

    private func outbox() -> OverlapAddOutbox {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tag-fixes-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return OverlapAddOutbox(store: PendingStopAddStore(folder: dir))
    }

    private func seen() throws -> OverlapSeen {
        let name = "tag-fixes-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return OverlapSeen(defaults: defaults)
    }

    func testARefusedAddIsDroppedAndNeverSentAgain() async throws {
        let service = FakeOverlapService()
        service.refusesAdds = true
        let box = outbox(), me = self.me
        var landed = 0
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion], seen: try seen(),
                                            meId: { me }, outbox: box, onAdded: { landed += 1 })
        model.undoWindow = 0
        model.retryDelays = [1, 1]
        await model.accept(OverlapDemo.suggestion)
        XCTAssertEqual(service.refused, 1, "the same request never lands: not sent again")
        XCTAssertTrue(model.suggestions.isEmpty, "nor offered again")
        XCTAssertNotNil(model.note)
        XCTAssertEqual(landed, 0)
        XCTAssertEqual(box.store?.adds(for: me).count, 0)
    }

    func testAMorningAddTellsTheLibrary() async throws {
        let me = self.me
        var landed = 0
        let model = MorningSuggestionsModel(service: FakeOverlapService(), preloaded: [OverlapDemo.suggestion],
                                            seen: try seen(), meId: { me }, outbox: outbox(), onAdded: { landed += 1 })
        model.undoWindow = 0
        model.retryDelays = []
        await model.accept(OverlapDemo.suggestion)
        XCTAssertEqual(landed, 1, "the stop didn't show on your night until Lore opened again")
    }

    func testOneStopLandingTellsTheLibraryWhenAnotherFails() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        service.failAddsFirst = 1
        let me = self.me
        var landed = 0
        let model = AddToMyNightModel(sourceNightId: OverlapDemo.samsNight.nightId, ownerName: "Sam",
                                      service: service, meId: { me }, outbox: outbox())
        model.onCommitted = { landed += 1 }
        model.undoWindow = 0
        model.retryDelays = []
        await model.load()
        await model.addAll()
        XCTAssertEqual(model.phase, .failed)
        XCTAssertEqual(landed, 1)
    }

    func testTheServersNoIsNotARetry() async {
        let session = TestSession.signedIn(me)
        CoverStub.start()
        defer { CoverStub.stop(); session.end() }
        CoverStub.reply = { _ in (403, #"{"code":"42501","message":"not allowed"}"#) }
        do {
            _ = try await LiveOverlapService().addStopToMyNight(sourceNightId: OverlapDemo.samsNight.nightId,
                                                                stopId: "0de00000-0000-4000-8000-0000000000e1")
            XCTFail("the server said no")
        } catch {
            XCTAssertEqual(error as? OverlapServiceError, .refused)
        }
    }

    // MARK: "Noah added you to a night"

    func testANightThatCantBeOpenedDoesntHideTheNextOne() async throws {
        let name = "added-night-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { UserDefaults().removePersistentDomain(forName: name) }
        let me = self.me, night = AddedNightShots.demo
        let hidden = "0de00000-0000-4000-8000-0000000000f1"
        func tag(_ id: String) -> AddedNightTag { AddedNightTag(nightId: id, taggedBy: OverlapDemo.sam) }
        let p = AddedNightPresenter()
        p.store = AddedNightStore(defaults: defaults)
        p.store.setSeen([], userId: me)
        p.userId = { me }
        p.fetchTags = { [tag(hidden), tag(night.nightId)] }
        p.load = { $0 == night.nightId ? night : nil }
        await p.checkTags()
        XCTAssertEqual(p.shown, night)
    }

    // MARK: Asks

    func testAnAskFromSomeoneBlockedGoesAtOnce() {
        func ask(_ id: String, from asker: String) -> NightAsk {
            NightAsk(id: id, nightId: "n", nightTitle: "Smalls", askerId: asker, askerUsername: "x",
                     askerDisplayName: nil, via: nil, createdAt: Date(timeIntervalSince1970: 0))
        }
        let asks = [ask("1", from: OverlapDemo.sam.uppercased()), ask("2", from: OverlapDemo.ben)]
        XCTAssertEqual(NightAsksSection.shown(asks, blocked: [OverlapDemo.sam]).map(\.id), ["2"])
    }

    // MARK: Tags the server has

    private let sam = SBFriend(id: "0de00000-0000-4000-8000-0000000000c1", username: "samokafor", displayName: "Sam Okafor", avatarUrl: nil)
    private let theo = SBFriend(id: "0de00000-0000-4000-8000-0000000000c3", username: "theol", displayName: "Theo Lam", avatarUrl: nil)
    private let n1 = "0de00000-0000-4000-8000-0000000000a1"
    private let n2 = "0de00000-0000-4000-8000-0000000000a2"

    private func library() -> AppModel {
        let m = AppModel()
        var db = emptyDatabase()
        db.evenings[n1] = Evening(id: n1, title: "Smalls", person: "Theo", date: "2026-11-21", stopIds: [])
        db.evenings[n2] = Evening(id: n2, title: "Karaoke", person: "Theo and Kemi", date: "2026-12-04", stopIds: [])
        m.db = db
        return m
    }

    private var quiet: NameOnlyLinkWriter {
        NameOnlyLinkWriter(person: { _, _ in nil }, tag: { _, _ in nil }, invite: { _, _, _ in nil },
                           untag: { _, _ in nil }, uninvite: { _ in }, clearInvites: { _, _ in })
    }

    func testAFriendTaggedLastWeekIsStillTagged() async {
        let session = TestSession.signedIn(OverlapDemo.me)
        defer { session.end() }
        let m = library()
        await m.loadSavedTags { [n1, theo] _ in .loaded([n1: [NightTag(friend: theo, stopId: nil)]]) }
        XCTAssertEqual(m.allTags[n1]?.map(\.friend.id), [theo.id])
        await m.loadSavedTags { _ in .idle }
        XCTAssertEqual(m.allTags[n1]?.map(\.friend.id), [theo.id], "a failed read keeps the last answer")
    }

    /// The claim tags them on the server. This phone looked only at its own tags, so "Is this the
    /// Theo from your other night?" was never asked.
    func testSomeoneWhoJoinedIsAskedAboutFromTheServersTags() async throws {
        let session = TestSession.signedIn(OverlapDemo.me)
        defer { session.end() }
        let name = "joined-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { UserDefaults().removePersistentDomain(forName: name) }
        let m = library()
        await m.refreshJoinedOffers(claims: [ClaimedNightInvite(id: "c1", nightId: n1, displayName: "Theo", claimedBy: theo.id)],
                                    answers: NameOnlyAnswerStore(defaults: defaults), writer: quiet,
                                    tags: { [n1, theo] _ in .loaded([n1: [NightTag(friend: theo, stopId: nil)]]) })
        XCTAssertEqual(m.joinedOffers.first?.plan.nightIds, [n2])
    }

    // MARK: Invites

    /// A night turned to Only me after someone was named on it: their invite named it all the same.
    func testAnInviteNeverNamesAnOnlyMeNight() async {
        let own = OwnPeople(userId: "me", lore: [], notOnLore: [OwnNamedPerson(name: "Maya", nightsTogether: 1, inviteNightId: n1)])
        let m = InviteInboxModel(fetchOwn: { own }, hidden: { [] }, nights: { [] }, onlyMe: { [n1] in [n1] })
        await m.load()
        XCTAssertEqual(m.entries.map(\.name), ["Maya"])
        XCTAssertNil(m.entries.first?.nightId)
        XCTAssertEqual(m.entries.first?.nightTitle, "")
    }
}
