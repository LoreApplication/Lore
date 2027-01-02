import Foundation
import LoreCore

// Overlapping nights, app side (behind `LaunchFlags.overlappingNights`, on). The server work goes
// through `OverlapService`, so screens, tests and screenshots can run on fakes with no network.
// The pure rules (who was at each stop, what a viewer sees, the story, the rank rule) are in LoreCore's
// OverlappingNights.swift.

// MARK: - Which screens use it

/// Every place the flag changes a screen asks here, so a test can check that with the flag off
/// each screen keeps its old view. `flag` is the feature flag unless a test or screenshot passes one.
enum OverlapUI {
    /// Where "I was there" goes on a night you're on. Your photos of it come first either way.
    enum WasThereRoute: Equatable {
        /// Ranking it, as a night of your own.
        case rank
        /// You have a night of your own that date already: the stops you were at go on it.
        case addToMyNight
    }

    static func wasThereRoute(nightDate: String?, in db: AppDatabase,
                              flag: Bool = LaunchFlags.overlappingNights,
                              friendStops: [SharedNightJoinStop] = [],
                              excluding: String? = nil) -> WasThereRoute {
        guard flag else { return .rank }
        let own = ownNightId(on: nightDate, in: db, friendStops: friendStops, excluding: excluding)
        return own == nil ? .rank : .addToMyNight
    }

    /// The night of yours on `nightDate`, if you already logged one. Two that date: the one that
    /// shares a place with the friend's night, else the greater time overlap, else the latest-started.
    static func ownNightId(on nightDate: String?, in db: AppDatabase,
                           friendStops: [SharedNightJoinStop] = [],
                           excluding: String? = nil) -> String? {
        SharedNightJoin.ownNightId(on: nightDate, nights: joinNights(in: db),
                                   friendStops: friendStops, excluding: excluding)
    }

    /// Stops of one of your nights.
    static func stops(of nightId: String?, in db: AppDatabase) -> [SharedNightJoinStop] {
        guard let nightId, let evening = db.evenings[nightId] ?? db.evenings[nightId.lowercased()] else { return [] }
        return evening.stopIds.compactMap { sid in
            guard let v = db.items[sid] else { return nil }
            return SharedNightJoinStop(name: v.name, timeMinutes: v.timeMinutes, category: v.category.rawValue,
                                       area: v.area, latitude: v.latitude, longitude: v.longitude, subtype: v.subtype)
        }
    }

    /// Stops of your night that date, for merging onto a friend's shorter night and for finding photos.
    static func ownStops(on nightDate: String?, in db: AppDatabase,
                         friendStops: [SharedNightJoinStop] = [],
                         excluding: String? = nil) -> [SharedNightJoinStop] {
        stops(of: ownNightId(on: nightDate, in: db, friendStops: friendStops, excluding: excluding), in: db)
    }

    static func joinStops(_ stops: [FeedStop]) -> [SharedNightJoinStop] {
        stops.map {
            SharedNightJoinStop(name: $0.name, timeMinutes: $0.timeMinutes, category: $0.category.rawValue,
                                area: $0.area, latitude: $0.latitude, longitude: $0.longitude, subtype: $0.subtype)
        }
    }

    static func joinNights(in db: AppDatabase) -> [SharedNightJoinNight] {
        db.evenings.values.map { evening in
            SharedNightJoinNight(id: evening.id, date: evening.date, stops: stops(of: evening.id, in: db))
        }
    }

    /// The short copy from the old join, and your own night that date with extra stops.
    static func brokenJoin(copyId: String?, post: FeedPost, in db: AppDatabase) -> (copyId: String, ownNightId: String)? {
        let friend = joinStops(post.stops)
        let own = ownNightId(on: post.nightDate, in: db, friendStops: friend, excluding: copyId)
        switch SharedNightJoin.route(knownCopy: copyId, ownNightId: own,
                                     copyStops: stops(of: copyId, in: db),
                                     ownStops: stops(of: own, in: db)) {
        case .repairOwnNight(let nightId):
            guard let copyId else { return nil }
            return (copyId, nightId)
        default:
            return nil
        }
    }

    /// Puts the union of the short copy and your night onto your night, in time order.
    /// Places already on yours stay. A place only on the copy is cloned onto yours.
    @discardableResult
    static func repairBrokenJoin(copyId: String, ownNightId: String, in db: inout AppDatabase) -> [String] {
        let copyStops = stops(of: copyId, in: db)
        let ownStops = stops(of: ownNightId, in: db)
        let merged = SharedNightJoin.merged(creator: copyStops, invitee: ownStops)
        guard var evening = db.evenings[ownNightId] ?? db.evenings[ownNightId.lowercased()] else {
            return merged.map(\.name)
        }
        let nightId = evening.id
        var byKey: [String: String] = [:]
        for sid in evening.stopIds {
            guard let v = db.items[sid] else { continue }
            byKey[whoKey(v.name)] = sid
        }
        let copyEvening = db.evenings[copyId] ?? db.evenings[copyId.lowercased()]
        for stop in merged where byKey[stop.placeKey] == nil {
            let source = copyEvening?.stopIds.compactMap { db.items[$0] }.first { whoKey($0.name) == stop.placeKey }
            let id = IDGen.next()
            let category = source?.category ?? Category(rawValue: stop.category ?? "") ?? .other
            db.items[id] = Venue(id: id, name: source?.name ?? stop.name,
                                 category: category,
                                 eveningId: nightId, bucket: source?.bucket, subtype: source?.subtype ?? stop.subtype,
                                 area: source?.area ?? stop.area, price: source?.price,
                                 timeMinutes: source?.timeMinutes ?? stop.timeMinutes,
                                 latitude: source?.latitude ?? stop.latitude,
                                 longitude: source?.longitude ?? stop.longitude,
                                 leftMinutes: source?.leftMinutes)
            if source?.bucket != nil {
                db.catRanks[category, default: []].append(id)
            }
            byKey[stop.placeKey] = id
        }
        evening.stopIds = merged.compactMap { byKey[$0.placeKey] }
        db.evenings[nightId] = evening
        return evening.stopIds.compactMap { db.items[$0]?.name }
    }

    /// Writes the repaired night: the union is on yours, in time order, and Edit night can open it.
    @MainActor
    static func saveRepair(model: AppModel, copyId: String, ownNightId: String) {
        var db = model.db
        repairBrokenJoin(copyId: copyId, ownNightId: ownNightId, in: &db)
        model.db = db
        guard let evening = db.evenings[ownNightId] ?? db.evenings[ownNightId.lowercased()] else { return }
        let drafts = StopDraft.saved(evening.stopIds.compactMap { db.items[$0] }, highlights: db.highlights)
        model.updateNight(eveningId: evening.id, title: evening.title, person: evening.person,
                          date: evening.date, stops: drafts)
    }

    /// On a night you're on: "I was there", then your ranks beside theirs.
    static func title(ranked: Bool) -> String { ranked ? "Compare your ranks" : NightAskRules.wasThere }

    /// Only the stops you were at, when the server says which ("Sam was at two of the three"). Every stop when
    /// it can't, or names none.
    static func stopsIWasAt(_ stops: [FeedStop], in night: SharedNightDisplay?) -> [FeedStop] {
        guard let night else { return stops }
        let mine = Set(night.stops.filter { $0.peopleIds.contains(night.meId) }.map { whoKey($0.name) })
        let kept = stops.filter { mine.contains(whoKey($0.name)) }
        return kept.isEmpty ? stops : kept
    }

    /// "New group from here" between the stops on "Who was there?": only with two stops or more.
    static func offersNewGroup(stopCount: Int, flag: Bool = LaunchFlags.overlappingNights) -> Bool {
        flag && stopCount >= 2
    }

    /// The night page's verdict line, faces and route with faces: only for a night with linked friends.
    static func showsSharedSection(_ display: SharedNightDisplay?, flag: Bool = LaunchFlags.overlappingNights) -> Bool {
        flag && (display?.hasLinkedFriends ?? false)
    }

    /// The morning debrief's "Sam logged Bar Pisellino. You too? [Add]" lines.
    static func showsMorningSuggestions(flag: Bool = LaunchFlags.overlappingNights) -> Bool { flag }

    /// Settings > Privacy > "Link my nights with friends automatically", and Leave on the shared
    /// night page (Ben's pick, Dec 13).
    static func showsAutoLinkSetting(flag: Bool = LaunchFlags.overlappingNights) -> Bool { flag }

    /// The line under "You've been added to a night" after an invite link is claimed.
    static let claimedNightMessage = "It's in your feed. Tap \(NightAskRules.wasThere) when you're ready."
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
    /// The server read it and said no (42501): the stop is gone, or not yours to add any more. The
    /// same request never lands.
    case refused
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
    /// The same for a night that waited on the phone, by stop id. `order` is the night's stops in
    /// order. A stop the server no longer has is skipped.
    func setStopPeople(nightId: String, people: [OutboxStopPeople], order: [String]) async throws
    /// Who friends' nights have at your places (`PlaceSaid`).
    func placesOthersSay(nightId: String) async throws -> [PlaceSaid]
    /// After saving a night: links its stops to friends' stops at the same place and time.
    /// Returns how many linked (0 on any failure).
    @discardableResult
    func linkMyNight(nightId: String) async -> Int
    /// Leave on the shared night page: unlinks your night from friends' nights for good (it is
    /// never linked automatically again). Returns how many stops it unlinked.
    @discardableResult
    func leaveSharedNight(nightId: String) async throws -> Int
}

extension OverlapService {
    func placesOthersSay(nightId: String) async throws -> [PlaceSaid] { [] }

    func setStopPeople(nightId: String, people: [OutboxStopPeople], order: [String]) async throws {
        try await setStopPeople(nightId: nightId, stops: stopPeopleWrites(people, order: order))
    }
}

/// Kept people as writes by the stop's place in the night, in that order.
func stopPeopleWrites(_ people: [OutboxStopPeople], order: [String]) -> [StopPeopleWrite] {
    order.enumerated().compactMap { i, sid in
        people.first { $0.stopId.caseInsensitiveCompare(sid) == .orderedSame }
            .map { StopPeopleWrite(sortOrder: i, userIds: $0.userIds) }
    }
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
        } catch let error as OverlapServiceError where error == .missingFunction || error == .refused {
            throw error
        } catch let error as CancellationError {
            throw error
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
        } catch let error as SupabaseAPI.Err where error.isRefused {
            throw OverlapServiceError.refused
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

    func placesOthersSay(nightId: String) async throws -> [PlaceSaid] {
        do {
            return try await SupabaseAPI.shared.placesOthersSay(nightId: nightId)
        } catch {
            throw OverlapServiceError.failed(plainMessage(error, fallback: "Try again."))
        }
    }

    func setStopPeople(nightId: String, stops: [StopPeopleWrite]) async throws {
        guard !stops.isEmpty else { return }
        do {
            let stopIds = try await SupabaseAPI.shared.serverStopIds(nightId: nightId)
            try await send(nightId, stops.compactMap { w in stopIds[w.sortOrder].map { OutboxStopPeople(stopId: $0, userIds: w.userIds) } },
                           order: stopIds.sorted { $0.key < $1.key }.map(\.value))
        } catch let error as OverlapServiceError {
            throw error
        } catch {
            throw OverlapServiceError.failed(plainMessage(error, fallback: "Try again."))
        }
    }

    func setStopPeople(nightId: String, people: [OutboxStopPeople], order: [String]) async throws {
        guard !people.isEmpty else { return }
        do {
            let stops = try await SupabaseAPI.shared.fetchStopRefs(nightIds: [nightId]).map(\.id)
            let there = Set(stops.map { $0.lowercased() })
            try await send(nightId, people.filter { there.contains($0.stopId.lowercased()) }, order: stops)
        } catch let error as OverlapServiceError {
            throw error
        } catch {
            throw OverlapServiceError.failed(plainMessage(error, fallback: "Try again."))
        }
    }

    /// `order`: the night's stops on the server.
    private func send(_ nightId: String, _ people: [OutboxStopPeople], order: [String]) async throws {
        guard !people.isEmpty else { return }
        let linked = LaunchFlags.peopleAtPlaces ? try await SupabaseAPI.shared.linkedStops(nightId: nightId) : [:]
        for p in people {
            // `set_stop_people` takes apart the nights of anyone it isn't given, a private one you can't see too,
            // and tags anyone it is. At a place that's linked only your night's own tags change.
            if linked[p.stopId.lowercased()] != nil {
                try await setTags(nightId, p, order: order)
            } else if try await SupabaseAPI.shared.setStopPeople(stopId: p.stopId, people: p.userIds) == nil {
                // No set_stop_people yet: the same rule as plain night_tags rows with stop_id.
                let tags = stopPeopleWrites(people, order: order).flatMap { s in s.userIds.map { (userId: $0, sortOrder: s.sortOrder) } }
                if let problem = await SupabaseAPI.shared.addStopTags(tags, nightId: nightId) {
                    throw OverlapServiceError.failed(problem)
                }
                return
            }
        }
    }

    /// What `set_stop_people` does to the night's tags, and nothing else.
    private func setTags(_ nightId: String, _ p: OutboxStopPeople, order: [String]) async throws {
        let api = SupabaseAPI.shared
        guard let me = api.userId, let stop = order.first(where: { $0.lowercased() == p.stopId.lowercased() }) else { return }
        let tags = try await api.fetchNightTags(nightIds: [nightId])[nightId] ?? []
        let now = PlacePeople.at(order, tags: tags)
        let wanted = Set(p.userIds.map { $0.lowercased() }), here = now[stop] ?? []
        func add(_ tags: [PendingNightTag]) async throws {
            if let problem = await api.sendNightTags(tags, nightId: nightId, taggedBy: me).failureLine { throw OverlapServiceError.failed(problem) }
        }
        try await add(wanted.subtracting(here).sorted().map { PendingNightTag(taggedUserId: $0, stopIndex: nil, stopId: stop) })
        for who in here.subtracting(wanted).sorted() {
            let others = order.filter { $0 != stop && now[$0]?.contains(who) == true }
            guard !others.isEmpty else {
                try await api.removeNightTags(nightId: nightId, friendIds: [who])
                continue
            }
            // On the whole night until now: a tag on each of the others says it was only those.
            try await add(others.map { PendingNightTag(taggedUserId: who, stopIndex: nil, stopId: $0) })
            try await api.removeStopTag(nightId: nightId, stopId: stop, friendId: who)
        }
    }

    func linkMyNight(nightId: String) async -> Int {
        await SupabaseAPI.shared.linkMyNight(nightId: nightId)
    }

    func leaveSharedNight(nightId: String) async throws -> Int {
        let n: Int?
        do {
            n = try await SupabaseAPI.shared.leaveSharedNight(nightId: nightId)
        } catch {
            throw OverlapServiceError.failed(plainMessage(error, fallback: "Try again."))
        }
        guard let n else { throw OverlapServiceError.missingFunction }
        return n
    }
}

// MARK: - Linking automatically: the setting (Ben's pick, Dec 13)

/// Where this phone kept the setting for everyone on it, before it was kept per account. Nothing
/// reads it any more: `dropPhoneWideValue` removes it once (at the start of each signed-in
/// session, and when a session is cleared), and each account gets its value from the server
/// (`users.auto_link_nights`, per user) instead.
let autoLinkNightsStorageKey = "overlap.autoLinkNights"

/// Where this phone keeps one account's setting (outside the main-actor class, so the save path
/// can read it).
func autoLinkNightsKey(for userId: String) -> String {
    autoLinkNightsStorageKey + "." + userId.lowercased()
}

/// Counts session clears (`AutoLinkNightsModel.forget`), so a late answer can tell whether the
/// account it was for signed out while it was on its way. Behind a lock: `clearSession` can run
/// off the main actor.
private final class AutoLinkSessionClears: @unchecked Sendable {
    static let shared = AutoLinkSessionClears()
    private let lock = NSLock()
    private var count = 0
    var current: Int { lock.withLock { count } }
    func bump() { lock.withLock { count += 1 } }
}

/// Settings > Privacy > "Link my nights with friends automatically" (`users.auto_link_nights`,
/// default on). On: a saved night links to friends' nights at the same place and time with no
/// prompt (`link_my_night`), and Leave undoes it. Off: nothing links on its own and the morning
/// asks first ("Sam logged Pacha. You too?"). The last value is kept on this phone too, per
/// signed-in account, so signing in as someone else on the same phone doesn't carry one person's
/// choice over to the other. It's refreshed from the server when an account starts
/// (`refreshSignedInAccount`), the save path and the morning wait for that (`valueForLinking`),
/// and it's removed when the session is cleared (`forget`).
@MainActor
final class AutoLinkNightsModel: ObservableObject {

    /// The signed-in account's value on this phone, for the switch: on until that person turns
    /// it off (or the server says so), and on when no one is signed in. Only reads.
    nonisolated static func cachedValue(_ defaults: UserDefaults = .standard,
                                        userId: String? = SupabaseAPI.shared.userId) -> Bool {
        knownValue(defaults, userId: userId) ?? true
    }

    /// The account's value if this phone has it (from the server or the switch), nil if it
    /// doesn't yet. Only reads.
    nonisolated static func knownValue(_ defaults: UserDefaults, userId: String?) -> Bool? {
        guard let userId, !userId.isEmpty else { return nil }
        return defaults.object(forKey: autoLinkNightsKey(for: userId)) as? Bool
    }

    /// The old phone-wide value: there's no telling whose it was, so no account takes it over
    /// (#292 review 3). Removed if it's still there; once it's gone this writes nothing.
    nonisolated static func dropPhoneWideValue(_ defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: autoLinkNightsStorageKey) != nil else { return }
        defaults.removeObject(forKey: autoLinkNightsStorageKey)
    }

    /// Log out, delete account, a refused session: this account's value (and the old phone-wide
    /// one) leave the phone with the session, and an answer still on its way for it isn't kept.
    /// Signing in again gets it from the server.
    nonisolated static func forget(userId: String?, defaults: UserDefaults = .standard) {
        AutoLinkSessionClears.shared.bump()
        dropPhoneWideValue(defaults)
        guard let userId, !userId.isEmpty else { return }
        defaults.removeObject(forKey: autoLinkNightsKey(for: userId))
    }

    /// Keeps one account's value on this phone, written only when it changed (#292 N5: reads and
    /// unchanged answers never write).
    nonisolated private static func keep(_ value: Bool, for userId: String, in defaults: UserDefaults) {
        let key = autoLinkNightsKey(for: userId)
        guard defaults.object(forKey: key) as? Bool != value else { return }
        defaults.set(value, forKey: key)
    }

    /// Refreshes on their way, per account: the save path waits for the one already out instead
    /// of sending another.
    private static var refreshes: [String: Task<Void, Never>] = [:]

    /// When an account starts on this phone (launch signed in, or a sign-in: RootView is built
    /// again for each account), its value comes from the server, so the save path doesn't use
    /// the default before Settings has been opened. Behind the flag; nothing kept on a failure.
    static func refreshSignedInAccount(defaults: UserDefaults = .standard,
                                       userId: @escaping () -> String? = { SupabaseAPI.shared.userId },
                                       fetch: @escaping (String) async throws -> Bool? = {
                                           try await SupabaseAPI.shared.fetchAutoLinkNights(for: $0)
                                       },
                                       flag: Bool = LaunchFlags.overlappingNights) async {
        dropPhoneWideValue(defaults)
        guard OverlapUI.showsAutoLinkSetting(flag: flag), let id = userId(), !id.isEmpty else { return }
        await refresh(id, defaults: defaults, userId: userId, fetch: fetch)
    }

    /// One refresh per account at a time: a second caller waits for the one already out.
    private static func refresh(_ id: String, defaults: UserDefaults, userId: @escaping () -> String?,
                                fetch: @escaping (String) async throws -> Bool?) async {
        let key = autoLinkNightsKey(for: id)
        if let running = refreshes[key] {
            await running.value
            return
        }
        let model = AutoLinkNightsModel(defaults: defaults, userId: userId, fetch: fetch,
                                        write: { _, _ in throw OverlapServiceError.missingFunction })
        let task = Task { await model.load() }
        refreshes[key] = task
        await task.value
        if refreshes[key] == task { refreshes[key] = nil }
    }

    /// What the save path (`linkAndCelebrate`) and the morning suggestions go by (#292 N2). A
    /// refresh already out for this account is waited for; with nothing known for it yet, one is
    /// sent and waited for. Off until the value is known: if the server can't tell (offline, no
    /// column yet), no one is signed in, or the account changed meanwhile, nothing links on its
    /// own (the morning asks first instead, and the server checks the setting too).
    static func valueForLinking(defaults: UserDefaults = .standard,
                                userId: @escaping () -> String? = { SupabaseAPI.shared.userId },
                                fetch: @escaping (String) async throws -> Bool? = {
                                    try await SupabaseAPI.shared.fetchAutoLinkNights(for: $0)
                                },
                                flag: Bool = LaunchFlags.overlappingNights) async -> Bool {
        guard let id = userId(), !id.isEmpty else { return false }
        if let running = refreshes[autoLinkNightsKey(for: id)] {
            await running.value
        } else if knownValue(defaults, userId: id) == nil, OverlapUI.showsAutoLinkSetting(flag: flag) {
            await refresh(id, defaults: defaults, userId: userId, fetch: fetch)
        }
        guard userId()?.lowercased() == id.lowercased() else { return false }
        return knownValue(defaults, userId: id) ?? false
    }

    @Published private(set) var isOn: Bool
    /// False while the server has no setting yet: the row shows, switched on and disabled.
    @Published private(set) var available = true
    @Published private(set) var saving = false
    @Published private(set) var failure: String?
    /// Goes up each time the switch is flipped, so a load that was already out can't undo it.
    private var changes = 0
    private let defaults: UserDefaults
    /// Who is signed in now: read each time, so a model kept across an account switch follows it.
    private let userId: () -> String?
    /// The server's value for the account given (its own row, asked for by id).
    private let fetch: (String) async throws -> Bool?
    /// Saves the value for the account given, and returns the value the server ended on.
    private let write: (String, Bool) async throws -> Bool

    init(defaults: UserDefaults = .standard,
         userId: @escaping () -> String? = { SupabaseAPI.shared.userId },
         fetch: @escaping (String) async throws -> Bool? = { try await SupabaseAPI.shared.fetchAutoLinkNights(for: $0) },
         write: @escaping (String, Bool) async throws -> Bool = {
             try await SupabaseAPI.shared.setAutoLinkNights($1, for: $0)
         }) {
        self.defaults = defaults
        self.userId = userId
        self.fetch = fetch
        self.write = write
        isOn = Self.cachedValue(defaults, userId: userId())
    }

    /// Whether `id` is still the account signed in (ids compared without letter case).
    private func isCurrent(_ id: String?) -> Bool {
        userId()?.lowercased() == id?.lowercased()
    }

    func load() async {
        // The account the request is for, taken before it goes out, and sent with it.
        let requested = userId()
        let clears = AutoLinkSessionClears.shared.current
        // Its value on this phone, before the server answers (or if it can't).
        isOn = Self.cachedValue(defaults, userId: requested)
        // Signed out: nothing to ask for.
        guard let id = requested, !id.isEmpty else { return }
        let asked = changes
        do {
            let value = try await fetch(id)
            // Someone else signed in meanwhile: the answer is still the first account's own
            // value, so it's kept for that account (unless its session was cleared), and the
            // switch shows the account signed in now.
            guard isCurrent(id) else {
                if let value { keepForEarlierAccount(value, id: id, clears: clears) }
                return followSignedInAccount()
            }
            guard let value else {
                available = false
                return
            }
            available = true
            // Flipped while this was out: it's the setting from before, and the switch jumped back.
            guard asked == changes else { return }
            store(value, for: id)
        } catch {
            guard asked == changes else { return }
            // Not loaded: the switch shows the account signed in now, with its value on this
            // phone or the default (#292 N1: not the account that was signed in before).
            followSignedInAccount()
        }
    }

    /// Optimistic: the switch moves at once; a failed save puts it back with a quiet line.
    func set(_ on: Bool) async {
        guard available, !saving, on != isOn else { return }
        changes += 1
        // The account the save is for, taken before it goes out, and sent with it.
        let requested = userId()
        let clears = AutoLinkSessionClears.shared.current
        let before = isOn
        store(on, for: requested)
        // Signed out: nothing to send, and nothing kept.
        guard let id = requested, !id.isEmpty else { return }
        saving = true
        failure = nil
        defer { saving = false }
        do {
            let saved = try await write(id, on)
            // Someone else signed in meanwhile: the answer is the first account's, kept for it
            // (unless its session was cleared), and the switch shows the new account's value.
            guard isCurrent(id) else {
                keepForEarlierAccount(saved, id: id, clears: clears)
                return followSignedInAccount()
            }
            store(saved, for: id)
        } catch {
            // Not saved: this account's value goes back; the switch and the line only if it's
            // still the account signed in.
            guard isCurrent(id) else {
                keepForEarlierAccount(before, id: id, clears: clears)
                return followSignedInAccount()
            }
            store(before, for: id)
            failure = "Couldn't save that. Try again."
        }
    }

    /// After an account switch mid-request, or a failed load: the switch shows the account
    /// signed in now.
    private func followSignedInAccount() {
        isOn = Self.cachedValue(defaults, userId: userId())
    }

    /// An answer for the account that was signed in when the request went out (#292 N3): kept
    /// under its own key, unless its session was cleared since (its value left the phone then,
    /// and its next sign-in gets it from the server).
    private func keepForEarlierAccount(_ value: Bool, id: String, clears: Int) {
        guard AutoLinkSessionClears.shared.current == clears else { return }
        Self.keep(value, for: id, in: defaults)
    }

    /// Keeps `value` for `id` (nothing kept when signed out), and shows it if `id` is still the
    /// account signed in.
    private func store(_ value: Bool, for id: String?) {
        if isCurrent(id) { isOn = value }
        guard let id, !id.isEmpty else { return }
        Self.keep(value, for: id, in: defaults)
    }
}

// MARK: - Adds kept until the server has them

/// Every "+ Add to my night" and morning "You too? [Add]" goes through here, so none is lost
/// (#278 bug bash, flag on). An add is kept on this phone (`PendingStopAddStore`) from the tap,
/// and taken off on Undo or once the server has it. One whose every quiet retry failed goes on
/// the app's banner with Try again (`AppModel`), so the failure shows even after its sheet has
/// closed. Kept adds go again on reconnect, on coming to the foreground, after the next launch's
/// library load, and on the banner's Try again.
///
/// Not main-actor bound: its state is behind a lock, like `UnsentNightStore`, so screens and
/// `AppModel` can call it from anywhere.
final class OverlapAddOutbox: @unchecked Sendable {
    static let shared = OverlapAddOutbox(store: PendingStopAddStore(
        folder: (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                 ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("OverlapAdds", isDirectory: true)),
        isSignedIn: { isStillSignedIn(as: $0) })

    /// Nil keeps nothing on disk (tests that don't need it).
    let store: PendingStopAddStore?
    /// Every add goes to the server one at a time: two sent at once could each make a new night
    /// for the date, splitting the first add off onto a second night (see `OneAtATime`).
    private let oneAtATime = OneAtATime()
    private let lock = NSLock()
    /// Adds a screen is handling now (in their Undo window or on their way): retries leave them be.
    private var busy: Set<String> = []
    /// Adds whose every try failed and that haven't landed since: their lines are on the banner.
    private var failedIds: Set<String> = []
    private var failureHandler: (([String]) -> Void)?
    private var landedHandler: ((Bool) -> Void)?

    /// Whether this account is the one signed in now. Asked right before every request: an add
    /// waits its turn and its quiet retries, and must not go out as whoever signed in meanwhile.
    /// A screen's `send` asks with the same account source that named the add's owner instead.
    private let isSignedIn: (String) -> Bool

    init(store: PendingStopAddStore?, isSignedIn: @escaping (String) -> Bool = { _ in true }) {
        self.store = store
        self.isSignedIn = isSignedIn
    }

    /// `AppModel` connects the banner: `onFailure` gets the lines to show with Try again,
    /// `onLanded(fromRetry)` runs after any add lands (true when a retry sent it, so your nights
    /// reload; a screen's own add reloads them itself).
    func connect(onFailure: @escaping ([String]) -> Void, onLanded: @escaping (Bool) -> Void) {
        lock.withLock {
            failureHandler = onFailure
            landedHandler = onLanded
        }
    }

    /// True while an add that failed hasn't landed yet: the banner keeps Try again.
    var hasFailures: Bool { lock.withLock { !failedIds.isEmpty } }

    /// A screen's tap: kept on disk now, before the Undo window, so closing the sheet or the app
    /// can't lose it. Retries leave it alone until `send` or `drop`.
    func hold(_ add: PendingStopAdd) {
        lock.withLock { _ = busy.insert(add.id) }
        guard let store, !add.ownerId.isEmpty else { return }
        do {
            try store.keep(add)
        } catch {
            ErrorReporter.shared.report(error, source: "OverlapAddOutbox.hold")
        }
    }

    /// Undo, or a server that can't take adds yet: off the disk, and nothing goes out.
    func drop(_ add: PendingStopAdd) {
        lock.withLock {
            busy.remove(add.id)
            failedIds.remove(add.id)
        }
        removeFromDisk(add)
    }

    /// One try at the server, after any add already on its way (each try waits its turn, not the
    /// quiet retries' pauses).
    private func write(_ add: PendingStopAdd, service: OverlapService,
                       isSignedIn: (String) -> Bool) async throws -> AddedToNight {
        try await oneAtATime.run {
            // Still kept on this phone for its own account's next sign-in.
            guard add.ownerId.isEmpty || isSignedIn(add.ownerId) else { throw CancellationError() }
            return try await service.addStopToMyNight(sourceNightId: add.sourceNightId, stopId: add.stopId)
        }
    }

    private func removeFromDisk(_ add: PendingStopAdd) {
        guard let store, !add.ownerId.isEmpty else { return }
        do {
            try store.remove(stopId: add.stopId, ownerId: add.ownerId)
        } catch {
            ErrorReporter.shared.report(error, source: "OverlapAddOutbox.remove")
        }
    }

    /// Sends one add, with quiet retries. Landed: off the disk and off the banner. A server
    /// without the function: dropped (it can never land), and `missingFunction` is rethrown so
    /// the screen falls back. Any other failure: it stays on disk for the next retry, its line
    /// goes on the banner when `announce`, and the error is rethrown for the screen's own line.
    /// `isSignedIn` is the screen's own view of who is signed in (nil: the outbox's).
    @discardableResult
    func send(_ add: PendingStopAdd, service: OverlapService, retryDelays: [UInt64],
              announce: Bool = true, isSignedIn: ((String) -> Bool)? = nil) async throws -> AddedToNight {
        let stillSignedIn = isSignedIn ?? self.isSignedIn
        lock.withLock { _ = busy.insert(add.id) }
        do {
            let result = try await overlapRetrying(delays: retryDelays) {
                try await write(add, service: service, isSignedIn: stillSignedIn)
            }
            removeFromDisk(add)
            let handler = lock.withLock { () -> ((Bool) -> Void)? in
                busy.remove(add.id)
                failedIds.remove(add.id)
                return landedHandler
            }
            handler?(false)
            return result
        } catch let error as OverlapServiceError where error == .missingFunction || error == .refused {
            drop(add)
            throw error
        } catch {
            let handler = lock.withLock { () -> (([String]) -> Void)? in
                busy.remove(add.id)
                // Not on the next account's banner.
                guard announce, !(error is CancellationError) else { return nil }
                failedIds.insert(add.id)
                return failureHandler
            }
            handler?([stopAddFailureLine(placeName: add.placeName, reason: overlapFailureReason(error))])
            throw error
        }
    }

    /// Reconnect, foreground, the next launch and Try again: sends every add kept for `ownerId`
    /// that no screen is handling, oldest first, while that account is still signed in. Returns
    /// how many landed.
    @discardableResult
    func retryKept(ownerId: String?, service: OverlapService, announce: Bool,
                   retryDelays: [UInt64] = [1_000_000_000, 3_000_000_000],
                   isSignedIn: (String) -> Bool = { isStillSignedIn(as: $0) }) async -> Int {
        guard let store, let ownerId, !ownerId.isEmpty else { return 0 }
        let due = lock.withLock { () -> [PendingStopAdd] in
            let picked = stopAddsToRetry(store.adds(for: ownerId), ownerId: ownerId, busy: busy)
            for add in picked { busy.insert(add.id) }
            return picked
        }
        var landed = 0
        for add in due {
            guard isSignedIn(add.ownerId) else {
                lock.withLock { _ = busy.remove(add.id) }
                continue
            }
            do {
                _ = try await overlapRetrying(delays: retryDelays) {
                    try await write(add, service: service, isSignedIn: isSignedIn)
                }
                removeFromDisk(add)
                lock.withLock {
                    busy.remove(add.id)
                    failedIds.remove(add.id)
                }
                landed += 1
            } catch let error as OverlapServiceError where error == .missingFunction || error == .refused {
                // Kept, it failed again with a banner at every launch.
                drop(add)
            } catch {
                let handler = lock.withLock { () -> (([String]) -> Void)? in
                    busy.remove(add.id)
                    guard announce, !(error is CancellationError) else { return nil }
                    failedIds.insert(add.id)
                    return failureHandler
                }
                handler?([stopAddFailureLine(placeName: add.placeName, reason: overlapFailureReason(error))])
            }
        }
        if landed > 0 {
            let handler = lock.withLock { landedHandler }
            handler?(true)
        }
        return landed
    }
}

/// The reason after an add's banner line: the service's plain sentence ("No connection. Try
/// again."), or "Try again." for anything raw.
func overlapFailureReason(_ error: Error) -> String {
    if case .failed(let message)? = error as? OverlapServiceError { return plainReason(message) }
    return plainMessage(error, fallback: "Try again.")
}

/// Whether `meId` still answers with an add's owner. A screen names the owner from `meId` at the
/// tap, so the check before each request has to ask `meId` too (in the app, the signed-in account).
private func stillAnswers(_ meId: @escaping () -> String?) -> (String) -> Bool {
    { owner in meId()?.lowercased() == owner.lowercased() }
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
    /// Keeps each add on this phone from the tap until the server has it, and puts a failure on
    /// the app's banner, so closing the sheet never loses one or hides its failure.
    let outbox: OverlapAddOutbox
    /// How long "Undo" stays before the write goes out.
    var undoWindow: UInt64 = 4_000_000_000
    /// Quiet retries after a failed write.
    var retryDelays: [UInt64] = [1_000_000_000, 3_000_000_000]
    /// Your night the stops went on, once the server has them.
    @Published private(set) var myNightId: String?
    /// Stops the server has added, so a retry never sends one twice.
    private var committed: Set<String> = []
    /// The adds of the last tap, kept until they land or are undone.
    private var held: [PendingStopAdd] = []
    /// Bumped by every add and undo: a write waiting out the undo window goes out only if it's
    /// still the latest. (One button adds every stop at once, so there is one window.)
    private var generation = 0
    /// Your nights should reload (the stops are on yours now).
    var onCommitted: () -> Void = {}

    init(sourceNightId: String, ownerName: String, service: OverlapService = OverlapServices.live,
         meId: @escaping () -> String? = { SupabaseAPI.shared.userId }, preloaded: SharedNightDisplay? = nil,
         outbox: OverlapAddOutbox = .shared) {
        self.sourceNightId = sourceNightId
        self.ownerName = ownerName
        self.service = service
        self.meId = meId
        self.outbox = outbox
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

    /// The one action. Shows as added at once, then writes after the undo window. Each stop is
    /// kept on this phone from the tap (`outbox`), so a sheet closed, or an app quit, before the
    /// write lands loses nothing.
    func addAll() async {
        guard phase != .added, !toAdd.isEmpty, let display else { return }
        phase = .added
        error = nil
        message = addedToNightMessage(date: display.date)
        moment = display.moment
        canUndo = true
        let owner = meId() ?? ""
        held = toAdd.filter { !committed.contains($0.id) }.map {
            PendingStopAdd(ownerId: owner, sourceNightId: sourceNightId, stopId: $0.addStopId ?? $0.id,
                           placeName: $0.name, date: display.date)
        }
        for add in held { outbox.hold(add) }
        generation += 1
        let mine = generation
        if undoWindow > 0 { try? await Task.sleep(nanoseconds: undoWindow) }
        guard mine == generation, phase == .added else { return }
        canUndo = false
        await commit()
    }

    /// "Rank it" before the undo window is over: the stops go out now.
    func addNow() async {
        guard canUndo else { return }
        generation += 1
        canUndo = false
        await commit()
    }

    /// "Undo": nothing was written yet, and nothing is kept.
    func undo() {
        guard canUndo else { return }
        generation += 1
        canUndo = false
        phase = .ready
        message = nil
        moment = nil
        for add in held { outbox.drop(add) }
        held = []
    }

    /// Every stop is tried, even after one fails, so one bad stop doesn't hold the others back. A
    /// stop that fails stays kept, and its line goes on the app's banner with Try again (it shows
    /// there once this sheet is closed); here the card offers Try again.
    private func commit() async {
        var failed = false
        for stop in toAdd where !committed.contains(stop.id) {
            let stopId = stop.addStopId ?? stop.id
            let add = held.first { $0.id == stopId.lowercased() }
                ?? PendingStopAdd(ownerId: meId() ?? "", sourceNightId: sourceNightId, stopId: stopId,
                                  placeName: stop.name, date: display?.date ?? "")
            do {
                myNightId = try await outbox.send(add, service: service, retryDelays: retryDelays,
                                                  isSignedIn: stillAnswers(meId)).nightId
                committed.insert(stop.id)
            } catch OverlapServiceError.missingFunction {
                // The server can't take adds yet: none of them can land, so none is kept.
                for add in held { outbox.drop(add) }
                held = []
                phase = .ready
                message = nil
                moment = nil
                fallbackToRankItToo = true
                return
            } catch {
                failed = true
            }
        }
        held = []
        // Some landed even when others didn't: your night has them now. Link so extra stops of
        // yours show on the shared night, in time order.
        if !committed.isEmpty {
            if let mine = myNightId { _ = await service.linkMyNight(nightId: mine) }
            onCommitted()
        }
        guard !failed else {
            phase = .failed
            message = nil
            self.error = "Couldn't add them yet."
            return
        }
    }
}

// MARK: - The shared section of your night page

/// Loads what you see of a night's linked copies. Nothing (and the page as today) when there's no
/// one else on it, the server can't say, or the flag is off.
@MainActor
final class SharedNightModel: ObservableObject {
    @Published private(set) var display: SharedNightDisplay?
    /// Who friends' nights have at your places. Nil: it couldn't be read.
    @Published private(set) var said: [PlaceSaid]?
    /// Asked, whatever came back: who was at your places can be changed.
    @Published private(set) var isReady: Bool
    private let service: OverlapService

    init(service: OverlapService = OverlapServices.live, preloaded: SharedNightDisplay? = nil, said: [PlaceSaid]? = nil) {
        self.service = service
        display = preloaded
        self.said = said
        isReady = preloaded != nil
    }

    func load(nightId: String, meId: String?, flag: Bool = LaunchFlags.overlappingNights) async {
        defer { isReady = true }
        guard flag, let meId else { display = nil; return }
        guard let night = try? await service.fetchSharedNight(nightId: nightId) else { return }
        let shown = night.display(for: meId)
        display = shown.hasLinkedFriends ? shown : nil
        guard LaunchFlags.peopleAtPlaces, shown.people.contains(where: { !$0.isMe && $0.hasOwnNight }) else { said = []; return }
        said = try? await service.placesOthersSay(nightId: nightId)
    }

    // MARK: Leave (Ben's pick, Dec 13)

    /// "You left this shared night · Undo", while Undo lasts.
    @Published private(set) var leftMessage: String?
    @Published private(set) var canUndoLeave = false
    /// A Leave that didn't reach the server: the shared night is back, with this line.
    @Published private(set) var note: String?
    /// How long Undo stays before the Leave goes out.
    var undoWindow: UInt64 = 4_000_000_000
    var retryDelays: [UInt64] = [1_000_000_000, 3_000_000_000]
    private var beforeLeave: SharedNightDisplay?
    private var generation = 0

    /// One tap, no confirm: the shared part of the page goes at once, with Undo; the write goes out
    /// once the undo window has passed, retrying quietly.
    func leave(nightId: String) async {
        guard let shown = display else { return }
        beforeLeave = shown
        display = nil
        note = nil
        leftMessage = AutoLinkNightsCopy.left
        canUndoLeave = true
        generation += 1
        let mine = generation
        if undoWindow > 0 { try? await Task.sleep(nanoseconds: undoWindow) }
        guard mine == generation, canUndoLeave else { return }
        canUndoLeave = false
        do {
            _ = try await overlapRetrying(delays: retryDelays) {
                try await self.service.leaveSharedNight(nightId: nightId)
            }
            beforeLeave = nil
        } catch {
            // No dead end: the shared night comes back, and Leave is there again.
            display = beforeLeave
            beforeLeave = nil
            leftMessage = nil
            note = AutoLinkNightsCopy.leaveFailed
        }
    }

    /// Undo before the Leave went out: nothing was written.
    func undoLeave() {
        guard canUndoLeave else { return }
        generation += 1
        canUndoLeave = false
        leftMessage = nil
        display = beforeLeave
        beforeLeave = nil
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
    private let meId: () -> String?
    /// Keeps each add on this phone from the tap until the server has it, and puts a failure on
    /// the app's banner, so closing the debrief never loses one or hides its failure.
    let outbox: OverlapAddOutbox
    var undoWindow: UInt64 = 4_000_000_000
    var retryDelays: [UInt64] = [1_000_000_000, 3_000_000_000]
    /// Each Add waits out its own Undo window. A second Add (or "Not me") meanwhile never calls
    /// off the first one's write; only that add's own Undo does (#278 bug bash: one shared
    /// counter dropped the first of two quick Adds).
    private var windows = UndoWindowLedger<String>()
    /// Adds waiting out their window, by suggestion id, for Undo.
    private var held: [String: PendingStopAdd] = [:]
    /// An add is on the server: your library reads the night again, so the stop shows.
    private let onAdded: () -> Void

    init(service: OverlapService = OverlapServices.live, preloaded: [OverlapSuggestion] = [],
         seen: OverlapSeen = OverlapSeen(), meId: @escaping () -> String? = { SupabaseAPI.shared.userId },
         outbox: OverlapAddOutbox = .shared,
         onAdded: @escaping () -> Void = { NotificationCenter.default.post(name: .overlapAddedToNight, object: nil) }) {
        self.onAdded = onAdded
        self.service = service
        self.seen = seen
        self.meId = meId
        self.outbox = outbox
        suggestions = preloaded
    }

    static func notMeKey(_ s: OverlapSuggestion) -> String { "not-me:" + s.groupId.lowercased() }

    /// `autoLink` is the Settings switch: on, only stops you didn't log are asked about (the rest
    /// linked on their own); off, places you logged too are asked about as well (ask first). Nil
    /// (the app): the signed-in account's value once it's known, off until then
    /// (`AutoLinkNightsModel.valueForLinking`).
    func load(myNightId: String, myStopNames: [String], meId: String?,
              autoLink: Bool? = nil,
              flag: Bool = LaunchFlags.overlappingNights) async {
        guard OverlapUI.showsMorningSuggestions(flag: flag), let meId,
              let night = try? await service.fetchSharedNight(nightId: myNightId) else { return }
        let on: Bool
        if let autoLink {
            on = autoLink
        } else {
            on = await AutoLinkNightsModel.valueForLinking(flag: flag)
        }
        suggestions = overlapSuggestions(night, meId: meId, myStopNames: Set(myStopNames), autoLink: on)
            .filter { !seen.contains(Self.notMeKey($0)) }
    }

    /// [Add]: gone from the list at once, kept on this phone, written after its own undo window,
    /// retried quietly. A failure also goes on the app's banner with Try again (the debrief may
    /// be closed by then), and the add stays kept for the next retry.
    func accept(_ s: OverlapSuggestion) async {
        guard suggestions.contains(s) else { return }
        suggestions.removeAll { $0.id == s.id }
        note = nil
        done = Done(kind: .added, suggestion: s, message: addedToNightMessage(date: s.date))
        let add = PendingStopAdd(ownerId: meId() ?? "", sourceNightId: s.sourceNightId, stopId: s.stopId,
                                 placeName: s.placeName, date: s.date)
        held[s.id] = add
        outbox.hold(add)
        let ticket = windows.start(s.id)
        if undoWindow > 0 { try? await Task.sleep(nanoseconds: undoWindow) }
        guard windows.isDue(s.id, ticket: ticket) else { return }
        held[s.id] = nil
        if done?.suggestion == s { done?.canUndo = false }
        do {
            try await outbox.send(add, service: service, retryDelays: retryDelays,
                                  isSignedIn: stillAnswers(meId))
            onAdded()
        } catch OverlapServiceError.refused {
            // Never going to land, so it isn't offered again.
            if done?.suggestion == s { done = nil }
            note = "Couldn't add \(s.placeName). It isn't on their night any more."
        } catch {
            // No dead end: the line comes back with its Add button.
            if done?.suggestion == s { done = nil }
            if !suggestions.contains(s) { suggestions.append(s) }
            note = "Couldn't add \(s.placeName) yet."
        }
    }

    /// "Not me": hidden for good (never asked twice), with Undo. An add still in its window
    /// keeps going.
    func dismiss(_ s: OverlapSuggestion) {
        suggestions.removeAll { $0.id == s.id }
        seen.insert(Self.notMeKey(s))
        done = Done(kind: .hidden, suggestion: s, message: "Hidden")
    }

    /// Undo the last add (before it went out) or "Not me". Only that one: an earlier add still in
    /// its window goes out as planned.
    func undo() {
        guard let d = done, d.canUndo else { return }
        done = nil
        if d.kind == .added {
            windows.cancel(d.suggestion.id)
            if let add = held.removeValue(forKey: d.suggestion.id) { outbox.drop(add) }
        }
        if d.kind == .hidden { seen.remove(Self.notMeKey(d.suggestion)) }
        if !suggestions.contains(d.suggestion) { suggestions.insert(d.suggestion, at: 0) }
    }
}

// MARK: - Fakes (tests and screenshots, no network)

/// An `OverlapService` that answers from memory and records what it was asked. Its calls answer on the main actor,
/// where the tests read it, so a read never meets a write halfway.
final class FakeOverlapService: OverlapService {
    var nights: [String: OverlapNight] = [:]
    var date = "2026-12-11"
    /// Every call throws `missingFunction`, like a server without the migration.
    var missingFunctions = false
    var failAdds = false
    /// The server reads each add and says no.
    var refusesAdds = false
    private(set) var refused = 0
    private(set) var added: [(nightId: String, stopId: String)] = []
    private(set) var stopPeople: [String: [StopPeopleWrite]] = [:]
    private(set) var fetches = 0
    private(set) var linked: [String] = []
    /// What `linkMyNight` answers: how many stops linked.
    var linkCount = 1
    /// Adds that fail before one goes through (quiet retries).
    var failAddsFirst = 0
    /// How long an add takes to answer, like a round trip (tests of adds sent close together).
    var addLatency: UInt64 = 0
    private var addsInFlight = 0
    /// The most adds this server had on its way at the same time.
    private(set) var mostAddsAtOnce = 0
    /// Who friends' nights have at yours. Nil: it can't be read.
    var said: [PlaceSaid]? = []
    /// Every `setStopPeople` by the stop's id that got through.
    private(set) var placeWrites: [[OutboxStopPeople]] = []
    var failPlaceWrites = false
    /// Nights Leave went out for.
    private(set) var left: [String] = []
    var failLeaves = false

    init(nights: [OverlapNight] = []) {
        for n in nights { self.nights[n.nightId] = n }
    }

    @MainActor func addStopToMyNight(sourceNightId: String, stopId: String) async throws -> AddedToNight {
        addsInFlight += 1
        mostAddsAtOnce = max(mostAddsAtOnce, addsInFlight)
        defer { addsInFlight -= 1 }
        if addLatency > 0 { try? await Task.sleep(nanoseconds: addLatency) }
        if missingFunctions { throw OverlapServiceError.missingFunction }
        if refusesAdds {
            refused += 1
            throw OverlapServiceError.refused
        }
        if failAdds { throw OverlapServiceError.failed("offline") }
        if failAddsFirst > 0 {
            failAddsFirst -= 1
            throw OverlapServiceError.failed("offline")
        }
        added.append((sourceNightId, stopId))
        return AddedToNight(nightId: "my-night", date: date)
    }

    @MainActor func fetchSharedNight(nightId: String) async throws -> OverlapNight? {
        fetches += 1
        if missingFunctions { throw OverlapServiceError.missingFunction }
        return nights[nightId]
    }

    @MainActor func setStopPeople(nightId: String, stops: [StopPeopleWrite]) async throws {
        if missingFunctions { throw OverlapServiceError.missingFunction }
        stopPeople[nightId] = stops
    }

    @MainActor func setStopPeople(nightId: String, people: [OutboxStopPeople], order: [String]) async throws {
        if missingFunctions { throw OverlapServiceError.missingFunction }
        if failPlaceWrites { throw OverlapServiceError.failed("offline") }
        placeWrites.append(people)
        stopPeople[nightId] = stopPeopleWrites(people, order: order)
    }

    @MainActor func placesOthersSay(nightId: String) async throws -> [PlaceSaid] {
        guard let said else { throw OverlapServiceError.failed("offline") }
        return said
    }

    @MainActor func linkMyNight(nightId: String) async -> Int {
        linked.append(nightId)
        return linkCount
    }

    @MainActor func leaveSharedNight(nightId: String) async throws -> Int {
        if missingFunctions { throw OverlapServiceError.missingFunction }
        if failLeaves { throw OverlapServiceError.failed("offline") }
        left.append(nightId)
        return 2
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
                 OverlapPerson(id: ben, name: "Ben", rankPosition: 12, rankedNightCount: 40),   // outside his top 10: "Ranked"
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

    /// Grace's night: one stop. You (Ben) logged that place and Smalls after. The shared route
    /// keeps both, in time order.
    static let graceNight = OverlapNight(
        nightId: "0de00000-0000-4000-8000-0000000000d7", title: "Friday at Dante", date: "2026-12-18",
        ownerId: sam,
        people: [OverlapPerson(id: sam, name: "Grace"),
                 OverlapPerson(id: me, name: "Ben", isMe: true, hasOwnNight: true)],
        stops: [OverlapStop(id: "g-dante", name: "Dante", category: .drinks, timeMinutes: 21 * 60,
                                peopleIds: [sam, me], addedBy: sam, addStopId: "g-dante"),
                OverlapStop(id: "g-smalls", name: "Smalls", category: .drinks, timeMinutes: 23 * 60,
                                peopleIds: [me], addedBy: me, isOnMyNight: true)])

    /// Kemi's 30th: a house party you were tagged at.
    static let kemisNight = OverlapNight(
        nightId: "0de00000-0000-4000-8000-0000000000d5", title: "Kemi's 30th", date: "2026-11-28", ownerId: kemi,
        people: [OverlapPerson(id: kemi, name: "Kemi"), OverlapPerson(id: sam, name: "Sam"),
                 OverlapPerson(id: ben, name: "Ben"),
                 OverlapPerson(id: me, name: "Riley", isMe: true, hasOwnNight: false)],
        stops: [OverlapStop(id: "k-place", name: "Kemi's place", category: .other, area: "Bed-Stuy",
                                timeMinutes: 21 * 60, peopleIds: [kemi, sam, ben, me], addedBy: kemi,
                                isPrivatePlace: true, privateKind: "Someone's place")])

    /// WV Holiday Bar Crawl, Sat, Dec 12: your night, linked with Sam's and Maya's. Sam leaves after
    /// the second bar; Maya catches up at the last one. For Leave and its Undo.
    static let barCrawl = OverlapNight(
        nightId: "0de00000-0000-4000-8000-0000000000d6", title: "WV Holiday Bar Crawl", date: "2026-12-12",
        ownerId: me,
        people: [OverlapPerson(id: me, name: "Riley", isMe: true, rankPosition: 3, rankedNightCount: 24),
                 OverlapPerson(id: sam, name: "Sam", rankPosition: 2, rankedNightCount: 31),
                 OverlapPerson(id: maya, name: "Maya", rankPosition: 1, rankedNightCount: 9)],
        stops: [OverlapStop(id: "w-taproom", name: "Mountaineer Tap Room", category: .drinks,
                            timeMinutes: 20 * 60 + 30, peopleIds: [me, sam], addedBy: me),
                OverlapStop(id: "w-highst", name: "High Street Social", category: .drinks,
                            timeMinutes: 22 * 60, peopleIds: [me, sam], addedBy: me),
                OverlapStop(id: "w-porch", name: "Back Porch Bar", category: .drinks,
                            timeMinutes: 23 * 60 + 45, peopleIds: [me, maya], addedBy: me)])

    static let suggestion = OverlapSuggestion(sourceNightId: samsNight.nightId, stopId: "s-pisellino",
                                              friendName: "Sam", placeName: "Bar Pisellino",
                                              timeMinutes: 22 * 60 + 15, date: samsNight.date)
}
