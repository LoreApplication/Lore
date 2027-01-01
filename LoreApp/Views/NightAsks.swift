import SwiftUI
import LoreCore

// Asks to be added to a night (the invite loop's claim rules, Noah, Dec 19). Someone who opened
// the owner's own share link and wasn't tagged can only ask, once per night. Nothing about them
// shows on the night, in anyone's takes or on the People web until the owner taps Add. The owner
// gets one quiet Activity row with Add and Ignore; Ignore is silent and the asker is never told.
// Asks expire after 7 days (`NightAskRules`). Server: supabase/migrations/20261219200100_night_asks.sql.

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
    /// Answered here. A list asked for before the answer landed still has them.
    private var answered: Set<String> = []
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
        let now = now()
        let open = fresh.filter { !answered.contains($0.id) }
        arriveCalmly { asks = NightAskRules.inbox(open, now: now, blockedIds: blockedIds) }
    }

    func answer(_ ask: NightAsk, add: Bool) async {
        guard !busy.contains(ask.id) else { return }
        busy.insert(ask.id)
        failure = nil
        note = nil
        do {
            let result = try await service.answer(id: ask.id, add: add)
            answered.insert(ask.id)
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
    @ObservedObject private var blocks = BlockList.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var loads = true
    var now: () -> Date = Date.init
    /// Goes up on a pull to refresh, to load again.
    var reloads = 0

    /// The live section: its model is made on the main actor, in this initializer's body (a
    /// default argument would be made off it).
    @MainActor
    init(loads: Bool = true, reloads: Int = 0, now: @escaping () -> Date = Date.init) {
        self.init(model: NightAsksModel(), loads: loads, now: now)
        self.reloads = reloads
    }

    /// Tests and screenshots pass their own model.
    @MainActor
    init(model: @autoclosure @escaping () -> NightAsksModel, loads: Bool = true,
         now: @escaping () -> Date = Date.init) {
        _model = StateObject(wrappedValue: model())
        self.loads = loads
        self.now = now
    }

    /// Without anyone you've blocked, at once.
    static func shown(_ asks: [NightAsk], blocked: Set<String>) -> [NightAsk] {
        asks.filter { !blocked.contains($0.askerId.lowercased()) }
    }

    var body: some View {
        let asks = Self.shown(model.asks, blocked: blocks.ids)
        VStack(alignment: .leading, spacing: 0) {
            if !asks.isEmpty {
                // .acl: the rows on one card, 28 pt round, hairlines between them.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(asks.enumerated()), id: \.element.id) { i, ask in
                        if i > 0 { Rectangle().fill(Facelift.Colors.line).frame(height: 1) }
                        NightAskRow(ask: ask, detail: NightAskRules.activityDetail(ask, now: now()),
                                    busy: model.busy.contains(ask.id),
                                    onAdd: {
                                        FaceliftHaptics.answer()
                                        Task { await model.answer(ask, add: true) }
                                    },
                                    onIgnore: {
                                        FaceliftHaptics.answer(adds: false)
                                        Task { await model.answer(ask, add: false) }
                                    })
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Facelift.Colors.card))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
            }
            if let note = model.note {
                Text(note).font(Facelift.Fonts.mono(11.5, relativeTo: .caption)).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Facelift.Space.sm).padding(.horizontal, 14)
            }
            if let failure = model.failure {
                Text(failure).font(Facelift.Fonts.mono(11.5, relativeTo: .caption)).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Facelift.Space.sm).padding(.horizontal, 14)
            }
        }
        .padding(.horizontal, Facelift.Space.pageEdge)
        .padding(.top, asks.isEmpty && model.note == nil && model.failure == nil ? 0 : 18)
        .animation(Facelift.Motion.resolved(Facelift.Motion.settle, reduceMotion: reduceMotion), value: asks.map(\.id))
        .task(id: reloads) { if loads { await model.load() } }
    }
}

/// .acr: "**Jules** asked to be added to **WV Holiday Bar Crawl**" · "from your story · 2h", and
/// Add (text-coloured) and Ignore (the fill) under the words.
struct NightAskRow: View {
    let ask: NightAsk
    let detail: String
    var busy = false
    let onAdd: () -> Void
    let onIgnore: () -> Void
    @ScaledMetric(relativeTo: .body) private var face: CGFloat = 40

    var body: some View {
        let parts = NightAskRules.activityParts(ask)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                MatteFace(id: ask.askerId, name: ask.askerName, photoURL: ask.askerAvatarURL.flatMap(URL.init(string:)),
                          size: min(face, 60))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    (Text(parts.name).fontWeight(.semibold).foregroundColor(Facelift.Colors.text)
                     + Text(parts.middle)
                     + Text(parts.title).fontWeight(.semibold).foregroundColor(Facelift.Colors.text))
                        .font(.system(size: 15)).lineSpacing(1)
                        .foregroundColor(Facelift.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(Facelift.Fonts.mono(11.5, relativeTo: .caption)).foregroundColor(Facelift.Colors.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            ChipFlow(spacing: 8) {
                WhoAddButton(title: "Add", done: false, busy: busy, minWidth: 88,
                             label: "Add \(ask.askerName) to \(parts.title)", action: onAdd)
                    .accessibilityIdentifier("ask.add")
                WhoAddButton(title: "Ignore", done: false, quiet: true, minWidth: 88,
                             label: "Ignore \(ask.askerName)'s request", action: onIgnore)
                    .disabled(busy)
                    .accessibilityIdentifier("ask.ignore")
            }
            .padding(.leading, min(face, 60) + 12)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - The asker's side, on the night a share link opened

/// 15-clip-shared and 22/23 (the ask, then asked), in the app: the owner's face, "Were you
/// here?" and "noah shared this night", then the gradient "I was there", which asks Noah; after it,
/// "Asked Noah." Only for someone who opened the owner's share link and isn't on the night.
struct NightAskCard: View {
    let ownerName: String?
    var ownerId: String? = nil
    let state: NightAskRules.ViewerState
    var busy = false
    var failure: String? = nil
    let onAsk: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false

    var body: some View {
        switch state {
        case .canAsk:
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    MatteFace(id: ownerId, name: ownerName ?? "Lore", size: 44).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(NightAskRules.askHeading).font(WhoFont.upright(23, relativeTo: .title2))
                            .tracking(-0.35).foregroundColor(Facelift.Colors.text)
                            .accessibilityAddTraits(.isHeader)
                        Text(NightAskRules.sharedLine(owner: ownerName)).font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                            .foregroundColor(Facelift.Colors.textSecondary)
                    }
                }
                Text(NightAskRules.askNote(owner: ownerName)).font(Facelift.Fonts.mono(12, relativeTo: .caption))
                    .foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let failure {
                    Text(failure).font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(Facelift.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(action: onAsk) {
                    HStack(spacing: 8) {
                        if busy { ProgressView().progressViewStyle(RouteProgressStyle(inTint: true)).tint(Facelift.Colors.ink) }
                        Text(NightAskRules.askButton(owner: ownerName))
                    }
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(Facelift.Colors.ink)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Capsule().fill(Facelift.Gradients.pastel).faceliftGrain().clipShape(Capsule()))
                    .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .clear],
                                                                   startPoint: .top, endPoint: .center), lineWidth: 1))
                    .shadow(color: Color(red: 0xF9 / 255, green: 0xA8 / 255, blue: 0xC9 / 255).opacity(0.22), radius: 15, y: 10)
                    .contentShape(Capsule())
                }
                .buttonStyle(WhoPressStyle(scale: 0.97))
                .disabled(busy)
                .accessibilityHint(NightAskRules.askTitle(owner: ownerName))
                .accessibilityIdentifier("night.ask")
            }
        case .asked:
            VStack(alignment: .leading, spacing: 8) {
                Text(NightAskRules.askedTitle(owner: ownerName)).font(WhoFont.upright(36, relativeTo: .largeTitle))
                    .tracking(-0.72).foregroundColor(Facelift.Colors.text)
                    .accessibilityAddTraits(.isHeader)
                Text(NightAskRules.askedNote(owner: ownerName)).font(.system(size: 15.5)).lineSpacing(3)
                    .foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .opacity(landed || reduceMotion ? 1 : 0)
            .offset(y: landed || reduceMotion ? 0 : 16)
            .onAppear {
                FaceliftHaptics.play(.saved)
                withAnimation(Facelift.Motion.resolved(Facelift.Motion.settle, reduceMotion: reduceMotion)) { landed = true }
            }
            .accessibilityElement(children: .combine)
        case .nothing, .owner, .onNight:
            EmptyView()
        }
    }
}

// MARK: - "I was there" on a friend's night you're not on

/// The same ask from the night's own page. Only a night the server says you may ask about shows it
/// (`night_ask_openings`), so a night that's private, or whose owner doesn't know you, shows nothing.
struct WasThereAsk: View {
    let nightId: String
    let owner: String?
    var askable: (String) async throws -> Bool = { id in
        try await SupabaseAPI.shared.fetchAskableNights([id]).contains(id.lowercased())
    }
    var ask: (String) async throws -> NightAskRules.AskResult = { try await SupabaseAPI.shared.askOnFriendsNight($0) }
    @State private var offered = false
    @State private var busy = false
    /// What it says in the button's place, once asked.
    @State private var settled: String?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            if let settled {
                Text(settled).ln(16, .semibold).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
            } else if offered {
                LNButton(title: NightAskRules.askButton(owner: owner), disabled: busy, glow: false) { Task { await tapped() } }
                    .accessibilityHint(NightAskRules.askTitle(owner: owner))
                    .accessibilityIdentifier("night.wasThere")
                Text(failure ?? NightAskRules.askNote(owner: owner)).ln(14).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .failureHaptic(failure)
        .task(id: nightId) {
            guard settled == nil else { return }
            let canAsk = (try? await askable(nightId)) ?? false
            arriveCalmly { offered = canAsk }
        }
    }

    @MainActor
    private func tapped() async {
        guard !busy else { return }
        FaceliftHaptics.answer()
        busy = true
        failure = nil
        defer { busy = false }
        do {
            let answer = try await ask(nightId)
            arriveCalmly { settled = NightAskRules.askedLine(answer, owner: owner) }
            // Activity's own question about this night has its answer.
            ActivityPromptsModel.shared.answeredOnRoute(friendNights: [nightId])
        } catch {
            failure = ActivityPromptCopy.askFailed
        }
    }
}

#if DEBUG
// MARK: - Screenshots (`invite-activity-ask`, `invite-night-ask`, `invite-night-asked`, `-dark`)

enum NightAskShots {
    static let screens = ["invite-activity-ask", "invite-activity-ask-light", "invite-night-ask", "invite-night-asked",
                          "invite-night-ask-light"]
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
                        Text("Activity").font(WhoFont.upright(32, relativeTo: .largeTitle)).foregroundColor(Facelift.Colors.text)
                            .padding(.horizontal, 22).padding(.top, 60)
                        NightAsksSection(model: NightAsksModel(service: FakeNightAskService(), preloaded: [NightAskShots.jules],
                                                               now: { NightAskShots.now }),
                                         loads: false, now: { NightAskShots.now })
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        Text("WV Holiday Bar Crawl").font(Facelift.Fonts.serif(31, relativeTo: .largeTitle))
                            .foregroundColor(Facelift.Colors.text)
                        NightAskCard(ownerName: "Noah", ownerId: "0de00000-0000-4000-8000-0000000000a1",
                                     state: name == "invite-night-asked" ? .asked : .canAsk, onAsk: {})
                    }
                    .padding(.horizontal, 22).padding(.top, 60)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background(Facelift.Colors.background.ignoresSafeArea())
        .preferredColorScheme(name.hasSuffix("-light") ? .light : .dark)
    }
}
#endif
