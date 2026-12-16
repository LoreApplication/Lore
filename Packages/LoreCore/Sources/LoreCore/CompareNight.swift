import Foundation

// Compare with friends: how each person who was there ranked the same night.

/// One person's take on a shared night.
public struct CompareSide: Equatable {
    public let name: String
    /// 1-based place in that person's own ranked nights. Nil when not ranked.
    public let position: Int?
    public let bucket: Bucket?
    public let isMe: Bool
    /// Someone who was there and kept their own copy of the night private: compare_night
    /// sends no id, name, place or bucket for them, only that they exist.
    public let isAnonymous: Bool

    public init(name: String, position: Int?, bucket: Bucket?, isMe: Bool, isAnonymous: Bool = false) {
        self.name = name
        self.position = position
        self.bucket = bucket
        self.isMe = isMe
        self.isAnonymous = isAnonymous
    }

    /// A friend whose copy is private: no name, no place, no bucket.
    public static let anonymous = CompareSide(name: compareAnonymousName, position: nil, bucket: nil,
                                              isMe: false, isAnonymous: true)

    /// False for someone who was there but hasn't ranked the night yet (no place, no bucket),
    /// and for someone whose ranking is private.
    public var hasRanked: Bool { !isAnonymous && (position != nil || bucket != nil) }
}

/// The card's line for a friend whose own copy of the night is private.
public let compareAnonymousName = "Someone else who was there"
/// Under that line: why there's no place.
public let compareAnonymousCaption = "Kept theirs private"

/// The friends named in the subtitle ("You and Sam were there"): named friends in order,
/// then "someone else" or "2 others" for friends whose copies are private.
public func compareFriendNames(_ sides: [CompareSide]) -> [String] {
    let friends = sides.filter { !$0.isMe }
    let named = friends.filter { !$0.isAnonymous }.map(\.name)
    let hidden = friends.filter(\.isAnonymous).count
    switch hidden {
    case 0: return named
    case 1: return named + ["someone else"]
    default: return named + ["\(hidden) others"]
    }
}

/// Who was there, for the subtitle: "You and Sam were there", "You, Sam and Maya were there".
/// Empty when it was only you. It starts with a capital: at large text it goes on its own line
/// under the date.
public func compareWhoLine(_ sides: [CompareSide]) -> String {
    let names = compareFriendNames(sides).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    guard !names.isEmpty else { return "" }
    return "You\(names.count == 1 ? " and" : ",") \(personFromNames(names)) were there"
}

/// One verdict line per friend who has a name: none for friends whose copies are private.
public func compareVerdicts(_ sides: [CompareSide]) -> [String] {
    guard let me = sides.first(where: \.isMe) else { return [] }
    return sides.filter { !$0.isMe && !$0.isAnonymous }.map { compareVerdict(me: me, friend: $0) }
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
    guard let mine = me.bucket else { return "Rank it to see how you compare." }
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
/// A row with no user id is a friend whose copy is private: an anonymous side each time,
/// whatever name, rank or bucket it carries.
public func compareSides(rows: [(userId: String?, name: String, rankIndex: Int?, bucket: String?)],
                         myId: String) -> [CompareSide] {
    var me: CompareSide? = nil
    var friends: [CompareSide] = []
    var seen = Set<String>()
    for r in rows {
        guard let userId = r.userId, !userId.isEmpty else {
            friends.append(.anonymous)
            continue
        }
        guard seen.insert(userId.lowercased()).inserted else { continue }
        let side = CompareSide(name: r.name, position: r.rankIndex.map { $0 + 1 },
                               bucket: r.bucket.flatMap(Bucket.init(rawValue:)),
                               isMe: userId.lowercased() == myId.lowercased())
        if side.isMe { me = side } else { friends.append(side) }
    }
    return (me.map { [$0] } ?? []) + friends
}

/// Which card indexes go in which row: `perRow` to a row, the last row may be shorter.
public func compareRows(_ count: Int, perRow: Int) -> [[Int]] {
    guard count > 0, perRow > 0 else { return [] }
    return stride(from: 0, to: count, by: perRow).map { Array($0 ..< min($0 + perRow, count)) }
}
