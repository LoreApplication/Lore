import SwiftUI
import UIKit
import LoreCore

// Hall of Fame (LoreCore HallOfFame.swift): the orb and everywhere it shows.
//
// - `HallOfFameOrb`: the soft glowing orb from the core-memory v1 mockup (the pastel sphere,
//   its highlight and sparkle, and a halo that breathes). Drawn, not a sticker: no white
//   outline, no tilt, no slap. Reduce Motion holds the halo still.
// - `HallOfFameTitle`: the orb next to "Hall of Fame" in Gelasio italic (the system serif italic
//   until the facelift's fonts land, #350).
// - `HallOfFameAskCard`: the quiet card on the reveal, after the rank lands. "Hall of Fame?",
//   then the orb fills and "In your Hall of Fame", with Send under it. A full year offers the swap.
// - `HallOfFameFriendsLine`: "Ben and Jake put this in their Hall of Fame", with their faces.
// - `HallOfFameShelf`: the profile's row of Hall of Fame nights.
// - `HallOfFameStub`: the share card's ticket stub.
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
    /// The faces' matte tones (`FACE` in the mockup), picked by id so a person keeps theirs.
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
            HallOfFameInk.faceTone(id)
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: (size * 0.4).rounded(), weight: .bold)).foregroundColor(HallOfFameInk.ink)
            if let photoURL, let url = URL(string: photoURL) {
                AsyncImage(url: url) { phase in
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

// MARK: - The orb

/// The orb, exactly as the approved v1 mockup draws it (Facelift v2's `core` orb in its 64-point
/// box, scaled to `size`): a pastel sphere (cream, peach, pink, lilac) on its white edge, with its
/// gleam, highlight and sparkle and two soft drop shadows, and behind it the halo that breathes
/// (opacity .5 to 1, scale .9 to 1.1, 2.8 s each way). Reduce Motion holds the halo at .8.
struct HallOfFameOrb: View {
    var size: CGFloat = 44
    /// False holds the halo still (Reduce Motion does too).
    var breathes = true
    /// False draws the ask's empty slot: a dashed ring and a faint grey ghost of the orb.
    var filled = true
    /// Seconds before the halo starts breathing, so a row of orbs doesn't pulse in step
    /// (the mockup's `--dl`).
    var phase: Double = 0
    /// False leaves out the white edge, the sphere filling its room: the orb laid on a photo or
    /// beside a line, where the edge read as a sticker's outline.
    var outlined = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var breathe = false

    private var still: Bool { reduceMotion || !breathes || MotionEnv.still }

    var body: some View {
        ZStack {
            if filled {
                halo
                sphere
            } else {
                // `.cm-slot .ring` (43 of 62, 1.5 dashed, text2) over `.ghost0` (16%, grayscale).
                sphere.saturation(0).opacity(0.16)
                Circle()
                    .strokeBorder(HallOfFameInk.text2, style: StrokeStyle(lineWidth: 1.5, dash: [3.5, 3]))
                    .frame(width: size * 43 / 62, height: size * 43 / 62)
                    .offset(y: size * 0.5 / 62)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear {
            guard filled, !still else { return }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true).delay(phase)) { breathe = true }
        }
    }

    private var sphere: some View {
        Canvas { ctx, box in draw(in: &ctx, scale: box.width / 64) }
            .shadow(color: .black.opacity(0.35), radius: 2.5 * size / 64, y: 3 * size / 64)
            .shadow(color: .black.opacity(0.25), radius: 0.5 * size / 64, y: 1 * size / 64)
    }

    /// `.orbw::before`: inset -26%, closest-side radial, dark and light tones.
    private var halo: some View {
        let dark = colorScheme == .dark
        let inner = dark ? Color(red: 1, green: 226 / 255, blue: 190 / 255).opacity(0.62)
                         : Color(red: 1, green: 190 / 255, blue: 150 / 255).opacity(0.55)
        let mid = dark ? Color(red: 249 / 255, green: 168 / 255, blue: 201 / 255).opacity(0.30)
                       : Color(red: 249 / 255, green: 150 / 255, blue: 190 / 255).opacity(0.30)
        return Circle()
            .fill(RadialGradient(stops: [.init(color: inner, location: 0), .init(color: mid, location: 0.52),
                                         .init(color: Color(red: 205 / 255, green: 180 / 255, blue: 246 / 255).opacity(0),
                                               location: 1)],
                                 center: .center, startRadius: 0, endRadius: size * 0.76))
            .frame(width: size * 1.52, height: size * 1.52)
            .scaleEffect(still ? 1 : (breathe ? 1.1 : 0.9))
            .opacity(still ? 0.8 : (breathe ? 1 : 0.5))
            .allowsHitTesting(false)
    }

    private func draw(in ctx: inout GraphicsContext, scale s: CGFloat) {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        // The glow inside the box (`<circle r=30 fill=url(#h)>`).
        ctx.fill(Path(ellipseIn: CGRect(x: 2 * s, y: 3 * s, width: 60 * s, height: 60 * s)),
                 with: .radialGradient(Gradient(stops: [.init(color: Color(hex: "FFE7C2").opacity(0.9), location: 0),
                                                        .init(color: Color(hex: "FFE7C2").opacity(0), location: 1)]),
                                       center: p(32, 33), startRadius: 0, endRadius: 30 * s))
        if outlined {
            // The white edge (`out()`: r 19 stroked 7 wide).
            ctx.fill(Path(ellipseIn: CGRect(x: 9.5 * s, y: 10.5 * s, width: 45 * s, height: 45 * s)), with: .color(.white))
            drawSphere(in: ctx, scale: s)
        } else {
            // The same size without the edge: the sphere grows to where the edge ended.
            var full = ctx
            let c = p(32, 33), grow: CGFloat = 45.0 / 38.0
            full.translateBy(x: c.x, y: c.y)
            full.scaleBy(x: grow, y: grow)
            full.translateBy(x: -c.x, y: -c.y)
            drawSphere(in: full, scale: s)
        }
        // The sparkle.
        var star = Path()
        star.move(to: p(49, 10))
        for pt in [(50.4, 13.6), (54, 15), (50.4, 16.4), (49, 20), (47.6, 16.4), (44, 15), (47.6, 13.6)] {
            star.addLine(to: p(pt.0, pt.1))
        }
        star.closeSubpath()
        ctx.fill(star, with: .color(.white))
    }

    /// The sphere with its gleam and highlight.
    private func drawSphere(in ctx: GraphicsContext, scale s: CGFloat) {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        // The sphere: cream to peach to pink to lilac, lit from the top left.
        let sphere = Path(ellipseIn: CGRect(x: 13 * s, y: 14 * s, width: 38 * s, height: 38 * s))
        ctx.fill(sphere, with: .radialGradient(Gradient(stops: [
            .init(color: Color(hex: "FFFBEF"), location: 0), .init(color: Color(hex: "FFD9A8"), location: 0.35),
            .init(color: Color(hex: "F7A3C6"), location: 0.7), .init(color: Color(hex: "A98BEF"), location: 1),
        ]), center: p(27.44, 26.16), startRadius: 0, endRadius: 30.4 * s))
        // The gleam across it.
        var gleam = Path()
        gleam.move(to: p(22, 38))
        gleam.addCurve(to: p(41, 24), control1: p(26, 30), control2: p(36, 30))
        ctx.stroke(gleam, with: .color(.white.opacity(0.75)), style: StrokeStyle(lineWidth: 2.4 * s, lineCap: .round))
        // The highlight.
        var highlight = ctx
        highlight.translateBy(x: 25 * s, y: 25 * s)
        highlight.rotate(by: .degrees(-32))
        highlight.fill(Path(ellipseIn: CGRect(x: -5.5 * s, y: -3.4 * s, width: 11 * s, height: 6.8 * s)),
                       with: .color(.white.opacity(0.85)))
    }
}

/// The orb next to "Hall of Fame" in Gelasio italic: the mark, wherever it's named in a line.
struct HallOfFameTitle: View {
    var orbSize: CGFloat = 26
    var font: Font = HallOfFameFont.italic(17, relativeTo: .body)
    var color: Color = HallOfFameInk.text

    var body: some View {
        HStack(spacing: 2) {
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
/// card colour with a 1 pt glass edge. The 62 pt slot (a dashed ring over a faint grey orb),
/// "Hall of Fame?" in Gelasio italic 22, "Yours to call. Goes on your profile." in DM Mono 12,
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

    private func card(marked: Bool) -> some View {
        Button { toggle(marked) } label: {
            HStack(spacing: 14) {
                ZStack {
                    HallOfFameOrb(size: 62, filled: false).opacity(marked ? 0 : 1)
                    HallOfFameOrb(size: 62)
                        .mask(Circle().scale(marked ? 1.7 : 0.001).offset(y: 62 * 0.02))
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
                        Image(systemName: "checkmark").font(.system(size: 18, weight: .bold))
                            .foregroundColor(HallOfFameInk.text2)
                    } else {
                        Text(HallOfFame.askYes)
                            .font(.system(size: 15, weight: .bold)).foregroundColor(HallOfFameInk.text)
                            .padding(.horizontal, 16)
                            .background(Capsule().fill(HallOfFameInk.fill).frame(height: 38))
                    }
                }
                .frame(minWidth: 38, minHeight: 44)
                .fixedSize()
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(HallOfFameInk.card))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(marked ? HallOfFameInk.markedEdge : HallOfFameInk.glassLine, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 31, style: .continuous).inset(by: -1)
                .stroke(HallOfFameInk.markedRing, lineWidth: 1).opacity(marked ? 1 : 0))
            .shadow(color: marked ? HallOfFameInk.markedGlow : .clear,
                    radius: colorScheme == .dark ? 14 : 12, y: colorScheme == .dark ? 22 : 18)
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
            HStack(spacing: 14) {
                HallOfFameOrb(size: 62, breathes: false).opacity(0.55)
                VStack(alignment: .leading, spacing: 3) {
                    Text(HallOfFame.fullTitle(year: year))
                        .font(HallOfFameFont.italic(20, relativeTo: .title3, semibold: true)).foregroundColor(HallOfFameInk.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(HallOfFame.fullLine()).font(HallOfFameFont.mono(12)).foregroundColor(HallOfFameInk.text2)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(HallOfFame.swapAction)
                    .font(.system(size: 15, weight: .bold)).foregroundColor(HallOfFameInk.text)
                    .padding(.horizontal, 16)
                    .background(Capsule().fill(HallOfFameInk.fill).frame(height: 38))
                    .frame(minHeight: 44)
                    .fixedSize()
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
                swapping = false
                Task {
                    if await store.swap(out: out, for: nightId, day: day) { HallOfFameHaptics.marked() }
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
                .font(.system(size: 15, weight: .bold)).foregroundColor(HallOfFameInk.text)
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(HallOfFame.swapSheetLine(year: year))
                        .font(HallOfFameFont.mono(13)).foregroundColor(HallOfFameInk.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 6)
                    ForEach(nights, id: \.nightId) { night in
                        HStack(spacing: 12) {
                            HallOfFameOrb(size: CGFloat(HallOfFameSeal.row), breathes: false)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(titleFor(night.nightId) ?? "A night")
                                    .font(HallOfFameFont.serif(17, relativeTo: .body)).foregroundColor(HallOfFameInk.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(formatDateLabel(night.day)).font(HallOfFameFont.mono(12)).foregroundColor(HallOfFameInk.text2)
                            }
                            Spacer(minLength: 8)
                            Button(HallOfFame.swapOut) { onSwap(night.nightId) }
                                .font(.system(size: 15, weight: .bold)).foregroundColor(HallOfFameInk.text)
                                .padding(.horizontal, 16)
                                .background(Capsule().fill(HallOfFameInk.fill).frame(height: 38))
                                .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                                .accessibilityLabel("\(HallOfFame.swapOut): \(titleFor(night.nightId) ?? "this night")")
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 84)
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
                        .offset(x: CGFloat(max(1, min(named.count, HallOfFame.namedMax)) - 1) * 29 + 20, y: -8)
                }
                .frame(width: CGFloat(max(1, min(named.count, HallOfFame.namedMax))) * 29 + 75, height: 60, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 4) {
                    (Text(parts.bold).fontWeight(.bold) + Text(parts.rest.replacingOccurrences(of: HallOfFame.title, with: ""))
                     + Text(parts.rest.contains(HallOfFame.title) ? HallOfFame.title : "")
                        .font(HallOfFameFont.italic(16, relativeTo: .callout, semibold: true)))
                        .font(.system(size: 16)).foregroundColor(HallOfFameInk.text)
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
            .background(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 26, style: .continuous).fill(HallOfFameInk.card)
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
                    .padding(.horizontal, 16)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(nights.enumerated()), id: \.element.id) { i, night in tile(night, i) }
                        }
                        .scrollTargetLayout()
                        .padding(EdgeInsets(top: 14, leading: 16, bottom: 6, trailing: 16))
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
                Group {
                    if let url = night.photoURL {
                        ProfilePhoto(url: url)
                    } else {
                        Color(hex: "2A2224")
                    }
                }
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
                    Text(ProfileShelf.shortDay(night.day) ?? "")
                        .font(HallOfFameFont.mono(11)).foregroundColor(.white.opacity(0.72))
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
        .accessibilityLabel(HallOfFame.tileAccessibilityLabel(title: night.title, day: night.day))
        .accessibilityAddTraits(.isButton)
    }

    private func row(_ night: HallOfFameShelfNight) -> some View {
        Button { onOpen(night.id) } label: {
            HStack(spacing: 12) {
                HallOfFameOrb(size: CGFloat(HallOfFameSeal.row), breathes: false)
                VStack(alignment: .leading, spacing: 4) {
                    Text(night.title).font(HallOfFameFont.serif(17, relativeTo: .body)).foregroundColor(HallOfFameInk.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(ProfileShelf.shortDay(night.day) ?? "").font(HallOfFameFont.mono(12)).foregroundColor(HallOfFameInk.text2)
                        .fixedSize(horizontal: false, vertical: true)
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
        .accessibilityLabel(HallOfFame.tileAccessibilityLabel(title: night.title, day: night.day))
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
            HallOfFameShelf(nights: nights, onOpen: { open = ProfileV2NightID(value: $0) })
            if let year = packYear, !nights.isEmpty {
                JanFirstPackReopenRow(year: year) {
                    JanFirstPackPresenter.shared.open = JanFirstPackPresenter.Open(year: year)
                }
                .padding(.horizontal, 16)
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
        .sheet(item: $open) { item in NightView(nightId: item.value) }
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

/// "Send to Ben and Jake": the night's card with the Hall of Fame stub, rendered here and handed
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
    static func make(_ source: ShareCardData) async -> HallOfFameShareItems? {
        var data = source
        data.hallOfFame = true
        var images = data.localImages
        for url in data.photoURLs.prefix(ShareCardView.maxPhotos) where images[url] == nil {
            if let image = await downloadCardPhoto(url) { images[url] = image }
        }
        let picked = data.photoURLs.filter { images[$0] != nil }
        let main = picked.first.flatMap { images[$0] }
        let backdrop = main.flatMap(NightBackdrop.make(from:))
        let text = HallOfFame.shareText(title: data.title)
        guard let card = ShareCardView.render(data: data, images: images, picked: picked, backdrop: backdrop) else {
            return HallOfFameShareItems(items: [text])
        }
        return HallOfFameShareItems(items: [card, text])
    }
}
