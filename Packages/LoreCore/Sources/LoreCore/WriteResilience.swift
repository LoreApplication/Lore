import Foundation

// Decisions for writes made on a bad connection (a basement bar): which failures are worth
// sending again, which answer from the server is older than what's on screen, and what a write
// whose reply was lost really did. Pure, so they are unit-tested here; the app does the requests.

// MARK: - Which failures pass on their own

/// Whether a failed write is worth sending again on its own.
public enum SendFailureKind: Equatable, Sendable {
    /// The request never got a verdict: no connection, a timeout, a busy or broken server, a rate
    /// limit, a sign-in being renewed. The same write can work later, so it never counts towards
    /// giving up.
    case passing
    /// The server read the write and said no. Sending the same thing again gets the same answer.
    case refused

    /// A failure of the connection itself (`URLError`): always `passing`, a cancelled one too.
    public static let connection: SendFailureKind = .passing

    /// An HTTP error reply. 401 and 403 with an expired token are `passing` (the session is renewed
    /// and the write goes again); so are 408, 425, 429 and every 5xx. `code` is the
    /// PostgREST/Postgres code, when the reply had one.
    public static func http(status: Int, code: String? = nil) -> SendFailureKind {
        switch code {
        case "PGRST301", "PGRST303":
            return .passing   // the access token ran out
        case "40001", "40P01", "55P03", "57014":
            return .passing   // Postgres: a conflict, deadlock, lock or statement timeout
        case "P0001":
            // The server's hourly caps (hourly_write_cap, 20261222140000): the same save works once
            // the hour has passed. Eight tries take about ten minutes, so a long "Add past nights"
            // left its last nights as drafts. Nothing else a night's save writes raises it.
            return .passing
        default:
            break
        }
        switch status {
        case 401, 408, 425, 429, 500...599: return .passing
        default: return .refused
        }
    }
}

// MARK: - One write at a time per item, and answers older than a write

/// Which items have a write out, and whether an answer read from the server is older than a write.
///
/// A list that loads while you react to one of its nights can have been read before the reaction
/// landed: applying it puts the old one back. So a loader takes a `stamp` for each item before it
/// asks, and applies the answer only if `isCurrent` still says so. One ledger is shared by every
/// view of the same item (a feed card and its open page), so two of them can't write at once.
public struct WriteLedger<Key: Hashable> {
    private var out: Set<Key> = []
    private var changes: [Key: Int] = [:]

    public init() {}

    /// Starts a write. False when one is already out for this item: the tap is ignored.
    public mutating func begin(_ key: Key) -> Bool {
        guard out.insert(key).inserted else { return false }
        changes[key, default: 0] += 1
        return true
    }

    /// The write ended, saved or not.
    public mutating func end(_ key: Key) {
        guard out.remove(key) != nil else { return }
        changes[key, default: 0] += 1
    }

    public func isWriting(_ key: Key) -> Bool { out.contains(key) }

    /// Taken before asking the server. Nil while a write is out: the answer can't be trusted.
    public func stamp(_ key: Key) -> Int? { out.contains(key) ? nil : changes[key, default: 0] }

    /// Whether an answer asked for at `stamp` is still the newest word on this item.
    public func isCurrent(_ stamp: Int?, for key: Key) -> Bool {
        guard let stamp else { return false }
        return self.stamp(key) == stamp
    }
}

// MARK: - A switch flipped faster than it saves

/// A setting shown at once and saved one write at a time. Flips made while a save is out don't
/// send their own (two requests can land out of order); the latest one goes when the save ends.
/// A failed save goes back to what the server last confirmed, never to an earlier unsaved flip.
public struct LatestValueSync<Value: Equatable> {
    /// What the server has, as far as this phone knows.
    public private(set) var confirmed: Value
    /// What the screen shows.
    public private(set) var shown: Value
    private var sending: Value?

    public init(_ value: Value) {
        confirmed = value
        shown = value
    }

    public var isSending: Bool { sending != nil }

    /// A flip. Returns the value to send now, or nil when there is nothing to send or a save is
    /// already out (`finish` hands this one over).
    public mutating func want(_ value: Value) -> Value? {
        shown = value
        guard sending == nil, value != confirmed else { return nil }
        sending = value
        return value
    }

    /// The save ended. Returns the next value to send, when a newer flip is waiting. After a failure
    /// with nothing newer waiting, `shown` is back to `confirmed`.
    public mutating func finish(saved: Bool) -> Value? {
        guard let sent = sending else { return nil }
        sending = nil
        if saved { confirmed = sent }
        guard shown != sent else {
            if !saved { shown = confirmed }
            return nil
        }
        // A newer flip came in while this one was out.
        guard shown != confirmed else { return nil }
        sending = shown
        return shown
    }

    /// The server's own value, from a load. Ignored while a save is out: it is older than the flip.
    public mutating func loaded(_ value: Value) {
        guard sending == nil else { return }
        confirmed = value
        shown = value
    }
}

// MARK: - Changes waiting for the server that depend on each other

/// The order waiting add/remove changes go out: every removal first, so an add never meets a list
/// that is only full because its swap's removal hasn't gone yet. Ids break ties, so the order is
/// always the same.
public func removalsFirst(_ pending: [String: Bool]) -> [(id: String, on: Bool)] {
    pending.map { (id: $0.key, on: $0.value) }.sorted { a, b in
        a.on == b.on ? a.id < b.id : !a.on
    }
}

// MARK: - A comment whose reply was lost

/// A comment as the thread lists it, for `commentAlreadyPosted`.
public struct PostedComment: Equatable, Sendable {
    public let id: String
    public let userId: String
    public let body: String

    public init(id: String, userId: String, body: String) {
        self.id = id
        self.userId = userId
        self.body = body
    }
}

/// Before a comment is sent again: the id of the one an earlier try already posted, if its reply
/// was lost. That is a comment by the same person with the same text that wasn't in the thread when
/// that try started (`knownBefore`). Compared by id, not by time, so a wrong phone clock can't
/// matter. The newest one, when there are several. `thread` is oldest first.
public func commentAlreadyPosted(_ body: String, by userId: String, in thread: [PostedComment],
                                 knownBefore: Set<String>) -> String? {
    let known = Set(knownBefore.map { $0.lowercased() })
    let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
    return thread.last { c in
        c.userId.caseInsensitiveCompare(userId) == .orderedSame
            && !known.contains(c.id.lowercased())
            && c.body.trimmingCharacters(in: .whitespacesAndNewlines) == text
    }?.id
}

// MARK: - Two taps where one was meant

/// Ranking shows the next question in the same place the moment one is answered, so the second tap
/// of a double tap answered it too. A tap this soon after the question appeared is the last one's
/// echo, not an answer.
public struct AnswerTapGate: Equatable, Sendable {
    /// Longer than the gap in a double tap, shorter than anyone reads a new question.
    public static let settle: TimeInterval = 0.25

    private var shownAt: TimeInterval?

    public init() {}

    /// A question just appeared. `now` is a clock that only runs forward (uptime).
    public mutating func shown(at now: TimeInterval) { shownAt = now }

    /// Whether a tap at `now` answers the question. If it does, the next question counts as shown.
    public mutating func accept(at now: TimeInterval) -> Bool {
        if let shownAt, now - shownAt < Self.settle { return false }
        shownAt = now
        return true
    }
}
