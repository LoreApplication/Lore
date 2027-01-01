import SwiftUI
import LoreCore

// A profile's Nights tab (Profile v2; Noah, Dec 23 2026: fewer, bigger photos, so it feels like
// your best nights and not a list). From the top:
//
// 1. Your #1 as one big photo card, "#1 all time" in the slow shimmer. Its ••• (or a long press)
//    has two things: Hide from my profile, and Share this night. Hidden, you get one quiet line,
//    "Your #1 night is hidden · Show it" (that's the Undo too). Friends see nothing at all.
// 2. Lately: your last 3 nights as photo cards you swipe, newest first, without the #1 and never
//    a private night. One alone is as wide as the page; at accessibility sizes they stack.
// 3. The calendar (it was last; Noah, Dec 28 2026).
// 4. The next couple of your ranked nights (the short night card, drawn by NightsView), then one "All nights" row that
//    opens the whole list, with its sort, search and filters, in a sheet. So the page stays short
//    however many nights there are.
// 5. Your Hall of Fame.
//
// A friend's Nights tab has the same pieces: their #1 when they show it and you may see it
// (`profile_shelf`), and the nights you can already see, "With you" on the ones you were at. No
// menu; a tap opens the night.
//
// The cards: NightPhotoCard.swift. Logic and copy: LoreCore's ProfileShelf.swift.

/// Spacing on the Nights tab: every card reaches as near the screen's edge as a night card, and
/// every section starts with the same small label.
enum NightsTabLook {
    static let edge = CGFloat(SpruceCard.screenEdge)
    static let labelEdge: CGFloat = 24
    static let sectionGap: CGFloat = 28
    static let underLabel: CGFloat = 10
}

/// "lately", "top nights", "your year": a section's label, as the Hall of Fame shelf draws its own.
struct NightsTabLabel: View {
    let title: String

    var body: some View {
        FaceliftSectionLabel(title: title, onSky: true)
            .padding(.horizontal, NightsTabLook.labelEdge)
            .padding(.top, NightsTabLook.sectionGap).padding(.bottom, NightsTabLook.underLabel)
    }
}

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

/// Your Nights tab, from your #1 down to your Hall of Fame.
struct OwnNightsTab: View {
    @ObservedObject var model: AppModel
    let photosByNight: [String: [String]]
    let coverControls: [String: NightCoverControl]
    let social: [String: NightSocialCounts]
    /// Screenshot screens: nothing loads or saves.
    var isPreview = false
    var visit = 0
    /// The night just logged, which the page scrolls to (`ProfileScrollID.night`).
    var landed: String? = nil

    @ObservedObject private var store = TopNightVisibilityStore.shared
    @ObservedObject private var visibility = OwnNightVisibility.shared
    @State private var recap: ProfileV2NightID?
    @State private var share: ProfileV2NightID?
    @State private var onlyMe: OnlyMeRequest?
    @State private var showsAll = false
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

    /// Your nights still in the library, best first.
    private var rankedIds: [String] { model.db.eveningRank.filter { model.db.evenings[$0] != nil } }

    /// The calendar's nights, newest first.
    private var calendarNights: [CalendarNight] {
        timelineIds.compactMap { id in
            model.db.evenings[id].map { CalendarNight(id: id, day: $0.date, title: $0.title) }
        }
    }

    var body: some View {
        let top = self.top
        let lately = self.lately
        let rows = ProfileShelf.topRows(rankedIds: rankedIds, topId: top?.id, lately: lately.map(\.id), landed: landed)
        VStack(alignment: .leading, spacing: 0) {
            if let top {
                TopNightHero(night: top, fresh: model.justAdded == top.id,
                             menu: ShelfMenu(onHide: hide,
                                             onShare: visibility.hidesSharing(top.id) ? nil : { share = ProfileV2NightID(value: $0) },
                                             onOnlyMe: { onlyMe = $0 }),
                             onOpen: open)
                    .profileScrollTarget(.night(top.id))
            }
            if !store.shown, topEvening != nil {
                HiddenTopNightLine { Task { await setShown(true) } }
                    .padding(.horizontal, NightsTabLook.labelEdge).padding(.top, Theme.spaceMD)
            }
            if let error { problemLine(error) }
            LatelySection(nights: lately, landed: rows.nightIds.isEmpty ? landed : nil, onOpen: open)
            uploadLines(besides: rows.nightIds, shown: [top?.id].compactMap { $0 } + lately.map(\.id))
            NightsTabLabel(title: ProfileShelf.calendarHeading())
            NightsCalendarView(nights: calendarNights, onOpen: open)
                .padding(.horizontal, Theme.pageEdge)
            // The next few in the ranking. NightsView draws them, so each card keeps its share,
            // edit, re-rank and "Who was there?".
            NightsView(model: model, photosByNight: photosByNight, coverControls: coverControls, social: social,
                       timeline: true,
                       topRows: NightsTopRows(nightIds: rows.nightIds, total: rankedIds.count,
                                              hasMore: rows.hasMore, onAll: { showsAll = true }))
            OwnHallOfFameShelf(model: model, photosByNight: photosByNight, isPreview: isPreview, visit: visit)
        }
        .padding(.top, Theme.spaceMD)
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
                           isPresented: Binding(get: { recap != nil }, set: { if !$0 { recap = nil } }),
                           openingPhoto: photosByNight[item.value]?.first)
        }
        .sheet(item: $share) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(get: { share != nil }, set: { if !$0 { share = nil } }),
                           opensShareCard: true, openingPhoto: photosByNight[item.value]?.first)
        }
        .onlyMeSwitch($onlyMe, model: model)
        .sheet(isPresented: $showsAll) {
            // NightsView has its own heading ("every night", 42 nights).
            AllNightsSheet(title: "") {
                NightsView(model: model, photosByNight: photosByNight, coverControls: coverControls, social: social,
                           timeline: true)
            }
        }
        .failureHaptic(error)
    }

    private func open(_ nightId: String) { recap = ProfileV2NightID(value: nightId) }

    private func problemLine(_ text: String) -> some View {
        Text(text)
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .tabSkyScrim()
            .padding(.horizontal, NightsTabLook.labelEdge).padding(.top, Theme.spaceSM)
    }

    /// "Uploading 2 photos…" or the retry for the photo cards' nights. A night with its own row
    /// has the line there. Usually nothing.
    private func uploadLines(besides rowIds: [String], shown: [String]) -> some View {
        ForEach(shown.filter { !rowIds.contains($0) }, id: \.self) { id in
            StopPhotoRetryBanner(nightId: id)
                .padding(.horizontal, NightsTabLook.edge).padding(.top, Theme.spaceSM)
        }
    }

    private func hide() {
        Task { await setShown(false) }
    }

    private func setShown(_ value: Bool) async {
        guard !isPreview else { return }
        error = nil
        let problem = await store.set(value)
        withAnimation(Facelift.Motion.quick) { error = problem }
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

/// A friend's Nights tab: their #1 (when shown and yours to see), then the nights you can already
/// see. No menu.
struct FriendNightsTab: View {
    @ObservedObject var model: FriendProfileModel
    let firstName: String
    let myId: String?
    /// The nights you were both on (`nights_together`), for "With you".
    let togetherIds: [String]
    let showScores: Bool
    /// Screenshot screens: their Hall of Fame, given up front.
    var hallOfFame: [SBHallOfFameNight]? = nil
    @StateObject private var topModel: FriendTopNightModel
    @State private var openNight: ProfileV2NightID?
    @State private var showsAll = false

    /// `preview`: screenshot screens (`.some(nil)` is no card); nothing loads.
    init(model: FriendProfileModel, firstName: String, myId: String?, togetherIds: [String], showScores: Bool,
         preview: ShelfTopNight?? = nil, hallOfFame: [SBHallOfFameNight]? = nil) {
        self.hallOfFame = hallOfFame
        self.model = model
        self.firstName = firstName
        self.myId = myId
        self.togetherIds = togetherIds
        self.showScores = showScores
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

    /// Each loaded night's place, by post id. Their #1 comes from the server, so when it's on the
    /// page but past the nights loaded so far, theirs start at 2.
    private func ranks(top: ShelfNight?) -> [String: Int] {
        let ranked = friendRankedPosts(model.posts)
        let missing = top.map { t in !ranked.contains { nightId($0.post).lowercased() == t.id.lowercased() } } ?? false
        return Dictionary(ranked.map { ($0.post.id, $0.rank + (missing ? 1 : 0)) }, uniquingKeysWith: { first, _ in first })
    }

    private func topRows(top: ShelfNight?, lately: [ShelfNight]) -> TopRows {
        ProfileShelf.topRows(rankedIds: friendRankedPosts(model.posts).map { nightId($0.post) }, topId: top?.id,
                             lately: lately.map(\.id))
    }

    var body: some View {
        let top = model.canSeeNights ? self.top : nil
        let lately = model.canSeeNights ? self.lately : []
        let rows = topRows(top: top, lately: lately)
        let ranks = self.ranks(top: top)
        VStack(alignment: .leading, spacing: 0) {
            if let top {
                TopNightHero(night: top, fresh: false, menu: nil, onOpen: open)
            }
            LatelySection(nights: lately, landed: nil, onOpen: open)
            if model.nightsLoading && model.posts.isEmpty {
                ScreenLoading(screen: .nights, padding: Theme.spaceXL)
            }
            if !model.nights.isEmpty {
                NightsTabLabel(title: ProfileShelf.calendarHeading(friendFirstName: firstName))
                NightsCalendarView(nights: model.nights.map { CalendarNight(id: $0.id, day: $0.date, title: $0.title) },
                                   onOpen: open)
                    .padding(.horizontal, Theme.pageEdge)
            }
            if !rows.nightIds.isEmpty {
                NightsTabLabel(title: ProfileShelf.topRowsHeading)
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    ForEach(posts(rows.nightIds)) { post in card(post, ranks: ranks) }
                }
                .padding(.horizontal, Theme.pageEdge)
            }
            if rows.hasMore || (model.moreToLoad && !model.posts.isEmpty) {
                AllNightsRow(count: allNightsCount) { showsAll = true }
                    .padding(.horizontal, NightsTabLook.edge).padding(.top, Theme.spaceMD)
            }
            if model.posts.isEmpty && top == nil && !model.nightsLoading {
                ScreenEmpty(screen: .nights, line: FriendProfileCopy.noNights, padding: Theme.spaceXL)
            }
            // Their marked nights you can read (#358).
            FriendHallOfFameShelf(model: model, preview: hallOfFame)
        }
        .loaderFades(model.nightsLoading && model.posts.isEmpty)
        .padding(.top, Theme.spaceMD)
        .task(id: "\(model.userId)|\(model.canSeeNights)") {
            guard model.canSeeNights else { return }
            await topModel.load(userId: model.userId)
        }
        .fullScreenCover(item: $openNight) { item in
            FriendNightPage(nightId: item.value, loaded: model.post(nightId: item.value),
                            onChange: { model.update($0) })
        }
        .sheet(isPresented: $showsAll) {
            AllNightsSheet(title: ProfileShelf.allNights) { timeline(ranks: ranks) }
        }
    }

    private func open(_ nightId: String) { openNight = ProfileV2NightID(value: nightId) }

    /// "41 nights", or "41+ nights" while more are still to load.
    private var allNightsCount: String {
        model.moreToLoad ? "\(model.posts.count)+ nights" : countWord(model.posts.count, "night")
    }

    private func posts(_ ids: [String]) -> [FeedPost] {
        ids.compactMap { id in model.posts.first { nightId($0) == id } }
    }

    private func card(_ post: FeedPost, ranks: [String: Int]) -> some View {
        FriendNightCard(post: model.binding(for: post), rank: ranks[post.id] ?? 0, showScores: showScores)
            // Layout spruce-up 2: 6 pt from the screen's edge.
            .spruceCardBleed()
    }

    /// Every night of theirs, newest first; more load as you reach the end.
    private func timeline(ranks: [String: Int]) -> some View {
        NightListStack(count: model.posts.count, spacing: Theme.spaceMD) {
            ForEach(model.posts) { post in
                card(post, ranks: ranks)
                    .onAppear { model.loadMoreIfNeeded(after: post) }
            }
            if model.loadingMore {
                LineLoader().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceSM)
            } else if model.loadMoreFailed {
                Button("Couldn't load more nights. Tap to retry.") { model.loadMore() }
                    .font(Theme.caption)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, Theme.spaceSM)
            }
        }
        .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceSM)
    }
}

// MARK: - The pieces

/// Your #1's actions.
struct ShelfMenu {
    let onHide: () -> Void
    /// Nil while it is Only me.
    let onShare: ((String) -> Void)?
    var onOnlyMe: ((OnlyMeRequest) -> Void)? = nil
}

/// The #1: a photo card as wide as the page and as tall as it is wide, "#1 all time" shimmering in
/// its corner. On your own profile, ••• and a long press open Hide and Share.
struct TopNightHero: View {
    let night: ShelfNight
    let fresh: Bool
    let menu: ShelfMenu?
    let onOpen: (String) -> Void
    @ObservedObject private var visibility = OwnNightVisibility.shared

    var body: some View {
        Button { FaceliftHaptics.play(.open); onOpen(night.id) } label: {
            NightPhotoCard(photoURL: night.photoURL, title: night.title,
                           detail: ProfileShelf.topDetail(day: night.day, detail: night.detail),
                           size: .hero, fresh: fresh, nightId: night.id)
                .overlay(alignment: .topLeading) {
                    PhotoChip { ShimmerText(text: ProfileShelf.rankLabel) }
                        .padding(Theme.spaceLG)
                }
        }
        .buttonStyle(.pressResponse)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ProfileShelf.topAccessibilityLabel(day: night.day, title: night.title)
                            + visibility.spokenSuffix(night.id))
        .accessibilityAddTraits(.isButton)
        .shelfContextMenu(menu, nightId: night.id)
        .overlay(alignment: .topTrailing) {
            if let menu {
                ShelfMenuButton(menu: menu, nightId: night.id).padding(Theme.spaceSM)
            }
        }
        .padding(.horizontal, NightsTabLook.edge)
    }
}

/// Lately, drawn by `ProfileShelf.latelyLook`. Nothing at all with no nights.
struct LatelySection: View {
    let nights: [ShelfNight]
    /// The night just logged, when this is where the page shows it.
    let landed: String?
    let onOpen: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let look = ProfileShelf.latelyLook(count: nights.count, accessibilitySize: typeSize.isAccessibilitySize)
        if look != LatelyLook.none {
            VStack(alignment: .leading, spacing: 0) {
                NightsTabLabel(title: ProfileShelf.latelyHeading)
                if look == LatelyLook.swipe {
                    swipe
                } else {
                    VStack(spacing: Theme.spaceMD) {
                        ForEach(nights) { night in
                            if typeSize.isAccessibilitySize, let landed, isLanded(night) {
                                card(night, size: .wide).profileScrollTarget(.night(landed))
                            } else {
                                card(night, size: .wide)
                            }
                        }
                    }
                    .padding(.horizontal, NightsTabLook.edge)
                }
            }
            .id(scrollID)
        }
    }

    private func isLanded(_ night: ShelfNight) -> Bool { night.id.lowercased() == landed?.lowercased() }

    /// The page scrolls to the whole section: the night is one of its cards. At the accessibility
    /// sizes the cards stack taller than the screen, so there it scrolls to the night's own card.
    private var scrollID: ProfileScrollID {
        if let landed, !typeSize.isAccessibilitySize, nights.contains(where: isLanded) { return .night(landed) }
        return .lately
    }

    private var swipe: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Theme.spaceSM) {
                ForEach(nights) { night in
                    // Two thirds of the page, so the next card always shows.
                    card(night, size: .tall)
                        .containerRelativeFrame(.horizontal) { length, _ in min(length * 0.66, 300) }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, NightsTabLook.edge)
        }
        .scrollTargetBehavior(.viewAligned)
    }

    private func card(_ night: ShelfNight, size: NightPhotoCard.Size) -> some View {
        Button { FaceliftHaptics.play(.open); onOpen(night.id) } label: {
            NightPhotoCard(photoURL: night.photoURL, title: night.title,
                           detail: ProfileShelf.latelyLine(day: night.day, detail: night.detail), size: size,
                           nightId: night.id)
        }
        .buttonStyle(.pressResponse)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ProfileShelf.latelyAccessibilityLabel(day: night.day, title: night.title,
                                                                  withYou: night.withYou))
        .accessibilityAddTraits(.isButton)
    }
}

/// "all nights · 42 nights ›" under the few ranked nights: opens every night in a sheet.
struct AllNightsRow: View {
    /// "42 nights".
    let count: String
    let onOpen: () -> Void

    var body: some View {
        Button(action: { FaceliftHaptics.play(.open); onOpen() }) {
            HStack(spacing: Theme.spaceSM) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                        title
                        Spacer(minLength: Theme.spaceSM)
                        countText
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        countText
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "chevron.right")
                    .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            }
            .padding(.horizontal, NightsTabLook.labelEdge - NightsTabLook.edge).padding(.vertical, Theme.spaceMD)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .spruceNightCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressResponse)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ProfileShelf.allNights), \(count)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("nights.all")
    }

    private var title: some View {
        Text(SpruceTitle.text(ProfileShelf.allNights))
            .font(Facelift.Fonts.section).foregroundColor(Theme.text)
            // The italic's last letter leans past its advance.
            .padding(.trailing, Theme.spaceXS)
    }

    private var countText: some View {
        Text(count).font(Facelift.Fonts.label).foregroundColor(Theme.textSecondary)
    }
}

/// Every night, in a sheet of its own: the profile stays short, and a long history scrolls in a
/// list that is lazy by itself.
struct AllNightsSheet<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { content() }
                .background(Theme.background.ignoresSafeArea())
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { dismiss() }.foregroundColor(Theme.accent)
                    }
                }
        }
        // A face tapped on a card opens over this sheet, not under it.
        .friendProfileHost()
    }
}

/// •••: Hide from my profile, Share this night.
private struct ShelfMenuButton: View {
    let menu: ShelfMenu
    let nightId: String

    var body: some View {
        Menu {
            ShelfMenuItems(menu: menu, nightId: nightId)
        } label: {
            // Dark glass, so it reads on any picture.
            FaceliftCircle(symbol: "ellipsis", glass: true)
        }
        .accessibilityLabel(ProfileShelf.menuLabel)
    }
}

private struct ShelfMenuItems: View {
    let menu: ShelfMenu
    let nightId: String

    var body: some View {
        Button { menu.onHide() } label: { Label(ProfileShelf.hide, systemImage: "eye.slash") }
        if let onShare = menu.onShare {
            Button { onShare(nightId) } label: { Label(ProfileShelf.share, systemImage: "square.and.arrow.up") }
        }
        if let onOnlyMe = menu.onOnlyMe { OnlyMeMenuItem(nightId: nightId, ask: onOnlyMe) }
    }
}

private extension View {
    /// The same two actions on a long press, on your own #1 only.
    @ViewBuilder
    func shelfContextMenu(_ menu: ShelfMenu?, nightId: String) -> some View {
        if let menu {
            contextMenu { ShelfMenuItems(menu: menu, nightId: nightId) }
                .accessibilityAction(named: ProfileShelf.hide) { menu.onHide() }
                .accessibilityActions {
                    if let onShare = menu.onShare { Button(ProfileShelf.share) { onShare(nightId) } }
                }
        } else {
            self
        }
    }
}
