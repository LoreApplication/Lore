import SwiftUI
import LoreCore

// Profile v2's shelf (Noah's mockups 4A, 4B, 4E and 5A, Dec 17; kept simple): under the profile's
// buttons, your #1 night and Lately in one row.
//
// - Your #1 as a small dated card ("#1 all time · Aug 2026"). Its ••• (or a long press) has two
//   things: Hide from my profile, and Share this night. Hidden, its place shows you one quiet
//   line, "Your #1 night is hidden · Show it" (that's the Undo too). Friends see nothing at all.
// - Lately: your last 3 nights, newest first, without the #1 and never a private night.
// - With no Lately the #1 is the horizontal card (4A); with both it's one row (5A). At
//   accessibility sizes the row becomes a list.
// - A friend's profile: their #1 when they show it and you may see it (`profile_shelf`), and
//   Lately from the nights you can already see, "With you" on the ones you were at. No menu; a
//   tap opens the night. No card and no placeholder otherwise.
//
// Logic and copy: LoreCore's ProfileShelf.swift.

/// One night on the shelf, ready to draw.
struct ShelfNight: Identifiable, Equatable {
    let id: String
    let title: String
    /// Stored "yyyy-MM-dd".
    let day: String
    /// "2 stops · West Village", "With you".
    let detail: String?
    let photoURL: String?
    var withYou = false
}

// MARK: - Your profile

/// Your shelf, under the header on your own profile.
struct OwnProfileShelf: View {
    @ObservedObject var model: AppModel
    let photosByNight: [String: [String]]
    /// Screenshot screens: nothing loads or saves.
    var isPreview = false
    var visit = 0

    @ObservedObject private var store = TopNightVisibilityStore.shared
    @ObservedObject private var visibility = OwnNightVisibility.shared
    @State private var recap: ProfileV2NightID?
    @State private var share: ProfileV2NightID?
    @State private var error: String?

    /// Your #1: the first ranked night.
    private var topEvening: Evening? {
        model.db.eveningRank.lazy.compactMap { model.db.evenings[$0] }.first
    }

    private var top: ShelfNight? {
        guard store.shown, let ev = topEvening else { return nil }
        let area = ev.stopIds.lazy.compactMap { model.db.items[$0]?.area }
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return ShelfNight(id: ev.id, title: ev.title, day: ev.date,
                          detail: ProfileShelf.stopsLine(stops: ev.stopIds.count, area: area),
                          photoURL: photosByNight[ev.id]?.first)
    }

    private var timelineIds: [String] {
        profileTimelineNightIds(rankedIds: model.db.eveningRank, dates: model.db.evenings.mapValues(\.date))
    }

    private var lately: [ShelfNight] {
        let candidates = timelineIds.prefix(12).compactMap { id in
            model.db.evenings[id].map {
                ShelfCandidate(id: id, day: $0.date, isPrivate: visibility.isPrivate(id) == true)
            }
        }
        return ProfileShelf.lately(candidates, excluding: top?.id).compactMap { id in
            guard let ev = model.db.evenings[id] else { return nil }
            return ShelfNight(id: id, title: ev.title, day: ev.date,
                              detail: ProfileShelf.latelyDetail(stops: ev.stopIds.count, withYou: false),
                              photoURL: photosByNight[id]?.first)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            ProfileShelfView(top: top, lately: lately,
                             onOpen: { recap = ProfileV2NightID(value: $0) },
                             menu: ShelfMenu(onHide: hide, onShare: { share = ProfileV2NightID(value: $0) }))
            if !store.shown, topEvening != nil {
                HiddenTopNightLine { Task { await setShown(true) } }
                    .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceSM)
            }
            if let error {
                Text(error)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .tabSkyScrim()
                    .padding(.horizontal, Theme.pageEdge)
            }
        }
        .task(id: visit) {
            guard !isPreview else { return }
            await store.load()
        }
        .task(id: timelineIds.prefix(12).joined(separator: ",")) {
            guard !isPreview else { return }
            await visibility.load(Array(timelineIds.prefix(12)))
        }
        .sheet(item: $recap) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(get: { recap != nil }, set: { if !$0 { recap = nil } }))
        }
        .sheet(item: $share) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(get: { share != nil }, set: { if !$0 { share = nil } }),
                           opensShareCard: true)
        }
        .failureHaptic(error)
    }

    private func hide() {
        Task { await setShown(false) }
    }

    private func setShown(_ value: Bool) async {
        guard !isPreview else { return }
        error = nil
        let problem = await store.set(value)
        withAnimation { error = problem }
        UIAccessibility.post(notification: .announcement,
                             argument: problem ?? (value ? "Your #1 night is back" : ProfileShelf.hiddenLine))
    }
}

/// "Your #1 night is hidden · Show it": only you see it, in the card's place.
struct HiddenTopNightLine: View {
    let onShow: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceSM) { text; button }
            VStack(alignment: .leading, spacing: 0) { text; button }
        }
        .tabSkyScrim()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var text: some View {
        HStack(spacing: Theme.spaceXS) {
            Image(systemName: "eye.slash").font(Theme.caption).accessibilityHidden(true)
            Text(ProfileShelf.hiddenLine).font(Theme.meta)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(Theme.textSecondary)
    }

    private var button: some View {
        Button(action: onShow) {
            Text(ProfileShelf.showAgain)
                .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.accent)
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show your #1 night on your profile")
    }
}

// MARK: - Someone else's profile

/// Their #1 from the server. Nil: no card.
@MainActor
final class FriendTopNightModel: ObservableObject {
    @Published private(set) var top: ShelfTopNight?
    private let isPreview: Bool

    init(preview: ShelfTopNight?? = nil) {
        isPreview = preview != nil
        top = preview.flatMap { $0 }
    }

    func load(userId: String) async {
        guard !isPreview else { return }
        let found = await SupabaseAPI.shared.fetchProfileTopNight(userId: userId)
        guard !Task.isCancelled else { return }
        top = found
    }
}

/// A friend's shelf: their #1 (when shown and yours to see) and Lately from the nights you can
/// already see. No menu.
struct FriendProfileShelf: View {
    @ObservedObject var model: FriendProfileModel
    let myId: String?
    /// The nights you were both on (`nights_together`), for "With you".
    let togetherIds: [String]
    @StateObject private var topModel: FriendTopNightModel
    @State private var openNight: ProfileV2NightID?

    /// `preview`: screenshot screens (`.some(nil)` is no card); nothing loads.
    init(model: FriendProfileModel, myId: String?, togetherIds: [String], preview: ShelfTopNight?? = nil) {
        self.model = model
        self.myId = myId
        self.togetherIds = togetherIds
        _topModel = StateObject(wrappedValue: FriendTopNightModel(preview: preview))
    }

    private func nightId(_ post: FeedPost) -> String { post.nightId ?? post.id }

    private var top: ShelfNight? {
        guard let t = topModel.top else { return nil }
        let post = model.posts.first { nightId($0).lowercased() == t.id.lowercased() }
        return ShelfNight(id: t.id, title: t.title, day: t.day,
                          detail: ProfileShelf.stopsLine(stops: t.stops, area: t.area),
                          photoURL: post?.photosCoverFirst.first)
    }

    private var lately: [ShelfNight] {
        let me = myId?.lowercased()
        let together = Set(togetherIds.map { $0.lowercased() })
        let byId = Dictionary(model.posts.map { (nightId($0).lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let candidates = model.posts.map { ShelfCandidate(id: nightId($0), day: $0.nightDate ?? "") }
        return ProfileShelf.lately(candidates, excluding: top?.id).compactMap { id in
            guard let post = byId[id.lowercased()] else { return nil }
            let withYou = together.contains(id.lowercased())
                || (me != nil && post.tagged.contains { $0.id.lowercased() == me })
            return ShelfNight(id: id, title: post.title, day: post.nightDate ?? "",
                              detail: ProfileShelf.latelyDetail(stops: post.stops.count, withYou: withYou),
                              photoURL: post.photosCoverFirst.first, withYou: withYou)
        }
    }

    var body: some View {
        Group {
            if model.canSeeNights {
                ProfileShelfView(top: top, lately: lately, onOpen: { openNight = ProfileV2NightID(value: $0) },
                                 menu: nil)
            }
        }
        .task(id: "\(model.userId)|\(model.canSeeNights)") {
            guard model.canSeeNights else { return }
            await topModel.load(userId: model.userId)
        }
        .sheet(item: $openNight) { item in
            NightView(nightId: item.value)
        }
    }
}

// MARK: - The shelf

/// Your #1's two actions.
struct ShelfMenu {
    let onHide: () -> Void
    let onShare: (String) -> Void
}

/// The #1 and Lately, drawn by `ProfileShelf.layout`. Draws nothing when there's nothing.
struct ProfileShelfView: View {
    let top: ShelfNight?
    let lately: [ShelfNight]
    let onOpen: (String) -> Void
    /// Your own profile: the ••• and the long press. Nil on someone else's.
    let menu: ShelfMenu?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = ProfileShelf.layout(hasTop: top != nil, latelyCount: lately.count)
        if layout != ShelfLayout.none {
            Group {
                if typeSize.isAccessibilitySize {
                    list
                } else if layout == ShelfLayout.card, let top {
                    TopNightCard(night: top, menu: menu, onOpen: onOpen)
                        .padding(.horizontal, Theme.pageEdge)
                } else {
                    row
                }
            }
            .padding(.top, Theme.spaceMD)
        }
    }

    // MARK: Row (5A)

    private var row: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Theme.spaceMD) {
                if let top {
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        heading(ProfileShelf.topHeading)
                        ShelfTile(night: top, isTop: true, width: 124, menu: menu, onOpen: onOpen)
                    }
                    .tabSkyScrim()
                    if !lately.isEmpty {
                        // As tall as the row (the HStack is fixed to its ideal height).
                        Rectangle().fill(Theme.border).frame(width: 1).frame(maxHeight: .infinity)
                            .padding(.top, 28).padding(.bottom, 30)
                            .accessibilityHidden(true)
                    }
                }
                if !lately.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        heading(ProfileShelf.latelyHeading)
                        HStack(alignment: .top, spacing: Theme.spaceMD) {
                            ForEach(lately) { night in
                                ShelfTile(night: night, isTop: false, width: 104, menu: nil, onOpen: onOpen)
                            }
                        }
                    }
                    .tabSkyScrim()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Theme.pageEdge)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: List (accessibility sizes)

    private var list: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text(top == nil ? ProfileShelf.latelyHeading : ProfileShelf.listHeading)
                .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
                .accessibilityAddTraits(.isHeader)
            if let top {
                TopNightCard(night: top, menu: menu, onOpen: onOpen)
            }
            ForEach(lately) { night in
                ShelfListRow(night: night, onOpen: onOpen)
            }
        }
        .padding(.horizontal, Theme.pageEdge)
    }
}

/// Your #1 as the small dated card (4A): thumbnail, "#1 all time · Aug 2026", the title, and
/// "2 stops · West Village". On your own profile, ••• and a long press open Hide and Share.
struct TopNightCard: View {
    let night: ShelfNight
    let menu: ShelfMenu?
    let onOpen: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            Button { onOpen(night.id) } label: {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
                    : AnyLayout(HStackLayout(spacing: Theme.spaceMD))
                layout {
                    ShelfThumb(night: night, size: CGSize(width: 52, height: 52), badge: false)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: Theme.spaceXS) {
                            Image(systemName: "star.fill").font(Theme.caption).accessibilityHidden(true)
                            Text(fitted(ProfileShelf.cardLabel(day: night.day)))
                                .font(Theme.caption.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundColor(Theme.accent)
                        Text(night.title)
                            .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        if let detail = night.detail {
                            Text(fitted(detail))
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
                }
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ProfileShelf.topAccessibilityLabel(day: night.day, title: night.title))
            .accessibilityAddTraits(.isButton)
            .shelfContextMenu(menu, nightId: night.id)
            if let menu {
                ShelfMenuButton(menu: menu, nightId: night.id)
            }
        }
        .padding(.leading, Theme.spaceSM).padding(.vertical, Theme.spaceSM).padding(.trailing, Theme.spaceXS)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusMD)
    }

    /// One line at standard sizes; each part on its own line at accessibility sizes.
    private func fitted(_ line: String) -> String {
        typeSize.isAccessibilitySize ? ProfileShelf.stacked(line) : line
    }
}

/// One night in the row: a picture tile, then its date line, title and detail.
private struct ShelfTile: View {
    let night: ShelfNight
    let isTop: Bool
    let width: CGFloat
    let menu: ShelfMenu?
    let onOpen: (String) -> Void

    /// "#1 all time" over "Aug 2026" on the #1; "Dec 12" on a Lately night.
    private var dateLine: String {
        isTop ? ProfileShelf.stacked(ProfileShelf.cardLabel(day: night.day)) : (ProfileShelf.shortDay(night.day) ?? "")
    }

    var body: some View {
        Button { onOpen(night.id) } label: {
            VStack(alignment: .leading, spacing: Theme.spaceXS + 2) {
                ShelfThumb(night: night, size: CGSize(width: width, height: 76), badge: isTop)
                VStack(alignment: .leading, spacing: 1) {
                    Text(dateLine)
                        .font(Theme.caption.weight(isTop ? .semibold : .regular))
                        .foregroundColor(isTop ? Theme.accent : Theme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(night.title)
                        .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let detail = night.detail {
                        // "4 stops" over "Chelsea Market": the two don't fit on one line here.
                        Text(ProfileShelf.stacked(detail))
                            .font(Theme.caption).foregroundColor(night.withYou ? Theme.accent : Theme.textSecondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }
                }
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isTop
            ? ProfileShelf.topAccessibilityLabel(day: night.day, title: night.title)
            : ProfileShelf.latelyAccessibilityLabel(day: night.day, title: night.title, withYou: night.withYou))
        .accessibilityAddTraits(.isButton)
        .shelfContextMenu(menu, nightId: night.id)
        .overlay(alignment: .topTrailing) {
            if let menu {
                ShelfMenuButton(menu: menu, nightId: night.id, onPhoto: true)
            }
        }
    }
}

/// A Lately night at accessibility sizes: one full-width row with its photo, like the #1's card
/// above it. The list's heading already says "Lately", so the row starts with the date.
private struct ShelfListRow: View {
    let night: ShelfNight
    let onOpen: (String) -> Void

    var body: some View {
        Button { onOpen(night.id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                ShelfThumb(night: night, size: CGSize(width: 52, height: 52), badge: false)
                    .padding(.bottom, Theme.spaceXS)
                if let day = ProfileShelf.shortDay(night.day) {
                    Text(day)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(night.title)
                    .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = night.detail {
                    Text(detail)
                        .font(Theme.caption).foregroundColor(night.withYou ? Theme.accent : Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
            .padding(Theme.spaceSM)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusMD)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ProfileShelf.latelyAccessibilityLabel(day: night.day, title: night.title,
                                                                  withYou: night.withYou))
        .accessibilityAddTraits(.isButton)
    }
}

/// The night's cover, or a quiet tile with a moon when it has no photos. "#1" on the top night.
private struct ShelfThumb: View {
    let night: ShelfNight
    let size: CGSize
    let badge: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let url = night.photoURL {
                ProfilePhoto(url: url)
            } else {
                Theme.accentWash
                    .overlay { Image(systemName: "moon.stars").font(Theme.title3Sans).foregroundColor(Theme.accent) }
            }
            if badge {
                Text("#1")
                    .font(Theme.caption.weight(.bold)).foregroundColor(Theme.accent)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.background)
                    .cornerRadius(Theme.radiusSM)
                    .padding(6)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
        .accessibilityHidden(true)
    }
}

/// •••: Hide from my profile, Share this night.
private struct ShelfMenuButton: View {
    let menu: ShelfMenu
    let nightId: String
    /// Sits on the photo: a small backing so it reads on any picture.
    var onPhoto = false

    var body: some View {
        Menu {
            ShelfMenuItems(menu: menu, nightId: nightId)
        } label: {
            Image(systemName: "ellipsis")
                .font(Theme.body.weight(.semibold))
                .foregroundColor(onPhoto ? Theme.text : Theme.textSecondary)
                .frame(width: 28, height: 28)
                .background(onPhoto ? Theme.background.opacity(0.85) : Color.clear, in: Circle())
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(ProfileShelf.menuLabel)
    }
}

private struct ShelfMenuItems: View {
    let menu: ShelfMenu
    let nightId: String

    var body: some View {
        Button { menu.onHide() } label: { Label(ProfileShelf.hide, systemImage: "eye.slash") }
        Button { menu.onShare(nightId) } label: { Label(ProfileShelf.share, systemImage: "square.and.arrow.up") }
    }
}

private extension View {
    /// The same two actions on a long press, on your own #1 only.
    @ViewBuilder
    func shelfContextMenu(_ menu: ShelfMenu?, nightId: String) -> some View {
        if let menu {
            contextMenu { ShelfMenuItems(menu: menu, nightId: nightId) }
                .accessibilityAction(named: ProfileShelf.hide) { menu.onHide() }
                .accessibilityAction(named: ProfileShelf.share) { menu.onShare(nightId) }
        } else {
            self
        }
    }
}
