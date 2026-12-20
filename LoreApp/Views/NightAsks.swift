import SwiftUI
import LoreCore

// Asks to be added to a night (the invite loop's claim rules, Noah, Dec 19). Someone who opened
// the owner's own share link and wasn't tagged can only ask, once per night. Nothing about them
// shows on the night, in anyone's takes or on the People web until the owner taps Add. The owner
// gets one quiet Activity row with Add and Ignore; Ignore is silent and the asker is never told.
// Asks expire after 7 days (`NightAskRules`). Server: supabase/migrations/20261219200000_night_asks.sql.

// MARK: - The service

protocol NightAskService {
    func myAsks() async throws -> [NightAsk]
    func answer(id: String, add: Bool) async throws -> NightAskRules.AnswerResult
    func ask(shareToken: String) async throws -> NightAskRules.AskResult
}

struct LiveNightAskService: NightAskService {
    func myAsks() async throws -> [NightAsk] { try await SupabaseAPI.shared.fetchMyNightAsks() }
    func answer(id: String, add: Bool) async throws -> NightAskRules.AnswerResult {
        try await SupabaseAPI.shared.answerNightAsk(id: id, add: add)
    }
    func ask(shareToken: String) async throws -> NightAskRules.AskResult {
        try await SupabaseAPI.shared.askToJoinNight(shareToken: shareToken)
    }
}

/// Answers from memory and records what it was asked (tests and screenshots, no network).
final class FakeNightAskService: NightAskService {
    var asks: [NightAsk]
    var askResult: NightAskRules.AskResult = .asked
    var answerResult: NightAskRules.AnswerResult?
    var fails = false
    private(set) var answers: [(id: String, add: Bool)] = []
    private(set) var askedTokens: [String] = []

    init(asks: [NightAsk] = []) { self.asks = asks }

    func myAsks() async throws -> [NightAsk] {
        if fails { throw OverlapServiceError.missingFunction }
        return asks
    }

    func answer(id: String, add: Bool) async throws -> NightAskRules.AnswerResult {
        if fails { throw OverlapServiceError.failed("offline") }
        answers.append((id, add))
        asks.removeAll { $0.id == id }
        return answerResult ?? (add ? .added : .ignored)
    }

    func ask(shareToken: String) async throws -> NightAskRules.AskResult {
        if fails { throw OverlapServiceError.failed("offline") }
        askedTokens.append(shareToken)
        return askResult
    }
}

// MARK: - The owner's Activity rows

@MainActor
final class NightAsksModel: ObservableObject {
    @Published private(set) var asks: [NightAsk] = []
    @Published private(set) var busy: Set<String> = []
    /// After Add: "Jules is on WV Holiday Bar Crawl." Nothing after Ignore.
    @Published private(set) var note: String?
    @Published private(set) var failure: String?
    private let service: NightAskService
    private let now: () -> Date

    init(service: NightAskService = LiveNightAskService(), preloaded: [NightAsk] = [],
         now: @escaping () -> Date = Date.init) {
        self.service = service
        self.now = now
        asks = NightAskRules.inbox(preloaded, now: now())
    }

    /// The asks, fresh. A failed load (offline, or before the migration) keeps what's shown.
    func load(blockedIds: Set<String> = SupabaseAPI.shared.blockedIds) async {
        guard let fresh = try? await service.myAsks() else { return }
        asks = NightAskRules.inbox(fresh, now: now(), blockedIds: blockedIds)
    }

    func answer(_ ask: NightAsk, add: Bool) async {
        guard !busy.contains(ask.id) else { return }
        busy.insert(ask.id)
        failure = nil
        note = nil
        do {
            let result = try await service.answer(id: ask.id, add: add)
            asks.removeAll { $0.id == ask.id }
            if add, result == .added { note = NightAskRules.addedLine(ask) }
        } catch {
            failure = "Couldn't answer that. Try again."
        }
        busy.remove(ask.id)
    }
}

struct NightAsksSection: View {
    @StateObject private var model: NightAsksModel
    var loads = true
    var now: () -> Date = Date.init

    /// The live section: its model is made on the main actor, in this initializer's body (a
    /// default argument would be made off it).
    @MainActor
    init(loads: Bool = true, now: @escaping () -> Date = Date.init) {
        self.init(model: NightAsksModel(), loads: loads, now: now)
    }

    /// Tests and screenshots pass their own model.
    @MainActor
    init(model: @autoclosure @escaping () -> NightAsksModel, loads: Bool = true,
         now: @escaping () -> Date = Date.init) {
        _model = StateObject(wrappedValue: model())
        self.loads = loads
        self.now = now
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.asks) { ask in
                NightAskRow(ask: ask, detail: NightAskRules.activityDetail(ask, now: now()),
                            busy: model.busy.contains(ask.id),
                            onAdd: { Task { await model.answer(ask, add: true) } },
                            onIgnore: { Task { await model.answer(ask, add: false) } })
            }
            if let note = model.note {
                Text(note).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceSM)
            }
            if let failure = model.failure {
                Text(failure).font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceSM)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, model.asks.isEmpty && model.note == nil ? 0 : 14)
        .task { if loads { await model.load() } }
    }
}

/// "Jules asked to be added to WV Holiday Bar Crawl" · "from your story · 2h", with Add and Ignore.
struct NightAskRow: View {
    let ask: NightAsk
    let detail: String
    var busy = false
    let onAdd: () -> Void
    let onIgnore: () -> Void
    @ScaledMetric(relativeTo: .body) private var avatar: CGFloat = 38

    var body: some View {
        let parts = NightAskRules.activityParts(ask)
        HStack(alignment: .top, spacing: Theme.spaceMD) {
            AvatarView(url: ask.askerAvatarURL, initial: String(ask.askerName.prefix(1)).uppercased(),
                       size: min(avatar, 64))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                VStack(alignment: .leading, spacing: 2) {
                    (Text(parts.name).fontWeight(.semibold).foregroundColor(Theme.text)
                     + Text(parts.middle).foregroundColor(Theme.textSecondary)
                     + Text(parts.title).fontWeight(.semibold).foregroundColor(Theme.text))
                        .font(Theme.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(Theme.caption.monospaced()).foregroundColor(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: Theme.spaceSM) {
                    WhoPillButton(title: "Add", filled: true, selected: false, busy: busy,
                                  label: "Add \(ask.askerName) to \(parts.title)", action: onAdd)
                        .accessibilityIdentifier("ask.add")
                    WhoPillButton(title: "Ignore", filled: false, selected: false,
                                  label: "Ignore", action: onIgnore)
                        .disabled(busy)
                        .accessibilityIdentifier("ask.ignore")
                }
            }
        }
        .padding(.vertical, Theme.spaceMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }
}

// MARK: - The asker's side, on the night a share link opened

/// "Were you here?" · "Ask Noah to add you", then "Asked Noah." Only for someone who opened the
/// owner's share link and isn't on the night.
struct NightAskCard: View {
    let ownerName: String?
    let state: NightAskRules.ViewerState
    var busy = false
    var failure: String? = nil
    let onAsk: () -> Void

    var body: some View {
        switch state {
        case .canAsk:
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Text(NightAskRules.askHeading).font(Theme.title).foregroundColor(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Text(NightAskRules.askNote(owner: ownerName)).font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let failure {
                    Text(failure).font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PrimaryButton(title: NightAskRules.askTitle(owner: ownerName), busy: busy, action: onAsk)
                    .disabled(busy)
                    .accessibilityIdentifier("night.ask")
            }
        case .asked:
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Label(NightAskRules.askedTitle(owner: ownerName), systemImage: "checkmark")
                    .font(Theme.title).foregroundColor(Theme.text)
                Text(NightAskRules.askedNote(owner: ownerName)).font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        case .nothing, .owner, .onNight:
            EmptyView()
        }
    }
}

#if DEBUG
// MARK: - Screenshots (`invite-activity-ask`, `invite-night-ask`, `invite-night-asked`, `-dark`)

enum NightAskShots {
    static let screens = ["invite-activity-ask", "invite-activity-ask-dark", "invite-night-ask", "invite-night-asked"]
    static let now = Date(timeIntervalSince1970: 1_797_000_000)
    static let jules = NightAsk(id: "0de00000-0000-4000-8000-0000000000c1", nightId: "0de00000-0000-4000-8000-0000000000b1",
                                nightTitle: "WV Holiday Bar Crawl", askerId: "0de00000-0000-4000-8000-0000000000c3",
                                askerUsername: "jules", askerDisplayName: "Jules Mercer", via: .story,
                                createdAt: now.addingTimeInterval(-2 * 3600))
}

struct NightAskShotScreen: View {
    let name: String

    var body: some View {
        Group {
            if name.hasPrefix("invite-activity-ask") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Activity").font(Theme.display).foregroundColor(Theme.text)
                            .padding(.horizontal, 24).padding(.top, 16)
                        NightAsksSection(model: NightAsksModel(service: FakeNightAskService(), preloaded: [NightAskShots.jules],
                                                               now: { NightAskShots.now }),
                                         loads: false, now: { NightAskShots.now })
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.spaceXL) {
                        Text("WV Holiday Bar Crawl").font(Theme.display).foregroundColor(Theme.text)
                        NightAskCard(ownerName: "Noah", state: name == "invite-night-asked" ? .asked : .canAsk, onAsk: {})
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
    }
}
#endif
