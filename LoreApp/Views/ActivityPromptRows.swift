import SwiftUI
import LoreCore

// The rows Lore works out itself, in Activity's own list (LoreCore's ActivityPrompts.swift has
// which ones show and their words): a close friend's new night and "Were you there?", a friend's
// take on yours, a year ago tonight, someone moving closer, friends at a place you saved, and
// "Anyone else?". Each is one tap into a screen the app already has. Loaded only when Activity
// opens: no push, and nothing here touches the bell's dot.

// MARK: - Where they come from

/// The reads behind the rows, all of them ones the app already makes except `askable` and `ask`,
/// which wait for 20261223140000_ask_on_friends_night.sql: until it is applied nobody is asked
/// "Were you there?" about a night they aren't tagged on, and the night is a plain row.
struct ActivityPromptSource {
    var ownPeople: () async throws -> OwnPeople?
    var follows: () async throws -> [SBFriend]
    /// Nights these people posted since a time.
    var nights: ([String], Date) async throws -> [SBNight]
    /// Friends' own copies of these nights of yours, posted since a time.
    var takes: ([String], Date) async throws -> [SBNight]
    var saved: () async throws -> [SBWantToTry]
    var tags: ([String]) async throws -> [String: [NightTag]]
    var askable: ([String]) async throws -> Set<String>
    var ask: (String) async throws -> NightAskRules.AskResult

    static let live = ActivityPromptSource(
        ownPeople: { try await SupabaseAPI.shared.fetchOwnPeople() },
        follows: { try await SupabaseAPI.shared.fetchTaggableFriends() },
        nights: { try await SupabaseAPI.shared.fetchActivityNights("user_id", in: $0, since: $1) },
        takes: { try await SupabaseAPI.shared.fetchActivityNights("tagged_from_night_id", in: $0, since: $1) },
        saved: { try await SupabaseAPI.shared.fetchWantToTry() },
        tags: { try await SupabaseAPI.shared.fetchNightTags(nightIds: $0) },
        askable: { try await SupabaseAPI.shared.fetchAskableNights($0) },
        ask: { try await SupabaseAPI.shared.askOnFriendsNight($0) })
}

/// The questions an account answered on this phone, and when "Anyone else?" was first shown.
struct ActivityPromptStore {
    var defaults: UserDefaults = .standard
    static let keep = 400

    private func answeredKey(_ userId: String) -> String { "activity.prompts.answered.\(userId.lowercased())" }
    private func shownKey(_ userId: String) -> String { "activity.prompts.shown.\(userId.lowercased())" }

    func answered(_ userId: String) -> Set<String> {
        Set(defaults.stringArray(forKey: answeredKey(userId)) ?? [])
    }

    func answer(_ id: String, userId: String) {
        let old = (defaults.stringArray(forKey: answeredKey(userId)) ?? []).filter { $0 != id }
        defaults.set(Array(([id] + old).prefix(Self.keep)), forKey: answeredKey(userId))
    }

    func firstShown(_ userId: String) -> [String: Date] {
        let raw = defaults.dictionary(forKey: shownKey(userId)) as? [String: Double] ?? [:]
        return raw.mapValues { Date(timeIntervalSinceReferenceDate: $0) }
    }

    /// Kept for a month: a night stops asking long before that.
    func markShown(_ ids: [String], at now: Date, userId: String) {
        var shown = firstShown(userId).filter { now.timeIntervalSince($0.value) < 30 * 86_400 }
        for id in ids where shown[id] == nil { shown[id] = now }
        defaults.set(shown.mapValues { $0.timeIntervalSinceReferenceDate }, forKey: shownKey(userId))
    }
}

/// The screen a row opens.
enum ActivityPromptSheet: Identifiable, Equatable {
    /// A friend's night.
    case night(String)
    /// One of yours.
    case ownNight(String)
    /// Your take beside your friends'.
    case compare(String)
    /// "Who was there?" for one of yours.
    case who(String)

    var id: String {
        switch self {
        case .night(let id): return "night:" + id
        case .ownNight(let id): return "own:" + id
        case .compare(let id): return "compare:" + id
        case .who(let id): return "who:" + id
        }
    }
}

// MARK: - The model

@MainActor
final class ActivityPromptsModel: ObservableObject {
    static let shared = ActivityPromptsModel()

    @Published private(set) var items: [ActivityPrompt] = []
    /// What an answered row says in its buttons' place, until Activity loads again.
    @Published private(set) var settled: [String: String] = [:]
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var failures: [String: String] = [:]
    @Published var sheet: ActivityPromptSheet?

    private let source: ActivityPromptSource
    private let store: ActivityPromptStore
    private let userId: () -> String?
    private let now: () -> Date
    private let calendar: Calendar

    private var input: ActivityPromptInput?
    /// Friends' nights as they came, for "Add your side".
    private var nights: [String: SBNight] = [:]
    /// The night "Who was there?" is open for.
    private var asking: String?
    private var loading = false
    /// The account's turn, as `ActivityModel`'s: an answer for the last account is dropped.
    private var generation = 0

    init(source: ActivityPromptSource = .live, store: ActivityPromptStore = ActivityPromptStore(),
         userId: @escaping () -> String? = { SupabaseAPI.shared.userId }, now: @escaping () -> Date = { Date() },
         calendar: Calendar = .current) {
        self.source = source
        self.store = store
        self.userId = userId
        self.now = now
        self.calendar = calendar
    }

    /// Logged out, or another account signed in.
    func reset() {
        generation += 1
        loading = false
        input = nil
        nights = [:]
        asking = nil
        items = []
        settled = [:]
        busy = []
        failures = [:]
        sheet = nil
    }

    // MARK: Loading

    /// Fresh rows. A read that fails leaves out only what it was for; without the people there is
    /// nothing to go by, and what is on screen stays.
    func load(_ app: AppModel) async {
        guard app.serverLibraryApplied else { return }
        await load(db: app.db)
    }

    func load(db: AppDatabase) async {
        guard !loading, let me = userId() else { return }
        let started = generation
        let source = self.source
        loading = true
        defer { if started == generation { loading = false } }

        async let ownAnswer = try? source.ownPeople()
        async let followAnswer = try? source.follows()
        let (own, follows) = await (ownAnswer, followAnswer)
        guard started == generation, let follows else { return }
        let hidden = HiddenPeopleStore(userId: me).hidden()
        let sections = PeopleList.addingFollows(
            follows.map { OwnLorePerson(userId: $0.id, username: $0.username, displayName: $0.displayName,
                                        avatarUrl: $0.avatarUrl, nightsTogether: 0) },
            to: PeopleList.sections(own: own ?? OwnPeople.empty, hidden: hidden), myId: me, hidden: hidden)
        let followed = Set(follows.map { $0.id.lowercased() })
        let people = sections.lore.compactMap { row -> PromptPerson? in
            guard let id = row.userId else { return nil }
            return PromptPerson(id: id, username: row.username, name: row.name, avatarURL: row.avatarUrl,
                                nights: row.nightsTogether, lastDate: row.lastNightAt,
                                follows: followed.contains(id.lowercased()))
        }

        let at = now()
        // An Only me night is never asked about, or matched to a friend's.
        let evenings = db.evenings.values.filter { $0.privacy == nil }
        // Your latest nights are enough: a take on an older one is rare, and the address has a limit.
        let mine = evenings.filter { SupabaseAPI.isUUID($0.id) }.sorted { $0.date > $1.date }.prefix(40).map(\.id)
        let close = ActivityPrompts.closeCircle(people).prefix(50).map(\.id)
        let newSince = at.addingTimeInterval(-Double(ActivityPrompts.addedDays) * 86_400)
        let takesSince = at.addingTimeInterval(-Double(ActivityPrompts.recentDays) * 86_400)
        let wantsSaved = ActivityPrompts.weekend(now: at, calendar: calendar) != nil
        async let nightAnswer = Self.read(!close.isEmpty) { try await source.nights(close, newSince) }
        async let takeAnswer = Self.read(!mine.isEmpty) { try await source.takes(mine, takesSince) }
        async let savedAnswer = Self.read(wantsSaved) { try await source.saved() }
        let (posted, copies, saved) = await (nightAnswer, takeAnswer, savedAnswer)
        guard started == generation else { return }

        let friendNights = posted.compactMap { Self.friendNight($0) }
        // Tags for the nights a rule reads: yours on the same dates, and your last few.
        let recentDay = WeekRhythm.dayString(at, offset: -(ActivityPrompts.addedDays + 1), calendar: calendar)
        let dates = Set(friendNights.map(\.date))
        let wanted = evenings.filter { dates.contains(String($0.date.prefix(10))) || $0.date >= recentDay }.map(\.id)
        // Nil when they couldn't be read.
        let tags: [String: [NightTag]]? = try? await source.tags(wanted)
        let ownNights = evenings.map { Self.ownNight($0, db: db, tags: tags) }

        // Only the nights worth asking about are looked up.
        let byId = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let candidates = friendNights.filter { night in
            !night.taggedIds.contains(me.lowercased())
                && ActivityPrompts.plausiblyThere(night, own: ownNights, nightsTogether: byId[night.ownerId]?.nights ?? 0)
        }.map(\.id)
        var askable: Set<String> = []
        if !candidates.isEmpty, let open = try? await source.askable(candidates) { askable = open }
        guard started == generation else { return }

        nights = Dictionary(posted.map { posted -> (String, SBNight) in
            var night = posted
            if let p = byId[night.userId.lowercased()] {
                night.users = SBProfileSlim(username: p.username, avatarUrl: p.avatarURL)
            }
            return (night.id.lowercased(), night)
        }, uniquingKeysWith: { a, _ in a })
        input = ActivityPromptInput(
            me: me, people: people, webCount: sections.onLore.count + sections.notOnLore.count,
            friendNights: friendNights, ownNights: ownNights,
            takes: copies.compactMap { copy -> PromptTake? in
                guard let mine = copy.taggedFromNightId, let created = ActivityEvent.parseTimestamp(copy.createdAt)
                else { return nil }
                return PromptTake(copyId: copy.id, nightId: mine, personId: copy.userId, createdAt: created)
            },
            savedPlaces: saved.filter { !$0.isDone && $0.sourceNightId == nil }
                .map { PromptPlace(name: $0.placeName, latitude: $0.lat, longitude: $0.lng) },
            askable: askable)
        settled = [:]
        failures = [:]
        rebuild()
        store.markShown(items.filter { $0.kind == .anyoneElse }.map(\.id), at: at, userId: me)
    }

    /// A read's rows; none when it isn't wanted or didn't work.
    nonisolated private static func read<T>(_ wanted: Bool, _ work: () async throws -> [T]) async -> [T] {
        guard wanted, let rows = try? await work() else { return [] }
        return rows
    }

    private func rebuild() {
        guard var input, let me = userId() else { return }
        // A row settled just now stays where it is, saying so.
        input.answered = store.answered(me).subtracting(settled.keys)
        input.firstShown = store.firstShown(me)
        input.copied = Set(RankedCopies.all.keys).subtracting(settled.keys.map { String($0.dropFirst("were:".count)) })
        let built = ActivityPrompts.build(input, now: now(), calendar: calendar)
        arriveCalmly { items = built }
    }

    private static func places(_ stops: [(name: String, subtype: String?, kind: String?, lat: Double?, lng: Double?, time: Int?)])
        -> [PromptPlace] {
        // Someone's place is never matched on, whoever's night it is.
        stops.filter { !PrivatePlace.isPrivate(subtype: $0.subtype) && $0.kind != "private" }
            .map { PromptPlace(name: $0.name, latitude: $0.lat, longitude: $0.lng, timeMinutes: $0.time) }
    }

    private static func friendNight(_ n: SBNight) -> PromptFriendNight? {
        guard let created = ActivityEvent.parseTimestamp(n.createdAt) else { return nil }
        let stops = (n.stops ?? []).map {
            (name: $0.name, subtype: $0.subtype, kind: $0.placeKind, lat: $0.latitude, lng: $0.longitude, time: $0.timeMinutes)
        }
        return PromptFriendNight(id: n.id, ownerId: n.userId, title: n.title, date: n.date, createdAt: created,
                                 places: places(stops), taggedIds: Set((n.nightTags ?? []).compactMap(\.taggedUserId)))
    }

    /// `tags` nil: they couldn't be read, so nobody can say a night has nobody on it.
    private static func ownNight(_ ev: Evening, db: AppDatabase, tags: [String: [NightTag]]?) -> PromptOwnNight {
        let stops = ev.stopIds.compactMap { db.items[$0] }.map {
            (name: $0.name, subtype: $0.subtype, kind: nil as String?, lat: $0.latitude, lng: $0.longitude, time: $0.timeMinutes)
        }
        let on = (tags?[ev.id] ?? []) + (db.nightTags[ev.id] ?? [])
        return PromptOwnNight(id: ev.id, title: ev.title, date: ev.date, loggedAt: ev.loggedAt, places: places(stops),
                              peopleIds: Set(on.map(\.friend.id)),
                              hasPeople: !UntaggedNight.isUntagged(taggedCount: on.count, person: ev.person),
                              tagsKnown: tags != nil, isCopy: RankedCopies.source(of: ev.id) != nil,
                              bucket: db.eveningBucket[ev.id])
    }

    // MARK: Taps

    /// A tap on a row's words, or on one of its nights: straight to it.
    func open(_ prompt: ActivityPrompt, night: ActivityPrompt.Night? = nil) {
        FaceliftHaptics.play(.logTap)
        if prompt.kind == .movedCloser {
            // Your People web, on Profile.
            OwnProfileRouter.shared.request = OwnProfileRouter.Request()
            return
        }
        guard let id = (night ?? prompt.nights.first)?.id else { return }
        switch prompt.kind {
        case .take: sheet = .compare(id)
        case .yearAgo: sheet = .ownNight(id)
        case .anyoneElse: openWho(id)
        case .wereYouThere, .addYourSide, .added, .savedPlace, .movedCloser: sheet = .night(id)
        }
    }

    /// "I was there", "Add your side", "Add people".
    func yes(_ prompt: ActivityPrompt) {
        guard let night = prompt.nights.first, !busy.contains(prompt.id) else { return }
        FaceliftHaptics.play(.logTap)
        switch prompt.kind {
        case .wereYouThere:
            Task { await ask(prompt) }
        case .addYourSide:
            // You're tagged, so it's yours at once: ranking your own copy, as "Noah added you" does.
            RankTooRouter.shared.request = nights[night.id.lowercased()]?.toFeedPost()
        case .anyoneElse:
            openWho(night.id)
        case .take, .added, .yearAgo, .movedCloser, .savedPlace:
            break
        }
    }

    /// "Not me", "Not now", "Just me": remembered, and nobody is told. A friend's night is a plain
    /// row again.
    func no(_ prompt: ActivityPrompt) {
        guard let me = userId(), !busy.contains(prompt.id) else { return }
        FaceliftHaptics.play(.selection)
        store.answer(prompt.id, userId: me)
        failures[prompt.id] = nil
        rebuild()
    }

    /// Not tagged: the owner is asked, once, with the same row a share link's ask gives them.
    func ask(_ prompt: ActivityPrompt) async {
        guard let me = userId(), let night = prompt.nights.first, !busy.contains(prompt.id) else { return }
        let started = generation
        busy.insert(prompt.id)
        failures[prompt.id] = nil
        do {
            let result = try await source.ask(night.id)
            guard started == generation else { return }
            store.answer(prompt.id, userId: me)
            switch result {
            case .asked:
                settled[prompt.id] = NightAskRules.askedTitle(owner: prompt.people.first?.name)
                FaceliftHaptics.success()
            case .onNight:
                settled[prompt.id] = ActivityPromptCopy.alreadyOn
            case .own, .expired, .invalid:
                settled[prompt.id] = ActivityPromptCopy.askClosed
            }
        } catch {
            guard started == generation else { return }
            failures[prompt.id] = ActivityPromptCopy.askFailed
        }
        busy.remove(prompt.id)
    }

    private func openWho(_ nightId: String) {
        asking = nightId
        sheet = .who(nightId)
    }

    /// "Who was there?" closed: with someone added the row says so; closed as it was, it stays.
    func sheetClosed(db: AppDatabase) {
        guard let night = asking, let me = userId() else { return }
        asking = nil
        guard let ev = db.evenings[night],
              !UntaggedNight.isUntagged(taggedCount: db.nightTags[night]?.count ?? 0, person: ev.person) else { return }
        settle("anyone:" + night, ActivityPromptCopy.peopleAdded, me: me)
    }

    /// "I was there" on one of these friends' stops, on the route of your own night: it's answered,
    /// so "Were you there?" about their night goes, and each is a plain row.
    func answeredOnRoute(friendNights ids: [String]) {
        guard let me = userId() else { return }
        for id in ids.map({ "were:" + $0.lowercased() }) {
            store.answer(id, userId: me)
            settled[id] = nil
            failures[id] = nil
            items.removeAll { $0.id == id && $0.kind == .wereYouThere }
        }
        rebuild()
    }

    /// You ranked your own copy of a night you were asked about.
    func copiesChanged() {
        guard let me = userId() else { return }
        for prompt in items where prompt.kind == .addYourSide && settled[prompt.id] == nil {
            guard let id = prompt.nights.first?.id, RankedCopies.copy(of: id) != nil else { continue }
            settle(prompt.id, ActivityPromptCopy.onYourNights, me: me)
        }
    }

    private func settle(_ id: String, _ line: String, me: String) {
        store.answer(id, userId: me)
        settled[id] = line
    }

    /// After a block, that person's rows leave straight away.
    func removeBlocked() {
        items.removeAll { prompt in prompt.people.contains { SupabaseAPI.shared.isBlocked($0.id) } }
        input?.people.removeAll { SupabaseAPI.shared.isBlocked($0.id) }
    }

    /// Tests and screenshots: these rows, nothing loaded.
    func show(_ items: [ActivityPrompt], settled: [String: String] = [:]) {
        self.items = items
        self.settled = settled
    }
}

// MARK: - In Activity

/// Loads the rows as Activity opens, and owns the screens they open.
struct ActivityPromptsHost: ViewModifier {
    @ObservedObject var model: AppModel
    @ObservedObject var prompts: ActivityPromptsModel
    var loads = true
    @ObservedObject private var copies = RankedCopiesObserver.shared

    func body(content: Content) -> some View {
        content
            // Your nights are what most of these go by, so it waits for them.
            .task(id: model.serverLibraryApplied) { if loads { await prompts.load(model) } }
            .onChange(of: copies.version) { _, _ in prompts.copiesChanged() }
            .sheet(item: $prompts.sheet, onDismiss: { prompts.sheetClosed(db: model.db) }) { sheet in
                screen(sheet)
            }
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { prompts.sheet != nil }, set: { if !$0 { prompts.sheet = nil } })
    }

    @ViewBuilder private func screen(_ sheet: ActivityPromptSheet) -> some View {
        switch sheet {
        case .night(let id):
            OpenedNightPage(nightId: id, model: model)
        case .ownNight(let id):
            NightRecapView(eveningId: id, model: model, isPresented: isPresented)
        case .compare(let id):
            let night = model.db.evenings[id]
            CompareView(sourceNightId: id, title: night?.title ?? "", dateLabel: formatNightDate(night?.date ?? ""),
                        nightDate: night?.date, isPresented: isPresented)
        case .who(let id):
            WhoWasThereSheet(model: model, nightId: id, tagged: model.friendsOn(id, fetch: .idle), isPresented: isPresented)
        }
    }
}

/// One row, drawn as the inbox's others: the face, the words, the time. A question has its two
/// answers under the words, as "Jules asked to be added" does, and then says what came of it.
struct ActivityPromptRow: View {
    let prompt: ActivityPrompt
    @ObservedObject var prompts: ActivityPromptsModel
    let now: Date
    @ScaledMetric(relativeTo: .body) private var avatarSize: CGFloat = 44
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var settled: String? { prompts.settled[prompt.id] }

    /// "You have 6 photos from this night", only when another screen has looked already.
    private var photos: String? {
        guard prompt.kind == .addYourSide, settled == nil,
              let model = NightAddFinder.shared.known(prompt.nights.first?.id), model.offersOnPage, model.hasMine == false else { return nil }
        return NightAddPhotos.found(model.found.count, room: NightAddPhotos.limit)
    }

    var body: some View {
        let hasMore = ActivityPromptCopy.buttons(prompt.kind) != nil || prompt.nights.count > 1
        HStack(alignment: hasMore || typeSize.isAccessibilitySize ? .top : .center, spacing: 12) {
            face
            VStack(alignment: .leading, spacing: 4) {
                Button(action: { prompts.open(prompt) }) {
                    words
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("prompt.open")
                if prompt.nights.count > 1 { nightList }
                if let photos {
                    Text(photos).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                answer
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .animation(MotionEnv.still ? nil : Facelift.Motion.resolved(Facelift.Motion.settle, reduceMotion: reduceMotion),
                   value: settled)
        .failureHaptic(prompts.failures[prompt.id])
    }

    @ViewBuilder private var face: some View {
        if let person = prompt.people.first {
            ProfileLink(ref: FriendRef(id: person.id, username: person.username, displayName: person.name,
                                       avatarURL: person.avatarURL)) {
                AvatarView(url: person.avatarURL, initial: String(person.firstName.prefix(1)).uppercased(),
                           size: min(avatarSize, 56), bg: personFaceColor("u:" + person.id))
            }
            .accessibilityLabel(person.name)
        } else {
            // Your own night: a moon where a face would be.
            Image(systemName: "moon.stars")
                .font(Theme.body).dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundColor(Facelift.Colors.textSecondary)
                .frame(width: min(avatarSize, 56), height: min(avatarSize, 56))
                .background(Circle().fill(Facelift.Colors.fill))
                .accessibilityHidden(true)
        }
    }

    private var words: Text {
        var out = Text(prompt.lead).foregroundColor(Theme.text)
        if let title = prompt.title { out = out + Text(title).fontWeight(.semibold).foregroundColor(Theme.text) }
        out = out + Text(prompt.tail).foregroundColor(Theme.text)
        if !prompt.isOwnNight {
            out = out + Text(" " + ActivityInbox.timeLabel(prompt.date, now: now)).foregroundColor(Theme.textSecondary)
        }
        return out.font(Theme.body)
    }

    /// "Sam added new nights": each by its name.
    private var nightList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(prompt.nights) { night in
                Button(action: { prompts.open(prompt, night: night) }) {
                    HStack(spacing: 8) {
                        Text(night.title).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var answer: some View {
        if let settled {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").accessibilityHidden(true)
                Text(settled).fixedSize(horizontal: false, vertical: true)
            }
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .transition(.opacity)
            .accessibilityIdentifier("prompt.settled")
        } else if let titles = ActivityPromptCopy.buttons(prompt.kind) {
            VStack(alignment: .leading, spacing: 4) {
                ChipFlow(spacing: 8) {
                    WhoAddButton(title: titles.yes, done: false, busy: prompts.busy.contains(prompt.id), minWidth: 88,
                                 label: "\(titles.yes), \(prompt.nights.first?.title ?? "")",
                                 action: { prompts.yes(prompt) })
                        .accessibilityIdentifier("prompt.yes")
                    WhoAddButton(title: titles.no, done: false, quiet: true, minWidth: 88,
                                 label: "\(titles.no), \(prompt.nights.first?.title ?? "")",
                                 action: { prompts.no(prompt) })
                        .disabled(prompts.busy.contains(prompt.id))
                        .accessibilityIdentifier("prompt.no")
                }
                if let failure = prompts.failures[prompt.id] {
                    Text(failure).font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .transition(.opacity)
        }
    }
}

#if DEBUG
// MARK: - Screenshots (`prompts-activity`, `prompts-activity-more`, each `-dark`)

enum ActivityPromptShots {
    static let screens = ["prompts-activity", "prompts-activity-dark", "prompts-activity-more", "prompts-activity-more-dark"]

    private static func person(_ n: Int, _ username: String, _ name: String, nights: Int) -> PromptPerson {
        PromptPerson(id: String(format: "0de00000-0000-4000-8000-0000000000b%d", n), username: username, name: name,
                     nights: nights)
    }

    private static func night(_ id: String, _ title: String) -> ActivityPrompt.Night { .init(id: id, title: title) }

    /// People's nights and a question; or your own nights, the web and a saved place.
    static func items(_ screen: String, now: Date) -> [ActivityPrompt] {
        let sam = person(1, "samokafor", "Sam Okafor", nights: 5), jess = person(3, "jessr", "Jess Rivera", nights: 3)
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        if screen.hasPrefix("prompts-activity-more") {
            return [
                ActivityPrompt(id: "closer", kind: .movedCloser, date: ago(3), people: [sam],
                               lead: "You're up to 5 nights with Sam"),
                ActivityPrompt(id: "saved", kind: .savedPlace, date: ago(5), people: [jess, sam], nights: [night("n4", "Smalls")],
                               lead: "Jess and Sam went to ", title: "Bar Pisellino", tail: " last weekend. It\u{2019}s on your list."),
                ActivityPrompt(id: "year", kind: .yearAgo, date: now, nights: [night("n5", "Employees Only")],
                               lead: "A year ago tonight: ", title: "Employees Only"),
                ActivityPrompt(id: "anyone", kind: .anyoneElse, date: now, nights: [night("n6", "Smalls")],
                               lead: "", title: "Smalls", tail: ". Anyone else?"),
            ]
        }
        return [
            ActivityPrompt(id: "were1", kind: .wereYouThere, date: ago(1), people: [sam], nights: [night("n1", "Dante")],
                           lead: "Sam added ", title: "Dante", tail: ". Were you there?"),
            ActivityPrompt(id: "were2", kind: .wereYouThere, date: ago(2), people: [jess], nights: [night("n2", "Smalls")],
                           lead: "Jess added ", title: "Smalls", tail: ". Were you there?"),
            ActivityPrompt(id: "take", kind: .take, date: ago(3), people: [jess], nights: [night("n3", "WV Holiday Bar Crawl")],
                           lead: "Jess added their side of ", title: "WV Holiday Bar Crawl", tail: ". See how it compares with yours."),
            ActivityPrompt(id: "added", kind: .added, date: ago(4), people: [sam],
                           nights: [night("n7", "Bar Pisellino"), night("n8", "Employees Only")], lead: "Sam added new nights"),
        ]
    }
}

struct ActivityPromptShotScreen: View {
    let name: String
    @StateObject private var model = AppModel()
    @StateObject private var activity = ActivityModel(events: [])

    var body: some View {
        ActivityView(model: model, activity: activity, loads: false, previewRequests: [])
            .onAppear {
                let settled = name.hasPrefix("prompts-activity-more") ? [:] : ["were2": NightAskRules.askedTitle(owner: "Jess")]
                ActivityPromptsModel.shared.show(ActivityPromptShots.items(name, now: Date()), settled: settled)
            }
    }
}
#endif
