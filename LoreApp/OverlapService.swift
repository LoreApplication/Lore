import Foundation
import LoreCore

// Overlapping nights, app side (behind `FeatureFlags.overlappingNights`, off). The server work goes
// through `OverlapService`, so screens, tests and screenshots can run on fakes with no network.
// The pure rules (who was at each stop, what a viewer sees, lanes, the rank rule) are in LoreCore's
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

    /// "Not everyone at every stop?" under "Who was there?": only with two stops or more.
    static func offersPerStopPeople(stopCount: Int, flag: Bool = FeatureFlags.overlappingNights) -> Bool {
        flag && stopCount >= 2
    }

    /// The night page's people, rank chips and night map row: only for a night with linked friends.
    static func showsSharedSection(_ display: SharedNightDisplay?, flag: Bool = FeatureFlags.overlappingNights) -> Bool {
        flag && (display?.hasLinkedFriends ?? false)
    }

    /// The morning debrief's "Sam logged Pacha at 11:40 PM. You too?" cards.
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

/// One stop's people for `setStopPeople`: Lore users by id. People not on Lore yet stay on the
/// night's typed person, as today.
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
    func fetchSharedNight(nightId: String) async throws -> SharedNight?
    /// Who was at each stop of your night, for people who weren't at every stop.
    func setStopPeople(nightId: String, stops: [StopPeopleWrite]) async throws
}

enum OverlapServices {
    /// The live service; tests and screenshots pass their own to the models instead.
    static let live: OverlapService = LiveOverlapService()
}

/// The per-stop writes for a plan: for each Lore user not at every stop, a row for each stop they
/// were at (`night_tags` with `stop_id`). Everyone at every stop keeps their whole-night tag only.
/// Nothing when the plan says everyone was everywhere. `sortOrders[i]` is the saved place of the
/// plan's stop `i` (the plan is in night order); without it the two are the same.
func stopPeopleWrites(_ plan: StopPeoplePlan, icons: [WhoIcon], sortOrders: [Int]? = nil) -> [StopPeopleWrite] {
    guard !plan.isEveryoneEverywhere else { return [] }
    var userIdByKey: [String: String] = [:]
    for icon in icons {
        if case .lore(let friend) = icon.kind { userIdByKey[icon.id] = friend.id }
    }
    let partial = plan.everyone.filter { key in
        (0..<plan.stopCount).contains { !plan.isThere(key, at: $0) }
    }
    return (0..<plan.stopCount).compactMap { i in
        let ids = plan.orderedPeople(at: i).filter { partial.contains($0) }.compactMap { userIdByKey[$0] }
        let order = sortOrders.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? i
        return ids.isEmpty ? nil : StopPeopleWrite(sortOrder: order, userIds: ids)
    }
}

// MARK: - Live (Supabase)

/// The server's answer to `fetch_shared_night`.
struct SBSharedNight: Decodable {
    struct Person: Decodable {
        let userId: String?
        let name: String?
        let avatarUrl: String?
        let isPrivate: Bool?
        let hasOwnNight: Bool?
        let rankPosition: Int?
        let rankedCount: Int?
        enum CodingKeys: String, CodingKey {
            case name
            case userId = "user_id"
            case avatarUrl = "avatar_url"
            case isPrivate = "is_private"
            case hasOwnNight = "has_own_night"
            case rankPosition = "rank_position"
            case rankedCount = "ranked_count"
        }
    }
    struct Stop: Decodable {
        let id: String
        let name: String
        let category: String?
        let area: String?
        let timeMinutes: Int?
        let people: [String]?
        let addedBy: String?
        let placeKind: String?
        enum CodingKeys: String, CodingKey {
            case id, name, category, area, people
            case timeMinutes = "time_minutes"
            case addedBy = "added_by"
            case placeKind = "place_kind"
        }
    }
    let nightId: String
    let title: String?
    let date: String?
    let ownerId: String?
    let people: [Person]?
    let stops: [Stop]?
    enum CodingKeys: String, CodingKey {
        case title, date, people, stops
        case nightId = "night_id"
        case ownerId = "owner_id"
    }

    /// Private copies come with no id: each gets a made-up one, so they count but never match.
    func toSharedNight(me: String?) -> SharedNight {
        let meKey = me?.lowercased()
        let shownPeople: [SharedNightPerson] = (people ?? []).enumerated().map { i, p in
            let id = p.userId ?? "private-\(i)"
            return SharedNightPerson(id: id, name: p.name ?? "", avatarUrl: p.avatarUrl,
                                     isMe: id.lowercased() == meKey,
                                     isPrivateCopy: p.isPrivate ?? (p.userId == nil),
                                     hasOwnNight: p.hasOwnNight ?? true,
                                     rankPosition: p.rankPosition, rankedNightCount: p.rankedCount)
        }
        let shownStops: [SharedNightStop] = (stops ?? []).map { s in
            SharedNightStop(id: s.id, name: s.name, category: Category(rawValue: s.category ?? "") ?? .other,
                            area: s.area, timeMinutes: s.timeMinutes, peopleIds: s.people ?? [],
                            addedBy: s.addedBy, isPrivatePlace: s.placeKind == "private",
                            privateKind: s.placeKind == "private" ? "Private place" : nil)
        }
        return SharedNight(nightId: nightId, title: title ?? "", date: date ?? "", ownerId: ownerId ?? "",
                           people: shownPeople, stops: shownStops)
    }
}

struct LiveOverlapService: OverlapService {
    private struct AddedRow: Decodable {
        let nightId: String
        let date: String?
        enum CodingKeys: String, CodingKey {
            case date
            case nightId = "night_id"
        }
    }

    private func mapped<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as SupabaseAPI.Err where error.isMissingFunction {
            throw OverlapServiceError.missingFunction
        } catch {
            throw OverlapServiceError.failed(plainMessage(error, fallback: "Try again."))
        }
    }

    func addStopToMyNight(sourceNightId: String, stopId: String) async throws -> AddedToNight {
        try await mapped {
            let data = try await SupabaseAPI.shared.overlapRPC("add_stop_to_my_night",
                                                               body: ["p_night_id": sourceNightId, "p_stop_id": stopId])
            let row = try JSONDecoder().decode(AddedRow.self, from: data)
            return AddedToNight(nightId: row.nightId, date: row.date ?? "")
        }
    }

    func fetchSharedNight(nightId: String) async throws -> SharedNight? {
        guard SupabaseAPI.isUUID(nightId) else { return nil }
        return try await mapped {
            let data = try await SupabaseAPI.shared.overlapRPC("fetch_shared_night", body: ["p_night_id": nightId])
            if data.isEmpty || String(data: data, encoding: .utf8) == "null" { return nil }
            return try JSONDecoder().decode(SBSharedNight.self, from: data)
                .toSharedNight(me: SupabaseAPI.shared.userId)
        }
    }

    func setStopPeople(nightId: String, stops: [StopPeopleWrite]) async throws {
        let tags = stops.flatMap { s in s.userIds.map { (userId: $0, sortOrder: s.sortOrder) } }
        if let problem = await SupabaseAPI.shared.addStopTags(tags, nightId: nightId) {
            throw OverlapServiceError.failed(problem)
        }
    }
}

// MARK: - "+ Add to my night" on a friend's night

/// A friend's night you were tagged on: its stops, which ones you were at, and adding them to your
/// night one by one or all at once. If the server doesn't have the function yet, it falls back to
/// Rank it too (the whole night), so you still get the night.
@MainActor
final class AddToMyNightModel: ObservableObject {
    enum StopState: Equatable {
        case idle, adding, added
        case failed(String)
    }

    @Published private(set) var display: SharedNightDisplay?
    @Published private(set) var loading = false
    @Published private(set) var states: [String: StopState] = [:]
    /// "Added to your Friday night", after an add.
    @Published private(set) var message: String?
    @Published private(set) var error: String?
    /// The server can't add stops yet: use Rank it too instead.
    @Published private(set) var fallbackToRankItToo = false

    let sourceNightId: String
    /// The friend whose night it is, for "You were at 2 of Sam's stops".
    let ownerName: String
    private let service: OverlapService
    private let meId: () -> String?

    init(sourceNightId: String, ownerName: String, service: OverlapService = OverlapServices.live,
         meId: @escaping () -> String? = { SupabaseAPI.shared.userId }, preloaded: SharedNightDisplay? = nil) {
        self.sourceNightId = sourceNightId
        self.ownerName = ownerName
        self.service = service
        self.meId = meId
        display = preloaded
    }

    /// The stops you were tagged at, in night order.
    var myStops: [SharedNightStop] {
        guard let display else { return [] }
        return display.stops.filter { $0.peopleIds.contains(display.meId) }
    }

    var headline: String {
        addToMyNightHeadline(ownerName: ownerName, mine: myStops.count, total: display?.stops.count ?? 0)
    }

    /// True once every stop you were at is on your night.
    var allAdded: Bool { !myStops.isEmpty && myStops.allSatisfy { states[$0.id] == .added } }

    func state(of stop: SharedNightStop) -> StopState { states[stop.id] ?? .idle }

    func load() async {
        guard display == nil, !loading, let me = meId() else { return }
        loading = true
        defer { loading = false }
        do {
            display = try await service.fetchSharedNight(nightId: sourceNightId)?.display(for: me)
        } catch OverlapServiceError.missingFunction {
            fallbackToRankItToo = true
        } catch {
            self.error = "Couldn't load this night. Try again."
        }
    }

    /// "Add all the stops I was at".
    func addAll() async {
        await add(myStops.filter { states[$0.id] != .added })
    }

    /// One stop's "+ Add to my night".
    func add(_ stops: [SharedNightStop]) async {
        var lastDate: String?
        for stop in stops where states[stop.id] != .adding && states[stop.id] != .added {
            states[stop.id] = .adding
            do {
                let added = try await service.addStopToMyNight(sourceNightId: sourceNightId, stopId: stop.id)
                states[stop.id] = .added
                lastDate = added.date.isEmpty ? (display?.date ?? "") : added.date
            } catch OverlapServiceError.missingFunction {
                states[stop.id] = .idle
                fallbackToRankItToo = true
                return
            } catch {
                states[stop.id] = .failed("Couldn't add it. Try again.")
            }
        }
        if let lastDate { message = addedToNightMessage(date: lastDate) }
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

/// "Sam logged Pacha at 11:40 PM. You too?" on the morning debrief: stops friends logged and tagged
/// you at that aren't on your night. One tap adds one.
@MainActor
final class MorningSuggestionsModel: ObservableObject {
    @Published private(set) var suggestions: [OverlapSuggestion]
    @Published private(set) var message: String?
    @Published private(set) var busy: Set<String> = []
    private let service: OverlapService

    init(service: OverlapService = OverlapServices.live, preloaded: [OverlapSuggestion] = []) {
        self.service = service
        suggestions = preloaded
    }

    func load(myNightId: String, myStopNames: [String], meId: String?) async {
        guard OverlapUI.showsMorningSuggestions(), let meId,
              let night = try? await service.fetchSharedNight(nightId: myNightId) else { return }
        suggestions = overlapSuggestions(night, meId: meId, myStopNames: Set(myStopNames))
    }

    func accept(_ s: OverlapSuggestion) async {
        guard !busy.contains(s.id) else { return }
        busy.insert(s.id)
        defer { busy.remove(s.id) }
        do {
            let added = try await service.addStopToMyNight(sourceNightId: s.sourceNightId, stopId: s.stopId)
            suggestions.removeAll { $0.id == s.id }
            message = addedToNightMessage(date: added.date)
        } catch {
            message = "Couldn't add \(s.placeName). Try again."
        }
    }

    /// "Not me".
    func dismiss(_ s: OverlapSuggestion) {
        suggestions.removeAll { $0.id == s.id }
    }
}

// MARK: - Fakes (tests and screenshots, no network)

/// An `OverlapService` that answers from memory and records what it was asked.
final class FakeOverlapService: OverlapService {
    var nights: [String: SharedNight] = [:]
    var date = "2026-12-11"
    /// Every call throws `missingFunction`, like a server without the migration.
    var missingFunctions = false
    var failAdds = false
    private(set) var added: [(nightId: String, stopId: String)] = []
    private(set) var stopPeople: [String: [StopPeopleWrite]] = [:]
    private(set) var fetches = 0

    init(nights: [SharedNight] = []) {
        for n in nights { self.nights[n.nightId] = n }
    }

    func addStopToMyNight(sourceNightId: String, stopId: String) async throws -> AddedToNight {
        if missingFunctions { throw OverlapServiceError.missingFunction }
        if failAdds { throw OverlapServiceError.failed("offline") }
        added.append((sourceNightId, stopId))
        return AddedToNight(nightId: "my-night", date: date)
    }

    func fetchSharedNight(nightId: String) async throws -> SharedNight? {
        fetches += 1
        if missingFunctions { throw OverlapServiceError.missingFunction }
        return nights[nightId]
    }

    func setStopPeople(nightId: String, stops: [StopPeopleWrite]) async throws {
        if missingFunctions { throw OverlapServiceError.missingFunction }
        stopPeople[nightId] = stops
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
    static let diverging = SharedNight(
        nightId: "0de00000-0000-4000-8000-0000000000d1", title: "Pisellino, then Pacha", date: "2026-12-12",
        ownerId: me,
        people: [SharedNightPerson(id: me, name: "Riley", isMe: true, rankPosition: 2, rankedNightCount: 24),
                 SharedNightPerson(id: sam, name: "Sam", rankPosition: 1, rankedNightCount: 31),
                 SharedNightPerson(id: ben, name: "Ben", rankPosition: 9, rankedNightCount: 40),
                 SharedNightPerson(id: maya, name: "Maya", rankPosition: 4, rankedNightCount: 9)],
        stops: [SharedNightStop(id: "d-dante", name: "Dante", category: .drinks, timeMinutes: 20 * 60 + 30,
                                peopleIds: [sam, ben], addedBy: sam),
                SharedNightStop(id: "d-pisellino", name: "Bar Pisellino", category: .drinks, timeMinutes: 22 * 60 + 15,
                                peopleIds: [sam, ben, me], addedBy: me),
                SharedNightStop(id: "d-lebain", name: "Le Bain", category: .drinks, timeMinutes: 23 * 60 + 20,
                                peopleIds: [sam, me], addedBy: me),
                SharedNightStop(id: "d-joes", name: "Joe's Pizza", category: .dinner, timeMinutes: 50,
                                peopleIds: [sam], addedBy: sam),
                SharedNightStop(id: "d-pacha", name: "Pacha", category: .club, timeMinutes: 75,
                                peopleIds: [me, maya], addedBy: me)])

    /// Halloween: everyone at every stop.
    static let together = SharedNight(
        nightId: "0de00000-0000-4000-8000-0000000000d2", title: "Halloween", date: "2026-10-31", ownerId: sam,
        people: [SharedNightPerson(id: me, name: "Riley", isMe: true, rankPosition: 1, rankedNightCount: 24),
                 SharedNightPerson(id: sam, name: "Sam", rankPosition: 1, rankedNightCount: 31),
                 SharedNightPerson(id: ben, name: "Ben", rankPosition: 3, rankedNightCount: 40),
                 SharedNightPerson(id: maya, name: "Maya", rankPosition: 2, rankedNightCount: 9)],
        stops: [SharedNightStop(id: "h-lucien", name: "Lucien", category: .dinner, timeMinutes: 19 * 60 + 30,
                                peopleIds: [me, sam, ben, maya], addedBy: sam),
                SharedNightStop(id: "h-dante", name: "Dante", category: .drinks, timeMinutes: 22 * 60,
                                peopleIds: [me, sam, ben, maya], addedBy: sam),
                SharedNightStop(id: "h-insa", name: "Insa", category: .club, timeMinutes: 23 * 60 + 45,
                                peopleIds: [me, sam, ben, maya], addedBy: sam)])

    /// Dinner with Mom and Dad, then Pacha and Joe's Pizza with Sam and Ben.
    static let twoGroups = SharedNight(
        nightId: "0de00000-0000-4000-8000-0000000000d3", title: "Dad's 60th, then Pacha", date: "2026-12-05",
        ownerId: me,
        people: [SharedNightPerson(id: me, name: "Riley", isMe: true, rankPosition: 3, rankedNightCount: 24),
                 SharedNightPerson(id: mom, name: "Mom", hasOwnNight: false),
                 SharedNightPerson(id: dad, name: "Dad", hasOwnNight: false),
                 SharedNightPerson(id: sam, name: "Sam", rankPosition: 2, rankedNightCount: 31),
                 SharedNightPerson(id: ben, name: "Ben", rankPosition: 7, rankedNightCount: 40)],
        stops: [SharedNightStop(id: "g-lucien", name: "Lucien", category: .dinner, timeMinutes: 19 * 60,
                                peopleIds: [me, mom, dad], addedBy: me),
                SharedNightStop(id: "g-pacha", name: "Pacha", category: .club, timeMinutes: 23 * 60,
                                peopleIds: [me, sam, ben], addedBy: me),
                SharedNightStop(id: "g-joes", name: "Joe's Pizza", category: .dinner, timeMinutes: 2 * 60,
                                peopleIds: [me, sam, ben], addedBy: me)])

    /// Sam's night, which tagged you at two of its four stops.
    static let samsNight = SharedNight(
        nightId: "0de00000-0000-4000-8000-0000000000d4", title: "Saturday, again", date: "2026-12-12", ownerId: sam,
        people: [SharedNightPerson(id: sam, name: "Sam", rankPosition: 1, rankedNightCount: 31),
                 SharedNightPerson(id: ben, name: "Ben"),
                 SharedNightPerson(id: me, name: "Riley", isMe: true, hasOwnNight: false)],
        stops: [SharedNightStop(id: "s-dante", name: "Dante", category: .drinks, timeMinutes: 20 * 60 + 30,
                                peopleIds: [sam, ben], addedBy: sam),
                SharedNightStop(id: "s-pisellino", name: "Bar Pisellino", category: .drinks, timeMinutes: 22 * 60 + 15,
                                peopleIds: [sam, ben, me], addedBy: sam),
                SharedNightStop(id: "s-lebain", name: "Le Bain", category: .drinks, timeMinutes: 23 * 60 + 20,
                                peopleIds: [sam, me], addedBy: sam),
                SharedNightStop(id: "s-joes", name: "Joe's Pizza", category: .dinner, timeMinutes: 50,
                                peopleIds: [sam], addedBy: sam)])

    /// Kemi's 30th: a house party you were tagged at.
    static let kemisNight = SharedNight(
        nightId: "0de00000-0000-4000-8000-0000000000d5", title: "Kemi's 30th", date: "2026-11-28", ownerId: kemi,
        people: [SharedNightPerson(id: kemi, name: "Kemi"), SharedNightPerson(id: sam, name: "Sam"),
                 SharedNightPerson(id: ben, name: "Ben"),
                 SharedNightPerson(id: me, name: "Riley", isMe: true, hasOwnNight: false)],
        stops: [SharedNightStop(id: "k-place", name: "Kemi's place", category: .other, area: "Bed-Stuy",
                                timeMinutes: 21 * 60, peopleIds: [kemi, sam, ben, me], addedBy: kemi,
                                isPrivatePlace: true, privateKind: "House party")])

    static let suggestion = OverlapSuggestion(sourceNightId: samsNight.nightId, stopId: "s-pisellino",
                                              friendName: "Sam", placeName: "Bar Pisellino",
                                              timeMinutes: 22 * 60 + 15)
}
