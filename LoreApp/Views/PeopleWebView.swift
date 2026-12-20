import SwiftUI
import LoreCore

// Profile v2's People tab: the layered web (PeopleWeb.swift in LoreCore; Noah's "Web-8",
// "Web-40", "Web-Friend", "Web-List" and "Web-XL" mockups, Dec 17), with a Web / List toggle.
//
// The profile's person in the middle, three rings around them (5+ nights, 2–4, 1), faces sized by
// nights together. A tap on a face opens a small card under the web ("12 nights together · last:
// WV Holiday Bar Crawl", See nights). A private account's card says only "Private account".
// Someone not on Lore (your own web only) has a dashed face, an outlined lock and Invite. A crowded
// outer ring collapses into "+N", which opens the list. The list (PeopleListView.swift) is what
// VoiceOver and large text open on. One light spring when the web appears; none with Reduce Motion.

enum PeopleViewMode: Equatable {
    case web, list
}

/// The People tab's heading, toggle, web or list, and the card. Used by your profile and a friend's.
struct PeopleTabView<ListContent: View>: View {
    let isOwn: Bool
    let owner: CircleOwner
    let people: [PeopleRow]
    var privateCount: Int = 0
    var initialMode: PeopleViewMode? = nil
    var initialSelection: String? = nil
    /// Your own web: the latest shared night's title for a card, when the row hasn't one.
    var loadLastNightTitle: ((PeopleRow) async -> String?)? = nil
    /// Your own web with nobody on it: "Your people show up here" and "Log a night" under it.
    var onLogNight: (() -> Void)? = nil
    /// The name on a card: their profile, or yours for "You".
    let onOpen: (PeopleRow) -> Void
    let onSeeNights: (PeopleRow) -> Void
    let onInvite: (PeopleRow) -> Void
    @ViewBuilder let list: () -> ListContent

    @State private var mode: PeopleViewMode?
    @State private var selected: String?
    @State private var startedSelection = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    static var privateBubbleId: String { "people.private" }

    private var shownMode: PeopleViewMode {
        mode ?? initialMode ?? ((typeSize.isAccessibilitySize || voiceOver) ? .list : .web)
    }

    var body: some View {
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
                    card
                }
            case .list:
                list()
            }
        }
        .onAppear {
            guard !startedSelection else { return }
            startedSelection = true
            selected = initialSelection
        }
    }

    // MARK: Heading and toggle

    private var layoutForCaption: PeopleWebLayout {
        PeopleWeb.layout(people: people, privateCount: privateCount, width: PeopleWeb.referenceSide)
    }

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
        let collapsed = layoutForCaption
        return VStack(alignment: .leading, spacing: 2) {
            Text(PeopleListCopy.heading(isOwn: isOwn, firstName: owner.firstName))
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(PeopleWebCopy.subheading(isOwn: isOwn, showsList: shownMode == .list,
                                          collapsedOuterCount: collapsed.isOuterCollapsed ? collapsed.outerCount : nil))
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
            withAnimation(.easeInOut(duration: 0.2)) {
                mode = value
                selected = nil
            }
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

    private var web: some View {
        Color.clear
            .aspectRatio(PeopleWeb.referenceSide / (PeopleWeb.referenceSide + PeopleWeb.labelRoom), contentMode: .fit)
            .frame(maxWidth: 440)
            .overlay(alignment: .topLeading) {
                GeometryReader { geo in
                    PeopleWebCanvas(layout: PeopleWeb.layout(people: people, privateCount: privateCount,
                                                             width: Double(geo.size.width)),
                                    people: people, owner: owner, selected: selected,
                                    onTap: { row in
                                        withAnimation(.easeOut(duration: 0.2)) {
                                            selected = selected == row.id ? nil : row.id
                                        }
                                    },
                                    onMore: { withAnimation(.easeInOut(duration: 0.2)) { mode = .list; selected = nil } },
                                    onPrivate: {
                                        withAnimation(.easeOut(duration: 0.2)) {
                                            selected = selected == Self.privateBubbleId ? nil : Self.privateBubbleId
                                        }
                                    })
                }
            }
            .frame(maxWidth: .infinity)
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

    @ViewBuilder private var card: some View {
        if selected == Self.privateBubbleId, privateCount > 0 {
            HStack(spacing: Theme.spaceMD) {
                Image(systemName: "lock.fill").font(Theme.body).foregroundColor(Theme.textSecondary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.background))
                    .accessibilityHidden(true)
                Text(PeopleWebCopy.privateCardLine(privateCount))
                    .font(Theme.meta).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, 10)
            .background(Theme.surface)
            .cornerRadius(14)
            .transition(.opacity)
        } else if let id = selected, let row = people.first(where: { $0.id == id }) {
            PeopleCard(row: row, isOwn: isOwn, ownerFirstName: owner.firstName,
                       loadLastNightTitle: loadLastNightTitle,
                       onOpen: { onOpen(row) }, onSeeNights: { onSeeNights(row) }, onInvite: { onInvite(row) })
                .id(row.id)
                .transition(.opacity)
        }
    }
}

// MARK: - The web

struct PeopleWebCanvas: View {
    let layout: PeopleWebLayout
    let people: [PeopleRow]
    let owner: CircleOwner
    let selected: String?
    let onTap: (PeopleRow) -> Void
    let onMore: () -> Void
    let onPrivate: () -> Void

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scale: CGFloat { CGFloat(layout.scale) }

    private func point(_ p: CirclePoint) -> CGPoint { CGPoint(x: p.x, y: p.y) }

    /// One light spring, inner ring first. None with Reduce Motion.
    private func pop(_ ring: Int) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.68).delay(0.06 * Double(ring))
    }

    var body: some View {
        let byId = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        ZStack(alignment: .topLeading) {
            ForEach(0..<3, id: \.self) { ring in
                let r = CGFloat(layout.ringRadii[ring])
                Circle().stroke(Theme.border, lineWidth: 1)
                    .frame(width: r * 2, height: r * 2)
                    .scaleEffect(appeared ? 1 : 0.85)
                    .opacity(appeared ? 1 : 0)
                    .animation(pop(ring), value: appeared)
                    .position(point(layout.center))
                    .accessibilityHidden(true)
            }
            AvatarView(url: owner.avatarURL, initial: owner.initial, size: CGFloat(layout.centerDiameter),
                       bg: personFaceColor("u:" + owner.id.lowercased()))
                .position(point(layout.center))
                .accessibilityHidden(true)
            ForEach(layout.nodes, id: \.id) { node in
                if let row = byId[node.id] {
                    face(row, node)
                }
            }
            ForEach(Array(layout.bubbles.enumerated()), id: \.offset) { _, bubble in
                bubbleView(bubble)
            }
        }
        .frame(width: CGFloat(layout.side), height: CGFloat(layout.side + PeopleWeb.labelRoom * layout.scale),
               alignment: .topLeading)
        // The names under the faces stay small enough to fit; larger text opens on the list.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .onAppear { appeared = true }
    }

    // MARK: Faces

    private func face(_ row: PeopleRow, _ node: PeopleWebNode) -> some View {
        let d = CGFloat(node.diameter)
        let isSelected = selected == row.id
        let labelDrop = PeopleWeb.captionOffset(diameter: node.diameter, locked: row.isLocked,
                                                lines: row.kind == .notOnLore ? 2 : 1, scale: layout.scale)
        let labelY = CGFloat(node.center.y + labelDrop)
        let height = layout.side + PeopleWeb.labelRoom * layout.scale
        let anchor = UnitPoint(x: CGFloat(node.center.x / layout.side), y: CGFloat(node.center.y / height))
        return ZStack {
            Button { onTap(row) } label: {
                faceImage(row, d, isSelected)
                    .frame(width: max(d, Theme.minTarget), height: max(d, Theme.minTarget))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(PeopleListCopy.accessibilityLabel(row))
            .accessibilityHint("Shows a card")
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            .position(point(node.center))
            if node.showsLabel {
                labels(row, isSelected)
                    .frame(width: CGFloat(PeopleWeb.labelWidth) * scale + 12)
                    .position(x: CGFloat(node.center.x), y: labelY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .scaleEffect(appeared ? 1 : 0.4, anchor: anchor)
        .opacity(appeared ? 1 : 0)
        .animation(pop(node.ring.rawValue), value: appeared)
    }

    @ViewBuilder
    private func faceImage(_ row: PeopleRow, _ d: CGFloat, _ isSelected: Bool) -> some View {
        let badgeOffset = d / 2 * 0.72 + 3.5 * scale
        Group {
            if row.kind == .notOnLore {
                Text(row.initial)
                    .font(.system(size: max(9, d * 0.4), weight: .semibold))
                    .foregroundColor(Theme.textSecondary)
                    .frame(width: d, height: d)
                    .background(Circle().fill(Theme.background))
                    .overlay(Circle().strokeBorder(Theme.textSecondary, style: StrokeStyle(lineWidth: 1.4, dash: [3, 3])))
            } else {
                AvatarView(url: row.avatarUrl, initial: row.initial, size: d,
                           bg: personFaceColor("u:" + (row.userId ?? row.id).lowercased()))
                    .overlay(Circle().strokeBorder(Theme.accent, lineWidth: isSelected || row.kind == .you ? 2.5 : 0))
            }
        }
        .overlay {
            if row.isLocked {
                PeopleLockBadge(size: CGFloat(PeopleWeb.badgeDiameter) * scale, outlined: row.kind == .notOnLore)
                    .offset(x: badgeOffset, y: badgeOffset)
            }
        }
    }

    private func labels(_ row: PeopleRow, _ isSelected: Bool) -> some View {
        VStack(spacing: 0) {
            Text(row.kind == .you ? "You" : row.firstName)
                .font(.caption2.weight(isSelected || row.kind == .you ? .semibold : .regular))
                .foregroundColor(row.kind == .you ? Theme.accent
                                 : (row.kind == .notOnLore ? Theme.textSecondary : Theme.text))
            if row.kind == .notOnLore {
                Text("Invite")
                    .font(.caption2.weight(.semibold)).foregroundColor(Theme.accent)
            }
        }
        .lineLimit(1)
        .modifier(WebWordsBacking())
    }

    // MARK: Bubbles

    private func bubbleView(_ bubble: PeopleWebBubble) -> some View {
        let d = CGFloat(bubble.diameter)
        let isPrivate = bubble.kind == .privateAccounts
        let badgeOffset = d / 2 * 0.72 + 3.5 * scale
        let captionDrop = PeopleWeb.captionOffset(diameter: bubble.diameter, locked: isPrivate, scale: layout.scale)
        let captionY = CGFloat(bubble.center.y + captionDrop)
        return ZStack {
            Button {
                if isPrivate { onPrivate() } else { onMore() }
            } label: {
                Text(PeopleWebCopy.moreBubble(bubble.count))
                    .font(.caption.weight(.bold)).foregroundColor(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: d, height: d)
                    .background(Circle().fill(Theme.surface))
                    .overlay(Circle().stroke(Theme.fieldBorder, lineWidth: 1))
                    .overlay {
                        if isPrivate {
                            PeopleLockBadge(size: CGFloat(PeopleWeb.badgeDiameter) * scale, outlined: false)
                                .offset(x: badgeOffset, y: badgeOffset)
                        }
                    }
                    .frame(width: max(d, Theme.minTarget), height: max(d, Theme.minTarget))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPrivate ? PeopleListCopy.privateRowLabel(bubble.count)
                                : PeopleWebCopy.moreLabel(bubble.count))
            .position(point(bubble.center))
            if isPrivate {
                Text(PeopleWebCopy.privateBubbleCaption)
                    .font(.caption2).foregroundColor(Theme.textSecondary)
                    .modifier(WebWordsBacking())
                    .position(x: CGFloat(bubble.center.x), y: captionY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .opacity(appeared ? 1 : 0)
        .animation(pop(2), value: appeared)
    }
}

/// The page's colour behind the words on the web, so a ring stops at them instead of running through.
private struct WebWordsBacking: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 3)
            .background(Theme.background, in: Capsule())
    }
}

// MARK: - The card

/// A tapped face: who, "12 nights together · last: WV Holiday Bar Crawl", and See nights (or
/// Invite). A private account's card says only "Private account". Someone you follow with no
/// nights yet: "No nights together yet", no See nights. The name opens their profile.
struct PeopleCard: View {
    let row: PeopleRow
    let isOwn: Bool
    let ownerFirstName: String
    let loadLastNightTitle: ((PeopleRow) async -> String?)?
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

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceMD) {
                who
                Spacer(minLength: 0)
                action
            }
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                who
                action
            }
        }
        .padding(.horizontal, Theme.spaceMD).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .cornerRadius(14)
        .task(id: row.id) {
            guard isOwn, row.kind == .lore, !row.hasNoNights, row.lastNightTitle == nil,
                  let load = loadLastNightTitle else { return }
            loadedTitle = await load(row)
        }
    }

    private var who: some View {
        Button(action: onOpen) {
            HStack(spacing: Theme.spaceMD) {
                Group {
                    if row.kind == .notOnLore {
                        Text(row.initial).font(Theme.body.weight(.semibold)).foregroundColor(Theme.textSecondary)
                            .frame(width: 40, height: 40)
                            .overlay(Circle().strokeBorder(Theme.textSecondary,
                                                           style: StrokeStyle(lineWidth: 1.4, dash: [3, 3])))
                    } else {
                        AvatarView(url: row.avatarUrl, initial: row.initial, size: 40,
                                   bg: personFaceColor("u:" + (row.userId ?? row.id).lowercased()))
                    }
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Theme.spaceXS) {
                        Text(row.name).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if opens {
                            Image(systemName: "chevron.right")
                                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                                .accessibilityHidden(true)
                        }
                    }
                    Text(line).font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!opens)
        .accessibilityElement(children: .combine)
        .accessibilityHint(opens ? (row.kind == .you ? "Opens your profile" : "Opens their profile") : "")
    }

    @ViewBuilder private var action: some View {
        switch row.kind {
        case .lore where row.hasNoNights:
            EmptyView()
        case .lore, .you:
            // On a friend's web the card is about them and someone else ("7 nights with Ben"),
            // unless it's you.
            pill("See nights", hint: isOwn || row.kind == .you ? "Lists the nights you shared" : "Lists the nights they shared",
                 action: onSeeNights)
        case .notOnLore:
            pill("Invite", hint: "Opens the night invite text", action: onInvite)
        case .privateAccount:
            EmptyView()
        }
    }

    private func pill(_ title: String, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.accent)
                .padding(.horizontal, Theme.spaceMD)
                .frame(minHeight: Theme.minTarget)
                .background(Capsule().fill(Theme.accentWash))
                .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
    }
}
