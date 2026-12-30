import SwiftUI
import UIKit
import LoreCore

// First steps: what the feed's guide and the unlit pieces on Feed and People share. The
// rules and the words are LoreCore's `FirstSteps`; the views are in FirstStepsViews.swift.

@MainActor
final class FirstStepsStore: ObservableObject {
    /// The guide's card: the line back to the last answer, and what it asks now.
    struct Card: Equatable {
        var question: GuideQuestion?
        var reply: String?
    }
    /// Something RootView opens.
    enum Errand: Equatable {
        case log(String), pastNights, explore
    }
    /// Find friends.
    enum Sheet: String, Identifiable {
        case people
        var id: String { rawValue }
    }

    static let shared = FirstStepsStore()

    @Published private(set) var record = FirstStepsRecord()
    @Published private(set) var card: Card?
    /// Filled since they were last seen unlit: each glows once, when it's on screen.
    @Published private(set) var justLit: Set<FirstPiece> = []
    /// Your nights and who you follow are known. Nothing shows before that.
    @Published private(set) var ready = false
    /// January 1's card is up, above the feed.
    @Published private(set) var newYearsCard = false
    @Published private(set) var tab: AppTab = .feed
    @Published private(set) var covered = false
    /// The night that lit the first spot.
    @Published private(set) var nightTitle = ""
    @Published var errand: Errand?
    @Published var sheet: Sheet?

    private(set) var hasPlace: Bool?
    /// Whether it may ask about setting up (people, a plan): only on the feed's setup turn, so it's
    /// never up beside another extra (`FeedExtras`). Real nights are always asked about.
    private var allowsSetup = true
    private var userId: String?
    private var facts = FirstStepsFacts()
    private let defaults: UserDefaults
    private let now: () -> Date
    private let calendar: Calendar
    private let askedNight: () -> String?
    private let fetchHasPlace: () async -> Bool?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }, calendar: Calendar = .current,
         askedNight: @escaping () -> String? = { LastNightReminderScheduler.debriefShownNight() },
         fetchHasPlace: @escaping () async -> Bool? = {
             if let saved = try? await SupabaseAPI.shared.fetchWantToTry(), !saved.isEmpty { return true }
             return (try? await SupabaseAPI.shared.fetchUserListItems()).map { !$0.isEmpty }
         }) {
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
        self.askedNight = askedNight
        self.fetchHasPlace = fetchHasPlace
    }

    /// The guide is still with this account (it may be resting).
    var isActive: Bool { ready && !record.retired }

    /// The one unlit piece that breathes.
    var breathing: FirstPiece? { isActive ? FirstSteps.breathing(record, asking: card?.question) : nil }

    /// People shows its stars (until there's a night with someone, or the guide has gone).
    var showsPeopleSky: Bool { isActive || justLit.contains(.person) }

    /// Drawn: still unlit, or just filled and about to glow.
    func isDrawn(_ piece: FirstPiece) -> Bool { ready && (record.isUnlit(piece) || justLit.contains(piece)) }

    /// Just filled, and on screen now.
    func isLighting(_ piece: FirstPiece) -> Bool {
        guard justLit.contains(piece), !covered, sheet == nil else { return false }
        switch piece {
        case .night: return tab == .feed
        case .person: return tab == .profile
        // Nothing to light: Explore's neighborhoods do that.
        case .place: return false
        }
    }

    // MARK: What the app knows

    /// The signed-in account's own record.
    func open(userId: String?) {
        guard userId != self.userId else { return }
        self.userId = userId
        record = FirstStepsRecord.key(userId: userId).flatMap { defaults.data(forKey: $0) }
            .flatMap { try? JSONDecoder().decode(FirstStepsRecord.self, from: $0) } ?? FirstStepsRecord()
        facts = FirstStepsFacts()
        card = nil
        justLit = []
        hasPlace = nil
        ready = false
    }

    func update(_ fresh: FirstStepsFacts, nightTitle: String = "") {
        guard FirstStepsRecord.key(userId: userId) != nil else { return }
        facts = fresh
        facts.hasPlace = hasPlace
        self.nightTitle = nightTitle
        apply()
    }

    func show(tab: AppTab, covered: Bool, newYearsCard: Bool) {
        if self.tab != tab { self.tab = tab }
        if self.covered != covered { self.covered = covered }
        if self.newYearsCard != newYearsCard { self.newYearsCard = newYearsCard }
    }

    /// Asked for until the first place is saved.
    func loadPlaces() async {
        guard FirstStepsRecord.key(userId: userId) != nil, !record.retired, !record.lit.contains(.place) else { return }
        let account = userId
        guard let has = await fetchHasPlace(), account == userId else { return }
        savedPlaces(has)
    }

    func savedPlaces(_ has: Bool) {
        guard hasPlace != has else { return }
        hasPlace = has
        facts.hasPlace = has
        // Before the nights are in, `update` takes it from here.
        if ready { apply() }
    }

    private func apply() {
        let before = record
        let fresh = record.update(facts, now: now(), calendar: calendar)
        // A first place is only the end of the plan question: nothing is drawn for it to light.
        let glows = fresh.subtracting([.place])
        if !glows.isEmpty { justLit.formUnion(glows) }
        if record != before { save() }
        let known = facts.hasPerson != nil
        if ready != known { ready = known }
        // A line back stays up until they return to the feed (`settle`).
        if card?.reply == nil || record.retired { ask() }
    }

    /// Back on a page: the line back has been read, and time may have moved on.
    func settle() { ask() }

    private func ask() {
        let question = ready ? nextQuestion() : nil
        let next = question.map { Card(question: $0, reply: nil) }
        if card != next { card = next }
    }

    private func nextQuestion() -> GuideQuestion? {
        let question = wanted()
        return question?.isSetup == true && !allowsSetup ? nil : question
    }

    private func wanted() -> GuideQuestion? {
        facts.askedNight = askedNight()
        return FirstSteps.question(record, facts: facts, now: now(), calendar: calendar)
    }

    // MARK: The feed's setup turn

    /// It has something to ask about setting up.
    var wantsSetup: Bool { ready && wanted()?.isSetup == true }

    func setupTurn(_ isOn: Bool) {
        guard allowsSetup != isOn else { return }
        allowsSetup = isOn
        // A line back stays up until they return to the feed (`settle`).
        if card?.reply == nil { ask() }
    }

    private func save() {
        guard let key = FirstStepsRecord.key(userId: userId), let data = try? JSONEncoder().encode(record) else { return }
        defaults.set(data, forKey: key)
    }

    // MARK: Answers

    func answer(_ yes: Bool) {
        guard let question = card?.question else { return }
        if yes, let night = question.nightToLog {
            // Not answered until the night is logged: closing the log halfway leaves the way back.
            card = Card(question: nil, reply: FirstStepsCopy.replyToYes(question))
            errand = .log(night)
            return
        }
        record.answer(question, now: now(), calendar: calendar)
        save()
        guard yes else {
            if case .lastNight(let night) = question {
                // The draft and the reminder don't ask about it again either.
                MorningPromptLog.answered(nightDate: night, today: morningPromptDay(now: now(), calendar: calendar),
                                          userId: userId, defaults: defaults)
            }
            let next = nextQuestion()
            card = Card(question: next, reply: next == nil ? FirstStepsCopy.closing : FirstStepsCopy.replyToNo(question))
            if next == nil { foldAway() }
            return
        }
        card = Card(question: nil, reply: FirstStepsCopy.replyToYes(question))
        switch question {
        case .foundNights: errand = .pastNights
        // Above: they open the log.
        case .lastNight, .weekend: break
        case .plan: errand = .explore
        case .people: sheet = .people
        }
    }

    /// The last line stays long enough to read, then the card goes.
    private func foldAway() {
        let closing = card
        let seconds: UInt64 = UIAccessibility.isVoiceOverRunning ? 6 : 3
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard let self, self.card == closing else { return }
            withAnimation(Facelift.Motion.quick) { self.card = nil }
        }
    }

    /// Its glow has been seen.
    func seen(_ piece: FirstPiece) { justLit.remove(piece) }
}

/// 1.1 took "Who'd you go out with last weekend?" out of sign-up. Names 1.0 and 1.0.1 kept for it on this
/// phone go: nothing reads them now.
func forgetWeekendNames(userId: String?, defaults: UserDefaults = .standard) {
    guard let userId, !userId.isEmpty else { return }
    defaults.removeObject(forKey: "lore.weekendPicks.\(userId.lowercased())")
    defaults.removeObject(forKey: "lore.goToPeople.\(userId)")
}

// MARK: - RootView's side

/// Keeps the store in step with the account and opens what the guide and the unlit pieces ask for.
struct FirstStepsHost: ViewModifier {
    @ObservedObject var model: AppModel
    let tab: AppTab
    /// How many people you follow; nil until the feed knows.
    let following: Int?
    let covered: Bool
    let newYearsCard: Bool
    /// Last night: its draft when there is one, else the add flow.
    let onLogLastNight: () -> Void
    let onLog: (String) -> Void
    let onPastNights: () -> Void
    let onExplore: () -> Void
    @ObservedObject private var store = FirstStepsStore.shared
    @Environment(\.scenePhase) private var scenePhase

    /// What changes the facts.
    private struct Known: Equatable {
        let applied: Bool
        let revision: Int
        let following: Int?
        let covered: Bool
    }
    private struct Place: Equatable {
        let tab: AppTab
        let covered: Bool
        let newYearsCard: Bool
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: Known(applied: model.serverLibraryApplied, revision: model.dbRevision,
                                following: following, covered: covered), initial: true) { _, _ in refresh() }
            .onChange(of: Place(tab: tab, covered: covered, newYearsCard: newYearsCard), initial: true) { _, at in
                store.show(tab: at.tab, covered: at.covered, newYearsCard: at.newYearsCard)
                if !at.covered { store.settle() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, !covered { store.settle() }
            }
            .task(id: "\(model.serverLibraryApplied)|\(tab == .explore)") {
                if model.serverLibraryApplied { await store.loadPlaces() }
            }
            .onChange(of: store.errand) { _, errand in
                guard let errand else { return }
                store.errand = nil
                switch errand {
                case .log(let night):
                    if night == yesterdayNightDate() { onLogLastNight() } else { onLog(night) }
                case .pastNights: onPastNights()
                case .explore: onExplore()
                }
            }
            .sheet(item: $store.sheet, onDismiss: {
                store.settle()
                Task { await store.loadPlaces() }
            }) { sheet in
                switch sheet {
                case .people:
                    PeopleSearchSheet(startWithContacts: ContactSync.permissionStatus().canRead)
                }
            }
    }

    private func refresh() {
        store.open(userId: SupabaseAPI.shared.userId)
        forgetWeekendNames(userId: SupabaseAPI.shared.userId)
        // Without your nights from the server, an account with nights would look new.
        guard model.serverLibraryApplied, !store.record.retired else { return }
        let evenings = Array(model.db.evenings.values)
        let logged = LastNightReminderScheduler.loggedNightDates(evenings, calendar: .current)
        let named = evenings.contains { !$0.person.trimmingCharacters(in: .whitespaces).isEmpty }
            || model.allTags.values.contains { !$0.isEmpty }
        let newest = evenings.max { $0.date < $1.date }
        store.update(FirstStepsFacts(loggedNights: logged, nightCount: evenings.count,
                                     hasPerson: named ? true : following.map { $0 > 0 },
                                     hasFoundNights: !FoundNightsStore().waiting(logged: logged).dates.isEmpty),
                     nightTitle: newest?.title ?? "")
    }
}
