import SwiftUI
import UIKit
import LoreCore

// Profile v2's People tab: the layered web (PeopleWeb.swift and PeopleWebPicks.swift in
// LoreCore; Noah's "Web-8", "Web-40", "Web-Friend", "Web-List" and "Web-XL" mockups, Dec 17, and
// the people-web v3 picks Ben and Noah approved, Dec 19), with a Web / List toggle.
//
// The profile's person in the middle, three rings around them (5+ nights, 2–4, 1), faces sized by
// nights together, your closest ~15 on it and "More" for the rest (never how many). The rings turn
// slowly, all clockwise, on every web; Reduce Motion, VoiceOver and Low Power Mode keep it still,
// and it stops while a card is open. Names keep clear of faces and of each other (the 40-person
// bug). On your own web the count sits beside a name from 2 nights together ("Ben 12"), and
// one-night people fade as you log more (never you, on someone else's web).
//
// A face with no profile photo shows a photo from your latest night together that has one, from
// nights you can already open, else its colour and initial. A tap on a face opens a big card over
// the page (a tap off it, or Close, puts it away) with that night's photo, See nights and View
// full profile. The list (PeopleListView.swift) is what VoiceOver and large text open on.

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

// MARK: - The tab

/// The People tab's heading, toggle, web or list, and the card. Used by your profile and a friend's.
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
    /// with See all, the web at its tier, and one line under it. Nil: the web as before.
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
    @ObservedObject private var densityStore = PeopleWebDensityStore.shared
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
                tieredBody(tier)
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


    /// The web tiers look: "Your people  See all", the web (on a card for a table), the line.
    private func tieredBody(_ tier: WebTier) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            WebSectionHeading(title: PeopleListCopy.heading(isOwn: true, firstName: owner.firstName),
                              action: (title: shownMode == .web ? PeopleWebCopy.seeAll : PeopleWebCopy.webTitle, run: {
                                  withAnimation(.easeInOut(duration: 0.2)) { mode = shownMode == .web ? .list : .web }
                              }))
            switch shownMode {
            case .web:
                Group {
                    if tier == .table {
                        web
                            .padding(.top, 4)
                            .background(RoundedRectangle(cornerRadius: 32, style: .continuous).fill(WebLook.card))
                            .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).stroke(WebLook.glassLine, lineWidth: 1))
                            .padding(.horizontal, 16)
                    } else {
                        web
                    }
                }
                Text(PeopleWebCopy.tierCaption(tier))
                    .font(WebLook.mono(12)).foregroundColor(WebLook.text2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    .accessibilityHidden(true)
            case .list:
                list().padding(.horizontal, Theme.pageEdge)
            }
        }
    }

    private var plainBody: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            header
            if shownMode == .list && typeSize.isAccessibilitySize {
                Text(PeopleWebCopy.largeTextNote)
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch shownMode {
            case .web:
                web
                if people.isEmpty && privateCount == 0, let onLogNight {
                    PeopleEmptyState(showsIcon: false, onLogNight: onLogNight)
                } else {
                    legend
                }
            case .list:
                list()
            }
        }
    }

    /// Shows or hides the card with no slide: the overlay fades itself in and out.
    private func select(_ id: String?) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { selected = id }
    }

    // MARK: Heading and toggle

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Theme.spaceSM) {
                titles
                Spacer(minLength: Theme.spaceSM)
                toggle
            }
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                titles
                toggle
            }
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(PeopleListCopy.heading(isOwn: isOwn, firstName: owner.firstName))
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(PeopleWebCopy.subheading(isOwn: isOwn, showsList: shownMode == .list))
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var toggle: some View {
        HStack(spacing: 0) {
            modeButton(.web, PeopleWebCopy.webTitle)
            modeButton(.list, PeopleWebCopy.listTitle)
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 13).fill(Theme.surface))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PeopleWebCopy.toggleLabel)
    }

    private func modeButton(_ value: PeopleViewMode, _ title: String) -> some View {
        let on = shownMode == value
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { mode = value }
        } label: {
            Text(title)
                .font(Theme.meta.weight(.semibold))
                .foregroundColor(on ? Theme.text : Theme.textSecondary)
                .padding(.horizontal, Theme.spaceMD)
                .frame(minHeight: Theme.minTarget)
                .background(RoundedRectangle(cornerRadius: 10).fill(on ? Theme.border : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    // MARK: Web

    private func nights(for row: PeopleRow) -> [PeopleNightPhoto] {
        faceNights[(row.userId ?? row.id).lowercased()] ?? []
    }

    /// The web at a smaller tier: its own height, at most 377 wide (345 on a table's card).
    @ViewBuilder private var web: some View {
        if let tier, tier != .sky {
            tierWeb(tier)
        } else {
            skyWeb
        }
    }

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
                    let w = min(Double(geo.size.width), tier == .table ? 345 : 377)
                    let base = PeopleWeb.layout(people: people, tier: tier, width: w, pad: pad, density: density)
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isRunning)) { context in
                        PeopleWebCanvas(layout: base.turned(at: isOrbiting ? clock.elapsed(at: context.date) : 0),
                                        turning: isOrbiting, isOwn: isOwn, people: people, owner: owner,
                                        selected: selected, faces: faces, fades: [:], labels: labels,
                                        memory: memory, tiered: true,
                                        onTap: { row in select(row.id) },
                                        onMore: { withAnimation(.easeInOut(duration: 0.2)) { mode = .list } },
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
        return Color.clear
            .aspectRatio(PeopleWeb.referenceSide / (PeopleWeb.referenceSide + PeopleWeb.labelRoom), contentMode: .fit)
            .frame(maxWidth: 440)
            .overlay(alignment: .topLeading) {
                GeometryReader { geo in
                    let base = PeopleWeb.layout(people: people, privateCount: privateCount,
                                                width: Double(geo.size.width), density: density)
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isRunning)) { context in
                        PeopleWebCanvas(layout: base.turned(at: isOrbiting ? clock.elapsed(at: context.date) : 0),
                                        turning: isOrbiting, isOwn: isOwn, people: people, owner: owner,
                                        selected: selected, faces: faces, fades: fades, labels: labels,
                                        memory: memory, tiered: tier == .sky,
                                        onTap: { row in select(row.id) },
                                        onMore: { withAnimation(.easeInOut(duration: 0.2)) { mode = .list } },
                                        onPrivate: { select(Self.privateBubbleId) })
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
    }

    /// "● 5+ nights  • 2–4  · 1  🔒 Private / not on Lore".
    private var legend: some View {
        let hasLocks = privateCount > 0 || people.contains(where: \.isLocked)
        let items = PeopleWebCopy.legend(isOwn: isOwn, hasLocks: hasLocks)
        let dots: [CGFloat] = [10, 7, 5]
        return WrapHStack(spacing: Theme.spaceMD) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: Theme.spaceXS) {
                    if index < 3 {
                        Circle().fill(Theme.textSecondary)
                            .frame(width: dots[index], height: dots[index])
                    } else {
                        Image(systemName: "lock").font(Theme.caption)
                    }
                    Text(item).font(Theme.caption)
                }
                .foregroundColor(Theme.textSecondary)
            }
        }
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
        } else if let id = selected, let row = people.first(where: { $0.id == id }) {
            let rowNights = nights(for: row)
            PeopleCardOverlay(onFinish: finish) { close in
                PeopleCard(row: row, isOwn: isOwn, ownerFirstName: owner.firstName,
                           face: PeopleFacePhoto.face(for: row, nights: rowNights),
                           photoNight: PeopleFacePhoto.latestWithPhoto(rowNights),
                           loadLastNightTitle: loadLastNightTitle,
                           onClose: { close(nil) },
                           onOpen: { close { onOpen(row) } },
                           onSeeNights: { close { onSeeNights(row) } },
                           onInvite: { close { onInvite(row) } })
            }
        } else {
            // The person left the list while their card was opening: nothing to show.
            Color.clear.onAppear { select(nil) }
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
/// (so it keeps it while it can) and the measured names.
final class PeopleWebFrameMemory {
    var sides: [String: PeopleLabelSide] = [:]
    private var labelKey = ""
    private var cachedLabels: [PeopleLabelInput] = []

    /// Each name measured at caption2 (capped at xxLarge, as the web draws them), with the count
    /// on your own web; "Invite" under someone not on Lore; "private" under the private bubble.
    func labels(for people: [PeopleRow], isOwn: Bool, privateCount: Int,
                typeSize: DynamicTypeSize) -> [PeopleLabelInput] {
        let capped = min(typeSize, .xxLarge)
        let key = "\(isOwn)|\(privateCount)|\(capped)|" + people.map { "\($0.id):\($0.nightsTogether):\($0.name)" }
            .joined(separator: ",")
        if key == labelKey { return cachedLabels }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(capped))
        let base = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        let font = UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
        func width(_ s: String) -> Double {
            Double(ceil((s as NSString).size(withAttributes: [.font: font]).width)) + 2
        }
        let line = Double(ceil(font.lineHeight))
        var out = people.map { row -> PeopleLabelInput in
            let text = PeopleWebCopy.faceLabel(row, isOwn: isOwn)
            if row.kind == .notOnLore {
                return PeopleLabelInput(id: row.id, width: max(width(text), width(PeopleWebCopy.invite)),
                                        height: line * 2, roomy: true)
            }
            return PeopleLabelInput(id: row.id, width: min(width(text), 96), height: line, roomy: row.isLocked)
        }
        if privateCount > 0 {
            out.append(PeopleLabelInput(id: PeopleWebLabels.privateCaptionId,
                                        width: width(PeopleWebCopy.privateBubbleCaption), height: line, roomy: true))
        }
        labelKey = key
        cachedLabels = out
        return out
    }
}

// MARK: - The web

struct PeopleWebCanvas: View {
    /// This moment's layout (already turned).
    let layout: PeopleWebLayout
    /// The web turns (locks ride ahead of their faces).
    let turning: Bool
    let isOwn: Bool
    let people: [PeopleRow]
    let owner: CircleOwner
    let selected: String?
    let faces: [String: PeopleFace]
    let fades: [String: Double]
    let labels: [PeopleLabelInput]
    let memory: PeopleWebFrameMemory
    /// Your own profile's web as the web tiers mockup draws it: soft gradient bands, the glow,
    /// your face with its ring, the pair's line.
    var tiered = false
    let onTap: (PeopleRow) -> Void
    let onMore: () -> Void
    let onPrivate: () -> Void

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scale: CGFloat { CGFloat(layout.scale) }
    private var height: Double { layout.drawnHeight }

    private func point(_ p: CirclePoint) -> CGPoint { CGPoint(x: p.x, y: p.y) }

    /// One light spring, inner ring first. None with Reduce Motion.
    private func pop(_ ring: Int) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.68).delay(0.06 * Double(ring))
    }

    var body: some View {
        let byId = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let locked = Set(people.filter(\.isLocked).map(\.id))
        let spots = PeopleWebLabels.place(labels, on: layout, locked: locked, turning: turning, height: height,
                                          previous: memory.sides)
        let inputs = Dictionary(labels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let _ = (memory.sides = spots.mapValues(\.side))
        ZStack(alignment: .topLeading) {
            if tiered {
                WebGlow(layout: layout)
                WebBands(layout: layout)
                    .scaleEffect(appeared || reduceMotion ? 1 : 0.85)
                    .opacity(appeared ? 1 : 0)
                    .animation(pop(0), value: appeared)
            }
            ForEach(0..<(tiered ? 0 : 3), id: \.self) { ring in
                let r = CGFloat(layout.ringRadii[ring])
                Circle().stroke(Theme.border, lineWidth: 1)
                    .frame(width: r * 2, height: r * 2)
                    .scaleEffect(appeared ? 1 : 0.85)
                    .opacity(appeared ? 1 : 0)
                    .animation(pop(ring), value: appeared)
                    .position(point(layout.center))
                    .accessibilityHidden(true)
            }
            if tiered {
                WebCenterFace(owner: owner, diameter: CGFloat(layout.centerDiameter))
                    .position(point(layout.center))
            } else {
                AvatarView(url: owner.avatarURL, initial: owner.initial, size: CGFloat(layout.centerDiameter),
                           bg: personFaceColor("u:" + owner.id.lowercased()))
                    .position(point(layout.center))
                    .accessibilityHidden(true)
            }
            ForEach(layout.nodes, id: \.id) { node in
                if let row = byId[node.id] {
                    face(row, node, spot: spots[node.id], input: inputs[node.id])
                }
            }
            ForEach(Array(layout.bubbles.enumerated()), id: \.offset) { _, bubble in
                bubbleView(bubble, spot: spots[PeopleWebLabels.privateCaptionId],
                           input: inputs[PeopleWebLabels.privateCaptionId])
            }
        }
        .frame(width: CGFloat(layout.side), height: CGFloat(height), alignment: .topLeading)
        // The names stay small enough to fit; larger text opens on the list.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .onAppear { appeared = true }
    }

    // MARK: Faces

    private func badgeOffset(center: CirclePoint, diameter: Double) -> CGSize {
        let b = PeopleWeb.badgeCenter(center: center, diameter: diameter, scale: layout.scale,
                                      webCenter: layout.center, turning: turning)
        return CGSize(width: b.x - center.x, height: b.y - center.y)
    }

    private func face(_ row: PeopleRow, _ node: PeopleWebNode, spot: PeopleLabelSpot?,
                      input: PeopleLabelInput?) -> some View {
        let d = CGFloat(node.diameter)
        let isSelected = selected == row.id
        let anchor = UnitPoint(x: CGFloat(node.center.x / max(layout.side, 1)), y: CGFloat(node.center.y / max(height, 1)))
        return ZStack {
            Button { onTap(row) } label: {
                PeopleFaceImage(row: row, face: faces[row.id] ?? .initial, size: d, ring: isSelected || row.kind == .you)
                    .overlay {
                        if row.isLocked {
                            PeopleLockBadge(size: CGFloat(PeopleWeb.badgeDiameter) * scale, outlined: row.kind == .notOnLore)
                                .offset(badgeOffset(center: node.center, diameter: node.diameter))
                        }
                    }
                    .frame(width: max(d, Theme.minTarget), height: max(d, Theme.minTarget))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(PeopleListCopy.accessibilityLabel(row))
            .accessibilityHint("Shows a card")
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            .position(point(node.center))
            if let spot, let input {
                nameLabel(row, isSelected)
                    .frame(width: CGFloat(input.width) + 4, height: CGFloat(input.height))
                    .position(x: CGFloat(node.center.x + spot.dx), y: CGFloat(node.center.y + spot.dy))
                    .opacity(spot.hidden ? 0 : 1)
                    .animation(.easeInOut(duration: 0.25), value: spot.hidden)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .opacity(fades[row.id] ?? 1)
        .scaleEffect(appeared ? 1 : 0.4, anchor: anchor)
        .opacity(appeared ? 1 : 0)
        .animation(pop(node.ring.rawValue), value: appeared)
    }

    /// "Ben", "You", or "Ben 12" on your own web; "Maya" over "Invite" for someone not on Lore.
    private func nameLabel(_ row: PeopleRow, _ isSelected: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                Text(row.kind == .you ? "You" : row.firstName)
                    .font(.caption2.weight(isSelected || row.kind == .you ? .semibold : .regular))
                    .foregroundColor(row.kind == .you ? Theme.accent
                                     : (row.kind == .notOnLore ? Theme.textSecondary : Theme.text))
                if let count = PeopleWebCopy.faceCount(row, isOwn: isOwn) {
                    Text("\(count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundColor(Theme.textSecondary)
                }
            }
            if row.kind == .notOnLore {
                Text(PeopleWebCopy.invite)
                    .font(.caption2.weight(.semibold)).foregroundColor(Theme.accent)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: Bubbles

    private func bubbleView(_ bubble: PeopleWebBubble, spot: PeopleLabelSpot?, input: PeopleLabelInput?) -> some View {
        let d = CGFloat(bubble.diameter)
        let isPrivate = bubble.kind == .privateAccounts
        return ZStack {
            Button {
                if isPrivate { onPrivate() } else { onMore() }
            } label: {
                Text(isPrivate ? "+\(bubble.count)" : PeopleWebCopy.moreCaption)
                    .font(.system(size: 11 * scale, weight: .bold)).foregroundColor(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 2)
                    .frame(width: d, height: d)
                    .background(Circle().fill(Theme.surface))
                    .overlay(Circle().stroke(Theme.fieldBorder, lineWidth: 1))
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
            if isPrivate, let spot, let input {
                Text(PeopleWebCopy.privateBubbleCaption)
                    .font(.caption2).foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
                    .frame(width: CGFloat(input.width) + 4, height: CGFloat(input.height))
                    .position(x: CGFloat(bubble.center.x + spot.dx), y: CGFloat(bubble.center.y + spot.dy))
                    .opacity(spot.hidden ? 0 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .opacity(appeared ? 1 : 0)
        .animation(pop(2), value: appeared)
    }
}

// MARK: - A face

/// A face on the web or a card: their profile photo; else a photo from your latest night
/// together, in a circle; else their colour and initial. Someone not on Lore: a dashed circle and
/// their initial.
struct PeopleFaceImage: View {
    let row: PeopleRow
    let face: PeopleFace
    let size: CGFloat
    /// The accent ring (the face picked, or you).
    var ring = false

    var body: some View {
        Group {
            if row.kind == .notOnLore {
                Text(row.initial)
                    .font(.system(size: max(9, size * 0.4), weight: .semibold))
                    .foregroundColor(Theme.textSecondary)
                    .frame(width: size, height: size)
                    .background(Circle().fill(Theme.background))
                    .overlay(Circle().strokeBorder(Theme.textSecondary, style: StrokeStyle(lineWidth: 1.4, dash: [3, 3])))
            } else {
                photo
                    .overlay(Circle().strokeBorder(Theme.accent, lineWidth: ring ? 2.5 : 0))
            }
        }
        .accessibilityHidden(true)
    }

    private var initialFace: some View {
        AvatarView(url: nil, initial: row.initial, size: size,
                   bg: personFaceColor("u:" + (row.userId ?? row.id).lowercased()))
    }

    @ViewBuilder private var photo: some View {
        switch face {
        case .avatar(let url):
            AvatarView(url: url, initial: row.initial, size: size,
                       bg: personFaceColor("u:" + (row.userId ?? row.id).lowercased()))
        case .nightPhoto(let url, _):
            // The colour and initial underneath while the photo loads, and if it can't.
            initialFace
                .overlay {
                    if let u = URL(string: url) {
                        AsyncImage(url: u) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFill()
                            case .failure:
                                Color.clear.onAppear { SignedPhotoFailure.report(url) }
                            default:
                                Color.clear
                            }
                        }
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                    }
                }
        case .initial:
            initialFace
        }
    }
}

// MARK: - The card over the page

/// The page dims and a big card rises over it. A tap off the card, Close, or the escape gesture
/// puts it away; a button on it runs once it has gone. Reduce Motion: a fade, no rise.
struct PeopleCardOverlay<Card: View>: View {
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
                .frame(maxWidth: 420)
                .padding(.horizontal, Theme.pageEdge)
                .scaleEffect(shown || reduceMotion ? 1 : 0.92)
                .offset(y: shown || reduceMotion ? 0 : 24)
                .opacity(shown ? 1 : 0)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { close(nil) }
        }
        .presentationBackground(.clear)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.85)) {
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

/// A tapped face, big: the photo of your latest night together (when there is one), their face
/// and name, "12 nights together · last: WV Holiday Bar Crawl", See nights and View full profile.
/// A private account's card says only "Private account". Someone not on Lore: Invite. Someone you
/// follow with no nights yet: "No nights together yet" and View full profile.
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

    @State private var loadedTitle: String?

    private var line: String {
        if let loadedTitle, row.kind == .lore, !row.hasNoNights, isOwn {
            return "\(PeopleListCopy.nightsTogether(row.nightsTogether)) · last: \(loadedTitle)"
        }
        return PeopleWebCopy.cardLine(row, isOwn: isOwn, ownerFirstName: ownerFirstName)
    }

    private var opens: Bool { row.kind == .lore || row.kind == .you }
    private var showsSeeNights: Bool { (row.kind == .lore && !row.hasNoNights) || row.kind == .you }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let night = photoNight, let url = night.photoURL, row.kind == .lore || row.kind == .you {
                ProfilePhoto(url: url)
                    .frame(height: 176)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .overlay(alignment: .bottomLeading) {
                        if let caption = PeopleWebCopy.photoCaption(night) {
                            Text(caption)
                                .font(Theme.caption).foregroundColor(Theme.onScrim)
                                .lineLimit(2)
                                .padding(.horizontal, Theme.spaceSM).padding(.vertical, Theme.spaceXS)
                                .background(Capsule().fill(Theme.scrim))
                                .padding(Theme.spaceMD)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(PeopleWebCopy.photoCaption(night).map { "Photo. \($0)" } ?? "Photo")
            }
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                HStack(spacing: Theme.spaceMD) {
                    if row.kind == .privateAccount {
                        Image(systemName: "lock.fill").font(Theme.title3Sans).foregroundColor(Theme.textSecondary)
                            .frame(width: 56, height: 56)
                            .background(Circle().fill(Theme.background))
                            .accessibilityHidden(true)
                    } else {
                        PeopleFaceImage(row: row, face: face, size: 56)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name)
                            .font(Theme.title).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(line)
                            .font(Theme.meta).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: Theme.minTarget)
                }
                actions
            }
            .padding(Theme.spaceLG)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(alignment: .topTrailing) { PeopleCardCloseButton(action: onClose) }
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Color.black.opacity(0.18), radius: 24, y: 10)
        .accessibilityElement(children: .contain)
        .task(id: row.id) {
            guard isOwn, row.kind == .lore, !row.hasNoNights, row.lastNightTitle == nil,
                  let load = loadLastNightTitle else { return }
            loadedTitle = await load(row)
        }
    }

    @ViewBuilder private var actions: some View {
        switch row.kind {
        case .privateAccount:
            EmptyView()
        case .notOnLore:
            PrimaryButton(title: PeopleWebCopy.invite, action: onInvite)
                .accessibilityHint("Opens the night invite text")
        case .lore, .you:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceSM) { buttons }
                VStack(spacing: Theme.spaceSM) { buttons }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        if showsSeeNights {
            PeopleCardSecondaryButton(title: PeopleWebCopy.seeNights, action: onSeeNights)
                .accessibilityHint(isOwn || row.kind == .you ? "Lists the nights you shared" : "Lists the nights they shared")
        }
        if opens {
            PrimaryButton(title: PeopleWebCopy.viewProfile, action: onOpen)
                .accessibilityHint(row.kind == .you ? "Opens your profile" : "Opens their profile")
        }
    }
}

/// "+3 private", tapped: why they aren't shown, and nothing more.
struct PeoplePrivateCard: View {
    let count: Int
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: Theme.spaceMD) {
            Image(systemName: "lock.fill").font(Theme.title3Sans).foregroundColor(Theme.textSecondary)
                .frame(width: 56, height: 56)
                .background(Circle().fill(Theme.background))
                .accessibilityHidden(true)
            Text(PeopleWebCopy.privateCardLine(count))
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.minTarget)
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(alignment: .topTrailing) { PeopleCardCloseButton(action: onClose) }
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Color.black.opacity(0.18), radius: 24, y: 10)
        .accessibilityElement(children: .contain)
    }
}

/// The card's ✕: a 44 pt target.
struct PeopleCardCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold)).foregroundColor(Theme.onScrim)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Theme.scrim))
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(Theme.spaceXS)
        .accessibilityLabel(PeopleWebCopy.closeCard)
    }
}

/// The card's quieter button, the same size as `PrimaryButton`.
struct PeopleCardSecondaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.accent)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Theme.accentWash)
                .cornerRadius(Theme.radiusLG)
        }
        .buttonStyle(.plain)
    }
}
