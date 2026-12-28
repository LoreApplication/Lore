import SwiftUI
import LoreCore

/// One row to add to the want-to-try list. A place uses the venue name. A whole
/// night uses the night title and, for real nights only, the night's id.
/// `note` is the user's own text; nothing here fills it in for them.
struct WantToTryDraft {
    var placeName: String
    var placeId: String? = nil
    var lat: Double? = nil
    var lng: Double? = nil
    var note: String? = nil
    var sourceNightId: String? = nil

    /// A venue from search or a typed name run through `classifyVenue`.
    /// `name` overrides the place's name with what the person saw or typed.
    static func place(_ p: PlaceResult, name: String? = nil) -> WantToTryDraft {
        WantToTryDraft(placeName: name ?? p.name, placeId: p.placeId, lat: p.lat, lng: p.lng)
    }

    /// A whole night from the feed: one row under the night title, not one per stop.
    static func night(_ post: FeedPost) -> WantToTryDraft {
        WantToTryDraft(placeName: post.title, sourceNightId: post.nightId)
    }

    /// Saves for the signed-in user. A failure comes back as `.failed` with a short
    /// message, so every Save control has to show it instead of looking successful.
    func save() async -> WantToTrySaveResult {
        do {
            let r = try await SupabaseAPI.shared.addWantToTry(
                placeName: placeName, placeId: placeId, lat: lat, lng: lng,
                note: note, sourceNightId: sourceNightId)
            return r.created ? .added(r.row) : .alreadyOpen(r.row)
        } catch {
            // Shown after "<name> wasn't saved."
            return .failed(plainMessage(error, fallback: "Try again."))
        }
    }
}

/// What happened when a draft was saved.
enum WantToTrySaveResult {
    case added(SBWantToTry)
    /// An open row for the same thing was already there (the same night, or a place
    /// with the same normalized name); nothing was inserted.
    case alreadyOpen(SBWantToTry)
    case failed(String)
}

enum WantToTrySort: String, CaseIterable, Identifiable {
    case added, name
    var id: String { rawValue }
    var label: String {
        switch self {
        case .added: return "Date added"
        case .name: return "Name"
        }
    }
}

@MainActor
final class WantToTryModel: ObservableObject {
    @Published var items: [SBWantToTry] = [] {
        didSet { sortedRows = [:] }
    }
    /// `items` sorted, by sort, until they change: the screen asks again on every letter typed in
    /// "Add a place", and sorting reads every row's date.
    private var sortedRows: [WantToTrySort: (open: [SBWantToTry], done: [SBWantToTry])] = [:]
    /// How many times the rows were sorted (tests).
    private(set) var sortPasses = 0
    @Published var loading = false
    @Published var loaded = false
    /// Set when the list couldn't load.
    @Published var loadError: String? = nil
    /// The list from the server. Tests swap in their own.
    var fetch: () async throws -> [SBWantToTry] = { try await SupabaseAPI.shared.fetchWantToTry() }

    /// Loads of the list, and changes to it on their way: a slow load never undoes a newer tap.
    private var loads = FreshLoads()
    /// Runs one change to the list. A load that came back meanwhile was dropped, so it loads again.
    private func changing<T>(_ change: @MainActor () async -> T) async -> T {
        loads.beginChange()
        let result = await change()
        if loads.endChange() { Task { await self.refresh() } }
        return result
    }

    func refresh() async {
        loading = true
        let owner = SupabaseAPI.shared.userId
        // Last time's list, until the server's is in.
        if !loaded, items.isEmpty, let saved = OfflineCopies.load([SBWantToTry].self, .wantToTry) { items = saved }
        do {
            while true {
                let ticket = loads.startLoad()
                let fresh = try await fetch()
                let answer = loads.answer(ticket)
                if answer == .askAgain { continue }
                // A newer load is on screen, or a change is out and loads the list when it ends.
                guard answer == .apply else { return }
                items = fresh
                OfflineCopies.save(fresh, .wantToTry, owner: owner)
                break
            }
            loadError = nil
        } catch {
            // Shown after "Couldn't load your list."
            loadError = plainMessage(error, fallback: "Try again.")
        }
        loading = false
        loaded = true
    }

    /// Open items (`done_at` is null), shown first.
    func openItems(sortedBy sort: WantToTrySort) -> [SBWantToTry] {
        rows(sortedBy: sort).open
    }

    /// Done items, the second group, sorted the same way.
    func doneItems(sortedBy sort: WantToTrySort) -> [SBWantToTry] {
        rows(sortedBy: sort).done
    }

    private func rows(sortedBy sort: WantToTrySort) -> (open: [SBWantToTry], done: [SBWantToTry]) {
        if let kept = sortedRows[sort] { return kept }
        let all = Self.sorted(items, by: sort)
        let open = all.filter { !$0.isDone }
        let hidden = Set(Self.repeats(items).map(\.id))
        let fresh = (open: open, done: all.filter { $0.isDone && !hidden.contains($0.id) })
        sortedRows[sort] = fresh
        sortPasses += 1
        return fresh
    }

    func add(_ draft: WantToTryDraft) async -> WantToTrySaveResult {
        await changing { () -> WantToTrySaveResult in
            let result = await draft.save()
            switch result {
            case .added(let row), .alreadyOpen(let row):
                upsert(row)
            case .failed:
                break
            }
            return result
        }
    }

    /// Returns nil on success, or a short error to show.
    func updateNote(_ item: SBWantToTry, to note: String) async -> String? {
        await changing { () -> String? in
            do {
                let row = try await SupabaseAPI.shared.updateWantToTryNote(id: item.id, note: note)
                upsert(row)
                return nil
            } catch { return plainMessage(error, fallback: "Try again.") }
        }
    }

    /// Done rows the list leaves out: the same place or night is on it already, still to try (it
    /// was saved again after a visit) or done more recently.
    static func repeats(_ rows: [SBWantToTry]) -> [SBWantToTry] {
        let done = rows.filter(\.isDone).sorted { ($0.doneAt ?? "", $0.id) > ($1.doneAt ?? "", $1.id) }
        // By name first, so a long list isn't compared row by row.
        var kept = Dictionary(grouping: rows.filter { !$0.isDone }) { normalizedPlaceName($0.placeName) }
        var hidden: [SBWantToTry] = []
        for row in done {
            let key = normalizedPlaceName(row.placeName)
            if (kept[key] ?? []).contains(where: { isSameThing($0, row) }) {
                hidden.append(row)
            } else {
                kept[key, default: []].append(row)
            }
        }
        return hidden
    }

    /// The same saved night, or the same place (two bars with one name aren't).
    private static func isSameThing(_ a: SBWantToTry, _ b: SBWantToTry) -> Bool {
        let nights = (wantToTryNightId(a.sourceNightId), wantToTryNightId(b.sourceNightId))
        guard nights.0 == nil, nights.1 == nil else { return nights.0 == nights.1 }
        return PlaceMatch.same(a.placeRef, b.placeRef)
    }

    /// Returns nil on success, or a short error to show. Removing a done row takes the older
    /// visits it stood for with it, so it doesn't come straight back.
    func delete(_ item: SBWantToTry) async -> String? {
        await changing { () -> String? in
            do {
                try await SupabaseAPI.shared.deleteWantToTry(id: item.id)
                items.removeAll { $0.id == item.id }
                guard item.isDone else { return nil }
                for older in items where older.isDone && Self.isSameThing(older, item) {
                    try await SupabaseAPI.shared.deleteWantToTry(id: older.id)
                    items.removeAll { $0.id == older.id }
                }
                return nil
            } catch { return plainMessage(error, fallback: "Try again.") }
        }
    }

    func upsert(_ row: SBWantToTry) {
        // A list asked for before this doesn't have it, and would undo it on screen.
        loads.noteChange()
        if let i = items.firstIndex(where: { $0.id == row.id }) {
            items[i] = row
        } else {
            items.insert(row, at: 0)
        }
    }

    /// Date added: newest first. Name: A to Z, ignoring case. Ties fall back to newest first.
    static func sorted(_ rows: [SBWantToTry], by sort: WantToTrySort) -> [SBWantToTry] {
        let keyed = rows.map { (row: $0, added: supabaseDate($0.createdAt) ?? .distantPast) }
        return keyed.sorted { a, b in
            if sort == .name {
                let c = a.row.placeName.localizedStandardCompare(b.row.placeName)
                if c != .orderedSame { return c == .orderedAscending }
            }
            if a.added != b.added { return a.added > b.added }
            if a.row.createdAt != b.row.createdAt { return a.row.createdAt > b.row.createdAt }
            return a.row.id < b.row.id
        }
        .map { $0.row }
    }
}

private let isoWithFraction: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()
private let isoPlain = ISO8601DateFormatter()

/// Supabase timestamps, with or without fractional seconds (the formats `timeAgo` reads).
func supabaseDate(_ s: String) -> Date? {
    isoWithFraction.date(from: s) ?? isoPlain.date(from: s)
}
