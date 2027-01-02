import SwiftUI
import LoreCore

// The profile's colored header card in motion (Launch 1.1, Noah). The numbers are LoreCore's
// `ProfileHeaderMotion` and `ProfileHeaderPin`; this file draws them.
//
//  - `ProfileHeaderDropIn` puts the tile above the top of the screen and lets it fall into place
//    each time Profile opens (`visit` goes up each time the tab is switched to). Reduce Motion, a
//    fixed screenshot or a test run (`MotionEnv.still`): it is simply there.
//  - Scrolling takes the tile up with the page, as before. A slim copy of it (`ProfileHeaderPinned`:
//    your photo, name and stats) comes down over the top on a live blur. It is a real card over the
//    real page, never a picture of the tile, so the nights scrolling under it stay visible through it.
//
// Home (Feed) has no name-and-stats card, only its "lore." title, so there is nothing to drop there.

// MARK: - Where the page is

/// How far the page has scrolled, and how tall the tile is.
struct ProfileHeaderMetrics: Equatable {
    var offset: Double?
    var tileHeight: Double?
}

struct ProfileHeaderMetricsKey: PreferenceKey {
    static var defaultValue = ProfileHeaderMetrics()

    static func reduce(value: inout ProfileHeaderMetrics, nextValue: () -> ProfileHeaderMetrics) {
        let next = nextValue()
        if let offset = next.offset { value.offset = offset }
        if let height = next.tileHeight { value.tileHeight = height }
    }
}

enum ProfileHeaderSpace {
    static let name = "profileHeaderScroll"
}

/// Put behind the top of the profile's scroll content: reports how far it has scrolled.
struct ProfileHeaderScrollProbe: View {
    private func metrics(_ g: GeometryProxy) -> ProfileHeaderMetrics {
        ProfileHeaderMetrics(offset: Double(-g.frame(in: .named(ProfileHeaderSpace.name)).minY), tileHeight: nil)
    }

    var body: some View {
        GeometryReader { g in
            Color.clear.preference(key: ProfileHeaderMetricsKey.self, value: metrics(g))
        }
        .frame(height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The drop

/// The tile, falling in from above the top of the screen each time Profile opens.
struct ProfileHeaderDropIn<Content: View>: View {
    let visit: Int
    /// False on a fixed screenshot: the tile is in place at once.
    var plays = true
    /// Unit tests are held still; the drop's own test passes false to watch it fall.
    var still = MotionEnv.still
    @ViewBuilder let content: () -> Content

    @State private var dropped = false
    @State private var tileHeight: Double?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceMotionOverride

    private var reduceMotion: Bool { reduceMotionOverride ?? systemReduceMotion }

    /// `MotionEnv.still` (the screenshot harness, unit tests, the simulator journeys): in place
    /// at once, like every other entrance of the motion pass.
    private var entrance: ProfileHeaderMotion.Entrance {
        ProfileHeaderMotion.entrance(reduceMotion: reduceMotion, plays: plays && !still)
    }

    private var yOffset: CGFloat {
        CGFloat(ProfileHeaderMotion.offset(dropped: dropped, entrance: entrance, tileHeight: tileHeight))
    }

    var body: some View {
        content()
            .background { heightProbe }
            // The tile falls as one piece. Without this each view inside animates its own position,
            // and a photo that loads mid-fall has no animation to join: it shows up at the end spot.
            .geometryGroup()
            .offset(y: yOffset)
            .onPreferenceChange(ProfileHeaderMetricsKey.self) { (metrics: ProfileHeaderMetrics) in
                if let height = metrics.tileHeight { tileHeight = height }
            }
            .onAppear { drop() }
            .onChange(of: visit) { _, _ in replay() }
    }

    private var heightProbe: some View {
        GeometryReader { g in
            Color.clear.preference(key: ProfileHeaderMetricsKey.self,
                                   value: ProfileHeaderMetrics(offset: nil, tileHeight: Double(g.size.height)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Lets the tile fall from where it waits. Reduce Motion: nothing to do, it never moves.
    private func drop() {
        guard entrance == .drop else {
            dropped = true
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(ProfileHeaderMotion.replayGap * 1_000_000_000))
            withAnimation(Facelift.Motion.bouncy) { dropped = true }
        }
    }

    /// Profile was opened again: back above the top at once, then the fall.
    private func replay() {
        guard entrance == .drop else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { dropped = false }
        drop()
    }
}

// MARK: - The slim card

/// What the slim card shows: the same name, photo and stats as the tile.
struct ProfileHeaderPinInfo {
    let name: String
    let initial: String
    let photoURL: String?
    let stats: [ProfileTileStat]
    /// The name font and the header color you picked (Make it yours), as on the tile.
    var nameFont: NameFontChoice = .standard
    var accent: ProfileAccent = .standard

    var line: String {
        ProfileHeaderPin.statsLine(stats.map { (value: $0.value, label: $0.label) })
    }
}

/// The slim card over the top of the page: material (a live blur of whatever is scrolling under
/// it) under a tint of the header's gradient. Tapping it goes back to the top.
struct ProfileHeaderPinned: View {
    let info: ProfileHeaderPinInfo
    /// 0 to 1, from the page's scroll position (`ProfileHeaderPin.progress`).
    let progress: Double
    let onTop: () -> Void

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceMotionOverride

    private var reduceMotion: Bool { reduceMotionOverride ?? systemReduceMotion }
    private static let radius: CGFloat = 26

    var body: some View {
        Button(action: onTop) { card }
            .buttonStyle(.plain)
            .opacity(progress)
            .offset(y: CGFloat(ProfileHeaderPin.yOffset(progress: progress, reduceMotion: reduceMotion)))
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Back to the top")
            .accessibilityIdentifier("profile.header.pinned")
    }

    private var spokenLabel: String {
        info.line.isEmpty ? info.name : "\(info.name), \(info.line)"
    }

    private var card: some View {
        HStack(spacing: 10) {
            FaceliftTileAvatar(initial: info.initial, photoURL: info.photoURL, nameFont: info.nameFont)
                .scaleEffect(34.0 / 46.0)
                .frame(width: 34, height: 34)
            words
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: Facelift.minTarget + 4)
        .background { cardGround }
        .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(info.name)
                .font(Facelift.Fonts.name(info.nameFont, size: 20, relativeTo: .title3))
                .foregroundColor(Facelift.Colors.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                // The italic's last letter leans past its advance.
                .padding(.trailing, 4)
            if !info.line.isEmpty {
                Text(info.line)
                    .font(Facelift.Fonts.mono(10.5, relativeTo: .caption2))
                    // Full ink: at 70% this small line was about 3.4:1 on the card in dark mode.
                    .foregroundColor(Facelift.Colors.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    /// A live blur under a tint of your header color: what is scrolling beneath shows through, softened.
    private var cardGround: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        return shape
            .fill(.ultraThinMaterial)
            .overlay {
                EllipticalGradient(stops: profileAccentStops(info.accent), center: UnitPoint(x: 0.16, y: 0.22),
                                   startRadiusFraction: 0, endRadiusFraction: 1.25)
                    .opacity(0.7)
                    .clipShape(shape)
            }
            .overlay { shape.strokeBorder(Color.white.opacity(0.4), lineWidth: 1) }
            .shadow(color: Color.black.opacity(0.14), radius: 14, y: 6)
    }
}

// MARK: - The pinned tabs

/// People · Nights · Gallery as the page's pinned section header. In their place on the page they
/// have no ground of their own, so the sky runs behind them. Once they stick to the top they get a
/// solid one, the page's color with its part of the sky: the nights scrolling up go under it, out
/// of sight and out of reach of a tap. It covers the room above the tabs too, behind the slim card.
///
/// `tabPageGround` can't do this: on a main tab it draws nothing, as the page's sky is already
/// there, and the nights showed through the tabs (InvitedFriendJourneyTests, ax-xl).
struct ProfilePinnedTabs<Tabs: View>: View {
    /// The slim card's height while it is over the page (`ProfileHeaderPin.tabClearance`).
    let clearance: CGFloat
    /// How tall all of this is, for where the page scrolls a night to (`profileScrollMargin`).
    @Binding var height: CGFloat
    @ViewBuilder let tabs: () -> Tabs

    @State private var pinned = false

    /// Only what matters of where this is, so scrolling doesn't redraw it.
    private struct Place: Equatable {
        let pinned: Bool
        let height: CGFloat
    }

    private func place(_ g: GeometryProxy) -> Place {
        let top = g.frame(in: .named(ProfileHeaderSpace.name)).minY
        return Place(pinned: ProfileHeaderPin.isPinned(headerTop: Double(top)), height: g.size.height)
    }

    var body: some View {
        tabs()
            .padding(.top, 6 + clearance)
            .background { if pinned { TabSkyGround(tab: .profile, edges: []) } }
            .background {
                GeometryReader { g in
                    Color.clear.onChange(of: place(g), initial: true) { _, now in
                        pinned = now.pinned
                        height = now.height
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            // Pinned, the soft edges behind the words stop with the ground, not over the cards below.
            .clipShape(Rectangle().inset(by: pinned ? 0 : -24))
    }
}

// MARK: - Where the page scrolls to

private struct ProfileScrollMarginKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Room to keep over a night the page scrolls to (`ProfileHeaderPin.scrollMargin`).
    var profileScrollMargin: CGFloat {
        get { self[ProfileScrollMarginKey.self] }
        set { self[ProfileScrollMarginKey.self] = newValue }
    }
}

/// `id` on a clear view behind this one that reaches the same room higher, so the two of them land in
/// the middle together. The layout doesn't change. (Padding this view and taking it back after the
/// `id` doesn't work: the page scrolls to the view inside the padding.)
private struct ProfileScrollAnchor: ViewModifier {
    let id: ProfileScrollID
    @Environment(\.profileScrollMargin) private var margin

    func body(content: Content) -> some View {
        content.background {
            Color.clear
                .id(id)
                .padding(.top, -margin)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Something Profile scrolls to, which lands clear of the pinned tabs.
    func profileScrollTarget(_ id: ProfileScrollID) -> some View { modifier(ProfileScrollAnchor(id: id)) }
}

// MARK: - Over the page

/// On the profile's ScrollView: measures the page from its own space and draws the slim card over
/// the top once the tile has scrolled out from under it. A live card over the real page.
struct ProfileHeaderPinOverlay: ViewModifier {
    let info: ProfileHeaderPinInfo?
    let reduceMotion: Bool
    let proxy: ScrollViewProxy
    /// Room the page leaves under the card so People · Nights · Gallery stay tappable.
    @Binding var tabClearance: CGFloat

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: ProfileHeaderSpace.name)
            .overlayPreferenceValue(ProfileHeaderMetricsKey.self, alignment: .top) { (metrics: ProfileHeaderMetrics) in
                card(metrics)
            }
    }

    @ViewBuilder
    private func card(_ metrics: ProfileHeaderMetrics) -> some View {
        if let info {
            let progress = ProfileHeaderPin.progress(offset: metrics.offset, tileHeight: metrics.tileHeight)
            if ProfileHeaderPin.isShown(progress) {
                ProfileHeaderPinned(info: info, progress: progress, onTop: backToTop)
                    .background {
                        GeometryReader { g in
                            Color.clear
                                .onAppear { setClearance(g.size.height) }
                                .onChange(of: g.size.height) { _, height in setClearance(height) }
                        }
                    }
                    .onDisappear { tabClearance = 0 }
            }
        }
    }

    private func setClearance(_ height: CGFloat) {
        tabClearance = CGFloat(ProfileHeaderPin.tabClearance(shown: true, cardHeight: Double(height)))
    }

    private func backToTop() {
        if reduceMotion || MotionEnv.still {
            proxy.scrollTo(ProfileScrollID.top, anchor: .top)
        } else {
            withAnimation(Facelift.Motion.settle) { proxy.scrollTo(ProfileScrollID.top, anchor: .top) }
        }
    }
}
