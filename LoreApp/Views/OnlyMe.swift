import SwiftUI
import LoreCore

// "Only me" on a night (docs/private-nights.md; the rules and words are LoreCore's
// NightPrivacy.swift): the lock by its date, the item in its •••, the row on Edit night and while
// logging, and the question before it switches. `AppModel.setOnlyMe` does the switching.

// MARK: - The lock

/// By the date of your own Only me night. Only the server's word draws it; while a night is on its way
/// there, words say so instead. Nothing on any other night, so nobody else ever sees one.
struct OnlyMeLock: View {
    let nightId: String?
    var font: Font = Theme.caption
    var color: Color = Theme.textSecondary
    @ObservedObject private var visibility = OwnNightVisibility.shared

    var body: some View {
        switch visibility.mark(nightId) {
        case .none:
            EmptyView()
        case .onlyMe:
            Image(systemName: "lock.fill").font(font).foregroundColor(color)
                .accessibilityLabel(OnlyMeCopy.title)
                .accessibilityIdentifier("night.onlyMe")
        case .switching:
            words(OnlyMeCopy.switching)
        case .waiting:
            words(OnlyMeCopy.waiting)
        }
    }

    private func words(_ text: String) -> some View {
        Text(text).font(font).foregroundColor(color).fixedSize(horizontal: false, vertical: true)
    }
}

/// A night's date with its lock before it.
struct OnlyMeDated<Date: View>: View {
    let nightId: String?
    var font: Font = Theme.caption
    var color: Color = Theme.textSecondary
    @ViewBuilder let date: () -> Date

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            OnlyMeLock(nightId: nightId, font: font, color: color)
            date()
        }
    }
}

extension OwnNightVisibility {
    enum Mark: Equatable { case none, onlyMe, switching, waiting }

    /// What stands by a night's date.
    func mark(_ nightId: String?) -> Mark {
        guard let key = nightId?.lowercased() else { return .none }
        if switching.contains(key) { return .switching }
        if waiting.contains(key) { return .waiting }
        return isPrivateById[key] == true ? .onlyMe : .none
    }

    /// For a card read out as one: ", only me", or nothing.
    func spokenSuffix(_ nightId: String?) -> String {
        mark(nightId) == .onlyMe ? ", only me" : ""
    }
}

// MARK: - Asking for it

/// One tap on "Only me", waiting for its answer.
struct OnlyMeRequest: Equatable {
    let id = UUID()
    let nightId: String
    /// True for Only me, false to share it again.
    let on: Bool
}

/// Whose "Only me" a card's ••• shows, and what a tap on it asks.
struct OnlyMeMenu {
    let nightId: String
    let ask: (OnlyMeRequest) -> Void
}

/// "Only me" in a night's •••, with a check while it is on. Off while the night can't be switched.
struct OnlyMeMenuItem: View {
    let nightId: String
    let ask: (OnlyMeRequest) -> Void
    @ObservedObject private var visibility = OwnNightVisibility.shared

    var body: some View {
        let mark = visibility.mark(nightId)
        Toggle(isOn: Binding(get: { mark == .onlyMe }, set: { on in
            FaceliftHaptics.answer(adds: on)
            ask(OnlyMeRequest(nightId: nightId, on: on))
        })) {
            Label(OnlyMeCopy.title, systemImage: "lock")
        }
        .disabled(mark == .switching || mark == .waiting)
    }
}

/// The switch, and who can see the night as it is now: on Edit night, and on a night being logged.
struct OnlyMeRow: View {
    @Binding var isOn: Bool
    /// Nil on a night being logged: who will see it, for the way the switch is.
    var line: String? = nil
    var isBusy = false
    @ObservedObject private var account = MyAccountPrivacy.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    private var words: String { line ?? NightAudience.logLine(onlyMe: isOn, isPrivateAccount: account.isPrivate) }

    var body: some View {
        // At the accessibility sizes the switch goes under the words, so they keep the width.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceMD))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(OnlyMeCopy.title)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                Text(words)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
            Toggle(OnlyMeCopy.title, isOn: $isOn)
                .labelsHidden()
                .tint(Theme.accent)
                .disabled(isBusy)
                .accessibilityHint(words)
                .accessibilityIdentifier("night.onlyMe.switch")
        }
        .frame(minHeight: Theme.minTarget)
        .task { await account.refresh() }
    }
}

/// Edit night's row. It switches on its own, as Re-rank and the people do there.
struct EditNightOnlyMe: View {
    @ObservedObject var model: AppModel
    let nightId: String
    /// First names of the friends the server has on it; nil when that isn't known.
    let tagged: [String]?
    @State private var request: OnlyMeRequest?
    @ObservedObject private var visibility = OwnNightVisibility.shared
    @ObservedObject private var account = MyAccountPrivacy.shared

    var body: some View {
        let mark = visibility.mark(nightId)
        OnlyMeRow(isOn: Binding(get: { request?.on ?? (mark == .onlyMe || mark == .waiting) }, set: { on in
            // The switch taps by itself.
            request = OnlyMeRequest(nightId: nightId, on: on)
        }), line: line, isBusy: request != nil || mark == .switching || mark == .waiting)
            .onlyMeSwitch($request, model: model)
    }

    private var line: String {
        guard let standing = model.nightStanding(nightId) else { return OnlyMeCopy.notSaved }
        return standing == .onlyMe ? OnlyMeCopy.line
            : NightAudience.line(standing, isPrivateAccount: account.isPrivate, tagged: tagged)
    }
}

// MARK: - The question, then the switch

/// The app's model, for a night's ••• on screens that aren't handed one (the feed's cards).
@MainActor
enum OnlyMeHost {
    static weak var model: AppModel?
}

extension View {
    /// Asks before a night is switched, says who that touches, then switches it. `model` nil: the app's.
    func onlyMeSwitch(_ request: Binding<OnlyMeRequest?>, model: AppModel? = nil) -> some View {
        modifier(OnlyMeSwitchModifier(request: request, model: model))
    }
}

private struct OnlyMeSwitchModifier: ViewModifier {
    @Binding var request: OnlyMeRequest?
    let model: AppModel?
    @State private var message = ""
    @State private var asking = false
    @State private var problem: String?
    /// The screen it was asked on is still there to say how it went.
    @State private var onScreen = false

    func body(content: Content) -> some View {
        let on = request?.on ?? true
        content
            .task(id: request?.id) { await prepare() }
            .question(OnlyMeCopy.question(toOnlyMe: on), message: message, action: OnlyMeCopy.action(toOnlyMe: on),
                      isPresented: $asking, onConfirm: confirm, onCancel: { request = nil })
            .failureHaptic(problem)
            .alert(OnlyMeCopy.failedTitle, isPresented: Binding(
                get: { problem != nil },
                set: { if !$0 { problem = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
    }

    private var host: AppModel? { model ?? OnlyMeHost.model }

    private func prepare() async {
        guard let asked = request, !asking, let host else { return }
        if let line = host.onlyMeProblem(asked.nightId, toOnlyMe: asked.on) {
            request = nil
            problem = line
            return
        }
        let facts = await OnlyMeFactsReader.read(asked.nightId, model: host)
        guard !Task.isCancelled, request == asked else { return }
        message = OnlyMeCopy.message(toOnlyMe: asked.on, facts: facts)
        asking = true
    }

    private func confirm() {
        guard let asked = request, let host else { return }
        Task { @MainActor in
            let line = await host.setOnlyMe(asked.nightId, asked.on)
            request = nil
            guard let line else { return }
            // Closed meanwhile: the app's banner says it instead.
            if onScreen { problem = line } else { host.report([line]) }
        }
    }
}

/// Who else has something on the night. Read before the question; offline, or slow, it asks without it.
@MainActor
enum OnlyMeFactsReader {
    static let limit: UInt64 = 3_000_000_000

    static func read(_ nightId: String, model: AppModel) async -> OnlyMeFacts {
        let found = await withTaskGroup(of: OnlyMeFacts?.self) { group -> OnlyMeFacts? in
            group.addTask { await ask(nightId, model: model) }
            group.addTask {
                try? await Task.sleep(nanoseconds: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        return found ?? OnlyMeFacts()
    }

    private static func ask(_ nightId: String, model: AppModel) async -> OnlyMeFacts {
        async let tagAnswer = NightTagFetch.load(nightIds: [nightId])
        async let takeAnswer = friendsTakes(nightId)
        async let photoAnswer = SupabaseAPI.shared.friendsAddedPhotos(nightId: nightId)
        await MyAccountPrivacy.shared.refresh()
        let (tags, takes, photos) = await (tagAnswer, takeAnswer, photoAnswer)
        var facts = OnlyMeFacts(friendsAddedTakes: takes, friendsAddedPhotos: photos,
                                isPrivateAccount: MyAccountPrivacy.shared.isPrivate)
        // Only the server knows everyone on it.
        if case .loaded = tags { facts.tagged = model.friendsOn(nightId, fetch: tags).map(firstNameOrUsername) }
        return facts
    }

    private static func friendsTakes(_ nightId: String) async -> Bool {
        guard case .everyone(let takes)? = try? await SupabaseAPI.shared.fetchNightTakes(nightId: nightId) else { return false }
        let me = SupabaseAPI.shared.userId?.lowercased()
        return takes.contains { $0.userId.lowercased() != me }
    }
}

// MARK: - Screenshots

#if DEBUG
/// `night-only-me`: your night's page, private: the lock by its date, and nothing to send.
/// `edit-only-me`: Edit night with the switch on. `-dark` for dark. Made-up nights, no network.
struct OnlyMeShotScreen: View {
    static let screens: Set<String> = ["night-only-me", "night-only-me-dark", "edit-only-me", "edit-only-me-dark"]
    let name: String
    @StateObject private var model = AppModel()
    @State private var ready = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if ready { screen }
        }
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
        .onAppear {
            // Edit night's own made-up night: its id isn't one the server could be asked about.
            let edits = name.hasPrefix("edit")
            let id = edits ? WhoPeopleShots.nightId : NightPageShots.crawlId
            model.db = edits ? WhoPeopleShots.database : NightPageShots.database
            model.db.evenings[id]?.privacy = .onlyMe
            OwnNightVisibility.shared.setForTesting([id: true])
            ready = true
        }
    }

    @ViewBuilder private var screen: some View {
        if name.hasPrefix("edit") {
            EditNightView(eveningId: WhoPeopleShots.nightId, model: model, isPresented: .constant(true))
        } else {
            NightRecapView(eveningId: NightPageShots.crawlId, model: model, isPresented: .constant(true),
                           fixture: NightPageShots.screen("night-page-sky").fixture)
        }
    }
}
#endif
