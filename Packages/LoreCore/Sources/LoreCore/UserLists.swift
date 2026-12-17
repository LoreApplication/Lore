import Foundation

// Lists v2 (behind `LaunchFlags.listsV2`): lists the person makes ("Next bar crawl") and saves
// places to. Pure logic only: checking a list name, matching a place already on a list, and the
// copy. The server limits in supabase/migrations/20261217150000_lists.sql use the same numbers.
// Lists are private to their owner. Nothing here compares the person with anyone else.

/// The result of checking a new list name.
public enum ListNameCheck: Equatable, Sendable {
    /// The name to save: trimmed, with runs of whitespace collapsed to one space.
    case ok(String)
    case empty
    case tooLong
    /// Another of the person's lists already has this name.
    case duplicate
    /// The person already has the most lists they can keep.
    case limitReached

    /// A calm line to show, or nil when the name is fine.
    public var message: String? {
        switch self {
        case .ok: return nil
        case .empty: return "Give your list a name."
        case .tooLong: return "Names can be up to \(UserLists.maxNameLength) characters."
        case .duplicate: return "You already have a list with that name."
        case .limitReached: return "You can keep up to \(UserLists.maxLists) lists."
        }
    }
}

/// One place (or whole night) already on a list, as the app needs it to match a new save.
public struct ListEntry: Equatable, Sendable {
    public let listId: String
    public let placeName: String
    /// Set for a saved whole night; nil for a place.
    public let sourceNightId: String?

    public init(listId: String, placeName: String, sourceNightId: String? = nil) {
        self.listId = listId
        self.placeName = placeName
        self.sourceNightId = sourceNightId
    }
}

public enum UserLists {
    /// Same numbers as the table's check constraints and limit triggers.
    public static let maxNameLength = 60
    public static let maxLists = 50
    public static let maxItemsPerList = 500

    /// Trimmed, whitespace collapsed to single spaces. Case is kept for display.
    public static func cleanName(_ raw: String) -> String {
        raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The matching key for names and places: cleaned and lowercased. "  Trick   Dog " and
    /// "trick dog" are the same key. Mirrors the unique index expressions in the migration.
    public static func key(_ raw: String) -> String { cleanName(raw).lowercased() }

    /// Checks a name for a new list against the names of the person's existing lists.
    public static func checkNewName(_ raw: String, existingNames: [String]) -> ListNameCheck {
        let name = cleanName(raw)
        if name.isEmpty { return .empty }
        if name.count > maxNameLength { return .tooLong }
        if existingNames.count >= maxLists { return .limitReached }
        let k = key(name)
        if existingNames.contains(where: { key($0) == k }) { return .duplicate }
        return .ok(name)
    }

    /// True when the place (or the night) is already on that list. A saved night matches only the
    /// same night id, whatever either title says; a place matches only a place with the same key.
    public static func isOnList(_ listId: String, placeName: String, sourceNightId: String?,
                                entries: [ListEntry]) -> Bool {
        let night = nightId(sourceNightId)
        return entries.contains { e in
            guard e.listId == listId else { return false }
            if let night { return e.sourceNightId == night }
            return e.sourceNightId == nil && key(e.placeName) == key(placeName)
        }
    }

    /// The ids of every list the place (or night) is on, for the ticks in "Save to a list".
    public static func listIds(containing placeName: String, sourceNightId: String?,
                               entries: [ListEntry]) -> Set<String> {
        Set(entries.map(\.listId)).filter {
            isOnList($0, placeName: placeName, sourceNightId: sourceNightId, entries: entries)
        }
    }

    /// True when the list can take one more item.
    public static func canAddItem(toListWith itemCount: Int) -> Bool { itemCount < maxItemsPerList }

    /// A night id as it is sent: trimmed, nil when empty, so a blank id saves a place.
    public static func nightId(_ id: String?) -> String? {
        guard let t = id?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    // MARK: Copy

    /// "No places yet", "1 place", "12 places".
    public static func countLine(_ count: Int) -> String {
        switch count {
        case ..<1: return "No places yet"
        case 1: return "1 place"
        default: return "\(count) places"
        }
    }

    /// What the empty "Your lists" row says: an invitation, never a failure.
    public static let emptyLine = "Make a list for your next night out"

    /// The confirmation after a save: "Saved to Next bar crawl".
    public static func savedLine(listName: String) -> String { "Saved to \(listName)" }

    /// The confirmation when it was already there.
    public static func alreadyOnLine(listName: String) -> String { "Already on \(listName)" }
}
