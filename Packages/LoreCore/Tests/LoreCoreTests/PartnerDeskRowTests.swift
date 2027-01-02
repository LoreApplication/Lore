import XCTest
@testable import LoreCore

/// Decision D2 of docs/universe/reservations.md: a bar gets a first name, a party size, a time, a note,
/// a slot's label and a status, and nothing else. The row is built from a whole request, so these tests
/// encode it and list its keys: anything that was ever added to `PartnerDeskRow` would show up here.
final class PartnerDeskRowTests: XCTestCase {
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }

    /// All a bar may be handed. `id` is the request's own id, so an answer can say what it answers.
    static let allowed: Set<String> = ["id", "firstName", "partySize", "time", "note", "slotLabel", "status"]

    /// A request with something distinctive in every field a bar must never get.
    private func request(_ status: ReservationRequestStatus = .requested) -> ReservationRequest {
        var request = ReservationSeed.request(status, viewer: "user-9f3c2a71")
        request.planId = "plan-77aa01"
        request.slotId = ReservationSeed.crawlSlot.id
        return request
    }

    private func keys(_ row: PartnerDeskRow) throws -> Set<String> {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(row))
        return Set(try XCTUnwrap(object as? [String: Any]).keys)
    }

    func testTheRowHasExactlyTheAllowedFields() throws {
        let row = PartnerDeskRow(request(), slotLabel: "West Village crawl, stop 2")
        XCTAssertEqual(try keys(row), Self.allowed)
        XCTAssertEqual(Set(Mirror(reflecting: row).children.compactMap(\.label)), Self.allowed,
                       "a new stored field on the row is a new thing a bar is told: decision D2 has to change first")
        // With no note and no set time, it is the same list less those two.
        var bare = request()
        bare.note = nil
        XCTAssertEqual(try keys(PartnerDeskRow(bare)), Self.allowed.subtracting(["note", "slotLabel"]))
    }

    func testTheRowIsBuiltFromTheRequestAndLeavesTheRestBehind() throws {
        for status in ReservationRequestStatus.allCases {
            let request = request(status)
            let row = PartnerDeskRow(request, slotLabel: "West Village crawl, stop 2")
            XCTAssertEqual(row.id, request.id)
            XCTAssertEqual(row.firstName, "Ben")
            XCTAssertEqual(row.partySize, 6)
            XCTAssertEqual(row.note, "A birthday, nothing fancy.")
            XCTAssertEqual(row.slotLabel, "West Village crawl, stop 2")
            XCTAssertEqual(row.status, status)
            XCTAssertEqual(row.time, status == .alternateOffered ? at(14, 22, 45) : at(14, 22, 30), "\(status)")

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let text = String(decoding: try encoder.encode(row), as: UTF8.self)
            // Who asked, and on what plan, never leave the request.
            XCTAssertFalse(text.contains("user-9f3c2a71"), "\(status): \(text)")
            XCTAssertFalse(text.contains("plan-77aa01"), "\(status): \(text)")
            XCTAssertFalse(text.contains(ReservationSeed.crawlSlot.id), "\(status): the set time's label, not its id")
            // Nor anybody else on the plan, nor what the bar itself said, nor the history.
            for name in [ReservationSeed.jo, ReservationSeed.leo, ReservationSeed.sam] {
                XCTAssertFalse(text.contains("\"\(name)\""), "\(status): \(text)")
            }
            for word in ["requestedBy", "planId", "history", "revision", "expiresAt", "venueNote", "partnerId", "confirmed_for"] {
                XCTAssertFalse(text.contains(word), "\(status): \(word) in \(text)")
            }
        }
    }

    func testAnEmptyNoteIsNoNote() {
        var request = request()
        request.note = "   "
        XCTAssertNil(PartnerDeskRow(request).note)
        XCTAssertNil(PartnerDeskRow(request).slotLabel)
    }

    func testTheRowRoundTrips() throws {
        let row = PartnerDeskRow(request(.alternateOffered), slotLabel: "West Village crawl, stop 2")
        XCTAssertEqual(try JSONDecoder().decode(PartnerDeskRow.self, from: JSONEncoder().encode(row)), row)
    }

    /// The store's desk is rows and nothing else, whatever the requests behind it hold.
    func testTheStoresDeskIsOnlyRows() async throws {
        let store = ReservationSeed.requestStore(ReservationRequestStatus.allCases.enumerated().map { index, status in
            var request = self.request(status)
            request = ReservationRequest(id: "r\(index)", partnerId: request.partnerId, slotId: request.slotId, planId: request.planId,
                                         requestedBy: request.requestedBy, firstName: request.firstName, partySize: request.partySize,
                                         requestedFor: request.requestedFor, offered: request.offered, note: request.note,
                                         venueNote: request.venueNote, status: request.status, history: request.history,
                                         revision: request.revision, expiresAt: request.expiresAt)
            return request
        })
        let desk = await store.desk(partnerId: ReservationSeed.juniperRoom.id)
        XCTAssertEqual(desk.count, 7)
        XCTAssertEqual(Set(desk.map(\.status)), Set(ReservationRequestStatus.allCases))
        for row in desk {
            XCTAssertTrue(try keys(row).isSubset(of: Self.allowed))
            XCTAssertEqual(row.slotLabel, ReservationSeed.crawlSlot.label)
        }
        let text = String(decoding: try JSONEncoder().encode(desk), as: UTF8.self)
        XCTAssertFalse(text.contains("user-9f3c2a71"))
        XCTAssertFalse(text.contains("plan-77aa01"))
    }

    /// The words a bar reads are about the request, never about the person.
    func testTheDesksWords() {
        XCTAssertEqual(ReservationRequestStatus.allCases.map(ReservationCopy.deskStatus),
                       ["New", "Confirmed", "Offered another time", "Couldn't do it", "Taken back by the guest",
                        "Cancelled by you", "Lapsed"])
        XCTAssertEqual(Set(ReservationRequestStatus.allCases.map(ReservationCopy.deskStatus)).count, 7)
        XCTAssertTrue(ReservationCopy.deskSees.contains("never tells you who else is coming"))
        for word in ["first name", "the time", "how many", "a note"] {
            XCTAssertTrue(ReservationCopy.deskSees.contains(word), word)
        }
    }
}
