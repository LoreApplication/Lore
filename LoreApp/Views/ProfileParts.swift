import SwiftUI
import LoreCore

// Pieces of the nights-first Profile (approved redesign, Dec 12) and of a friend's profile:
// the header buttons, the stats strip, the badges row, the pinned tab bar, the line over the
// nights list, a night card's route, stub, photos and footer, and the Together card.

// MARK: - Scrolling and sheets

/// Scroll anchors on Profile.
enum ProfileScrollID: Hashable {
    case top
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

/// A round icon button in the app header: an accent glyph on the accent wash, with a 44 pt
/// tap area. `dot` adds a small accent dot up and to the right of the glyph (the gear's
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
                .font(Theme.body.weight(.semibold))
                // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundColor(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.accentWash).clipShape(Circle())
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
    @State private var showAll = false
    @ScaledMetric(relativeTo: .caption) private var itemWidth: CGFloat = 74

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Theme.spaceSM) {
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
        .accessibilityLabel("Badges: " + badges.map { b in
            [b.kind.displayName, b.tier?.displayName].compactMap { $0 }.joined(separator: " ")
        }.joined(separator: ", "))
        .accessibilityHint("Shows every badge")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { showAll = true }
        .sheet(isPresented: $showAll) {
            BadgesGridSheet(badges: badges, isPresented: $showAll)
        }
    }
}

/// Every earned badge: two to a row, one at accessibility sizes (the grid that used to sit on
/// Profile).
struct BadgesGridSheet: View {
    let badges: [BadgeProgress]
    @Binding var isPresented: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let perRow = typeSize.isAccessibilitySize ? 1 : 2
        NavigationStack {
            ScrollView {
                Grid(horizontalSpacing: Theme.spaceSM, verticalSpacing: Theme.spaceSM) {
                    ForEach(Array(stride(from: 0, to: badges.count, by: perRow)), id: \.self) { start in
                        GridRow {
                            ForEach(badges[start..<min(start + perRow, badges.count)], id: \.kind) { badge in
                                BadgeTile(badge: badge)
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
                        ProfilePhoto(url: urls[i])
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

    var body: some View {
        Color.clear
            .overlay {
                if let url, let u = URL(string: url) {
                    AsyncImage(url: u) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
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
                .padding(.horizontal, -Theme.spaceMD)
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
