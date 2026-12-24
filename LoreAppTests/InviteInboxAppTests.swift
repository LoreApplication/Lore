import XCTest
import LoreCore
@testable import LoreApp

/// The invite inbox on Activity (ActivityInviteInbox.swift): who it lists comes from `own_people`
/// (offline here: the model is handed its fetch), it drops people once their invite goes out, it
/// keeps what it shows when a load fails, and it is empty (so the section is hidden) when there
/// is nobody to invite.
@MainActor
final class InviteInboxAppTests: XCTestCase {

    private let nights: [InviteInbox.NightRef] = [
        (id: "n1", date: "2026-12-01", title: "Smalls", person: "Maya"),
        (id: "n2", date: "2026-12-12", title: "WV Holiday Bar Crawl", person: "Leo and Nia"),
    ]

    private func own(_ people: [OwnNamedPerson]) -> OwnPeople {
        OwnPeople(userId: "me", lore: [], notOnLore: people)
    }

    private func model(_ people: [OwnNamedPerson], hidden: Set<String> = []) -> InviteInboxModel {
        InviteInboxModel(fetchOwn: { self.own(people) }, hidden: { hidden }, nights: { self.nights })
    }

    func testLoadsEveryoneTaggedWhoHasNoInviteOut() async {
        let m = model([OwnNamedPerson(name: "Maya", nightsTogether: 3),
                       OwnNamedPerson(name: "Leo", nightsTogether: 2),
                       OwnNamedPerson(name: "Nia", nightsTogether: 1, canResend: true, inviteToken: "tok")])
        XCTAssertTrue(m.entries.isEmpty, "nothing before the first load")
        await m.load()
        XCTAssertEqual(m.entries.map(\.name), ["Maya", "Leo"], "Nia's invite is out already")
        XCTAssertEqual(m.entries.first?.nightId, "n1")
        XCTAssertEqual(m.entries.last?.nightTitle, "WV Holiday Bar Crawl")
    }

    func testSomeoneYouHidStaysOut() async {
        let m = model([OwnNamedPerson(name: "Maya", nightsTogether: 3), OwnNamedPerson(name: "Leo", nightsTogether: 2)],
                      hidden: ["n:maya"])
        await m.load()
        XCTAssertEqual(m.entries.map(\.name), ["Leo"])
    }

    func testNobodyToInviteLeavesItEmptySoTheSectionIsHidden() async {
        let m = model([])
        await m.load()
        XCTAssertTrue(InviteInbox.isHidden(m.entries))
    }

    func testAnInvitedPersonLeavesAtOnceAndStaysGoneAfterAReload() async {
        let m = model([OwnNamedPerson(name: "Maya", nightsTogether: 3), OwnNamedPerson(name: "Leo", nightsTogether: 2)])
        await m.load()
        m.markSent("Maya")
        XCTAssertEqual(m.entries.map(\.name), ["Leo"])
        await m.load()
        XCTAssertEqual(m.entries.map(\.name), ["Leo"], "the server may not know about the invite yet")
        m.markSent("Leo")
        XCTAssertTrue(m.entries.isEmpty, "Invite all, sent: nothing left")
    }

    func testAFailedLoadKeepsWhatIsShown() async {
        struct Offline: Error {}
        var online = true
        let m = InviteInboxModel(fetchOwn: {
            if online { return self.own([OwnNamedPerson(name: "Maya", nightsTogether: 3)]) }
            throw Offline()
        }, hidden: { [] }, nights: { [] })
        await m.load()
        online = false
        await m.load()
        XCTAssertEqual(m.entries.map(\.name), ["Maya"])
    }

    /// `own_people` not on the server yet: nothing to invite, never an error.
    func testAnAnswerWithNothingKeepsItEmpty() async {
        let m = InviteInboxModel(fetchOwn: { nil }, hidden: { [] }, nights: { [] })
        await m.load()
        XCTAssertTrue(m.entries.isEmpty)
    }

    /// A row's Invite hands the invite flow that one person, with their own night and name.
    func testTheSheetHandsTheInviteFlowThePersonWithTheirOwnNight() async throws {
        let m = model([OwnNamedPerson(name: "Maya", nightsTogether: 3), OwnNamedPerson(name: "Leo", nightsTogether: 2)])
        await m.load()
        let leo = try XCTUnwrap(m.entries.last)
        XCTAssertEqual([leo.name, leo.nightId, leo.nightTitle], ["Leo", "n2", "WV Holiday Bar Crawl"])
        XCTAssertEqual(InviteInbox.sheetTitle(leo.name), "Send the night to Leo")
    }
}
