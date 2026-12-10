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
}
