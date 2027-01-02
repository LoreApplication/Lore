import SwiftUI
import UIKit
import LoreCore

// Pieces of the nights-first Profile (approved redesign, Dec 12) and of a friend's profile:
// the header buttons, the stats strip, the badges row, the pinned tab bar, the line over the
// nights list, a night card's route, stub, photos and footer, and the Together card.

// MARK: - Scrolling and sheets

/// Scroll anchors on Profile.
enum ProfileScrollID: Hashable {
    case top
    /// All of Profile v2's Nights tab.
    case nights
    /// Lately, on Profile v2's Nights tab.
    case lately
    /// A night's card, or the #1 hero for the #1 night.
    case night(String)
}

/// What the header's buttons open on Profile.
enum ProfileHeaderSheet: String, Identifiable {
    case wantToTry, settings
    var id: String { rawValue }
}

/// Likes and comments on one night.
struct NightSocialCounts: Equatable {
    var likes: Int
    var comments: Int
}

// MARK: - Header button

/// An icon button in the app header: a grey glyph (round 3: the accent is kept for the one
/// primary action), with a 44 pt tap area. `dot` adds a small accent dot up and to the right of the glyph (the gear's
/// "follow requests waiting").
struct HeaderCircleButton: View {
    let symbol: String
    let label: String
    var dot: Bool = false
    let action: () -> Void

    /// The dot: 4 pt across at every text size, its centre this far from the button's centre.
    static let dotSize: CGFloat = 4
    static let dotOffset = CGSize(width: 7.2, height: -7.6)

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.title.weight(.regular))
                // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundColor(Theme.textSecondary)
                .frame(width: 36, height: 36)
                .clipShape(Circle())
                .overlay {
                    if dot {
                        Circle().fill(Theme.accent)
                            .frame(width: Self.dotSize, height: Self.dotSize)
                            .offset(Self.dotOffset)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The follow-request dot on the Settings gear shows while any request is waiting.
func showsFollowRequestDot(_ count: Int) -> Bool {
    count > 0
}

/// The gear's VoiceOver label: "Settings", or "Settings, 2 follow requests" while the dot shows.
func settingsButtonLabel(followRequests count: Int) -> String {
    guard showsFollowRequestDot(count) else { return "Settings" }
    return "Settings, \(count) follow \(count == 1 ? "request" : "requests")"
}

// MARK: - Stats strip

/// Nights, Spots, Best night and Week streak on one line. At accessibility sizes a 2 x 2 grid,
/// where four across would cut the labels.
struct ProfileStatsStrip: View {
    let cells: [ProfileStatCell]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if profileStatsStripIsGrid(at: typeSize) {
                Grid(horizontalSpacing: 0, verticalSpacing: Theme.spaceMD) {
                    ForEach(Array(stride(from: 0, to: cells.count, by: 2)), id: \.self) { start in
                        GridRow {
                            ForEach(start..<min(start + 2, cells.count), id: \.self) { i in
                                cell(cells[i])
                            }
                        }
                    }
                }
                .padding(.vertical, Theme.spaceSM)
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { i, c in
                        if i > 0 {
                            Rectangle().fill(Theme.border).frame(width: 1).padding(.vertical, 2)
                        }
                        cell(c)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, Theme.spaceSM)
            }
        }
        .frame(maxWidth: .infinity)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }

    private func cell(_ c: ProfileStatCell) -> some View {
        VStack(spacing: 1) {
            HStack(spacing: 3) {
                if c.flame {
                    Image(systemName: "flame").font(Theme.body).foregroundColor(Theme.accent)
                }
                Text(c.value)
                    .font(Theme.title).foregroundColor(Theme.text)
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            Text(c.label)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.spaceXS)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(c.accessibilityLabel)
    }
}

/// The stats strip is a 2 x 2 grid at accessibility sizes, one line otherwise.
func profileStatsStripIsGrid(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

// MARK: - Badges

/// Earned badges as a row of medals. Tapping it opens every badge with its tier and progress.
struct ProfileBadgesRow: View {
    let badges: [BadgeProgress]
    /// The New Year's Eve 2026 badge, first (`NewYearsBadge`).
    var newYears = false
    @State private var showAll = false
    @ScaledMetric(relativeTo: .caption) private var itemWidth: CGFloat = 74

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Theme.spaceSM) {
                if newYears {
                    VStack(spacing: Theme.spaceXS) {
                        NYEBadgeMedal()
                        Text(NewYearsBadge.shortName)
                            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(width: itemWidth)
                }
                ForEach(badges, id: \.kind) { badge in
                    VStack(spacing: Theme.spaceXS) {
                        if let tier = badge.tier {
                            BadgeMedal(kind: badge.kind, tier: tier)
                        }
                        Text(badge.kind.displayName)
                            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(width: itemWidth)
                }
            }
            .padding(.horizontal, Theme.spaceLG)
            .contentShape(Rectangle())
            .onTapGesture { showAll = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Badges: " + ((newYears ? [NewYearsBadge.name] : []) + badges.map { b in
            [b.kind.displayName, b.tier?.displayName].compactMap { $0 }.joined(separator: " ")
        }).joined(separator: ", "))
        .accessibilityHint("Shows every badge")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { showAll = true }
        .sheet(isPresented: $showAll) {
            BadgesGridSheet(badges: badges, newYears: newYears, isPresented: $showAll)
        }
    }
}

/// Every earned badge: two to a row, one at accessibility sizes (the grid that used to sit on
/// Profile).
struct BadgesGridSheet: View {
    let badges: [BadgeProgress]
    var newYears = false
    @Binding var isPresented: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let perRow = typeSize.isAccessibilitySize ? 1 : 2
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.spaceSM) {
                    if newYears { NYEBadgeTile() }
                    Grid(horizontalSpacing: Theme.spaceSM, verticalSpacing: Theme.spaceSM) {
                        ForEach(Array(stride(from: 0, to: badges.count, by: perRow)), id: \.self) { start in
                            GridRow {
                                ForEach(badges[start..<min(start + perRow, badges.count)], id: \.kind) { badge in
                                    BadgeTile(badge: badge)
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Badges")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
        }
    }
}

// MARK: - Tab bar

/// Nights | Spots | Map | Stats, pinned under the header while the page scrolls. Equal widths
/// at standard sizes. At accessibility sizes one row ran off the page ("Nights 24 Spots 61
/// M…"), so the tabs go two to a row (`profileTabRows`) and every label shows whole.
///
/// `topInset` is room above the tabs, drawn on the bar's own opaque ground. Padding outside
/// the bar left a see-through strip between the header and the pinned tabs that scrolled
/// content showed through.
struct ProfileTabBar: View {
    let tabs: [ProfileTab]
    @Binding var selection: ProfileTab
    var counts: [ProfileTab: Int] = [:]
    var topInset: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if profileTabsTwoLine(at: typeSize) {
                VStack(spacing: 0) {
                    ForEach(Array(profileTabRows(tabs).enumerated()), id: \.offset) { _, row in
                        HStack(spacing: Theme.spaceSM) {
                            ForEach(row) { tab in
                                button(tab, twoLine: true).frame(maxWidth: .infinity)
                            }
                            // A short last row keeps the columns lined up.
                            ForEach(0..<max(0, 2 - row.count), id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.spaceSM)
            } else {
                HStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        button(tab, twoLine: false).frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, Theme.spaceSM)
            }
        }
        .padding(.top, topInset)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }

    private func button(_ tab: ProfileTab, twoLine: Bool) -> some View {
        let selected = tab == selection
        let count = counts[tab]
        return Button(action: { selection = tab }) {
            label(tab, count: count, twoLine: twoLine)
                .foregroundColor(selected ? Theme.text : Theme.textSecondary)
                .padding(.top, Theme.spaceMD).padding(.bottom, Theme.spaceMD)
                .overlay(alignment: .bottom) {
                    Capsule().fill(selected ? Theme.accent : Color.clear).frame(height: 3)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.accessibilityLabel(count: count))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    /// "Nights 24" on one line; in a two-line bar's half-width cell, the count goes under the
    /// name when the two don't fit side by side.
    @ViewBuilder
    private func label(_ tab: ProfileTab, count: Int?, twoLine: Bool) -> some View {
        let title = Text(tab.title).font(Theme.body).fontWeight(.semibold)
        let number = count.map { Text("\($0)").font(Theme.caption).monospacedDigit() }
        if twoLine {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    title
                    number
                }
                .lineLimit(1).fixedSize()
                VStack(spacing: 0) {
                    title.lineLimit(1).minimumScaleFactor(0.7)
                    number.lineLimit(1)
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                title
                number
            }
            .lineLimit(1)
            .fixedSize()
        }
    }
}

/// The tab bar goes two to a row at accessibility sizes, where four equal tabs would cut labels.
func profileTabsTwoLine(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

// MARK: - Nights list line

/// "Your #1 is up top · 23 more", then the sort ("Best first") and search. At large sizes the
/// controls go under the line.
struct NightsListMeta: View {
    let text: String
    @Binding var order: ProfileNightsOrder
    let onSearch: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceSM) {
                label
                Spacer(minLength: Theme.spaceSM)
                controls
            }
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                label
                HStack(spacing: Theme.spaceSM) { controls }
            }
        }
    }

    private var label: some View {
        Text(text)
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var controls: some View {
        Menu {
            Picker("Sort", selection: $order) {
                ForEach(ProfileNightsOrder.allCases) { o in
                    Text(o.title).tag(o)
                }
            }
        } label: {
            HStack(spacing: Theme.spaceXS) {
                Image(systemName: "arrow.up.arrow.down")
                Text(order.title).lineLimit(1).fixedSize()
            }
            .font(Theme.caption.weight(.semibold))
            .foregroundColor(Theme.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Sort, \(order.title)")
        Button(action: onSearch) {
            Image(systemName: "magnifyingglass")
                .font(Theme.body.weight(.semibold))
                .foregroundColor(Theme.accent)
                .minTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search nights")
    }
}

// MARK: - Night card parts

/// The route on a night card or the hero: "8 PM  Los Tacos No. 1 → High Line → Dante ★". It
/// wraps between stops at large text. VoiceOver reads it once, without the arrows.
struct RouteLine: View {
    let start: Int?
    let stops: [RouteStop]
    /// On the hero's photo: white stop names. (The hero draws in dark mode's inks, so the
    /// accent there is the light rose.)
    var onPhoto: Bool = false
    @ScaledMetric(relativeTo: .caption) private var gap: CGFloat = 3.5

    private enum Part {
        case time(String)
        case stop(RouteStop)
    }

    var body: some View {
        let parts: [Part] = (start.map { [Part.time(routeStartTime($0))] } ?? []) + stops.map { Part.stop($0) }
        let joins: [ItineraryLine.RouteFlow.Join] = parts.indices.map { i in
            guard i > 0 else { return .glue }
            if case .time(_) = parts[i - 1] { return .space }
            return .arrow
        }
        ItineraryLine.RouteFlow(joins: joins, gap: gap) {
            ForEach(parts.indices, id: \.self) { i in
                if i > 0 { separator(joins[i]) }
                text(parts[i]).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(Theme.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(routeSpokenLabel(start: start.map(routeStartTime), stops: stops))
    }

    private var timeInk: Color { Theme.accent }
    private var stopInk: Color { onPhoto ? Theme.onScrim.opacity(0.92) : Theme.text }

    private func text(_ part: Part) -> Text {
        switch part {
        case .time(let time):
            return Text(time).fontWeight(.semibold).foregroundColor(timeInk)
        case .stop(let stop):
            let name = Text(stop.name).foregroundColor(stopInk)
            guard stop.starred else { return name }
            return name + Text(" ") + Text(Image(systemName: "star.fill")).foregroundColor(timeInk)
        }
    }

    @ViewBuilder private func separator(_ join: ItineraryLine.RouteFlow.Join) -> some View {
        switch join {
        case .arrow:
            Text("→").foregroundColor(timeInk).fixedSize()
        case .dot, .glue, .space:
            Color.clear.frame(width: 0, height: 0)
        }
    }
}

/// The score on a night card: a small ticket stub with a notch out of each side, tinted with
/// its band, the band's label under it. While scores are locked the label sits in the stub.
struct ScoreStub: View {
    let content: ScorePillContent
    @ScaledMetric(relativeTo: .title) private var width: CGFloat = 56
    @ScaledMetric(relativeTo: .title) private var height: CGFloat = 52
    @ScaledMetric(relativeTo: .title) private var notch: CGFloat = 5

    var body: some View {
        let band = content.band
        let number = content.hidden ? nil : content.score.map { String(format: "%.1f", $0) }
        VStack(spacing: Theme.spaceXS) {
            Group {
                if let number {
                    Text(number)
                        .font(Theme.score)
                        .monospacedDigit()
                        .lineLimit(1).fixedSize()
                } else {
                    Text(content.text)
                        .font(Theme.caption).fontWeight(.semibold)
                        .multilineTextAlignment(.center)
                        .fixedSize()
                }
            }
            .foregroundColor(band.color)
            .padding(.horizontal, notch + Theme.spaceXS)
            .frame(minWidth: width, minHeight: height)
            .background(TicketNotchShape(notchFraction: 0.5, notchRadius: notch, cornerRadius: 9)
                .fill(band.color.opacity(0.11)))
            if number != nil {
                Text(band.label)
                    .font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(band.color)
                    .lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.score == nil ? "Not scored yet"
                            : ticketAccessibilityLabel(score: content.score, scoresVisible: !content.hidden,
                                                       bandLabel: band.label))
    }
}

/// A rounded rectangle with a half-circle notch out of each side, `notchFraction` of the way
/// down: the night card's stub and the hero's ticket.
struct TicketNotchShape: Shape {
    var notchFraction: CGFloat
    var notchRadius: CGFloat
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let body = RoundedRectangle(cornerRadius: cornerRadius).path(in: rect)
        let y = rect.minY + rect.height * notchFraction
        let d = notchRadius * 2
        let left = Path(ellipseIn: CGRect(x: rect.minX - notchRadius, y: y - notchRadius, width: d, height: d))
        let right = Path(ellipseIn: CGRect(x: rect.maxX - notchRadius, y: y - notchRadius, width: d, height: d))
        return body.subtracting(left).subtracting(right)
    }
}

/// Up to four photos, "+N" over the last for the rest. A tap opens them full screen.
struct NightThumbsRow: View {
    let urls: [String]
    /// "Set as cover" in the pager, on your own nights.
    var cover: NightCoverControl? = nil
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 58
    @State private var opened: PhotoPage? = nil

    var body: some View {
        let thumbs = NightThumbs(photoCount: urls.count)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(0..<thumbs.shown, id: \.self) { i in
                    Button { opened = PhotoPage(index: i) } label: {
                        ProfilePhoto(url: urls[i], tile: size)
                            .frame(width: size, height: size)
                            .overlay {
                                if i == thumbs.shown - 1 && thumbs.more > 0 {
                                    ZStack {
                                        Theme.scrim
                                        Text("+\(thumbs.more)")
                                            .font(Theme.body).fontWeight(.semibold)
                                            .foregroundColor(Theme.onScrim)
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .contentShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(i == thumbs.shown - 1 && thumbs.more > 0
                                        ? "Photo \(i + 1) of \(urls.count), \(thumbs.more) more"
                                        : "Photo \(i + 1) of \(urls.count)")
                }
            }
        }
        .fullScreenCover(item: $opened) { page in
            PhotoPagerView(urls: urls, startIndex: page.index, cover: cover)
        }
    }
}

/// A photo from a URL, filling its frame; a quiet fill while it loads or if it can't.
struct ProfilePhoto: View {
    let url: String?
    /// The longer side of a small frame it fills (`CachedImage`).
    var tile: CGFloat? = nil

    var body: some View {
        Color.clear
            .overlay {
                if let url, let u = URL(string: url) {
                    CachedImage(url: u, tile: tile) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        case .failure:
                            // A night photo link that ran out: the screen signs its photos again.
                            Theme.border.onAppear { SignedPhotoFailure.report(url) }
                        default:
                            Theme.border
                        }
                    }
                } else {
                    Theme.border
                }
            }
            .clipped()
    }
}

/// Under a night card: likes, comments, and the card's own actions on the trailing edge.
struct NightCardFooter<Actions: View>: View {
    let rank: Int?
    let likes: Int
    let comments: Int
    @ViewBuilder var actions: () -> Actions
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.border).frame(height: 1)
                .padding(.horizontal, -nightCardPadding)
            HStack(spacing: Theme.spaceMD) {
                // Lined up with the title; a stacked card (accessibility sizes) has no indent.
                if let rank, !nightCardStacks(at: typeSize) {
                    NightRankColumn(rank: rank).hidden().accessibilityHidden(true)
                }
                HStack(spacing: Theme.spaceSM) {
                    Image(systemName: "heart")
                    Text("\(likes)").monospacedDigit()
                    Image(systemName: "bubble.left").padding(.leading, Theme.spaceXS)
                    Text("\(comments)").monospacedDigit()
                }
                .font(Theme.caption.weight(.semibold))
                .foregroundColor(Theme.textSecondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(likes) \(likes == 1 ? "like" : "likes"), "
                                    + "\(comments) \(comments == 1 ? "comment" : "comments")")
                Spacer(minLength: 0)
                actions()
            }
        }
        .padding(.top, Theme.spaceMD)
        .padding(.bottom, -Theme.spaceSM)
    }
}

// MARK: - Empty and locked cards

/// A grey stand-in for a night card behind a private account.
struct SkeletonNightCard: View {
    var body: some View {
        HStack(alignment: .top, spacing: Theme.spaceMD) {
            RoundedRectangle(cornerRadius: Theme.radiusSM).fill(Theme.border)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Capsule().fill(Theme.border).frame(height: 14).frame(maxWidth: 200)
                Capsule().fill(Theme.border).frame(height: 10).frame(maxWidth: 130)
            }
            Spacer(minLength: 0)
            RoundedRectangle(cornerRadius: Theme.radiusMD).fill(Theme.border)
                .frame(width: 56, height: 52)
        }
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .opacity(0.6)
        .accessibilityHidden(true)
    }
}

/// "Tag Lee when you go out": on a friend's profile with no nights out together yet.
struct TagFriendCard: View {
    let name: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spaceMD) {
            Image(systemName: "person.2").font(Theme.body).foregroundColor(Theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Tag \(name) when you go out")
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Nights you tag \(name) in count toward nights out together.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Together

/// Nights out together and taste match, side by side on the accent wash; one over the other
/// at accessibility sizes. The ring is left off below three shared spots; behind a private
/// account it shows a lock and a dash.
struct TogetherCard: View {
    let stats: TogetherStats
    let me: (initial: String, avatarURL: String?)
    let them: (initial: String, avatarURL: String?)
    /// A private account you don't follow: the taste match can't be known yet.
    var tasteLocked: Bool = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var avatar: CGFloat = 30

    var body: some View {
        let stacks = togetherCardStacks(at: typeSize)
        let showsTaste = tasteLocked || stats.ringPercent != nil
        let layout = stacks
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceMD))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 0))
        layout {
            nightsCell.frame(maxWidth: .infinity, alignment: .leading)
            if showsTaste {
                if stacks {
                    Rectangle().fill(Theme.accent.opacity(0.18)).frame(height: 1)
                } else {
                    Rectangle().fill(Theme.accent.opacity(0.18)).frame(width: 1).padding(.vertical, Theme.spaceXS)
                }
                tasteCell.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, stacks ? 0 : Theme.spaceMD)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Theme.spaceMD)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusLG)
    }

    private var nightsCell: some View {
        HStack(spacing: Theme.spaceSM) {
            HStack(spacing: -avatar * 0.25) {
                AvatarView(url: me.avatarURL, initial: me.initial, size: avatar, bg: Theme.accent)
                AvatarView(url: them.avatarURL, initial: them.initial, size: avatar, bg: Theme.textSecondary)
                    .overlay(Circle().stroke(Theme.accentWash, lineWidth: 2))
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(stats.nightsTogether)")
                    .font(Theme.display).foregroundColor(Theme.text)
                    .monospacedDigit()
                Text(stats.nightsLabel)
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stats.nightsTogether) \(stats.nightsLabel.lowercased())")
    }

    private var tasteCell: some View {
        HStack(spacing: Theme.spaceSM) {
            TasteRing(percent: tasteLocked ? nil : stats.ringPercent)
            VStack(alignment: .leading, spacing: 0) {
                Text(tasteLocked ? "—" : "\(stats.ringPercent ?? 0)%")
                    .font(Theme.display).foregroundColor(Theme.text)
                    .monospacedDigit()
                Text("Taste match")
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tasteLocked ? "Taste match, not shown yet"
                            : "Taste match, \(stats.ringPercent ?? 0) percent")
    }
}

/// The Together card stacks its two halves at accessibility sizes.
func togetherCardStacks(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

/// The taste-match ring: accent filled to the percentage, or a lock while it's unknown.
struct TasteRing: View {
    let percent: Int?
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 44

    var body: some View {
        ZStack {
            Circle().stroke(percent == nil ? Theme.border : Theme.accent.opacity(0.18), lineWidth: 5)
            if let percent {
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(percent, 0), 100)) / 100)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            } else {
                Image(systemName: "lock").font(Theme.caption.weight(.semibold))
                    .foregroundColor(Theme.textSecondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Together numbers

/// What the Together card is worked out from. Today it's computed on the phone from what's
/// loaded; a server call can take `friendId` alone and ignore the rest.
struct TogetherRequest {
    let friendId: String
    /// The signed-in user's id.
    let myId: String?
    /// Your library on this phone.
    let myLibrary: AppDatabase
    /// "Rank it too" copies: the friend's night id -> your copy's id.
    let rankedCopies: [String: String]
    /// The friend's nights loaded so far.
    let theirNights: [SBNight]
    /// False for a private account you don't follow: their nights and spots aren't readable.
    let canSeeTheirNights: Bool
}

/// Where the Together card's numbers come from. `local` works them out on the phone; a later
/// change can put a server RPC behind the same closure without touching the card.
struct TogetherStatsProvider {
    var stats: (TogetherRequest) async -> TogetherStats

    static let local = TogetherStatsProvider { request in localTogetherStats(request) }
}

/// The Together numbers from loaded data (see `TogetherRequest`).
func localTogetherStats(_ r: TogetherRequest) -> TogetherStats {
    let friend = r.friendId.lowercased()
    let me = r.myId?.lowercased()
    let db = r.myLibrary
    let myTagging = db.nightTags.compactMap { nightId, tags in
        tags.contains { $0.friend.id.lowercased() == friend } ? nightId : nil
    }
    let theirTaggingMe: [String] = me.map { me in
        r.theirNights.filter { night in
            (night.nightTags ?? []).contains { $0.taggedUserId?.lowercased() == me }
        }.map(\.id)
    } ?? []
    let copySources = Dictionary(r.rankedCopies.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
    let nights = togetherNightCount(myNightsTaggingThem: myTagging, theirNightsTaggingMe: theirTaggingMe,
                                    myCopySources: copySources, theirNightIds: r.theirNights.map(\.id))
    guard r.canSeeTheirNights else { return TogetherStats(nightsTogether: nights, taste: nil) }
    // Sorted by id: a dictionary's order changes between runs, and it decides which of your
    // spellings of a place is shown and which of two same-name spots is matched first.
    let mine = db.items.sorted { $0.key < $1.key }.map { _, v in
        TasteSpot(name: v.name, area: v.area, bucket: v.bucket)
    }
    let theirs = r.theirNights.flatMap { night in
        (night.stops ?? []).map { stop in
            TasteSpot(name: stop.name, area: stop.area, bucket: stop.bucket.flatMap(Bucket.init(rawValue:)))
        }
    }
    return TogetherStats(nightsTogether: nights, taste: tasteMatch(mine: mine, theirs: theirs))
}

/// The nights behind the Together count (`togetherNightIds`), lowercased: their night's id, or
/// yours for a night of yours that tagged them.
func localTogetherNightIds(_ r: TogetherRequest) -> Set<String> {
    let friend = r.friendId.lowercased()
    let me = r.myId?.lowercased()
    let myTagging = r.myLibrary.nightTags.compactMap { nightId, tags in
        tags.contains { $0.friend.id.lowercased() == friend } ? nightId : nil
    }
    let theirTaggingMe: [String] = me.map { me in
        r.theirNights.filter { night in
            (night.nightTags ?? []).contains { $0.taggedUserId?.lowercased() == me }
        }.map(\.id)
    } ?? []
    let copySources = Dictionary(r.rankedCopies.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
    return togetherNightIds(myNightsTaggingThem: myTagging, theirNightsTaggingMe: theirTaggingMe,
                            myCopySources: copySources, theirNightIds: r.theirNights.map(\.id))
}

private struct TogetherStatsProviderKey: EnvironmentKey {
    static let defaultValue = TogetherStatsProvider.local
}

extension EnvironmentValues {
    /// Where friend profiles get their Together numbers.
    var togetherStats: TogetherStatsProvider {
        get { self[TogetherStatsProviderKey.self] }
        set { self[TogetherStatsProviderKey.self] = newValue }
    }
}

/// Your library as of now, for screens that open outside your own Profile (a friend's profile
/// sheet, from anywhere): the Together card and "You ranked it #2" read it. RootView keeps it
/// current.
final class MyNightsSnapshot: ObservableObject {
    static let shared = MyNightsSnapshot()
    @Published var db: AppDatabase = emptyDatabase()
    /// The signed-in user. Nil falls back to the session's.
    @Published var userId: String? = nil
    /// Your initial, for the Together card's avatars.
    @Published var initial: String? = nil
    /// Profile v2: your profile photo, for "You" in someone else's circle. Nil until Profile loads, and
    /// for the next account that signs in here until its own does.
    var avatarURL: String? {
        get { isStillSignedIn(as: photo.owner) ? photo.url : nil }
        set { photo = (SupabaseAPI.shared.userId, newValue) }
    }
    @Published private var photo: (owner: String?, url: String?) = (nil, nil)

    var me: String? { userId ?? SupabaseAPI.shared.userId }
}

// MARK: - Log a night with a friend

/// "Log a night with <name> →" on a friend's profile asks RootView to open the add flow with
/// them as who you were with.
final class LogNightWithRouter: ObservableObject {
    static let shared = LogNightWithRouter()

    struct Request: Equatable {
        let id = UUID()
        let friendId: String
        let name: String
    }

    @Published var request: Request? = nil
}

// MARK: - Round 3: the simplified Profile (Dec 13)
//
// One left edge at 24 pt, spacing 8/16/24/32, no boxes around sections, serif only for names and
// night titles, the accent only on the one primary action and the #1 night.

/// The Spots, Map and Stats tabs (and the stats strip, leaderboard and Year in review entry
/// they held) are hidden on the simplified Profile. Their views stay; this brings them back.
enum ProfileFlags {
    static let showsTabs = false
}

/// Want to try is replaced by "Try this night" (the first item in a night's •••). Its list,
/// model and Save controls stay in the code; with this off nothing opens the list and no Save
/// bookmark is drawn (`SaveToListButton`, `SaveStopsMenu`).
enum WantToTryFlags {
    static let showsEntryPoints = false
}

// MARK: #1 night card

/// The longest side a photo on the #1 card is decoded at.
private let heroCardPhotoMaxPixels: CGFloat = 1200

/// The #1 night's share card, drawn once into an image and kept: the card's collage is too
/// costly to lay out on every profile open. Keyed by everything drawn on it
/// (`heroCardCacheKey`), so a new score, title or cover draws it again.
@MainActor
enum HeroCardCache {
    private static let cache = NSCache<NSString, UIImage>()

    static func cached(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    static func image(for key: String, data: ShareCardData) async -> UIImage? {
        if let hit = cached(key) { return hit }
        let requested = Array(data.photoURLs.prefix(ShareCardView.maxPhotos))
        let images = await loadImages(requested)
        guard !Task.isCancelled else { return nil }
        let main = data.photoURLs.first { images[$0] != nil }
        let renderer = ImageRenderer(content: StoryCardView(data: data, photo: main.flatMap { images[$0] },
                                                            prints: data.storyPrints(main: main, images: images)))
        renderer.scale = 2
        guard let image = renderer.uiImage else { return nil }
        // Kept only when every photo made it. A card drawn offline (as the no-photo receipt, or
        // with 2 of 3 photos) is shown now but drawn again on the next visit, instead of for
        // the rest of the session.
        if heroCardRenderIsComplete(requestedURLs: requested, loadedURLs: Set(images.keys)) {
            cache.setObject(image, forKey: key as NSString)
        }
        return image
    }

    private nonisolated static func loadImages(_ urls: [String]) async -> [String: UIImage] {
        var out: [String: UIImage] = [:]
        await withTaskGroup(of: (String, UIImage?).self) { group in
            for url in urls {
                group.addTask {
                    guard let u = URL(string: url),
                          let data = try? await PhotoLoader.data(u),
                          let full = UIImage(data: data) else { return (url, nil) }
                    let longest = max(full.size.width, full.size.height)
                    guard longest > heroCardPhotoMaxPixels else { return (url, full) }
                    let k = heroCardPhotoMaxPixels / longest
                    let small = await full.byPreparingThumbnail(ofSize: CGSize(width: full.size.width * k,
                                                                               height: full.size.height * k))
                    return (url, small ?? full)
                }
            }
            for await (url, image) in group { if let image { out[url] = image } }
        }
        return out
    }
}

/// The #1 night as its share card, full width. A tap opens the night.
struct HeroNightCard: View {
    let data: ShareCardData
    let cacheKey: String
    let accessibilityText: String
    var fresh: Bool = false
    var onOpen: (() -> Void)? = nil
    /// The last card drawn here, with the key it was drawn for.
    @State private var rendered: (key: String, image: UIImage)? = nil

    /// The card's own proportions (360 x 640).
    static let aspect: CGFloat = 360.0 / 640.0

    var body: some View {
        // Only a card drawn for this key: when the #1 night, its title or cover changes, the old
        // card doesn't stay up under the new night's label while the new one draws.
        let shown = (rendered?.key == cacheKey ? rendered?.image : nil) ?? HeroCardCache.cached(cacheKey)
        Group {
            if let shown {
                Image(uiImage: shown).resizable().aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(Theme.surface).aspectRatio(Self.aspect, contentMode: .fit)
                    .overlay(LineLoader())
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.accent, lineWidth: fresh ? 2 : 0))
        .shadow(color: Color.black.opacity(0.10), radius: 16, y: 8)
        .contentShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
        .onTapGesture { onOpen?() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(onOpen == nil ? .isImage : [.isButton, .isImage])
        .accessibilityHint(onOpen == nil ? "" : "Opens the night")
        .task(id: cacheKey) {
            if let made = await HeroCardCache.image(for: cacheKey, data: data) {
                rendered = (key: cacheKey, image: made)
            }
        }
    }
}

extension NightHeroContent {
    /// The share card's data for this #1 night: its photos (cover first), stops and score.
    func cardData(categories: [LoreCore.Category] = []) -> ShareCardData {
        ShareCardData(
            title: title, person: person,
            score: scoresVisible ? score : nil,
            dateLabel: formatShareCardDate(date),
            // The hero's stops carry no times, so the Night mode route shows names only.
            venues: stops.enumerated().map { i, stop in
                (name: stop.name, category: i < categories.count ? categories[i] : LoreCore.Category.drinks,
                 timeMinutes: Int?.none)
            },
            photoURLs: photoURLs,
            bandLabel: band.label,
            nightDate: date,
            // The photos come cover first: the card's Main (#216).
            coverURL: photoURLs.first)
    }

    var cardCacheKey: String {
        heroCardCacheKey(nightId: nightId, title: title, person: person, score: scoresVisible ? score : nil,
                         bandLabel: band.label, date: date, stops: stops.map(\.name), photoURLs: photoURLs,
                         dark: true)
    }
}

/// "Your #1 night" (or "Sam's #1 night") in the accent: the one accent label on Profile.
struct HeroLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(Theme.meta.weight(.semibold))
            .foregroundColor(Theme.accent)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Section heading

/// "Your people 9" and "Your nights 8": a sans heading, a grey count, and an optional trailing
/// control. No box or rule; the space above does that job.
struct SimpleSectionHeading<Trailing: View>: View {
    let title: String
    var count: Int? = nil
    var detail: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                label
                Spacer(minLength: Theme.spaceSM)
                trailing()
            }
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                label
                trailing()
            }
        }
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
            Text(title).font(Theme.heading).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let count {
                Text("\(count)").font(Theme.meta).foregroundColor(Theme.textSecondary)
            }
            if let detail {
                Text(detail).font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension SimpleSectionHeading where Trailing == EmptyView {
    init(title: String, count: Int? = nil, detail: String? = nil) {
        self.init(title: title, count: count, detail: detail) { EmptyView() }
    }
}

/// "Best first ▾": a grey text menu with the two orders, and Search when given.
struct NightsSortMenu: View {
    @Binding var order: ProfileNightsOrder
    var onSearch: (() -> Void)? = nil

    var body: some View {
        Menu {
            Picker("Sort", selection: $order) {
                ForEach(ProfileNightsOrder.allCases) { o in
                    Text(o.title).tag(o)
                }
            }
            if let onSearch {
                Divider()
                Button(action: onSearch) { Label("Search nights", systemImage: "magnifyingglass") }
            }
        } label: {
            HStack(spacing: Theme.spaceXS) {
                Text(order.title).lineLimit(1).fixedSize()
                Image(systemName: "chevron.down").font(Theme.caption.weight(.semibold))
            }
            .font(Theme.meta)
            .foregroundColor(Theme.textSecondary)
            .tabSkyScrim()
            .minTapTarget(alignment: .trailing)
        }
        .accessibilityLabel("Sort, \(order.title)")
    }
}

// MARK: Night rows

/// One night as a row: rank, the night's cover, the title in serif, one grey meta line, and the
/// score as plain text on the trailing edge. A night with no photos keeps a soft empty square so
/// the titles line up. `rank` nil leaves the rank column blank (it keeps its width).
struct SimpleNightRow: View {
    let rank: Int?
    let coverURL: String?
    let title: String
    let meta: String
    /// "8.1", or the band's label while scores are locked.
    let score: String?
    var fresh: Bool = false
    /// The largest rank in the list this row is in, so every row's rank column is one width and
    /// the titles line up (`NightRankColumn`). Nil: this row's own rank.
    var widestRank: Int? = nil
    /// One of your own nights: the lock by its date when it is Only me.
    var ownNightId: String? = nil
    @ObservedObject private var visibility = OwnNightVisibility.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title3) private var thumb: CGFloat = 48
    @ScaledMetric(relativeTo: .subheadline) private var rankWidth: CGFloat = 24

    var body: some View {
        // At accessibility sizes the title and meta line get the full width under the rank,
        // photo and score; beside them they broke a word per line.
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    HStack(alignment: .center, spacing: Theme.spaceLG) {
                        rankText
                        photo
                        Spacer(minLength: Theme.spaceSM)
                        scoreText
                    }
                    words
                }
            } else {
                HStack(alignment: .center, spacing: Theme.spaceLG) {
                    rankText
                    photo
                    words.frame(maxWidth: .infinity, alignment: .leading)
                    scoreText
                }
            }
        }
        .padding(.vertical, Theme.spaceSM)
        .frame(minHeight: 44)
        .overlay(alignment: .leading) {
            if fresh {
                Capsule().fill(Theme.accent).frame(width: 3).padding(.vertical, Theme.spaceSM).offset(x: -Theme.spaceSM)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([rank.map { "Number \($0)" }, title, meta.isEmpty ? nil : meta,
                             score.map { scoreIsNumber ? "Score \($0)" : $0 }]
            .compactMap { $0 }.joined(separator: ", ") + visibility.spokenSuffix(ownNightId))
    }

    /// A number ("8.1"), not a band's words ("Loved it").
    private var scoreIsNumber: Bool { score.flatMap { Double($0) } != nil }

    private var rankText: some View {
        Text(rank.map { "\($0)" } ?? "")
            .font(Theme.meta).foregroundColor(Theme.textSecondary)
            .lineLimit(1).fixedSize()
            .frame(width: Self.rankColumnWidth(widestRank: widestRank ?? rank, minimum: min(rankWidth, 40),
                                               at: typeSize),
                   alignment: .leading)
    }

    /// The rank column's width at `typeSize`: at least `minimum` (main's scaled 24 pt, at most 40),
    /// and wide enough for the list's widest rank in the row's rank font (`Theme.meta`,
    /// subheadline). Main's column was `minimum` alone, which cut 100+ off at the largest sizes.
    static func rankColumnWidth(widestRank: Int?, minimum: CGFloat, at typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: Theme.contentSizeCategory(typeSize))
        let font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        // Digits aren't all one width, so room for the widest digit in every place.
        let widestDigit = (0...9).map { ("\($0)" as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let measured = widestDigit * CGFloat(LoreCore.NightRankColumn.templateDigits(widestRank: widestRank))
        return CGFloat(LoreCore.NightRankColumn.width(minimum: Double(minimum), templateWidth: Double(measured)))
    }

    private var photo: some View {
        let side = min(thumb, 72)
        return ProfilePhoto(url: coverURL)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusThumb))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if !meta.isEmpty {
                OnlyMeDated(nightId: ownNightId) {
                    Text(meta)
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The score in the row's score type; a band's words stay grey and smaller.
    @ViewBuilder private var scoreText: some View {
        if let score {
            Text(score)
                .font(scoreIsNumber ? Theme.rowScore : Theme.meta)
                .foregroundColor(scoreIsNumber ? Theme.text : Theme.textSecondary)
                .lineLimit(1).fixedSize()
        }
    }
}

/// The score text on a row: the number once scores are unlocked, else the band's label.
func simpleRowScore(_ score: Double?, scoresVisible: Bool, bandLabel: String?) -> String? {
    ticketScoreText(score, scoresVisible: scoresVisible) ?? (scoresVisible ? nil : bandLabel)
}

// MARK: Your people

/// Builds "Your people" from your library: who you tagged (the server's `night_tags` for each
/// night once `tags` has loaded, plus tags made on this phone) and who's named in each night's
/// "with" line.
func profilePeopleNights(_ db: AppDatabase, tags: NightTagFetch = .idle) -> [PeopleNight] {
    db.evenings.values.map { ev in
        PeopleNight(nightId: ev.id, date: ev.date,
                    tagged: tags.friends(on: ev.id, local: db.nightTags[ev.id] ?? []).map {
                        PeopleNight.Tagged(userId: $0.id, username: $0.username, displayName: $0.displayName)
                    },
                    withText: ev.person)
    }
    .sorted { $0.nightId < $1.nightId }
}

/// Profile photos of the people you tagged, by `ProfilePerson.id`.
func profilePeopleAvatars(_ db: AppDatabase, tags: NightTagFetch = .idle) -> [String: String] {
    var out: [String: String] = [:]
    for id in db.evenings.keys.sorted() {
        for friend in tags.friends(on: id, local: db.nightTags[id] ?? []) {
            if let url = friend.avatarUrl, !url.isEmpty { out["u:" + friend.id.lowercased()] = url }
        }
    }
    return out
}

/// A face's colour: one of the facelift's five pastels (`PastelFace`, the mockups' five), the
/// initial in ink, picked from the person's id so it never changes. Every screen uses this one, so
/// a person looks the same everywhere: "u:<id>" and a bare id, in either case, give the same face.
func personFaceColor(_ id: String) -> Color {
    Color(uiColor: personFaceUIColor(id))
}

func personFaceUIColor(_ id: String) -> UIColor {
    let hex = PastelFace.tone(key: id)
    return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                   blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// Faces with "3 nights" under each, side by side. A tap shows your nights with them; a long
/// press offers "Nights with Theo" and "Hide from my people" (no one is told). Someone with no
/// Lore account shows their initial on a dashed circle.
struct PeopleFaces: View {
    let people: [ProfilePerson]
    var avatars: [String: String] = [:]
    let onOpen: (ProfilePerson) -> Void
    let onHide: (ProfilePerson) -> Void
    @ScaledMetric(relativeTo: .body) private var face: CGFloat = 56

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Theme.spaceLG) {
                ForEach(people) { person in
                    Button { onOpen(person) } label: { cell(person) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button { onOpen(person) } label: {
                                Label("Nights with \(person.name)", systemImage: "moon.stars")
                            }
                            Button { onHide(person) } label: {
                                Label("Hide from my people", systemImage: "eye.slash")
                            }
                        }
                        .accessibilityLabel("\(person.name), \(person.nightsLabel)")
                        .accessibilityHint("Shows your nights together")
                        .accessibilityAction(named: "Hide from my people") { onHide(person) }
                }
            }
            .padding(.horizontal, Theme.pageEdge)
        }
    }

    private func cell(_ person: ProfilePerson) -> some View {
        let side = min(face, 88)
        return VStack(spacing: Theme.spaceXS) {
            Group {
                if person.userId != nil {
                    AvatarView(url: avatars[person.id], initial: person.initial, size: side,
                               bg: personFaceColor(person.id))
                } else {
                    Text(person.initial)
                        .font(Theme.title).foregroundColor(Theme.textSecondary)
                        .frame(width: side, height: side)
                        .background(Theme.surface)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                }
            }
            .padding(.bottom, Theme.spaceXS)
            Text(person.name)
                .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.text)
                .lineLimit(1)
            Text(person.nightsLabel)
                .font(Theme.meta).foregroundColor(Theme.textSecondary)
                .lineLimit(1)
        }
        .frame(minWidth: side + Theme.spaceSM)
        .contentShape(Rectangle())
    }
}

/// "Nights with Jess": your nights with one person, as rows. A tap opens the night.
struct NightsWithPersonSheet: View {
    let person: ProfilePerson
    @ObservedObject var model: AppModel
    var photosByNight: [String: [String]] = [:]
    @Binding var isPresented: Bool
    @State private var openId: String? = nil

    var body: some View {
        let rankOf = Dictionary(model.db.eveningRank.enumerated().map { ($1, $0 + 1) }, uniquingKeysWith: { a, _ in a })
        let widestRank = person.nightIds.compactMap { rankOf[$0] }.max()
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(person.nightIds, id: \.self) { id in
                        if let ev = model.db.evenings[id] {
                            Button { openId = id } label: {
                                SimpleNightRow(rank: rankOf[id], coverURL: photosByNight[id]?.first, title: ev.title,
                                               meta: nightRowMeta(person: ev.person, date: ev.date),
                                               score: simpleRowScore(model.eveningScores[id],
                                                                     scoresVisible: model.nightScoresVisible,
                                                                     bandLabel: model.db.eveningBucket[id].map { band(for: $0).label }),
                                               widestRank: widestRank, ownNightId: id)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceLG)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Nights with \(person.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.text)
                }
            }
            .sheet(item: Binding(get: { openId.map { IdentifiableStr(value: $0) } },
                                 set: { openId = $0?.value })) { item in
                NightRecapView(eveningId: item.value, model: model,
                               isPresented: Binding(get: { openId != nil }, set: { if !$0 { openId = nil } }),
                               openingPhoto: photosByNight[item.value]?.first)
            }
        }
    }
}

// MARK: Header line

/// "8 nights · 9 people · 6 badges" in grey, with "6 badges" in the text colour as a button
/// that opens the badge sheet. It wraps as one line of text would.
struct ProfileHeaderMetaLine: View {
    let line: ProfileHeaderLine
    let onBadges: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                Text(line.lead + (line.badges == nil ? "" : ProfileHeaderLine.separator))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
                badgesButton
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(line.lead)
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                badgesButton
            }
        }
        .font(Theme.meta)
    }

    @ViewBuilder private var badgesButton: some View {
        if let badges = line.badges {
            Button(action: onBadges) {
                Text(badges)
                    .foregroundColor(Theme.text)
                    .lineLimit(1).fixedSize()
                    // A 44 pt tall tap area without making the line taller.
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                    .padding(.vertical, -12)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows your badges")
        }
    }
}
