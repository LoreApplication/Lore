import XCTest
import LoreCore
@testable import LoreApp

/// Phone-number normalization used to match address-book contacts to Lore accounts.
final class ContactMatchingTests: XCTestCase {

    func testUSNumberProducesAllMatchForms() {
        let v = Set(ContactSync.normalizeVariants("(555) 123-4567"))
        XCTAssertTrue(v.isSuperset(of: ["5551234567", "+15551234567", "15551234567"]))
    }

    func testCountryCodeAndFormattingMatchTheSameNumber() {
        let a = Set(ContactSync.normalizeVariants("+1 555 123 4567"))
        let b = Set(ContactSync.normalizeVariants("555.123.4567"))
        XCTAssertFalse(a.isDisjoint(with: b))
        XCTAssertTrue(a.contains("+15551234567"))
    }

    func testInternationalNumberKeepsItsPlusForm() {
        let v = Set(ContactSync.normalizeVariants("+44 20 7946 0958"))
        XCTAssertTrue(v.contains("+442079460958"))
        XCTAssertTrue(v.contains("442079460958"))
    }

    func testTooShortOrEmptyGivesNothing() {
        XCTAssertEqual(ContactSync.normalizeVariants(""), [])
        XCTAssertEqual(ContactSync.normalizeVariants("911"), [])
        XCTAssertEqual(ContactSync.normalizeVariants("12-34-56"), [])
        XCTAssertEqual(ContactSync.normalizeVariants("call me"), [])
    }

    func testSevenDigitLocalNumberIsKeptAsIs() {
        XCTAssertEqual(ContactSync.normalizeVariants("555-1234"), ["5551234"])
    }

    func testContactsAlreadyOnLoreAreFilteredFromInvites() {
        let onLore = DeviceContact(id: "1", name: "Ben", phone: "(555) 123-4567", allPhones: ["(555) 123-4567"])
        let notYet = DeviceContact(id: "2", name: "Sam", phone: "555-987-6543", allPhones: ["555-987-6543"])
        let left = ContactSync.contacts([onLore, notYet], notMatching: ["+15551234567"])
        XCTAssertEqual(left.map(\.id), ["2"])
    }

    func testAnyNumberOnTheCardCountsAsAMatch() {
        let twoNumbers = DeviceContact(id: "1", name: "Ben", phone: "555-000-0000",
                                       allPhones: ["555-000-0000", "555 123 4567"])
        XCTAssertTrue(ContactSync.contacts([twoNumbers], notMatching: ["5551234567"]).isEmpty)
    }

    func testNoLoreNumbersKeepsEveryContact() {
        let c = DeviceContact(id: "1", name: "Ben", phone: "555-123-4567", allPhones: ["555-123-4567"])
        XCTAssertEqual(ContactSync.contacts([c], notMatching: []).count, 1)
    }

    // MARK: BB-16: friends already on Lore were also listed under "Invite to Lore"

    private func match(_ id: String, matchedPhone: String?) -> SBProfile {
        SBProfile(id: id, username: "user\(id)", phone: nil, displayName: nil, bio: nil,
                  avatarUrl: nil, tasteTags: nil, inviteCode: nil, matchedPhone: matchedPhone)
    }

    func testMatchContactsRowDecodesMatchedPhone() throws {
        let json = """
        [{"id":"u1","username":"ben","display_name":"Ben","avatar_url":null,"matched_phone":"+15551234567"}]
        """
        let rows = try JSONDecoder().decode([SBProfile].self, from: Data(json.utf8))
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].matchedPhone, "+15551234567")
        XCTAssertNil(rows[0].phone, "match_contacts never returns the stored phone")
    }

    func testMatchContactsRowFromAnOlderServerStillDecodes() throws {
        let json = """
        [{"id":"u1","username":"ben","display_name":"Ben","avatar_url":null},
         {"id":"u2","username":"sam","display_name":null,"avatar_url":null,"matched_phone":null}]
        """
        let rows = try JSONDecoder().decode([SBProfile].self, from: Data(json.utf8))
        XCTAssertEqual(rows.map(\.id), ["u1", "u2"])
        XCTAssertNil(rows[0].matchedPhone)
        XCTAssertNil(rows[1].matchedPhone)
    }

    func testInvitableContactsDropsAMatchedContact() {
        let ben = DeviceContact(id: "1", name: "Ben", phone: "(555) 123-4567", allPhones: ["(555) 123-4567"])
        let sam = DeviceContact(id: "2", name: "Sam", phone: "555-987-6543", allPhones: ["555-987-6543"])
        // The server echoes back whichever of our variants matched Ben.
        let left = ContactSync.invitableContacts([ben, sam], matches: [match("u1", matchedPhone: "+15551234567")])
        XCTAssertEqual(left.map(\.id), ["2"])
    }

    func testInvitableContactsMatchesWhicheverVariantWasSent() {
        let ben = DeviceContact(id: "1", name: "Ben", phone: "555-000-0000",
                                allPhones: ["555-000-0000", "+1 (555) 123-4567"])
        for variant in ContactSync.normalizeVariants("+1 (555) 123-4567") {
            let left = ContactSync.invitableContacts([ben], matches: [match("u1", matchedPhone: variant)])
            XCTAssertTrue(left.isEmpty, "matched on \(variant) but Ben is still offered an invite")
        }
    }

    func testInvitableContactsLeavesOutYourOwnNumber() {
        let me = DeviceContact(id: "1", name: "Me", phone: "555-111-2222", allPhones: ["555-111-2222"])
        let sam = DeviceContact(id: "2", name: "Sam", phone: "555-987-6543", allPhones: ["555-987-6543"])
        let left = ContactSync.invitableContacts([me, sam], matches: [], myPhone: "+15551112222")
        XCTAssertEqual(left.map(\.id), ["2"])
    }

    func testInvitableContactsOnAnOlderServerKeepsTodaysBehaviour() {
        // No matched_phone (server without the BB-16 migration): nothing to filter on,
        // so the contact stays, as before. Only your own number is left out.
        let ben = DeviceContact(id: "1", name: "Ben", phone: "(555) 123-4567", allPhones: ["(555) 123-4567"])
        let me = DeviceContact(id: "2", name: "Me", phone: "555-111-2222", allPhones: ["555-111-2222"])
        let left = ContactSync.invitableContacts([ben, me], matches: [match("u1", matchedPhone: nil)],
                                                 myPhone: "5551112222")
        XCTAssertEqual(left.map(\.id), ["1"])
    }
}
