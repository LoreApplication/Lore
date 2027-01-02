import Foundation

// Official API adapters (docs/universe/reservations.md, section 9). None of the four sites offers an
// open API for this: each needs a partnership. The boundary is defined now, so a partnership is an
// adapter and not a redesign. In this phase every site's client is a stub that is not connected, and
// nothing here talks to a network.

// MARK: - What goes over the boundary

/// One time a venue can take a party.
public struct ReservationSlot: Equatable, Sendable {
    public var startsAt: Date
    public var partySize: Int
    /// "Dining Room", "Chef's Counter".
    public var experience: String?

    public init(startsAt: Date, partySize: Int, experience: String? = nil) {
        self.startsAt = startsAt
        self.partySize = partySize
        self.experience = experience
    }
}

/// A table to ask a site for.
public struct ReservationBooking: Equatable, Sendable {
    /// "carbone", as the site's links write the venue.
    public var venueSlug: String
    public var startsAt: Date
    public var partySize: Int
    /// The name the table is under.
    public var name: String
    public var note: String?

    public init(venueSlug: String, startsAt: Date, partySize: Int, name: String, note: String? = nil) {
        self.venueSlug = venueSlug
        self.startsAt = startsAt
        self.partySize = partySize
        self.name = name
        self.note = note
    }
}

public enum ReservationAPIError: Error, Equatable, Sendable {
    /// No partnership yet.
    case notConnected(ReservationProvider)
    case notFound, unauthorized, rateLimited, unavailable
}

/// A site's official API. The rest of the feature asks `isConnected` first, and when it is false (always,
/// in this phase) says "Change it on Resy first, then tell Lore" instead of calling anything.
public protocol ReservationAPIClient: Sendable {
    var provider: ReservationProvider { get }
    var isConnected: Bool { get }
    func lookUp(confirmation: String, lastName: String?) async throws -> ParsedReservation
    func availability(venueSlug: String, day: DateComponents, partySize: Int) async throws -> [ReservationSlot]
    func book(_ booking: ReservationBooking) async throws -> ParsedReservation
    func change(confirmation: String, to booking: ReservationBooking) async throws -> ParsedReservation
    func cancel(confirmation: String) async throws
}

// MARK: - The four sites, not connected

/// Resy's API. A stub: there is no partnership, so it is not connected and every call throws.
///
/// Open item to confirm: Resy is understood to have no public booking API. Access is by agreement with
/// Resy (American Express), with an API key issued to the partner and each diner signing in to their
/// own Resy account before anything is booked or changed for them.
public struct ResyAPIClient: ReservationAPIClient {
    public init() {}
    public var provider: ReservationProvider { .resy }
    public var isConnected: Bool { false }
    public func lookUp(confirmation: String, lastName: String?) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func availability(venueSlug: String, day: DateComponents, partySize: Int) async throws -> [ReservationSlot] { throw ReservationAPIError.notConnected(provider) }
    public func book(_ booking: ReservationBooking) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func change(confirmation: String, to booking: ReservationBooking) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func cancel(confirmation: String) async throws { throw ReservationAPIError.notConnected(provider) }
}

/// OpenTable's API. A stub: there is no partnership, so it is not connected and every call throws.
///
/// Open item to confirm: OpenTable is understood to run an affiliate and booking partner programme that
/// is applied for. An approved partner gets a client id and secret (OAuth), a sandbox first, and a
/// review of how bookings are shown before production access.
public struct OpenTableAPIClient: ReservationAPIClient {
    public init() {}
    public var provider: ReservationProvider { .openTable }
    public var isConnected: Bool { false }
    public func lookUp(confirmation: String, lastName: String?) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func availability(venueSlug: String, day: DateComponents, partySize: Int) async throws -> [ReservationSlot] { throw ReservationAPIError.notConnected(provider) }
    public func book(_ booking: ReservationBooking) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func change(confirmation: String, to booking: ReservationBooking) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func cancel(confirmation: String) async throws { throw ReservationAPIError.notConnected(provider) }
}

/// SevenRooms' API. A stub: there is no partnership, so it is not connected and every call throws.
///
/// Open item to confirm: SevenRooms is understood to give API access to approved partners only, with a
/// client id and secret, and with each venue group turning the integration on for its own venues. So
/// access is per venue, not site-wide.
public struct SevenRoomsAPIClient: ReservationAPIClient {
    public init() {}
    public var provider: ReservationProvider { .sevenRooms }
    public var isConnected: Bool { false }
    public func lookUp(confirmation: String, lastName: String?) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func availability(venueSlug: String, day: DateComponents, partySize: Int) async throws -> [ReservationSlot] { throw ReservationAPIError.notConnected(provider) }
    public func book(_ booking: ReservationBooking) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func change(confirmation: String, to booking: ReservationBooking) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func cancel(confirmation: String) async throws { throw ReservationAPIError.notConnected(provider) }
}

/// Tock's API. A stub: there is no partnership, so it is not connected and every call throws.
///
/// Open item to confirm: Tock is understood to have no public booking API. Integrations are arranged
/// with Tock directly, and because many Tock bookings are prepaid, booking or changing one means taking
/// payment, which Lore does not do (decision D8). A read-only look-up is the likely first step.
public struct TockAPIClient: ReservationAPIClient {
    public init() {}
    public var provider: ReservationProvider { .tock }
    public var isConnected: Bool { false }
    public func lookUp(confirmation: String, lastName: String?) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func availability(venueSlug: String, day: DateComponents, partySize: Int) async throws -> [ReservationSlot] { throw ReservationAPIError.notConnected(provider) }
    public func book(_ booking: ReservationBooking) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func change(confirmation: String, to booking: ReservationBooking) async throws -> ParsedReservation { throw ReservationAPIError.notConnected(provider) }
    public func cancel(confirmation: String) async throws { throw ReservationAPIError.notConnected(provider) }
}

public enum ReservationAPIClients {
    /// The client for a site: a stub for each of the four, in this phase. Nil for Lore, whose own tables
    /// are asked for through `ReservationRequestStore`, not a site's API.
    public static func client(for provider: ReservationProvider) -> (any ReservationAPIClient)? {
        switch provider {
        case .resy: return ResyAPIClient()
        case .openTable: return OpenTableAPIClient()
        case .sevenRooms: return SevenRoomsAPIClient()
        case .tock: return TockAPIClient()
        case .lore: return nil
        }
    }

    /// True when Lore can change a booking on the site itself. False for every site in this phase, so
    /// the change page says to change it on the site first.
    public static func isConnected(_ provider: ReservationProvider) -> Bool {
        client(for: provider)?.isConnected ?? false
    }
}

// MARK: - The fake

/// A site's API played from a script, with a log of every call. In Sources so app tests can use it.
/// Nothing reaches a network.
///
/// Answers are handed out in the order they were scripted: `lookUp`, `book` and `change` share one
/// line of reservations, `availability` has its own, and so does `cancel`. A call with nothing left
/// to answer it throws `.unavailable`. When it is not connected every call throws `.notConnected`,
/// as a stub does, and is still logged.
public actor FakeReservationAPIClient: ReservationAPIClient {
    /// One call, in the order it was made.
    public enum Call: Equatable, Sendable {
        case lookUp(confirmation: String, lastName: String?)
        case availability(venueSlug: String, day: DateComponents, partySize: Int)
        case book(ReservationBooking)
        case change(confirmation: String, to: ReservationBooking)
        case cancel(confirmation: String)
    }

    public nonisolated let provider: ReservationProvider
    public nonisolated let isConnected: Bool
    private var reservations: [Result<ParsedReservation, ReservationAPIError>] = []
    private var slots: [Result<[ReservationSlot], ReservationAPIError>] = []
    private var cancellations: [ReservationAPIError?] = []
    public private(set) var calls: [Call] = []

    public init(provider: ReservationProvider, isConnected: Bool = true) {
        self.provider = provider
        self.isConnected = isConnected
    }

    // MARK: The script

    /// The next answer to `lookUp`, `book` or `change`.
    public func answer(_ reservation: ParsedReservation) { reservations.append(.success(reservation)) }
    /// The next `lookUp`, `book` or `change` fails.
    public func failReservation(_ error: ReservationAPIError) { reservations.append(.failure(error)) }
    /// The next answer to `availability`.
    public func answer(slots answer: [ReservationSlot]) { slots.append(.success(answer)) }
    /// The next `availability` fails.
    public func failAvailability(_ error: ReservationAPIError) { slots.append(.failure(error)) }
    /// The next `cancel` goes through, or fails with `error`.
    public func answerCancel(failing error: ReservationAPIError? = nil) { cancellations.append(error) }

    /// Answers scripted and not yet asked for.
    public var unanswered: Int { reservations.count + slots.count + cancellations.count }

    // MARK: The protocol

    public func lookUp(confirmation: String, lastName: String?) async throws -> ParsedReservation {
        calls.append(.lookUp(confirmation: confirmation, lastName: lastName))
        return try nextReservation()
    }

    public func availability(venueSlug: String, day: DateComponents, partySize: Int) async throws -> [ReservationSlot] {
        calls.append(.availability(venueSlug: venueSlug, day: day, partySize: partySize))
        guard isConnected else { throw ReservationAPIError.notConnected(provider) }
        guard !slots.isEmpty else { throw ReservationAPIError.unavailable }
        return try slots.removeFirst().get()
    }

    public func book(_ booking: ReservationBooking) async throws -> ParsedReservation {
        calls.append(.book(booking))
        return try nextReservation()
    }

    public func change(confirmation: String, to booking: ReservationBooking) async throws -> ParsedReservation {
        calls.append(.change(confirmation: confirmation, to: booking))
        return try nextReservation()
    }

    public func cancel(confirmation: String) async throws {
        calls.append(.cancel(confirmation: confirmation))
        guard isConnected else { throw ReservationAPIError.notConnected(provider) }
        guard !cancellations.isEmpty else { throw ReservationAPIError.unavailable }
        if let error = cancellations.removeFirst() { throw error }
    }

    private func nextReservation() throws -> ParsedReservation {
        guard isConnected else { throw ReservationAPIError.notConnected(provider) }
        guard !reservations.isEmpty else { throw ReservationAPIError.unavailable }
        return try reservations.removeFirst().get()
    }
}
