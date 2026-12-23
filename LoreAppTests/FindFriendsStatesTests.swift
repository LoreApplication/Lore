import XCTest
import Contacts
@testable import LoreApp

/// What Find friends says when there is nobody to show. It used to say "None of your contacts are
/// on Lore yet" after a failed check and to someone who had shared two contacts, and "No users
/// found" for a single letter it never searched for.
final class FindFriendsStatesTests: XCTestCase {

    func testContactAccess() {
        XCTAssertEqual(ContactSync.access(.authorized), .granted)
        XCTAssertEqual(ContactSync.access(.notDetermined), .notDetermined)
        XCTAssertEqual(ContactSync.access(.denied), .denied)
        XCTAssertEqual(ContactSync.access(.restricted), .denied)
        if #available(iOS 18.0, *) { XCTAssertEqual(ContactSync.access(.limited), .limited) }
        XCTAssertEqual([ContactPermission.notDetermined, .granted, .limited, .denied].map(\.canRead),
                       [false, true, true, false])
    }

    /// "Who was there?" searches the contacts Lore can read. Someone who shared only some of them
    /// still finds those, and nobody is asked from there.
    func testWhoWasThereReadsPickedContactsToo() async {
        func found(_ access: ContactPermission) async -> [String] {
            let source = ContactSource(
                status: { access },
                request: { XCTFail("never asks"); return false },
                fetch: { [DeviceContact(id: "c1", name: "Jenna Park", phone: "(555) 201-0011",
                                        allPhones: ["(555) 201-0011"])] })
            let book = await WhoContactBook(source: source, match: { _ in [] }, owner: { nil })
            await book.load()
            return await book.index.contacts.map(\.name)
        }
        let granted = await found(.granted), limited = await found(.limited)
        let denied = await found(.denied), notAsked = await found(.notDetermined)
        XCTAssertEqual(granted, ["Jenna Park"])
        XCTAssertEqual(limited, ["Jenna Park"])
        XCTAssertEqual(denied, [])
        XCTAssertEqual(notAsked, [])
    }

    private func showsNoMatch(_ query: String, hasResults: Bool = false, loading: Bool = false,
                              failed: Bool = false) -> Bool {
        FindFriendsView.showsNoMatch(query: query, hasResults: hasResults, loading: loading, failed: failed)
    }

    func testNoMatchShowsOnlyAfterARealSearch() {
        XCTAssertTrue(showsNoMatch("maya"))
        XCTAssertFalse(showsNoMatch("m"), "one letter isn't searched")
        XCTAssertFalse(showsNoMatch(" m "), "nor one letter with spaces")
        XCTAssertFalse(showsNoMatch("maya", loading: true))
        XCTAssertFalse(showsNoMatch("maya", failed: true), "the error already says why")
        XCTAssertFalse(showsNoMatch("maya", hasResults: true))
        XCTAssertEqual(FindFriendsView.noMatchText(" maya "), "No one on Lore matches \"maya\". Check the spelling.")
    }

    func testNobodyFoundSaysWhatWasChecked() {
        let all = FindFriendsView.nobodyText(.granted), some = FindFriendsView.nobodyText(.limited)
        XCTAssertEqual(all, "None of your contacts are on Lore yet. Invite a few below.")
        XCTAssertTrue(some.contains("contacts you picked"), some)
    }
}
