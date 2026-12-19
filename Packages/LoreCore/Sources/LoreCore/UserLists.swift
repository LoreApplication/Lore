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
        // The server's check is char_length, which counts code points: a flag is one character
        // but two code points. Counting characters let a 31-flag name through, and the server
        // then refused it every time with only "Try again."
        if name.unicodeScalars.count > maxNameLength { return .tooLong }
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

    /// What the "Your lists" rows and "Save to a list" show.
    public enum Shown: Equatable, Sendable {
        /// The first load hasn't answered yet: a spinner, never the "make a list" invitation.
        case loading
        /// The load failed and nothing is known: the line and Try again, never the invitation
        /// (someone with five lists would otherwise be told to make their first).
        case failed(String)
        /// The lists (empty means a real "no lists yet").
        case lists
    }

    /// Lists already on screen stay up through a later failed refresh.
    public static func shown(loaded: Bool, loadError: String?, listCount: Int) -> Shown {
        if listCount > 0 { return .lists }
        if !loaded { return .loading }
        if let loadError { return .failed(loadError) }
        return .lists
    }

    /// Creating a list or saving a place is refused only while the lists are known: a check
    /// against lists that never loaded can't catch a duplicate name or a place already saved.
    public static func canEdit(loaded: Bool, loadError: String?, listCount: Int) -> Bool {
        shown(loaded: loaded, loadError: loadError, listCount: listCount) == .lists
    }

    /// The line for a save the server refused as a duplicate (23505): the place is on the list
    /// (an earlier tap, or another phone, saved it), so it says so rather than "Try again."
    public static func duplicateSaveLine(listName: String) -> String { alreadyOnLine(listName: listName) }

    /// Items asked for per request. The server answers at most 1,000 rows (Supabase's default
    /// max rows), and a person can have up to `maxLists` × `maxItemsPerList` = 25,000.
    public static let itemsPageSize = 1000

    /// Whether to ask for another page of items: the last page was full, and there could still
    /// be more (never past the most a person can have, so a misbehaving server can't loop).
    public static func needsAnotherPage(lastPageCount: Int, loaded: Int) -> Bool {
        lastPageCount >= itemsPageSize && loaded < maxLists * maxItemsPerList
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

    /// When a list is full.
    public static let fullLine = "A list can hold up to \(maxItemsPerList) places."

    /// The plain line for a write the server refused, when it is one of the lists rules (nil
    /// otherwise, so the caller falls back to its usual "Try again."). The app checks these rules
    /// first, but its copy can be out of date (another phone, a double tap, a load that failed),
    /// and "Try again." for a refusal that can never succeed sends people round in circles.
    /// - `code`: the Postgres error code. 23505 is the unique index (same name, or already on the
    ///   list); 23514 is a check constraint or the limit triggers (lists.sql raises 23514 with the
    ///   same sentences the app uses).
    /// - `savingTo`: the list's name when putting a place on a list, nil when making a list.
    public static func refusalLine(code: String?, serverMessage: String, savingTo listName: String?) -> String? {
        switch code {
        case "23505":
            if let listName { return alreadyOnLine(listName: listName) }
            return ListNameCheck.duplicate.message
        case "23514":
            if serverMessage.contains("up to \(maxLists) lists") { return ListNameCheck.limitReached.message }
            if serverMessage.contains("up to \(maxItemsPerList) places") { return fullLine }
            if listName == nil, serverMessage.contains("lists_name_length") { return ListNameCheck.tooLong.message }
            return nil
        default:
            return nil
        }
    }
}
