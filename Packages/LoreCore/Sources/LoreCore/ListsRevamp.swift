import Foundation

// The Lists tab's revamp (Launch 1.1, option A: the editorial facelift). Pure logic only: what
// the Want to try card shows while it loads, fails, is empty or has places; the short preview of
// what's on a list; a list's count of places and nights; and the "your lists" label's count. The
// views live in LoreApp/Views/ListsHomeView.swift.
//
// Everything here counts the person's own saved places and lists. Nothing compares them with
// anyone else, and an empty list is an invitation, never a to-do.

// MARK: - Want to try

/// What the Want to try card knows about the person's saved places.
public enum ListsSavedState: Equatable, Sendable {
    /// The first load hasn't answered yet: a spinner, never "Places you want to go" (which
    /// would tell someone with 18 saved places they have none).
    case loading
    /// The load failed and nothing is known.
    case failed
    /// Loaded, and nothing is waiting to be tried.
    case empty
    /// This many open places (or nights).
    case filled(Int)

    /// - `openCount`: places not done yet, from whatever has loaded.
    /// - `knownCount`: every row that has loaded, done or not.
    ///
    /// Places already on screen stay up through a later failed refresh, and a failed refresh over
    /// rows that are all done is still a real "nothing open".
    public static func make(loaded: Bool, failed: Bool, openCount: Int, knownCount: Int) -> ListsSavedState {
        if openCount > 0 { return .filled(openCount) }
        if !loaded { return .loading }
        if failed && knownCount <= 0 { return .failed }
        return .empty
    }

    /// A fixed count (screenshots): never loading or failed.
    public static func fixed(_ openCount: Int) -> ListsSavedState {
        openCount > 0 ? .filled(openCount) : .empty
    }

    /// The open count as `ListsSaved`'s copy takes it: nil while it isn't known.
    public var count: Int? {
        switch self {
        case .loading, .failed: return nil
        case .empty: return 0
        case .filled(let n): return n
        }
    }

    /// The line under "Want to try".
    public var subtitle: String {
        switch self {
        case .loading: return "Finding your saved places…"
        case .failed: return "Couldn't load your saved places. Open it to try again."
        case .empty, .filled: return ListsSaved.wantToTrySubtitle(count)
        }
    }

    /// The compact row's line: "18 saved" once there are some, else `subtitle`.
    public var rowLine: String {
        ListsSaved.wantToTryCount(count).map { "\($0) saved" } ?? subtitle
    }
}

// MARK: - A list's preview

/// The first few names on a list, and how many more there are: "Attaboy · Dante · Smalls · +2".
public struct ListPreview: Equatable, Sendable {
    /// The names shown, in the list's order, each once.
    public let names: [String]
    /// How many more are on the list.
    public let more: Int

    /// Names on a card.
    public static let defaultLimit = 3

    public init(names: [String], more: Int) {
        self.names = names
        self.more = max(0, more)
    }

    /// The first `limit` names, cleaned (`UserLists.cleanName`), blanks skipped, and the same
    /// place (`UserLists.key`) only once. `total` is the list's own count when the caller knows
    /// it (it can be more than the names passed in); without it, the names left over.
    public static func make(names: [String], limit: Int = defaultLimit, total: Int? = nil) -> ListPreview {
        var seen: Set<String> = []
        var unique: [String] = []
        for raw in names {
            let name = UserLists.cleanName(raw)
            guard !name.isEmpty, seen.insert(UserLists.key(name)).inserted else { continue }
            unique.append(name)
        }
        let shown = Array(unique.prefix(max(0, limit)))
        let all = max(total ?? unique.count, unique.count)
        return ListPreview(names: shown, more: shown.isEmpty ? 0 : all - shown.count)
    }

    public var isEmpty: Bool { names.isEmpty }

    /// One line for a row: "Attaboy · Dante · Smalls · +2". Nil with no names.
    public var line: String? {
        guard !names.isEmpty else { return nil }
        let parts = names + (more > 0 ? ["+\(more)"] : [])
        return parts.joined(separator: " \u{00B7} ")
    }

    /// The last line under the names on a card: "and 15 more". Nil when every name is shown.
    public var moreLine: String? {
        guard !names.isEmpty, more > 0 else { return nil }
        return "and \(more) more"
    }

    /// What VoiceOver reads: "Attaboy, Dante, Smalls and 15 more". Nil with no names.
    public var spoken: String? {
        guard !names.isEmpty else { return nil }
        let list = names.joined(separator: ", ")
        return more > 0 ? "\(list) and \(more) more" : list
    }
}

// MARK: - What's on a list

/// A row on one of the person's lists: a place, or a whole night saved from the feed.
public enum ListItemKind: String, Equatable, Sendable {
    case place, night

    /// A row with a night id behind it is a night; a blank id is a place (`UserLists.nightId`).
    public static func of(sourceNightId: String?) -> ListItemKind {
        UserLists.nightId(sourceNightId) == nil ? .place : .night
    }

    /// The small word under a saved night's name. A place needs none.
    public var caption: String? {
        switch self {
        case .place: return nil
        case .night: return "A whole night"
        }
    }

    /// What VoiceOver reads for a row: "Attaboy", "Date night, a whole night".
    public func spoken(name: String) -> String {
        switch self {
        case .place: return name
        case .night: return "\(name), a whole night"
        }
    }
}

public enum ListItems {
    /// How many places and how many nights a list holds, from each row's night id.
    public static func counts(sourceNightIds: [String?]) -> (places: Int, nights: Int) {
        let nights = sourceNightIds.filter { ListItemKind.of(sourceNightId: $0) == .night }.count
        return (sourceNightIds.count - nights, nights)
    }

    /// "No places yet", "3 places", "1 night", "3 places · 1 night". The empty line is
    /// `UserLists.countLine`'s: an invitation, never a failure.
    public static func countLine(places: Int, nights: Int) -> String {
        let p = max(0, places), n = max(0, nights)
        if p == 0 && n == 0 { return UserLists.countLine(0) }
        var parts: [String] = []
        if p > 0 { parts.append(UserLists.countLine(p)) }
        if n > 0 { parts.append(n == 1 ? "1 night" : "\(n) nights") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// The same, straight from the rows' night ids.
    public static func countLine(sourceNightIds: [String?]) -> String {
        let c = counts(sourceNightIds: sourceNightIds)
        return countLine(places: c.places, nights: c.nights)
    }
}

// MARK: - Section labels and copy

public enum ListsOverview {
    /// The count beside "your lists": "1 list", "3 lists". Nil until the lists are known, and
    /// with none (no "0 lists" sitting there like a to-do).
    public static func listsTrailing(count: Int, known: Bool) -> String? {
        guard known, count > 0 else { return nil }
        return count == 1 ? "1 list" : "\(count) lists"
    }

    /// Under the New list field. Lists are private to their owner (the server enforces it).
    public static let newListHelp = "Your lists are private. Add places once it's made."

    /// The New list button, and while the request is out.
    public static func createTitle(saving: Bool) -> String { saving ? "Creating…" : "Create list" }

    /// A list with nothing on it yet (the list's own page).
    public static let emptyListLine = "Nothing here yet. Add the places you want on it."

    /// A list that was deleted while its page was open.
    public static let goneLine = "This list is gone."
}
