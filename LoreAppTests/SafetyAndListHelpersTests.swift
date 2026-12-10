import XCTest
@testable import LoreApp

/// Pure helpers behind report/block, delete account, contact matching, error
/// scrubbing and the want-to-try list.
final class SafetyAndListHelpersTests: XCTestCase {

    // MARK: Report / block

    func testReportReasonsMatchTheDatabaseCheck() {
        // reports_reason_check: reason in ('spam', 'harassment', 'inappropriate', 'other').
        XCTAssertEqual(Set(ReportReason.allCases.map { $0.rawValue }),
                       ["spam", "harassment", "inappropriate", "other"])
        for reason in ReportReason.allCases {
            XCTAssertFalse(reason.label.isEmpty)
            XCTAssertEqual(reason.id, reason.rawValue)
        }
    }

    func testReportTargetNamesTheAccountBehindIt() {
        let night = ReportTarget.night(id: "n", ownerId: "owner", ownerName: "maya")
        let comment = ReportTarget.comment(id: "c", authorId: "author", authorName: "sam")
        let user = ReportTarget.user(id: "someone", name: "")
        XCTAssertEqual(night.userId, "owner")
        XCTAssertEqual(comment.userId, "author")
        XCTAssertEqual(user.userId, "someone")
        XCTAssertEqual(night.handle, "@maya")
        XCTAssertEqual(comment.handle, "@sam")
        XCTAssertEqual(user.handle, "this account")
        XCTAssertEqual(night.reportLabel, "Report night")
        XCTAssertEqual(comment.reportLabel, "Report comment")
        XCTAssertEqual(user.reportLabel, "Report account")
    }

    /// Ids that aren't uuids (sample cards) never offer report or block, whoever is signed in.
    func testSampleContentIsNeverActionable() {
        XCTAssertFalse(ReportTarget.night(id: "f1", ownerId: "owner", ownerName: "maya").isActionable)
        XCTAssertFalse(ReportTarget.user(id: "not-a-uuid", name: "x").isActionable)
    }

    func testReportNoteClamp() {
        // reports_note_check: char_length(note) <= 1000.
        XCTAssertEqual(SupabaseAPI.reportNoteMaxLength, 1000)
        XCTAssertEqual(SupabaseAPI.clampedReportNote("  spam link \n"), "spam link")
        let long = String(repeating: "é", count: 1200)
        XCTAssertEqual(SupabaseAPI.clampedReportNote(long).unicodeScalars.count, 1000)
    }

    // MARK: Delete account

    func testDeleteConfirmationIgnoresCaseSpacesAndAt() {
        XCTAssertTrue(DeleteAccountView.matches(typed: "maya", word: "maya"))
        XCTAssertTrue(DeleteAccountView.matches(typed: "  @Maya \n", word: "maya"))
        XCTAssertTrue(DeleteAccountView.matches(typed: "DELETE", word: "delete"))
    }

    func testDeleteConfirmationRejectsNearMisses() {
        XCTAssertFalse(DeleteAccountView.matches(typed: "", word: "maya"))
        XCTAssertFalse(DeleteAccountView.matches(typed: "@", word: "maya"))
        XCTAssertFalse(DeleteAccountView.matches(typed: "may", word: "maya"))
        XCTAssertFalse(DeleteAccountView.matches(typed: "mayaa", word: "maya"))
        XCTAssertFalse(DeleteAccountView.matches(typed: "@@maya", word: "maya"))
        XCTAssertFalse(DeleteAccountView.matches(typed: "ma ya", word: "maya"))
    }

    // MARK: Contacts

    func testPhoneVariantsCoverUSFormats() {
        let variants = Set(ContactSync.normalizeVariants("(415) 555-0123"))
        XCTAssertEqual(variants, ["4155550123", "+14155550123", "14155550123"])
        let e164 = Set(ContactSync.normalizeVariants("+1 415 555 0123"))
        XCTAssertTrue(e164.contains("+14155550123"))
        XCTAssertTrue(e164.contains("4155550123"))
        // The same person typed two ways shares at least one variant.
        XCTAssertFalse(variants.isDisjoint(with: e164))
    }

    func testShortNumbersAreNotMatched() {
        XCTAssertTrue(ContactSync.normalizeVariants("911").isEmpty)
        XCTAssertTrue(ContactSync.normalizeVariants("555-012").isEmpty)
        XCTAssertEqual(ContactSync.normalizeVariants("555-0123"), ["5550123"])
    }

    func testInviteListDropsPeopleAlreadyOnLore() {
        let onLore = DeviceContact(id: "1", name: "Maya", phone: "(415) 555-0123",
                                   allPhones: ["(415) 555-0123"])
        let notYet = DeviceContact(id: "2", name: "Sam", phone: "415-555-0199",
                                   allPhones: ["415-555-0199"])
        let left = ContactSync.contacts([onLore, notYet], notMatching: ["+14155550123"])
        XCTAssertEqual(left.map { $0.id }, ["2"])
        XCTAssertEqual(ContactSync.contacts([onLore, notYet], notMatching: []).count, 2)
    }

    // MARK: Error scrubbing

    func testScrubRemovesPersonalDetails() {
        let raw = """
        user maya@example.com id 5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01 phone +1 (415) 555-0123
        Bearer abcdefghijklmnopqrstuvwxyz012345
        """
        let out = ErrorReporter.scrub(raw, limit: 500)
        XCTAssertFalse(out.contains("maya@example.com"))
        XCTAssertFalse(out.contains("5f0e8c2a"))
        XCTAssertFalse(out.contains("555-0123"))
        XCTAssertFalse(out.contains("abcdefghijklmnop"))
        XCTAssertTrue(out.contains("<email>"))
        XCTAssertTrue(out.contains("<uuid>"))
        XCTAssertTrue(out.contains("<number>"))
        XCTAssertTrue(out.contains("Bearer <token>"))
        XCTAssertFalse(out.contains("\n"), "line breaks are flattened")
    }

    func testScrubRemovesJWTs() {
        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"
        XCTAssertEqual(ErrorReporter.scrub("token=\(jwt)", limit: 500), "token=<token>")
    }

    func testScrubCapsLength() {
        let out = ErrorReporter.scrub(String(repeating: "x", count: 50), limit: 10)
        XCTAssertEqual(out, String(repeating: "x", count: 9) + "…")
        XCTAssertEqual(ErrorReporter.scrub("short", limit: 10), "short")
    }

    // MARK: Want to try

    private func row(_ id: String, _ name: String, _ created: String, done: Bool = false) -> SBWantToTry {
        SBWantToTry(id: id, userId: "u", placeName: name, placeId: nil, lat: nil, lng: nil, note: nil,
                    sourceNightId: nil, createdAt: created, doneAt: done ? created : nil)
    }

    @MainActor
    func testWantToTrySortsNewestFirstOrByName() {
        let rows = [
            row("1", "trick dog", "2026-12-01T10:00:00Z"),
            row("2", "Alley Cat", "2026-12-03T10:00:00.123Z"),
            row("3", "Bar 10", "2026-12-02T10:00:00Z"),
            row("4", "Bar 9", "2026-12-02T09:00:00Z")
        ]
        XCTAssertEqual(WantToTryModel.sorted(rows, by: .added).map { $0.id }, ["2", "3", "4", "1"])
        // Name order ignores case and sorts numbers the way people read them.
        XCTAssertEqual(WantToTryModel.sorted(rows, by: .name).map { $0.id }, ["2", "4", "3", "1"])
    }

    @MainActor
    func testWantToTryTiesAreStable() {
        let rows = [
            row("b", "Same", "2026-12-01T10:00:00Z"),
            row("a", "Same", "2026-12-01T10:00:00Z")
        ]
        XCTAssertEqual(WantToTryModel.sorted(rows, by: .added).map { $0.id }, ["a", "b"])
        XCTAssertEqual(WantToTryModel.sorted(rows, by: .name).map { $0.id }, ["a", "b"])
    }

    func testWantToTryNameMatchingKey() {
        XCTAssertEqual(normalizedPlaceName("  Trick   Dog "), "trick dog")
        XCTAssertEqual(normalizedPlaceName("TRICK\tDOG"), "trick dog")
        XCTAssertEqual(normalizedPlaceName(""), "")
    }

    func testSavingANightSendsItsIdUnderItsTitle() {
        var post = FeedPost(id: "5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01", who: "w", initials: "W",
                            when: "", title: "Tacos, then the rooftop", person: "p", score: 0,
                            stops: [], rankContext: "", comments: 0)
        post.nightId = post.id
        let draft = WantToTryDraft.night(post)
        XCTAssertEqual(draft.sourceNightId, post.nightId)
        XCTAssertEqual(draft.placeName, post.title)

        post.nightId = nil
        XCTAssertNil(WantToTryDraft.night(post).sourceNightId, "no night id, nothing to send")
    }
}
