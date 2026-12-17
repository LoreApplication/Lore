import Foundation

/// Lets only the newest of several overlapping requests land. Each `begin` hands back a ticket;
/// when its answer comes back, the caller applies it only if `isCurrent(ticket)`. A slower,
/// older answer is dropped instead of landing on top of the newer one.
///
/// Nights' Share uses this: tap Share on one night, then on another while the first is still
/// loading its photos, and the editor opens with the night tapped last, never a mix of the
/// two (one night's photos saved to the other night's id).
public struct LatestRequest<ID: Equatable> {
    public struct Ticket: Equatable {
        fileprivate let serial: Int
        public let id: ID
    }

    public private(set) var current: Ticket? = nil
    private var serial = 0

    public init() {}

    /// Starts a request for `id`. Every ticket handed out before this one is now stale.
    public mutating func begin(_ id: ID) -> Ticket {
        serial += 1
        let ticket = Ticket(serial: serial, id: id)
        current = ticket
        return ticket
    }

    /// True while `ticket` is the newest request and hasn't finished.
    public func isCurrent(_ ticket: Ticket) -> Bool { current == ticket }

    /// Ends `ticket`'s request. A stale ticket changes nothing.
    public mutating func finish(_ ticket: Ticket) {
        if current == ticket { current = nil }
    }
}
