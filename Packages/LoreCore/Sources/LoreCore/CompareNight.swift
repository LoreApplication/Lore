import Foundation

// Compare with friends: how each person who was there ranked the same night.

/// One person's take on a shared night.
public struct CompareSide: Equatable {
    public let name: String
    /// 1-based place in that person's own ranked nights. Nil when not ranked.
    public let position: Int?
    public let bucket: Bucket?
    public let isMe: Bool

    public init(name: String, position: Int?, bucket: Bucket?, isMe: Bool) {
        self.name = name
        self.position = position
        self.bucket = bucket
        self.isMe = isMe
    }

    /// False for someone who was there but hasn't ranked the night yet (no place, no bucket).
    public var hasRanked: Bool { position != nil || bucket != nil }
}

/// Whether "Share the comparison" shows: your side is there and at least one friend has
/// ranked. Friends who haven't ranked yet still get a card, but there's nothing to compare.
public func compareCanShare(_ sides: [CompareSide]) -> Bool {
    sides.contains(where: \.isMe) && sides.contains { !$0.isMe && $0.hasRanked }
}

/// The card's caption for someone who hasn't ranked the night yet.
public func compareNotRankedCaption(isMe: Bool) -> String {
    isMe ? "Haven't ranked yet" : "Hasn't ranked yet"
}

/// One line comparing your take with a friend's, by bucket (Loved / Fine / Meh).
public func compareVerdict(me: CompareSide, friend: CompareSide) -> String {
    guard let mine = me.bucket else { return "You haven't ranked yet." }
    guard let theirs = friend.bucket else { return "\(friend.name) hasn't ranked yet." }
    if mine == theirs {
        switch mine {
        case .loved: return "You and \(friend.name) both loved it."
        case .fine: return "You and \(friend.name) both thought it was fine."
        case .meh: return "Neither you nor \(friend.name) loved it."
        }
    }
    return mine.rank < theirs.rank
        ? "You liked it more than \(friend.name) did."
        : "\(friend.name) liked it more than you did."
}

/// "#4" for a rank, "Not ranked" without one.
public func comparePositionLabel(_ position: Int?) -> String {
    position.map { "#\($0)" } ?? "Not ranked"
}

/// The sides to show, you first, then friends in the order the server returned them.
/// Rows for someone other than `myId` count as friends; a row for you is used once.
public func compareSides(rows: [(userId: String, name: String, rankIndex: Int?, bucket: String?)],
                         myId: String) -> [CompareSide] {
    var me: CompareSide? = nil
    var friends: [CompareSide] = []
    var seen = Set<String>()
    for r in rows {
        guard seen.insert(r.userId.lowercased()).inserted else { continue }
        let side = CompareSide(name: r.name, position: r.rankIndex.map { $0 + 1 },
                               bucket: r.bucket.flatMap(Bucket.init(rawValue:)),
                               isMe: r.userId.lowercased() == myId.lowercased())
        if side.isMe { me = side } else { friends.append(side) }
    }
    return (me.map { [$0] } ?? []) + friends
}

/// Which card indexes go in which row: `perRow` to a row, the last row may be shorter.
public func compareRows(_ count: Int, perRow: Int) -> [[Int]] {
    guard count > 0, perRow > 0 else { return [] }
    return stride(from: 0, to: count, by: perRow).map { Array($0 ..< min($0 + perRow, count)) }
}
