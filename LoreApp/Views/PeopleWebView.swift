import SwiftUI
import UIKit
import LoreCore

// Profile v2's People tab: the layered web (PeopleWeb.swift and PeopleWebPicks.swift in
// LoreCore), drawn as the people-web v3 and people-core mockups draw it (Dec 19), in the facelift
// (#350: `Facelift` colours, Gelasio, DM Mono, matte faces), with Ben and Noah's picks.
//
// - The web is 377 pt wide on a 393 pt phone, 8 pt from each edge. Each ring is a soft band of
//   the pastel gradient with a hairline down its middle; its name ("5+ nights") sits on the band
//   as near the top as it's clear, and fades while a face passes over it. A pastel glow breathes
//   behind you in the middle (58 pt, a gradient ring), and a few points of light turn slowly.
// - Your closest ~15 are on it, "More" for the rest (never how many). The rings turn slowly, all
//   clockwise, on every web; Reduce Motion, VoiceOver and Low Power Mode keep it still, and it
//   stops while a card is open. Faces bob a little as they turn.
// - Faces are matte tones with grain and a ring in the page colour, or their profile photo, or a
//   photo from your latest night together (with their initial on a chip). Private accounts are
//   greyed with a lock, someone not on Lore is a dashed circle with "Invite" in the gradient.
// - Names keep clear of faces and each other. On your own web the count sits beside the name in
//   DM Mono from 2 nights ("Ben 12"). One-night people fade as you log more (never you, on
//   someone else's web).
// - A tap on a face opens a big card over the page: the photo of your latest night together, the
//   face, name and count, See nights (the gradient pill) and View full profile. A tap off it, or
//   ✕, puts it away.

enum PeopleViewMode: Equatable {
    case web, list
}

// MARK: - Density from algo_params

/// The web's density (`algo_params.people_web_*`), read once a launch. `standard` until then,
/// offline, or before the rows exist.
@MainActor
final class PeopleWebDensityStore: ObservableObject {
    static let shared = PeopleWebDensityStore()
    @Published private(set) var density = PeopleWebDensity.standard
    private var loaded = false

    func load() async {
        guard !loaded else { return }
        loaded = true
        density = await SupabaseAPI.shared.fetchPeopleWebDensity()
    }
}

// MARK: - Sizes from the mockups

/// The mockups' numbers for the web, at their 393 pt phone.
enum PeopleWebStyle {
    /// The web's width on the mockup's phone, and its gap to the screen's edge.
    static let drawnSide: CGFloat = 377
    static let edge: CGFloat = 8
    /// The middle: 58 at the reference width (PeopleWeb's 54, grown so "you" leads).
    static let centerDiameter: Double = 58
    /// Each ring's band width, inner to outer, and how strong it is in dark and light.
    static let bandWidths: [Double] = [30, 26, 24]
    static let bandOpacityDark: [Double] = [0.16, 0.11, 0.08]
    static let bandOpacityLight: [Double] = [0.32, 0.24, 0.17]
    static let hairOpacityDark = 0.35
    static let hairOpacityLight = 0.6
    /// The page's left edge for the words above the web.
    static let textEdge: CGFloat = 24
}

// MARK: - The tab

/// The People tab's line, toggle, web or list, and the card. Used by your profile and a friend's.
struct PeopleTabView<ListContent: View>: View {
    let isOwn: Bool
    let owner: CircleOwner
    let people: [PeopleRow]
    var privateCount: Int = 0
    var initialMode: PeopleViewMode? = nil
    var initialSelection: String? = nil
    /// Nights each person was on that you can open (by lowercased account id): the photo on a
    /// face without a profile photo, and on the card.
    var faceNights: [String: [PeopleNightPhoto]] = [:]
    /// How many nights the web's owner has logged: one-night people fade as this grows.
    var loggedNights: Int = 0
    /// Screenshot screens: the web stays where it starts.
    var freezesOrbit = false
    /// Your own web: the latest shared night's title for a card, when the row hasn't one.
    var loadLastNightTitle: ((PeopleRow) async -> String?)? = nil
    /// Your own web with nobody on it: "Your people show up here" and "Log a night" under it.
    var onLogNight: (() -> Void)? = nil
    /// Your own profile, as the web tiers mockup draws it (PeopleWebTiers.swift): "Your people"
    /// with the List button, the web at its tier, and one line under it. Nil: the web as before.
    var tier: WebTier? = nil
    /// "View full profile": their profile, or yours for "You".
    let onOpen: (PeopleRow) -> Void
    let onSeeNights: (PeopleRow) -> Void
    let onInvite: (PeopleRow) -> Void
    @ViewBuilder let list: () -> ListContent

    @State private var mode: PeopleViewMode?
    @State private var selected: String?
    /// What a card's button does, once the card has gone (a sheet can't open under it).
    @State private var afterCard: (() -> Void)?
    @State private var startedSelection = false
    @State private var clock = PeopleOrbitClock()
    @State private var onScreen = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var memory = PeopleWebFrameMemory()
    /// The web's drawn width, for the key under it (which rings' names didn't fit on it).
    @State private var webWidth: Double = Double(PeopleWebStyle.drawnSide)
    @ObservedObject private var densityStore = PeopleWebDensityStore.shared
    @ObservedObject private var tierStore = WebTierStore.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static var privateBubbleId: String { PeopleWebLabels.privateCaptionId }

    private var shownMode: PeopleViewMode {
        mode ?? initialMode ?? ((typeSize.isAccessibilitySize || voiceOver) ? .list : .web)
    }

    private var density: PeopleWebDensity { densityStore.density }

    /// The web can turn: not with Reduce Motion, VoiceOver or Low Power Mode, not on screenshots.
    private var orbits: Bool {
        !freezesOrbit && PeopleWebOrbit.isTurning(reduceMotion: reduceMotion, lowPower: lowPower,
                                                  voiceOver: voiceOver, cardOpen: false)
    }

    /// It is turning now: on screen, as the web, with no card open.
    private var running: Bool { orbits && onScreen && shownMode == .web && selected == nil }

    var body: some View {
        Group {
            if let tier {
                tieredBody(PeopleWeb.ownTier(tier, people: people))
            } else if !isOwn {
                // Someone else's grows with their people as yours does.
                tieredBody(friendTier)
            } else {
                plainBody
            }
        }
        .onAppear {
            guard !startedSelection else { return }
            startedSelection = true
            if let initialSelection {
                // After the first layout pass, so the card has a page to sit over.
                DispatchQueue.main.async { select(initialSelection) }
            }
        }
        .task { await densityStore.load() }
        .onChange(of: running, initial: true) { _, now in clock.set(running: now) }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .fullScreenCover(isPresented: Binding(get: { selected != nil }, set: { if !$0 { select(nil) } }),
                         onDismiss: {
                             let action = afterCard
                             afterCard = nil
                             action?()
                         }) {
            cardOverlay
        }
    }

    /// The web tiers look: "Your people" with the small List button, the web at its tier (on a card
    /// for a table), and one line under it. It opens on the web every time; on the list at the
    /// accessibility text sizes and with VoiceOver, where names on a turning web can't be read.
    private func tieredBody(_ tier: WebTier) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            WebSectionHeading(title: PeopleListCopy.heading(isOwn: isOwn, firstName: owner.firstName),
                              action: (title: PeopleWebCopy.switchTitle(showsList: shownMode == .list),
                                       symbol: shownMode == .list ? "circle.dotted.circle" : "list.bullet",
                                       hint: PeopleWebCopy.switchHint(showsList: shownMode == .list), run: {
                                  FaceliftHaptics.selection()
                                  withAnimation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion)) {
                                      mode = shownMode == .web ? .list : .web
                                  }
                              }), top: 6)
            switch shownMode {
            case .web:
                if tier == .table {
                    web
                        .padding(.top, 4)
                        .background(RoundedRectangle(cornerRadius: 32, style: .continuous).fill(Facelift.Colors.card))
                        .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous)
                            .stroke(Facelift.Colors.glassLine, lineWidth: 1))
                        .padding(.horizontal, 16)
                } else {
                    // Its own thin lines and small names: the star trails go quiet behind it.
                    web.padding(.horizontal, PeopleWebStyle.edge).tabSkyScrim(soft: 18).zIndex(-1)
                }
                let caption = PeopleWebCopy.tierCaption(tier, privateCount: tier == .sky ? 0 : privateCount)
                if !caption.isEmpty {
                    Text(caption)
                        .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                        .foregroundColor(Facelift.Colors.textSecondary)
                        .multilineTextAlignment(.center)
                        .tabSkyScrim()
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 24).padding(.top, 8)
                        .accessibilityHidden(true)
                }
            case .list:
                list()
                    .padding(.horizontal, 10).padding(.top, 14)
            }
        }
    }

    private var plainBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.leading, PeopleWebStyle.textEdge).padding(.trailing, 14)
            if shownMode == .list && typeSize.isAccessibilitySize {
                Text(PeopleWebCopy.largeTextNote)
                    .font(Facelift.Fonts.meta).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .tabSkyScrim()
                    .padding(.horizontal, PeopleWebStyle.textEdge).padding(.top, Facelift.Space.md)
            }
            switch shownMode {
            case .web:
                web
                    .padding(.horizontal, PeopleWebStyle.edge).tabSkyScrim(soft: 18).padding(.top, 2).zIndex(-1)
                if people.isEmpty && privateCount == 0, let onLogNight {
                    PeopleEmptyState(showsIcon: false, onLogNight: onLogNight)
                        .padding(.horizontal, Theme.pageEdge)
                }
            case .list:
                list()
                    .padding(.horizontal, 10).padding(.top, 14)
            }
        }
    }

    /// Shows or hides the card with no slide: the overlay fades itself in and out.
    private func select(_ id: String?) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { selected = id }
    }

    // MARK: Line and toggle

    /// "Closer means more nights together" in DM Mono, and the web / list toggle (`.phd`).
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Facelift.Space.md) {
                subtitle
                Spacer(minLength: 0)
                toggle
            }
            VStack(alignment: .leading, spacing: Facelift.Space.sm) {
                subtitle
                toggle
            }
        }
    }

    private var subtitle: some View {
        Text(PeopleWebCopy.subheading(isOwn: isOwn, showsList: shownMode == .list))
            .font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
            .foregroundColor(Facelift.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(PeopleListCopy.heading(isOwn: isOwn, firstName: owner.firstName) + ". "
                                + PeopleWebCopy.subheading(isOwn: isOwn, showsList: shownMode == .list))
            .accessibilityAddTraits(.isHeader)
    }

    /// Two icons in a pill (`.tog`); the one you're on is a light fill.
    private var toggle: some View {
        HStack(spacing: 0) {
            modeButton(.web, PeopleWebCopy.webTitle, symbol: "circle.dotted.circle")
            modeButton(.list, PeopleWebCopy.listTitle, symbol: "list.bullet")
        }
        .padding(3)
        .background(Capsule().fill(Facelift.Colors.fill))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PeopleWebCopy.toggleLabel)
    }

    private func modeButton(_ value: PeopleViewMode, _ title: String, symbol: String) -> some View {
        let on = shownMode == value
        return Button {
            if !on { FaceliftHaptics.selection() }
            withAnimation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion)) { mode = value }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(on ? Facelift.Colors.background : Facelift.Colors.textSecondary)
                .frame(minWidth: 52, minHeight: 38)
                .background(Capsule().fill(on ? Facelift.Colors.text : Color.clear))
                .frame(minWidth: Facelift.minTarget, minHeight: Facelift.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    // MARK: Web

    private func nights(for row: PeopleRow) -> [PeopleNightPhoto] {
        faceNights[(row.userId ?? row.id).lowercased()] ?? []
    }

    /// Your sky (and every web that isn't yours): today's web. A smaller tier: its own layout.
    private var friendTier: WebTier { PeopleWeb.friendTier(people: people, thresholds: tierStore.thresholds) }

    @ViewBuilder private var web: some View {
        if let tier = isOwn ? tier.map({ PeopleWeb.ownTier($0, people: people) }) : friendTier, tier != .sky {
            tierWeb(tier)
        } else {
            skyWeb
        }
    }

    /// The web at a smaller tier: its own height, at most 377 wide (345 on a table's card).
    private func tierWeb(_ tier: WebTier) -> some View {
        let faces = Dictionary(people.map { ($0.id, PeopleFacePhoto.face(for: $0, nights: nights(for: $0))) },
                               uniquingKeysWith: { a, _ in a })
        let labels = memory.labels(for: people, isOwn: isOwn, privateCount: 0, typeSize: typeSize)
        let pad: Double? = tier == .table ? 16 : nil
        let height = PeopleWeb.layout(people: [], tier: tier, width: 1, pad: pad).drawnHeight
        let isOrbiting = self.orbits
        let isRunning = self.running
        return Color.clear
            .frame(height: CGFloat(height))
            .frame(maxWidth: .infinity)
            .overlay(alignment: .top) {
                GeometryReader { geo in
                    let w = min(Double(geo.size.width), tier == .table ? 345 : Double(PeopleWebStyle.drawnSide))
                    let base = PeopleWeb.layout(people: people, tier: tier, width: w, pad: pad, density: density,
                                                withYou: !isOwn)
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isRunning)) { context in
                        let t = isOrbiting ? clock.elapsed(at: context.date) : 0
                        PeopleWebCanvas(layout: base.turned(at: t), time: t, turning: isOrbiting,
                                        isOwn: isOwn, people: people, owner: owner, selected: selected,
                                        faces: faces, fades: [:], labels: labels, ringSpots: [],
                                        memory: memory,
                                        onTap: { row in
                                            // Opening a card: light (the mockup's tag).
                                            FaceliftHaptics.play(.open)
                                            select(row.id)
                                        },
                                        onMore: { FaceliftHaptics.selection(); withAnimation(.easeInOut(duration: 0.2)) { mode = .list } },
                                        onPrivate: {})
                    }
                    .frame(width: CGFloat(w))
                    .frame(maxWidth: .infinity)
                }
            }
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
    }

    private var skyWeb: some View {
        let faces = Dictionary(people.map { ($0.id, PeopleFacePhoto.face(for: $0, nights: nights(for: $0))) },
                               uniquingKeysWith: { a, _ in a })
        // Never you, on someone else's web: `opacity(for:)` keeps `.you` at full strength.
        let fades = Dictionary(people.map { ($0.id, density.opacity(for: $0, loggedNights: loggedNights)) },
                               uniquingKeysWith: { a, _ in a })
        let labels = memory.labels(for: people, isOwn: isOwn, privateCount: privateCount, typeSize: typeSize)
        let isOrbiting = self.orbits
        let isRunning = self.running
        return VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(PeopleWeb.referenceSide / (PeopleWeb.referenceSide + PeopleWeb.labelRoom), contentMode: .fit)
                .frame(maxWidth: 440)
                .overlay(alignment: .topLeading) {
                    GeometryReader { geo in
                        let base = PeopleWeb.layout(people: people, privateCount: privateCount,
                                                    width: Double(geo.size.width), density: density)
                        let still = memory.stillSpots(base: base, labels: labels, people: people)
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isRunning)) { context in
                            let t = isOrbiting ? clock.elapsed(at: context.date) : 0
                            PeopleWebCanvas(layout: base.turned(at: t), time: t, turning: isOrbiting,
                                            isOwn: isOwn, people: people, owner: owner, selected: selected,
                                            faces: faces, fades: fades, labels: labels, ringSpots: still,
                                            memory: memory,
                                            onTap: { row in
                                                // Opening a card: light (the mockup's tag).
                                                FaceliftHaptics.play(.open)
                                                select(row.id)
                                            },
                                            onMore: { FaceliftHaptics.selection(); withAnimation(.easeInOut(duration: 0.2)) { mode = .list } },
                                            onPrivate: {
                                                FaceliftHaptics.play(.open)
                                                select(Self.privateBubbleId)
                                            })
                        }
                        .onAppear { webWidth = Double(geo.size.width) }
                        .onChange(of: geo.size.width) { _, w in webWidth = Double(w) }
                    }
                }
                .frame(maxWidth: .infinity)
            legend(labels: labels)
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    /// The key under the web, in DM Mono (`.legend`): only the rings whose name couldn't sit on
    /// the web, the lock, and "Mutual" on someone else's.
    private func legend(labels: [PeopleLabelInput]) -> some View {
        let hasLocks = privateCount > 0 || people.contains(where: \.isLocked)
        let base = PeopleWeb.layout(people: people, privateCount: privateCount, width: webWidth, density: density)
        let keyRings = PeopleWebRingLabels.keyRings(memory.stillSpots(base: base, labels: labels, people: people))
            .filter(base.visibleRings.contains)
        let dots: [CGFloat] = [10, 7, 5]
        let showsMutual = !isOwn && people.contains(where: \.isMutual)
        return WrapHStack(spacing: 14) {
            ForEach(keyRings, id: \.self) { ring in
                HStack(spacing: 6) {
                    Circle().fill(Facelift.Gradients.pastel).frame(width: dots[ring], height: dots[ring])
                    Text(PeopleWebRingLabels.words[ring])
                }
            }
            if hasLocks {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.system(size: 10, weight: .bold))
                    Text(isOwn ? "Private / not on Lore" : "Private")
                }
            }
            if showsMutual {
                HStack(spacing: 6) {
                    Circle().strokeBorder(Facelift.Gradients.pastel, lineWidth: 2.2).frame(width: 11, height: 11)
                    Text("Mutual")
                }
            }
        }
        .font(Facelift.Fonts.mono(11, relativeTo: .caption2))
        .foregroundColor(Facelift.Colors.textSecondary)
        .padding(.horizontal, Facelift.Space.lg).padding(.top, 10)
        .accessibilityHidden(true)
    }

    // MARK: The card

    @ViewBuilder private var cardOverlay: some View {
        let finish: ((() -> Void)?) -> Void = { action in
            afterCard = action
            select(nil)
        }
        if selected == Self.privateBubbleId, privateCount > 0 {
            PeopleCardOverlay(onFinish: finish) { close in
                PeoplePrivateCard(count: privateCount, onClose: { close(nil) })
            }
        } else if let id = selected, people.contains(where: { $0.id == id }) {
            // One card per person, side by side: swipe to the next one.
            PeopleCardOverlay(maxWidth: .infinity, sidePadding: 0, onFinish: finish) { close in
                PeopleCardCarousel(ids: people.map(\.id), initialId: id, sizerIds: tallestCardIds,
                                   onPage: { select($0) },
                                   onTapOutside: { close(nil) }) { pageId, near in
                    card(for: pageId, near: near, close: close)
                }
            }
        } else {
            // The person left the list while their card was opening: nothing to show.
            Color.clear.onAppear { select(nil) }
        }
    }

    /// The cards that set the carousel's height, since most cards aren't built.
    private var tallestCardIds: [String] {
        PeopleCarousel.sizers(people.map { row in
            let photographed = (row.kind == .lore || row.kind == .you)
                && PeopleFacePhoto.latestWithPhoto(nights(for: row))?.photoURL != nil
            return PeopleCarousel.CardShape(
                id: row.id, kind: row.kind, hasPhoto: photographed, hasNights: !row.hasNoNights,
                nameLength: row.name.count,
                lineLength: PeopleWebCopy.cardLine(row, isOwn: isOwn, ownerFirstName: owner.firstName).count)
        })
    }

    /// One person's card in the carousel. `near`: on screen or about to be, so its photo and
    /// last night's name load.
    @ViewBuilder
    private func card(for id: String, near: Bool, close: @escaping ((() -> Void)?) -> Void) -> some View {
        if let row = people.first(where: { $0.id == id }) {
            let rowNights = nights(for: row)
            PeopleCard(row: row, isOwn: isOwn, ownerFirstName: owner.firstName,
                       face: PeopleFacePhoto.face(for: row, nights: rowNights),
                       photoNight: PeopleFacePhoto.latestWithPhoto(rowNights),
                       loadLastNightTitle: loadLastNightTitle,
                       onClose: { close(nil) },
                       onOpen: { close { onOpen(row) } },
                       onSeeNights: { close { onSeeNights(row) } },
                       onInvite: { close { onInvite(row) } },
                       loadsMedia: near)
        }
    }
}

// MARK: - The turn's clock

/// How far into its turn the web is: it adds up only while the web is turning, so a stop (a card
/// open, the tab off screen) leaves every face where it was.
struct PeopleOrbitClock: Equatable {
    private var banked: Double = 0
    private var since: Date?

    func elapsed(at date: Date) -> Double {
        banked + (since.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    mutating func set(running: Bool, now: Date = Date()) {
        if running {
            if since == nil { since = now }
        } else if let since {
            banked += max(0, now.timeIntervalSince(since))
            self.since = nil
        }
    }
}

/// What the web remembers between frames, without redrawing for it: the side each name was on
/// (so it keeps it while it can), the measured names, and where the rings' names sit.
final class PeopleWebFrameMemory {
    var sides: [String: PeopleLabelSide] = [:]
    private var labelKey = ""
    private var cachedLabels: [PeopleLabelInput] = []
    private var spotsKey = ""
    private var cachedSpots: [CirclePoint?] = [nil, nil, nil]

    /// The name under a face: the system sans, semibold 12.5 (`.lab`), with the count in DM Mono 11
    /// 4 pt after it; "Invite" (11.5) under someone not on Lore; "private" under the private
    /// bubble. Measured at the text size the web draws (capped at xxLarge).
    func labels(for people: [PeopleRow], isOwn: Bool, privateCount: Int,
                typeSize: DynamicTypeSize) -> [PeopleLabelInput] {
        let capped = min(typeSize, .xxLarge)
        let key = "\(isOwn)|\(privateCount)|\(capped)|" + people.map { "\($0.id):\($0.nightsTogether):\($0.name):\($0.invited)" }
            .joined(separator: ",")
        if key == labelKey { return cachedLabels }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(capped))
        let metrics = UIFontMetrics(forTextStyle: .caption1)
        let name = metrics.scaledFont(for: UIFont.systemFont(ofSize: 12.5, weight: .semibold), compatibleWith: traits)
        let count = metrics.scaledFont(for: UIFont(name: Facelift.FontName.mono, size: 11)
                                       ?? UIFont.monospacedSystemFont(ofSize: 11, weight: .regular), compatibleWith: traits)
        let invite = metrics.scaledFont(for: UIFont.systemFont(ofSize: 11.5, weight: .semibold), compatibleWith: traits)
        func width(_ s: String, _ font: UIFont) -> Double {
            Double(ceil((s as NSString).size(withAttributes: [.font: font]).width))
        }
        let line = Double(ceil(name.lineHeight))
        var out = people.map { row -> PeopleLabelInput in
            let first = row.kind == .you ? "You" : row.firstName
            if row.kind == .notOnLore {
                return PeopleLabelInput(id: row.id, width: max(width(first, name), width(PeopleWebCopy.inviteLine(row), invite)) + 2,
                                        height: line + Double(ceil(invite.lineHeight)), roomy: true)
            }
            var w = width(first, name)
            if let n = PeopleWebCopy.faceCount(row, isOwn: isOwn) { w += 4 + width("\(n)", count) }
            return PeopleLabelInput(id: row.id, width: min(w + 2, 110), height: line, roomy: row.isLocked)
        }
        if privateCount > 0 {
            out.append(PeopleLabelInput(id: PeopleWebLabels.privateCaptionId,
                                        width: width(PeopleWebCopy.privateBubbleCaption, name) + 2, height: line, roomy: true))
        }
        labelKey = key
        cachedLabels = out
        return out
    }

    /// Where each ring's name sits, worked out once on the still web (it stays there while the
    /// web turns, and fades when something passes over it).
    func stillSpots(base: PeopleWebLayout, labels: [PeopleLabelInput], people: [PeopleRow]) -> [CirclePoint?] {
        let key = "\(base.side)|" + labels.map { "\($0.id):\($0.width)" }.joined(separator: ",")
        if key == spotsKey { return cachedSpots }
        let locked = Set(people.filter(\.isLocked).map(\.id))
        let names = PeopleWebLabels.place(labels, on: base, locked: locked, turning: false,
                                          height: base.side + PeopleWeb.labelRoom * base.scale)
        cachedSpots = PeopleWebRingLabels.spots(on: base, names: names, labels: labels, locked: locked)
        spotsKey = key
        return cachedSpots
    }
}

// MARK: - The web

struct PeopleWebCanvas: View {
    /// This moment's layout (already turned).
    let layout: PeopleWebLayout
    /// Seconds into the turn: the specks and the faces' bob follow it.
    let time: Double
    /// The web turns (locks ride ahead of their faces).
    let turning: Bool
    let isOwn: Bool
    let people: [PeopleRow]
    let owner: CircleOwner
    let selected: String?
    let faces: [String: PeopleFace]
    let fades: [String: Double]
    let labels: [PeopleLabelInput]
    /// Where each ring's name sits (nil: it's in the key under the web).
    let ringSpots: [CirclePoint?]
    let memory: PeopleWebFrameMemory
    let onTap: (PeopleRow) -> Void
    let onMore: () -> Void
    let onPrivate: () -> Void
    /// A friend's shared web: you and them in the middle (`owner` is them).
    var pair: PeopleWebPair? = nil
    /// Counts beside names ("Ben 12"). Nil: on your own web only.
    var showsCounts: Bool? = nil
    /// What VoiceOver reads for a face. Nil: "Sam, 12 nights together".
    var faceAccessibility: ((PeopleRow) -> String)? = nil

    @State private var appeared = false
    @State private var breathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private var scale: CGFloat { CGFloat(layout.scale) }
    private var height: Double { layout.drawnHeight }
    private var dark: Bool { colorScheme == .dark }

    private func point(_ p: CirclePoint) -> CGPoint { CGPoint(x: p.x, y: p.y) }

    /// A face's centre on whole device pixels, so a dashed outline is drawn the same way every
    /// frame of the orbit instead of at a new sub-pixel phase each time (it shimmered).
    private func snapped(_ p: CirclePoint) -> CGPoint {
        point(PeopleWebOutline.snapped(p, scale: Double(displayScale)))
    }

    /// One light spring, inner ring first. None with Reduce Motion, nor in tests and screenshots.
    private func pop(_ ring: Int) -> Animation? {
        reduceMotion || MotionEnv.still ? nil : Facelift.Motion.bouncy.delay(0.11 * Double(ring))
    }

    var body: some View {
        let byId = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let locked = Set(people.filter(\.isLocked).map(\.id))
        let spots = PeopleWebLabels.place(labels, on: layout, locked: locked, turning: turning, height: height,
                                          previous: memory.sides)
        let inputs = Dictionary(labels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let _ = (memory.sides = spots.mapValues(\.side))
        let centerD = CGFloat((pair == nil ? PeopleWebStyle.centerDiameter : PeopleSharedWeb.pairDiameter) * layout.scale)
        ZStack(alignment: .topLeading) {
            rings
            if layout.tier == .twoOfYou, let node = layout.nodes.first {
                WebPairLine(layout: layout, node: node)
            }
            ringNames(spots: spots, locked: locked)
            specks
            glow(centerD)
            if let pair {
                pairFaces(pair)
            } else {
                centerFace(centerD)
            }
            ForEach(layout.nodes, id: \.id) { node in
                if let row = byId[node.id] {
                    face(row, node, spot: spots[node.id], input: inputs[node.id])
                }
            }
            ForEach(Array(layout.bubbles.enumerated()), id: \.offset) { _, bubble in
                bubbleView(bubble)
            }
        }
        .frame(width: CGFloat(layout.side), height: CGFloat(height), alignment: .topLeading)
        // The names stay small enough to fit; larger text opens on the list.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .onAppear {
            appeared = true
            guard !reduceMotion, !MotionEnv.still else { return }
            withAnimation(.easeInOut(duration: 5).repeatForever(autoreverses: true)) { breathing = true }
        }
    }

    // MARK: Rings, their names, the glow and the specks

    /// Each ring: a soft band of the pastel gradient, a hairline down its middle. Your sky has
    /// three; your orbit one (as the mockup's middle ring); a table and two of you none, and two
    /// of you get their shared line instead.
    private var rings: some View {
        ForEach(layout.visibleRings, id: \.self) { ring in
            let single = layout.tier == .orbit
            let r = CGFloat(layout.ringRadii[ring])
            let band = CGFloat(PeopleWebStyle.bandWidths[ring] * layout.scale)
            ZStack {
                Circle()
                    .stroke(LinearGradient(stops: pastelStops, startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: band)
                    .opacity(single ? (dark ? 0.13 : 0.26)
                             : (dark ? PeopleWebStyle.bandOpacityDark[ring] : PeopleWebStyle.bandOpacityLight[ring]))
                Circle()
                    .stroke(LinearGradient(stops: pastelStops, startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1)
                    .opacity(dark ? PeopleWebStyle.hairOpacityDark : PeopleWebStyle.hairOpacityLight)
            }
            .frame(width: r * 2, height: r * 2)
            // Each ring draws in clockwise from the top, the inner one first (`RingDraw`). With
            // Reduce Motion it is simply there.
            .mask {
                Circle()
                    .trim(from: 0, to: appeared || reduceMotion ? 1 : 0)
                    .stroke(Color.black, style: StrokeStyle(lineWidth: band + 4, lineCap: .round))
                    .rotationEffect(.degrees(RingDraw.startDegrees))
                    .animation(reduceMotion || MotionEnv.still ? nil
                               : Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: RingDraw.duration)
                                   .delay(RingDraw.delay(ring: ring)),
                               value: appeared)
            }
            .position(point(layout.center))
            .accessibilityHidden(true)
        }
    }

    private var pastelStops: [Gradient.Stop] {
        [Gradient.Stop(color: Color(red: 0xF9 / 255, green: 0xA8 / 255, blue: 0xC9 / 255), location: 0),
         Gradient.Stop(color: Color(red: 0xFF / 255, green: 0xCB / 255, blue: 0xA4 / 255), location: 0.52),
         Gradient.Stop(color: Color(red: 0xCD / 255, green: 0xB4 / 255, blue: 0xF6 / 255), location: 1)]
    }

    /// "5+ nights" on its band, DM Mono 9.5; it fades while a face or a name is over it.
    private func ringNames(spots: [String: PeopleLabelSpot], locked: Set<String>) -> some View {
        ForEach(0..<min(3, ringSpots.count), id: \.self) { ring in
            if layout.visibleRings.contains(ring), let at = ringSpots[ring] {
                let covered = PeopleWebRingLabels.isCovered(ring: ring, at: at, on: layout, names: spots,
                                                            labels: labels, locked: locked)
                Text(PeopleWebRingLabels.words[ring])
                    .font(Facelift.Fonts.mono(9.5, relativeTo: .caption2))
                    .tracking(0.57)
                    .foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize()
                    .position(point(at))
                    .opacity(covered ? 0 : (appeared ? 1 : 0))
                    .animation(.easeInOut(duration: 0.45), value: covered)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Twelve points of light turning once every 160 s (still with Reduce Motion).
    private var specks: some View {
        let colors: [Color] = [Color(red: 0xF9 / 255, green: 0xA8 / 255, blue: 0xC9 / 255),
                               Color(red: 0xFF / 255, green: 0xCB / 255, blue: 0xA4 / 255),
                               Color(red: 0xCD / 255, green: 0xB4 / 255, blue: 0xF6 / 255),
                               Color(red: 0xFF / 255, green: 0xF1 / 255, blue: 0xD6 / 255)]
        let turn = turning ? (360 * time / 160).truncatingRemainder(dividingBy: 360) : 0
        let strength = dark ? 0.55 : 0.9
        return ForEach(0..<12, id: \.self) { i in
            let r = (42 + Double((i * 53) % 140)) * layout.scale
            let a = (Double(i) * 137.5 + turn) * .pi / 180
            let s = CGFloat(1.8 + Double(i % 3) * 0.7)
            let twinkle = turning ? 0.625 + 0.375 * sin(time * .pi / 4 + Double(i) * 0.7) : 1
            Circle().fill(colors[i % 4])
                .frame(width: s, height: s)
                .opacity((0.3 + Double(i % 4) * 0.12) * strength * twinkle)
                .position(x: CGFloat(layout.center.x + r * cos(a)), y: CGFloat(layout.center.y + r * sin(a)))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The pastel glow behind the middle, three times its width, breathing over 5 s.
    private func glow(_ centerD: CGFloat) -> some View {
        let d = centerD * (layout.tier == .twoOfYou ? 2.6 : 3)
        let k = dark ? 1.0 : 1.2
        return Circle()
            .fill(RadialGradient(stops: [
                .init(color: Color(red: 249 / 255, green: 168 / 255, blue: 201 / 255).opacity(0.42 * k), location: 0),
                .init(color: Color(red: 255 / 255, green: 203 / 255, blue: 164 / 255).opacity(0.2 * k * (dark ? 1 : 1.4)), location: 0.48),
                .init(color: Color(red: 205 / 255, green: 180 / 255, blue: 246 / 255).opacity(0.08 * k * (dark ? 1 : 1.5)), location: 0.72),
                .init(color: .clear, location: 1),
            ], center: .center, startRadius: 0, endRadius: d / 2))
            .frame(width: d, height: d)
            .scaleEffect(reduceMotion ? 1 : (breathing ? 1.05 : 0.95))
            .position(point(layout.center))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// You (or them) in the middle: 58 pt, a gradient ring 6 pt out, a deeper shadow.
    private func centerFace(_ d: CGFloat) -> some View {
        PeopleMatteFace(id: owner.id, name: owner.firstName, initial: owner.initial, photo: owner.avatarURL,
                        size: d, ringWidth: 2.5, shadowRadius: 13, shadowY: 10, shadowOpacity: 0.42)
            .background {
                Circle().strokeBorder(Facelift.Gradients.pastel, lineWidth: 2.5).padding(-6)
            }
            .position(point(layout.center))
            .accessibilityHidden(true)
    }

    /// You and them in the middle (`.pair`): 40 pt each, overlapping down and across, or apart
    /// with a dotted line between when you have no nights together yet.
    private func pairFaces(_ pair: PeopleWebPair) -> some View {
        let fd = CGFloat(PeopleSharedWeb.pairFaceDiameter * layout.scale)
        let at = PeopleSharedWeb.pairCenters(center: layout.center, scale: layout.scale, apart: pair.apart)
        return ZStack(alignment: .topLeading) {
            if pair.apart {
                Path { p in
                    p.move(to: CGPoint(x: at.you.x + Double(fd) / 2 + 3, y: at.you.y))
                    p.addLine(to: CGPoint(x: at.them.x - Double(fd) / 2 - 3, y: at.them.y))
                }
                .stroke(Facelift.Colors.textSecondary, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 4]))
            }
            ForEach(Array([(pair.me, at.you), (owner, at.them)].enumerated()), id: \.offset) { _, item in
                PeopleMatteFace(id: item.0.id, name: item.0.firstName, initial: item.0.initial, photo: item.0.avatarURL,
                                size: fd, ringWidth: 2.5, shadowRadius: 13, shadowY: 10, shadowOpacity: 0.42)
                    .background { Circle().strokeBorder(Facelift.Gradients.pastel, lineWidth: 2.5).padding(-6) }
                    .position(point(item.1))
            }
        }
        .frame(width: CGFloat(layout.side), height: CGFloat(height), alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pair.label)
        .accessibilityAddTraits(.isImage)
    }

    // MARK: Faces

    private func badgeOffset(center: CirclePoint, diameter: Double) -> CGSize {
        let b = PeopleWeb.badgeCenter(center: center, diameter: diameter, scale: layout.scale,
                                      webCenter: layout.center, turning: turning)
        return CGSize(width: b.x - center.x, height: b.y - center.y)
    }

    /// A slow bob, a pixel or so, different for each face (`.float .fl`). None when still.
    private func bob(_ index: Int) -> CGSize {
        guard turning else { return .zero }
        let period = 2 * (5 + Double(index % 5) * 0.7)
        let p = (time + Double(index) * 1.3) * 2 * .pi / period
        let ds = Double(displayScale)
        return CGSize(width: PeopleWebOutline.snapped(0.9 * sin(p), scale: ds),
                      height: PeopleWebOutline.snapped(1.4 * cos(p), scale: ds))
    }

    private func face(_ row: PeopleRow, _ node: PeopleWebNode, spot: PeopleLabelSpot?,
                      input: PeopleLabelInput?) -> some View {
        let d = CGFloat(node.diameter)
        let isSelected = selected == row.id
        let index = layout.nodes.firstIndex { $0.id == node.id } ?? 0
        let anchor = UnitPoint(x: CGFloat(node.center.x / max(layout.side, 1)), y: CGFloat(node.center.y / max(height, 1)))
        return ZStack {
            Button { onTap(row) } label: {
                PeopleFaceImage(row: row, face: faces[row.id] ?? .initial, size: d,
                                gradientRing: row.kind == .you || (!isOwn && row.isMutual), youRing: row.kind == .you)
                    .overlay {
                        if row.isLocked {
                            PeopleLockBadge(size: CGFloat(PeopleWeb.badgeDiameter) * scale, outlined: row.kind == .notOnLore)
                                .offset(badgeOffset(center: node.center, diameter: node.diameter))
                        }
                    }
                    .scaleEffect(isSelected ? 1.12 : 1)
                    .offset(bob(index))
                    .frame(width: max(d, Theme.minTarget), height: max(d, Theme.minTarget))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(faceAccessibility?(row) ?? PeopleListCopy.accessibilityLabel(row))
            .accessibilityHint(pair == nil ? "Shows a card" : "Opens their profile")
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            .position(snapped(node.center))
            if let spot, let input {
                nameLabel(row)
                    .frame(width: CGFloat(input.width) + 4, height: CGFloat(input.height))
                    .position(x: snapped(node.center).x + CGFloat(spot.dx), y: snapped(node.center).y + CGFloat(spot.dy))
                    .opacity(spot.hidden ? 0 : 1)
                    .animation(.easeInOut(duration: 0.25), value: spot.hidden)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .opacity(fades[row.id] ?? 1)
        .scaleEffect(appeared || reduceMotion ? 1 : 0.4, anchor: anchor)
        .opacity(appeared ? 1 : 0)
        .animation(pop(node.ring.rawValue), value: appeared)
    }

    /// "Ben" with "12" in DM Mono on your own web; "You" in the gradient; "Maya" over "Invite"
    /// (or "invited") in the gradient; private and not-on-Lore names dimmed (`.lab`).
    private func nameLabel(_ row: PeopleRow) -> some View {
        let dim = row.kind == .notOnLore || row.kind == .privateAccount
        return VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if row.kind == .you {
                    Text("You").foregroundStyle(Facelift.Gradients.text)
                } else {
                    Text(row.firstName).foregroundColor(dim ? Facelift.Colors.textSecondary : Facelift.Colors.text)
                }
                if let count = PeopleWebCopy.faceCount(row, isOwn: showsCounts ?? isOwn) {
                    Text("\(count)")
                        .font(Facelift.Fonts.mono(11, relativeTo: .caption2))
                        .foregroundColor(Facelift.Colors.textSecondary)
                }
            }
            .font(.system(size: 12.5, weight: .semibold))
            if row.kind == .notOnLore {
                Text(PeopleWebCopy.inviteLine(row))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Facelift.Gradients.text)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: Bubbles

    /// "More" (`.bub.more`: the text colour, ink on it) and "+3 private" (a fill, a lock).
    private func bubbleView(_ bubble: PeopleWebBubble) -> some View {
        let d = CGFloat(bubble.diameter)
        let isPrivate = bubble.kind == .privateAccounts
        return ZStack {
            Button {
                if isPrivate { onPrivate() } else { onMore() }
            } label: {
                Text(isPrivate ? "+\(bubble.count)" : PeopleWebCopy.moreCaption)
                    .font(.system(size: 12 * scale, weight: .bold))
                    .foregroundColor(isPrivate ? Facelift.Colors.text : Facelift.Colors.background)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 2)
                    .frame(width: d, height: d)
                    .background(Circle().fill(isPrivate ? Facelift.Colors.fill : Facelift.Colors.text))
                    .background(Circle().fill(Facelift.Colors.faceRing).padding(-1.5))
                    .shadow(color: Color.black.opacity(dark ? 0.22 : 0.12), radius: 6, y: 4)
                    .overlay {
                        if isPrivate {
                            PeopleLockBadge(size: CGFloat(PeopleWeb.badgeDiameter) * scale, outlined: false)
                                .offset(badgeOffset(center: bubble.center, diameter: bubble.diameter))
                        }
                    }
                    .frame(width: max(d, Theme.minTarget), height: max(d, Theme.minTarget))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPrivate ? PeopleListCopy.privateRowLabel(bubble.count) : PeopleWebCopy.moreLabel)
            .accessibilityHint(isPrivate ? "Shows a card" : "")
            .position(point(bubble.center))
            // The lock says private: the word under it ran into the lock.
        }
        .opacity(appeared ? 1 : 0)
        .animation(pop(2), value: appeared)
    }
}

/// The middle of a friend's shared web: you (`me`) beside them, overlapping or apart.
struct PeopleWebPair {
    let me: CircleOwner
    let apart: Bool
    /// "You and Sam, 12 nights together".
    let label: String
}

// MARK: - A friend's shared web

/// A friend's profile leads with this (people-core pick 2): the two of you in the middle and the
/// people who came along on your nights together around you, closer for more, with their counts.
/// No nights yet: the two of you apart and the people you both go out with on the middle ring,
/// no counts, no ring names. It turns slowly like every web; a tap on a face opens that profile.
struct PeopleSharedWebView: View {
    let people: [PeopleRow]
    let friend: CircleOwner
    let me: CircleOwner
    let nights: Int
    var freezesOrbit = false
    let onOpen: (PeopleRow) -> Void

    @State private var clock = PeopleOrbitClock()
    @State private var onScreen = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var memory = PeopleWebFrameMemory()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var apart: Bool { nights == 0 }
    private var orbits: Bool {
        !freezesOrbit && PeopleWebOrbit.isTurning(reduceMotion: reduceMotion, lowPower: lowPower,
                                                  voiceOver: voiceOver, cardOpen: false)
    }
    private var running: Bool { orbits && onScreen }

    var body: some View {
        let apart = self.apart
        let labels = memory.labels(for: people, isOwn: !apart, privateCount: 0, typeSize: typeSize)
        let faces = Dictionary(people.map { ($0.id, PeopleFacePhoto.face(for: $0, nights: [])) },
                               uniquingKeysWith: { a, _ in a })
        let isOrbiting = orbits, isRunning = running
        let pair = PeopleWebPair(me: me, apart: apart,
                                 label: PeopleSharedCopy.centerLabel(friendFirstName: friend.firstName, nights: nights))
        let friendName = friend.firstName
        return Color.clear
            .aspectRatio(PeopleWeb.referenceSide / (PeopleWeb.referenceSide + PeopleWeb.labelRoom), contentMode: .fit)
            .frame(maxWidth: CGFloat(PeopleSharedWeb.drawnSide))
            .overlay(alignment: .topLeading) {
                GeometryReader { geo in
                    let base = apart ? PeopleSharedWeb.apartLayout(people: people, width: Double(geo.size.width))
                                     : PeopleWeb.layout(people: people, width: Double(geo.size.width))
                    let still: [CirclePoint?] = apart ? [nil, nil, nil] : memory.stillSpots(base: base, labels: labels, people: people)
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isRunning)) { context in
                        let t = isOrbiting ? clock.elapsed(at: context.date) : 0
                        PeopleWebCanvas(layout: base.turned(at: t), time: t, turning: isOrbiting, isOwn: false,
                                        people: people, owner: friend, selected: nil, faces: faces, fades: [:],
                                        labels: labels, ringSpots: still, memory: memory,
                                        onTap: onOpen, onMore: {}, onPrivate: {},
                                        pair: pair, showsCounts: !apart,
                                        faceAccessibility: { PeopleSharedCopy.accessibilityLabel($0, friendFirstName: friendName, apart: apart) })
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
            .onChange(of: running, initial: true) { _, now in clock.set(running: now) }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }
}

// MARK: - A face

/// The mockups' matte face (`.fc`): a warm tone lit from above with a fine grain, the initial in
/// the system sans at 0.38 of the face, a 1 pt inner edge, a ring in the page colour and a soft
/// shadow. With a photo, the photo fills it.
struct PeopleMatteFace: View {
    let id: String?
    let name: String
    var initial: String? = nil
    var photo: String? = nil
    let size: CGFloat
    var ringWidth: CGFloat = 1.5
    var shadowRadius: CGFloat = 6
    var shadowY: CGFloat = 4
    var shadowOpacity: Double = 0.28
    /// A small chip with the initial, bottom left: a night photo stands in for their face.
    var initialChip = false

    @Environment(\.colorScheme) private var colorScheme

    private var letter: String { initial ?? FaceInitial.of(name) }
    private var tone: Color { Facelift.Colors.faceTone(id: id, name: name) }

    var body: some View {
        ZStack {
            tone
            LinearGradient(colors: [Color.white.opacity(0.09), Color.black.opacity(0.08)],
                           startPoint: .top, endPoint: .bottom)
            Text(letter)
                .font(.system(size: max(9, size * 0.38), weight: .semibold))
                .tracking(-0.02 * max(9, size * 0.38))
                .foregroundColor(Facelift.Colors.faceInk)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let photo, let url = URL(string: photo) {
                CachedImage(url: url, tile: size * 1.12) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    case .failure: Color.clear.onAppear { SignedPhotoFailure.report(photo) }
                    default: Color.clear
                    }
                }
            }
        }
        .faceliftGrain(opacity: photo == nil ? 0.32 : 0)
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.2), lineWidth: 1))
        .background(Circle().fill(Facelift.Colors.faceRing).padding(-ringWidth))
        .shadow(color: colorScheme == .dark ? Color.black.opacity(shadowOpacity)
                                            : Color(red: 60 / 255, green: 40 / 255, blue: 40 / 255).opacity(shadowOpacity * 0.57),
                radius: shadowRadius, y: shadowY)
        .overlay(alignment: .bottomLeading) {
            if initialChip, photo != nil {
                Text(letter)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Facelift.Colors.faceInk)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 17, minHeight: 17)
                    .background(Capsule().fill(tone))
                    .background(Capsule().fill(Facelift.Colors.faceRing).padding(-1.5))
                    .offset(x: -3, y: 3)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The dashed ring round someone not on Lore. A whole number of equal dashes round the face
/// (`PeopleWebOutline.dashes`), drawn from a fixed start, so nothing about it depends on where the
/// face is. The web puts a face on whole device pixels (`PeopleWebCanvas.snapped`), so the stroke
/// lands on the pixels the same way every frame and stays still as the person orbits.
struct NotOnLoreOutline: View {
    let diameter: CGFloat
    let color: Color

    var body: some View {
        let pattern = PeopleWebOutline.dashes(diameter: Double(diameter))
        Circle()
            .inset(by: CGFloat(PeopleWebOutline.lineWidth / 2))
            .stroke(color, style: StrokeStyle(lineWidth: CGFloat(PeopleWebOutline.lineWidth),
                                              dash: [CGFloat(pattern.dash), CGFloat(pattern.gap)], dashPhase: 0))
            .frame(width: diameter, height: diameter)
            .allowsHitTesting(false)
    }
}

/// A face on the web, a card or a row: their profile photo; else a photo from your latest night
/// together (with their initial on a chip); else their matte tone and initial. A private account
/// is greyed; someone not on Lore is a dashed circle; someone you follow with no nights yet is a
/// little faint. A gradient ring for you, and on someone else's web for a mutual friend.
struct PeopleFaceImage: View {
    let row: PeopleRow
    let face: PeopleFace
    let size: CGFloat
    var gradientRing = false
    /// You: the ring sits 6 pt out (4.5 for a mutual).
    var youRing = false

    var body: some View {
        Group {
            if row.kind == .notOnLore {
                Text(row.initial)
                    .font(.system(size: max(9, size * 0.38), weight: .semibold))
                    .foregroundColor(Facelift.Colors.textSecondary)
                    .frame(width: size, height: size)
                    .background(Circle().fill(Facelift.Colors.background))
                    .overlay(NotOnLoreOutline(diameter: size, color: Facelift.Colors.textSecondary))
            } else {
                matte
                    .saturation(row.kind == .privateAccount ? 0.25 : 1)
                    .brightness(row.kind == .privateAccount ? -0.1 : 0)
                    .opacity(row.hasNoNights ? 0.75 : 1)
                    .background {
                        if gradientRing {
                            Circle().strokeBorder(Facelift.Gradients.pastel, lineWidth: youRing ? 2.5 : 2)
                                .padding(youRing ? -6 : -4.5)
                        }
                    }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var matte: some View {
        let id = row.userId ?? row.id
        let name = row.kind == .you ? "You" : row.name
        switch face {
        case .avatar(let url):
            PeopleMatteFace(id: id, name: name, initial: row.initial, photo: url, size: size)
        case .nightPhoto(let url, _):
            PeopleMatteFace(id: id, name: name, initial: row.initial, photo: url, size: size, initialChip: true)
        case .initial:
            PeopleMatteFace(id: id, name: name, initial: row.initial, size: size)
        }
    }
}

// MARK: - The card over the page

/// The page dims and a big card rises over it. A tap off the card, ✕, or the escape gesture puts
/// it away; a button on it runs once it has gone. Reduce Motion: a fade, no rise.
struct PeopleCardOverlay<Card: View>: View {
    /// The card's widest, and its gap to the screen's sides. The carousel takes the full width.
    var maxWidth: CGFloat = 420
    var sidePadding: CGFloat = 6
    /// Called once the card has gone, with what to do next (a button's action, or nothing).
    let onFinish: ((() -> Void)?) -> Void
    @ViewBuilder let card: (_ close: @escaping ((() -> Void)?) -> Void) -> Card

    @State private var shown = false
    @State private var closing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Theme.scrim
                .opacity(shown ? 1 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close(nil) }
                .accessibilityHidden(true)
            card(close)
                .frame(maxWidth: maxWidth)
                .padding(.horizontal, sidePadding)
                .scaleEffect(shown || reduceMotion ? 1 : 0.94)
                .offset(y: shown || reduceMotion ? 0 : 28)
                .opacity(shown ? 1 : 0)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { close(nil) }
        }
        .presentationBackground(.clear)
        .onAppear {
            guard !MotionEnv.still else { shown = true; return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.5, bounce: 0.3)) {
                shown = true
            }
        }
    }

    private func close(_ then: (() -> Void)?) {
        guard !closing else { return }
        closing = true
        withAnimation(.easeIn(duration: 0.16)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) { onFinish(then) }
    }
}

/// The cards side by side, one swipe each, with the next one's edge showing. Only the card in
/// view is read by VoiceOver (a scroll with VoiceOver moves to the next). A tap between or above
/// the cards puts them away. The swipe is the person's own motion, so Reduce Motion keeps it.
struct PeopleCardCarousel<Card: View>: View {
    let ids: [String]
    let initialId: String
    /// Cards laid out unseen so the carousel is as tall as its tallest (`PeopleCarousel.sizers`).
    let sizerIds: [String]
    /// The card now in view: the web behind highlights that face.
    let onPage: (String) -> Void
    let onTapOutside: () -> Void
    /// A card for an id, and whether it is near enough to load its photo.
    @ViewBuilder let card: (String, Bool) -> Card

    @State private var current: String?
    /// The cards built so far. One stays built, so what it loaded is there on the way back.
    @State private var built: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(ids: [String], initialId: String, sizerIds: [String], onPage: @escaping (String) -> Void,
         onTapOutside: @escaping () -> Void, @ViewBuilder card: @escaping (String, Bool) -> Card) {
        self.ids = PeopleCarousel.pages(ids)
        self.initialId = initialId
        self.sizerIds = sizerIds
        self.onPage = onPage
        self.onTapOutside = onTapOutside
        self.card = card
        _current = State(initialValue: initialId)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                cards
            }
            .contentMargins(.horizontal, 22, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current, anchor: .center)
            .onAppear { proxy.scrollTo(initialId, anchor: .center) }
        }
        .onChange(of: current) { old, id in
            // One light tick per card, as a picker gives.
            if PeopleCarousel.taps(from: old, to: id) { FaceliftHaptics.selection() }
            if let id { onPage(id) }
        }
        .onChange(of: ids) { old, new in
            // Someone left the web with the cards open (you blocked them): on to the next card.
            let next = PeopleCarousel.landing(current: current, old: old, new: new)
            if next != current { current = next }
        }
        .onChange(of: current, initial: true) { _, id in
            built.formUnion(PeopleCarousel.building(around: id, in: ids))
        }
    }

    private var cards: some View {
        ZStack(alignment: .bottom) {
            // Keyed by offset, so `scrollTo` and the scroll position never land on one of these.
            ForEach(Array(sizerIds.enumerated()), id: \.offset) { _, id in
                card(id, false)
                    .containerRelativeFrame(.horizontal) { width, _ in min(width, 420) }
                    .hidden()
                    .accessibilityHidden(true)
            }
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                    page(index, id)
                }
            }
            .scrollTargetLayout()
        }
        .fixedSize(horizontal: false, vertical: true)
        .background {
            Color.clear.contentShape(Rectangle())
                .onTapGesture(perform: onTapOutside)
                .accessibilityHidden(true)
        }
    }

    private func page(_ index: Int, _ id: String) -> some View {
        // The cards either side sit a step back and come forward as you swipe to them.
        let steps = !reduceMotion && !MotionEnv.still
        let isBuilt = built.contains(id) || PeopleCarousel.building(around: current, in: ids).contains(id)
        return Group {
            if isBuilt {
                card(id, PeopleCarousel.isNear(index, to: current, in: ids))
            } else {
                // Holds the card's place until the swipe gets close.
                Color.clear.frame(height: 1)
            }
        }
            .containerRelativeFrame(.horizontal) { width, _ in min(width, 420) }
            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                content
                    .scaleEffect(steps && !phase.isIdentity ? CGFloat(PeopleCarousel.sideScale) : 1, anchor: .bottom)
                    .opacity(steps && !phase.isIdentity ? PeopleCarousel.sideOpacity : 1)
            }
            .id(id)
            .accessibilityHidden(id != current)
    }
}

/// The card's frame (`#sheet`): 38 pt corners, 8 pt in, the card colour, a glass edge.
private struct PeopleCardFrame: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 38, style: .continuous).fill(Facelift.Colors.card))
            .overlay(RoundedRectangle(cornerRadius: 38, style: .continuous).strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
            .shadow(color: colorScheme == .dark ? Color.black.opacity(0.45) : Color(red: 60 / 255, green: 40 / 255, blue: 40 / 255).opacity(0.16),
                    radius: 20, y: -10)
            .accessibilityElement(children: .contain)
    }
}

/// A tapped face, big (the mockup's card): the photo of your latest night together with its name
/// and date on it, their face, name in Gelasio and "12 nights together" in DM Mono, then See
/// nights (the gradient pill) and View full profile. A private account's card says only "Private
/// account", with View full profile. Someone not on Lore: Invite. Someone you follow with no nights yet: "No nights
/// together yet" and View full profile.
struct PeopleCard: View {
    let row: PeopleRow
    let isOwn: Bool
    let ownerFirstName: String
    let face: PeopleFace
    let photoNight: PeopleNightPhoto?
    let loadLastNightTitle: ((PeopleRow) async -> String?)?
    let onClose: () -> Void
    let onOpen: () -> Void
    let onSeeNights: () -> Void
    let onInvite: () -> Void
    /// False for a card further along the carousel: its photo and last night wait.
    var loadsMedia = true

    @State private var loadedTitle: String?

    private var line: String {
        if let loadedTitle, row.kind == .lore, !row.hasNoNights, isOwn {
            return "\(PeopleListCopy.nightsTogether(row.nightsTogether)) · last: \(loadedTitle)"
        }
        return PeopleWebCopy.cardLine(row, isOwn: isOwn, ownerFirstName: ownerFirstName)
    }

    private var opens: Bool { row.kind == .lore || row.kind == .you }
    private var showsSeeNights: Bool { (row.kind == .lore && !row.hasNoNights) || row.kind == .you }
    private var cover: (night: PeopleNightPhoto, url: String)? {
        guard row.kind == .lore || row.kind == .you, let night = photoNight, let url = night.photoURL else { return nil }
        return (night, url)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let cover {
                photo(cover.night, cover.url)
            }
            who
                .padding(.top, 14).padding(.leading, 12).padding(.trailing, cover == nil ? 52 : 12)
            actions
                .padding(.top, 14).padding(.horizontal, 4)
        }
        .modifier(PeopleCardFrame())
        .overlay(alignment: .topTrailing) {
            PeopleCardCloseButton(onPhoto: cover != nil, action: onClose)
                .padding(.top, 6).padding(.trailing, 6)
        }
        .task(id: loadsMedia ? row.id : "") {
            guard loadsMedia, loadedTitle == nil, isOwn, row.kind == .lore, !row.hasNoNights, row.lastNightTitle == nil,
                  let load = loadLastNightTitle else { return }
            loadedTitle = await load(row)
        }
    }

    /// The night's photo (`.cov`): 136 tall, 31 pt corners, darker at the foot, "most recent ·
    /// Dec 18" in DM Mono and the night's name in Gelasio over it.
    private func photo(_ night: PeopleNightPhoto, _ url: String) -> some View {
        photoFill(url)
            .frame(height: 136)
            .frame(maxWidth: .infinity)
            .overlay {
                LinearGradient(stops: [.init(color: Color.black.opacity(0.3), location: 0),
                                       .init(color: .clear, location: 0.34), .init(color: .clear, location: 0.46),
                                       .init(color: Color(red: 8 / 255, green: 6 / 255, blue: 5 / 255).opacity(0.82), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    if let date = PeopleWebCopy.shortDate(night.date) {
                        Text("most recent · \(date)")
                            .font(Facelift.Fonts.mono(11, relativeTo: .caption2))
                            .foregroundColor(Color.white.opacity(0.74))
                    }
                    if !night.title.isEmpty {
                        Text(night.title)
                            .font(Facelift.Fonts.serifUpright(19, relativeTo: .title3))
                            .foregroundColor(.white)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 15)
            }
            .clipShape(RoundedRectangle(cornerRadius: 31, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PeopleWebCopy.photoCaption(night).map { "Photo. \($0)" } ?? "Photo")
    }

    @ViewBuilder private func photoFill(_ url: String) -> some View {
        if loadsMedia { ProfilePhoto(url: url) } else { Facelift.Colors.fill }
    }

    /// Their face and name in Gelasio 25, the count in DM Mono 12 (`.who`).
    private var who: some View {
        HStack(spacing: 14) {
            if row.kind == .privateAccount {
                Image(systemName: "lock.fill").font(.system(size: 18, weight: .bold))
                    .foregroundColor(Facelift.Colors.textSecondary)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Facelift.Colors.fill))
                    .accessibilityHidden(true)
            } else {
                PeopleFaceImage(row: row, face: face, size: 52)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                    .font(Facelift.Fonts.serifUpright(25, relativeTo: .title2))
                    .foregroundColor(Facelift.Colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(line)
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                    .foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var actions: some View {
        switch row.kind {
        case .privateAccount:
            // Their profile says it's private and has Follow.
            PeopleCardPill(title: PeopleWebCopy.viewProfile, gradient: true, action: onOpen)
                .accessibilityHint("Opens their profile")
        case .notOnLore:
            PeopleCardPill(title: PeopleWebCopy.invite, gradient: true, action: onInvite)
                .accessibilityHint("Opens the night invite text")
        case .lore, .you:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        if showsSeeNights {
            PeopleCardPill(title: PeopleWebCopy.seeNights, gradient: true, action: onSeeNights)
                .accessibilityHint(isOwn || row.kind == .you ? "Lists the nights you shared" : "Lists the nights they shared")
        }
        if opens {
            PeopleCardPill(title: PeopleWebCopy.viewProfile, gradient: !showsSeeNights, action: onOpen)
                .accessibilityHint(row.kind == .you ? "Opens your profile" : "Opens their profile")
        }
    }
}

/// "+3 private", tapped: why they aren't shown, and nothing more.
struct PeoplePrivateCard: View {
    let count: Int
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 18, weight: .bold))
                .foregroundColor(Facelift.Colors.textSecondary)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Facelift.Colors.fill))
                .accessibilityHidden(true)
            Text(PeopleWebCopy.privateCardLine(count))
                .font(Facelift.Fonts.body).foregroundColor(Facelift.Colors.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Facelift.minTarget)
        }
        .padding(.top, 14).padding(.leading, 12)
        .modifier(PeopleCardFrame())
        .overlay(alignment: .topTrailing) {
            PeopleCardCloseButton(onPhoto: false, action: onClose).padding(.top, 6).padding(.trailing, 6)
        }
    }
}

/// The card's ✕: 38 pt, glass over a photo, the fill otherwise, in a 44 pt target.
struct PeopleCardCloseButton: View {
    let onPhoto: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(onPhoto ? .white : Facelift.Colors.text)
                .frame(width: 38, height: 38)
                .background(Circle().fill(onPhoto ? Color(red: 20 / 255, green: 18 / 255, blue: 16 / 255).opacity(0.45)
                                                  : Facelift.Colors.fill))
                .frame(width: Facelift.minTarget, height: Facelift.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PeopleWebCopy.closeCard)
    }
}

/// The card's pills (`#sheet .acts .pillb`): 50 tall, the gradient with ink, or the fill.
struct PeopleCardPill: View {
    let title: String
    let gradient: Bool
    let action: () -> Void

    var body: some View {
        Button(action: { FaceliftHaptics.play(.open); action() }) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(gradient ? Facelift.Colors.ink : Facelift.Colors.text)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 15)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background {
                    if gradient {
                        Capsule().fill(Facelift.Gradients.pastel)
                            .overlay(Capsule().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.55), .clear],
                                                                           startPoint: .top, endPoint: .center), lineWidth: 1))
                    } else {
                        Capsule().fill(Facelift.Colors.fill)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Upright Gelasio

// `Facelift.FontName.serifSemiBold` ("Gelasio-SemiBold", the mockups' numbers, card names and
// section titles) is #365's, in FaceliftTheme.swift; #356 declared the same name here.

extension Facelift.Fonts {
    /// Gelasio SemiBold, upright, at `size` points at the standard text size; the system serif if
    /// the font isn't in the bundle.
    static func serifUpright(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
        guard Facelift.FontName.isAvailable(Facelift.FontName.serifSemiBold) else {
            return Font.system(style, design: .serif, weight: .semibold)
        }
        return Font.custom(Facelift.FontName.serifSemiBold, size: size, relativeTo: style)
    }
}
