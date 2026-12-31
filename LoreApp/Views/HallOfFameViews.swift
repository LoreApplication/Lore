import SwiftUI
import UIKit
import LoreCore

// Hall of Fame (LoreCore HallOfFame.swift): the orb and everywhere it shows.
//
// - `HallOfFameOrb`: the gold seal (dark disc, gold bezel, laurels, north star, "HALL OF FAME"),
//   simpler at small sizes. Drawn, not a sticker: no white outline, no tilt, no slap. Its faint
//   gold halo breathes; Reduce Motion holds it still.
// - `HallOfFameTitle`: the orb next to "Hall of Fame" in Gelasio italic (the system serif italic
//   until the facelift's fonts land, #350).
// - `HallOfFameAskCard`: the quiet card on the reveal, after the rank lands. "Hall of Fame?",
//   then the orb fills and "In your Hall of Fame", with Send under it. A full year offers the swap.
// - `HallOfFameFriendsLine`: "Ben and Jake put this in their Hall of Fame", with their faces.
// - `HallOfFameShelf`: the profile's row of Hall of Fame nights.
// - `HallOfFameStub`: the older polaroid card's ticket stub.
// - `HallOfFameSend`: "Send to Ben and Jake" renders the card and opens the iOS share sheet
//   (Messages is one tap in it). Lore never sends anything itself.

// MARK: - Haptics

/// The Hall of Fame's two haptics, through `FaceliftHaptics`, so Lore's haptics switch covers
/// them (System Haptics off in Settings still means silent).
@MainActor
enum HallOfFameHaptics {
    /// Going in: three rising taps, then success (the mockup's reward pattern).
    static func marked() { FaceliftHaptics.play(.hallOfFame) }

    /// Taking it out: one light tap, nothing more.
    static func removed() { FaceliftHaptics.play(RevealHaptic.light) }
}

// MARK: - Tokens

/// The mockups' tokens (core-memory v1/v2 on Facelift v2: `#phone` and `#phone.light`), so the
/// Hall of Fame pieces match them exactly. The same values as #350's `FaceliftPalette`; these move
/// onto `Facelift.Colors` once that lands.
enum HallOfFameInk {
    private static func pair(_ light: UInt32, _ dark: UInt32, _ lightAlpha: CGFloat = 1, _ darkAlpha: CGFloat = 1) -> Color {
        func ui(_ hex: UInt32, _ a: CGFloat) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: a)
        }
        return Color(UIColor { $0.userInterfaceStyle == .dark ? ui(dark, darkAlpha) : ui(light, lightAlpha) })
    }
    /// --card
    static let card = pair(0xF6F4F1, 0x1F1D1B)
    /// --fill
    static let fill = pair(0xEEEBE7, 0x2B2826)
    /// --text, --text2
    static let text = pair(0x1A1614, 0xF3EEE6)
    static let text2 = pair(0x6B635C, 0x9E968E)
    /// --glassline: a card's 1 pt edge.
    static let glassLine = pair(0x000000, 0xFFFFFF, 0.08, 0.10)
    /// --ink: initials on a face.
    static let ink = Color(hex: "1A1614")
    /// The marked card's edge, ring and glow (`#cm.on`, and `.light #cm.on`).
    static let markedEdge = Color(red: 1, green: 203 / 255, blue: 164 / 255).opacity(0.45)
    static let markedRing = pair(0xF9A8C9, 0xFFCBA4, 0.30, 0.18)
    static let markedGlow = pair(0xF9A8C9, 0xF9A8C9, 0.75, 0.60)
    /// The night card's warm corner (`#nCore::before`).
    static let cornerGlow = pair(0xF9A8C9, 0xFFCBA4, 0.22, 0.20)
    /// Matte tones (`FACE` in the mockup) picked by id, for a night's tile. People's faces use
    /// `personFaceColor`, as their avatars do.
    static let faceTones = ["FFCBA4", "B5D3FF", "A7EBCB", "CDB4F6", "F9A8C9"].map { Color(hex: $0) }
    static func faceTone(_ id: String) -> Color {
        var h: UInt32 = 2166136261
        for b in id.lowercased().utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return faceTones[Int(h % UInt32(faceTones.count))]
    }
}

enum HallOfFameFont {
    /// Gelasio italic when it's in the app (the facelift's fonts, #350), else the system serif
    /// italic. Scales with Dynamic Type either way.
    static func italic(_ size: CGFloat, relativeTo style: Font.TextStyle = .body, semibold: Bool = false) -> Font {
        let name = semibold ? "Gelasio-SemiBoldItalic" : "Gelasio-Italic"
        if UIFont(name: name, size: size) != nil { return .custom(name, size: size, relativeTo: style) }
        return .system(size: size, weight: semibold ? .semibold : .regular, design: .serif).italic()
    }

    /// Gelasio semibold (upright), the mockup's `.serif`.
    static func serif(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        if UIFont(name: "Gelasio-SemiBold", size: size) != nil { return .custom("Gelasio-SemiBold", size: size, relativeTo: style) }
        return .system(size: size, weight: .semibold, design: .serif)
    }

    /// DM Mono, the mockup's `.mono` and `.lbl`; the system monospaced until #350's fonts land.
    static func mono(_ size: CGFloat, relativeTo style: Font.TextStyle = .caption) -> Font {
        if UIFont(name: "DMMono-Regular", size: size) != nil { return .custom("DMMono-Regular", size: size, relativeTo: style) }
        return .system(size: size, design: .monospaced)
    }
}

/// A face from the mockup (`.faces span`): a photo, or a matte pastel with the initial in ink,
/// ringed in the colour it sits on.
struct HallOfFameFace: View {
    let id: String
    let name: String
    var photoURL: String? = nil
    var size: CGFloat = 38
    var ring: Color = HallOfFameInk.card

    var body: some View {
        ZStack {
            // The same colour as this person's avatar beside it.
            personFaceColor(id)
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: (size * 0.4).rounded(), weight: .bold)).foregroundColor(HallOfFameInk.ink)
            if let photoURL, let url = URL(string: photoURL) {
                CachedImage(url: url, tile: size) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFill() } else { Color.clear }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(ring, lineWidth: 2))
        .accessibilityHidden(true)
    }
}

// MARK: - The orb (the gold seal)

/// The Hall of Fame's mark, the approved gold seal (the type keeps its first name, "orb"): a dark
/// disc in a gold bezel with a warm halo just outside it, 24 ticks' worth of engraving, two laurel
/// branches round a four-point north star, and "HALL OF FAME" along the lower edge. Drawn in the
/// mockup's 100 x 100 box and scaled to `size`; how much of it is drawn depends on the size
/// (`HallOfFameSeal.detail`). The same gold in both modes, on its own dark backing. Only the halo
/// breathes (opacity .6 to 1, scale 1 to 1.04, 2.8 s each way); Reduce Motion holds it still.
struct HallOfFameOrb: View {
    var size: CGFloat = 44
    /// False holds the halo still (Reduce Motion does too).
    var breathes = true
    /// False draws the ask's empty slot: a dashed ring around a faint grey ghost of the seal.
    var filled = true
    /// Seconds before the halo starts breathing, so a row of seals doesn't pulse in step
    /// (the mockup's `--dl`).
    var phase: Double = 0
    /// Kept for the seals laid on photos and shelf tiles. The seal draws the same either way: its
    /// dark backing and gold bezel are what keep it crisp there.
    var outlined = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabPageHidden) private var tabPageHidden
    @State private var breathe = false

    private var still: Bool { reduceMotion || !breathes || MotionEnv.still || MotionEnv.savesPower }

    var body: some View {
        ZStack {
            if filled {
                halo
                seal
            } else {
                seal.saturation(0).opacity(0.16)
                // Outside the bezel, so it may reach a point or so past `size`.
                let ring = CGFloat(HallOfFameSeal.emptyRingDiameter(size: Double(size)))
                Circle()
                    .strokeBorder(HallOfFameInk.text2,
                                  style: StrokeStyle(lineWidth: CGFloat(HallOfFameSeal.emptyRingWidth), dash: [3.5, 3]))
                    .frame(width: ring, height: ring)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear { if !tabPageHidden { startBreathing() } }
        // Under another tab it rests, or it would be worked out every frame for nobody.
        .onChange(of: tabPageHidden) { _, hidden in
            var stopped = Transaction()
            stopped.disablesAnimations = true
            withTransaction(stopped) { breathe = false }
            // Next turn, so it starts from rest.
            if !hidden { Task { @MainActor in startBreathing() } }
        }
    }

    private func startBreathing() {
        guard filled, !still else { return }
        withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true).delay(phase)) { breathe = true }
    }

    /// The warm glow just outside the bezel. Its own view, a little wider than `size`, so the
    /// seal's canvas doesn't clip it.
    private var halo: some View {
        let gold = Color(hex: "F4CF82")
        return Circle()
            .fill(RadialGradient(stops: [.init(color: gold.opacity(0), location: 0.72),
                                         .init(color: gold.opacity(0.22), location: 0.88),
                                         .init(color: gold.opacity(0), location: 1)],
                                 center: .center, startRadius: 0, endRadius: size * 0.5508))
            .frame(width: size * 1.02, height: size * 1.02)
            .scaleEffect(still || !breathe ? 1 : 1.04)
            .opacity(still || breathe ? 1 : 0.6)
            .allowsHitTesting(false)
    }

    private var seal: some View {
        let detail = HallOfFameSeal.detail(size: Double(size))
        return Canvas { ctx, box in
            ctx.scaleBy(x: box.width / 100, y: box.height / 100)
            SealArt.draw(.hallOfFame, in: ctx, detail: detail)
        }
    }
}

// MARK: - Drawing a seal

/// Lore's seals: the Hall of Fame's gold one and an ambassador's (`SealStyle`), from the same drawing.
enum SealArt {
    // Everything below is in the 100 x 100 box, centre 50, 50. Angles are degrees clockwise from
    // the right (90 is the bottom).

    private static let backing = Color(hex: "131110")

    private static func point(_ radius: CGFloat, _ degrees: CGFloat) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: 50 + radius * cos(a), y: 50 + radius * sin(a))
    }

    private static func circle(_ center: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
    }

    private static func line(_ from: CGPoint, _ to: CGPoint) -> Path {
        Path { p in
            p.move(to: from)
            p.addLine(to: to)
        }
    }

    static func draw(_ style: SealStyle, in ctx: GraphicsContext, detail: HallOfFameSeal.Detail) {
        let center = CGPoint(x: 50, y: 50)
        let bezel = circle(center, 45.5)
        ctx.fill(bezel, with: .color(backing.opacity(style.backingOpacity)))
        let ring = Gradient(stops: style.ring.map { .init(color: Color(hex: $0.hex), location: CGFloat($0.at)) })
        // Heavier when small, so the ring survives at 18 pt.
        ctx.stroke(bezel, with: .linearGradient(ring, startPoint: CGPoint(x: style.ringFrom.x, y: style.ringFrom.y),
                                                endPoint: CGPoint(x: style.ringTo.x, y: style.ringTo.y)),
                   lineWidth: CGFloat(detail == .small ? style.smallRingWidth : style.ringWidth))
        guard detail == .full else {
            drawStar(in: ctx, center: center, radius: 27)
            return
        }
        ctx.stroke(circle(center, 36.8), with: .color(Color(hex: "E8C27A").opacity(style.innerRingOpacity)), lineWidth: 0.9)
        drawTicks(style, in: ctx)
        drawLaurels(style, in: ctx)
        drawStar(in: ctx, center: CGPoint(x: 50, y: 48), radius: 18.5)
        drawLettering(style, in: ctx)
    }

    /// Every 15 degrees but the bottom arc, where the lettering sits; longer at the compass points.
    private static func drawTicks(_ style: SealStyle, in ctx: GraphicsContext) {
        for i in 0..<24 {
            let degrees = i * 15
            if style.tickGap.contains(degrees) { continue }
            let cardinal = i % 6 == 0
            ctx.stroke(line(point(cardinal ? 37.2 : 39.4, CGFloat(degrees)), point(CGFloat(style.tickOuter), CGFloat(degrees))),
                       with: .color(Color(hex: cardinal ? "F8DDA0" : "E6C17A").opacity(cardinal ? style.compassTickOpacity : style.tickOpacity)),
                       lineWidth: cardinal ? 1.2 : 0.85)
        }
    }

    private static func drawLaurels(_ style: SealStyle, in ctx: GraphicsContext) {
        for side in [CGFloat(-1), 1] {
            let p0 = CGPoint(x: 50 + side * 2.2, y: 77.5)
            let p1 = CGPoint(x: 50 + side * 31.5, y: 74.5)
            let p2 = CGPoint(x: 50 + side * 29.5, y: 36.5)
            var stem = Path()
            stem.move(to: p0)
            stem.addQuadCurve(to: p2, control: p1)
            ctx.stroke(stem, with: .color(Color(hex: "EBC378").opacity(style.stemOpacity)),
                       style: StrokeStyle(lineWidth: 1.05, lineCap: .round))
            for i in 0..<7 {
                let along = CGFloat(i) / 6
                let t = 0.10 + 0.86 * along
                let u = 1 - t
                let at = CGPoint(x: u * u * p0.x + 2 * u * t * p1.x + t * t * p2.x,
                                 y: u * u * p0.y + 2 * u * t * p1.y + t * t * p2.y)
                let tangent = atan2(2 * u * (p1.y - p0.y) + 2 * t * (p2.y - p1.y),
                                    2 * u * (p1.x - p0.x) + 2 * t * (p2.x - p1.x)) * 180 / .pi
                let length = 6.4 - 1.8 * along
                drawLeaf(in: ctx, at: at, degrees: tangent - side * 38, length: length, halfWidth: 1.55, hex: "F3D28C")
                drawLeaf(in: ctx, at: at, degrees: tangent + side * 26, length: length * 0.78, halfWidth: 1.3, hex: "DFB363")
            }
            // The berry at the tip.
            ctx.fill(circle(CGPoint(x: p2.x, y: p2.y - 1.1), 1.05), with: .color(Color(hex: "FCE3A8")))
        }
        // The tie where the stems meet.
        ctx.stroke(line(CGPoint(x: 47.6, y: 77.5), CGPoint(x: 52.4, y: 77.5)), with: .color(Color(hex: "F5D693")),
                   style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
    }

    private static func drawLeaf(in ctx: GraphicsContext, at: CGPoint, degrees: CGFloat, length: CGFloat,
                                 halfWidth: CGFloat, hex: String) {
        var leaf = Path()
        leaf.move(to: .zero)
        leaf.addQuadCurve(to: CGPoint(x: length, y: 0), control: CGPoint(x: length / 2, y: -halfWidth))
        leaf.addQuadCurve(to: .zero, control: CGPoint(x: length / 2, y: halfWidth))
        leaf.closeSubpath()
        var turned = ctx
        turned.translateBy(x: at.x, y: at.y)
        turned.rotate(by: .degrees(Double(degrees)))
        turned.fill(leaf, with: .color(Color(hex: hex)))
    }

    /// The gold north star with its dark four-point heart.
    private static func drawStar(in ctx: GraphicsContext, center c: CGPoint, radius R: CGFloat) {
        func p(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: c.x + dx, y: c.y + dy) }
        let waist = R * 0.18 * 0.6
        var star = Path()
        star.move(to: p(0, -R))
        star.addQuadCurve(to: p(R, 0), control: p(waist, -waist))
        star.addQuadCurve(to: p(0, R), control: p(waist, waist))
        star.addQuadCurve(to: p(-R, 0), control: p(-waist, waist))
        star.addQuadCurve(to: p(0, -R), control: p(-waist, -waist))
        star.closeSubpath()
        ctx.fill(star, with: .linearGradient(Gradient(stops: [
            .init(color: Color(hex: "FFF2C8"), location: 0), .init(color: Color(hex: "F0C674"), location: 0.5),
            .init(color: Color(hex: "D49F4A"), location: 1),
        ]), startPoint: p(-0.6 * R, -0.8 * R), endPoint: p(0.6 * R, 0.8 * R)))
        let outer = R * 6.2 / 18.5
        let inner = outer * 0.3
        var heart = Path()
        heart.addLines([p(0, -outer), p(inner, -inner), p(outer, 0), p(inner, inner),
                        p(0, outer), p(-inner, inner), p(-outer, 0), p(-inner, -inner)])
        heart.closeSubpath()
        ctx.fill(heart, with: .color(backing))
    }

    /// The word round the bottom, letters upright, between its two dots. Each letter is set
    /// on its own, turned to the arc (DM Mono: every letter is .6 em wide).
    private static func drawLettering(_ style: SealStyle, in ctx: GraphicsContext) {
        for degrees in [90 + style.dotDegrees, 90 - style.dotDegrees].map({ CGFloat($0) }) {
            ctx.fill(circle(point(CGFloat(style.dotRadius), degrees), 1), with: .color(Color(hex: "F8DDA0")))
        }
        let fontSize: CGFloat = 5.3
        let radius = CGFloat(style.letterRadius)
        let step = fontSize * 0.6 + CGFloat(style.letterSpace)
        let letters = Array(style.word)
        let font: Font = UIFont(name: "DMMono-Medium", size: fontSize) != nil
            ? .custom("DMMono-Medium", fixedSize: fontSize)
            : .system(size: fontSize, weight: .semibold, design: .monospaced)
        for (i, letter) in letters.enumerated() {
            let fromMiddle = (CGFloat(i) - CGFloat(letters.count - 1) / 2) * step
            let degrees = 90 - fromMiddle / radius * 180 / .pi
            let text = ctx.resolve(Text(String(letter)).font(font).foregroundColor(Color(hex: "F7DC9B")))
            let box = CGSize(width: 100, height: 100)
            let height = text.measure(in: box).height
            let baseline = text.firstBaseline(in: box)
            var turned = ctx
            let at = point(radius, degrees)
            turned.translateBy(x: at.x, y: at.y)
            turned.rotate(by: .degrees(Double(degrees - 90)))
            turned.draw(text, at: .zero, anchor: UnitPoint(x: 0.5, y: height > 0 ? baseline / height : 0.8))
        }
    }
}

/// The orb next to "Hall of Fame" in Gelasio italic: the mark, wherever it's named in a line.
struct HallOfFameTitle: View {
    var orbSize: CGFloat = 26
    var font: Font = HallOfFameFont.italic(17, relativeTo: .body)
    var color: Color = HallOfFameInk.text

    var body: some View {
        HStack(spacing: 6) {
            HallOfFameOrb(size: orbSize)
            Text(HallOfFame.title).font(font).foregroundColor(color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HallOfFame.title)
    }
}

// MARK: - The orb flies onto the photo

/// Where the ask's orb and the night's photo are on the reveal.
struct HallOfFameFlightKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// You said yes: a second orb lifts off the ask's slot and settles in the photo's bottom right
/// corner, where it stays: straight, with no outline (`HallOfFameSeal`). `flies` false (Reduce
/// Motion, screenshots, a night already marked): it is simply there.
struct HallOfFameOrbFlight: View {
    static let size = CGFloat(HallOfFameSeal.photo)

    /// The orb's centre on a photo of this frame.
    static func landing(in photo: CGRect) -> CGPoint {
        let c = HallOfFameSeal.landing(minX: Double(photo.minX), minY: Double(photo.minY),
                                       maxX: Double(photo.maxX), maxY: Double(photo.maxY))
        return CGPoint(x: c.x, y: c.y)
    }

    /// The ask's slot, or nil when it isn't on the page.
    let from: CGPoint?
    let to: CGPoint
    let flies: Bool
    @State private var landed = false

    private var atPhoto: Bool { landed || !flies || from == nil }

    var body: some View {
        HallOfFameOrb(size: Self.size, breathes: false, outlined: false)
            .scaleEffect(atPhoto ? 1 : CGFloat(HallOfFameSeal.slot) / Self.size)
            .position(atPhoto ? to : (from ?? to))
            .onAppear {
                guard flies else { return }
                withAnimation(.timingCurve(0.3, 0.9, 0.3, 1, duration: HallOfFameSeal.flightDuration)
                    .delay(HallOfFameSeal.flightDelay)) { landed = true }
            }
    }
}

/// The seal on a night page's photo, once the night is in your Hall of Fame. Marked from the
/// page's •••, it flies from there onto the photo, as on the reveal.
struct HallOfFamePhotoSeal: View {
    let marked: Bool
    /// Marked on this page, rather than already marked when it opened.
    let markedHere: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The middle of the ••• in the bar over the photo, in the photo's own points.
    private static func menu(_ photo: CGSize) -> CGPoint { CGPoint(x: photo.width - 22, y: -30) }

    var body: some View {
        let flies = HallOfFameSeal.flies(markedOnArrival: !markedHere, animates: true,
                                         still: reduceMotion || MotionEnv.still)
        GeometryReader { geo in
            if marked {
                HallOfFameOrbFlight(from: Self.menu(geo.size),
                                    to: HallOfFameOrbFlight.landing(in: CGRect(origin: .zero, size: geo.size)),
                                    flies: flies)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.32), value: marked)
        .allowsHitTesting(false)
    }
}

// MARK: - The reveal's ask

/// The mockup's `#cm`: after the rank lands, one quiet card, 92 pt tall, 30 pt corners, on the
/// card colour with a 1 pt glass edge. The 62 pt slot (a dashed ring over a faint grey seal),
/// "Hall of Fame?" in Gelasio italic 22, "The year's best nights, on your profile." in DM Mono 12,
/// and a Yes pill. Tap: the orb fills from the middle (a circle opening over 640 ms) while the
/// slot swells to 1.2 and back, the edge warms to peach with a pink glow (600 ms), and the reward
/// haptic plays. A second tap undoes it silently. Nothing pulses and there's nothing to dismiss.
/// A full year says so and offers the swap.
struct HallOfFameAskCard: View {
    let nightId: String
    /// Stored "yyyy-MM-dd": the year it counts for.
    let day: String
    /// Titles of your other nights, for the swap sheet.
    let titleFor: (String) -> String?
    /// Screenshot screens: draws the state at once.
    var animates = true

    @ObservedObject private var store = HallOfFameStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var swapping = false
    @State private var swell = false

    private var ask: HallOfFame.Ask { store.ask(nightId: nightId, day: day) }

    var body: some View {
        switch ask {
        case .unavailable:
            EmptyView()
        case .ask:
            card(marked: false)
        case .marked:
            card(marked: true)
        case .full(let year, let nights):
            full(year: year, nights: nights)
        }
    }

    private var motion: Bool { animates && !reduceMotion && !MotionEnv.still }

    /// At the accessibility sizes the seal, the words and the pill are stacked: in one row the words
    /// had about a third of the card.
    private var layout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 14))
    }

    private func card(marked: Bool) -> some View {
        Button { toggle(marked) } label: {
            layout {
                ZStack {
                    HallOfFameOrb(size: 62, filled: false).opacity(marked ? 0 : 1)
                    HallOfFameOrb(size: 62)
                        .mask(Circle().scale(marked ? 1.7 : 0.001))
                        .opacity(marked || motion ? 1 : 0)
                }
                .frame(width: 62, height: 62)
                .anchorPreference(key: HallOfFameFlightKey.self, value: .bounds) { ["slot": $0] }
                .scaleEffect(swell ? 1.2 : 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(marked ? HallOfFame.markedTitle : HallOfFame.askTitle)
                        .font(HallOfFameFont.italic(22, relativeTo: .title3, semibold: true))
                        .foregroundColor(HallOfFameInk.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(marked ? HallOfFame.markedLine : HallOfFame.askLine)
                        .font(HallOfFameFont.mono(12)).foregroundColor(HallOfFameInk.text2)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if marked {
                        Image(systemName: "checkmark").scaledFont(size: 18, weight: .bold)
                            .foregroundColor(HallOfFameInk.text2)
                    } else {
                        Text(HallOfFame.askYes)
                            .scaledFont(size: 15, weight: .bold).foregroundColor(HallOfFameInk.text)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 38)
                            .background(Capsule().fill(HallOfFameInk.fill))
                    }
                }
                .frame(minWidth: 38, minHeight: 44)
                .fixedSize()
            }
            // Vertical room too: a title that wraps (or large text) stays inside the card.
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(HallOfFameInk.card))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(marked ? HallOfFameInk.markedEdge : HallOfFameInk.glassLine, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 31, style: .continuous).inset(by: -1)
                .stroke(HallOfFameInk.markedRing, lineWidth: 1).opacity(marked ? 1 : 0))
            .shadow(color: marked ? HallOfFameInk.markedGlow : .clear,
                    radius: CGFloat(colorScheme == .dark ? HallOfFameSeal.markedGlowRadiusDark
                                    : HallOfFameSeal.markedGlowRadiusLight),
                    y: CGFloat(colorScheme == .dark ? HallOfFameSeal.markedGlowYDark : HallOfFameSeal.markedGlowYLight))
            .contentShape(RoundedRectangle(cornerRadius: 30))
        }
        .buttonStyle(.plain)
        .animation(motion ? .timingCurve(0.3, 0.9, 0.3, 1, duration: 0.64) : .easeInOut(duration: 0.32), value: store.marks)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marked ? HallOfFame.markedTitle : HallOfFame.askTitle)
        .accessibilityValue(marked ? HallOfFame.markedLine : HallOfFame.askLine)
        .accessibilityHint(marked ? HallOfFame.undo : HallOfFame.askYes)
        .accessibilityAddTraits(marked ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("hof.ask")
    }

    private func full(year: Int, nights: [HallOfFameMark]) -> some View {
        Button { swapping = true } label: {
            layout {
                HallOfFameOrb(size: 62, breathes: false)
                // The pill goes under the words: beside them it left the title about 110 pt, and
                // it wrapped onto four lines.
                VStack(alignment: .leading, spacing: 3) {
                    Text(typeSize.isAccessibilitySize ? HallOfFame.fullTitle(year: year)
                         : HallOfFame.fullTitleKeepingPhrases(year: year))
                        .font(HallOfFameFont.italic(20, relativeTo: .title3, semibold: true)).foregroundColor(HallOfFameInk.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(HallOfFame.fullLine()).font(HallOfFameFont.mono(12)).foregroundColor(HallOfFameInk.text2)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(HallOfFame.swapAction)
                        .scaledFont(size: 15, weight: .bold).foregroundColor(HallOfFameInk.text)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 38)
                        .background(Capsule().fill(HallOfFameInk.fill))
                        .frame(minHeight: 44)
                        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(HallOfFameInk.card))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(HallOfFameInk.glassLine, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 30))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(HallOfFame.swapAction)
        .sheet(isPresented: $swapping) {
            HallOfFameSwapSheet(year: year, nights: nights, titleFor: titleFor) { out in
                if store.takeOut(out, toFit: nightId, day: day, then: { if $0 { HallOfFameHaptics.marked() } }) {
                    swapping = false
                }
            }
        }
    }

    private func toggle(_ marked: Bool) {
        if marked {
            // Undo is silent: one light tap, no confirm, no message.
            HallOfFameHaptics.removed()
            Task { await store.unmark(nightId: nightId) }
            return
        }
        HallOfFameHaptics.marked()
        Task { await store.mark(nightId: nightId, day: day) }
        if motion {
            // `slot`: none → scale(1.2) at 45% → none, 620 ms, the mockup's spring.
            withAnimation(.timingCurve(0.3, 1.45, 0.5, 1, duration: 0.28)) { swell = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                withAnimation(.timingCurve(0.3, 1.45, 0.5, 1, duration: 0.34)) { swell = false }
            }
        }
        UIAccessibility.post(notification: .announcement, argument: HallOfFame.markedTitle)
    }
}

/// A quiet pill under a card: icon and words on the fill colour, 44 pt tall.
struct SecondaryPill: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .scaledFont(size: 15, weight: .bold).foregroundColor(HallOfFameInk.text)
                .padding(.horizontal, Theme.spaceLG)
                .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                .background(Capsule().fill(HallOfFameInk.fill))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// "Make room": that year's Hall of Fame, each with Take out. Picking one swaps it for tonight.
struct HallOfFameSwapSheet: View {
    let year: Int
    let nights: [HallOfFameMark]
    let titleFor: (String) -> String?
    let onSwap: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Take out goes under the night's name at the accessibility sizes.
    private var row: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(HallOfFame.swapSheetLine(year: year))
                        .font(HallOfFameFont.mono(13)).foregroundColor(HallOfFameInk.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 6)
                    ForEach(nights, id: \.nightId) { night in
                        row {
                            HallOfFameOrb(size: CGFloat(HallOfFameSeal.row), breathes: false)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(titleFor(night.nightId) ?? "A night")
                                    .font(HallOfFameFont.serif(17, relativeTo: .body)).foregroundColor(HallOfFameInk.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(formatDateLabel(night.day)).font(HallOfFameFont.mono(12)).foregroundColor(HallOfFameInk.text2)
                            }
                            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                            Button(HallOfFame.swapOut) { onSwap(night.nightId) }
                                .scaledFont(size: 15, weight: .bold).foregroundColor(HallOfFameInk.text)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 38)
                                .background(Capsule().fill(HallOfFameInk.fill))
                                .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                                .accessibilityLabel("\(HallOfFame.swapOut): \(titleFor(night.nightId) ?? "this night")")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, typeSize.isAccessibilitySize ? 14 : 0)
                        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(HallOfFameInk.card))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(HallOfFameInk.glassLine, lineWidth: 1))
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(HallOfFame.swapSheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundColor(HallOfFameInk.text)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Friends' marks

/// The mockup's `#nCore`: a card (26 pt corners, glass edge, a warm glow in its corner) with
/// 38 pt faces and the 50 pt orb over them, then "**Ben and Jake** put this in their Hall of
/// Fame" (16/21) and "You did too" in DM Mono. Up to 3 names, then "and friends", never a
/// number. With only you: your face and "You put this in your Hall of Fame".
struct HallOfFameFriendsLine: View {
    let people: [HallOfFamePerson]
    var youToo = false
    /// You marked it (your own night), so the card shows even with no friends.
    var mine = false
    /// On a friend's night: the owner put it in theirs ("In Maya's Hall of Fame").
    var ownerName: String? = nil
    var ownerId: String? = nil
    /// Your initial and id, for your face when it's only yours.
    var me: (id: String, initial: String)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    private var named: [HallOfFamePerson] {
        var list = people
        if let ownerName, let ownerId { list.insert(HallOfFamePerson(userId: ownerId, name: ownerName), at: 0) }
        return list
    }

    private var parts: (bold: String, rest: String)? {
        let names = named.map(\.name)
        if names.isEmpty { return mine ? ("You", " put this in your Hall of Fame") : nil }
        return HallOfFame.friendsLineParts(names)
    }

    var body: some View {
        if let parts {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
            layout {
                ZStack(alignment: .topLeading) {
                    HStack(spacing: -9) {
                        if named.isEmpty, let me {
                            HallOfFameFace(id: me.id, name: me.initial)
                        }
                        ForEach(Array(named.prefix(HallOfFame.namedMax).enumerated()), id: \.offset) { _, p in
                            HallOfFameFace(id: p.userId, name: p.name, photoURL: p.avatarURL)
                        }
                    }
                    .padding(.top, 14)
                    HallOfFameOrb(size: CGFloat(HallOfFameSeal.friends), outlined: false)
                        .offset(x: CGFloat(max(1, min(named.count, HallOfFame.namedMax)) - 1) * 29 + 25, y: -8)
                }
                .frame(width: CGFloat(max(1, min(named.count, HallOfFame.namedMax))) * 29 + 75, height: 60, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 4) {
                    (Text(parts.bold).fontWeight(.bold) + Text(parts.rest.replacingOccurrences(of: HallOfFame.title, with: ""))
                     + Text(parts.rest.contains(HallOfFame.title) ? HallOfFame.title : "")
                        .font(HallOfFameFont.italic(16, relativeTo: .callout, semibold: true)))
                        .scaledFont(size: 16).foregroundColor(HallOfFameInk.text)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                    if youToo {
                        Text(HallOfFame.youToo).font(HallOfFameFont.mono(12)).foregroundColor(HallOfFameInk.text2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(EdgeInsets(top: 16, leading: 14, bottom: 16, trailing: 16))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // The glow is an overlay, so it never sizes the card's fill: at 150 pt tall,
                // beside the fill in a ZStack, it stretched the fill down behind the Send pill.
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(HallOfFameInk.card)
                    .overlay(alignment: .topLeading) {
                        Ellipse()
                            .fill(RadialGradient(colors: [HallOfFameInk.cornerGlow, .clear], center: .center,
                                                 startRadius: 0, endRadius: 75))
                            .frame(width: 170, height: 150).offset(x: -16, y: -34)
                            .allowsHitTesting(false)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(HallOfFameInk.glassLine, lineWidth: 1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(youToo ? "\(parts.bold)\(parts.rest). \(HallOfFame.youToo)." : "\(parts.bold)\(parts.rest)")
            .accessibilityIdentifier("hof.friends")
        }
    }
}

// MARK: - The profile's shelf

/// One night on the Hall of Fame shelf.
struct HallOfFameShelfNight: Identifiable, Equatable {
    let id: String
    let title: String
    let day: String
    let photoURL: String?
}

/// The mockup's profile row: "hall of fame" and "nights you marked" (DM Mono 13, text2), then a
/// row of 138 x 180 photo tiles with 22 pt corners, 12 apart, snapping, newest first. Each has its
/// title in Gelasio over a dark fade, the date in DM Mono, and a 48 pt orb on its top corner,
/// straight, their halos out of step. No count, and nothing at all with none. At
/// accessibility sizes, a list.
struct HallOfFameShelf: View {
    let nights: [HallOfFameShelfNight]
    let onOpen: (String) -> Void
    /// The tiles' distance from the screen's edge.
    var edge: CGFloat = 16
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !nights.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(HallOfFame.shelfTitle.lowercased())
                        .tabSkyScrim()
                        .accessibilityLabel(HallOfFame.shelfTitle)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Text(HallOfFame.shelfDetail)
                        .tabSkyScrim()
                }
                .font(HallOfFameFont.mono(13)).foregroundColor(HallOfFameInk.text2)
                .padding(EdgeInsets(top: 28, leading: 24, bottom: 10, trailing: 24))
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        ForEach(nights) { night in row(night) }
                    }
                    .padding(.horizontal, edge)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(nights.enumerated()), id: \.element.id) { i, night in tile(night, i) }
                        }
                        .scrollTargetLayout()
                        .padding(EdgeInsets(top: 14, leading: edge, bottom: 6, trailing: edge))
                    }
                    .scrollTargetBehavior(.viewAligned)
                }
            }
            .accessibilityIdentifier("hof.shelf")
        }
    }

    private func tile(_ night: HallOfFameShelfNight, _ i: Int) -> some View {
        Button { onOpen(night.id) } label: {
            ZStack(alignment: .bottomLeading) {
                NightCoverArt(url: night.photoURL, seed: night.title)
                    .frame(width: 138, height: 180)
                LinearGradient(stops: [.init(color: .clear, location: 0.38),
                                       .init(color: Color(red: 10 / 255, green: 7 / 255, blue: 6 / 255).opacity(0.85),
                                             location: 1)],
                               startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 0) {
                    Text(night.title)
                        .font(HallOfFameFont.serif(15, relativeTo: .subheadline)).foregroundColor(.white)
                        .lineSpacing(1).lineLimit(3).multilineTextAlignment(.leading)
                        .padding(.trailing, 10)
                    OnlyMeDated(nightId: night.id, font: .caption2, color: .white.opacity(0.72)) {
                        Text(ProfileShelf.shortDay(night.day) ?? "")
                            .font(HallOfFameFont.mono(11)).foregroundColor(.white.opacity(0.72))
                    }
                    .padding(.top, 6)
                }
                .padding(.leading, 11).padding(.bottom, 11)
            }
            .frame(width: 138, height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(alignment: .topTrailing) {
                HallOfFameOrb(size: CGFloat(HallOfFameSeal.shelf), phase: Double(i) * 0.55, outlined: false)
                    .offset(x: 6, y: -12)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HallOfFame.tileAccessibilityLabel(title: night.title, day: night.day)
                            + OwnNightVisibility.shared.spokenSuffix(night.id))
        .accessibilityAddTraits(.isButton)
    }

    private func row(_ night: HallOfFameShelfNight) -> some View {
        Button { onOpen(night.id) } label: {
            HStack(spacing: 12) {
                HallOfFameOrb(size: CGFloat(HallOfFameSeal.row), breathes: false)
                VStack(alignment: .leading, spacing: 4) {
                    Text(night.title).font(HallOfFameFont.serif(17, relativeTo: .body)).foregroundColor(HallOfFameInk.text)
                        .fixedSize(horizontal: false, vertical: true)
                    OnlyMeDated(nightId: night.id, color: HallOfFameInk.text2) {
                        Text(ProfileShelf.shortDay(night.day) ?? "").font(HallOfFameFont.mono(12)).foregroundColor(HallOfFameInk.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(HallOfFameInk.card))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(HallOfFameInk.glassLine, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HallOfFame.tileAccessibilityLabel(title: night.title, day: night.day)
                            + OwnNightVisibility.shared.spokenSuffix(night.id))
        .accessibilityAddTraits(.isButton)
    }
}

/// Your Hall of Fame on your own profile, from `HallOfFameStore` and this phone's nights.
struct OwnHallOfFameShelf: View {
    @ObservedObject var model: AppModel
    let photosByNight: [String: [String]]
    var isPreview = false
    var visit = 0
    @ObservedObject private var store = HallOfFameStore.shared
    @State private var open: ProfileV2NightID?

    private var nights: [HallOfFameShelfNight] {
        HallOfFame.shelf(store.marks, visible: Set(model.db.evenings.keys)).compactMap { mark in
            let key = model.db.evenings.keys.first { $0.lowercased() == mark.nightId.lowercased() }
            guard let key, let ev = model.db.evenings[key] else { return nil }
            return HallOfFameShelfNight(id: key, title: ev.title, day: ev.date, photoURL: photosByNight[key]?.first)
        }
    }

    /// All January: the year whose Jan 1 pack the shelf can open again (`JanFirstPack.reopenYear`).
    private var packYear: Int? {
        guard !isPreview else { return nil }
        return JanFirstPack.reopenYear(now: Date(), calendar: .current, marks: store.marks)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HallOfFameShelf(nights: nights, onOpen: { open = ProfileV2NightID(value: $0) }, edge: NightsTabLook.edge)
            if let year = packYear, !nights.isEmpty {
                JanFirstPackReopenRow(year: year) {
                    JanFirstPackPresenter.shared.open = JanFirstPackPresenter.Open(year: year)
                }
                .padding(.horizontal, NightsTabLook.edge)
                .padding(.top, Theme.spaceSM)
            }
        }
            .task(id: visit) {
                guard !isPreview else { return }
                await store.load()
            }
            .sheet(item: $open) { item in
                NightRecapView(eveningId: item.value, model: model,
                               isPresented: Binding(get: { open != nil }, set: { if !$0 { open = nil } }))
            }
    }
}

/// A friend's Hall of Fame on their profile: their marked nights that you can read.
struct FriendHallOfFameShelf: View {
    @ObservedObject var model: FriendProfileModel
    /// Screenshot screens: these nights, nothing loads.
    var preview: [SBHallOfFameNight]? = nil
    @State private var loaded: [SBHallOfFameNight] = []
    @State private var open: ProfileV2NightID?

    private var nights: [HallOfFameShelfNight] {
        let posts = Dictionary(model.posts.map { (($0.nightId ?? $0.id).lowercased(), $0) },
                               uniquingKeysWith: { first, _ in first })
        let rows = preview ?? loaded
        let byId = Dictionary(rows.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        return HallOfFame.shelf(rows.map(\.mark)).compactMap { mark in
            guard let row = byId[mark.nightId.lowercased()] else { return nil }
            return HallOfFameShelfNight(id: row.id, title: row.title, day: row.date,
                                        photoURL: posts[row.id.lowercased()]?.photosCoverFirst.first)
        }
    }

    var body: some View {
        Group {
            if model.canSeeNights { HallOfFameShelf(nights: nights, onOpen: { open = ProfileV2NightID(value: $0) }) }
        }
        .task(id: "\(model.userId)|\(model.canSeeNights)") {
            guard preview == nil, model.canSeeNights else { return }
            // A failed request keeps the shelf that had loaded.
            if let rows = await SupabaseAPI.shared.fetchHallOfFame(userId: model.userId) { loaded = rows }
        }
        .fullScreenCover(item: $open) { item in
            FriendNightPage(nightId: item.value, loaded: model.post(nightId: item.value),
                            onChange: { model.update($0) })
        }
    }
}

// MARK: - The share card's stub

/// The ticket's stub on a Hall of Fame night's card, as the mockup's seal (`.c-orb`): the orb,
/// still, with "HALL OF FAME" in DM Mono under it, in the ticket's own ink. In "Admit two"'s place.
struct HallOfFameStub: View {
    let dateLabel: String

    var body: some View {
        VStack(spacing: 2) {
            HallOfFameOrb(size: 24, breathes: false)
            Text(HallOfFame.title.uppercased())
                .font(UIFont(name: "DMMono-Medium", size: 6.5) != nil
                      ? .custom("DMMono-Medium", fixedSize: 6.5)
                      : .system(size: 6.5, weight: .medium, design: .monospaced))
                .tracking(0.4)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(HallOfFame.title), \(dateLabel)")
    }
}

// MARK: - Send to Ben and Jake

/// "Send to Ben and Jake": the night's share card (`StoryCardView`), rendered here and handed
/// to the iOS share sheet with one line ("In my Hall of Fame: …"). Messages is one tap in it; the
/// person picks who it goes to and sends it themselves.
struct HallOfFameSendRequest: Identifiable {
    let id = UUID()
    let data: ShareCardData
}

extension View {
    /// Renders `request`'s card and opens the share sheet with it.
    func hallOfFameSend(_ request: Binding<HallOfFameSendRequest?>) -> some View {
        modifier(HallOfFameSendModifier(request: request))
    }
}

private struct HallOfFameSendModifier: ViewModifier {
    @Binding var request: HallOfFameSendRequest?
    @State private var ready: HallOfFameShareItems?

    func body(content: Content) -> some View {
        content
            .task(id: request?.id) {
                guard let request else { return }
                let made = await HallOfFameShareItems.make(request.data)
                // Another night was sent (or the page left) while this card was drawn.
                guard !Task.isCancelled, self.request?.id == request.id else { return }
                ready = made
                self.request = nil
            }
            .sheet(item: $ready) { items in
                ShareSheet(items: items.items).presentationDetents([.medium, .large])
            }
    }
}

struct HallOfFameShareItems: Identifiable {
    let id = UUID()
    let items: [Any]

    @MainActor
    static func make(_ data: ShareCardData) async -> HallOfFameShareItems? {
        var images = data.localImages
        for url in data.photoURLs.prefix(ShareCardView.maxPhotos) where images[url] == nil {
            if let image = await downloadCardPhoto(url) { images[url] = image }
        }
        let main = data.photoURLs.first { images[$0] != nil }
        let text = HallOfFame.shareText(title: data.title)
        guard let card = StoryCardView.render(data: data, photo: main.flatMap { images[$0] },
                                              prints: data.storyPrints(main: main, images: images)) else {
            return HallOfFameShareItems(items: [text])
        }
        return HallOfFameShareItems(items: [card, text])
    }
}
