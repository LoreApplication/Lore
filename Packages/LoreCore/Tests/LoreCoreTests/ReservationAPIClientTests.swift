import XCTest
import LoreCore

/// The official-API boundary (docs/universe/reservations.md, section 9): in this phase every site's
/// client is a stub that is not connected, and the fake plays a script and logs what it was asked.
final class ReservationAPIClientTests: XCTestCase {
    private let sites: [ReservationProvider] = [.resy, .openTable, .sevenRooms, .tock]
    private let booking = ReservationBooking(venueSlug: "carbone", startsAt: ReservationSeed.at(14, 20), partySize: 4, name: "Sam",
                                             note: "A booth, if there is one.")
    private let day = DateComponents(year: 2027, month: 1, day: 14)

    private func assertThrows(_ expected: ReservationAPIError, _ what: String, file: StaticString = #filePath, line: UInt = #line,
                              _ call: () async throws -> Void) async {
        do {
            try await call()
            XCTFail("\(what) didn't throw", file: file, line: line)
        } catch let error as ReservationAPIError {
            XCTAssertEqual(error, expected, what, file: file, line: line)
        } catch {
            XCTFail("\(what) threw \(error)", file: file, line: line)
        }
    }

    // MARK: The stubs

    func testEverySitesStubIsNotConnectedAndEveryCallSaysSo() async throws {
        let stubs: [any ReservationAPIClient] = [ResyAPIClient(), OpenTableAPIClient(), SevenRoomsAPIClient(), TockAPIClient()]
        XCTAssertEqual(stubs.map(\.provider), sites)
        for stub in stubs {
            let name = stub.provider.name
            let expected = ReservationAPIError.notConnected(stub.provider)
            XCTAssertFalse(stub.isConnected, name)
            await assertThrows(expected, "\(name) lookUp") { _ = try await stub.lookUp(confirmation: "RESY-7H2K9Q", lastName: "Rivera") }
            await assertThrows(expected, "\(name) lookUp, no name") { _ = try await stub.lookUp(confirmation: "", lastName: nil) }
            await assertThrows(expected, "\(name) availability") { _ = try await stub.availability(venueSlug: "carbone", day: day, partySize: 4) }
            await assertThrows(expected, "\(name) book") { _ = try await stub.book(booking) }
            await assertThrows(expected, "\(name) change") { _ = try await stub.change(confirmation: "RESY-7H2K9Q", to: booking) }
            await assertThrows(expected, "\(name) cancel") { try await stub.cancel(confirmation: "RESY-7H2K9Q") }
        }
    }

    func testTheClientForASiteIsItsStub() {
        XCTAssertTrue(ReservationAPIClients.client(for: .resy) is ResyAPIClient)
        XCTAssertTrue(ReservationAPIClients.client(for: .openTable) is OpenTableAPIClient)
        XCTAssertTrue(ReservationAPIClients.client(for: .sevenRooms) is SevenRoomsAPIClient)
        XCTAssertTrue(ReservationAPIClients.client(for: .tock) is TockAPIClient)
        for provider in ReservationProvider.allCases {
            let client = ReservationAPIClients.client(for: provider)
            XCTAssertEqual(client?.provider, provider == .lore ? nil : provider, provider.rawValue)
            // Nothing is connected in this phase, so the change page always says to change it on the site first.
            XCTAssertFalse(ReservationAPIClients.isConnected(provider), provider.rawValue)
        }
        XCTAssertNil(ReservationAPIClients.client(for: .lore), "Lore's own tables go through the request store, not a site's API")
    }

    func testEachSitesErrorIsItsOwn() {
        XCTAssertNotEqual(ReservationAPIError.notConnected(.resy), .notConnected(.tock))
        XCTAssertNotEqual(ReservationAPIError.notConnected(.resy), .notFound)
        XCTAssertEqual(ReservationAPIError.rateLimited, .rateLimited)
    }

    func testABookingAndASlotKeepWhatTheyAreGiven() {
        XCTAssertEqual(booking.venueSlug, "carbone")
        XCTAssertEqual(booking.partySize, 4)
        XCTAssertEqual(booking.note, "A booth, if there is one.")
        XCTAssertNil(ReservationBooking(venueSlug: "dante", startsAt: ReservationSeed.at(16, 21, 15), partySize: 6, name: "Noah").note)
        let slot = ReservationSlot(startsAt: ReservationSeed.at(14, 20), partySize: 4, experience: "Dining Room")
        XCTAssertEqual(slot, ReservationSlot(startsAt: ReservationSeed.at(14, 20), partySize: 4, experience: "Dining Room"))
        XCTAssertNotEqual(slot, ReservationSlot(startsAt: ReservationSeed.at(14, 20), partySize: 4))
    }

    // MARK: The fake

    func testTheFakeReplaysItsScriptInOrderAndLogsEveryCall() async throws {
        let fake = FakeReservationAPIClient(provider: .resy)
        XCTAssertEqual(fake.provider, .resy)
        XCTAssertTrue(fake.isConnected)

        var moved = ReservationSeed.parsedResy
        moved.kind = .changed
        moved.time = DateComponents(hour: 20, minute: 30)
        let slots = [ReservationSlot(startsAt: ReservationSeed.at(14, 20), partySize: 4, experience: "Dining Room"),
                     ReservationSlot(startsAt: ReservationSeed.at(14, 20, 30), partySize: 4)]
        await fake.answer(ReservationSeed.parsedResy)
        await fake.answer(slots: slots)
        await fake.answer(ReservationSeed.parsedResy)
        await fake.answer(moved)
        await fake.answerCancel()
        let waiting = await fake.unanswered
        XCTAssertEqual(waiting, 5)

        let found = try await fake.lookUp(confirmation: "RESY-7H2K9Q", lastName: "Rivera")
        XCTAssertEqual(found, ReservationSeed.parsedResy)
        let open = try await fake.availability(venueSlug: "carbone", day: day, partySize: 4)
        XCTAssertEqual(open, slots)
        let booked = try await fake.book(booking)
        XCTAssertEqual(booked, ReservationSeed.parsedResy)
        var later = booking
        later.startsAt = ReservationSeed.at(14, 20, 30)
        let changed = try await fake.change(confirmation: "RESY-7H2K9Q", to: later)
        XCTAssertEqual(changed, moved)
        try await fake.cancel(confirmation: "RESY-7H2K9Q")

        let calls = await fake.calls
        XCTAssertEqual(calls, [
            .lookUp(confirmation: "RESY-7H2K9Q", lastName: "Rivera"),
            .availability(venueSlug: "carbone", day: day, partySize: 4),
            .book(booking),
            .change(confirmation: "RESY-7H2K9Q", to: later),
            .cancel(confirmation: "RESY-7H2K9Q"),
        ])
        let left = await fake.unanswered
        XCTAssertEqual(left, 0)
    }

    func testTheFakeThrowsWhatItIsToldToAndWhenItsScriptRunsOut() async throws {
        let fake = FakeReservationAPIClient(provider: .openTable)
        // Nothing scripted: the site is there and has no answer.
        await assertThrows(.unavailable, "lookUp") { _ = try await fake.lookUp(confirmation: "1", lastName: nil) }
        await assertThrows(.unavailable, "availability") { _ = try await fake.availability(venueSlug: "x", day: self.day, partySize: 2) }
        await assertThrows(.unavailable, "book") { _ = try await fake.book(self.booking) }
        await assertThrows(.unavailable, "change") { _ = try await fake.change(confirmation: "1", to: self.booking) }
        await assertThrows(.unavailable, "cancel") { try await fake.cancel(confirmation: "1") }

        // Scripted failures come out in order, each once, and the answer behind them still comes.
        await fake.failReservation(.notFound)
        await fake.failReservation(.rateLimited)
        await fake.answer(ReservationSeed.parsedResy)
        await fake.failAvailability(.unauthorized)
        await fake.answer(slots: [])
        await fake.answerCancel(failing: .notFound)
        await fake.answerCancel()
        await assertThrows(.notFound, "first lookUp") { _ = try await fake.lookUp(confirmation: "2", lastName: nil) }
        await assertThrows(.rateLimited, "book") { _ = try await fake.book(self.booking) }
        let third = try await fake.change(confirmation: "2", to: booking)
        XCTAssertEqual(third, ReservationSeed.parsedResy)
        await assertThrows(.unauthorized, "availability") { _ = try await fake.availability(venueSlug: "x", day: self.day, partySize: 2) }
        let none = try await fake.availability(venueSlug: "x", day: day, partySize: 2)
        XCTAssertEqual(none, [], "no tables is an answer, not an error")
        await assertThrows(.notFound, "cancel") { try await fake.cancel(confirmation: "2") }
        try await fake.cancel(confirmation: "2")

        let calls = await fake.calls
        XCTAssertEqual(calls.count, 12, "a call that throws is logged too")
        XCTAssertEqual(calls.first, .lookUp(confirmation: "1", lastName: nil))
        XCTAssertEqual(calls.last, .cancel(confirmation: "2"))
    }

    func testAFakeThatIsNotConnectedActsAsAStubAndStillLogs() async throws {
        let fake = FakeReservationAPIClient(provider: .tock, isConnected: false)
        XCTAssertFalse(fake.isConnected)
        await fake.answer(ReservationSeed.parsedResy)
        await fake.answer(slots: [])
        await fake.answerCancel()
        let expected = ReservationAPIError.notConnected(.tock)
        await assertThrows(expected, "lookUp") { _ = try await fake.lookUp(confirmation: "TK-1", lastName: nil) }
        await assertThrows(expected, "availability") { _ = try await fake.availability(venueSlug: "atomix", day: self.day, partySize: 2) }
        await assertThrows(expected, "book") { _ = try await fake.book(self.booking) }
        await assertThrows(expected, "change") { _ = try await fake.change(confirmation: "TK-1", to: self.booking) }
        await assertThrows(expected, "cancel") { try await fake.cancel(confirmation: "TK-1") }
        let calls = await fake.calls
        XCTAssertEqual(calls.count, 5)
        let untouched = await fake.unanswered
        XCTAssertEqual(untouched, 3, "a script is never spent on a site that isn't connected")
    }

    /// Code that holds "a site's client" can be handed the fake: it is the same protocol.
    func testTheFakeStandsInWhereverAClientIsAsked() async throws {
        func table(from client: any ReservationAPIClient) async -> String {
            guard client.isConnected else { return "Change it on \(client.provider.name) first" }
            return (try? await client.lookUp(confirmation: "SR-48213", lastName: nil))?.venue?.name ?? "nothing"
        }
        let fake = FakeReservationAPIClient(provider: .sevenRooms)
        await fake.answer(ParsedReservation(provider: .sevenRooms, venue: ReservationSeed.dante))
        let viaFake = await table(from: fake)
        XCTAssertEqual(viaFake, "Dante")
        let viaStub = await table(from: SevenRoomsAPIClient())
        XCTAssertEqual(viaStub, "Change it on SevenRooms first")
    }
}
