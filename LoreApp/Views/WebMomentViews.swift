import SwiftUI
import UIKit
import LoreCore

// "Your web grows with you" (web tiers pick, Dec 19; logic in LoreCore PeopleWebTiers.swift; the
// approved mockup is design/web-tiers, every size and time below is from it):
//
// - `WebTierStore`: the tier lines from algo_params and the highest tier you've seen
//   (`users.web_tier_seen`, this phone's copy as the fallback). It never steps back down.
// - `RankMomentPage`: after logging, the rank first on a dark ground ("#2 / of your nights /
//   9.4 · just under …", counting up into place in about half a second), then the web small
//   under it with one line, and one Done. A new tier gets the room: the ring draws in clockwise
//   from the top (Circle().trim rotated -90°) and faces glide to their new places
//   (matchedGeometryEffect), about 2 seconds in all. Reduce Motion: a crossfade. A solo night
//   has no web, just where it sits in your nights.
// - `ImportWebMomentView`: one skippable "Your web, from 40 nights" after an import.
// - `WebBands`, `PeoplePairCard`, `OwnTopTenSection`, `OwnTopNightCard`, `OwnNightsGrid`: the
//   pieces the profile and the webs share.
//
// Never a count of your web, a level or a progress bar.

// MARK: - The mockup's look

enum WebLook {
    private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }

    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func fixed(_ hex: UInt32, _ alpha: Double = 1) -> Color { Color(uiColor: rgb(hex, CGFloat(alpha))) }

    static let bg = dyn(0xFFFFFF, 0x141312)
    static let text = dyn(0x1A1614, 0xF3EEE6)
    static let text2 = dyn(0x6B635C, 0x9E968E)
    static let card = dyn(0xF6F4F1, 0x1F1D1B)
    static let line = dyn(0xE4E0DC, 0x2D2A27)
    static let fill = dyn(0xECE8E4, 0x2B2826)
    static let glassLine = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 1, alpha: 0.08) : UIColor(white: 0, alpha: 0.06) })

    /// The rank's ground stays dark in light mode too, so the sky reads.
    static let ground = fixed(0x141312)
    static let groundText = fixed(0xF3EEE6)
    static let groundSmall = fixed(0xBDB4AC)
    static let groundOf = fixed(0xD9D0C8)
    static let groundDetail = fixed(0xCEC5BD)
    static let groundText2 = fixed(0xB5ACA4)
    static let groundCard = fixed(0x1F1D1B)

    /// The pink to peach to lilac on the rings, the pair's line and the big rank.
    static let g = [fixed(0xF9A8C9), fixed(0xFFCBA4), fixed(0xCDB4F6)]
    static let gStops = [Gradient.Stop(color: g[0], location: 0), Gradient.Stop(color: g[1], location: 0.52),
                         Gradient.Stop(color: g[2], location: 1)]
    /// 120° in CSS: from the left a little above to the right a little below.
    static var rankGradient: LinearGradient {
        LinearGradient(stops: gStops, startPoint: UnitPoint(x: 0.07, y: 0.25), endPoint: UnitPoint(x: 0.93, y: 0.75))
    }
    static var ringGradient: LinearGradient {
        LinearGradient(stops: gStops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Gelasio SemiBold (upright or italic) and DM Mono, as bundled (Facelift.Fonts).
    static func serif(_ size: CGFloat, italic: Bool = false) -> Font {
        italic ? Facelift.Fonts.serif(size, relativeTo: .title) : Facelift.Fonts.serifUpright(size, relativeTo: .title3)
    }
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        Facelift.Fonts.mono(size, relativeTo: .caption, medium: weight != .regular)
    }

    /// The mockup's timings, in seconds (MO in design/web-tiers).
    static let rankAt = 0.06, rankDur = 0.56, subAt = 0.34, subDur = 0.38
    static let webAt = 0.62, drawDur = 1.0, drawStagger = 0.16, glideDur = 1.15, flyDur = 0.95
}

/// The rings as the mockup draws them: a wide soft band in the gradient with a 1 pt hairline on
/// it, each from the top, clockwise, as far as `trim`. Your orbit has one; your sky three.
struct WebBands: View {
    let layout: PeopleWebLayout
    var trim: [CGFloat] = [1, 1, 1]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let n = PeopleWeb.drawnRings(layout.tier)
        let sc = CGFloat(layout.scale)
        let widths: [CGFloat] = layout.tier == .orbit ? [30 * sc] : [30 * sc, 26 * sc, 24 * sc]
        let opacity: [Double] = layout.tier == .orbit ? [0.26] : [0.32, 0.24, 0.17]
        ZStack(alignment: .topLeading) {
            ForEach(0..<n, id: \.self) { i in
                let r = CGFloat(layout.ringRadii[layout.tier == .sky ? i : 0])
                let t = trim.indices.contains(i) ? trim[i] : 1
                ZStack {
                    Circle().trim(from: 0, to: t)
                        .stroke(WebLook.ringGradient, lineWidth: widths[min(i, widths.count - 1)])
                        .opacity(opacity[min(i, opacity.count - 1)])
                    Circle().trim(from: 0, to: t)
                        .stroke(WebLook.ringGradient, lineWidth: 1)
                        .opacity(0.6)
                }
                .rotationEffect(.degrees(-90))
                .frame(width: r * 2, height: r * 2)
                .position(x: CGFloat(layout.center.x), y: CGFloat(layout.center.y))
            }
            if layout.tier == .twoOfYou, let node = layout.nodes.first {
                WebPairLine(layout: layout, node: node)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Two of you: the shared line, from just past your face to just short of theirs.
struct WebPairLine: View {
    let layout: PeopleWebLayout
    let node: PeopleWebNode

    var body: some View {
        let x0 = layout.center.x + layout.centerDiameter / 2 + 4, x1 = node.center.x - node.diameter / 2 - 4
        Path { p in
            p.move(to: CGPoint(x: x0, y: layout.center.y))
            p.addLine(to: CGPoint(x: x1, y: node.center.y))
        }
        .stroke(LinearGradient(stops: WebLook.gStops, startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: 3 * CGFloat(layout.scale), lineCap: .round))
        .opacity(0.95)
    }
}

/// The soft glow behind you.
struct WebGlow: View {
    let layout: PeopleWebLayout

    var body: some View {
        let d = CGFloat(layout.centerDiameter) * (layout.tier == .twoOfYou ? 2.6 : 3)
        RadialGradient(stops: [
            .init(color: WebLook.fixed(0xF9A8C9, 0.5), location: 0),
            .init(color: WebLook.fixed(0xFFCBA4, 0.28), location: 0.48),
            .init(color: WebLook.fixed(0xCDB4F6, 0.12), location: 0.72),
            .init(color: .clear, location: 1),
        ], center: .center, startRadius: 0, endRadius: d / 2)
        .frame(width: d, height: d)
        .position(x: CGFloat(layout.center.x), y: CGFloat(layout.center.y))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// You in the middle: your face with the gradient ring 6 pt out.
struct WebCenterFace: View {
    let owner: CircleOwner
    let diameter: CGFloat

    var body: some View {
        PeopleMatteFace(id: owner.id, name: owner.firstName, initial: owner.initial, photo: owner.avatarURL,
                        size: diameter, ringWidth: 2.5, shadowRadius: 13, shadowY: 10, shadowOpacity: 0.42)
            .background {
                Circle().strokeBorder(Facelift.Gradients.pastel, lineWidth: 2.5).padding(-6)
            }
            .accessibilityHidden(true)
    }
}

// MARK: - The mark and the lines

@MainActor
final class WebTierStore: ObservableObject {
    static let shared = WebTierStore()

    @Published private(set) var thresholds = WebTierThresholds.standard
    /// The highest tier seen (1 to 4), or nil before any.
    @Published private(set) var seen: Int?

    private let defaults: UserDefaults
    private let fetchThresholds: () async -> WebTierThresholds
    private let fetchSeen: () async -> Int?
    private let saveSeen: (Int) async -> Bool
    private var loadedFor: String?

    init(defaults: UserDefaults = .standard,
         fetchThresholds: @escaping () async -> WebTierThresholds = { await SupabaseAPI.shared.fetchWebTierThresholds() },
         fetchSeen: @escaping () async -> Int? = { await SupabaseAPI.shared.fetchWebTierSeen() },
         saveSeen: @escaping (Int) async -> Bool = { await SupabaseAPI.shared.setWebTierSeen($0) }) {
        self.defaults = defaults
        self.fetchThresholds = fetchThresholds
        self.fetchSeen = fetchSeen
        self.saveSeen = saveSeen
    }

    static func seenKey(_ userId: String) -> String { "webTier.seen.\(userId.lowercased())" }
    static func importKey(_ userId: String) -> String { "webTier.importShown.\(userId.lowercased())" }

    /// This phone's copy of the mark.
    func localSeen(_ userId: String) -> Int? {
        WebTier(stored: defaults.object(forKey: Self.seenKey(userId)) as? Int)?.rawValue
    }

    /// The lines and the mark, once a launch per account. The phone's copy shows at once; the
    /// server's (when the column is there) can only raise it, and a higher phone copy is sent up.
    func load(userId: String?) async {
        guard let userId, !userId.isEmpty else { return }
        let key = userId.lowercased()
        guard loadedFor != key else { return }
        seen = localSeen(userId)
        loadedFor = key
        let lines = await fetchThresholds()
        // Another account signed in while that was out: this answer isn't theirs.
        guard loadedFor == key else { return }
        thresholds = lines
        let server = await fetchSeen()
        guard loadedFor == key else { return }
        seen = WebTierMark.merged(local: WebTierMark.merged(local: localSeen(userId), server: server), server: seen)
        if let now = seen {
            defaults.set(now, forKey: Self.seenKey(userId))
            if now != server { _ = await saveSeen(now) }
        }
    }

    /// Keeps `tier` as seen (never lower than what's kept), on the phone and the server.
    func keep(_ tier: WebTier, userId: String?) {
        guard let userId, !userId.isEmpty else { return }
        let mine = loadedFor == nil || loadedFor == userId.lowercased()
        let current = WebTierMark.merged(local: localSeen(userId), server: mine ? seen : nil)
        let next = WebTierMark.raised(current, to: tier)
        defaults.set(next, forKey: Self.seenKey(userId))
        if mine { seen = next }
        guard next != current else { return }
        let save = saveSeen
        Task { _ = await save(next) }
    }

    func importMomentShown(userId: String?) -> Bool {
        guard let userId, !userId.isEmpty else { return true }
        return defaults.bool(forKey: Self.importKey(userId))
    }

    func markImportMomentShown(userId: String?) {
        guard let userId, !userId.isEmpty else { return }
        defaults.set(true, forKey: Self.importKey(userId))
    }
}

// MARK: - The web, drawn small or growing

/// How big the moment draws each tier (the mockup's `optsFor`).
enum WebMomentSize {
    struct Options: Equatable {
        var width: Double
        var scale: Double = 1
        var pad: Double? = nil
        var height: Double? = nil
    }

    static func options(tier: WebTier, kind: WebMoment.Kind, available: Double) -> Options {
        let w = min(385, available)
        switch kind {
        case .newTier:
            switch tier {
            case .sky: return Options(width: min(300, available))
            case .orbit: return Options(width: w, scale: 0.92, pad: 18)
            case .table: return Options(width: w, scale: 1.05, pad: 18)
            case .twoOfYou: return Options(width: w, scale: 1.1, height: 170)
            }
        case .joined:
            return tier == .sky ? Options(width: min(250, available)) : Options(width: w, scale: 0.74, pad: 18)
        default:
            switch tier {
            case .sky: return Options(width: min(236, available))
            case .twoOfYou: return Options(width: w, scale: 0.95, height: 132)
            default: return Options(width: w, scale: 0.66, pad: 18)
            }
        }
    }

    static func layout(_ people: [WebPerson], tier: WebTier, _ o: Options) -> PeopleWebLayout {
        PeopleWeb.layout(people: people.map(\.row), tier: tier, width: o.width, scale: o.scale, pad: o.pad,
                         height: o.height)
    }
}

/// A web for a moment: not tappable, read as part of its page. `from` is drawn first; with
/// `animates`, it becomes `to`: the ring draws in, faces glide, new faces fly in from below.
struct WebMomentWeb: View {
    let from: PeopleWebLayout
    let to: PeopleWebLayout
    let rows: [String: PeopleRow]
    let owner: CircleOwner
    /// Tonight's people: the only names under faces ("Sam 10", "Jake new").
    let named: [String: String]
    /// Everyone else steps back on a normal night; on a new tier the whole web is the news.
    var dimsOthers = false
    var animates = true
    var reduceMotionOverride: Bool? = nil

    @State private var showsTo = false
    @State private var drawn: [CGFloat] = [0, 0, 0]
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var still: Bool { reduceMotionOverride ?? reduceMotion }

    var body: some View {
        let h = max(from.drawnHeight, to.drawnHeight)
        ZStack(alignment: .topLeading) {
            WebGlow(layout: showsTo ? to : from)
            // The rings before, fading as the new ones come.
            if from.tier != to.tier {
                WebBands(layout: from).opacity(showsTo ? 0 : 1)
            }
            WebBands(layout: to, trim: from.tier == to.tier ? [1, 1, 1] : drawn)
            if still {
                // Reduce Motion: no drawing and no flying, the old web fades into the new one.
                faces(from, matched: false).opacity(showsTo ? 0 : 1)
                faces(to, matched: false).opacity(showsTo ? 1 : 0)
            } else if showsTo {
                faces(to, matched: true)
            } else {
                faces(from, matched: true)
            }
            WebCenterFace(owner: owner, diameter: CGFloat((showsTo ? to : from).centerDiameter))
                .position(x: CGFloat((showsTo ? to : from).center.x), y: CGFloat((showsTo ? to : from).center.y))
        }
        .frame(width: CGFloat(to.side), height: CGFloat(h), alignment: .topLeading)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityHidden(true)
        .task {
            guard animates, from != to else {
                showsTo = true
                drawn = [1, 1, 1]
                return
            }
            if still {
                // The crossfade at 0.7 s (xfAt).
                drawn = [1, 1, 1]
                try? await Task.sleep(nanoseconds: 700_000_000)
                withAnimation(.easeInOut(duration: 0.45)) { showsTo = true }
                return
            }
            // The ring draws at webAt + 120 ms, 1 s each, 160 ms apart; faces glide at webAt + 200.
            try? await Task.sleep(nanoseconds: UInt64((WebLook.webAt + 0.12) * 1e9))
            guard !Task.isCancelled else { return }
            for i in 0..<3 {
                withAnimation(.easeInOut(duration: WebLook.drawDur).delay(Double(i) * WebLook.drawStagger)) { drawn[i] = 1 }
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
            withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: WebLook.glideDur)) { showsTo = true }
        }
    }

    private func faces(_ layout: PeopleWebLayout, matched: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(layout.nodes, id: \.id) { node in
                if let row = rows[node.id] {
                    face(row, node, matched: matched)
                }
            }
        }
    }

    private func face(_ row: PeopleRow, _ node: PeopleWebNode, matched: Bool) -> some View {
        let d = CGFloat(node.diameter)
        let label = named[row.id]
        return PeopleFaceImage(row: row, face: row.avatarUrl.map { PeopleFace.avatar($0) } ?? PeopleFace.initial, size: d)
            .overlay(alignment: .top) {
                if let label {
                    Text(label)
                        .font(WebLook.mono(12)).foregroundColor(WebLook.text2)
                        .lineLimit(1).fixedSize()
                        .offset(y: d + 3)
                }
            }
            .opacity(dimsOthers && label == nil ? 0.42 : 1)
            // Reduce Motion draws both webs at once: no view there is a source, so nothing glides.
            .matchedGeometryEffect(id: matched ? row.id : "still." + row.id, in: space, isSource: matched)
            .position(x: CGFloat(node.center.x), y: CGFloat(node.center.y))
            .transition(.asymmetric(insertion: .offset(y: 80).combined(with: .opacity), removal: .opacity))
            .animation(matched ? Animation.timingCurve(0.22, 1, 0.36, 1, duration: WebLook.flyDur) : nil, value: showsTo)
    }
}

// MARK: - After logging: the rank, then the web

/// A row of a solo night's "where it sits in your nights".
struct RankNeighbour: Identifiable, Equatable {
    let position: Int
    let title: String
    let score: String?
    let isTonight: Bool
    let photo: UIImage?
    let photoURL: String?
    var id: Int { position }

    static func == (a: RankNeighbour, b: RankNeighbour) -> Bool {
        a.position == b.position && a.title == b.title && a.score == b.score && a.isTonight == b.isTonight
    }
}

/// What the page after logging shows.
struct RankMomentData {
    let title: String
    /// Stored "yyyy-MM-dd".
    let date: String
    let position: Int
    let total: Int
    /// "9.4", nil while scores are hidden.
    let score: String?
    /// "just under Summer Friday at Westlight", nil for a #1.
    let justUnder: String?
    let photo: UIImage?
    let moment: WebMoment
    let owner: CircleOwner
    var neighbours: [RankNeighbour] = []
}

/// The page after "Who was there?": the rank on a dark ground, then the web and its line, then
/// one Done. A tap anywhere closes it.
struct RankMomentPage: View {
    let data: RankMomentData
    let onDone: () -> Void
    var animates = true
    var reduceMotionOverride: Bool? = nil

    @State private var shownRank: Int
    @State private var rankIn: CGFloat = 0
    @State private var subIn = false
    @State private var webIn = false
    @State private var headIn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var still: Bool { reduceMotionOverride ?? reduceMotion }

    init(data: RankMomentData, onDone: @escaping () -> Void, animates: Bool = true, reduceMotionOverride: Bool? = nil) {
        self.data = data
        self.onDone = onDone
        self.animates = animates
        self.reduceMotionOverride = reduceMotionOverride
        _shownRank = State(initialValue: data.position)
    }

    private var moment: WebMoment { data.moment }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                WebLook.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    band
                    zone(width: Double(geo.size.width) - 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Button(action: onDone) {
                        Text("Done")
                            .font(.system(size: 17, weight: .bold)).foregroundColor(WebLook.bg)
                            .frame(maxWidth: .infinity).frame(height: 56)
                            .background(Capsule().fill(WebLook.text))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16).padding(.bottom, 8)
                    .accessibilityIdentifier("moment.done")
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onDone)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(RankMomentCopy.pageLabel(title: data.title, position: data.position,
                                                     justUnder: data.justUnder, moment: moment))
        .accessibilityAction(named: "Done", onDone)
        .task { await play() }
    }

    // MARK: The rank

    private var band: some View {
        ZStack(alignment: .top) {
            WebLook.ground
            // The sky stands in as its pocket of night over the place.
            RadialGradient(colors: [WebLook.fixed(0x2A2330, 0.9), .clear], center: UnitPoint(x: 0.5, y: 0.57),
                           startRadius: 0, endRadius: 250)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    thumb
                    VStack(alignment: .leading, spacing: 0) {
                        Text(RankMomentCopy.savedLine(date: data.date))
                            .font(WebLook.mono(11.5)).foregroundColor(WebLook.groundSmall)
                        Text(data.title)
                            .font(WebLook.serif(19)).foregroundColor(WebLook.groundText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20).padding(.top, 58)
                Text("#\(shownRank)")
                    .font(WebLook.serif(96, italic: true)).tracking(-3.8)
                    .monospacedDigit()
                    // "#1,204" shrinks to the band's width instead of running off it.
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(WebLook.rankGradient)
                    .frame(height: 122)
                    .padding(.horizontal, 20)
                    .padding(.top, 104 - 58 - 46)
                    .opacity(Double(min(1, rankIn * 1.6)))
                    .scaleEffect(0.84 + 0.16 * rankIn, anchor: UnitPoint(x: 0.5, y: 0.6))
                    .offset(y: 18 * (1 - rankIn))
                Text(RankMomentCopy.ofYourNights)
                    .font(WebLook.mono(13)).foregroundColor(WebLook.groundOf)
                    .frame(height: 18)
                    .padding(.top, 230 - 104 - 122)
                    .opacity(subIn ? 1 : 0)
                if let detail = RankMomentCopy.detailLine(score: data.score, justUnder: data.justUnder) {
                    Text(detail)
                        .font(.system(size: 14)).foregroundColor(WebLook.groundDetail)
                        .multilineTextAlignment(.center).lineLimit(2)
                        .padding(.horizontal, 24).padding(.top, 252 - 230 - 18)
                        .opacity(subIn ? 1 : 0)
                }
                Spacer(minLength: 0)
            }
        }
        // The band is a fixed picture 300 pt tall: past XL its words ran out of it.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(height: 300)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 36, bottomTrailingRadius: 36))
        .ignoresSafeArea(edges: .top)
        .environment(\.colorScheme, .dark)
    }

    private var thumb: some View {
        Group {
            if let photo = data.photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                WebLook.fixed(0x2B2826).overlay {
                    Image(systemName: "moon.stars").font(.system(size: 18)).foregroundColor(WebLook.g[0])
                }
            }
        }
        .frame(width: 46, height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 1))
        .accessibilityHidden(true)
    }

    // MARK: The web and its line

    private func zone(width: Double) -> some View {
        VStack(spacing: 4) {
            if moment.showsWeb {
                web(width: width).opacity(webIn ? 1 : 0)
            }
            VStack(spacing: 6) {
                Text(moment.title)
                    .font(WebLook.serif(moment.isUnlock ? 27 : 24)).tracking(-0.4)
                    .foregroundColor(WebLook.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let sub = moment.subtitle {
                    Text(sub)
                        .font(WebLook.mono(13)).foregroundColor(WebLook.text2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 24)
            .opacity(headIn ? 1 : 0)
            if !moment.showsWeb && !data.neighbours.isEmpty {
                ladder.padding(.top, 14).opacity(webIn ? 1 : 0)
            }
        }
    }

    private func web(width: Double) -> some View {
        let byId = Dictionary((moment.peopleBefore + moment.peopleAfter).map { ($0.key, $0.row) },
                              uniquingKeysWith: { _, b in b })
        let o = WebMomentSize.options(tier: moment.tierAfter, kind: moment.kind, available: width)
        let after = WebMomentSize.layout(moment.peopleAfter, tier: moment.tierAfter, o)
        let before = WebMomentSize.layout(moment.peopleBefore, tier: moment.tierBefore, o)
        var named: [String: String] = [:]
        for key in moment.tonightKeys {
            guard let p = moment.peopleAfter.first(where: { $0.key == key }) else { continue }
            named[key] = moment.joinedKeys.contains(key) ? "\(p.row.firstName) new" : "\(p.row.firstName) \(p.nights)"
        }
        return WebMomentWeb(from: before, to: after, rows: byId, owner: data.owner, named: named,
                            dimsOthers: !moment.isUnlock, animates: animates, reduceMotionOverride: reduceMotionOverride)
    }

    private var ladder: some View {
        VStack(spacing: 0) {
            ForEach(Array(data.neighbours.enumerated()), id: \.element.id) { i, n in
                HStack(spacing: 12) {
                    Text("\(n.position)")
                        .font(WebLook.serif(19)).foregroundColor(n.isTonight ? WebLook.text : WebLook.text2)
                        .frame(width: 24)
                    Group {
                        if let photo = n.photo {
                            Image(uiImage: photo).resizable().scaledToFill()
                        } else if let url = n.photoURL {
                            ProfilePhoto(url: url)
                        } else {
                            WebLook.fill.overlay {
                                Image(systemName: "moon.stars").font(.system(size: 16)).foregroundColor(WebLook.text2)
                            }
                        }
                    }
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(n.isTonight ? 4 : 0)
                    .overlay {
                        if n.isTonight {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(WebLook.fixed(0xF9A8C9), lineWidth: 2)
                        }
                    }
                    .padding(n.isTonight ? -4 : 0)
                    Text(n.title)
                        .font(WebLook.serif(17)).foregroundColor(n.isTonight ? WebLook.text : WebLook.text2)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let s = n.score {
                        Text(s).font(WebLook.serif(18)).foregroundColor(n.isTonight ? WebLook.text : WebLook.text2)
                    }
                }
                .frame(minHeight: 64)
                .overlay(alignment: .top) {
                    if i > 0 { Rectangle().fill(WebLook.line).frame(height: 1) }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(WebLook.card))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(WebLook.glassLine, lineWidth: 1))
        .padding(.horizontal, 16)
    }

    // MARK: Timing (the mockup's MO)

    private func headAt() -> Double {
        if still { return 1.0 }
        switch moment.kind {
        case .solo: return 0.7
        case .newTier:
            let draw = WebLook.webAt + 0.12 + WebLook.drawDur + Double(max(0, PeopleWeb.drawnRings(moment.tierAfter) - 1)) * WebLook.drawStagger
            let glide = WebLook.webAt + 0.2 + WebLook.glideDur
            let fly = WebLook.webAt + 0.3 + Double(max(0, moment.joinedKeys.count - 1)) * 0.15 + WebLook.flyDur
            return max(draw, glide, fly) + 0.08
        case .joined:
            return WebLook.webAt + 0.3 + Double(max(0, moment.joinedKeys.count - 1)) * 0.15 + WebLook.flyDur + 0.06
        default: return WebLook.webAt + 0.7 + 0.3
        }
    }

    private func play() async {
        guard animates else {
            rankIn = 1; subIn = true; webIn = true; headIn = true
            return
        }
        if still {
            withAnimation(.easeOut(duration: 0.3)) { rankIn = 1 }
            withAnimation(.easeOut(duration: 0.38).delay(0.15)) { subIn = true }
            webIn = true
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            withAnimation(.easeOut(duration: 0.35)) { headIn = true }
            return
        }
        // The rank counts up into place: #7, #6 ... #2 in about half a second.
        let steps = RankMomentCopy.countSteps(position: data.position, total: data.total)
        shownRank = steps.first ?? data.position
        try? await Task.sleep(nanoseconds: UInt64(WebLook.rankAt * 1e9))
        withAnimation(.spring(response: WebLook.rankDur, dampingFraction: 0.72)) { rankIn = 1 }
        withAnimation(.easeOut(duration: WebLook.subDur).delay(WebLook.subAt - WebLook.rankAt)) { subIn = true }
        withAnimation(.easeOut(duration: 0.38).delay(WebLook.webAt - 0.12 - WebLook.rankAt)) { webIn = true }
        let each = WebLook.rankDur / Double(max(steps.count, 1))
        for n in steps.dropFirst() {
            try? await Task.sleep(nanoseconds: UInt64(each * 1e9))
            guard !Task.isCancelled else { return }
            shownRank = n
        }
        shownRank = data.position
        let wait = max(0, headAt() - WebLook.rankAt - WebLook.rankDur)
        try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.55)) { headIn = true }
    }
}

// MARK: - Importers

/// "Your web, from 40 nights": the rings draw, faces come in from the inside out, the nights
/// count up, and your #1 so far under it. Skip finishes it at once; Continue moves on. Once.
struct ImportWebMomentView: View {
    let nights: Int
    let people: [WebPerson]
    let tier: WebTier
    let owner: CircleOwner
    let topTitle: String?
    let topScore: String?
    let topPhotoURL: String?
    let onContinue: () -> Void
    var animates = true

    @State private var shownNights = 0
    @State private var drawn: [CGFloat] = [0, 0, 0]
    @State private var facesIn = false
    @State private var done = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = min(372, Double(geo.size.width) - 16)
            let layout = tier == .sky
                ? PeopleWeb.layout(people: people.map(\.row), privateCount: 0, width: w)
                : PeopleWeb.layout(people: people.map(\.row), tier: tier, width: w)
            ZStack(alignment: .top) {
                WebLook.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    header
                    // On a small phone the web and the card are taller than what's left: they scroll,
                    // and Continue stays on screen (it was pushed off the bottom, with no way on).
                    ViewThatFits(in: .vertical) {
                        webAndCard(layout)
                        ScrollView { webAndCard(layout) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    Button(action: onContinue) {
                        Text(WebImportMoment.next)
                            .font(.system(size: 17, weight: .bold)).foregroundColor(WebLook.bg)
                            .frame(maxWidth: .infinity).frame(height: 56)
                            .background(Capsule().fill(WebLook.text))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
            }
        }
        .task { await play() }
    }

    private func webAndCard(_ layout: PeopleWebLayout) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                WebGlow(layout: layout)
                WebBands(layout: layout, trim: drawn)
                ForEach(layout.nodes, id: \.id) { node in
                    if let p = people.first(where: { $0.key == node.id }) {
                        PeopleFaceImage(row: p.row, face: p.avatarUrl.map { PeopleFace.avatar($0) } ?? PeopleFace.initial,
                                        size: CGFloat(node.diameter))
                            .scaleEffect(facesIn ? 1 : 0.3)
                            .opacity(facesIn ? 1 : 0)
                            .animation(reduceMotion ? nil : Animation.spring(response: 0.45, dampingFraction: 0.68)
                                .delay(0.3 + 0.12 * Double(node.ring.rawValue)), value: facesIn)
                            .position(x: CGFloat(node.center.x), y: CGFloat(node.center.y))
                    }
                }
                WebCenterFace(owner: owner, diameter: CGFloat(layout.centerDiameter))
                    .position(x: CGFloat(layout.center.x), y: CGFloat(layout.center.y))
            }
            .frame(width: CGFloat(layout.side), height: CGFloat(layout.drawnHeight), alignment: .topLeading)
            .accessibilityHidden(true)
            .padding(.top, 12)
            if let topTitle {
                topCard(topTitle).padding(.top, 12).opacity(done ? 1 : 0)
            }
        }
    }

    private var header: some View {
        ZStack(alignment: .topLeading) {
            WebLook.ground
            VStack(alignment: .leading, spacing: 0) {
                Text(WebImportMoment.kicker)
                    .font(WebLook.mono(11.5)).foregroundColor(WebLook.groundSmall)
                    .frame(height: 16)
                Text(WebImportMoment.title(nights: shownNights))
                    .font(WebLook.serif(28, italic: true)).tracking(-0.56).monospacedDigit()
                    .foregroundColor(WebLook.groundText)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(height: 34).padding(.top, 2)
                    .accessibilityLabel(WebImportMoment.title(nights: nights))
                    .accessibilityAddTraits(.isHeader)
                Text(WebImportMoment.subtitle)
                    .font(.system(size: 14)).foregroundColor(WebLook.groundDetail)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 24).padding(.top, 104)
            if !done {
                HStack {
                    Spacer()
                    Button(action: finish) {
                        Text(WebImportMoment.skip)
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(WebLook.groundText)
                            .padding(.horizontal, 18).frame(height: 44)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.trailing, 12).padding(.top, 52)
            }
        }
        .frame(height: 226)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 36, bottomTrailingRadius: 36))
        .ignoresSafeArea(edges: .top)
        .environment(\.colorScheme, .dark)
    }

    private func topCard(_ title: String) -> some View {
        HStack(spacing: 12) {
            Group {
                if let url = topPhotoURL {
                    ProfilePhoto(url: url)
                } else {
                    WebLook.fill.overlay {
                        Image(systemName: "moon.stars").font(.system(size: 22)).foregroundColor(WebLook.text2)
                    }
                }
            }
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(WebImportMoment.topLabel).font(WebLook.mono(11.5)).foregroundColor(WebLook.text2)
                Text(title).font(WebLook.serif(18)).foregroundColor(WebLook.text).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let topScore {
                Text(topScore).font(WebLook.serif(24)).foregroundColor(WebLook.text)
            }
        }
        .padding(.leading, 8).padding(.vertical, 8).padding(.trailing, 14)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(WebLook.card))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(WebLook.glassLine, lineWidth: 1))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }

    private func play() async {
        guard animates, !reduceMotion else { finish(); return }
        // Rings at 160 ms, 900 ms each, 200 ms apart; the count ticks up; words at 1.95 s.
        try? await Task.sleep(nanoseconds: 160_000_000)
        for i in 0..<3 {
            withAnimation(.easeInOut(duration: 0.9).delay(Double(i) * 0.2)) { drawn[i] = 1 }
        }
        facesIn = true
        let steps = 24
        for k in 1...steps {
            try? await Task.sleep(nanoseconds: 1_790_000_000 / UInt64(steps))
            guard !Task.isCancelled, !done else { return }
            shownNights = Int((Double(nights) * Double(k) / Double(steps)).rounded())
        }
        finish()
    }

    private func finish() {
        shownNights = nights
        drawn = [1, 1, 1]
        facesIn = true
        withAnimation(.easeOut(duration: 0.35)) { done = true }
    }
}

// MARK: - Profile pieces

/// The profile's section heading: "Your top 10" with "All 10" on the right.
struct WebSectionHeading: View {
    let title: String
    var action: (title: String, run: () -> Void)? = nil
    /// Less right under a row of tabs.
    var top: CGFloat = 30

    var body: some View {
        HStack(alignment: .center) {
            Text(title)
                .font(WebLook.serif(21)).foregroundColor(WebLook.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let action {
                Button(action: action.run) {
                    Text(action.title)
                        .font(WebLook.mono(12.5, weight: .medium)).foregroundColor(WebLook.text)
                        .padding(.horizontal, 12).frame(minHeight: 32)
                        .background(Capsule().fill(WebLook.fill))
                        .frame(minHeight: Theme.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 24).padding(.trailing, 14).padding(.top, top).padding(.bottom, 12)
    }
}

/// Two of you, on your profile: the pair drawn small, "You and Sam / 9 nights together / last on
/// Dec 19". A tap lists your nights together.
struct PeoplePairCard: View {
    let row: PeopleRow
    let owner: CircleOwner
    let onTap: () -> Void

    private var lastLine: String? {
        PeopleWebCopy.shortDate(row.lastNightAt).map { "last on \($0)" }
    }

    var body: some View {
        let layout = PeopleWeb.layout(people: [row], tier: .twoOfYou, width: 170, scale: 0.78, height: 92)
        Button(action: { FaceliftHaptics.play(.open); onTap() }) {
            HStack(spacing: 4) {
                ZStack(alignment: .topLeading) {
                    WebGlow(layout: layout)
                    WebBands(layout: layout)
                    if let node = layout.nodes.first {
                        PeopleFaceImage(row: row, face: row.avatarUrl.map { PeopleFace.avatar($0) } ?? PeopleFace.initial,
                                        size: CGFloat(node.diameter))
                            .position(x: CGFloat(node.center.x), y: CGFloat(node.center.y))
                    }
                    WebCenterFace(owner: owner, diameter: CGFloat(layout.centerDiameter))
                        .position(x: CGFloat(layout.center.x), y: CGFloat(layout.center.y))
                }
                .frame(width: 170, height: 92, alignment: .topLeading)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You and \(row.firstName)")
                        .font(WebLook.serif(19)).foregroundColor(WebLook.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(PeopleListCopy.nightsTogether(row.nightsTogether))
                        .font(WebLook.mono(11.5)).foregroundColor(WebLook.text2)
                    if let lastLine {
                        Text(lastLine).font(WebLook.mono(11.5)).foregroundColor(WebLook.text2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
                    .foregroundColor(WebLook.text2)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4).padding(.trailing, 16)
            .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(WebLook.card))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(WebLook.glassLine, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["You and \(row.firstName)", PeopleListCopy.nightsTogether(row.nightsTogether), lastLine]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}

/// One of your nights, ready for the profile's sections.
struct ProfileNightItem: Identifiable {
    let position: Int
    let night: Evening
    let photoURL: String?
    let score: String?
    /// "with Sam", "with Sam and Jake", "just you".
    let withLine: String
    var id: String { night.id }
}

private func nightPhoto(_ url: String?, icon: CGFloat) -> some View {
    Group {
        if let url {
            ProfilePhoto(url: url)
        } else {
            LinearGradient(colors: [WebLook.fixed(0x3A2A33), WebLook.fixed(0x1F1D1B)], startPoint: .top, endPoint: .bottom)
                .overlay { Image(systemName: "moon.stars").font(.system(size: icon)).foregroundColor(WebLook.g[0]) }
        }
    }
}

/// Your #1, big: the photo with "your #1", then the title, the score and "Aug 14 · Westlight ·
/// with Sam".
struct OwnTopNightCard: View {
    let item: ProfileNightItem
    let detail: String
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 0) {
                nightPhoto(item.photoURL, icon: 30)
                    .frame(height: 170).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        Text("your #1")
                            .font(WebLook.mono(11.5, weight: .medium)).foregroundColor(WebLook.groundText)
                            .padding(.horizontal, 9).frame(height: 24)
                            .background(Capsule().fill(Color.black.opacity(0.45)))
                            .padding(12)
                    }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(item.night.title)
                        .font(WebLook.serif(21)).foregroundColor(WebLook.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let score = item.score {
                        Text(score).font(WebLook.serif(22)).foregroundColor(WebLook.text)
                    }
                }
                .padding(.horizontal, 10).padding(.top, 12)
                Text(detail)
                    .font(.system(size: 12)).foregroundColor(WebLook.text2)
                    .padding(.horizontal, 10).padding(.top, 3).padding(.bottom, 12)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(WebLook.card))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(WebLook.glassLine, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Your number 1 night", item.night.title, detail, item.score.map { "scored \($0)" }]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}

/// "Your top 10": rows on a card (under your #1), or the strip of tall photo cards.
struct OwnTopTenSection: View {
    static let heading = "Your top 10"

    let items: [ProfileNightItem]
    let strip: Bool
    let onOpen: (String) -> Void

    var body: some View {
        if strip {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(items) { tile($0) }
                }
                .padding(.horizontal, 16).padding(.bottom, 2)
            }
        } else {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    row(item)
                        .overlay(alignment: .top) {
                            if i > 0 { Rectangle().fill(WebLook.line).frame(height: 1) }
                        }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(WebLook.card))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(WebLook.glassLine, lineWidth: 1))
            .padding(.horizontal, 16)
        }
    }

    private func label(_ item: ProfileNightItem) -> String {
        ["Number \(item.position)", item.night.title, ProfileShelf.shortDay(item.night.date), item.withLine,
         item.score.map { "scored \($0)" }].compactMap { $0 }.joined(separator: ", ")
    }

    private func row(_ item: ProfileNightItem) -> some View {
        Button { onOpen(item.night.id) } label: {
            HStack(spacing: 12) {
                Text("\(item.position)")
                    .font(WebLook.serif(18)).foregroundColor(WebLook.text)
                    .frame(width: 22)
                nightPhoto(item.photoURL, icon: 16)
                    .frame(width: 50, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.night.title)
                        .font(WebLook.serif(17)).foregroundColor(WebLook.text)
                        .lineLimit(2)
                    Text([ProfileShelf.shortDay(item.night.date), item.withLine].compactMap { $0 }.joined(separator: " · "))
                        .font(WebLook.mono(11.5)).foregroundColor(WebLook.text2)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let score = item.score {
                    Text(score).font(WebLook.serif(18)).foregroundColor(WebLook.text)
                }
            }
            .padding(.vertical, 8)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(item))
        .accessibilityAddTraits(.isButton)
    }

    private func tile(_ item: ProfileNightItem) -> some View {
        Button { onOpen(item.night.id) } label: {
            ZStack(alignment: .topLeading) {
                nightPhoto(item.photoURL, icon: 24)
                    .frame(width: 132, height: 184)
                LinearGradient(stops: [
                    .init(color: WebLook.fixed(0x080605, 0.55), location: 0),
                    .init(color: .clear, location: 0.34), .init(color: .clear, location: 0.44),
                    .init(color: WebLook.fixed(0x080605, 0.92), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("#").font(WebLook.serif(20, italic: true)).opacity(0.85)
                    Text("\(item.position)").font(WebLook.serif(34, italic: true)).tracking(-0.7)
                }
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.5), radius: 5)
                .padding(.leading, 11).padding(.top, 6)
                if let score = item.score {
                    Text(score)
                        .font(WebLook.mono(11.5, weight: .medium)).foregroundColor(.white.opacity(0.92))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 11).padding(.top, 14)
                }
                VStack(alignment: .leading, spacing: 9) {
                    Spacer(minLength: 0)
                    Text(item.night.title)
                        .font(WebLook.serif(14)).foregroundColor(.white)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Text(ProfileShelf.shortDay(item.night.date) ?? "")
                        .font(WebLook.mono(10.5)).foregroundColor(.white.opacity(0.72))
                }
                .padding(.leading, 11).padding(.trailing, 10).padding(.bottom, 9)
            }
            .frame(width: 132, height: 184)
            .background(WebLook.fixed(0x1A1716))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(item))
        .accessibilityAddTraits(.isButton)
    }
}

/// "Your nights": your latest six as a grid of photos with their dates.
struct OwnNightsGrid: View {
    let items: [ProfileNightItem]
    let onOpen: (String) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(items) { item in
                Button { onOpen(item.night.id) } label: {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                        .overlay { nightPhoto(item.photoURL, icon: 20) }
                        .overlay {
                            LinearGradient(stops: [.init(color: .clear, location: 0.55),
                                                   .init(color: WebLook.fixed(0x080605, 0.6), location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                        .overlay(alignment: .bottomLeading) {
                            Text(ProfileShelf.shortDay(item.night.date) ?? "")
                                .font(WebLook.mono(10.5)).foregroundColor(.white)
                                .shadow(color: .black.opacity(0.7), radius: 3)
                                .padding(.leading, 8).padding(.bottom, 7)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel([item.night.title, ProfileShelf.shortDay(item.night.date)].compactMap { $0 }
                    .joined(separator: ", "))
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 6)
    }
}

// MARK: - Screenshots

#if DEBUG
/// Debug builds only: the web tiers screens for PR screenshots (`-LoreShotScreen <name>`), on
/// made-up nights, with no network calls. Each is drawn at the end of its moment.
/// - `web-moment-table`, `-orbit`, `-sky`: a new tier ("It's a table now", "Your first ring",
///   "Your whole sky").
/// - `web-moment-one`, `-same`, `-new`, `-solo`: nobody moved, the same people, someone new, and a
///   night of your own. `web-moment-one-light`: light mode.
/// - `web-import`: "Your web, from 40 nights".
/// The profile at each tier is `web-tier-you-1` to `-4` (PeopleListScreenshots.swift).
enum WebTierShots {
    static let screens = ["web-moment-table", "web-moment-orbit", "web-moment-sky",
                          "web-moment-one", "web-moment-one-light", "web-moment-same", "web-moment-new",
                          "web-moment-solo", "web-import"]

    static let me = CircleOwner(id: "0de00000-0000-4000-8000-00000000a0a0", firstName: "Maya", initial: "M",
                                avatarURL: nil)

    private static func p(_ name: String, _ nights: Int, _ last: String = "2026-12-12") -> WebPerson {
        WebPerson(key: "u:" + name.lowercased(), name: name, nights: nights, lastDate: last,
                  userId: "shot-" + name.lowercased())
    }

    private static func people(_ list: [WebPerson]) -> [String: WebPerson] {
        Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private static func tonight(_ names: [String]) -> [WebNightPerson] {
        names.map { WebNightPerson(key: "u:" + $0.lowercased(), name: $0, userId: "shot-" + $0.lowercased()) }
    }

    private static let fourteen = [p("Ben", 13), p("Sam", 12), p("Ava", 6), p("Jake", 5), p("Nina", 4), p("Theo", 3),
                                   p("Leo", 3), p("Dana", 2), p("Omar", 2), p("Jules", 2), p("Eli", 1), p("Zoe", 1),
                                   p("Rae", 1), p("Ivy", 1)]

    static func moment(_ name: String) -> WebMoment? {
        let base = name.replacingOccurrences(of: "-light", with: "")
        switch base {
        case "web-moment-table":
            return WebMoment.make(before: people([p("Sam", 9)]), tonight: tonight(["Sam", "Jake"]), date: "2026-12-19", seen: 1)
        case "web-moment-orbit":
            return WebMoment.make(before: people([p("Sam", 10), p("Ava", 4), p("Jake", 3), p("Theo", 2)]),
                                  tonight: tonight(["Sam", "Ben"]), date: "2026-12-19", seen: 2)
        case "web-moment-sky":
            return WebMoment.make(before: people(fourteen), tonight: tonight(["Ben", "Sam", "Noor"]), date: "2026-12-19", seen: 3)
        case "web-moment-one":
            return WebMoment.make(before: people([p("Sam", 8)]), tonight: tonight(["Sam"]), date: "2026-12-19", seen: 1)
        case "web-moment-same":
            return WebMoment.make(before: people(fourteen + [p("Max", 1)]), tonight: tonight(["Sam", "Ben"]),
                                  date: "2026-12-19", seen: 4)
        case "web-moment-new":
            return WebMoment.make(before: people([p("Sam", 11), p("Ava", 5), p("Ben", 4), p("Jake", 3), p("Nina", 2)]),
                                  tonight: tonight(["Sam", "Jules"]), date: "2026-12-19", seen: 3)
        case "web-moment-solo":
            return WebMoment.make(before: people([p("Sam", 9)]), tonight: [], date: "2026-12-19", seen: 1)
        default:
            return nil
        }
    }

    static func data(_ name: String) -> RankMomentData? {
        guard let moment = moment(name) else { return nil }
        let solo = moment.kind == .solo
        return RankMomentData(
            title: solo ? "Late set at Smalls" : "WV Holiday Bar Crawl", date: "2026-12-19",
            position: solo ? 3 : 2, total: 14, score: solo ? "9.0" : "9.4",
            justUnder: RankMomentCopy.justUnder(solo ? "Dante after work" : "Summer Friday at Westlight"),
            photo: nil, moment: moment, owner: me,
            neighbours: solo ? [RankNeighbour(position: 2, title: "Dante after work", score: "9.1", isTonight: false, photo: nil, photoURL: nil),
                                RankNeighbour(position: 3, title: "Late set at Smalls", score: "9.0", isTonight: true, photo: nil, photoURL: nil),
                                RankNeighbour(position: 4, title: "Employees Only, late", score: "8.6", isTonight: false, photo: nil, photoURL: nil)]
                : [])
    }
}

/// One web tiers screenshot screen. `ScreenshotHarness` opens it for `WebTierShots.screens`.
struct WebTierShotScreen: View {
    let name: String

    var body: some View {
        Group {
            if name == "web-import" {
                ImportWebMomentView(nights: 40, people: WebMoment.ordered(Dictionary(
                    (0..<25).map { i -> (String, WebPerson) in
                        let names = ["Ben", "Sam", "Ava", "Jake", "Nina", "Theo", "Leo", "Dana", "Omar", "Jules", "Eli",
                                     "Zoe", "Rae", "Ivy", "Max", "Noor", "Kai", "Dev", "Gia", "Hal", "Uma", "Cal",
                                     "Fin", "Wes", "Ada"]
                        let n = [14, 9, 6, 5, 4, 3, 2, 2, 2, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1][i]
                        return ("u:\(i)", WebPerson(key: "u:\(i)", name: names[i], nights: n, lastDate: "2026-12-12",
                                                    userId: "shot-\(i)"))
                    }, uniquingKeysWith: { a, _ in a })),
                    tier: .sky, owner: WebTierShots.me, topTitle: "Summer Friday at Westlight", topScore: "9.8",
                    topPhotoURL: nil, onContinue: {}, animates: false)
            } else if let data = WebTierShots.data(name) {
                RankMomentPage(data: data, onDone: {}, animates: false)
            }
        }
        .preferredColorScheme(name.hasSuffix("-light") ? .light : .dark)
    }
}
#endif
