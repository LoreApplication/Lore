import Foundation

// Answers that come back late. A list read from the server while you change it can have been read
// before the change landed; two loads of the same list can come back in either order. These decide
// which answer may be shown. Pure, so they are unit-tested here; the app does the requests.

// MARK: - A whole list (want to try, blocked people, follow requests)

/// Which load of a list may be shown, when loads overlap each other and changes to the list.
///
/// `beginChange` when an add or removal is sent, `endChange` when it ends, saved or not. A load takes
/// a ticket before it asks and shows its answer only on `.apply`.
public struct FreshLoads: Equatable, Sendable {
    public struct Ticket: Equatable, Sendable {
        fileprivate let serial: Int
        fileprivate let changes: Int
    }

    public enum Answer: Equatable, Sendable {
        /// Show it.
        case apply
        /// The list changed while it was out: it may be from before. Load again.
        case askAgain
        /// A newer load is already on screen, or a change is still out (`endChange` then says to load).
        case drop
    }

    private var serial = 0
    private var applied = 0
    private var out = 0
    private var changes = 0
    /// A load was dropped because a change was out.
    private var owed = false

    public init() {}

    public mutating func beginChange() {
        out += 1
        changes += 1
    }

    /// Returns true when a load was dropped for the changes that have now all ended, so the list
    /// should be loaded again.
    public mutating func endChange() -> Bool {
        guard out > 0 else { return false }
        out -= 1
        changes += 1
        guard out == 0, owed else { return false }
        owed = false
        return true
    }

    /// The list changed on screen with nothing left to send (a row saved elsewhere came in): a load
    /// asked for before this may not have it.
    public mutating func noteChange() { changes += 1 }

    public var isChanging: Bool { out > 0 }

    public mutating func startLoad() -> Ticket {
        serial += 1
        return Ticket(serial: serial, changes: changes)
    }

    public mutating func answer(_ ticket: Ticket) -> Answer {
        guard ticket.serial > applied else { return .drop }
        guard out == 0 else {
            owed = true
            return .drop
        }
        guard ticket.changes == changes else { return .askAgain }
        applied = ticket.serial
        return .apply
    }
}

// MARK: - Follow buttons

/// Follow writes that are out, per person, shared by every screen with a Follow button. Unlike
/// `WriteLedger` it lets two screens write about the same person at once, and only trusts answers
/// asked for after both have ended.
public struct FollowWrites: Equatable, Sendable {
    private var out: [String: Int] = [:]
    private var changes: [String: Int] = [:]

    public init() {}

    public mutating func begin(_ userId: String) {
        let key = userId.lowercased()
        out[key, default: 0] += 1
        changes[key, default: 0] += 1
    }

    public mutating func end(_ userId: String) {
        let key = userId.lowercased()
        guard let n = out[key] else { return }
        out[key] = n > 1 ? n - 1 : nil
        changes[key, default: 0] += 1
    }

    /// Taken before asking the server about these people. Someone with a write out isn't in it.
    public func stamps(_ ids: [String]) -> [String: Int] {
        var stamps: [String: Int] = [:]
        for id in ids {
            let key = id.lowercased()
            if out[key] == nil { stamps[key] = changes[key, default: 0] }
        }
        return stamps
    }

    /// The people an answer asked for at `stamps` still holds for, out of `ids`.
    public func current(_ ids: [String], since stamps: [String: Int]) -> [String] {
        ids.filter { id in
            let key = id.lowercased()
            guard let stamp = stamps[key], out[key] == nil else { return false }
            return changes[key, default: 0] == stamp
        }
    }
}

/// What the server said about some people's Follow buttons. It replaces what a screen had for them:
/// adding to it (`formUnion`) kept a cancelled request or an unfollow on screen.
public struct FollowAnswer: Equatable, Sendable {
    /// The people the answer is about.
    public let asked: [String]
    /// Who of them you follow. Nil when that request failed: nothing is known, nothing changes.
    public let following: Set<String>?
    /// Who of them you've asked to follow. Nil when that request failed.
    public let requested: Set<String>?

    public init(asked: [String], following: Set<String>?, requested: Set<String>?) {
        self.asked = asked
        self.following = following
        self.requested = requested
    }

    public func apply(following shownFollowing: inout Set<String>, requested shownRequested: inout Set<String>) {
        Self.replace(asked, with: following, in: &shownFollowing)
        Self.replace(asked, with: requested, in: &shownRequested)
    }

    private static func replace(_ asked: [String], with answer: Set<String>?, in shown: inout Set<String>) {
        guard let answer else { return }
        let yes = Set(answer.map { $0.lowercased() })
        for id in asked {
            if yes.contains(id.lowercased()) { shown.insert(id) } else { shown.remove(id) }
        }
    }
}

// MARK: - The number next to a night's comments

public enum CommentCount {
    /// After your comment was sent. `before` is the count when it was sent, `now` the count on screen
    /// (a load may have changed it meanwhile, with or without this comment). `thread` is how many
    /// comments the loaded thread holds with this one in it, nil when it isn't loaded; under a full
    /// page that is every comment there is.
    public static func afterSend(now: Int, before: Int, thread: Int?, pageSize: Int) -> Int {
        if let thread, thread < pageSize { return thread }
        return max(now, before + 1)
    }

    /// After a comment was deleted. `thread` is without it.
    public static func afterDelete(now: Int, before: Int, thread: Int?, pageSize: Int) -> Int {
        // One under a full page before the delete, so the thread held them all.
        if let thread, thread + 1 < pageSize { return thread }
        return max(0, min(now, before - 1))
    }
}
