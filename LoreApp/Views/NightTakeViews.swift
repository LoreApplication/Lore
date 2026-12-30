import SwiftUI
import LoreCore

// Takes on a night (NightTakes.swift in LoreCore has the rules): at the top of a friend's night, one
// tap on Loved, Fine or Meh is your take; under it, the takes the others added. On your own night,
// just theirs. The same take the App Clip makes, so one made from a link shows here.

// MARK: - The server

/// What the server can say about a night's takes.
enum NightTakesAnswer: Equatable {
    /// `night_takes`: everyone's, as the person looking may see them.
    case everyone([NightTake])
    /// That function isn't on the server yet: your own only.
    case mineOnly(NightTake?)
    /// No takes on this server at all: nothing shows.
    case unavailable
}

/// The two calls, as closures so tests and screenshots run offline.
struct NightTakesService {
    var load: (_ nightId: String) async throws -> NightTakesAnswer
    var add: (_ nightId: String, _ gut: ClipGut, _ favoriteStop: String?) async throws -> ClipTakeResult

    static let live = NightTakesService(
        load: { try await SupabaseAPI.shared.fetchNightTakes(nightId: $0) },
        add: { try await SupabaseAPI.shared.addNightTake(nightId: $0, gut: $1, favoriteStop: $2) })
}

@MainActor
final class NightTakesModel: ObservableObject {
    @Published private(set) var mine: NightTake?
    @Published private(set) var others: [NightTake] = []
    /// The server has answered and can take one, so the buttons show.
    @Published private(set) var canAdd = false
    /// It has answered at all.
    @Published private(set) var isKnown = false
    /// The server has your take: not while one is on its way.
    @Published private(set) var isIn = false
    /// It had it when the page opened.
    @Published private(set) var cameWithMine = false
    /// Friends can see takes, so the line under the buttons says what they see.
    @Published private(set) var isShared = false
    @Published private(set) var busy = false
    @Published private(set) var problem: String?

    private let nightId: String
    private let service: NightTakesService
    private let meId: () -> String?
    private let blockedIds: () -> Set<String>

    init(nightId: String, service: NightTakesService = .live,
         meId: @escaping () -> String? = { SupabaseAPI.shared.userId },
         blockedIds: @escaping () -> Set<String> = { SupabaseAPI.shared.blockedIds }) {
        self.nightId = nightId
        self.service = service
        self.meId = meId
        self.blockedIds = blockedIds
    }

    /// A read that fails leaves what is shown.
    func load() async {
        guard !busy, let answer = try? await service.load(nightId), !busy else { return }
        // Under the top of a page that's already on screen.
        arriveCalmly { show(answer) }
    }

    private func show(_ answer: NightTakesAnswer) {
        switch answer {
        case .everyone(let takes):
            let me = meId()?.lowercased()
            mine = takes.first { $0.userId == me }
            others = NightTakes.others(takes, meId: me, blockedIds: blockedIds())
            isShared = true
            canAdd = true
        case .mineOnly(let take):
            mine = take
            canAdd = true
        case .unavailable:
            canAdd = false
        }
        if !isKnown { cameWithMine = mine != nil }
        isIn = mine != nil
        isKnown = true
    }

    /// One tap: it shows at once, and goes back if the server didn't take it. Tapping another word
    /// changes it. A favorite stop picked in the App Clip stays.
    func add(_ gut: ClipGut) async {
        guard canAdd, !busy, let me = meId(), mine?.gut != gut else { return }
        let before = mine
        FaceliftHaptics.answer()
        busy = true
        problem = nil
        mine = NightTake(userId: me, name: before?.name ?? "", gut: gut, favoriteStop: before?.favoriteStop)
        defer { busy = false }
        do {
            guard try await service.add(nightId, gut, before?.favoriteStop).isOnNight else {
                mine = before
                problem = NightTakes.refused
                return
            }
            isIn = true
        } catch let error as SupabaseAPI.Err where error.isMissingFunction {
            mine = before
            canAdd = false
        } catch {
            mine = before
            problem = NightTakes.failed
        }
    }
}

// MARK: - On the night

/// Your take (when you're on the night) and the others', which wait for yours (`NightTakes.areOpen`).
/// Takes no room until there is something to show, so its padding is inside.
struct NightTakesPanel: View {
    let role: NightTakes.Role
    /// You ranked this night as your own already: nothing more is asked.
    var hasRanked = false
    var topPadding: CGFloat = 0
    /// Your take just went in.
    var onTake: () -> Void = {}
    /// Whether the others' takes show, for what else on the page is made from them.
    var onOpen: (Bool) -> Void = { _ in }
    @StateObject private var model: NightTakesModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(nightId: String, role: NightTakes.Role, hasRanked: Bool = false, topPadding: CGFloat = 0,
         service: NightTakesService = .live, meId: @escaping () -> String? = { SupabaseAPI.shared.userId },
         onTake: @escaping () -> Void = {}, onOpen: @escaping (Bool) -> Void = { _ in }) {
        self.role = role
        self.hasRanked = hasRanked
        self.topPadding = topPadding
        self.onTake = onTake
        self.onOpen = onOpen
        _model = StateObject(wrappedValue: NightTakesModel(nightId: nightId, service: service, meId: meId))
    }

    private var asksMine: Bool { role == .onNight && model.canAdd && (!hasRanked || model.mine != nil) }

    private var isOpen: Bool {
        NightTakes.areOpen(role: role, given: hasRanked || model.isIn, canAdd: model.isKnown ? model.canAdd : nil)
    }

    var body: some View {
        let isOpen = isOpen
        let theirs = isOpen && !model.others.isEmpty
        // Theirs lead, unless they've just appeared: the buttons never move from under your finger.
        let theirsFirst = hasRanked || model.cameWithMine || !asksMine
        VStack(spacing: 0) {
            if asksMine || theirs {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    if theirs, theirsFirst { others }
                    if asksMine { mine }
                    if theirs, !theirsFirst { others.transition(.opacity) }
                }
                .padding(Theme.spaceLG)
                .frame(maxWidth: .infinity, alignment: .leading)
                .faceliftCard(radius: 24)
                .padding(.top, topPadding)
                .transition(.opacity)
            }
        }
        .animation(MotionEnv.still || reduceMotion ? nil : .easeOut(duration: 0.25), value: model.mine)
        .animation(MotionEnv.still || reduceMotion ? nil : .easeOut(duration: 0.25), value: model.others)
        .animation(MotionEnv.still || reduceMotion ? nil : .easeInOut(duration: 0.6), value: isOpen)
        .onChange(of: isOpen, initial: true) { _, open in onOpen(open) }
        .task { if role != .none { await model.load() } }
        .failureHaptic(model.problem)
    }

    @ViewBuilder private var mine: some View {
        Text(model.mine == nil ? NightTakes.ask : NightTakes.mineTitle)
            .font(Theme.title).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        // Who is waiting, and nothing of what they said.
        if !isOpen, let line = NightTakes.waiting(model.others.map(\.name)) {
            Text(line)
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("takes.waiting")
        }
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Theme.spaceSM)) : AnyLayout(HStackLayout(spacing: Theme.spaceSM))
        row {
            ForEach(ClipGut.allCases, id: \.self) { gut in button(gut) }
        }
        Text(model.problem ?? (model.isShared ? NightTakes.sharedNote : NightTakes.ownNote))
            .font(Theme.caption).foregroundColor(model.problem == nil ? Theme.textSecondary : Theme.accent)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func button(_ gut: ClipGut) -> some View {
        let on = model.mine?.gut == gut
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button {
            Task {
                await model.add(gut)
                if model.mine?.gut == gut { onTake() }
            }
        } label: {
            Text(gut.title)
                .font(Facelift.Fonts.serif(20, relativeTo: .title3, semibold: false))
                .foregroundColor(on ? Facelift.Colors.ink : Facelift.Colors.text)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(FaceliftAccentGround(shape: shape, on: on))
                .contentShape(shape)
        }
        .buttonStyle(WhoPressStyle(scale: 0.96))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("take.\(gut.rawValue)")
    }

    private var others: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) { othersRows }
    }

    @ViewBuilder private var othersRows: some View {
        FieldLabel(label: NightTakes.othersTitle)
        ForEach(model.others) { take in
            HStack(spacing: Theme.spaceMD) {
                MatteFace(id: take.userId, name: take.name, photoURL: take.avatarURL.flatMap(URL.init(string:)), size: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(take.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(take.line).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - The night's favorite

/// "Everyone's favorite: Smalls", over the night's map (`NightFavorite`). Nothing is asked for it, and
/// it takes no room when there's nothing to say.
struct NightFavoriteLine: View {
    let favorite: NightFavorite?

    var body: some View {
        if let favorite {
            text(favorite)
                .font(Facelift.Fonts.serif(20, relativeTo: .title3))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(favorite.line)
                .accessibilityIdentifier("night.favorite")
                .transition(.opacity)
        }
    }

    private func text(_ favorite: NightFavorite) -> Text {
        let parts = favorite.parts
        var out = Text(parts.lead + " ").foregroundColor(Theme.text)
        for (i, stop) in parts.stops.enumerated() {
            if i > 0 { out = out + Text(" and ").foregroundColor(Theme.text) }
            out = out + Text(stop).foregroundStyle(Facelift.Gradients.text)
        }
        return out
    }
}

/// The favorite on a friend's night: only for the people on it.
struct NightFavoriteSection: View {
    let nightId: String
    let role: NightTakes.Role
    /// The night's "with" line, for whether everyone on it is on Lore.
    let withText: String?
    @State private var favorite: NightFavorite?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            NightFavoriteLine(favorite: favorite).padding(.top, favorite == nil ? 0 : Theme.spaceXL)
        }
        .task(id: nightId) {
            guard role != .none else { return }
            let found = await SupabaseAPI.shared.fetchNightFavorite(nightId: nightId, withText: withText)
            guard !Task.isCancelled else { return }
            withAnimation(MotionEnv.still || reduceMotion ? nil : .easeOut(duration: 0.25)) { favorite = found }
        }
    }
}

// MARK: - Screenshots

#if DEBUG
/// `night-take`: a friend's night asking for yours, theirs waiting. `night-take-in`: theirs, then yours.
/// `night-takes-own`: your own night with theirs. `-dark` for dark. Made-up data, no network.
struct NightTakeShotScreen: View {
    static let screens: Set<String> = ["night-take", "night-take-dark", "night-take-in", "night-take-in-dark",
                                       "night-takes-own", "night-takes-own-dark"]
    let name: String

    static let me = "0de00000-0000-4000-8000-0000000000c1"

    static func service(mine: ClipGut?) -> NightTakesService {
        var takes = [NightTake(userId: "0de00000-0000-4000-8000-0000000000a2", name: "Ben", gut: .loved, favoriteStop: "Smalls"),
                     NightTake(userId: "0de00000-0000-4000-8000-0000000000a3", name: "Jake", gut: nil)]
        if let mine { takes.append(NightTake(userId: me, name: "Sam", gut: mine)) }
        let all = takes
        return NightTakesService(load: { _ in .everyone(all) }, add: { _, _, _ in .onNight })
    }

    var body: some View {
        let own = name.hasPrefix("night-takes-own")
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("WV Holiday Bar Crawl").font(Theme.display).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                NightTakesPanel(nightId: AddedNightShots.demo.nightId, role: own ? .owner : .onNight,
                                topPadding: Theme.spaceLG,
                                service: Self.service(mine: name.hasPrefix("night-take-in") ? .loved : nil),
                                meId: { Self.me })
            }
            .padding(Theme.spaceXL)
        }
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
    }
}
#endif
