import Foundation
import LoreCore

// Overlapping nights, app side (behind `FeatureFlags.overlappingNights`, off). The server work goes
// through `OverlapService`, so screens, tests and screenshots can run on fakes with no network.
// The pure rules (who was at each stop, what a viewer sees, the story, the rank rule) are in LoreCore's
// OverlappingNights.swift.

// MARK: - Which screens use it

/// Every place the flag changes a screen asks here, so a test can check that with the flag off
/// each screen keeps its old view. `flag` is the feature flag unless a test or screenshot passes one.
enum OverlapUI {
    /// What a feed card of a friend's night you were tagged on offers.
    enum TaggedNightLink: Equatable {
        /// "You were there. Rank it too →": copies the whole night (the old path).
        case rankItToo
        /// "Compare your ranks →": you already ranked it.
        case compare
        /// "+ Add to my night": the stops you were tagged at, one by one or all at once.
        case addToMyNight
    }

    static func taggedNightLink(ranked: Bool, flag: Bool = FeatureFlags.overlappingNights) -> TaggedNightLink {
        if ranked { return .compare }
        return flag ? .addToMyNight : .rankItToo
    }

    /// The feed card's link text for `link`.
    static func title(_ link: TaggedNightLink) -> String {
        switch link {
        case .rankItToo: return "You were there. Rank it too →"
        case .compare: return "Compare your ranks →"
        case .addToMyNight: return "+ Add to my night"
        }
    }

    /// "New group from here" between the stops on "Who was there?": only with two stops or more.
    static func offersNewGroup(stopCount: Int, flag: Bool = FeatureFlags.overlappingNights) -> Bool {
        flag && stopCount >= 2
    }

    /// The night page's verdict line, faces and route with faces: only for a night with linked friends.
    static func showsSharedSection(_ display: SharedNightDisplay?, flag: Bool = FeatureFlags.overlappingNights) -> Bool {
        flag && (display?.hasLinkedFriends ?? false)
    }

    /// The morning debrief's "Sam logged Bar Pisellino. You too? [Add]" lines.
    static func showsMorningSuggestions(flag: Bool = FeatureFlags.overlappingNights) -> Bool { flag }

    /// The line under "You've been added to a night" after an invite link is claimed.
    static func claimedNightMessage(flag: Bool = FeatureFlags.overlappingNights) -> String {
        flag ? "It's in your feed. Add it to your night when you're ready."
             : "It's in your feed. Rank it too when you're ready."
    }
}

extension Notification.Name {
    /// "+ Add to my night" put a friend's stop on your night: `RootView` reloads your nights.
    static let overlapAddedToNight = Notification.Name("LoreOverlapAddedToNight")
}

// MARK: - The service

/// What "+ Add to my night" did: the stop is on your night for that date (made if you had none).
struct AddedToNight: Equatable {
    let nightId: String
    /// yyyy-MM-dd, for "Added to your Friday night".
    let date: String
}

enum OverlapServiceError: Error, Equatable {
    /// The server doesn't have the function yet (its migration isn't applied).
    case missingFunction
    case failed(String)
}

/// One stop's people for `setStopPeople`: every Lore user who was there, by id. People not on Lore
/// yet stay on the night's typed person, as today.
struct StopPeopleWrite: Equatable {
    /// The stop's place in the night (its `sort_order`).
    let sortOrder: Int
    let userIds: [String]
}

protocol OverlapService {
    /// "+ Add to my night": copies a friend's stop (one you were tagged at) onto your night of the
    /// same date, and links the two.
    func addStopToMyNight(sourceNightId: String, stopId: String) async throws -> AddedToNight
    /// A night and its linked copies as the server lets the caller see them; nil when there's
    /// nothing shared.
    func fetchSharedNight(nightId: String) async throws -> OverlapNight?
    /// Who was at each stop of your night: each write is a stop's whole list of Lore users.
    func setStopPeople(nightId: String, stops: [StopPeopleWrite]) async throws
    /// After saving a night: links its stops to friends' stops at the same place and time.
    /// Returns how many linked (0 on any failure).
    @discardableResult
    func linkMyNight(nightId: String) async -> Int
}

enum OverlapServices {
    /// The live service; tests and screenshots pass their own to the models instead.
    static let live: OverlapService = LiveOverlapService()
}

/// The per-stop writes for "New group from here": for each stop (in night order), every Lore user
/// in its group. `set_stop_people` takes a stop's whole list, one call per stop; as `night_tags`
/// rows with `stop_id`, someone with any stop-level tag was at only those stops. Nothing with one
/// group all night: the whole-night tags say it already. People not on Lore stay on the night's
/// typed person, as today.
func stopPeopleWrites(_ groups: NightGroups, icons: [WhoIcon], stops: [StopPeopleDraft]) -> [StopPeopleWrite] {
    guard let byStop = groups.peopleByStop(stopCount: stops.count, everyone: icons.map(\.id)) else { return [] }
    var userIdByKey: [String: String] = [:]
    for icon in icons {
        if case .lore(let friend) = icon.kind { userIdByKey[icon.id] = friend.id }
    }
    return zip(stops, byStop).map { stop, keys in
        StopPeopleWrite(sortOrder: stop.id, userIds: keys.compactMap { userIdByKey[$0] })
    }
}

/// "Never ask twice" and "once": a dismissed suggestion and a shown moment stay that way.
/// Kept on this phone only.
struct OverlapSeen {
    static let key = "overlap.seen"
    var defaults: UserDefaults = .standard

    func contains(_ item: String) -> Bool {
        (defaults.stringArray(forKey: Self.key) ?? []).contains(item)
    }

    func insert(_ item: String) {
        var all = defaults.stringArray(forKey: Self.key) ?? []
        guard !all.contains(item) else { return }
        all.append(item)
        defaults.set(Array(all.suffix(500)), forKey: Self.key)
    }

    func remove(_ item: String) {
        let all = defaults.stringArray(forKey: Self.key) ?? []
        defaults.set(all.filter { $0 != item }, forKey: Self.key)
    }

    /// True the first time only.
    func firstTime(_ item: String) -> Bool {
        guard !contains(item) else { return false }
        insert(item)
        return true
    }
}

/// Quiet retries for a write the user already sees as done (optimistic UI): the first try, then
/// one after each delay. Stops early for a server without the function.
func overlapRetrying<T>(delays: [UInt64], _ work: () async throws -> T) async throws -> T {
    var lastError: Error = OverlapServiceError.failed("Try again.")
    for attempt in 0...delays.count {
        if attempt > 0 { try? await Task.sleep(nanoseconds: delays[attempt - 1]) }
        do {
            return try await work()
        } catch OverlapServiceError.missingFunction {
            throw OverlapServiceError.missingFunction
        } catch {
            lastError = error
        }
    }
    throw lastError
}

// MARK: - Live (Supabase)

/// The server's overlapping-nights functions (#204's `SupabaseAPI` wrappers), mapped to the screens'
/// models. A wrapper answers nil while its function isn't on the server: adding then falls back to
/// Rank it too, and a two-group night's stops fall back to plain `night_tags` rows.
struct LiveOverlapService: OverlapService {
    func addStopToMyNight(sourceNightId: String, stopId: String) async throws -> AddedToNight {
        let row: AddedToMyNight?
        do {
            row = try await SupabaseAPI.shared.addStopToMyNight(sourceStopId: stopId)
        } catch {
            throw OverlapServiceError.failed(plainMessage(error, fallback: "Try again."))
        }
        guard let row else { throw OverlapServiceError.missingFunction }
        // The copied stop arrives unranked: you rank your own night as usual.
        return AddedToNight(nightId: row.nightId, date: "")
    }

    func fetchSharedNight(nightId: String) async throws -> OverlapNight? {
        do {
            return try await SupabaseAPI.shared.fetchSharedNight(nightId: nightId)
                .map { OverlapNight(payload: $0, me: SupabaseAPI.shared.userId) }
        } catch {
            throw OverlapServiceError.failed(plainMessage(error, fallback: "Try again."))
        }
    }

    func setStopPeople(nightId: String, stops: [StopPeopleWrite]) async throws {
        guard !stops.isEmpty else { return }
        do {
            let stopIds = try await SupabaseAPI.shared.serverStopIds(nightId: nightId)
            for write in stops {
                guard let stopId = stopIds[write.sortOrder] else { continue }
                if try await SupabaseAPI.shared.setStopPeople(stopId: stopId, people: write.userIds) == nil {
                    // No set_stop_people yet: the same rule as plain night_tags rows with stop_id.
                    let tags = stops.flatMap { s in s.userIds.map { (userId: $0, sortOrder: s.sortOrder) } }
                    if let problem = await SupabaseAPI.shared.addStopTags(tags, nightId: nightId) {
                        throw OverlapServiceError.failed(problem)
                    }
                    return
                }
            }
        } catch let error as OverlapServiceError {
            throw error
        } catch {
            throw OverlapServiceError.failed(plainMessage(error, fallback: "Try again."))
        }
    }

    func linkMyNight(nightId: String) async -> Int {
        await SupabaseAPI.shared.linkMyNight(nightId: nightId)
    }
}

// MARK: - "+ Add to my night" on a friend's night

/// A friend's night you were tagged on: its stops, and ONE action that adds the ones you were at.
/// Optimistic: the tap shows "Added to your Friday night · Undo" and the moment straight away; the
/// write goes out once the undo window has passed, retrying quietly. If the server doesn't have the
/// function yet, it falls back to Rank it too (the whole night), so you still get the night.
@MainActor
final class AddToMyNightModel: ObservableObject {
    enum Phase: Equatable {
        /// The button: "Add the 2 stops I was at".
        case ready
        /// Shown as added (the write may still be on its way).
        case added
        /// Every quiet retry failed: one obvious next action, "Try again".
        case failed
    }

    @Published private(set) var display: SharedNightDisplay?
    @Published private(set) var loading = false
    @Published private(set) var phase: Phase = .ready
    /// "Added to your Friday night".
    @Published private(set) var message: String?
    /// "You and Sam were both at Bar Pisellino", once, after adding.
    @Published private(set) var moment: OverlapMoment?
    /// Undo is offered until the write goes out.
    @Published private(set) var canUndo = false
    @Published private(set) var error: String?
    /// The server can't add stops yet: use Rank it too instead.
    @Published private(set) var fallbackToRankItToo = false

    let sourceNightId: String
    /// The friend whose night it is, for the title.
    let ownerName: String
    private let service: OverlapService
    private let meId: () -> String?
    /// How long "Undo" stays before the write goes out.
    var undoWindow: UInt64 = 4_000_000_000
    /// Quiet retries after a failed write.
    var retryDelays: [UInt64] = [1_000_000_000, 3_000_000_000]
    /// Stops the server has added, so a retry never sends one twice.
    private var committed: Set<String> = []
    /// Bumped by every add and undo: a write waiting out the undo window goes out only if it's
    /// still the latest.
    private var generation = 0
    /// Your nights should reload (the stops are on yours now).
    var onCommitted: () -> Void = {}

    init(sourceNightId: String, ownerName: String, service: OverlapService = OverlapServices.live,
         meId: @escaping () -> String? = { SupabaseAPI.shared.userId }, preloaded: SharedNightDisplay? = nil) {
        self.sourceNightId = sourceNightId
        self.ownerName = ownerName
        self.service = service
        self.meId = meId
        display = preloaded
        if let preloaded { settle(preloaded) }
    }

    /// The stops you were tagged at, in night order. Stops you weren't at get no control.
    var myStops: [OverlapStop] {
        guard let display else { return [] }
        return display.stops.filter { $0.peopleIds.contains(display.meId) }
    }

    /// The ones not on your night yet: what the button adds.
    var toAdd: [OverlapStop] { myStops.filter { !$0.isOnMyNight } }

    /// "Add the 2 stops I was at".
    var buttonTitle: String { addAllTitle(mine: toAdd.count) }

    func load() async {
        guard display == nil, !loading, let me = meId() else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            if let night = try await service.fetchSharedNight(nightId: sourceNightId) {
                let shown = night.display(for: me)
                display = shown
                settle(shown)
            } else {
                // The server can't show it (no shared_night yet, or the night is gone).
                fallbackToRankItToo = true
            }
        } catch OverlapServiceError.missingFunction {
            fallbackToRankItToo = true
        } catch {
            self.error = "Couldn't load this night."
        }
    }

    /// Every stop you were at is already on your night.
    private func settle(_ d: SharedNightDisplay) {
        if !myStops.isEmpty && toAdd.isEmpty {
            phase = .added
            message = addedToNightMessage(date: d.date)
        }
    }

    /// The one action. Shows as added at once, then writes after the undo window.
    func addAll() async {
        guard phase != .added, !toAdd.isEmpty, let display else { return }
        phase = .added
        error = nil
        message = addedToNightMessage(date: display.date)
        moment = display.moment
        canUndo = true
        generation += 1
        let mine = generation
        if undoWindow > 0 { try? await Task.sleep(nanoseconds: undoWindow) }
        guard mine == generation, phase == .added else { return }
        canUndo = false
        await commit()
    }

    /// "Undo": nothing was written yet.
    func undo() {
        guard canUndo else { return }
        generation += 1
        canUndo = false
        phase = .ready
        message = nil
        moment = nil
    }

    private func commit() async {
        for stop in toAdd where !committed.contains(stop.id) {
            do {
                _ = try await overlapRetrying(delays: retryDelays) {
                    try await self.service.addStopToMyNight(sourceNightId: self.sourceNightId,
                                                            stopId: stop.addStopId ?? stop.id)
                }
                committed.insert(stop.id)
            } catch OverlapServiceError.missingFunction {
                phase = .ready
                message = nil
                moment = nil
                fallbackToRankItToo = true
                return
            } catch {
                phase = .failed
                message = nil
                self.error = "Couldn't add them yet."
                return
            }
        }
        onCommitted()
    }
}

// MARK: - The shared section of your night page

/// Loads what you see of a night's linked copies. Nothing (and the page as today) when there's no
/// one else on it, the server can't say, or the flag is off.
@MainActor
final class SharedNightModel: ObservableObject {
    @Published private(set) var display: SharedNightDisplay?
    private let service: OverlapService

    init(service: OverlapService = OverlapServices.live, preloaded: SharedNightDisplay? = nil) {
        self.service = service
        display = preloaded
    }

    func load(nightId: String, meId: String?, flag: Bool = FeatureFlags.overlappingNights) async {
        guard flag, let meId else { display = nil; return }
        guard let night = try? await service.fetchSharedNight(nightId: nightId) else { return }
        let shown = night.display(for: meId)
        display = shown.hasLinkedFriends ? shown : nil
    }
}

// MARK: - Morning suggestions

/// "Sam logged Bar Pisellino. You too? [Add]" on the morning debrief: stops friends logged and
/// tagged you at that aren't on your night. Add is optimistic (with Undo); "Not me" never comes
/// back for that stop.
@MainActor
final class MorningSuggestionsModel: ObservableObject {
    /// What just happened to a suggestion, with Undo while it lasts.
    struct Done: Equatable {
        enum Kind: Equatable { case added, hidden }
        let kind: Kind
        let suggestion: OverlapSuggestion
        /// "Added to your Friday night".
        let message: String
        /// Until the write goes out.
        var canUndo = true
    }

    @Published private(set) var suggestions: [OverlapSuggestion]
    @Published private(set) var done: Done?
    /// A quiet note when an add couldn't go out: the suggestion is back with its Add button.
    @Published private(set) var note: String?
    private let service: OverlapService
    private let seen: OverlapSeen
    var undoWindow: UInt64 = 4_000_000_000
    var retryDelays: [UInt64] = [1_000_000_000, 3_000_000_000]
    private var generation = 0

    init(service: OverlapService = OverlapServices.live, preloaded: [OverlapSuggestion] = [],
         seen: OverlapSeen = OverlapSeen()) {
        self.service = service
        self.seen = seen
        suggestions = preloaded
    }

    static func notMeKey(_ s: OverlapSuggestion) -> String { "not-me:" + s.stopId.lowercased() }

    func load(myNightId: String, myStopNames: [String], meId: String?,
              flag: Bool = FeatureFlags.overlappingNights) async {
        guard OverlapUI.showsMorningSuggestions(flag: flag), let meId,
              let night = try? await service.fetchSharedNight(nightId: myNightId) else { return }
        suggestions = overlapSuggestions(night, meId: meId, myStopNames: Set(myStopNames))
            .filter { !seen.contains(Self.notMeKey($0)) }
    }

    /// [Add]: gone from the list at once, written after the undo window, retried quietly.
    func accept(_ s: OverlapSuggestion) async {
        guard suggestions.contains(s) else { return }
        suggestions.removeAll { $0.id == s.id }
        note = nil
        done = Done(kind: .added, suggestion: s, message: addedToNightMessage(date: s.date))
        generation += 1
        let mine = generation
        if undoWindow > 0 { try? await Task.sleep(nanoseconds: undoWindow) }
        guard mine == generation else { return }
        if done?.suggestion == s { done?.canUndo = false }
        do {
            _ = try await overlapRetrying(delays: retryDelays) {
                try await self.service.addStopToMyNight(sourceNightId: s.sourceNightId, stopId: s.stopId)
            }
        } catch {
            // No dead end: the line comes back with its Add button.
            if done?.suggestion == s { done = nil }
            suggestions.append(s)
            note = "Couldn't add \(s.placeName) yet."
        }
    }

    /// "Not me": hidden for good (never asked twice), with Undo.
    func dismiss(_ s: OverlapSuggestion) {
        suggestions.removeAll { $0.id == s.id }
        seen.insert(Self.notMeKey(s))
        generation += 1
        done = Done(kind: .hidden, suggestion: s, message: "Hidden")
    }

    /// Undo the last add (before it went out) or "Not me".
    func undo() {
        guard let d = done, d.canUndo else { return }
        generation += 1
        done = nil
        if d.kind == .hidden { seen.remove(Self.notMeKey(d.suggestion)) }
        if !suggestions.contains(d.suggestion) { suggestions.insert(d.suggestion, at: 0) }
    }
}

// MARK: - Fakes (tests and screenshots, no network)

/// An `OverlapService` that answers from memory and records what it was asked.
final class FakeOverlapService: OverlapService {
    var nights: [String: OverlapNight] = [:]
    var date = "2026-12-11"
    /// Every call throws `missingFunction`, like a server without the migration.
    var missingFunctions = false
    var failAdds = false
    private(set) var added: [(nightId: String, stopId: String)] = []
    private(set) var stopPeople: [String: [StopPeopleWrite]] = [:]
    private(set) var fetches = 0
    private(set) var linked: [String] = []
    /// What `linkMyNight` answers: how many stops linked.
    var linkCount = 1
    /// Adds that fail before one goes through (quiet retries).
    var failAddsFirst = 0

    init(nights: [OverlapNight] = []) {
        for n in nights { self.nights[n.nightId] = n }
    }

    func addStopToMyNight(sourceNightId: String, stopId: String) async throws -> AddedToNight {
        if missingFunctions { throw OverlapServiceError.missingFunction }
        if failAdds { throw OverlapServiceError.failed("offline") }
        if failAddsFirst > 0 {
            failAddsFirst -= 1
            throw OverlapServiceError.failed("offline")
        }
        added.append((sourceNightId, stopId))
        return AddedToNight(nightId: "my-night", date: date)
    }

    func fetchSharedNight(nightId: String) async throws -> OverlapNight? {
        fetches += 1
        if missingFunctions { throw OverlapServiceError.missingFunction }
        return nights[nightId]
    }

    func setStopPeople(nightId: String, stops: [StopPeopleWrite]) async throws {
        if missingFunctions { throw OverlapServiceError.missingFunction }
        stopPeople[nightId] = stops
    }

    func linkMyNight(nightId: String) async -> Int {
        linked.append(nightId)
        return linkCount
    }
}

/// Made-up nights for screenshots and tests: no real people.
enum OverlapDemo {
    static let me = "0de00000-0000-4000-8000-0000000000c0"
    static let sam = "0de00000-0000-4000-8000-0000000000c1"
    static let ben = "0de00000-0000-4000-8000-0000000000c2"
    static let maya = "0de00000-0000-4000-8000-0000000000c3"
    static let mom = "0de00000-0000-4000-8000-0000000000c4"
    static let dad = "0de00000-0000-4000-8000-0000000000c5"
    static let kemi = "0de00000-0000-4000-8000-0000000000c6"

    /// Sat, Dec 12: you get there late, Ben leaves early, Sam goes on alone, Maya joins last.
    static let diverging = OverlapNight(
        nightId: "0de00000-0000-4000-8000-0000000000d1", title: "Pisellino, then Pacha", date: "2026-12-12",
        ownerId: me,
        people: [OverlapPerson(id: me, name: "Riley", isMe: true, rankPosition: 2, rankedNightCount: 24),
                 OverlapPerson(id: sam, name: "Sam", rankPosition: 1, rankedNightCount: 31),
                 OverlapPerson(id: ben, name: "Ben", rankPosition: 9, rankedNightCount: 40),
                 OverlapPerson(id: maya, name: "Maya", rankPosition: 4, rankedNightCount: 9)],
        stops: [OverlapStop(id: "d-dante", name: "Dante", category: .drinks, timeMinutes: 20 * 60 + 30,
                                peopleIds: [sam, ben], addedBy: sam),
                OverlapStop(id: "d-pisellino", name: "Bar Pisellino", category: .drinks, timeMinutes: 22 * 60 + 15,
                                peopleIds: [sam, ben, me], addedBy: me),
                OverlapStop(id: "d-lebain", name: "Le Bain", category: .drinks, timeMinutes: 23 * 60 + 20,
                                peopleIds: [sam, me], addedBy: me),
                OverlapStop(id: "d-joes", name: "Joe's Pizza", category: .dinner, timeMinutes: 50,
                                peopleIds: [sam], addedBy: sam),
                OverlapStop(id: "d-pacha", name: "Pacha", category: .club, timeMinutes: 75,
                                peopleIds: [me, maya], addedBy: me)])

    /// Halloween: everyone at every stop.
    static let together = OverlapNight(
        nightId: "0de00000-0000-4000-8000-0000000000d2", title: "Halloween", date: "2026-10-31", ownerId: sam,
        people: [OverlapPerson(id: me, name: "Riley", isMe: true, rankPosition: 1, rankedNightCount: 24),
                 OverlapPerson(id: sam, name: "Sam", rankPosition: 1, rankedNightCount: 31),
                 OverlapPerson(id: ben, name: "Ben", rankPosition: 3, rankedNightCount: 40),
                 OverlapPerson(id: maya, name: "Maya", rankPosition: 2, rankedNightCount: 9)],
        stops: [OverlapStop(id: "h-lucien", name: "Lucien", category: .dinner, timeMinutes: 19 * 60 + 30,
                                peopleIds: [me, sam, ben, maya], addedBy: sam),
                OverlapStop(id: "h-dante", name: "Dante", category: .drinks, timeMinutes: 22 * 60,
                                peopleIds: [me, sam, ben, maya], addedBy: sam),
                OverlapStop(id: "h-insa", name: "Insa", category: .club, timeMinutes: 23 * 60 + 45,
                                peopleIds: [me, sam, ben, maya], addedBy: sam)])

    /// Dinner with Mom and Dad, then Pacha and Joe's Pizza with Sam and Ben.
    static let twoGroups = OverlapNight(
        nightId: "0de00000-0000-4000-8000-0000000000d3", title: "Dad's 60th, then Pacha", date: "2026-12-05",
        ownerId: me,
        people: [OverlapPerson(id: me, name: "Riley", isMe: true, rankPosition: 3, rankedNightCount: 24),
                 OverlapPerson(id: mom, name: "Mom", hasOwnNight: false),
                 OverlapPerson(id: dad, name: "Dad", hasOwnNight: false),
                 OverlapPerson(id: sam, name: "Sam", rankPosition: 2, rankedNightCount: 31),
                 OverlapPerson(id: ben, name: "Ben", rankPosition: 7, rankedNightCount: 40)],
        stops: [OverlapStop(id: "g-lucien", name: "Lucien", category: .dinner, timeMinutes: 19 * 60,
                                peopleIds: [me, mom, dad], addedBy: me),
                OverlapStop(id: "g-pacha", name: "Pacha", category: .club, timeMinutes: 23 * 60,
                                peopleIds: [me, sam, ben], addedBy: me),
                OverlapStop(id: "g-joes", name: "Joe's Pizza", category: .dinner, timeMinutes: 2 * 60,
                                peopleIds: [me, sam, ben], addedBy: me)])

    /// Sam's night, which tagged you at two of its four stops.
    static let samsNight = OverlapNight(
        nightId: "0de00000-0000-4000-8000-0000000000d4", title: "Saturday, again", date: "2026-12-12", ownerId: sam,
        people: [OverlapPerson(id: sam, name: "Sam", rankPosition: 1, rankedNightCount: 31),
                 OverlapPerson(id: ben, name: "Ben"),
                 OverlapPerson(id: me, name: "Riley", isMe: true, hasOwnNight: false)],
        stops: [OverlapStop(id: "s-dante", name: "Dante", category: .drinks, timeMinutes: 20 * 60 + 30,
                                peopleIds: [sam, ben], addedBy: sam),
                OverlapStop(id: "s-pisellino", name: "Bar Pisellino", category: .drinks, timeMinutes: 22 * 60 + 15,
                                peopleIds: [sam, ben, me], addedBy: sam),
                OverlapStop(id: "s-lebain", name: "Le Bain", category: .drinks, timeMinutes: 23 * 60 + 20,
                                peopleIds: [sam, me], addedBy: sam),
                OverlapStop(id: "s-joes", name: "Joe's Pizza", category: .dinner, timeMinutes: 50,
                                peopleIds: [sam], addedBy: sam)])

    /// Kemi's 30th: a house party you were tagged at.
    static let kemisNight = OverlapNight(
        nightId: "0de00000-0000-4000-8000-0000000000d5", title: "Kemi's 30th", date: "2026-11-28", ownerId: kemi,
        people: [OverlapPerson(id: kemi, name: "Kemi"), OverlapPerson(id: sam, name: "Sam"),
                 OverlapPerson(id: ben, name: "Ben"),
                 OverlapPerson(id: me, name: "Riley", isMe: true, hasOwnNight: false)],
        stops: [OverlapStop(id: "k-place", name: "Kemi's place", category: .other, area: "Bed-Stuy",
                                timeMinutes: 21 * 60, peopleIds: [kemi, sam, ben, me], addedBy: kemi,
                                isPrivatePlace: true, privateKind: "House party")])

    static let suggestion = OverlapSuggestion(sourceNightId: samsNight.nightId, stopId: "s-pisellino",
                                              friendName: "Sam", placeName: "Bar Pisellino",
                                              timeMinutes: 22 * 60 + 15, date: samsNight.date)
}
