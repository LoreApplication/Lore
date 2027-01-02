import Foundation

// Lore-native requests (docs/universe/reservations.md, section 12): asking a partner bar for a table,
// and the bar's answer. Part 1 fixes the model and the store's signatures. The transition rules
// (`ReservationRequestRules.apply`, expiry, the confirmed reservation), `ReservationRequestProblem`,
// the in-memory store and the desk row's builder are Part 5. The bar's side is made up in this phase.

// MARK: - Partner bars and set times

/// A bar that can be asked for a table from Lore.
public struct ReservablePartner: Identifiable, Equatable, Codable, Sendable {
    /// `venues.id` when the schema ships.
    public let id: String
    public var name: String
    public var area: String?
    public var latitude: Double?
    public var longitude: Double?
    public var takesRequests: Bool
    /// Minutes of the day, for the time picker. A bar that closes after midnight closes past 1,440:
    /// 2 AM is 1,560.
    public var opensAt: Int
    public var closesAt: Int
    public var largestParty: Int

    public init(id: String, name: String, area: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                takesRequests: Bool, opensAt: Int, closesAt: Int, largestParty: Int) {
        self.id = id
        self.name = name
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
        self.takesRequests = takesRequests
        self.opensAt = opensAt
        self.closesAt = closesAt
        self.largestParty = largestParty
    }
}

/// A set time at a partner bar, such as a bar crawl's stop. The crawl feature owns crawls; this is all
/// reservations needs to know about one.
public struct ReservableSlot: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var partnerId: String
    /// "West Village crawl, stop 2".
    public var label: String
    public var startsAt: Date
    public var endsAt: Date
    public var largestParty: Int?

    public init(id: String, partnerId: String, label: String, startsAt: Date, endsAt: Date, largestParty: Int? = nil) {
        self.id = id
        self.partnerId = partnerId
        self.label = label
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.largestParty = largestParty
    }
}

/// Where set times come from. The bar-crawl branch conforms to this when both exist; reservations
/// never imports a crawl type.
public protocol ReservableSlotSource: Sendable {
    func slots(partnerId: String, on day: Date) async -> [ReservableSlot]
}

// MARK: - A request

public enum ReservationRequestStatus: String, Codable, CaseIterable, Sendable {
    case requested, confirmed, alternateOffered, cantDo, withdrawn, cancelledByVenue, expired

    /// Nothing more can happen to it: a new ask is a new request.
    public var isClosed: Bool {
        switch self {
        case .requested, .confirmed, .alternateOffered: return false
        case .cantDo, .withdrawn, .cancelledByVenue, .expired: return true
        }
    }
}

/// One step in a request's history: what it became, when, and whose step it was.
public struct ReservationRequestEvent: Equatable, Codable, Sendable {
    public var status: ReservationRequestStatus
    public var side: ReservationRequestRules.Side
    public var at: Date
    /// The request's revision after this step.
    public var revision: Int
    /// The time asked for or offered at this step, when the step was about a time.
    public var time: Date?
    public var partySize: Int?

    public init(status: ReservationRequestStatus, side: ReservationRequestRules.Side, at: Date, revision: Int,
                time: Date? = nil, partySize: Int? = nil) {
        self.status = status
        self.side = side
        self.at = at
        self.revision = revision
        self.time = time
        self.partySize = partySize
    }
}

public struct ReservationRequest: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var partnerId: String
    public var slotId: String?
    public var planId: String?
    public var requestedBy: String
    /// All the bar learns about who (decision D2).
    public var firstName: String
    public var partySize: Int
    public var requestedFor: Date
    /// The bar's other time.
    public var offered: Date?
    public var note: String?
    public var venueNote: String?
    public var status: ReservationRequestStatus
    public var history: [ReservationRequestEvent]
    public var revision: Int
    public var expiresAt: Date

    public init(id: String, partnerId: String, slotId: String? = nil, planId: String? = nil, requestedBy: String,
                firstName: String, partySize: Int, requestedFor: Date, offered: Date? = nil, note: String? = nil,
                venueNote: String? = nil, status: ReservationRequestStatus = .requested,
                history: [ReservationRequestEvent] = [], revision: Int = 1, expiresAt: Date) {
        self.id = id
        self.partnerId = partnerId
        self.slotId = slotId
        self.planId = planId
        self.requestedBy = requestedBy
        self.firstName = firstName
        self.partySize = partySize
        self.requestedFor = requestedFor
        self.offered = offered
        self.note = note
        self.venueNote = venueNote
        self.status = status
        self.history = history
        self.revision = revision
        self.expiresAt = expiresAt
    }
}

public enum ReservationRequestAction: Equatable, Sendable {
    // The guest
    case request, acceptOffer, turnDownOffer, withdraw, askToChange(time: Date?, partySize: Int?)
    // The bar
    case confirm, offer(time: Date, note: String?), cantDo(note: String?), cancel(note: String?)
    // The clock
    case expire
}

/// The one place that says what may follow what. Part 1 has only who can act; Part 5 adds
/// `apply(_:to:by:at:)`, `expiry(requestedAt:requestedFor:)` and `reservation(from:partner:bookerName:)`.
public enum ReservationRequestRules {
    public enum Side: String, Codable, Sendable { case guest, venue, clock }
}

// MARK: - The bar's side

/// What the bar gets about one request, and all it gets (decision D2): a first name, a party size, a
/// time, a note, a slot's label and a status. No user id, no plan id and nobody else's name. `id` is the
/// request's own id, so an answer can say which request it answers. Part 5 builds it from a request and
/// tests that nothing else is in it.
public struct PartnerDeskRow: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var firstName: String
    public var partySize: Int
    public var time: Date
    public var note: String?
    public var slotLabel: String?
    public var status: ReservationRequestStatus

    public init(id: String, firstName: String, partySize: Int, time: Date, note: String? = nil,
                slotLabel: String? = nil, status: ReservationRequestStatus) {
        self.id = id
        self.firstName = firstName
        self.partySize = partySize
        self.time = time
        self.note = note
        self.slotLabel = slotLabel
        self.status = status
    }
}

// MARK: - The boundary

/// Where requests are kept and answered. Guest and bar act on the same store, and `changes()` is what
/// makes a status live: the guest's page and every group member's plan page redraw when the bar
/// answers. `InMemoryReservationRequestStore` (Part 5) is the only implementation in this phase.
public protocol ReservationRequestStore: Sendable {
    func partners() async -> [ReservablePartner]
    func requests(for userId: String) async throws -> [ReservationRequest]
    func request(onPlan planId: String) async throws -> ReservationRequest?
    /// One step. A new request is `.request` with its `draft` and no id; every other action names the
    /// request it acts on.
    func send(_ action: ReservationRequestAction, on requestId: String?, draft: ReservationRequest?,
              by side: ReservationRequestRules.Side, at now: Date) async throws -> ReservationRequest
    /// The bar's inbox: only what a bar may see (decision D2).
    func desk(partnerId: String) async -> [PartnerDeskRow]
    func changes() -> AsyncStream<ReservationRequest>
}
