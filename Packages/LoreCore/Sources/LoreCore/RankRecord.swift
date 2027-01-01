import Foundation

// Saving your rankings sends only what changed. Pure, so it is unit-tested here; the app does the
// requests (`SupabaseAPI.syncRankPositions`).

/// Rank fields for a night that already exists on the server.
public struct NightRankRow: Equatable, Sendable {
    public let id: String
    public let bucket: Bucket
    public let rankIndex: Int
    public let score: Double?

    public init(id: String, bucket: Bucket, rankIndex: Int, score: Double?) {
        self.id = id
        self.bucket = bucket
        self.rankIndex = rankIndex
        self.score = score
    }

    /// Whether sending this would change nothing on a server that has `saved`. A row with no score
    /// doesn't send one. Scores are compared loosely, so a round trip through JSON isn't a change.
    func changesNothing(on saved: NightRankRow) -> Bool {
        guard bucket == saved.bucket, rankIndex == saved.rankIndex else { return false }
        guard let score, score.isFinite else { return true }
        guard let savedScore = saved.score else { return false }
        return abs(score - savedScore) < 0.000_001
    }
}

/// Rank fields for a stop that already exists on the server.
public struct StopRankRow: Equatable, Sendable {
    public let id: String
    public let bucket: Bucket
    public let categoryRank: Int

    public init(id: String, bucket: Bucket, categoryRank: Int) {
        self.id = id
        self.bucket = bucket
        self.categoryRank = categoryRank
    }

    func changesNothing(on saved: StopRankRow) -> Bool {
        bucket == saved.bucket && categoryRank == saved.categoryRank
    }
}

/// The rank values the server is known to have for one account: what it answered when your nights
/// loaded, and every row it has taken since. `begin` gives the rows of a new order that differ.
///
/// A row is skipped only when the server is known to have it. Anything less sends it again:
/// - It is kept in memory only. Each launch fills it from the library the server sends, so a record
///   from an earlier run can't be wrong about what happened since.
/// - After a write that may or may not have landed, the next order goes whole, however many loads
///   come in between.
/// - Another phone can change your rankings. Older than `trustedFor`, it is read from the server
///   again first (`needsRead`), or the whole order goes.
/// - A row that wasn't in the last order (a night still to be saved, one that was deleted) isn't in
///   it, and neither is one whose row another write may have made or changed (`forget`).
public struct RankRecord: Sendable {
    /// How long what the server said is trusted without asking again.
    public static let trustedFor: TimeInterval = 5 * 60

    /// Taken before reading ranks from the server.
    public struct ReadTicket: Sendable {
        fileprivate let changes: Int
        fileprivate let askedAt: Date
    }

    /// One order on its way: the rows to send.
    public struct Send: Sendable {
        public let nights: [NightRankRow]
        public let stops: [StopRankRow]
        fileprivate let id: Int
        fileprivate let isWhole: Bool
        fileprivate let startedAt: Date
    }

    private var owner: String?
    private var nights: [String: NightRankRow] = [:]
    private var stops: [String: StopRankRow] = [:]
    /// When the server last confirmed all of it. Nil: nothing is known, so everything is sent.
    private var confirmedAt: Date?
    /// A write may or may not have landed: only a whole order that goes through settles it.
    private var owesWholeOrder = false
    /// Goes up with every write, so a read that overlapped one is never taken as the newest word.
    private var changes = 0
    private var sends = 0
    private var sending: Int?

    public init() {}

    // MARK: Reading ranks from the server

    /// Nil while an order is on its way: an answer could be from before or after any of its rows.
    public func startRead(now: Date) -> ReadTicket? {
        sending == nil ? ReadTicket(changes: changes, askedAt: now) : nil
    }

    /// What the server has, in full: it replaces the record. Ignored when a write began or ended
    /// while it was out, and while a whole order is owed (a late write could still land after it).
    public mutating func read(nights: [NightRankRow], stops: [StopRankRow], for account: String,
                              ticket: ReadTicket?) {
        guard let ticket, sending == nil, ticket.changes == changes else { return }
        switchTo(account)
        guard !owesWholeOrder else { return }
        self.nights = Self.byId(nights, \.id)
        self.stops = Self.byId(stops, \.id)
        confirmedAt = ticket.askedAt
    }

    /// There is a record for this account, but too old to trust.
    public func needsRead(for account: String, now: Date) -> Bool {
        owner == account.lowercased() && confirmedAt != nil && !isTrusted(now)
    }

    /// A clock set back says nothing about the record's age, so it isn't trusted then either.
    private func isTrusted(_ now: Date) -> Bool {
        guard let confirmedAt else { return false }
        return (0..<Self.trustedFor).contains(now.timeIntervalSince(confirmedAt))
    }

    // MARK: Sending an order

    /// Starts sending your rankings as they stand, and returns the rows the server doesn't have.
    /// The rows to send leave the record until each is taken (`saved`). So does anything that isn't
    /// in this order.
    public mutating func begin(nights rows: [NightRankRow], stops stopRows: [StopRankRow],
                               for account: String, now: Date) -> Send {
        switchTo(account)
        let whole = !isTrusted(now)
        if whole { forgetAll() }
        let dueNights = rows.filter { row in nights[row.id.lowercased()].map { !row.changesNothing(on: $0) } ?? true }
        let dueStops = stopRows.filter { row in stops[row.id.lowercased()].map { !row.changesNothing(on: $0) } ?? true }
        let keptNights = Set(rows.map { $0.id.lowercased() }).subtracting(dueNights.map { $0.id.lowercased() })
        let keptStops = Set(stopRows.map { $0.id.lowercased() }).subtracting(dueStops.map { $0.id.lowercased() })
        nights = nights.filter { keptNights.contains($0.key) }
        stops = stops.filter { keptStops.contains($0.key) }
        changes += 1
        sends += 1
        sending = sends
        return Send(nights: dueNights, stops: dueStops, id: sends, isWhole: whole, startedAt: now)
    }

    /// The server took this row.
    public mutating func saved(_ row: NightRankRow, in send: Send) {
        guard sending == send.id else { return }
        nights[row.id.lowercased()] = row
    }

    public mutating func saved(_ row: StopRankRow, in send: Send) {
        guard sending == send.id else { return }
        stops[row.id.lowercased()] = row
    }

    /// The order has been sent. `isCertain`: every row in it was either taken or refused, so what is
    /// recorded is what the server has (a refused row isn't in it, and goes again). If not, the next
    /// order goes whole. Nothing happens if the account signed out meanwhile.
    public mutating func finish(_ send: Send, isCertain: Bool) {
        guard sending == send.id else { return }
        sending = nil
        changes += 1
        guard isCertain else {
            forgetAll()
            owesWholeOrder = true
            return
        }
        guard send.isWhole else { return }
        confirmedAt = send.startedAt
        owesWholeOrder = false
    }

    // MARK: Other writes

    /// Another write made, changed or deleted these nights' or stops' rows, or may have: what they
    /// have now isn't known, so the next order sends them.
    public mutating func forget(_ ids: [String]) {
        for id in ids {
            nights[id.lowercased()] = nil
            stops[id.lowercased()] = nil
        }
        changes += 1
    }

    /// Signed out: nothing carries over, not even to the same account.
    public mutating func clear() {
        forgetAll()
        owner = nil
        owesWholeOrder = false
        sending = nil
        changes += 1
    }

    private mutating func switchTo(_ account: String) {
        guard owner != account.lowercased() else { return }
        clear()
        owner = account.lowercased()
    }

    private mutating func forgetAll() {
        nights = [:]
        stops = [:]
        confirmedAt = nil
    }

    private static func byId<Row>(_ rows: [Row], _ id: (Row) -> String) -> [String: Row] {
        Dictionary(rows.map { (id($0).lowercased(), $0) }, uniquingKeysWith: { _, last in last })
    }
}
