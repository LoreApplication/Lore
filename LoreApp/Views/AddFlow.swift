import SwiftUI
import MapKit
import LoreCore

/// Holds the flow's badge checks so leaving the flow can stop them.
@MainActor
private final class AddFlowBadgeTasks {
    var initial: Task<Void, Never>?
    var rewards: Task<Void, Never>?

    func cancelRewards() {
        rewards?.cancel()
        rewards = nil
    }

    func cancel() {
        initial?.cancel()
        initial = nil
        cancelRewards()
    }
}

/// Logging a night: one page (its name, who was there, where you went), ranking, then one page
/// (`RevealStepView`): where the night and each place came, Share this night and Done (Noah, Dec 29 2026).
/// A night that opens straight on ranking (the morning's draft, a past night) never had the first page, so
/// "Who was there?" is a row on the last one, and its Done opens it, once, when nobody is on the night
/// (`ShareEnding.doneAsksWho`). Wherever it asks, two or more faces in the night's photos change its words and nothing
/// else (`FacesAsk`).
struct AddFlowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @Binding var isPresented: Bool
    @Binding var didLogNight: Bool
    @State private var flow: FlowState
    /// Lore accounts on this night. They're tagged once it's ranked and saved.
    private var tagged: [SBFriend] {
        get { flow.tagged }
        nonmutating set { flow.tagged = newValue }
    }
    /// The night was made on the page, which asked who was there: nothing asks again after ranking.
    @State private var whoOnPage = false
    /// Who the page put on the night because they joined your plan for that date, and the date.
    @State private var pagePicks: (date: String, ids: Set<String>) = ("", [])
    /// The people from the page are on the saved night.
    @State private var whoKept = false
    /// The page's search for someone is open.
    @State private var findingPeople = false
    /// "New group from here" in that search, until the night is saved. Only while the stops and the people
    /// are still the ones it was made for.
    @State private var pageGroups: (writes: [StopPeopleWrite], stops: [StopPeopleDraft], people: WhoPeople)?
    @ObservedObject private var whoBook = WhoContactBook.shared
    /// What "Who was there?" has saved on the night so far, so its next save takes off anyone who
    /// was removed since.
    @State private var whoSaved: WhoSaved?
    /// Who was on the night when "Search for someone" opened: Skip goes back to them.
    @State private var whoBeforeSearch: (person: String, tagged: [SBFriend])?
    /// Contacts picked on "Who was there?" and who has been sent the night. Kept here so they're
    /// still there after "Search for someone" or a look back at the reveal.
    @State private var whoPicked: [PendingPerson] = []
    @StateObject private var whoSender = PersonalInviteSender()
    /// Claim tokens for people added on "Who was there?" who aren't on Lore yet. Made for the
    /// night once it has an id (the reveal), shared with the invite step after it.
    @State private var tokenMaker = PendingTokenMaker(nightId: nil)
    /// People not on Lore to send the night to, handed from "Who was there?" to the step after it.
    @State private var invitees: [PendingPerson] = []
    /// "Ask Sam for Theo’s number": the friend to ask, by `whoKey` of each name-only invitee.
    @State private var askFriends: [String: SBFriend] = [:]
    /// The page after "Who was there?": the rank, then the web (`RankMomentPage`), and what
    /// its Done goes on to.
    @State private var momentPage: RankMomentData?
    @State private var afterMoment: (() -> Void)?
    /// "Jake was at Smalls too": friends whose own logged night overlaps this one.
    @StateObject private var overlapSuggestions = WhoOverlapModel()
    /// Everyone who joined the plan you sent for this evening, and who among them has been
    /// pre-picked or taken off. Nobody is on the night until Done.
    @State private var planJoiners: [SBFriend] = []
    @State private var planPicks = PlanJoinPreselection()
    @State private var planJoinersRead: Task<PlanJoinersFetch.Found?, Never>?
    /// The server has said who joined, nobody included.
    @State private var planJoinersKnown = false
    /// The share option on "Who was there?": the night's link with its share token.
    @State private var sharer = NightSharer(nightId: nil)
    /// The people you usually go out with, read when "Who was there?" opens.
    @StateObject private var whoHistory = WhoHistory()
    /// The rank step's session. Made only once your nights have loaded (see `startRankingIfReady`).
    @State private var rankSession: RankSession? = nil
    /// New night out's draft on this phone. A new night only: "Rank it too" keeps none.
    @StateObject private var draft: LogDraftSession
    /// Opened on New Year's Eve (the feed's card, January 1, first run): the logging screen says
    /// "Log your New Year's Eve".
    private let newYearsEve: Bool
    /// A drafted night opened straight on ranking ("Rank it →"): ranking's X goes back to the
    /// night's details, filled in, rather than closing.
    private let opensDraftOnRanking: Bool
    /// Three short screens, or the one page.
    private let inSteps: Bool
    private let draftStore: LogDraftStore
    /// Log a night v2: the sun opens into last night when + is tapped (a new night only).
    @State private var sunOpening: Bool
    /// Opened from the nav's sun: nothing shows under the opening until the sun covers it.
    @State private var hiddenUnderSun: Bool
    /// The nav's sun was folded when tapped. Nil when the flow wasn't opened from it.
    private let sunFolded: Bool?
    /// The sun opening's own two taps: only when the nav's sun didn't already play them. `sunFolded`
    /// is set only for the one presentation "+" opens (RootView clears it when the sheet closes),
    /// so it can't carry over to an opening from anywhere else.
    private var sunPlaysHaptics: Bool {
        FaceliftHapticPlan.sunOpeningPlaysOwnHaptics(openedFromNavSun: sunFolded != nil)
    }
    /// Badges before tonight, and the tiers earned tonight (on the page after ranking).
    @State private var badgesBefore: [BadgeProgress]? = nil
    @State private var rewards: [BadgeProgress] = []
    @State private var badgeTasks = AddFlowBadgeTasks()
    /// The page after ranking has come in once, so it doesn't again on the way back to it.
    @State private var revealSeen = false
    /// "Who was there?" has been opened for this night, so Done doesn't open it.
    @State private var whoOpened = false
    /// It was opened by the page's Done: its own Done then ends the flow.
    @State private var finishesAfterWho = false
    /// Whether the night's photos have at least two faces in them, while nobody is on it.
    @StateObject private var facesAsk: NightFacesAsk
    /// The page after ranking, or "Who was there?", came up asking about them. Set as it opens: a look that
    /// ends later never changes words you're reading, and nothing waits for one.
    @State private var asksAboutFaces = false
    /// Your own past places, for the stops screen when the photos have nothing to offer. Read once.
    @State private var pastPlaces: [LogPastPlace] = []
    /// The log form's, kept through ranking and back.
    @State private var logMemory = LogNightMemory()
    /// The night's sky, on its way from its name to ranking.
    @State private var skyLeaving: LogNightSkyNight? = nil

    /// The space around every step of the flow.
    static let edgePadding: CGFloat = 18

    /// `prefill` starts somewhere other than the logging screen ("Rank it too" starts at ranking).
    /// `draftStore` is the phone's own store unless a test passes one, as is `faceFinder` the phone's Vision.
    init(model: AppModel, auth: AuthModel, isPresented: Binding<Bool>, didLogNight: Binding<Bool>,
         prefill: FlowState? = nil, newYearsEve: Bool = false, draftStore: LogDraftStore? = nil,
         sunFolded: Bool? = nil, faceFinder: NightFaceFinder = NightFaceFinder(),
         inSteps: Bool = LaunchFlags.nightInSteps) {
        self.model = model
        self.inSteps = inSteps
        self.auth = auth
        self.newYearsEve = newYearsEve
        _isPresented = isPresented
        _didLogNight = didLogNight
        var start = prefill ?? FlowState()
        opensDraftOnRanking = start.phase == "rank" && start.taggedFromNightId == nil && !start.isImport
        // A new night opens on the night you mean: last night the morning after, until it's
        // logged (`defaultLogNightDate`). A prompt's or a draft's date still wins (`draft.begin`).
        if prefill == nil {
            start.date = defaultLogNightDate(loggedNightDates: LastNightReminderScheduler.loggedNightDates(
                model.db.evenings.values, calendar: .current))
        }
        let store = draftStore ?? LogDraftStore.shared
        // The morning after a plan of yours, it opens on that night. A night you'd started typing wins.
        if prefill == nil, let plan = Self.lastNightsPlan(for: auth.prefillNightDate ?? start.date),
           store.restorableDraft == nil {
            start.date = auth.prefillNightDate ?? start.date
            start.fill(from: plan)
        }
        if prefill != nil, Self.keepsOnlyMe(start, typed: (draftStore ?? LogDraftStore.shared).restorableDraft) {
            start.onlyMe = true
        }
        _flow = State(initialValue: start)
        _sunOpening = State(initialValue: prefill == nil)
        self.sunFolded = sunFolded
        _hiddenUnderSun = State(initialValue: prefill == nil && sunFolded != nil
                                && !UIAccessibility.isReduceMotionEnabled)
        self.draftStore = store
        _draft = StateObject(wrappedValue: LogDraftSession.opening(start, store: store))
        _facesAsk = StateObject(wrappedValue: NightFacesAsk(finder: faceFinder))
    }

    /// Adding your side of a friend's night: your photos of it first.
    @ViewBuilder private var sidePhotos: some View {
        if let night = flow.taggedFrom {
            SidePhotosPage(post: night, thenRanks: true, model: NightAddFinder.shared.model(night.nightId ?? night.id),
                           onNext: { flow.phase = "rank" }, onClose: closeFlow)
        }
    }

    /// Your plan for that night, now that it's over (`PlanMorning`).
    static func lastNightsPlan(for nightDate: String, plans: [SentPlan]? = nil,
                               me: String? = SupabaseAPI.shared.userId, now: Date = Date()) -> SentPlan? {
        PlanMorning.plan(for: nightDate, in: plans ?? WeekPlans.shared.sent, ownerId: me, now: now, calendar: .current)
    }

    var body: some View {
        VStack {
            switch flow.phase {
            case "log":
                nightPage
            case "photos":
                sidePhotos
            case "rank":
                if let session = rankSession {
                    // "Rank it too" and a suggested past night open straight on ranking, so they
                    // need their own way out.
                    RankStepView(flow: $flow, session: session, model: model,
                                 onClose: opensOnRanking ? closeFlow : (opensDraftOnRanking ? backToDetails : nil),
                                 // A new night came from its page: back to it, until something is answered.
                                 onBack: opensOnRanking || opensDraftOnRanking ? nil : backToDetails)
                        .padding(session.ranker == nil ? Self.edgePadding : 0)
                } else {
                    // Your nights haven't loaded yet: ranking now would rank against an empty list.
                    RankWaitView(gate: model.rankGate,
                                 onRetry: { model.loadLibraryForRanking() },
                                 // A suggested past night's details are its card, which closing goes back to.
                                 onBack: opensOnRanking ? nil : backToDetails,
                                 onClose: opensOnRanking ? closeFlow : nil)
                        .padding(Self.edgePadding)
                }
            case "reveal":
                if let result = flow.result {
                    revealPage(result)
                }
            case "who":
                // Faces first (Dec 23), one tap each, and Done always works.
                if let result = flow.result {
                    WhoSuggestionsView(person: $flow.person, tagged: $flow.tagged,
                                       header: WhoNightHeader.from(result),
                                       history: whoHistory, book: .shared, overlap: overlapSuggestions, planJoiners: planJoiners,
                                       card: shareEndData(result), sharer: sharer,
                                       tokenMaker: tokenMaker,
                                       preview: InviteNightPreview(title: result.title,
                                                                   date: result.date.isEmpty ? flow.date : result.date,
                                                                   drafts: flow.stops),
                                       picked: whoPicked, sender: whoSender,
                                       onBack: {
                                           finishesAfterWho = false
                                           flow.phase = "reveal"
                                       },
                                       onSearch: {
                                           whoBeforeSearch = (flow.person, tagged)
                                           flow.phase = "who-search"
                                       },
                                       onDone: {
                                           saveWho(result.nightId)
                                           whoDone()
                                       },
                                       asksAboutFaces: asksAboutFaces)
                }
            case "who-search":
                // The full search, from "Search for someone". Save or Skip comes back to
                // "Who was there?", whose Done goes on.
                WhoWasThereView(person: $flow.person, tagged: $flow.tagged,
                                onSave: { person, friends, invitees in
                                    if let id = flow.result?.nightId {
                                        savePeople(nightId: id, person: person, friends: friends)
                                    }
                                    // People who aren't on Lore: one tap sends each of them the night.
                                    if invitees.isEmpty {
                                        flow.phase = "who"
                                    } else {
                                        startInvites(friends: friends, invitees: invitees)
                                    }
                                },
                                onSkip: {
                                    leavePeopleSearch()
                                    flow.phase = "who"
                                },
                                nightTitle: flow.result?.title ?? "",
                                tokenMaker: tokenMaker,
                                past: whoHistory.past, usual: whoHistory.usual,
                                overlap: overlapSuggestions.suggestions, planJoiners: planJoiners,
                                // Numbers picked earlier, and who has been sent the night already.
                                pendingPeople: whoPending, onPending: keepPending,
                                // With `peopleAtPlaces` the faces at each place say it, here and on the night's page.
                                stops: LaunchFlags.peopleAtPlaces ? [] : StopPeopleDraft.from(flow.stops),
                                onStopPeople: { writes in
                                    guard let id = flow.result?.nightId else { return }
                                    model.setStopPeople(nightId: id, writes: writes)
                                },
                                nights: model.nightsWithKnownTags,
                                nightTags: model.allTags,
                                nightId: flow.result?.nightId,
                                onLink: { plan, target, hash in model.linkNameOnly(plan, to: target, phoneHash: hash) },
                                onUndoLink: { model.undoLinkNameOnly($0) },
                                preview: InviteNightPreview(title: flow.result?.title ?? "",
                                                            date: flow.result?.date ?? flow.date,
                                                            drafts: flow.stops))
            case "always":
                AlwaysLocationPage(onContinue: askAlways)
            case "moment":
                if let page = momentPage {
                    RankMomentPage(data: page, onDone: {
                        // Once: a second tap while the flow closes does nothing. The page stays up under it.
                        guard let next = afterMoment else { return }
                        afterMoment = nil
                        next()
                        if flow.phase != "moment" { momentPage = nil }
                    })
                }
            case "invite":
                BatchInviteView(invitees: invitees, nightTitle: flow.result?.title ?? "",
                                tokenMaker: tokenMaker, onDone: { flow.phase = whoOnPage ? "reveal" : "who" },
                                askFriends: askFriends,
                                preview: InviteNightPreview(title: flow.result?.title ?? "",
                                                            date: flow.result?.date ?? flow.date,
                                                            drafts: flow.stops),
                                onSent: { whoSender.markSent(whoKey($0)) })
            default:
                EmptyView()
            }
        }
        // "Who was there?" (#357) and the page after it (#363's `RankMomentPage`) lay out their own
        // edges, as do Log a night v2's screens (#366).
        .padding(phaseOwnsEdges || flow.phase == "moment" ? 0 : Self.edgePadding)
        .overlay { skyHandoff }
        .modifier(LogNightSunOpening(opening: $sunOpening, contentHidden: $hiddenUnderSun,
                                     folded: sunFolded ?? false, playsHaptics: sunPlaysHaptics,
                                     flipsPlus: sunFolded != nil))
        .interactiveDismissDisabled()
        // Ranking commits the night just before the reveal, so the draft has done its job.
        .onChange(of: flow.phase) { old, phase in
            // A morning draft opened on ranking goes back to its name, so its people may never have been asked about.
            if old == "log", phase == "rank" {
                whoOnPage = whoOnPage || !inSteps || logMemory.askedWho || onNightCount > 0
                if logMemory.skyHeight > 0, !MotionEnv.still, !UIAccessibility.isReduceMotionEnabled {
                    skyLeaving = LogNightSkyNight(flow)
                }
            } else {
                skyLeaving = nil
            }
            if phase == "reveal" {
                draft.nightSaved()
                keepPagePeople()
                if opensDraftOnRanking { draftStore.nightLogged(date: flow.date) }
            }
            // Read during the reveal, so they're usually in when "Who was there?" opens.
            if phase == "reveal", asksWhoWasThere, !whoOnPage, planJoinersRead == nil {
                let date = flow.result.map { $0.date.isEmpty ? flow.date : $0.date } ?? flow.date
                let read = Task { await PlanJoinersFetch.load(nightDate: date) }
                planJoinersRead = read
                // The row to "Who was there?" names them.
                Task { @MainActor in
                    let found = await read.value
                    planJoinersKnown = found != nil
                    if let found, planJoiners.isEmpty { planJoiners = found.joiners }
                }
            }
            if phase == "reveal" || (phase == "who" && old == "reveal") {
                asksAboutFaces = FacesAsk.asks(faces: facesAsk.shows ? FacesAsk.minFaces : 0,
                                               offered: asksWhoWasThere && !whoOnPage, opened: whoOpened,
                                               onNight: onNightCount)
            }
            if phase == "who", !whoOpened {
                whoOpened = true
                pickPlanJoiners()
            }
            if phase == "who", tokenMaker.nightId != flow.result?.nightId {
                tokenMaker = PendingTokenMaker(nightId: flow.result?.nightId)
            }
            // From the reveal on, so its row has faces and they're in when "Who was there?" opens.
            if phase == "reveal", asksWhoWasThere, !whoOnPage, sharer.nightId != flow.result?.nightId {
                startWhoSuggestions()
            }
            if phase == "reveal" { loadRewards() }
        }
        // Someone taken off here is never pre-picked again.
        .onChange(of: tagged.map(\.id)) { old, new in planPicks.tagsChanged(from: old, to: new) }
        // Starts loading your nights now if the launch load failed, so they are usually in by
        // the time the details are done. Logging the details doesn't need them; ranking does.
        .onAppear {
            model.loadLibraryForRanking()
            startRankingIfReady()
            pastPlaces = LogPastPlace.from(model.db)
            if badgesBefore == nil, SupabaseAPI.shared.userId != nil {
                badgeTasks.initial?.cancel()
                badgeTasks.initial = Task { @MainActor in
                    guard !Task.isCancelled, isPresented else { return }
                    let rows = (try? await SupabaseAPI.shared.fetchMyBadgeProgress()) ?? []
                    guard !Task.isCancelled, isPresented else { return }
                    badgesBefore = rows
                }
            }
        }
        .onChange(of: flow.phase) { _, _ in
            startRankingIfReady()
            // Arriving at ranking without your nights: try loading them once more. Only here and
            // from Try again, never on a failed load itself, so an offline phone doesn't loop.
            if flow.phase == "rank" && rankSession == nil { model.loadLibraryForRanking() }
        }
        .onChange(of: model.rankGate) { _, _ in startRankingIfReady() }
        .onChange(of: isPresented) { _, presented in
            if !presented { badgeTasks.cancel() }
        }
        .onDisappear { badgeTasks.cancel() }
        .looksForFaces(facesAsk, in: flow.stops.flatMap(\.photos) + flow.photos, offered: asksWhoWasThere,
                       onNight: onNightCount)
    }

    @ViewBuilder private var skyHandoff: some View {
        if let skyLeaving {
            LogNightSkyHandoff(night: skyLeaving, height: logMemory.skyHeight) { self.skyLeaving = nil }
        }
    }

    private var onNightCount: Int { WhoPeople(person: flow.person, tagged: tagged).icons().count }

    /// The night, before it's ranked.
    private var nightPage: some View {
        LogNightView(flow: $flow, auth: auth, draft: draft, newYearsEve: newYearsEve,
                     onClose: { isPresented = false },
                     photoSource: flow.isImport || flow.taggedFromNightId != nil ? nil : DeviceNightDraftSources.shared,
                     makeDraft: { AutoDraftModel.onThisPhone($0, model: model) },
                     pastPlaces: pastPlaces,
                     // Only once your nights are known (`rankGate`).
                     firstNight: model.rankGate == .rank && model.db.evenings.isEmpty,
                     memory: $logMemory,
                     whoFaces: whoFaces, asksAboutFaces: facesAsk.shows, onFindPeople: findPeople,
                     inSteps: inSteps)
            .task { await whoBook.load() }
            .task(id: PageWhoAsk(date: flow.date, ready: model.rankGate == .rank)) { await loadPageHistory() }
            .task(id: flow.date) { await loadPageJoiners() }
            .sheet(isPresented: $findingPeople) { peopleSearch }
    }

    // MARK: Who was there, on the page

    /// What your usual people go by: the night's date, and your nights being in.
    private struct PageWhoAsk: Equatable { let date: String; let ready: Bool }

    /// Nil leaves "Who was there?" off the page: an Only me night has nobody on it.
    private var whoFaces: [WhoFaceSuggestion]? {
        guard asksWhoWasThere else { return nil }
        return WhoSuggestionsView.faces(history: whoHistory, book: whoBook, overlap: overlapSuggestions,
                                        planJoiners: planJoiners)
    }

    @MainActor
    private func loadPageHistory() async {
        await whoHistory.load(evenings: Array(model.db.evenings.values), nightTags: model.db.nightTags,
                              excludingNight: nil, nightDate: flow.date)
    }

    /// Who joined your plan for that night.
    @MainActor
    private func loadPageJoiners() async {
        let date = flow.date
        // Another night: whoever joined the plan for the last one goes with it.
        if pagePicks.date != date {
            let before = WhoPeople(person: flow.person, tagged: tagged)
            var people = before
            planPicks.takeBack(pagePicks.ids.filter { id in tagged.contains { $0.id == id } })
            pagePicks.ids.forEach { people.untag(id: $0) }
            draft.peopleFilledIn(people, before: before)
            tagged = people.tagged
            flow.person = people.person
            pagePicks = (date, [])
            planJoiners = []
        }
        let found = await PlanJoinersFetch.load(nightDate: date)
        if !Task.isCancelled, flow.date == date, let found {
            planJoiners = found.joiners
            // The ones you follow are ticked already, as on any "Who was there?". A draft has your own ticks.
            if asksWhoWasThere, !draft.restored {
                let before = WhoPeople(person: flow.person, tagged: tagged)
                var people = before
                for f in planPicks.picks(from: found.joiners, tagged: tagged, followedIds: found.followedIds) where people.tag(f) {
                    pagePicks.ids.insert(f.id)
                }
                draft.peopleFilledIn(people, before: before)
                tagged = people.tagged
                flow.person = people.person
            }
        }
    }

    private func findPeople() {
        whoBeforeSearch = (flow.person, tagged)
        findingPeople = true
    }

    /// Skip or Cancel on the search: who was on the night before it.
    private func leavePeopleSearch() {
        guard let before = whoBeforeSearch else { return }
        flow.person = before.person
        tagged = before.tagged
    }

    /// Find: the full search over the page. The night isn't saved yet, so nobody is sent anything from it.
    private var peopleSearch: some View {
        let stops = LaunchFlags.peopleAtPlaces ? [] : StopPeopleDraft.from(flow.stops)
        return WhoWasThereView(person: $flow.person, tagged: $flow.tagged,
                               onSave: { _, _, _ in findingPeople = false },
                               onSkip: {
                                   leavePeopleSearch()
                                   findingPeople = false
                               },
                               nightTitle: flow.title, tokenMaker: tokenMaker,
                               past: whoHistory.past, usual: whoHistory.usual, planJoiners: planJoiners,
                               pendingPeople: whoPending, onPending: keepPending,
                               skipTitle: "Cancel", stops: stops,
                               onStopPeople: { writes in
                                   pageGroups = (writes, stops, WhoPeople(person: flow.person, tagged: tagged))
                               },
                               nights: model.nightsWithKnownTags, nightTags: model.allTags,
                               onLink: { plan, target, hash in model.linkNameOnly(plan, to: target, phoneHash: hash) },
                               onUndoLink: { model.undoLinkNameOnly($0) },
                               sendsNow: false)
            .padding(Self.edgePadding)
            .background(Theme.background.ignoresSafeArea())
            .interactiveDismissDisabled()
    }

    /// Ranked and saved: the people from the page go on the night, once.
    private func keepPagePeople() {
        guard whoOnPage, !whoKept, asksWhoWasThere, let id = flow.result?.nightId else { return }
        whoKept = true
        tokenMaker = PendingTokenMaker(nightId: id)
        let people = WhoPeople(person: flow.person, tagged: tagged)
        guard !people.icons().isEmpty else { return }
        saveWho(id)
        model.setStopPeople(nightId: id, writes: flow.stops.peopleWrites(tagged: tagged))
        if let groups = pageGroups, groups.people == people, groups.stops == StopPeopleDraft.from(flow.stops) {
            model.setStopPeople(nightId: id, writes: groups.writes)
        }
    }

    /// Whoever is on the night from the page, isn't on Lore and hasn't been sent it.
    private var toSend: [PendingPerson] {
        guard whoOnPage, asksWhoWasThere else { return [] }
        return WhoPeople(person: flow.person, tagged: tagged).pending
            .map { name in whoPicked.first { $0.key == whoKey(name) } ?? PendingPerson(name: name) }
            .filter { !whoSender.sent.contains($0.key) }
    }

    /// The page after ranking. A friend's night you ranked already says who you were with, and an Only me
    /// night has nobody to ask about, invite or send it to.
    private func revealPage(_ result: RevealResult) -> some View {
        let onNight = WhoPeople(person: flow.person, tagged: tagged)
        let asks = asksWhoWasThere && !whoOnPage
        let toSend = self.toSend
        let openRow: (() -> Void)? = asks ? { openWho(thenFinish: false) } : toSend.isEmpty ? nil : {
            revealSeen = true
            startInvites(friends: tagged, invitees: toSend)
        }
        let faces = asks ? whoFacesToAdd(WhoSuggestionsView.faces(
            history: whoHistory, book: .shared, overlap: overlapSuggestions, planJoiners: planJoiners), people: onNight) : []
        return RevealStepView(result: result, person: joinedPersonNames(onNight.icons().map(\.name)),
                              onDone: revealDone,
                              onWho: openRow, sendTo: toSend.map(\.name),
                              joinedPlan: joinedPlan, asksAboutFaces: asksAboutFaces, faces: faces, moment: endMoment, offersShare: !flow.onlyMe,
                              nightTitle: { id in model.db.evenings[id]?.title },
                              cardScene: placed, animatesIn: !revealSeen)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                AddedPeopleNudge(people: tagged).padding(.horizontal, LN.edge)
            }
    }

    private func openWho(thenFinish: Bool) {
        revealSeen = true
        finishesAfterWho = thenFinish
        flow.phase = "who"
    }

    /// The page's Done. With nobody on the night, or someone from your plan still to confirm, the first
    /// one opens "Who was there?", and Done there ends the flow. It never asks twice.
    private func revealDone() {
        if whoOnPage, asksWhoWasThere {
            finishesAfterWho = true
            whoDone()
            return
        }
        if ShareEnding.doneAsksWho(offered: asksWhoWasThere, opened: whoOpened, onNight: onNightCount,
                                   joinersWaiting: !joinedPlan.isEmpty || planJoinersUnread) {
            openWho(thenFinish: true)
            return
        }
        // Back from "Who was there?" with the chevron: this Done is the one that keeps who was picked.
        if whoOpened, let id = flow.result?.nightId { saveWho(id) }
        finish()
    }

    /// The people for "Who was there?": your usual ones, the night's share link, and (once the save has
    /// linked the night with friends' stops) anyone whose own night overlaps.
    private func startWhoSuggestions() {
        let nightId = flow.result?.nightId
        sharer = NightSharer(nightId: nightId)
        let history = whoHistory, evenings = Array(self.model.db.evenings.values), tags = self.model.db.nightTags
        let date = flow.result?.date ?? flow.date
        Task { @MainActor in
            await history.load(evenings: evenings, nightTags: tags, excludingNight: nightId, nightDate: date)
        }
        let taggedIds = Set(tagged.map(\.id))
        let overlap = overlapSuggestions
        let model = self.model
        Task { @MainActor in
            await overlap.load(nightId: nightId, meId: SupabaseAPI.shared.userId, taggedIds: taggedIds,
                               blockedIds: SupabaseAPI.shared.blockedIds,
                               isLinkPending: { nightId.map { model.willLink($0) } ?? false })
        }
    }

    /// The people picked who aren't on Lore, for "Search for someone": those still on the night, with
    /// who has been sent it.
    private var whoPending: [PendingPerson] {
        let onNight = WhoPeople(person: flow.person, tagged: tagged)
        return whoPicked.filter { onNight.contains(name: $0.name) }.map { saved in
            var p = saved
            if whoSender.sent.contains(p.key) { p.invited = true }
            return p
        }
    }

    private func keepPending(_ waiting: [PendingPerson]) {
        whoPicked = waiting
        for p in waiting where p.invited { whoSender.markSent(p.key) }
    }

    /// Offers who joined your plan, the ones you follow picked, if you're still choosing when they arrive: after Done it's
    /// too late to add anyone you haven't seen.
    private func pickPlanJoiners() {
        guard let read = planJoinersRead else { return }
        Task { @MainActor in
            var found = await read.value ?? .init()
            // It couldn't be read during the reveal: once more, now that it's needed.
            if await read.value == nil {
                let date = flow.result.map { $0.date.isEmpty ? flow.date : $0.date } ?? flow.date
                found = await PlanJoinersFetch.load(nightDate: date) ?? .init()
            }
            guard !found.joiners.isEmpty, flow.phase == "who" || flow.phase == "who-search" else { return }
            planJoiners = found.joiners
            var people = WhoPeople(person: flow.person, tagged: tagged)
            for f in planPicks.picks(from: found.joiners, tagged: tagged, followedIds: found.followedIds) { people.tag(f) }
            tagged = people.tagged
            flow.person = people.person
        }
    }

    /// The new screens (stops, capped ranking, reveal, Who was there) set their own edges,
    /// as in the mockup; the rest keep the flow's padding.
    private var phaseOwnsEdges: Bool {
        switch flow.phase {
        case "log", "reveal", "who", "always": return true
        case "rank": return rankSession != nil
        default: return false
        }
    }

    /// The tiers that went up tonight. The night has only just been saved, so the server is asked again
    /// if it doesn't know yet.
    private func loadRewards() {
        guard isPresented, rewards.isEmpty, SupabaseAPI.shared.userId != nil else { return }
        badgeTasks.cancelRewards()
        badgeTasks.rewards = Task { @MainActor in
            for wait in [2.0, 4.0] {
                do {
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                } catch {
                    return
                }
                guard !Task.isCancelled, isPresented, flow.phase == "reveal", rewards.isEmpty else { return }
                guard let before = badgesBefore,
                      let after = try? await SupabaseAPI.shared.fetchMyBadgeProgress() else { continue }
                guard !Task.isCancelled, isPresented else { return }
                rewards = LogEnd.rewards(before: before, after: after)
            }
        }
    }

    /// You sent a plan for this evening, and who joined it hasn't been read yet.
    private var planJoinersUnread: Bool {
        guard !planJoinersKnown, let me = SupabaseAPI.shared.userId else { return false }
        let night = flow.result.map { $0.date.isEmpty ? flow.date : $0.date } ?? flow.date
        // The plans this phone has already: last night's, or one for tonight that someone joined.
        return Self.lastNightsPlan(for: night) != nil
            || !PlanJoinPreselection.joiners(of: WeekPlans.shared.sent, nightDate: night, ownerId: me, now: Date()).isEmpty
    }

    /// First names of who joined your plan and isn't on the night yet.
    private var joinedPlan: [String] {
        let onNight = Set(tagged.map(\.id))
        return planJoiners.filter { !onNight.contains($0.id) }
            .map { f in whoName(of: f).split(separator: " ").first.map(String.init) ?? f.username }
    }

    /// "You're up to 5 nights with Ava", else a badge earned tonight, for the page after ranking.
    private var endMoment: String? {
        if model.savedTagsLoaded, let night = flow.result?.nightId {
            let evenings = Array(model.db.evenings.values), tags = model.allTags
            let before = whoPastPeople(evenings: evenings, nightTags: tags, excludingNight: night)
            let after = whoPastPeople(evenings: evenings, nightTags: tags)
            if let moved = LogEnd.webMoment(before: before, after: after) { return moved.title }
        }
        return rewards.first.map { ShareEnding.earned(LogEnd.rewardTitle($0, name: $0.kind.displayName)) }
    }

    /// Makes the rank step's session once the flow is on ranking and your nights have loaded.
    /// Until then the rank step waits (`RankWaitView`); a session is never made from the empty
    /// list, which would put the night at "#1 of 1".
    private func startRankingIfReady() {
        guard flow.phase == "rank", rankSession == nil else { return }
        rankSession = model.newNightRankSession(flow)
    }

    /// Back to the night's details, kept as they were: from the rank step's wait, from its first
    /// question, or from a drafted night's ranking. Ranking starts over when "Rank it" is tapped again.
    private func backToDetails() {
        rankSession = nil
        flow.phase = "log"
        // Only these can have a made-up name. On any other night it was typed, whatever it says.
        if opensDraftOnRanking || newYearsEve {
            flow.title = Self.titleBackOnDetails(flow.title, date: flow.date, username: auth.currentUsername,
                                                 askedAboutNewYearsEve: newYearsEve)
        }
        logMemory.putBackPeople(on: &flow)
        logMemory.step = .name
        // A place changed while ranking is in the draft too.
        draft.flowChanged(flow)
    }

    /// The name on the way back to the details. Ranking no longer writes a made-up name in, so
    /// whatever is on the night stays: a typed name, or a blank field waiting for one.
    static func titleBackOnDetails(_ title: String, date: String, username: String,
                                   askedAboutNewYearsEve: Bool) -> String {
        _ = (date, username, askedAboutNewYearsEve)
        return title
    }

    /// Whether the page after ranking has the row to "Who was there?".
    private var asksWhoWasThere: Bool { Self.asksWhoWasThere(flow) }

    static func asksWhoWasThere(_ flow: FlowState) -> Bool { flow.taggedFromNightId == nil && !flow.onlyMe }

    /// A night you typed as Only me and then opened another way (the morning draft of the same night)
    /// is still Only me.
    static func keepsOnlyMe(_ flow: FlowState, typed: LogDraft?) -> Bool {
        guard flow.taggedFromNightId == nil, !flow.isImport else { return false }
        return typed?.onlyMe == true && typed?.date == flow.date
    }

    private var opensOnRanking: Bool { flow.taggedFromNightId != nil || flow.isImport }

    /// Leaves without saving (nothing is committed before ranking finishes).
    private func closeFlow() { isPresented = false }

    private func finish() {
        didLogNight = true
        guard offersAlways else {
            isPresented = false
            return
        }
        PermissionNudgeStore().update { $0.offerAlways(at: Date()) }
        flow.phase = "always"
    }

    /// The page about Always and motion comes after this night, once ever (`PermissionNudgeRule.offersAlways`).
    /// Not when this night had another moment of its own, or one opens as the flow closes: What's
    /// New, New Year's and its Hall of Fame pack.
    private var offersAlways: Bool {
        guard !flow.isImport else { return false }
        let userId = SupabaseAPI.shared.userId
        let now = NewYearsClock.now()
        let newYears = newYearsEve || isNewYearsEve(flow.date) || NewYearsLook.at(now, calendar: .current) != nil
        let marked = flow.result.map { HallOfFameStore.shared.isMarked($0.nightId) } ?? false
        return PermissionNudgeRule.offersAlways(
            location: LocationManager.shared.nudgeAccess, log: PermissionNudgeStore().log,
            anotherMoment: marked || newYears || WhatsNewEvaluator.live.hasPending(userId: userId),
            now: Date())
    }

    /// Closes the flow. iOS's prompts wait for the sheet to go, so they're over the app.
    private func askAlways() {
        PermissionNudgeStore().update { $0.answerAlways(at: Date()) }
        isPresented = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            await AlwaysThenMotion.ask()
        }
    }

    /// "Who was there?"'s Done goes back to the page after ranking, which names them, or ends the flow when
    /// that page's Done opened it. A new tier of your web (#363, "It's a table now") gets its own page
    /// first, once: `RankMomentPage`.
    @MainActor
    private func whoDone() {
        let next: () -> Void = finishesAfterWho ? finish : { flow.phase = "reveal" }
        guard let page = rankMoment(person: flow.person, friends: tagged), page.moment.isUnlock else {
            next()
            return
        }
        afterMoment = next
        momentPage = page
        flow.phase = "moment"
    }

    /// Keeps who is on the screen as who was there.
    private func saveWho(_ nightId: String) {
        savePeople(nightId: nightId, person: flow.person, friends: tagged)
        forgetInvitesOfPeopleTakenOff()
    }

    /// Sent the night, then tapped off before Done: their link stops adding them, and "Sent" goes.
    private func forgetInvitesOfPeopleTakenOff() {
        let waiting = Set(WhoPeople(person: flow.person, tagged: tagged).pending.map(whoKey))
        whoSender.keepSent(waiting)
        let maker = tokenMaker
        Task { @MainActor in await maker.forgetAll(keeping: waiting) }
    }

    /// Saves who was there: the people on screen are the night's people. The night was logged with
    /// a "with" text already, so that counts as saved before the first time.
    private func savePeople(nightId: String, person: String, friends: [SBFriend]) {
        let before = whoSaved ?? WhoSaved(person: model.db.evenings[nightId]?.person ?? "")
        whoSaved = model.addPeople(nightId: nightId, person: person, friends: friends, replacing: before)
    }

    /// The invite step for people who aren't on Lore, from "Search for someone". Someone with only
    /// a name gets the friend to ask for their number, from your own nights only.
    private func startInvites(friends: [SBFriend], invitees: [PendingPerson]) {
        askFriends = [:]
        for p in invitees where p.phone == nil {
            askFriends[p.key] = askForNumberFriend(
                for: p.name, tagged: friends, evenings: Array(model.db.evenings.values),
                nightTags: model.allTags, excludingNight: flow.result?.nightId)
        }
        self.invitees = invitees
        flow.phase = "invite"
    }

    /// The page after "Who was there?" (web tiers pick): the rank first, the web small under it,
    /// and a new tier once. Nil for an imported night: it sets the tier quietly, and importers
    /// get one moment at the end (`ImportWebMomentView`).
    @MainActor
    private func rankMoment(person: String, friends: [SBFriend]) -> RankMomentData? {
        // Without your nights' tags a friend you've been out with counts as someone new, and the tier
        // it "unlocks" would be kept for good.
        guard let result = flow.result, model.savedTagsLoaded else { return nil }
        let store = WebTierStore.shared
        let me = SupabaseAPI.shared.userId
        let tonight = WebNightPerson.everyone(person: person, tagged: friends)
        let before = WebTally.people(evenings: Array(model.db.evenings.values), nightTags: model.allTags,
                                     excluding: result.nightId)
        guard let moment = WebMoment.make(before: before, tonight: tonight, date: result.date,
                                          thresholds: store.thresholds, seen: store.seen,
                                          importing: flow.isImport) else {
            // An imported night: the tier is set directly, with no unlock.
            let after = WebTally.adding(tonight, date: result.date, to: before)
            store.keep(store.thresholds.tier(count: after.count), userId: me)
            return nil
        }
        store.keep(moment.markTier, userId: me)
        let rank = model.db.eveningRank
        let scores = result.showNightScore ? eveningScoresFor(model.db) : [:]
        func title(at position: Int) -> String? {
            rank.indices.contains(position - 1) ? model.db.evenings[rank[position - 1]]?.title : nil
        }
        let above = result.position >= 2 ? title(at: result.position - 1) : nil
        let photo = result.photos.first?.image
        var neighbours: [RankNeighbour] = []
        if case .solo = moment.kind {
            neighbours = RankMomentCopy.neighbours(position: result.position, total: rank.count).compactMap { pos in
                let isTonight = pos == result.position
                guard let t = isTonight ? result.title : title(at: pos) else { return nil }
                var score: String?
                if isTonight {
                    score = result.showNightScore ? String(format: "%.1f", result.nightScore) : nil
                } else if rank.indices.contains(pos - 1), let value = scores[rank[pos - 1]] {
                    score = String(format: "%.1f", value)
                }
                return RankNeighbour(position: pos, title: t, score: score, isTonight: isTonight,
                                     photo: isTonight ? photo : nil, photoURL: nil)
            }
        }
        let name = auth.currentUsername
        return RankMomentData(title: result.title, date: result.date, position: result.position, total: result.total,
                              score: result.showNightScore ? String(format: "%.1f", result.nightScore) : nil,
                              justUnder: RankMomentCopy.justUnder(above), photo: photo, moment: moment,
                              owner: CircleOwner(id: me ?? "", firstName: name,
                                                 initial: name.first.map { String($0).uppercased() } ?? "Y",
                                                 avatarURL: nil),
                              neighbours: neighbours)
    }

    /// The share card, with who was there as the night has it now.
    private func shareEndData(_ result: RevealResult) -> ShareCardData {
        placed(Self.shareEndData(result, savedPerson: model.db.evenings[result.nightId]?.person))
    }

    /// The card with where the logged stops are.
    private func placed(_ card: ShareCardData) -> ShareCardData {
        var data = card
        // The sky on the card is over the night's real last stop, and its date line names the
        // neighborhood.
        data.venuePlaces = InviteCardScene.places(
            venues: data.venues.map { $0.name },
            stops: flow.stops.map { (name: $0.name, latitude: $0.latitude, longitude: $0.longitude) })
        data.area = InviteCardScene.area(areas: flow.stops.filter { !PrivatePlace.isPrivate(subtype: $0.subtype) }.map(\.area),
                                         places: data.venuePlaces)
        return data
    }

    /// The card names who was there as the night has it after "Who was there?"; the reveal's
    /// person when the night is gone or has none saved.
    static func shareEndData(_ result: RevealResult, savedPerson: String?) -> ShareCardData {
        let person = savedPerson.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        return RevealStepView.shareData(for: result, person: person.isEmpty ? result.person : person)
    }
}

// MARK: - A · the map fills in: the stops

/// What the log form remembers about each night, by its date, while a night is being logged.
struct LogNightMemory {
    /// What a night was filled in from: how many photos ("from 14 photos"), and the calendar event that
    /// named a stop, for the name chips.
    struct FilledFrom { var photoCount = 0; var eventTitle: String? = nil }

    /// The nights that have had their chance to fill themselves in.
    var tried: Set<String> = []
    /// Best guesses you said weren't a stop, or changed to another place: not offered again from the
    /// same photos. Another night's photos of that place still are.
    var notStops: [String: [PhotoSuggestStop]] = [:]
    var filledFrom: [String: FilledFrom] = [:]
    /// What Lore had filled in on a night the date has since left: it comes back with it.
    var awayStops: [String: [StopDraft]] = [:]
    var awayFills: [String: LogNightFill] = [:]
    /// The nights whose morning draft's own answers are on the form (`LogNightView.carryAnswers`).
    var carried: Set<String> = []
    /// The question that's up (`LogNightStep`). Nil until the form first opens.
    var step: LogNightStep? = nil
    /// "Who was there?" has been up.
    var askedWho = false
    /// How tall the night's sky was as it went to ranking. 0 without one.
    var skyHeight = 0.0
    /// Who was on an Only me night when it went to ranking, which has nobody on it. They're there again
    /// on the way back, for when Only me goes off.
    private(set) var peopleOff: WhoPeople? = nil

    mutating func keepPeople(of flow: FlowState) {
        let people = WhoPeople(person: flow.person, tagged: flow.tagged)
        if !people.icons().isEmpty { peopleOff = people }
    }

    mutating func putBackPeople(on flow: inout FlowState) {
        guard let people = peopleOff else { return }
        flow.person = people.person
        flow.tagged = people.tagged
        peopleOff = nil
    }
}

/// Log a night: three short screens (`LogNightStep`), or, with `LaunchFlags.nightInSteps` off, one page
/// (Noah, Dec 29 2026). It asks which night (`LNNightChoices`), its name, who was there, where
/// you went and who sees it. The night's photos become stops with nothing to type: they come in one after
/// the other, in time order, as the ribbon over them fills in from the real times. A best guess says so and
/// never blocks Rank. "Add a place" opens the search, and near it are the places the photos of that date
/// were taken (`LNPhotoSuggestions`), read again when the date changes; with nothing from the photos, a
/// quiet line and a few of your own past places as chips. You name it: suggestions show as chips while you do.
struct LogNightView: View {
    @Binding var flow: FlowState
    @ObservedObject var auth: AuthModel
    /// Saves what's entered as a draft on this phone and decides what the X does. The default
    /// keeps no draft (layout tests).
    @ObservedObject var draft = LogDraftSession(store: nil)
    /// Opened from the Jan 1 prompt (see `asksAboutNewYearsEve`).
    var newYearsEve: Bool = false
    var onClose: () -> Void
    /// Where last night's photos come from. Nil (tests, screenshots) reads nothing.
    var photoSource: NightDraftSources? = nil
    /// "Not a night out" answers (`NightDraftDismissalStore`): a dismissed night isn't filled in.
    var dismissals: NightDraftDismissalStore = .shared
    /// The night's draft, with what this account knows: its places, and what was answered on the
    /// morning's draft. Nil (tests): from `photoSource` alone.
    var makeDraft: ((String) -> AutoDraftModel)? = nil
    /// What was chosen on the morning's draft, and is still on this phone.
    var answers = NightDraftEditStore()
    /// Your own past places, for when there's nothing from the photos.
    var pastPlaces: [LogPastPlace] = []
    /// No night is logged yet, so any night will do.
    var firstNight = false
    /// Screenshots: the pins already down.
    var animatesIn: Bool = true
    /// What the quick dates count from. Nil: now (New Year's own clock on its prompt).
    var clock: (() -> Date)? = nil
    /// A stop's picked photos are still loading. Ranking reads them once, at the end.
    /// A count, as the stop's sheet can close (and another open) while its photos still load.
    @State private var photoLoads = 0
    /// The X's question is showing.
    @State private var confirmDiscard = false
    /// Finish later was tapped: photos still coming in, or being written, go in the draft before it closes.
    @State private var keeping: Task<Void, Never>? = nil
    /// The night couldn't be written on this phone.
    @State private var keepFailed = false
    /// The night whose photos are being read into stops. Only while the form still has that date:
    /// a new date doesn't wait for the last one's.
    @State private var draftingNight: String? = nil
    private var drafting: Bool { draftingNight == flow.date }
    /// What the form remembers about each night. The add flow holds it, as this screen is made again on
    /// the way back from ranking. Nil (tests, screenshots): held here.
    var memory: Binding<LogNightMemory>? = nil
    /// "Who was there?": the faces to tap, best first. Nil leaves it off the page (an Only me night).
    var whoFaces: [WhoFaceSuggestion]? = nil
    /// The photos have at least two faces in them and nobody was on the night: it asks who they were (`FacesAsk`).
    var asksAboutFaces = false
    /// Find: the search for anyone else.
    var onFindPeople: () -> Void = {}
    /// Three short screens, or the one page.
    var inSteps = LaunchFlags.nightInSteps
    /// The night's sky fills in over the three screens.
    var skyBuilds = LaunchFlags.nightSkyBuilds
    /// How tall the screen is, less with the keyboard up. 0 until it's known.
    @State private var room: CGFloat = 0
    /// Next, or Rank it, was tapped too soon: the line over it says what's missing, until it isn't.
    @State private var asked = false
    /// The date's choices are open, in place of its pill.
    @State private var choosingNight = false
    /// The question a night picked up again opened on, which says so.
    @State private var restoredOn: LogNightStep? = nil
    @State private var ownMemory = LogNightMemory()
    /// Each night's draft, made once: going back to a date while it's still being read waits for the
    /// same one instead of looking everything up again.
    @State private var builds: [String: Task<AutoDraftModel, Never>] = [:]
    /// Goes up when the night should be read again (photos were just turned on).
    @State private var fillRound = 0
    /// The date the screen opened on, whoever set it.
    @State private var openedOn: String? = nil
    @State private var photoAccess: DraftPhotoAccess? = nil
    @State private var photosLimited = false
    /// The places in the photos of the night's date.
    @StateObject private var photoSuggest = PhotoSuggestModel()
    /// The stop just taken off, while Undo shows, and what `notStops` was told about it.
    private struct Removed { let undo: LogStopUndo<StopDraft>; let night: String; let said: PhotoSuggestStop? }
    @State private var removed: Removed? = nil
    /// Pins dropped so far while the map fills in; nil once they're all down.
    @State private var shownPins: Int? = nil
    /// Goes up with each night's pins, so the last date's don't land on this one's stops.
    @State private var pinDrop = 0
    @State private var sheet: LogStopsSheet? = nil
    @FocusState private var nameFocused: Bool
    /// The name is being changed, so its suggestions show.
    @State private var naming = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // `LogNightMemory`, wherever it's held.
    private var held: Binding<LogNightMemory> { memory ?? $ownMemory }
    private var tried: Set<String> {
        get { held.wrappedValue.tried }
        nonmutating set { held.wrappedValue.tried = newValue }
    }
    private var notStops: [String: [PhotoSuggestStop]] {
        get { held.wrappedValue.notStops }
        nonmutating set { held.wrappedValue.notStops = newValue }
    }
    private var filledFrom: [String: LogNightMemory.FilledFrom] {
        get { held.wrappedValue.filledFrom }
        nonmutating set { held.wrappedValue.filledFrom = newValue }
    }
    private var awayStops: [String: [StopDraft]] {
        get { held.wrappedValue.awayStops }
        nonmutating set { held.wrappedValue.awayStops = newValue }
    }
    private var awayFills: [String: LogNightFill] {
        get { held.wrappedValue.awayFills }
        nonmutating set { held.wrappedValue.awayFills = newValue }
    }

    enum LogStopsSheet: Identifiable {
        case guess(String), add, replace(String), edit(String)
        /// Who was at one place, or at each of them.
        case who(String?)
        var id: String {
            switch self {
            case .who(let t): return "who-\(t ?? "")"
            case .guess(let t): return "guess-\(t)"
            case .add: return "add"
            case .replace(let t): return "replace-\(t)"
            case .edit(let t): return "edit-\(t)"
            }
        }
    }

    /// Rank is on once there's a stop and nothing is being looked up. A best guess never blocks, nor do
    /// photos still being read once you've added a stop yourself: the night no longer waits for them
    /// (on a slow connection they can take most of a minute).
    private var ready: Bool { rankWaitsFor == nil }

    /// Why Rank is off, on the line under it.
    private var rankWaitsFor: String? {
        BestGuess.rankWaitsFor(flow.stops.map { LogStopState(lookingUp: $0.pending, bestGuess: $0.bestGuess) },
                               photosLoading: photoLoads > 0)
    }

    /// The New Year's Eve wording. Only while the form is dated Dec 31: changing the date, or
    /// getting back a draft of another night, makes it an ordinary night.
    static func asksAboutNewYearsEve(openedFromPrompt: Bool, date: String) -> Bool {
        openedFromPrompt && isNewYearsEve(date)
    }
    private var isNYE: Bool { Self.asksAboutNewYearsEve(openedFromPrompt: newYearsEve, date: flow.date) }

    static let rankTitle = "Rank it"
    static let newYearsEveNote = "Same as any night."

    /// The stops, which the screen scrolls to while a stop is being searched.
    static let stopsSectionID = "log.stopsSection"
    static let nameSectionID = "log.nameSection"

    /// Kept for the stop cards' old hint (QuietLogFormTests).
    static let stopsHint = "Add them in the order you went."

    /// Rank needs a stop, and a name the person typed.
    private var canRank: Bool { ready && NightName.isNamed(flow.title) }

    /// The stops in the night's order (after-midnight last).
    private var ordered: [StopDraft] {
        flow.stops.sorted { nightTimelineKey($0.timeMinutes) < nightTimelineKey($1.timeMinutes) }
    }

    private var chips: [String] {
        NightNameChips.suggestions(autoName: "", date: flow.date, areas: flow.stops.map(\.area),
                                   categories: flow.stops.map(\.category),
                                   // The calendar event is the photos' night's: not on another date.
                                   eventTitle: filledFrom[flow.date]?.eventTitle)
    }

    /// "from 14 photos · west village", or nil with nothing to say. Never the date: that's at the top.
    private var note: String? {
        if draft.restored { return LogDraftSession.restoredNote.lowercased() }
        return placesNote
    }

    private var placesNote: String? {
        let area = NightNameChips.mainArea(flow.stops.map(\.area))?.lowercased()
        if let count = filledFrom[flow.date]?.photoCount, count > 0, !flow.stops.isEmpty {
            return ["from \(count) photos", area].compactMap { $0 }.joined(separator: " · ")
        }
        return isNYE ? Self.newYearsEveNote.lowercased() : area
    }

    private var now: Date { clock?() ?? (newYearsEve ? NewYearsClock.now() : Date()) }

    @ViewBuilder private var page: some View {
        if inSteps { stepPage } else { onePage }
    }

    // MARK: Three short screens

    /// The questions this night has: nobody is on an Only me night, so it isn't asked who was there.
    private var steps: [LogNightStep] {
        whoFaces == nil || flow.onlyMe ? [.places, .name] : LogNightStep.allCases
    }

    private var step: LogNightStep {
        let up = held.wrappedValue.step ?? .places
        return steps.contains(up) ? up : .name
    }

    /// One question, with one button under it that's always on: tapped too soon, it says why.
    private var stepPage: some View {
        VStack(spacing: 0) {
            // It stays while the questions change under it.
            if showsSky { sky }
            stepScreen
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { room = $0 }
        .background(LN.bg)
    }

    /// At the accessibility text sizes the words need the room, so there's the ribbon in the page instead.
    private var showsSky: Bool { skyBuilds && !typeSize.isAccessibilitySize }
    private var skyHeight: Double { NightSkyBuild.height(room: Double(room)) }

    /// Dark on a light page too: it's the night.
    private var sky: some View {
        LogNightSky(night: LogNightSkyNight(flow, shown: shownPins), height: skyHeight, waits: sheet != nil,
                    filling: shownPins != nil)
            .frame(height: CGFloat(skyHeight))
            .modifier(WhoWhereTap(open: choosesPlaces ? { sheet = .who(nil) } : nil))
            .overlay(alignment: .top) { stepBar }
            .environment(\.colorScheme, .dark)
            .animation(MotionEnv.still || reduceMotion ? nil : Facelift.Motion.quick, value: skyHeight)
    }

    /// Someone on Lore is on the night, and it has places to choose between.
    private var choosesPlaces: Bool {
        LaunchFlags.peopleAtPlaces && whoFaces != nil && !flow.onlyMe && !flow.tagged.isEmpty && flow.stops.count > 1
    }

    /// Who was at a place, small at the end of its row.
    private func faces(at stop: StopDraft) -> PlaceFaces? {
        guard choosesPlaces else { return nil }
        let there = flow.stops.placePeople(tagged: flow.tagged)[stop.tmpId] ?? []
        return PlaceFaces(place: stop.name, icons: WhoPeople(person: flow.person, tagged: flow.tagged).icons(at: there)) {
            sheet = .who(stop.tmpId)
        }
    }

    /// Close is always one tap away, so Finish later is too.
    private var stepBar: some View {
        let count = "\((steps.firstIndex(of: step) ?? 0) + 1) of \(steps.count)"
        return LNTopBar(label: count, spoken: "\(EmptyStateAction.logNight.buttonTitle), \(count)") {
            if step == .places {
                LNCircleButton(systemName: "xmark", label: "Close", action: closeTapped)
            } else {
                LNCircleButton(systemName: "chevron.left", label: "Back", action: back)
            }
        } right: {
            if step == .places {
                Color.clear.frame(width: 44, height: 44)
            } else {
                LNCircleButton(systemName: "xmark", label: "Close", action: closeTapped)
            }
        }
    }

    private var stepScreen: some View {
        let step = self.step
        // The name's own button stays over the keyboard: it's all that's left to do.
        return LNScreen(hidesActionsWithKeyboard: step != .name) {
            VStack(alignment: .leading, spacing: 0) {
                if !showsSky { stepBar }
                VStack(alignment: .leading, spacing: 9) {
                    switch step {
                    case .places: placesStep
                    case .people: peopleStep
                    case .name: nameStep
                    }
                }
                .padding(.top, showsSky ? Theme.spaceMD : 0)
                .padding(.horizontal, LN.edge)
                .padding(.bottom, Theme.spaceLG)
            }
        } actions: {
            VStack(spacing: Theme.spaceSM) {
                if asked, let missing {
                    Text(missing)
                        .ln(13.5, .semibold).foregroundColor(LN.pink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("log.missing")
                }
                LNButton(title: step == .name ? Self.rankTitle : step == .people && nobodyPicked ? Self.justMeTitle : Self.nextTitle,
                         glow: step == .name, action: goOn)
                    .accessibilityIdentifier(step == .name ? "log.rank" : "log.next")
            }
        }
        // A screen of its own, from its top.
        .id(step)
        .transition(.opacity)
        .background(LN.bg)
        .scrollDismissesKeyboard(.interactively)
    }

    static let nextTitle = "Next"
    static let justMeTitle = "Just me"
    static let placesQuestion = "Where did you go?"
    static let nameQuestion = "Name the night"

    private var nobodyPicked: Bool { WhoPeople(person: flow.person, tagged: flow.tagged).icons().isEmpty }

    @ViewBuilder private var placesStep: some View {
        // The first time someone new adds a night, until it's tapped away.
        FirstTipSlot(.log)
        heading(whichNight ?? Self.placesQuestion, size: 28)
        if choosingNight || whichNight == LogNightDates.firstHeadline {
            LNNightChoices(date: $flow.date, now: now, openedOn: openedOn, firstNight: firstNight && !newYearsEve,
                           onPicking: { choosingNight = $0 })
        } else {
            LNNightPill(date: flow.date, now: now, openedOn: openedOn) { choosingNight = true }
        }
        if let note = restoredOn == .places ? note : placesNote { quiet(note) }
        if !flow.stops.isEmpty, !showsSky { ribbon }
        stopsSection
    }

    @ViewBuilder private var peopleStep: some View {
        heading(asksAboutFaces ? FacesAsk.title : WhoQuick.title, size: 28)
        if restoredOn == .people { quiet(LogDraftSession.restoredNote.lowercased()) }
        LNWhoFaces(person: $flow.person, tagged: $flow.tagged, faces: whoFaces ?? [], onFind: onFindPeople)
            .padding(.top, Theme.spaceSM)
    }

    @ViewBuilder private var nameStep: some View {
        heading(Self.nameQuestion, size: 28)
        if restoredOn == .name { quiet(LogDraftSession.restoredNote.lowercased()) }
        LNNightNameField(title: $flow.title, focused: $nameFocused, naming: $naming, asks: false)
        if !chips.isEmpty { nameChips }
        LNWhoSees(onlyMe: onlyMe).padding(.top, Theme.spaceSM)
    }

    private func quiet(_ words: String) -> some View { Text(words).lnMono(11.5).foregroundColor(LN.text2) }

    /// What the button would still need. A place is enough to go on: only ranking waits for it to be found.
    private var missing: String? {
        switch step {
        case .places: return flow.stops.isEmpty ? rankWaitsFor : nil
        case .people: return nil
        case .name: return NightName.isNamed(flow.title) ? rankWaitsFor : NightName.prompt
        }
    }

    private func goOn() {
        if let missing {
            asked = true
            if step == .name, !NightName.isNamed(flow.title) { nameFocused = true }
            UIAccessibility.post(notification: .announcement, argument: missing)
            return
        }
        FaceliftHaptics.answer()
        if step == .name { rank() } else { show(1) }
    }

    private func back() {
        FaceliftHaptics.selection()
        show(-1)
    }

    private func show(_ way: Int) {
        guard let i = steps.firstIndex(of: step), steps.indices.contains(i + way) else { return }
        nameFocused = false
        asked = false
        choosingNight = false
        restoredOn = nil
        withAnimation(MotionEnv.still ? nil : Facelift.Motion.crossfade) { open(steps[i + way]) }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func open(_ step: LogNightStep) {
        held.wrappedValue.step = step
        if step == .people { held.wrappedValue.askedWho = true }
    }

    /// The first time the form opens. A night picked up again goes to its first question with no answer.
    private func openFirstStep() {
        guard inSteps, held.wrappedValue.step == nil else { return }
        guard draft.restored else { return open(.places) }
        let first = LogNightStep.firstUnfinished(stops: flow.stops.count, asksPeople: whoFaces != nil && !flow.onlyMe,
                                                 hasPeople: !nobodyPicked)
        open(first)
        restoredOn = first
    }

    // MARK: One page

    private var onePage: some View {
        LNScreen(hidesActionsWithKeyboard: true) {
            VStack(alignment: .leading, spacing: 0) {
                LNTopBar(label: "add a night", spoken: isNYE ? NewYearsEvePromptCard.title : EmptyStateAction.logNight.buttonTitle) {
                    LNCircleButton(systemName: "xmark", label: "Close", action: closeTapped)
                } right: {
                    // As wide as the X, so the label is centred.
                    Color.clear.frame(width: 44, height: 44)
                }
                // Which night, its name, who was there, where you went, who sees it.
                VStack(alignment: .leading, spacing: 9) {
                    // The first time someone new adds a night, until it's tapped away.
                    FirstTipSlot(.log)
                    LNNightChoices(date: $flow.date, now: now, openedOn: openedOn, firstNight: firstNight && !newYearsEve)
                    if let whichNight { heading(whichNight, size: 28) }
                    nameBlock
                    if let whoFaces {
                        heading(asksAboutFaces ? FacesAsk.title : WhoQuick.title, size: 21).padding(.top, Theme.spaceMD)
                        LNWhoFaces(person: $flow.person, tagged: $flow.tagged, faces: whoFaces, onFind: onFindPeople)
                    }
                    heading(whereTitle, size: 21).padding(.top, Theme.spaceMD)
                    if let note { Text(note).lnMono(11.5).foregroundColor(LN.text2) }
                    if !flow.stops.isEmpty { ribbon }
                    stopsSection
                    onlyMeRow
                }
                .padding(.horizontal, LN.edge)
                .padding(.bottom, Theme.spaceLG)
            }
        } actions: {
            VStack(spacing: Theme.spaceSM) {
                LNButton(title: Self.rankTitle, disabled: !canRank, glow: canRank) { FaceliftHaptics.answer(); rank() }
                if let rankWaitsFor {
                    Text(rankWaitsFor)
                        .ln(13.5, .semibold).foregroundColor(LN.text2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("log.rankWaits")
                }
            }
        }
        .background(LN.bg)
        .scrollDismissesKeyboard(.interactively)
    }

    private var ribbon: some View {
        LogNightRibbon(stops: $flow.stops, shown: shownPins)
            .padding(.horizontal, -LN.edge)
            .padding(.top, typeSize.isAccessibilitySize ? NightRibbonView.labelOverhang : 0)
    }

    var body: some View {
        ScrollViewReader { scroll in
            page.onChange(of: naming) { _, on in if on, !inSteps { showName(scroll) } }
        }
        // Not the system dialog: iOS 26 draws that as a see-through glass popover. This card is solid.
        .overlay {
            if confirmDiscard {
                // Inside the flow's usual edges, as before: the card is solid and centred at every
                // text size (LogDraftAutosaveTests).
                closeQuestion
                    .padding(AddFlowView.edgePadding)
                    .transition(.opacity)
            }
        }
        .animation(Facelift.Motion.quick, value: confirmDiscard)
        .sheet(item: $sheet) { which in sheetView(which) }
        .onAppear {
            // Morning debrief's date, then a saved draft (which wins) on an empty new night.
            draft.begin(&flow, prefillDate: auth.prefillNightDate)
            // Only when set: writing nil again still publishes, re-rendering the whole app.
            if auth.prefillNightDate != nil { auth.prefillNightDate = nil }
            openedOn = flow.date
            carryAnswers()
            readPhotoAccess()
            openFirstStep()
        }
        // Before the draft's own `onChange` below, so it never saves the last night's stops under this one.
        .onChange(of: flow.date) { _, date in dateChanged(to: date) }
        // Each date gets one chance to fill itself in; a date left while it's being read drops it.
        .task(id: FillAsk(date: flow.date, round: fillRound)) {
            guard let photoSource, suggestsPhotos else { return }
            await fillFromPhotos(photoSource)
        }
        .task(id: removed?.undo.stop.tmpId) { await hideUndo() }
        // The places in that day's photos: again for every date, and once photos are allowed.
        .task(id: photoSuggestAsk) {
            guard let photoSource, let ask = photoSuggestAsk else { return }
            await photoSuggest.load(date: ask.date, stops: flow.stops.map(\.photoSuggestStop) + (notStops[ask.date] ?? []),
                                    sources: photoSource)
        }
        // Back from Settings, where photos may have been turned on.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            readPhotoAccess()
        }
        // Every change (name, date, a stop, its time, star or photos) updates the draft.
        .onChange(of: LogDraftSignature(flow)) { _, _ in draft.flowChanged(flow) }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapCloseNotification)) { _ in
            closeTapped()
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapKeepEditingNotification)) { _ in
            keepEditing()
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapDiscardNotification)) { _ in
            if confirmDiscard { discardAndClose() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapFinishLaterNotification)) { _ in
            if confirmDiscard { finishLater() }
        }
        #endif
    }

    // MARK: The name, with chips while naming

    /// The night's name on one line, and its suggestions while it's being changed.
    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: 9) {
            LNNightNameField(title: $flow.title, focused: $nameFocused, naming: $naming)
            if !NightName.isNamed(flow.title) {
                Text(NightName.prompt)
                    .ln(13.5, .semibold)
                    .foregroundColor(LN.pink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("night.namePrompt")
            }
            if naming, !chips.isEmpty { nameChips }
        }
        .padding(.top, Theme.spaceSM)
        .id(Self.nameSectionID)
    }

    /// The name and its chips over the keyboard, once it's up: by itself iOS only keeps the field clear.
    private func showName(_ scroll: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard naming else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                scroll.scrollTo(Self.nameSectionID, anchor: .center)
            }
        }
    }

    private var nameChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chips, id: \.self) { chip in
                    LNNameChip(title: chip, on: flow.title == chip) {
                        LNHaptics.selection()
                        nameFocused = false
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                            flow.title = flow.title == chip ? "" : chip
                            naming = false
                        }
                    }
                }
            }
            .padding(.horizontal, LN.edge)
        }
        .padding(.horizontal, -LN.edge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Name the night: suggestions")
    }

    // MARK: The stops

    /// "Add a place" first on an empty night, under the stops once there's one. Then the day's photos;
    /// with no stops, the permission that would have helped and, last, your own past places when the
    /// photos have nothing.
    private var stopsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if flow.stops.isEmpty { addAStop }
            if !flow.stops.isEmpty || removedRow != nil { stopsCard }
            if !flow.stops.isEmpty { LNAddPlaceLink { sheet = .add } }
            if drafting {
                HStack(spacing: Theme.spaceSM) {
                    ProgressView()
                    // Not "photos" when they're off: then it's from the calendar and the places Lore noticed.
                    Text(photoAccess == .allowed ? PhotoSuggestText.reading(date: flow.date)
                         : "Filling in \(PhotoSuggestText.day(flow.date))").lnMono(11.5).foregroundColor(LN.text2)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            } else if shownPins == nil {
                photoSuggestions
                if flow.stops.isEmpty {
                    permissionRow
                    if showsPastPlaces { LNPastPlaces(places: pastPlaces, onAdd: addPastPlace) }
                }
            }
        }
        .id(Self.stopsSectionID)
    }

    /// The night's places in order, in one card.
    private var stopsCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(ordered.enumerated()), id: \.element.tmpId) { i, stop in
                if removedRow == i { removedLine }
                if shownPins.map({ i < $0 }) ?? true {
                    LNStopRow(stop: stop, number: i + 1, left: flow.stops.leftToSave(stop.tmpId),
                              isFirst: i == 0, faces: faces(at: stop), action: {
                        sheet = stop.bestGuess ? LogStopsSheet.guess(stop.tmpId) : LogStopsSheet.edit(stop.tmpId)
                    }, onRemove: {
                        FaceliftHaptics.answer(adds: false)
                        remove(stop.tmpId)
                    })
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            if let removedRow, removedRow >= flow.stops.count { removedLine }
        }
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(LN.card))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var addAStop: some View {
        LNAddStopButton { sheet = .add }.padding(.vertical, 3)
    }

    /// Who will see it, there from the start, and the one quiet choice about it. Off is shared, as ever.
    private var onlyMeRow: some View { OnlyMeRow(isOn: onlyMe).padding(.top, Theme.spaceSM) }

    private var onlyMe: Binding<Bool> {
        Binding(get: { flow.onlyMe }, set: { on in
            // The switch taps by itself. It's the person's choice from here on, on any date.
            flow.onlyMe = on
            flow.filled?.onlyMe = false
            // Or the morning draft's would turn it back on the next time this opens.
            if !on { answers.shareAgain(flow.date) }
        })
    }

    /// An empty night's question about the night itself: New Year's Eve, or a first night, which can be any.
    private var whichNight: String? {
        guard flow.stops.isEmpty, !drafting else { return nil }
        if isNYE { return NewYearsEvePromptCard.title }
        return firstNight && flow.date == (openedOn ?? flow.date) ? LogNightDates.firstHeadline : nil
    }

    /// Over the places: "Where did last night take you?" until there's one.
    private var whereTitle: String {
        guard flow.stops.isEmpty, !drafting, whichNight == nil else { return Self.stopsTitle }
        return PhotoSuggestText.headline(date: flow.date, now: now, calendar: .current)
    }

    static let stopsTitle = "Where you went"

    private func heading(_ title: String, size: CGFloat) -> some View {
        Text(title)
            .lnSerif(size).tracking(-0.02 * size).foregroundColor(LN.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Places from the day's photos

    /// How they look is `LNPhotoSuggestions`' (LogNightRitual.swift); this only hands it the day.
    private var photoSuggestions: some View {
        LNPhotoSuggestions(date: flow.date, access: suggestsPhotos ? photoAccess : nil, limited: photosLimited,
                           phase: photoSuggest.date == flow.date ? photoSuggest.phase : .reading,
                           suggestions: openSuggestions, thumbnails: photoSuggest.thumbnails,
                           hasStops: !flow.stops.isEmpty, skipsNoPhotos: inSteps, onAdd: add)
    }

    /// The one permission that would have filled this night in, if any (`PermissionNudgeRule`).
    @ViewBuilder private var permissionRow: some View {
        if let photoSource, let nudgeMoment {
            PermissionNudgeSlot(moment: nudgeMoment, services: photoSource.nudges, onAnswered: permissionAnswered)
        }
    }

    /// Only once the photos Lore can read have had nothing to offer for the night's date.
    private var nudgeMoment: PermissionNudgeMoment? {
        guard suggestsPhotos, flow.stops.isEmpty, let photoAccess else { return nil }
        if photoAccess == .allowed {
            guard photoSuggest.date == flow.date, case .nothing = photoSuggest.phase else { return nil }
        }
        return .emptyNight(date: flow.date)
    }

    /// A new night of your own. A friend's night and an imported one have their stops.
    private var suggestsPhotos: Bool { photoSource != nil && flow.taggedFromNightId == nil && !flow.isImport }

    /// That day's places that aren't on the night yet.
    private var openSuggestions: [PhotoPlaceSuggestion] {
        guard photoSuggest.date == flow.date else { return [] }
        return PhotoSuggestRules.remaining(photoSuggest.suggestions,
                                           stops: flow.stops.map(\.photoSuggestStop) + (notStops[flow.date] ?? []),
                                           calendar: .current)
    }

    /// What to read the photos for: the night's date, once photos are allowed and the night has
    /// had its chance to fill itself in (`fillFromPhotos`), so no place is looked up twice.
    private struct PhotoSuggestAsk: Equatable { let date: String }
    private var photoSuggestAsk: PhotoSuggestAsk? {
        guard suggestsPhotos, photoAccess == .allowed, tried.contains(flow.date), !drafting else { return nil }
        return PhotoSuggestAsk(date: flow.date)
    }

    /// Only when that day's photos have nothing (left) to offer: never beside the photos' own places,
    /// and not while they're being read.
    private var showsPastPlaces: Bool {
        guard !pastPlaces.isEmpty else { return false }
        guard suggestsPhotos, photoAccess == .allowed else { return true }
        guard photoSuggest.date == flow.date else { return false }
        switch photoSuggest.phase {
        case .nothing: return true
        case .found: return openSuggestions.isEmpty
        case .idle, .reading: return false
        }
    }

    private func readPhotoAccess() {
        guard let photoSource else { return }
        photoAccess = photoSource.photoAccess
        photosLimited = photoSource.photosLimited
    }

    @ViewBuilder
    private func sheetView(_ which: LogStopsSheet) -> some View {
        switch which {
        case .guess(let id):
            if let stop = flow.stops.first(where: { $0.tmpId == id }) {
                BestGuessSheet(stop: stop, onPick: { place in confirm(id, as: place) },
                               onSomewhereElse: {
                                   changePlace(id)
                               },
                               onNotAStop: {
                                   FaceliftHaptics.answer(adds: false)
                                   remove(id)
                                   sheet = nil
                               })
            }
        case .add:
            AddStopSheet(stops: $flow.stops, onDone: { sheet = nil })
        case .replace(let id):
            AddStopSheet(stops: $flow.stops, replacing: id, onDone: { sheet = nil })
        case .who(let id):
            WhoAtPlaceSheet(places: ordered.map { .init(id: $0.tmpId, name: $0.name) }, only: id, friends: flow.tagged,
                            nameOnly: WhoPeople(person: flow.person, tagged: flow.tagged).pending,
                            there: flow.stops.placePeople(tagged: flow.tagged)) { there in
                for i in flow.stops.indices {
                    guard let here = there[flow.stops[i].tmpId] else { continue }
                    flow.stops[i].notHere = Set(flow.tagged.map { $0.id.lowercased() }).subtracting(here)
                }
            }
        case .edit(let id):
            StopEditSheet(stops: $flow.stops, tmpId: id, onPhotosLoading: { photoLoads += $0 ? 1 : -1 },
                          onChangePlace: { changePlace(id) }, onRemove: remove, onDone: { sheet = nil })
        }
    }

    /// "Somewhere else" and "Change place": the search, for the stop that's there.
    private func changePlace(_ id: String) {
        guard let stop = flow.stops.first(where: { $0.tmpId == id }) else { return }
        FaceliftHaptics.play(.open)
        // The place it's changed to can be anywhere, so the one it had is what says not to offer it
        // again from the photos. While it's still on the night, it isn't offered anyway.
        notStops[flow.date, default: []].append(stop.photoSuggestStop)
        sheet = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { sheet = .replace(id) }
    }

    // MARK: Actions

    private func rank() {
        // A night name is one line: no newline is ever saved (see `singleLineText`).
        flow.title = NightName.saved(flow.title)
        // A name you typed is what you'll know the night by when you compare it with others.
        guard NightName.isNamed(flow.title) else {
            naming = true
            nameFocused = true
            return
        }
        // Nobody is on an Only me night: "Who was there?" isn't on its page. Only now: still on the page,
        // turning Only me off again brings back who you added.
        if flow.onlyMe {
            // Kept, so they're back on the way out of ranking (Noah, 8ad7f8140).
            held.wrappedValue.keepPeople(of: flow)
            flow.person = ""
            flow.tagged = []
        }
        held.wrappedValue.skyHeight = inSteps && showsSky ? skyHeight : 0
        flow.phase = "rank"
    }

    /// "Where were you?": the guess itself (nil) or another place. Either way it's checked.
    private func confirm(_ id: String, as place: DraftPlaceCandidate?) {
        LNHaptics.play(.soft)
        guard let i = flow.stops.firstIndex(where: { $0.tmpId == id }) else { return }
        if let place {
            // An alternative can be too far from the photos to cover them by itself.
            notStops[flow.date, default: []].append(flow.stops[i].photoSuggestStop)
            flow.stops[i].guessAlternatives = [DraftPlaceCandidate(
                name: flow.stops[i].name, category: flow.stops[i].category,
                latitude: flow.stops[i].latitude ?? place.latitude, longitude: flow.stops[i].longitude ?? place.longitude,
                area: flow.stops[i].area, subtype: flow.stops[i].subtype)] + flow.stops[i].guessAlternatives.filter { $0 != place }
            flow.stops[i].name = place.name
            flow.stops[i].category = place.category
            flow.stops[i].subtype = place.subtype
            flow.stops[i].area = place.area
            flow.stops[i].latitude = place.latitude
            flow.stops[i].longitude = place.longitude
        }
        flow.stops[i].bestGuess = false
        sheet = nil
    }

    /// One of your past places, on the night.
    private func addPastPlace(_ p: LogPastPlace) {
        LNHaptics.selection()
        flow.stops.append(StopDraft(tmpId: IDGen.next(), name: p.name, category: p.category, subtype: p.subtype, area: p.area,
                                    pending: false, timeMinutes: newStopTime(after: flow.stops.map(\.timeMinutes)),
                                    latitude: p.latitude, longitude: p.longitude))
    }

    /// A place from the day's photos, on the night at the time they were taken, with its photos (as a
    /// stop the night filled in itself has). The stop is there at once and the photos follow. One Lore
    /// isn't sure of stays a best guess: "Smalls?", with a Check.
    private func add(_ s: PhotoPlaceSuggestion) {
        guard let photoSource else { return }
        LNHaptics.play(.soft)
        let id = IDGen.next()
        var stop = StopDraft(tmpId: id, name: s.place.name, category: s.place.category, subtype: s.place.subtype,
                             area: s.place.area, pending: false,
                             timeMinutes: NightDraftRules.timelineMinutes(s.at, calendar: .current),
                             leftMinutes: NightEnd.minutes(lastSeen: s.last, arrived: s.at,
                                                           start: NightDraftRules.timelineMinutes(s.at, calendar: .current),
                                                           calendar: .current),
                             latitude: s.place.latitude, longitude: s.place.longitude,
                             photosInLibrary: s.photoIds.count)
        stop.bestGuess = !s.isSure
        stop.guessAlternatives = s.alternatives
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { flow.stops.append(stop) }
        photoLoads += 1
        let load = Task { @MainActor in
            for photoId in NightDraftRules.pickPhotos(s.photoIds) {
                guard let image = await photoSource.image(for: photoId), !Task.isCancelled else { continue }
                // Taken off while it loaded.
                guard let i = flow.stops.firstIndex(where: { $0.tmpId == id }),
                      flow.stops[i].photos.count < NightDraftRules.maxPhotosPerStop else { return }
                flow.stops[i].photos.append(image)
                flow.stops[i].photosInLibrary = max(0, flow.stops[i].photosInLibrary - 1)
            }
        }
        // Rank waits for them, but never for long: photos still in iCloud stay in the library.
        Task { @MainActor in
            _ = await awaitTask(load, within: Self.photoLoadLimit)
            photoLoads -= 1
        }
    }

    /// Seconds an added place's photos may hold up Rank.
    static let photoLoadLimit: TimeInterval = 12

    /// The row was answered, or photos were turned on in Settings: that night's photos, now.
    private func permissionAnswered(_ permission: NudgePermission) {
        guard permission == .photos, photoSource != nil else { return }
        readPhotoAccess()
        guard photoAccess == .allowed else { return }
        tried.remove(flow.date)
        builds[flow.date] = nil
        fillRound += 1
    }

    // MARK: Another date

    /// The night's date changed. What Lore filled in for another night goes with it (its stops, the
    /// name and Only me when Lore set them); everything the person entered stays, and the people on the
    /// night too. Back on a date, what Lore had there comes back.
    private func dateChanged(to date: String) {
        pinDrop += 1
        shownPins = nil
        draftingNight = nil
        removed = nil
        var next = flow
        for stop in next.stops {
            guard let fill = stop.fill, !LogDateChange.stays(fill, on: date) else { continue }
            awayStops[fill.night, default: []].append(stop)
        }
        next.stops.removeAll { !LogDateChange.stays($0.fill, on: date) }
        if let fill = next.filled, fill.night != date {
            next.title = LogDateChange.title(next.title, from: fill, on: date)
            next.onlyMe = LogDateChange.onlyMe(next.onlyMe, from: fill, on: date)
            next.filled = nil
            awayFills[fill.night] = fill
        }
        let back = awayStops.removeValue(forKey: date) ?? []
        for i in LogDateChange.returning(back.map(\.photoSuggestStop), onNight: next.stops.map(\.photoSuggestStop)) {
            next.stops.append(back[i])
        }
        if let fill = awayFills.removeValue(forKey: date) {
            if let title = fill.title, next.title.isEmpty { next.title = title }
            if fill.onlyMe { next.onlyMe = true }
            next.filled = fill
        }
        guard LogDraftSignature(next) != LogDraftSignature(flow) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { flow = next }
    }

    // MARK: Taking a stop off

    /// Takes a stop off, with an Undo for a few seconds. One Lore found isn't offered again for the
    /// night it was found for.
    private func remove(_ id: String) {
        guard let i = flow.stops.firstIndex(where: { $0.tmpId == id }) else { return }
        let stop = flow.stops[i]
        let night = stop.fill?.night ?? flow.date
        let said = stop.fill != nil || stop.bestGuess ? stop.photoSuggestStop : nil
        if let said { notStops[night, default: []].append(said) }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            flow.stops.remove(at: i)
            removed = Removed(undo: LogStopUndo(stop: stop, index: i, night: flow.date), night: night, said: said)
        }
        UIAccessibility.post(notification: .announcement, argument: LogStopUndoText.removed(stop.name))
    }

    private func undoRemove() {
        guard let gone = removed else { return }
        FaceliftHaptics.answer()
        if let said = gone.said, let i = notStops[gone.night]?.lastIndex(of: said) { notStops[gone.night]?.remove(at: i) }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            flow.stops = gone.undo.putBack(into: flow.stops, on: flow.date)
            removed = nil
        }
    }

    /// Undo goes by itself after a few seconds.
    @MainActor
    private func hideUndo() async {
        guard removed != nil else { return }
        try? await Task.sleep(for: .seconds(LogStopUndoText.seconds(voiceOver: UIAccessibility.isVoiceOverRunning)))
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { removed = nil }
    }

    /// The row the removed stop had, among the ones still there. Nil with nothing to undo.
    private var removedRow: Int? {
        guard let stop = removed?.undo.stop else { return nil }
        return flow.stops.filter { nightTimelineKey($0.timeMinutes) <= nightTimelineKey(stop.timeMinutes) }.count
    }

    @ViewBuilder private var removedLine: some View {
        if let stop = removed?.undo.stop {
            LNRemovedLine(name: stop.name, onUndo: undoRemove).transition(.opacity)
        }
    }

    // MARK: Filling a night in

    /// The name and Only me chosen on the morning's draft of this night, before anything is read: saving
    /// the night forgets them there, however far the photos got. Once for each night.
    private func carryAnswers() {
        guard flow.taggedFromNightId == nil, !flow.isImport, !held.wrappedValue.carried.contains(flow.date),
              let left = answers.load(flow.date) else { return }
        held.wrappedValue.carried.insert(flow.date)
        flow = Self.carrying(left, on: flow, restored: draft.restored)
    }

    /// Only me is only ever turned on. The name only fills an empty one, and not on a night picked up
    /// where it was left, which had it already.
    static func carrying(_ left: NightDraftEdits, on flow: FlowState, restored: Bool) -> FlowState {
        var next = flow
        if left.onlyMe { next.onlyMe = true }
        if !restored, next.title.isEmpty { next.title = left.title }
        return next
    }

    private struct FillAsk: Equatable { let date: String; let round: Int }

    /// The night's draft, built once. Its own task, so leaving the date doesn't cut it off half way.
    @MainActor
    private func builtDraft(_ night: String, from source: NightDraftSources) async -> AutoDraftModel {
        if let started = builds[night] { return await started.value }
        let make = makeDraft
        let dismissed = dismissals
        let build = Task { @MainActor () async -> AutoDraftModel in
            let model = make?(night) ?? AutoDraftModel(nightDate: night, sources: source, dismissals: dismissed)
            await model.build()
            return model
        }
        builds[night] = build
        return await build.value
    }

    /// The night's photos as stops (`AutoDraftModel`, the morning draft's rules): every stop it
    /// found, a best guess marked as one. Then the pins drop in, a soft tap each. Once for each date, and
    /// only a night with no stops yet: with some, its places are offered (`photoSuggestions`). Cancelled
    /// when the date changes; that date then still has its chance.
    @MainActor
    private func fillFromPhotos(_ source: NightDraftSources) async {
        let night = flow.date
        draftingNight = nil
        guard !tried.contains(night) else { return }
        // Spinning the calendar's wheels goes through dates nobody means.
        if night != openedOn {
            try? await Task.sleep(for: .seconds(0.35))
            guard !Task.isCancelled else { return }
        }
        carryAnswers()
        guard flow.stops.isEmpty else { tried.insert(night); return }
        readPhotoAccess()
        // A night you said wasn't a night out stays empty here too, unless new photos came (#370).
        guard !dismissals.isDismissed(nightDate: night, sources: source, calendar: .current) else {
            tried.insert(night)
            return
        }
        // With photos off, the places Lore noticed and the calendar can still fill it in.
        if photoAccess != .allowed && !isNYE {
            let found = await AutoDraftModel.hasMaterialAsync(nightDate: night, sources: source, dismissals: dismissals)
            guard !Task.isCancelled, flow.date == night else { return }
            // The stops answered for on the morning's draft are enough by themselves.
            guard found || answers.load(night)?.stops.isEmpty == false, flow.stops.isEmpty else {
                tried.insert(night)
                return
            }
        }
        draftingNight = night
        let model = await builtDraft(night, from: source)
        guard !Task.isCancelled, flow.date == night else { return }
        guard model.phase == .ready, flow.stops.isEmpty else {
            tried.insert(night)
            draftingNight = nil
            return
        }
        // Rank waits for these, so never for long: one only in iCloud can take minutes.
        let loader = DraftPhotoLoader(source)
        var drafts: [StopDraft] = []
        for s in model.stops.sorted(by: { $0.arrival < $1.arrival }) {
            var photos: [UIImage] = []
            let picked = NightDraftRules.pickPhotos(s.photoIds)
            for id in picked {
                if let image = await loader.image(id) { photos.append(image) }
                guard !Task.isCancelled else { return }
            }
            // Late, or in iCloud with no signal: said on the stop, not dropped with nothing said.
            let unread = picked.count - photos.count
            let spot = s.savedSpot
            var d = StopDraft(tmpId: IDGen.next(), name: s.name, category: s.category,
                              subtype: s.isPrivatePlace ? PrivatePlace.subtype : nil, area: s.area, pending: false,
                              timeMinutes: model.timelineMinutes(of: s), leftMinutes: model.leftMinutes(of: s),
                              latitude: spot.latitude, longitude: spot.longitude, photos: photos,
                              photosInLibrary: NightDraftRules.photosLeftInLibrary(s.photoIds.count) + unread)
            d.bestGuess = s.asking
            d.guessAlternatives = s.alternatives
            d.fill = s.fill(night: night)
            drafts.append(d)
        }
        // The date was changed while the photos were read: those stops are another night's.
        guard !Task.isCancelled, flow.date == night else { return }
        tried.insert(night)
        draftingNight = nil
        guard flow.stops.isEmpty, !drafts.isEmpty else { return }
        // What was already typed or chosen on the morning's draft. It's the person's, not Lore's, so it
        // isn't in `filled`: another date keeps it.
        // Already on the form when it came from this phone (`carryAnswers`): changed since, it stays changed.
        if !held.wrappedValue.carried.contains(night) {
            if flow.title.isEmpty, !model.title.isEmpty { flow.title = model.title }
            if model.onlyMe { flow.onlyMe = true }
        }
        filledFrom[night] = LogNightMemory.FilledFrom(photoCount: model.stops.reduce(0) { $0 + $1.photoIds.count },
                                                      eventTitle: model.stops.compactMap(\.eventTitle).first)
        dropPins(drafts)
    }

    /// The pins drop in time order, about 430 ms apart, a soft tap as each lands.
    private func dropPins(_ drafts: [StopDraft]) {
        guard animatesIn, !reduceMotion, !MotionEnv.still else {
            flow.stops = drafts
            shownPins = nil
            return
        }
        shownPins = 0
        flow.stops = drafts
        pinDrop += 1
        let drop = pinDrop
        for i in drafts.indices {
            DispatchQueue.main.asyncAfter(deadline: .now() + PinDropPlan.dropTime(i)) {
                guard drop == pinDrop else { return }
                withAnimation(.spring(response: PinDropPlan.dropDuration, dampingFraction: 0.62)) { shownPins = i + 1 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + PinDropPlan.landTime(i)) {
                if drop == pinDrop { LNHaptics.play(.soft) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + PinDropPlan.settleTime(count: drafts.count)) {
            guard drop == pinDrop else { return }
            withAnimation(.easeOut(duration: 0.4)) { shownPins = nil }
        }
    }

    /// What the X asks: Finish later, or Discard. Only Discard on a night this opening keeps no draft of.
    @ViewBuilder private var closeQuestion: some View {
        if draft.canFinishLater(flow) {
            DiscardNightDialog(title: LogDraftRules.finishLaterTitle,
                               message: keepFailed ? LogDraftRules.finishLaterFailed : LogDraftRules.finishLaterMessage,
                               onFinishLater: finishLater,
                               busyTitle: keeping == nil ? nil : photoLoads > 0 ? "Getting your photos…" : "Saving…",
                               onDiscard: discardAndClose, onKeepEditing: keepEditing)
        } else {
            DiscardNightDialog(onDiscard: discardAndClose, onKeepEditing: keepEditing)
        }
    }

    private func keepEditing() {
        keeping?.cancel()
        keeping = nil
        keepFailed = false
        confirmDiscard = false
    }

    /// Closes, with the night kept on this phone and all its photos in it.
    private func finishLater() {
        guard keeping == nil else { return }
        FaceliftHaptics.answer()
        keepFailed = false
        keeping = Task { @MainActor in
            while photoLoads > 0, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
            let kept = await draft.keepForLater { flow }
            guard !Task.isCancelled else { return }
            keeping = nil
            if kept {
                confirmDiscard = false
                onClose()
            } else {
                keepFailed = true
                UIAccessibility.post(notification: .announcement, argument: LogDraftRules.finishLaterFailed)
            }
        }
    }

    private func discardAndClose() {
        keeping?.cancel()
        FaceliftHaptics.answer(adds: false)
        confirmDiscard = false
        draft.discard()
        onClose()
    }

    /// The X: an empty night closes straight away; anything entered asks first.
    private func closeTapped() {
        switch draft.closeAction(for: flow) {
        case .closeNow:
            draft.discard()
            onClose()
        case .confirmDiscard:
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                            to: nil, from: nil, for: nil)
            confirmDiscard = true
        }
    }
}

extension StopDraft {
    /// The stop as the photo suggestions see it: what and where it is, and when.
    var photoSuggestStop: PhotoSuggestStop {
        PhotoSuggestStop(name: name, minutes: timeMinutes, latitude: latitude, longitude: longitude)
    }
}

/// The night's date as the pickers see it: the stored day ("2026-12-06") as a `Date`, and the
/// days you can pick (today or earlier; a night out can't be in the future).
enum NightDate {
    static let accessibilityLabel = "When"
    static let accessibilityHint = "Changes the night's date"

    /// A picker's selection over a stored day string. An empty or unreadable day shows today.
    static func selection(_ stored: Binding<String>) -> Binding<Date> {
        Binding(get: { isoDate(stored.wrappedValue) ?? Date() },
                set: { stored.wrappedValue = isoString($0) })
    }

    /// Today and every day before it.
    static func pickable(now: Date = Date()) -> PartialRangeThrough<Date> { ...now }
}

/// The "When" pill: the date with a calendar icon. Tapping it opens a calendar in a sheet.
struct DatePillButton: View {
    @Binding var date: String
    var fullWidth: Bool = false
    @State private var picking = false

    var body: some View {
        let shown = formatDateLabelLong(date)
        Button { picking = true } label: {
            DatePillLabel(text: shown, fullWidth: fullWidth)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // VoiceOver: "When, Dec 6, 2026, button. Changes the night's date."
        .accessibilityLabel(NightDate.accessibilityLabel)
        .accessibilityValue(shown)
        .accessibilityHint(NightDate.accessibilityHint)
        .sheet(isPresented: $picking) {
            NightDateSheet(date: $date)
        }
    }
}

/// The calendar the date pill opens. Picking a day sets the night's date right away; Done closes it.
struct NightDateSheet: View {
    @Binding var date: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker(NightDate.accessibilityLabel, selection: NightDate.selection($date),
                           in: NightDate.pickable(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(Theme.accent)
                    .padding(.horizontal, Theme.spaceMD)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(NightDate.accessibilityLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundColor(Theme.accent)
                }
            }
        }
        // Another day, once: spinning the month and year wheels keeps the day, and they tick by themselves.
        .onChange(of: date) { old, new in
            if old.suffix(2) != new.suffix(2) { FaceliftHaptics.selection() }
        }
        // The calendar needs the full height at accessibility text sizes.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// The date pill's label: a calendar icon and the date ("Dec 6, 2026"), one line at any text
/// size, scaling down a little before it would wrap. `fullWidth` stretches it across its row.
struct DatePillLabel: View {
    let text: String
    var fullWidth: Bool = false

    var body: some View {
        HStack(spacing: Theme.spaceXS) {
            Image(systemName: "calendar")
                .font(Theme.body)
                .foregroundColor(Theme.accent)
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.body).foregroundColor(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
        .frame(maxWidth: fullWidth ? .infinity : nil, alignment: .leading)
        .background(Theme.surface)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
    }
}

// MARK: - After the reveal: who was there

/// "Who was there?": the people on the night as faces at the top (✕ removes, with Undo), one
/// search field that looks through people you follow, people from your past nights and (with
/// Contacts allowed) your contacts, the people most likely to have been there as one-tap faces
/// before you type (`whoOpeningFaces`), one row about contacts when it's needed, and "+ Add" for
/// a name that matches nothing. Every tap adds straight away; Save keeps them.
struct WhoWasThereView: View {
    @Binding var person: String
    @Binding var tagged: [SBFriend]
    /// The night's typed person, its tags, and the people not on Lore to send the night to
    /// (the step after saving).
    let onSave: (String, [SBFriend], [PendingPerson]) -> Void
    let onSkip: () -> Void
    /// The night's title, for the invite text.
    var nightTitle: String = ""
    /// Makes claim tokens for the night these people are being added to.
    let tokenMaker: PendingTokenMaker
    /// Everyone on your past nights (`whoPastPeople`): the faces before typing and "From your
    /// nights".
    var past: [WhoPastPerson] = []
    /// Who you usually go out with, and friends whose own night overlaps this one: the first faces.
    var usual: [WhoPastPerson] = []
    var overlap: [OverlapFriendSuggestion] = []
    /// Who joined your plan for that evening: faces to tap, unless they're on the night already.
    var planJoiners: [SBFriend] = []
    /// A name on an old night being matched to a friend or contact: whoever is picked takes its place.
    @State private var matchName: String?
    /// Everyone on the night who isn't on Lore yet, handed over on Save with their numbers.
    var onPending: ([PendingPerson]) -> Void = { _ in }
    /// "Cancel" on a night already saved.
    var skipTitle: String = "Skip"
    /// The night's stops in night order, for "New group from here" (overlapping nights).
    var stops: [StopPeopleDraft] = []
    /// `LaunchFlags.overlappingNights` unless a screenshot passes its own.
    var overlapOn: Bool = LaunchFlags.overlappingNights
    /// Each stop's people, called on Save only when the night was two groups.
    var onStopPeople: ([StopPeopleWrite]) -> Void = { _ in }

    /// "New group from here": one group all night unless a divider was used (the zero-tap default).
    @State private var groups: NightGroups
    /// The group new people join: the one whose "Add to this group" was tapped last, or the new
    /// group right after "New group from here".
    @State private var addTarget: NightGroups.Group = .first
    /// The groups as they were before the last removal, for Undo.
    @State private var undoGroups: NightGroups?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Your nights and their tags, to find the name-only "Theo" on other nights when Theo Lam
    /// is added (`nameOnlyLinkPlans`). Only your own nights.
    var nights: [Evening] = []
    var nightTags: [String: [NightTag]] = [:]
    /// The night being edited, left out of "other nights".
    var nightId: String? = nil
    /// "Link": makes the other nights' Theo this person. Returns what Undo needs.
    var onLink: (NameOnlyLinkPlan, NameOnlyTarget, String?) -> NameOnlyLinkUndo? = { _, _, _ in nil }
    var onUndoLink: (NameOnlyLinkUndo) -> Void = { _ in }

    /// "Link Theo on 3 other nights?", after Theo Lam was added.
    @State private var linkOffer: WhoLinkOffer?
    /// "Theo is Theo Lam on 3 more nights. Undo".
    @State private var linked: WhoLinked?
    /// Plans answered "Someone else" on this screen.
    @State private var declinedLinks: Set<String> = []
    @Environment(\.dynamicTypeSize) private var typeSize

    /// People you follow: "On Lore" results.
    @State private var friends: [SBFriend] = []
    /// `friends` is the real list, empty or not. False until it has loaded.
    @State private var followsKnown: Bool
    /// The night's title, date and stops, for the text a "Not on Lore yet" row's Text writes.
    var preview: InviteNightPreview? = nil
    /// Your contacts, and which of them are on Lore. Read only with Contacts access.
    @StateObject private var book: WhoContactBook
    /// A night already saved, for "Text the link" at the end of the list. Nil leaves it out.
    let textLinkNightId: String?
    /// False while the night isn't saved: there's nothing to send yet.
    let sendsNow: Bool
    /// Photos just added have at least two faces in them and nobody is on the night: it asks who they were (`FacesAsk`).
    let asksAboutFaces: Bool
    @State private var query: String
    @FocusState private var searchFocused: Bool

    /// Picked contacts, newest last. Only their rows' data, for this screen.
    @State private var contactResults: [ContactPickResult]
    /// Cards still being looked up: several can be picked before the first is done. Save waits for
    /// them, or whoever they were wouldn't be on the night.
    @State private var lookups = 0
    private var matching: Bool { lookups > 0 }
    @State private var contactNote: String?
    @State private var followStates: [String: FollowState] = [:]
    @State private var followBusy: Set<String> = []
    /// Your own number, so your own card is never added. Loaded on appear.
    @State private var myPhone: String?

    /// People on the night who aren't on Lore yet, by `whoKey` of their name: their number,
    /// claim token and whether an invite went out. Only in memory.
    @State private var pendingPeople: [String: PendingPerson]

    /// Who had been sent the night when this opened: taking them off and then Skip changes nothing.
    @State private var openedInvited: Set<String>

    /// The last removal, for Undo: who it was and the screen as it was just before.
    @State private var undo: WhoUndo?
    /// Someone was on the night already when this opened.
    @State private var openedWithPeople: Bool

    /// The screen's starting point. `query`, `contacts`, `contactResults` and `pendingPeople`
    /// start it part-way (screenshots).
    init(person: Binding<String>, tagged: Binding<[SBFriend]>,
         onSave: @escaping (String, [SBFriend], [PendingPerson]) -> Void, onSkip: @escaping () -> Void,
         nightTitle: String = "",
         tokenMaker: PendingTokenMaker = PendingTokenMaker(nightId: nil),
         past: [WhoPastPerson] = [], usual: [WhoPastPerson] = [], overlap: [OverlapFriendSuggestion] = [],
         planJoiners: [SBFriend] = [], contactResults: [ContactPickResult] = [], pendingPeople: [PendingPerson] = [],
         onPending: @escaping ([PendingPerson]) -> Void = { _ in },
         matching: String? = nil, skipTitle: String = "Skip", book: WhoContactBook? = nil,
         friends: [SBFriend] = [], contacts: [WhoContact] = [], query: String = "",
         stops: [StopPeopleDraft] = [], overlapOn: Bool = LaunchFlags.overlappingNights,
         groups: NightGroups = NightGroups(),
         onStopPeople: @escaping ([StopPeopleWrite]) -> Void = { _ in },
         nights: [Evening] = [], nightTags: [String: [NightTag]] = [:], nightId: String? = nil,
         onLink: @escaping (NameOnlyLinkPlan, NameOnlyTarget, String?) -> NameOnlyLinkUndo? = { _, _, _ in nil },
         onUndoLink: @escaping (NameOnlyLinkUndo) -> Void = { _ in },
         linkOffer: WhoLinkOffer? = nil, linked: WhoLinked? = nil,
         contactsOnLore: [SBFriend] = [], preview: InviteNightPreview? = nil, textLinkNightId: String? = nil,
         sendsNow: Bool = true, asksAboutFaces: Bool = false) {
        self.textLinkNightId = textLinkNightId
        self.sendsNow = sendsNow
        self.asksAboutFaces = asksAboutFaces
        _person = person
        _tagged = tagged
        _openedWithPeople = State(initialValue: !person.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || !tagged.wrappedValue.isEmpty)
        self.onSave = onSave
        self.onSkip = onSkip
        self.nightTitle = nightTitle
        self.tokenMaker = tokenMaker
        self.past = past
        self.usual = usual
        self.overlap = overlap
        self.planJoiners = planJoiners
        self.onPending = onPending
        self.skipTitle = skipTitle
        _matchName = State(initialValue: matching)
        _contactResults = State(initialValue: contactResults)
        var byKey: [String: PendingPerson] = [:]
        for p in pendingPeople { byKey[p.key] = p }
        _pendingPeople = State(initialValue: byKey)
        _openedInvited = State(initialValue: Set(byKey.values.filter(\.invited).map(\.key)))
        _friends = State(initialValue: friends)
        // Opened part-way, with its results made up: it knows who's followed.
        _followsKnown = State(initialValue: !friends.isEmpty || !contactResults.isEmpty)
        let fixed = !contacts.isEmpty || !contactsOnLore.isEmpty
        _book = StateObject(wrappedValue: book ?? (fixed ? WhoContactBook(fixed: contacts, accounts: contactsOnLore)
                                                         : WhoContactBook.shared))
        _query = State(initialValue: matching ?? query)
        self.stops = stops
        self.overlapOn = overlapOn
        self.onStopPeople = onStopPeople
        _groups = State(initialValue: groups)
        self.nights = nights
        self.nightTags = nightTags
        self.nightId = nightId
        self.onLink = onLink
        self.onUndoLink = onUndoLink
        _linkOffer = State(initialValue: linkOffer)
        _linked = State(initialValue: linked)
        self.preview = preview
    }

    /// Everyone on the night, read from the typed person and the tags.
    private var people: WhoPeople { WhoPeople(person: person, tagged: tagged) }

    private var resolved: String {
        resolvedPerson(typed: people.person, taggedNames: tagged.map(\.shownName))
    }

    private var state: WhoNightState {
        WhoNightState(people: people, pending: pendingPeople, results: contactResults)
    }

    private var icons: [WhoIcon] { people.icons(invited: state.invitedKeys) }

    private var results: WhoSearchResults {
        // A name being matched is looked up as if it weren't on the night: "Theo" finds Theo Lam.
        var onNight = people
        if let matchName { onNight.removePending(matchName) }
        var r = whoSearch(query, friends: friends, past: past, index: book.index, accounts: book.accountByCard,
                          onNight: onNight, addedPhones: state.addedPhones + [myPhone].compactMap { $0 },
                          blockedIds: SupabaseAPI.shared.blockedIds, limit: 6)
        if let matchName {
            r.recent.removeAll { whoKey($0.name) == whoKey(matchName) }
            r.exactRecent = nil
            if let name = r.addName, whoKey(name) == whoKey(matchName) { r.addName = nil }
        }
        return r
    }

    private var faces: [WhoFaceSuggestion] {
        whoFacesToAdd(whoOpeningFaces(planJoiners: planJoiners, usual: usual, overlap: overlap, contactsOnLore: contactsOnLore, past: past,
                                      blockedIds: SupabaseAPI.shared.blockedIds), people: people)
    }

    /// The row about contacts, only when it's needed (`WhoContactsRow`).
    private func contactsRow(showing: Int) -> WhoContactsRow? {
        WhoContactsRow.row(access: book.rowAccess, showing: showing, searching: true)
    }

    /// Changes who's on the night, and writes it back to the typed person, the tags and the rest.
    private func mutate(_ change: (inout WhoNightState) -> Void) {
        let before = Set(icons.map(\.id))
        var s = state
        change(&s)
        write(s)
        // Someone new joins the group being added to (two groups only).
        for id in s.people.icons().map(\.id) where !before.contains(id) { groups.add(id, to: addTarget) }
    }

    private func write(_ s: WhoNightState) {
        tagged = s.people.tagged
        person = s.people.person
        pendingPeople = s.pending
        contactResults = s.results
    }

    var body: some View {
        // Save and Skip are pinned under the list at standard sizes; at accessibility sizes they
        // follow it, where a pinned pair took a third of the screen and cut the list off.
        // While a name is being typed they step aside: with the keyboard up they covered the people it
        // found. They're back as soon as someone is picked or the keyboard goes down.
        ScrollViewReader { proxy in
        ScreenWithActions(hidesActionsWithKeyboard: !whoFold(query).isEmpty) {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    StepHeader(title: matchName.map(WhoMatchCopy.title) ?? (asksAboutFaces ? FacesAsk.title : "Who was there?"),
                               sub: matchName == nil ? "Optional. Anyone not on Lore yet gets the night when they join."
                                   : WhoMatchCopy.sub)
                        .id(Self.topID)

                    // Overlapping nights (flag on): two groups get a heading and a row each, split
                    // at a stop.
                    if let at = groups.splitAt, stops.indices.contains(at), overlapOn {
                        groupSection(.first, title: nightGroupTitle(stops.prefix(at).map(\.name)))
                        NewGroupDivider(stopName: stops[at].name) {
                            withAnimation(OverlapMotion.animation(reduceMotion)) {
                                groups.unsplit()
                                addTarget = .first
                            }
                        }
                        groupSection(.second, title: nightGroupTitle(stops.dropFirst(at).map(\.name)))
                    } else {
                        if !icons.isEmpty {
                            WhoIconRow(icons: icons, onRemove: { icon in
                                FaceliftHaptics.answer(adds: false)
                                remove(icon)
                            })
                        }
                        // Overlapping nights (flag on): the stops, with "New group from here" between them.
                        if OverlapUI.offersNewGroup(stopCount: stops.count, flag: overlapOn) {
                            NewGroupStops(stops: stops) { index in startGroup(at: index) }
                        }
                    }
                    if let undo {
                        undoLine(undo)
                    }
                    if let linkOffer {
                        NameOnlyLinkCard(title: nameOnlyLinkTitle(linkOffer.plan),
                                         detail: nameOnlyLinkDetail(linkOffer.plan),
                                         onPrimary: { link(linkOffer) },
                                         onSecondary: { declineLink(linkOffer) })
                    } else if let linked {
                        linkedLine(linked)
                    }

                    ForEach(state.unconfirmed) { match in
                        if let account = match.account {
                            NameOnlyLinkCard(title: contactMatchTitle(match.contact.name),
                                             detail: contactMatchDetail(account), icon: WhoIcon(lore: account),
                                             primary: contactMatchYes, secondary: contactMatchNo,
                                             onPrimary: { confirm(match) }, onSecondary: { decline(match) })
                        }
                    }

                    WhoSearchField(text: $query, focused: $searchFocused, onSubmit: submit)
                        .id(Self.searchID)

                    if whoFold(query).isEmpty {
                        let shown = faces
                        if !shown.isEmpty {
                            WhoFacesRow(faces: shown, onAdd: { p in
                                FaceliftHaptics.answer()
                                addPast(p)
                            })
                        }
                        if let row = contactsRow(showing: shown.count) { WhoContactsNudge(row: row, book: book) }
                    } else {
                        let r = results
                        resultGroups(r)
                        if let row = contactsRow(showing: r.onLore.count + r.recent.count + r.contacts.count) {
                            WhoContactsNudge(row: row, book: book)
                        }
                    }

                    // Faster tagging (growth F1): one tap texts each person their invite.
                    if sendsNow {
                        WhoNotOnLoreSection(people: state.waiting, nightTitle: nightTitle, tokenMaker: tokenMaker,
                                            preview: preview, onSent: markInvited)
                    }

                    followSection

                    if let textLinkNightId, matchName == nil, whoFold(query).isEmpty {
                        TextNightLinkButton(nightId: textLinkNightId)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            VStack(spacing: Theme.spaceMD) {
                // Taking the last person off is a change to save too.
                PrimaryButton(title: "Save", disabled: matching || resolved.isEmpty && tagged.isEmpty && state.unconfirmed.isEmpty && !openedWithPeople) { FaceliftHaptics.answer(); save() }
                Button(action: skip) {
                    Text(skipTitle).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                        .padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        // The first letter brings the field to the top, so the people it finds show under it. Picking
        // someone (or clearing the field) goes back up, where they've just joined the faces: left
        // scrolled down, an add looked like nothing had happened.
        .onChange(of: whoFold(query).isEmpty) { _, empty in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                proxy.scrollTo(empty ? Self.topID : Self.searchID, anchor: .top)
            }
        }
        }
        // On its own, so an offline phone can search its contacts at once.
        .task { await book.load() }
        .task {
            await loadFriends()
            if myPhone == nil { myPhone = (try? await SupabaseAPI.shared.fetchMyProfile())?.phone }
        }
    }

    /// The search field, which typing scrolls to.
    private static let searchID = "who.search.field"
    /// The heading, above the faces of everyone on the night.
    private static let topID = "who.top"

    /// Your contacts on Lore, best first (`whoContactsOnLore`).
    private var contactsOnLore: [SBFriend] {
        whoContactsOnLore(book.accounts, followedIds: Set(friends.map(\.id)), past: past, limit: whoOpeningFaceLimit)
    }

    /// A "Not on Lore yet" row's text went out: they show the paper plane, keep their token, and
    /// aren't offered again after Save.
    private func markInvited(_ person: PendingPerson, token: String?) {
        var p = pendingPeople[person.key] ?? person
        p.invited = true
        if let token { p.token = token }
        pendingPeople[person.key] = p
    }

    // MARK: Results

    @ViewBuilder
    private func resultGroups(_ r: WhoSearchResults) -> some View {
        if !r.onLore.isEmpty {
            WhoResultGroup(title: "On Lore") {
                ForEach(r.onLore) { friend in
                    WhoSearchRow(icon: WhoIcon(lore: friend), title: friend.shownName,
                                 detail: "@\(friend.username)", spoken: "on Lore") {
                        FaceliftHaptics.answer()
                        add(friend)
                    }
                }
            }
        }
        if !r.recent.isEmpty {
            WhoResultGroup(title: "From your nights") {
                ForEach(r.recent) { p in
                    WhoSearchRow(icon: p.icon, title: p.name, detail: whoPastNightsLine(p.nights),
                                 spoken: "not on Lore yet", invites: true) {
                        FaceliftHaptics.answer()
                        addPast(p)
                    }
                }
            }
        }
        if !r.contacts.isEmpty {
            WhoResultGroup(title: "Your contacts", note: "Not on Lore yet? They get the night when they join.") {
                ForEach(r.contacts) { contact in
                    WhoSearchRow(icon: WhoIcon(pending: contact.name), title: contact.name,
                                 detail: displayPhone(contact.phone), detailIsNumber: true,
                                 spoken: "in your contacts", invites: true) {
                        FaceliftHaptics.answer()
                        add(contact)
                    }
                }
            }
        }
        // The last resort, last and smaller: never while your own Theo matches exactly.
        if let name = r.addName {
            WhoJustANameRow(name: name) {
                FaceliftHaptics.answer()
                addTyped(name)
            }
        }
    }

    // MARK: Two groups ("New group from here")

    /// A group's heading, its row (the × takes someone off that group, and off the night once
    /// they're in neither) and "Add to this group", which points search and the faces at it.
    @ViewBuilder
    private func groupSection(_ group: NightGroups.Group, title: String) -> some View {
        NewGroupHeading(title: title)
        let members = groupIcons(group)
        if !members.isEmpty {
            WhoIconRow(icons: members, onRemove: { icon in
                FaceliftHaptics.answer(adds: false)
                remove(icon, from: group)
            })
        }
        if addTarget == group {
            Text("Adding to this group").font(Theme.caption).foregroundColor(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            WhoActionRow(symbol: "plus", title: "Add to this group",
                         accessibilityLabel: "Add to \(title)") {
                FaceliftHaptics.selection()
                addTarget = group
                searchFocused = true
            }
        }
    }

    /// "New group from here" before stop `index`: everyone so far stays in the first group, and
    /// the people added next go in the new one.
    private func startGroup(at index: Int) {
        FaceliftHaptics.selection()
        withAnimation(OverlapMotion.animation(reduceMotion)) {
            groups.split(at: index, everyone: icons.map(\.id))
        }
        addTarget = .second
        undo = nil
        searchFocused = true
    }

    private func groupIcons(_ group: NightGroups.Group) -> [WhoIcon] {
        let ids = Set(groups.people(in: group, everyone: icons.map(\.id)))
        return icons.filter { ids.contains($0.id) }
    }

    // MARK: Changing who's there

    /// After an add: the field is cleared for the next name, and Undo is for removals only.
    private func added() {
        query = ""
        undo = nil
    }

    /// Whoever was just picked takes the matched name's place.
    private func replaceMatched(_ s: inout WhoNightState) {
        guard let name = matchName else { return }
        s.people.removePending(name)
        s.pending[whoKey(name)] = nil
    }

    private func add(_ friend: SBFriend) {
        mutate { s in
            replaceMatched(&s)
            s.people.tag(friend)
        }
        matchName = nil
        // Already on the night (Sam at dinner too): they join this group as well.
        groups.add(WhoIcon(lore: friend).id, to: addTarget)
        added()
        offerLink(.account(friend))
    }

    private func addPast(_ p: WhoPastPerson) {
        if let friend = p.friend { add(friend) } else { addTyped(p.name) }
    }

    /// "+ Add 'Theo'", a recent name or a face: a name on its own, to invite after saving.
    private func addTyped(_ name: String) {
        // Two groups: someone already on the night just joins this group too.
        if groups.isSplit, let icon = icons.first(where: { whoKey($0.name) == whoKey(name) }) {
            groups.add(icon.id, to: addTarget)
            added()
            return
        }
        var problem: String?
        mutate { s in
            replaceMatched(&s)
            problem = s.addNameOnly(name)
        }
        matchName = nil
        contactNote = problem
        added()
    }

    /// A contact from search: matched like a picked card (`match_contacts`). Someone you follow is
    /// tagged, an account you don't follow is asked about, and anyone else goes on with their number.
    private func add(_ contact: WhoContact) {
        added()
        addPicked([PickedContact(id: contact.id, fullName: contact.name, phones: contact.allPhones,
                                 textPhone: contact.phone)])
    }

    /// Return on the keyboard adds your own Theo when the typed name is exactly his, else the
    /// typed name when that's offered.
    private func submit() {
        let r = results
        if let mine = r.exactRecent {
            FaceliftHaptics.answer()
            addPast(mine)
        } else if let name = r.addName {
            FaceliftHaptics.answer()
            addTyped(name)
        }
    }

    // MARK: One Theo, linked once

    /// After Theo Lam is added (account or contact): the Theo on your other nights, if any, is
    /// offered for linking. Only your own nights are read.
    private func offerLink(_ target: NameOnlyTarget, phone: String? = nil) {
        let entries = nameOnlyEntries(evenings: nights, nightTags: nightTags)
        let hash = phone.flatMap(PhoneNumber.e164).map(PhoneHash.sha256Hex)
        // Nights where this card already has a waiting invite from an earlier link.
        let invited = hash.map { NameOnlyAnswerStore().invitedNights(phoneHash: $0) } ?? []
        let declined = NameOnlyAnswerStore().answered
        guard let plan = nameOnlyLinkPlans(for: target, entries: entries, nightTags: nightTags, excludingNight: nightId,
                                           alreadyLinked: invited)
            .first(where: { !declinedLinks.contains($0.id) && !declined.contains(Self.declineId($0, target)) })
        else { return }
        linkOffer = WhoLinkOffer(plan: plan, target: target, phoneHash: hash)
        linked = nil
    }

    private func link(_ offer: WhoLinkOffer) {
        FaceliftHaptics.answer()
        // This night's own "Theo", if he's here as just a name too, is the account now. (A
        // contact is already here under the name the night calls them.)
        var removedHere: String?
        if case .account = offer.target, nameOnlyKey(offer.plan.name) != nameOnlyKey(offer.target.fullName),
           let spelled = people.pending.first(where: { nameOnlyKey($0) == nameOnlyKey(offer.plan.name) }) {
            removedHere = spelled
            mutate { s in
                s.people.removePending(spelled)
                s.pending[whoKey(spelled)] = nil
            }
        }
        let undo = onLink(offer.plan, offer.target, offer.phoneHash)
        linked = WhoLinked(line: nameOnlyLinkedLine(offer.plan, target: offer.target), undo: undo, removedHere: removedHere)
        linkOffer = nil
    }

    /// "Someone else": not asked again for this person and this name.
    private func declineLink(_ offer: WhoLinkOffer) {
        FaceliftHaptics.answer(adds: false)
        declinedLinks.insert(offer.plan.id)
        NameOnlyAnswerStore().answer(Self.declineId(offer.plan, offer.target))
        linkOffer = nil
    }

    static func declineId(_ plan: NameOnlyLinkPlan, _ target: NameOnlyTarget) -> String {
        switch target {
        case .account(let f): return "decline|lore:\(f.id)|\(plan.id)"
        case .contact(let name): return "decline|card:\(nameOnlyKey(name))|\(plan.id)"
        }
    }

    private func undoLink(_ l: WhoLinked) {
        FaceliftHaptics.answer(adds: false)
        if let u = l.undo { onUndoLink(u) }
        if let name = l.removedHere { mutate { _ = $0.addNameOnly(name) } }
        linked = nil
    }

    private func linkedLine(_ l: WhoLinked) -> some View {
        HStack(spacing: Theme.spaceSM) {
            Text(l.line).font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { undoLink(l) } label: {
                Text("Undo").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                    .underline()
                    .minTapTarget(alignment: .leading)
            }
            .accessibilityLabel("Undo the link")
            Spacer(minLength: 0)
        }
        // At XL it needs its own room above the search field (Ben's #244 review).
        .padding(.vertical, typeSize.isAccessibilitySize ? 0 : -Theme.spaceSM)
    }

    private func remove(_ icon: WhoIcon, from group: NightGroups.Group = .first) {
        let before = state
        undoGroups = groups
        undo = WhoUndo(name: icon.shortName, icon: icon, before: before)
        // Two groups: off this group's row only, while they're still in the other one.
        guard groups.remove(icon.id, from: group) else { return }
        // Their claim row goes when this is saved (`save`): a link may be out already, and Undo or
        // Skip leaves them on the night with it.
        mutate { $0.remove(icon) }
    }

    /// Puts back whoever was just removed. Anyone a contact lookup added meanwhile stays.
    private func undoRemove() {
        guard let undo else { return }
        FaceliftHaptics.answer(adds: false)
        var s = state
        s.putBack(undo.icon, from: undo.before)
        write(s)
        if let undoGroups {
            for group in [NightGroups.Group.first, .second]
            where !undoGroups.people(in: group, everyone: [undo.icon.id]).isEmpty {
                groups.add(undo.icon.id, to: group)
            }
        }
        self.undo = nil
        undoGroups = nil
    }

    private func undoLine(_ undo: WhoUndo) -> some View {
        HStack(spacing: Theme.spaceSM) {
            Text("Removed \(undo.name)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: undoRemove) {
                Text("Undo").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                    .underline()
                    .minTapTarget(alignment: .leading)
            }
            .accessibilityLabel("Undo, put \(undo.name) back")
            Spacer(minLength: 0)
        }
        .padding(.vertical, -Theme.spaceSM)
    }

    /// Who you follow. When it can't be read, that isn't "nobody": it's asked again at the next lookup.
    private func loadFriends() async {
        guard friends.isEmpty, let mine = try? await SupabaseAPI.shared.fetchTaggableFriends() else { return }
        friends = mine
        followsKnown = true
    }

    private func loadForMatching() async {
        await loadFriends()
        if myPhone == nil { myPhone = (try? await SupabaseAPI.shared.fetchMyProfile())?.phone }
    }

    /// Matches cards' numbers (`match_contacts`, as Find Friends does), then tags whoever you follow,
    /// asks about other accounts, and adds everyone else by name with their number. Your own card is
    /// left out.
    private func resolveAndApply(_ picks: [PickedContact]) async {
        await loadForMatching()
        if ContactPickResolver.notMine(picks, myPhone: myPhone).isEmpty {
            contactNote = "That's your own card. Add someone else's."
            return
        }
        let results: [ContactPickResult]
        var note: String?
        do {
            results = try await ContactPickResolver.resolve(picks, followed: friends, myPhone: myPhone)
        } catch {
            // Still added by name: an invite to someone already on Lore does no harm.
            results = ContactPickResolver.unmatched(picks, myPhone: myPhone)
            note = plainMessage(error, fallback: "Couldn't check who's on Lore, so they're added by name.")
        }
        // An account to ask about: the name being matched stays until the answer.
        let asks = results.contains { r in
            guard case .confirm(let friend, _) = r.outcome else { return false }
            return !tagged.contains { $0.id == friend.id }
        }
        var problem: String?
        mutate { s in
            if !asks { replaceMatched(&s) }
            problem = s.apply(results)
        }
        if !asks { matchName = nil }
        contactNote = problem ?? note
        // Theo Lam from your contacts: the Theo on your other nights can become him.
        for r in results {
            switch r.outcome {
            case .tag(let friend, _): offerLink(.account(friend))
            // The card's full name: the night calls them by their first name.
            case .invite: offerLink(.contact(name: r.contact.title), phone: r.contact.textPhone)
            case .confirm, .follow: break
            }
        }
        await loadRequested(results)
    }

    /// "Yes, add them": the account is on the night.
    private func confirm(_ match: ContactPickResult) {
        guard let friend = match.account else { return }
        FaceliftHaptics.answer()
        mutate { s in
            replaceMatched(&s)
            s.confirm(match)
        }
        matchName = nil
        offerLink(.account(friend))
    }

    /// "Someone else": they go on by name, as anyone not on Lore does.
    private func decline(_ match: ContactPickResult) {
        FaceliftHaptics.answer()
        var problem: String?
        mutate { s in
            replaceMatched(&s)
            problem = s.decline(match)
        }
        matchName = nil
        contactNote = problem
        offerLink(.contact(name: match.contact.title), phone: match.contact.textPhone)
    }

    private func addPicked(_ picks: [PickedContact]) {
        guard !picks.isEmpty else { return }
        lookups += 1
        contactNote = nil
        undo = nil
        Task { @MainActor in
            await resolveAndApply(picks)
            lookups -= 1
        }
    }

    // MARK: Follow (Lore users you don't follow yet)

    /// Matched Lore users you don't follow yet: Follow is offered (`ContactPickResult.toFollow`).
    private var followRows: [ContactPickResult] {
        ContactPickResult.toFollow(contactResults, onNight: Set(tagged.map(\.id)),
                                   followedIds: followsKnown ? Set(friends.map(\.id)) : nil)
    }

    @ViewBuilder
    private var followSection: some View {
        if matching || contactNote != nil || !followRows.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                if matching {
                    HStack(spacing: Theme.spaceSM) {
                        ProgressView()
                        Text("Checking who's on Lore…").font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let contactNote {
                    Text(contactNote).font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(followRows) { result in
                    let accountId = result.account?.id ?? ""
                    ContactPickRow(result: result,
                                   followState: followStates[accountId] ?? FollowState.none,
                                   followBusy: followBusy.contains(accountId),
                                   onFollow: { follow(result) })
                }
            }
        }
    }

    /// A private account you've already asked shows "Requested", not Follow.
    private func loadRequested(_ results: [ContactPickResult]) async {
        let notFollowed = results.compactMap { r -> String? in
            switch r.outcome {
            case .tag(let friend, following: false), .confirm(let friend, _), .follow(let friend, _): return friend.id
            default: return nil
            }
        }
        guard !notFollowed.isEmpty else { return }
        if let asked = try? await SupabaseAPI.shared.requestedAmong(notFollowed) {
            for id in asked where followStates[id] == nil { followStates[id] = .requested }
        }
    }

    /// The existing follow call. A private account answers with a request.
    private func follow(_ result: ContactPickResult) {
        guard let friend = result.account, !followBusy.contains(friend.id) else { return }
        FaceliftHaptics.answer()
        followBusy.insert(friend.id)
        Task { @MainActor in
            do {
                let state = try await SupabaseAPI.shared.follow(friend.id)
                followStates[friend.id] = state
                contactNote = nil
                if state == .following, case .follow = result.outcome { add(friend) }
            } catch {
                contactNote = plainMessage(error, fallback: "Couldn't follow. Try again.")
            }
            followBusy.remove(friend.id)
        }
    }

    // MARK: Save and skip

    /// Saves the night's people as before (tags, and every name in the typed person), then hands
    /// over everyone not on Lore who hasn't had an invite yet, for "Send the night to …".
    /// Anyone else waiting to join (already invited) gets a claim row now, so Edit Night can
    /// offer their invite later.
    private func save() {
        var s = state
        // Nobody said it's them: on by name, never tagged.
        for match in s.unconfirmed { s.decline(match) }
        if !state.unconfirmed.isEmpty {
            let before = Set(icons.map(\.id))
            write(s)
            for id in s.people.icons().map(\.id) where !before.contains(id) { groups.add(id, to: addTarget) }
        }
        let p = s.people
        let waiting = s.waiting
        let invitees = s.invitees
        let inviteeKeys = Set(invitees.map(\.key))
        let maker = tokenMaker
        let onNight = Set(waiting.map(\.key))
        Task { @MainActor in
            // Whoever was taken off: their link stops adding them.
            await maker.forgetAll(keeping: onNight)
            for person in waiting where !inviteeKeys.contains(person.key) {
                _ = await maker.token(for: person)
            }
        }
        // Two groups: each stop gets its group, one set_stop_people call per stop.
        if OverlapUI.offersNewGroup(stopCount: stops.count, flag: overlapOn) {
            let writes = stopPeopleWrites(groups, icons: p.icons(invited: s.invitedKeys), stops: stops)
            if !writes.isEmpty { onStopPeople(writes) }
        }
        onPending(waiting)
        onSave(resolvedPerson(typed: p.person, taggedNames: tagged.map(\.shownName)), tagged, invitees)
    }

    /// Nobody is saved, so any claim rows made here are taken back, except for people already
    /// texted from this screen: their link is out, and still gets them the night.
    private func skip() {
        let maker = tokenMaker
        let keep = state.invitedKeys.union(openedInvited)
        Task { @MainActor in await maker.forgetAll(keeping: keep) }
        onSkip()
    }
}

/// "Link Theo on 3 other nights?": the plan, who Theo becomes, and (for a contact) the hash of
/// the number for the invite rows. The number itself never leaves the phone.
struct WhoLinkOffer {
    let plan: NameOnlyLinkPlan
    let target: NameOnlyTarget
    var phoneHash: String? = nil
}

/// After Link: the line, what Undo takes back, and this night's own "Theo" if he went.
struct WhoLinked {
    let line: String
    var undo: NameOnlyLinkUndo? = nil
    var removedHere: String? = nil
}

/// The last removal on "Who was there?", for Undo.
struct WhoUndo {
    /// Their first name: "Removed Jess".
    let name: String
    let icon: WhoIcon
    let before: WhoNightState
}

/// The second line of a "From your nights" result: "On 1 of your nights", "On 3 of your nights".
func whoPastNightsLine(_ nights: Int) -> String {
    "On \(nights) of your nights"
}

// New stops' times: `defaultStopTime` in LoreCore (DatesAndLabels.swift).

/// Stored night dates are Gregorian on every phone (see `storedDayFormatter` in LoreCore).
func isoDate(_ s: String) -> Date? { storedDayDate(s) }
func isoString(_ d: Date) -> String { storedDayString(d) }

// MARK: - Stop search

/// The search box on the logging screen. A picked result or a typed name becomes a stop
/// right away; search fills in the details. The category menu is for typed names only.
/// Results show as numbered pins on a small map over the list, with each row's address and
/// distance, so places with the same name ("Dante", "Dante", "Dante") can be told apart.
struct StopSearchField: View {
    /// The field's placeholder, and what VoiceOver calls it.
    static let label = "Search a place"
    /// The map over the results.
    static let mapHeight: CGFloat = 150
    @Binding var stops: [StopDraft]
    /// The night's city: results stay in it, and the map sits on it. Nil when no stop says where.
    let city: PlaceSearchCity?
    /// "Change place": the stop that gets the place found, instead of a new one.
    var replacing: String? = nil
    /// Called once a place is on the night (its details can still be on their way).
    var onAdded: () -> Void = {}
    /// The keyboard comes up on the field: when it goes true, or as the field appears.
    var wantsFocus = false
    /// Told what's in the field, so Edit night's Save can say a place isn't added yet.
    var onTyped: (String) -> Void = { _ in }
    /// Called when the search gets text or results, so the form can scroll the box up to the top
    /// (above the keyboard, with the map and results under it).
    var onSearchActive: () -> Void = {}
    @State private var name: String
    @State private var cat: Category = .dinner
    @StateObject private var searcher: VenueSearcher
    /// A failed bookmark save from a suggestion row. Shown here because the row
    /// is gone once the suggestions clear (picking one, tapping +).
    @State private var bookmarkError: String? = nil
    @FocusState private var searchFocused: Bool
    /// The pins, their numbers and the picked one (`StopSearchMapModel`, LoreCore).
    @State private var mapModel = StopSearchMapModel()
    /// Where the map looks. Typing never moves it (`StopSearchCamera`, LoreCore).
    @State private var camera = StopSearchCamera()
    @State private var mapPosition: MapCameraPosition = .automatic
    /// Where you are, only if Location is allowed. iOS asks the first time a place is searched for
    /// (`askWhereYouAre`).
    @State private var user: CLLocationCoordinate2D?
    @ObservedObject private var location = LocationManager.shared
    /// iOS is asking about location, from here.
    @State private var askingLocation = false
    /// Screenshots: the pin to pick once the results are in.
    @State private var pendingPin: Int?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// The category and + squares beside the field: they grow a little with the text, and their
    /// symbols are sized from them (body-size symbols filled a fixed square to its edges at XL).
    @ScaledMetric(relativeTo: .body) private var scaledControl: CGFloat = 46
    private var controlSide: CGFloat { min(max(46, scaledControl), 56) }
    private var controlGlyph: CGFloat { controlSide * 0.4 }

    init(stops: Binding<[StopDraft]>, city: PlaceSearchCity?, replacing: String? = nil,
         onAdded: @escaping () -> Void = {}, wantsFocus: Bool = false,
         onTyped: @escaping (String) -> Void = { _ in }, onSearchActive: @escaping () -> Void = {}) {
        self.init(stops: stops, city: city, onSearchActive: onSearchActive, query: "",
                  searcher: VenueSearcher(findsSpots: true), user: nil, pickedPin: nil)
        self.replacing = replacing
        self.onAdded = onAdded
        self.wantsFocus = wantsFocus
        self.onTyped = onTyped
    }

    /// Screenshots and tests: text already typed, a searcher with made-up places, where you are,
    /// and a pin already picked.
    init(stops: Binding<[StopDraft]>, city: PlaceSearchCity? = nil, onSearchActive: @escaping () -> Void = {}, query: String,
         searcher: @autoclosure @escaping () -> VenueSearcher, user: CLLocationCoordinate2D?, pickedPin: Int?) {
        _stops = stops
        self.city = city
        self.onSearchActive = onSearchActive
        _name = State(initialValue: query)
        _searcher = StateObject(wrappedValue: searcher())
        _user = State(initialValue: user)
        _pendingPin = State(initialValue: pickedPin)
    }

    /// Your last known spot if Location is already allowed; nil otherwise. Never asks.
    static func knownLocation() -> CLLocationCoordinate2D? {
        let manager = CLLocationManager()
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            guard let c = manager.location?.coordinate, CLLocationCoordinate2DIsValid(c) else { return nil }
            return c
        default:
            return nil
        }
    }

    /// There's enough text to search for.
    private var isSearching: Bool { VenueSearcher.searches(name) }

    private var showsMap: Bool {
        // Without Apple Maps there's no map to draw either.
        !searcher.showsPhonePlaces
            && camera.showsMap(mapModel, isSearching: isSearching, accessibilitySize: typeSize.isAccessibilitySize,
                               voiceOver: voiceOver)
    }

    /// The night's city, else around you.
    private var scope: PlaceSearchScope {
        PlaceSearchScope(night: city, userLatitude: user?.latitude, userLongitude: user?.longitude)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(spacing: Theme.spaceSM) {
                ZStack(alignment: .trailing) {
                    TextField("Search a place", text: $name, prompt: Text(""))
                        // The empty prompt hides iOS's grey placeholder (drawn below instead), and
                        // with it the field's name: VoiceOver read just "text field". As AppTextField.
                        .accessibilityLabel(StopSearchField.label)
                        .focused($searchFocused)
                        .accessibilityIdentifier("log.stopSearch")
                        // Secondary text, not iOS's placeholder grey (1.8:1 light, 2.7:1 dark).
                        .modifier(WrappingPlaceholder(text: StopSearchField.label, isShown: name.isEmpty,
                                                      color: Theme.textSecondary) {
                            searchFocused = true
                        })
                        .font(Theme.body)
                        .submitLabel(.done)
                        .onSubmit(addStop)
                        .padding(Theme.spaceMD).padding(.trailing, searcher.isSearching ? 24 : 0)
                        .background(Theme.surface).cornerRadius(Theme.radiusMD)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.fieldBorder, lineWidth: 1))
                        .onChange(of: name) { oldVal, newVal in
                            searcher.update(query: newVal)
                            onTyped(newVal)
                            if oldVal.trimmingCharacters(in: .whitespaces).isEmpty,
                               !newVal.trimmingCharacters(in: .whitespaces).isEmpty {
                                onSearchActive()
                            }
                        }
                    if searcher.isSearching {
                        ProgressView().scaleEffect(0.7).padding(.trailing, 10)
                    }
                }
                if !name.trimmingCharacters(in: .whitespaces).isEmpty {
                    Menu {
                        Picker("Category", selection: $cat) {
                            ForEach(Category.allCases) { c in Label(c.label, systemImage: c.icon).tag(c) }
                        }
                    } label: {
                        Image(systemName: cat.icon).font(.system(size: controlGlyph)).foregroundColor(Theme.accent)
                            .frame(width: controlSide, height: controlSide)
                            .background(Theme.accentWash).cornerRadius(Theme.radiusMD)
                    }
                    .accessibilityLabel("Category: \(cat.label)")
                    Button(action: addStop) {
                        Image(systemName: "plus").font(.system(size: controlGlyph)).foregroundColor(Theme.onAccent)
                            .frame(width: controlSide, height: controlSide)
                            .background(Theme.accent).cornerRadius(Theme.radiusMD)
                    }
                    .accessibilityLabel(replacing == nil ? "Add \(name) as a stop" : "Change the place to \(name)")
                    .accessibilityIdentifier("log.addStop")
                }
            }

            // A friend's home or a house party: a stop with no map spot. A typed name becomes its
            // name ("Sam's place"); otherwise "Someone's place".
            Button(action: addSomeonesPlace) {
                Label(PrivatePlace.actionTitle, systemImage: PrivatePlace.icon)
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .minTapTarget(alignment: .leading)
            }
            .buttonStyle(.plain)
            // Wrapped text fills the tap area at accessibility sizes and sat tight under the field.
            .padding(.top, typeSize.isAccessibilitySize ? Theme.spaceSM : 0)
            .accessibilityLabel(someonesPlaceLabel)
            .accessibilityHint("Saved without an address or map spot")

            if showsMap { resultsMap }
            if !searcher.results.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(searcher.results.enumerated()), id: \.offset) { index, r in
                        resultRow(r, index: index)
                    }
                }
                .background(Theme.surface).cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
                if searcher.showsPhonePlaces {
                    Text("Couldn't reach search. These are places Lore already has. Or type the name and tap +.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if searcher.hasError {
                Text("Couldn't reach search. Type the name and tap +.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            } else if searcher.foundNothing {
                Text(scope.nothingFoundLine)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            if user == nil { user = Self.knownLocation() }
            searcher.look(in: scope)
            look(at: camera.start(at: scope.city?.mapRegion))
            // Screenshots start with text typed (the app starts empty, so this does nothing there).
            if !name.isEmpty { searcher.update(query: name) }
            resultsChanged()
        }
        .onChange(of: searchFocused) { _, focused in if focused { askWhereYouAre() } }
        .onChange(of: location.authorizationAnswers) { _, _ in locationAnswered() }
        .onChange(of: wantsFocus) { _, wants in if wants { searchFocused = true } }
        .task {
            // Wanted from the start, on a sheet still sliding up. VoiceOver reads the question first.
            guard wantsFocus, !voiceOver else { return }
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { searchFocused = true }
        }
        .onChange(of: searcher.results.map(\.mapSpot)) { _, _ in
            resultsChanged()
            if !searcher.results.isEmpty { onSearchActive() }
        }
        .onChange(of: scope) { _, new in
            searcher.look(in: new)
            // Mid-search the map stays where it is.
            if !isSearching { look(at: camera.start(at: new.city?.mapRegion)) }
        }
        .onChange(of: isSearching) { _, searching in
            if !searching { look(at: camera.start(at: scope.city?.mapRegion)) }
        }
        .alert("Couldn't save", isPresented: Binding(
            get: { bookmarkError != nil },
            set: { if !$0 { bookmarkError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(bookmarkError ?? "")
        }
    }

    /// Sign-up doesn't ask for location (`LaunchFlags.simpleSignUp`): iOS does here, once, when it first
    /// helps. A no is fine: the search works without it. Nothing else asks about location that day
    /// (`PermissionNudgeRule.offersAlways`).
    private func askWhereYouAre() {
        guard LaunchFlags.simpleSignUp, Self.mayAsk, location.requestForFirstRun() else { return }
        askingLocation = true
        PermissionNudgeStore().update { $0.show(at: Date()) }
    }

    /// A no here is as good as one on a row: none asks about location for a while.
    private func locationAnswered() {
        if askingLocation, !location.hasPermission {
            PermissionNudgeStore().update { $0.ask(.location, in: .emptyNight(date: ""), at: Date()) }
        }
        askingLocation = false
        findYou()
    }

    /// The simulator journeys type here with no prompt over the keyboard unless a test wants it.
    private static var mayAsk: Bool {
        #if DEBUG
        if FakeServer.isActive { return ProcessInfo.processInfo.arguments.contains("-LoreAsksWhenUseful") }
        #endif
        return true
    }

    /// Location was just allowed: the results start near you. The first fix can take a few seconds.
    private func findYou() {
        guard user == nil, location.hasPermission else { return }
        Task { @MainActor in
            for _ in 0..<10 {
                if let here = Self.knownLocation() { user = here; return }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private var someonesPlaceLabel: String {
        let typed = !name.trimmingCharacters(in: .whitespaces).isEmpty
        if replacing != nil {
            return typed ? "Change the place to \(name), someone's place"
                : "Change to someone's place, like a friend's apartment"
        }
        return typed ? "Add \(name) as someone's place" : "Add someone's place, like a friend's apartment"
    }

    /// New results: new pins and no pick. The map stays where it is.
    private func resultsChanged() {
        mapModel.update(searcher.results.map(\.mapSpot))
        if let pin = pendingPin, !mapModel.pins.isEmpty {
            mapModel.tapPin(pin)
            pendingPin = nil
            look(at: camera.pinTapped(mapModel))
        }
        look(at: camera.resultsChanged(mapModel))
    }

    /// Points the map somewhere. The only thing that does; nil leaves it alone.
    private func look(at region: ListsMapRegion?) {
        guard let r = region else { return }
        mapPosition = .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: r.centerLatitude, longitude: r.centerLongitude),
            span: MKCoordinateSpan(latitudeDelta: r.latitudeDelta, longitudeDelta: r.longitudeDelta)))
    }

    // MARK: The map

    private var resultsMap: some View {
        Map(position: $mapPosition, interactionModes: [.pan, .zoom]) {
            if let user {
                Annotation("", coordinate: user) {
                    StopSearchYouDot()
                }
                .annotationTitles(.hidden)
            }
            ForEach(mapModel.pins, id: \.index) { pin in
                Annotation("", coordinate: CLLocationCoordinate2D(latitude: pin.latitude, longitude: pin.longitude)) {
                    Button {
                        LNHaptics.selection()
                        searchFocused = false
                        withAnimation(.easeOut(duration: 0.15)) { mapModel.tapPin(pin.index) }
                        withAnimation(.easeOut(duration: 0.3)) { look(at: camera.pinTapped(mapModel)) }
                    } label: {
                        StopSearchPin(number: pin.number, selected: mapModel.isHighlighted(pin.index))
                            .frame(width: Theme.minTarget, height: Theme.minTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .onMapCameraChange(frequency: .onEnd) { change in
            let r = change.region
            camera.settled(at: ListsMapRegion(centerLatitude: r.center.latitude, centerLongitude: r.center.longitude,
                                              latitudeDelta: r.span.latitudeDelta, longitudeDelta: r.span.longitudeDelta))
        }
        // A tap anywhere on the map puts the keyboard away, so the whole map can be used.
        .simultaneousGesture(TapGesture().onEnded { searchFocused = false })
        .frame(height: Self.mapHeight)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
        // At the top: Apple's logo and Legal link sit along the bottom edge.
        .overlay(alignment: .top) {
            if let index = mapModel.selected, searcher.results.indices.contains(index) {
                callout(searcher.results[index], spot: mapModel.spots[index])
                    .padding(Theme.spaceSM)
                    .transition(.opacity)
            } else if camera.missesEveryPin(mapModel) {
                showResultsButton.padding(Theme.spaceSM)
            }
        }
        // The list under it reads the same places with their addresses; VoiceOver hides the map.
        .accessibilityHidden(true)
    }

    /// Every pin is off the map, which doesn't go looking for them on its own.
    private var showResultsButton: some View {
        Button {
            searchFocused = false
            withAnimation(.easeOut(duration: 0.3)) { look(at: camera.showResults(mapModel)) }
        } label: {
            Text("Show results")
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                .padding(.horizontal, Theme.spaceMD).padding(.vertical, 6)
                .background(Capsule().fill(Theme.surface))
                .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("log.stopSearch.showResults")
    }

    private func callout(_ r: PlaceResult, spot: StopSearchMapModel.Spot) -> some View {
        HStack(spacing: Theme.spaceSM) {
            Text(StopSearchMapModel.calloutLine(spot))
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            Button(action: { pickSuggestion(r) }) {
                Text("Add")
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.onAccent)
                    .padding(.horizontal, Theme.spaceMD).padding(.vertical, 6)
                    .background(Capsule().fill(Theme.accent))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add \(StopSearchMapModel.calloutLine(spot).replacingOccurrences(of: " · ", with: " at "))")
            .accessibilityIdentifier("log.stopSearch.mapAdd")
        }
        .padding(.leading, Theme.spaceMD).padding(.trailing, Theme.spaceXS).padding(.vertical, Theme.spaceXS)
        .background(Theme.surface).cornerRadius(Theme.radiusMD)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
    }

    // MARK: A result row

    private func resultRow(_ r: PlaceResult, index: Int) -> some View {
        let number = mapModel.spots.indices.contains(index) ? mapModel.number(at: index) : nil
        let detail = StopSearchMapModel.detailLine(r.mapSpot, userLatitude: user?.latitude,
                                                   userLongitude: user?.longitude)
        let parts = StopSearchMapModel.detailParts(r.mapSpot, userLatitude: user?.latitude,
                                                   userLongitude: user?.longitude)
        // One line that wraps between its parts; at accessibility sizes, a line for each part.
        let lines = typeSize.isAccessibilitySize ? parts.map(StopSearchMapModel.unsplit)
                                                 : [StopSearchMapModel.wrappingLine(parts)]
        return HStack(spacing: 0) {
            Button(action: { pickSuggestion(r) }) {
                HStack(spacing: Theme.spaceMD) {
                    Group {
                        if let number {
                            StopSearchPin(number: number, selected: mapModel.isHighlighted(index))
                        } else {
                            Image(systemName: r.category.icon).foregroundColor(Theme.accent)
                                .frame(width: 28, height: 28).background(Theme.accentWash).cornerRadius(Theme.radiusSM)
                        }
                    }
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if !detail.isEmpty {
                            Text(lines.joined(separator: "\n"))
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    Image(systemName: "plus").foregroundColor(Theme.textSecondary).accessibilityHidden(true)
                }
                .padding(.leading, Theme.spaceMD).padding(.trailing, Theme.spaceXS).padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // "2, Dante, 79 MacDougal St, Greenwich Village, 0.2 mi".
            .accessibilityLabel(StopSearchMapModel.accessibilityLabel(number: number, name: r.name, detail: detail))
            .accessibilityHint(replacing == nil ? "Adds it as a stop" : "Changes the stop to this place")
            // Save for later: adds the venue to the want-to-try list,
            // not to tonight's stops. Resolves it first for coordinates.
            SaveToListButton(key: r.name, onFailure: { bookmarkError = $0 }) {
                let full = await searcher.resolve(r)
                return .place(full, name: r.name)
            }
            .padding(.trailing, Theme.spaceSM)
        }
        .background(mapModel.isHighlighted(index) ? Theme.accentWash : Color.clear)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }

    /// Puts the place on the night, or on the stop being changed, and closes the search. Returns the
    /// stop's id.
    private func put(_ place: StopDraft) -> String {
        LNHaptics.play(.soft)
        let id = stops.putPlace(place, replacing: replacing)
        name = ""; searcher.update(query: "")
        onAdded()
        return id
    }

    /// "Someone's place": the typed name (or "Someone's place"), no lookup, no map spot.
    private func addSomeonesPlace() {
        _ = put(StopDraft(tmpId: IDGen.next(), name: PrivatePlace.name(typed: name), category: .other,
                          subtype: PrivatePlace.subtype, pending: false,
                          timeMinutes: newStopTime(after: stops.map(\.timeMinutes))))
    }

    private func addStop() {
        let nm = name.trimmingCharacters(in: .whitespaces)
        guard !nm.isEmpty else { return }
        let chosen = cat
        let scope = self.scope
        let id = put(StopDraft(tmpId: IDGen.next(), name: nm, category: cat, highlight: false, pending: true,
                               timeMinutes: newStopTime(after: stops.map(\.timeMinutes))))
        Task {
            // The stop is already on the night. Search only fills in the details, and the
            // picked category stays when it can't.
            let r = await classifyVenue(nm, in: scope)
            if let idx = stops.lookingUp(nm, on: id) {
                stops[idx].apply(r, chosen: chosen, chosenSubtype: nil, typed: true)
            }
        }
    }

    private func pickSuggestion(_ r: PlaceResult) {
        let chosen = r.category
        let id = put(StopDraft(tmpId: IDGen.next(), name: r.name, category: r.category, highlight: false,
                               pending: true, timeMinutes: newStopTime(after: stops.map(\.timeMinutes))))
        Task {
            let full = await searcher.resolve(r)
            if let idx = stops.lookingUp(r.name, on: id) {
                stops[idx].apply(full, chosen: chosen, chosenSubtype: nil, typed: false)
            }
        }
    }
}

/// A stop search result's number, on its map pin and on its row: outlined, or filled once picked.
struct StopSearchPin: View {
    let number: Int
    var selected = false
    @ScaledMetric(relativeTo: .caption) private var side: CGFloat = 24

    var body: some View {
        Text("\(number)")
            .scaledFont(size: 12, weight: .bold)
            .foregroundColor(selected ? Theme.onAccent : Theme.accent)
            .frame(width: selected ? side + 4 : side, height: selected ? side + 4 : side)
            .background(Circle().fill(selected ? Theme.accent : Theme.surface))
            .overlay(Circle().stroke(selected ? Theme.background : Theme.accent, lineWidth: 2))
            // The same room picked or not, so a picked row's text stays in line with the others.
            .frame(width: side + 4, height: side + 4)
    }
}

/// You, on stop search's map (only when Location is already allowed).
struct StopSearchYouDot: View {
    var body: some View {
        Circle().fill(Theme.text)
            .frame(width: 12, height: 12)
            .overlay(Circle().stroke(Theme.background, lineWidth: 3))
    }
}

// MARK: - "Discard this night?"

/// "Finish this night later?" or "Discard this night?" as a solid card over a dimmed screen, at every
/// text size. iOS 26's own dialog is see-through glass, so the form behind it showed through the text.
/// Tapping the dimmed area keeps editing.
struct DiscardNightDialog: View {
    static let title = "Discard this night?"
    static let message = "What you've entered for this night will be deleted."
    static let keepEditing = "Keep editing"

    var title = DiscardNightDialog.title
    var message = DiscardNightDialog.message
    /// Closes and keeps the night. In place of Keep editing where the night has a draft.
    var onFinishLater: (() -> Void)? = nil
    /// Finish later was tapped, and photos are still going in.
    var busyTitle: String? = nil
    let onDiscard: () -> Void
    let onKeepEditing: () -> Void

    var body: some View {
        ZStack {
            // Well out past the flow's padding and the home indicator's strip, so the whole sheet
            // dims, not just its content. The sheet clips whatever reaches past its edges.
            Color.black.opacity(0.45)
                .padding(-AddFlowView.edgePadding - 80)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onKeepEditing)
                .accessibilityHidden(true)
            // At the largest sizes the card is taller than the screen, so it scrolls.
            ViewThatFits(in: .vertical) {
                card
                ScrollView { card }
                    .scrollBounceBehavior(.basedOnSize)
            }
            .padding(Theme.spaceLG)
        }
        // One container, so VoiceOver stays inside the whole dialog: on its own `.isModal` would go
        // to each text and button separately. The two-finger scrub keeps editing.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onKeepEditing)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            Text(title)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityAction(named: Self.keepEditing, onKeepEditing)
            Text(message)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: Theme.spaceSM) {
                Button(action: onDiscard) {
                    Text("Discard")
                        .font(Theme.body).fontWeight(.semibold)
                        .foregroundColor(Theme.destructive)
                        .multilineTextAlignment(.center)
                        // The same height as the one under it (`PrimaryButton`), and at least 44pt.
                        .padding(.vertical, 15)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Theme.background)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.fieldBorder))
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let onFinishLater {
                    PrimaryButton(title: busyTitle ?? LogDraftRules.finishLater, disabled: busyTitle != nil, action: onFinishLater)
                } else {
                    PrimaryButton(title: Self.keepEditing, action: onKeepEditing)
                }
            }
        }
        .padding(Theme.spaceXL)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border))
    }
}

// MARK: - Draft of a new night

/// New night out's draft on this phone: `draft.json` (a `LogDraft`) plus one JPEG per stop photo,
/// in Application Support/LogDraft, laid out like `StopPhotoUploads`. There is one draft at most.
/// Nothing here goes to the server.
@MainActor
final class LogDraftStore {
    static let shared = LogDraftStore(
        folder: (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                 ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("LogDraft", isDirectory: true),
        ownerId: { SupabaseAPI.shared.userId })

    let folder: URL
    /// The signed-in account. A draft is saved with it and only restored for the same one.
    private let ownerId: () -> String?
    /// The clock: stamps each save and decides whether a draft is too old to restore (tests set it).
    private let now: () -> Date
    /// Photos already on disk, by identity: each is written once, not on every keystroke.
    private var written: [(image: UIImage, file: String)] = []

    init(folder: URL, ownerId: @escaping () -> String?, now: @escaping () -> Date = Date.init) {
        self.folder = folder
        self.ownerId = ownerId
        self.now = now
    }

    private var draftURL: URL { folder.appendingPathComponent("draft.json") }

    var hasDraft: Bool { FileManager.default.fileExists(atPath: draftURL.path) }

    /// The night of the draft `load` would put back, without reading its photos. Nil with none.
    func savedNight() -> String? {
        guard let data = try? Data(contentsOf: draftURL),
              let draft = try? JSONDecoder().decode(LogDraft.self, from: data),
              LogDraftRules.canRestore(draft, ownerId: ownerId(), now: now()) else { return nil }
        return draft.date
    }

    /// The draft as it is on disk.
    func savedDraft() -> LogDraft? {
        (try? Data(contentsOf: draftURL)).flatMap { try? JSONDecoder().decode(LogDraft.self, from: $0) }
    }

    /// The saved draft `load` would put back, without reading its photos. Nil when there is none, or
    /// it can't be used.
    var restorableDraft: LogDraft? {
        savedDraft().flatMap { LogDraftRules.canRestore($0, ownerId: ownerId(), now: now()) ? $0 : nil }
    }

    /// The photo files in the draft's folder (for tests and the leftover sweep).
    func photoFiles() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".jpg") }.sorted()
    }

    /// Writes the flow as the draft. New photos are written first, then the JSON, and only then
    /// are photos that left the draft deleted, so a crash part way never leaves the JSON naming a
    /// missing file. False when the draft couldn't be written. `leavingOut`: photos still being
    /// encoded, which a later save adds.
    @discardableResult
    func save(_ flow: FlowState, leavingOut: Set<ObjectIdentifier> = []) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            ErrorReporter.shared.report(error, source: "LogDraftStore.save folder")
            return false
        }
        var keep: [(image: UIImage, file: String)] = []
        let stops = flow.stops.map { s in
            LogDraftStop(tmpId: s.tmpId, name: s.name, category: s.category, highlight: s.highlight,
                         subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes,
                         latitude: s.latitude, longitude: s.longitude,
                         photoFiles: s.photos.filter { !leavingOut.contains(ObjectIdentifier($0)) }
                             .compactMap { file(for: $0, keep: &keep) },
                         bestGuess: s.bestGuess ? true : nil,
                         photosInLibrary: s.photosInLibrary > 0 ? s.photosInLibrary : nil, fill: s.fill,
                         leftMinutes: s.leftMinutes, notHere: s.notHere.isEmpty ? nil : s.notHere.sorted())
        }
        let draft = LogDraft(ownerId: ownerId(), title: flow.title, date: flow.date, stops: stops,
                             savedAt: now(), onlyMe: flow.onlyMe ? true : nil, filled: flow.filled,
                             person: flow.person.isEmpty ? nil : flow.person, tagged: flow.tagged.isEmpty ? nil : flow.tagged)
        do {
            try JSONEncoder().encode(draft).write(to: draftURL, options: .atomic)
        } catch {
            ErrorReporter.shared.report(error, source: "LogDraftStore.save draft")
            // The JSON on disk is still the last one, which may name photos that just left the
            // draft: keep those files, and remember the new ones so a later save can tidy up.
            let known = Set(written.map(\.file))
            written += keep.filter { !known.contains($0.file) }
            return false
        }
        let kept = Set(keep.map(\.file))
        for old in written where !kept.contains(old.file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(old.file))
        }
        written = keep
        return true
    }

    /// The saved draft as a new night's flow on New night out, or nil when there is none. A draft
    /// that can't be used (another account's, unreadable, another version, or last saved more than
    /// 7 days ago) is deleted with its photos. A stop that was still looking up its place comes
    /// back as typed; a photo whose file is gone is left out.
    func load() -> FlowState? {
        guard let data = try? Data(contentsOf: draftURL) else {
            // Photos left by a save that never got to its JSON.
            clear()
            return nil
        }
        guard let draft = try? JSONDecoder().decode(LogDraft.self, from: data),
              LogDraftRules.canRestore(draft, ownerId: ownerId(), now: now()) else {
            clear()
            return nil
        }
        var loaded: [(image: UIImage, file: String)] = []
        var flow = FlowState()
        flow.title = draft.title
        flow.date = draft.date
        flow.onlyMe = draft.onlyMe ?? false
        flow.filled = draft.filled
        flow.person = draft.person ?? ""
        flow.tagged = draft.tagged ?? []
        flow.stops = draft.stops.map { s in
            var stop = StopDraft(tmpId: s.tmpId, name: s.name, category: s.category, highlight: s.highlight,
                                 subtype: s.subtype, area: s.area, price: s.price, pending: false,
                                 timeMinutes: s.timeMinutes, leftMinutes: s.leftMinutes,
                                 latitude: s.latitude, longitude: s.longitude,
                                 photosInLibrary: max(0, s.photosInLibrary ?? 0))
            // Still a guess: put back as a sure stop, "Smalls?" would never be asked about again.
            stop.bestGuess = s.bestGuess ?? false
            stop.notHere = Set(s.notHere ?? [])
            for name in s.photoFiles {
                let file = (name as NSString).lastPathComponent
                if let jpeg = try? Data(contentsOf: folder.appendingPathComponent(file)), let image = UIImage(data: jpeg) {
                    // The file is its upload: encoding it again would lose a little more each time.
                    UploadJPEGs.keep(jpeg, on: image)
                    stop.photos.append(image)
                    loaded.append((image, file))
                }
            }
            // Last: putting its photos back isn't a change to it.
            stop.fill = s.fill
            return stop
        }
        written = loaded
        // Any other photo in the folder belongs to no draft.
        let named = Set(loaded.map(\.file))
        for file in photoFiles() where !named.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
        return flow
    }

    /// That night was logged another way (the morning draft's "Rank it"): a draft of it typed earlier
    /// has done its job, and "+" would offer to log the night again. Another night's stays.
    func nightLogged(date: String) {
        if savedDraft()?.date == date { clear() }
    }

    /// Deletes the draft and its photos.
    func clear() {
        written = []
        try? FileManager.default.removeItem(at: folder)
    }

    /// The photo's file in the draft, writing it the first time it is seen.
    private func file(for image: UIImage, keep: inout [(image: UIImage, file: String)]) -> String? {
        if let known = written.first(where: { $0.image === image }) ?? keep.first(where: { $0.image === image }) {
            if !keep.contains(where: { $0.file == known.file }) { keep.append(known) }
            return known.file
        }
        guard let jpeg = image.uploadJPEG() else { return nil }
        let file = "\(UUID().uuidString.lowercased()).jpg"
        do {
            try jpeg.write(to: folder.appendingPathComponent(file), options: .atomic)
        } catch {
            ErrorReporter.shared.report(error, source: "LogDraftStore.save photo")
            return nil
        }
        keep.append((image, file))
        return file
    }
}

/// One opening of New night out and its draft: puts a saved draft back when the screen opens,
/// saves on every change, decides what the X does, keeps the draft on Finish later, and deletes it on Discard or once the
/// night is ranked and saved. With no store (Rank it too, layout tests) nothing is kept.
@MainActor
final class LogDraftSession: ObservableObject {
    /// Shown under "New night out" when the screen opened on a saved draft.
    static let restoredNote = "Picked up where you left off."

    let store: LogDraftStore?
    /// The screen opened on a saved draft.
    @Published private(set) var restored = false
    /// The date the empty form opened with (today, or Morning debrief's day). Set by `begin`.
    private(set) var startDate: String? = nil
    /// Who was on it then ("Log a night with Ava").
    private var startPeople = WhoPeople(person: "", tagged: [])
    /// Discarded, closed or saved: nothing after this writes the draft again (a photo that
    /// finishes loading as the sheet slides away, say).
    private(set) var ended = false
    /// The saved draft on disk is another night's, typed earlier. This opening came filled in and can be
    /// made again from the phone, so it keeps none itself and leaves that one alone.
    private var leavesDraftAlone = false
    /// The form as it is in the draft on disk, or nil when there is none. Putting a draft back
    /// changes the form, so the screen reports a change nobody made; this is how it's told apart
    /// from an edit.
    private var onDisk: LogDraftSignature? = nil
    /// New photos are encoded off the main thread, and saved once they are (New night out). Off,
    /// everything is on disk when `flowChanged` returns.
    private let encodesInBackground: Bool
    /// The form as it is now, while photos in it are being encoded. What's typed is saved meanwhile.
    private var waiting: FlowState? = nil
    /// The encoding that is out (tests wait for it).
    private(set) var encoding: Task<Void, Never>? = nil

    init(store: LogDraftStore?, encodesInBackground: Bool = false) {
        self.store = store
        self.encodesInBackground = encodesInBackground
    }

    /// Only a new night keeps a draft: not "Rank it too", not a suggested past night (it would
    /// replace a night you're in the middle of logging), and nothing that starts past logging.
    static func keepsDraft(_ flow: FlowState) -> Bool {
        flow.taggedFromNightId == nil && !flow.isImport && flow.phase == "log"
    }

    /// The session for a flow that opens as `start`. One that opens on ranking ("Rank it" on the morning
    /// draft) has the store too: X goes back to its details, which are saved from there on.
    static func opening(_ start: FlowState, store: LogDraftStore) -> LogDraftSession {
        let isNew = start.taggedFromNightId == nil && !start.isImport
        return LogDraftSession(store: isNew ? store : nil, encodesInBackground: true)
    }

    /// Called once, when New night out first appears. Applies Morning debrief's date, then puts
    /// back a saved draft if the form is empty (the draft's own date wins). A form that opens
    /// already filled in is saved as the draft straight away.
    func begin(_ flow: inout FlowState, prefillDate: String?) {
        guard startDate == nil else { return }
        if let prefillDate { flow.date = prefillDate }
        startDate = flow.date
        startPeople = WhoPeople(person: flow.person, tagged: flow.tagged)
        guard let store, Self.keepsDraft(flow) else { return }
        // Only me by itself can be the typed night's own (`AddFlowView.keepsOnlyMe`): that night still comes back.
        var typed = flow
        typed.onlyMe = false
        if !hasContent(typed), let saved = store.load() {
            flow.title = saved.title
            flow.date = saved.date
            flow.stops = saved.stops
            flow.onlyMe = saved.onlyMe
            flow.filled = saved.filled
            // Whoever this opening is for, and whoever was on it.
            var people = startPeople
            saved.tagged.forEach { people.tag($0) }
            WhoPeople(person: saved.person, tagged: saved.tagged).pending.forEach { people.addPending($0) }
            flow.person = people.person
            flow.tagged = people.tagged
            restored = hasContent(flow)
            // Already on disk as it is: saving it again would restart its 7 days without an edit.
            if restored {
                onDisk = LogDraftSignature(flow)
                return
            }
        }
        if hasContent(flow), let other = store.restorableDraft, other.date != flow.date {
            leavesDraftAlone = true
            return
        }
        flowChanged(flow)
    }

    /// Whether anything has been entered (see `LogDraftRules.hasContent`).
    func hasContent(_ flow: FlowState) -> Bool {
        LogDraftRules.hasContent(title: flow.title, stopCount: flow.stops.count, date: flow.date,
                                 startDate: startDate ?? flow.date, peopleChanged: peopleChanged(flow), onlyMe: flow.onlyMe)
    }

    /// Lore put people on the night by itself (who joined your plan), or took those off again. On an
    /// untouched page that's how it opened, not something typed to keep or to ask about.
    func peopleFilledIn(_ people: WhoPeople, before: WhoPeople) {
        if before == startPeople { startPeople = people }
    }

    private func peopleChanged(_ flow: FlowState) -> Bool {
        WhoPeople(person: flow.person, tagged: flow.tagged) != startPeople
    }

    /// Saves the draft if it differs from the one on disk, or deletes it once the form is empty
    /// again (and drops the "picked up" note, which no longer describes anything on screen).
    func flowChanged(_ flow: FlowState) {
        guard let store, startDate != nil, !ended, !leavesDraftAlone, Self.keepsDraft(flow) else { return }
        if hasContent(flow) {
            let signature = LogDraftSignature(flow)
            guard signature != onDisk else { return }
            let fresh = encodesInBackground ? UploadJPEGs.missing(flow.stops.flatMap(\.photos)) : []
            guard fresh.isEmpty else {
                store.save(flow, leavingOut: Set(fresh.map(ObjectIdentifier.init)))
                // Not all of it: the save after the encoding must not be skipped.
                onDisk = nil
                waiting = flow
                encodeThenSave()
                return
            }
            waiting = nil
            // After a failed save, the next change is written whatever it is.
            onDisk = store.save(flow) ? signature : nil
        } else {
            waiting = nil
            store.clear()
            onDisk = nil
            if restored { restored = false }
        }
    }

    /// Encodes the waiting form's photos, then saves the form as it is by then. A photo added
    /// meanwhile is encoded in the same go.
    private func encodeThenSave() {
        guard encoding == nil else { return }
        encoding = Task { @MainActor [weak self] in
            while let flow = self?.waiting {
                await UploadJPEGs.encode(flow.stops.flatMap(\.photos))
                guard let self, !self.ended, let latest = self.waiting else { break }
                guard UploadJPEGs.missing(latest.stops.flatMap(\.photos)).isEmpty else { continue }
                self.waiting = nil
                self.flowChanged(latest)
            }
            self?.encoding = nil
        }
    }

    func closeAction(for flow: FlowState) -> LogCloseAction {
        LogDraftRules.closeAction(hasContent: LogDraftRules.losesSomething(title: flow.title, stopCount: flow.stops.count,
                                                                          peopleChanged: peopleChanged(flow)))
    }

    /// Whether this opening's night can be closed and picked up again: it's the one the draft is of.
    func canFinishLater(_ flow: FlowState) -> Bool {
        store != nil && startDate != nil && !ended && !leavesDraftAlone && Self.keepsDraft(flow)
    }

    /// Finish later: writes the night as it is once its photos are encoded, and nothing after. Written
    /// even with no edit, so its 7 days start now. False when it couldn't be written, or the wait was
    /// cancelled; it can then still be edited.
    func keepForLater(_ latest: () -> FlowState) async -> Bool {
        flowChanged(latest())
        await encoding?.value
        let flow = latest()
        guard !Task.isCancelled, canFinishLater(flow), let store, store.save(flow) else { return false }
        ended = true
        waiting = nil
        return true
    }

    /// The X closed the screen (empty form, or Discard): the draft goes for good.
    func discard() {
        ended = true
        waiting = nil
        if !leavesDraftAlone { store?.clear() }
    }

    /// Ranking finished and the night is committed: the draft has done its job. Never on New night out
    /// (`begin`), it has none: what's on disk is another night's.
    func nightSaved() {
        ended = true
        waiting = nil
        if startDate != nil, !leavesDraftAlone { store?.clear() }
    }
}

/// What a draft keeps from the flow, cheap to compare on every change: photos by identity.
struct LogDraftSignature: Equatable {
    struct Stop: Equatable {
        let tmpId: String
        let name: String
        let category: LoreCore.Category
        let highlight: Bool
        let subtype: String?
        let area: String?
        let price: Int?
        let timeMinutes: Int
        let leftMinutes: Int?
        let latitude: Double?
        let longitude: Double?
        let photos: [ObjectIdentifier]
        let bestGuess: Bool
        let notHere: Set<String>
        let fill: LogStopFill?
    }
    let title: String
    let date: String
    let onlyMe: Bool
    let filled: LogNightFill?
    let people: WhoPeople
    let stops: [Stop]

    init(_ flow: FlowState) {
        title = flow.title
        onlyMe = flow.onlyMe
        filled = flow.filled
        people = WhoPeople(person: flow.person, tagged: flow.tagged)
        date = flow.date
        stops = flow.stops.map { s in
            Stop(tmpId: s.tmpId, name: s.name, category: s.category, highlight: s.highlight,
                 subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes, leftMinutes: s.leftMinutes,
                 latitude: s.latitude, longitude: s.longitude, photos: s.photos.map(ObjectIdentifier.init),
                 bestGuess: s.bestGuess, notHere: s.notHere, fill: s.fill)
        }
    }
}
