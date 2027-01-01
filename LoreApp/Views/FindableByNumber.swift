import SwiftUI
import Combine
import LoreCore

// "People with my number can find me" (`users.findable_by_number`): whether your account comes up when
// someone who has your number checks their contacts. On unless you turn it off. The server decides
// (`match_contacts`, `match_contact_hashes`), so off holds for every version of the app.
//
// A change whose reply is lost (offline, a timeout) isn't undone: the choice stays on the switch and on the
// phone, and `FindableByNumberSaver` sends it until the server answers. Only the server saying no undoes it.

/// Sends a choice until the server has answered it. The choice is written down before it is sent, per
/// account, and goes only to that account. One request at a time, so the newest choice is the last to land.
/// Log out keeps it for when that account signs in again; delete account forgets it.
@MainActor
final class FindableByNumberSaver {
    static let shared = FindableByNumberSaver()

    struct Answer {
        let owner: String
        let sent: Bool
        /// What the server has now. Nil: it said no.
        let saved: Bool?
    }

    /// 5 s doubling to 5 minutes, and never given up on. Lore opening, coming forward or getting its
    /// connection back tries at once.
    static let retries = OutboxRetryPolicy(base: 5, cap: 5 * 60, maxAttempts: Int.max)

    /// Tests and screenshots swap these.
    var save: (Bool) async throws -> Bool
    var userId: () -> String?
    var sleep: (TimeInterval) async throws -> Void
    private let defaults: UserDefaults

    let answers = PassthroughSubject<Answer, Never>()
    /// Goes up with every choice and every answer, so what was read from the server before one is dropped.
    private(set) var changes = 0

    private var sending: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var failures = 0
    /// Asked to try while a request was out: if that one fails, there's another try straight away.
    private var askedAgain = false

    init(defaults: UserDefaults = .standard,
         save: @escaping (Bool) async throws -> Bool = { try await SupabaseAPI.shared.setFindableByNumber($0) },
         userId: @escaping () -> String? = { SupabaseAPI.shared.userId },
         sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.defaults = defaults
        self.save = save
        self.userId = userId
        self.sleep = sleep
    }

    private static func key(_ userId: String) -> String { "lore.findableByNumber.unsent.\(userId.lowercased())" }

    static func forget(userId: String, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(userId))
    }

    private func choice(of userId: String) -> Bool? { defaults.object(forKey: Self.key(userId)) as? Bool }

    /// The signed-in account's choice that the server hasn't answered.
    var waiting: Bool? { userId().flatMap(choice(of:)) }

    /// Keeps the choice, then sends it. Returns once it is answered, or a try has failed.
    func choose(_ on: Bool) async {
        guard let me = userId() else { return }
        defaults.set(on, forKey: Self.key(me))
        changes += 1
        failures = 0
        await send()
    }

    /// Sends what is waiting, if anything is.
    func retry() async {
        guard waiting != nil else { return }
        await send()
    }

    private func send() async {
        if let sending {
            askedAgain = true
            return await sending.value
        }
        let task = Task { await drain() }
        sending = task
        await task.value
    }

    private func drain() async {
        defer { sending = nil }
        timer?.cancel()
        while let me = userId(), let sent = choice(of: me) {
            askedAgain = false
            do {
                let saved = try await save(sent)
                settle(Answer(owner: me, sent: sent, saved: saved))
            } catch {
                // The account that chose it has left: it waits for them.
                guard userId() == me else { continue }
                if Self.isRefusal(error) {
                    settle(Answer(owner: me, sent: sent, saved: nil))
                } else if choice(of: me) == sent, !askedAgain {
                    failures += 1
                    tryLater()
                    return
                }
            }
        }
    }

    /// Done with, unless a newer choice was made while it was out: that one goes next.
    private func settle(_ answer: Answer) {
        guard choice(of: answer.owner) == answer.sent else { return }
        Self.forget(userId: answer.owner, defaults: defaults)
        failures = 0
        changes += 1
        answers.send(answer)
    }

    private func tryLater() {
        let wait = Self.retries.delay(afterFailures: failures, random: Double.random(in: 0..<1))
        let sleep = sleep
        timer = Task { [weak self] in
            guard (try? await sleep(wait)) != nil, !Task.isCancelled else { return }
            await self?.retry()
        }
    }

    /// The server read the change and said no. Anything else (no answer, a server or gateway error, a
    /// session that needs renewing, a rate limit, a reply that can't be read) may yet go through.
    nonisolated static func isRefusal(_ error: Error) -> Bool {
        guard let error = error as? SupabaseAPI.Err else { return false }
        if case .notSignedIn = error { return false }
        if case .http(let status, _, _) = error { return status < 500 && ![401, 408, 425, 429].contains(status) }
        return true
    }
}

@MainActor
final class FindableByNumberModel: ObservableObject {
    static let title = "People with my number can find me"
    static let icon = "phone"
    static let line = "When they check their contacts, Lore shows them your name, photo and @username."
    /// With the switch off.
    static let lineOff = "Off, so checking their contacts doesn't show them your account."
    nonisolated static let saveFailed = "Couldn't save. Check your connection and try again."
    static let notSavedYet = "Not saved to your account yet. Lore will keep trying."

    @Published private(set) var isOn = true
    /// False until the server has answered, and for as long as it has no such setting: no row then.
    @Published private(set) var available = false
    @Published private(set) var saving = false
    /// The server said no to a change. The switch is back where it was.
    @Published private(set) var failure: String?
    /// The switch shows a choice the server hasn't answered yet.
    @Published private(set) var waiting = false

    /// Under the switch while a choice waits, once the first try is over.
    var note: String? { waiting && !saving ? Self.notSavedYet : nil }

    /// Tests and screenshots swap these.
    var fetch: () async throws -> Bool? = { try await SupabaseAPI.shared.fetchFindableByNumber() }
    var save: (Bool) async throws -> Bool {
        get { saver.save }
        set { saver.save = newValue }
    }

    private let saver: FindableByNumberSaver
    private var answers: AnyCancellable?

    init(saver: FindableByNumberSaver? = nil) {
        let saver = saver ?? .shared
        self.saver = saver
        showWaiting()
        answers = saver.answers.sink { [weak self] in self?.answered($0) }
    }

    func load() async {
        showWaiting()
        let asked = saver.changes, owner = saver.userId()
        // The page reads the setting again each time it shows. An answer asked for before a change is the
        // old one, and so is any answer while a choice is still waiting.
        guard let value = try? await fetch(), owner == saver.userId(), !showWaiting(),
              asked == saver.changes else { return }
        isOn = value
        available = true
    }

    /// Shows the new value straight away, and keeps showing it unless the server says no.
    func set(_ on: Bool) async {
        guard available, !saving, on != isOn else { return }
        failure = nil
        guard saver.userId() != nil else { failure = Self.saveFailed; return }
        isOn = on
        saving = true
        await saver.choose(on)
        saving = false
        showWaiting()
    }

    /// A choice still waiting is what the switch shows, also after Lore was closed.
    @discardableResult private func showWaiting() -> Bool {
        let choice = saver.waiting
        waiting = choice != nil
        if let choice {
            isOn = choice
            available = true
        }
        return waiting
    }

    private func answered(_ answer: FindableByNumberSaver.Answer) {
        guard answer.owner == saver.userId() else { return }
        waiting = false
        available = true
        isOn = answer.saved ?? !answer.sent
        failure = answer.saved == nil ? Self.saveFailed : nil
    }
}

/// The switch and its line, for one Settings row. Nothing until the server has the setting. Whoever
/// shows it calls `model.load()`.
struct FindableByNumberRow: View {
    @ObservedObject var model: FindableByNumberModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if model.available {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                toggle
                Text(model.isOn ? FindableByNumberModel.line : FindableByNumberModel.lineOff)
                    .foregroundColor(Theme.textSecondary)
                    .font(.footnote).fixedSize(horizontal: false, vertical: true)
                if let note = model.note {
                    Text(note).foregroundColor(Theme.textSecondary)
                        .font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
                if let failure = model.failure {
                    Text(failure).foregroundColor(Theme.accent)
                        .font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private var toggle: some View {
        let isOn = Binding(get: { model.isOn }, set: { on in Task { await model.set(on) } })
        Group {
            if SettingsView.toggleStacks(at: typeSize) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    SettingsRowLabel(title: FindableByNumberModel.title, icon: FindableByNumberModel.icon)
                        .accessibilityHidden(true)
                    Toggle(FindableByNumberModel.title, isOn: isOn).labelsHidden()
                }
            } else {
                Toggle(isOn: isOn) {
                    SettingsRowLabel(title: FindableByNumberModel.title, icon: FindableByNumberModel.icon)
                }
            }
        }
        .tint(Theme.accent)
        .disabled(model.saving)
    }
}

/// RootView: sends a choice that is still waiting when Lore opens, comes forward or is back online.
struct FindableByNumberHost: ViewModifier {
    var saver: FindableByNumberSaver? = nil
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task { await retry() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await retry() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: ConnectionWatch.cameBack)) { _ in
                Task { await retry() }
            }
    }

    private func retry() async { await (saver ?? .shared).retry() }
}
