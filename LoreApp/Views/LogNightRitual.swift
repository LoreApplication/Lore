import SwiftUI
import MapKit
import UIKit
import LoreCore

// Log a night, v2: the approved "Log a night, made fun" mockup (log-night/index.html, Dec 19),
// built to its sizes, colors and motion. The sun opens into last night, the photos fill in the
// map, a gut take per stop lands on the ribbon, the reveal scales with the night, then Who was
// there and one page with one Done. Pure rules are LoreCore's `LogNightRitual.swift`.

// MARK: - The mockup's tokens

/// The mockup's colors (`#phone` and `#phone.light`), exactly.
enum LN {
    static let bg = rfAdaptive(0xFFFFFF, 0x141312)
    static let text = rfAdaptive(0x1A1614, 0xF3EEE6)
    static let text2 = rfAdaptive(0x6B635C, 0x9E968E)
    static let line = rfAdaptive(0xE4E0DC, 0x2D2A27)
    static let fill = rfAdaptive(0xEEEBE7, 0x2B2826)
    static let card = rfAdaptive(0xF6F4F1, 0x1F1D1B)
    static let glassline = Color(uiColor: UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0, alpha: 0.08)
    })
    /// Lore's pink as words and small marks (F9A8C9 dark, B8386F light), and the tint under them.
    /// 7.8:1 dark and 4.9:1 light, checked in LoreCore's `PaletteContrastTests`.
    static let pink = Theme.accent
    static let pinkWash = Theme.accentWash
    static let ink = Color(red: 0x1A / 255, green: 0x16 / 255, blue: 0x14 / 255)
    static let g1 = Color(red: 0xF9 / 255, green: 0xA8 / 255, blue: 0xC9 / 255)
    static let g2 = Color(red: 0xFF / 255, green: 0xCB / 255, blue: 0xA4 / 255)
    static let g3 = Color(red: 0xCD / 255, green: 0xB4 / 255, blue: 0xF6 / 255)
    /// `linear-gradient(120deg, #F9A8C9 0%, #FFCBA4 52%, #CDB4F6 100%)`.
    static let gradient = LinearGradient(stops: [.init(color: g1, location: 0), .init(color: g2, location: 0.52),
                                                 .init(color: g3, location: 1)],
                                         startPoint: UnitPoint(x: 0.07, y: 0.25), endPoint: UnitPoint(x: 0.93, y: 0.75))
    /// The pin ring on the map.
    static let pinRing = rfAdaptive(0xFFFFFF, 0xF6F1EA)
    /// The dark ground under the night's name on the reveal (`.nb`).
    static let nightGround = Color(red: 0x0E / 255, green: 0x0C / 255, blue: 0x0B / 255)
    static let nightText = Color(red: 0xF3 / 255, green: 0xEE / 255, blue: 0xE6 / 255)
    static let nightText2 = Color(red: 0xB9 / 255, green: 0xB0 / 255, blue: 0xA8 / 255)

    /// The gut faces' colors: Loved it pink, Good peach, Meh lilac (darker in light mode).
    static func faceColor(_ b: Bucket) -> Color {
        switch b {
        case .loved: return rfAdaptive(0xD4578E, 0xF9A8C9)
        case .fine: return rfAdaptive(0xC9692E, 0xFFCBA4)
        case .meh: return rfAdaptive(0x8B62D6, 0xCDB4F6)
        }
    }

    /// The ribbon dot's fill once a stop has its gut take.
    static func dotColor(_ b: Bucket) -> Color {
        switch b {
        case .loved: return g1
        case .fine: return g2
        case .meh: return g3
        }
    }

    /// The mockup's left and right edge for content, and for the top bar.
    static let edge: CGFloat = 16
    static let barEdge: CGFloat = 12
    static let ctaHeight: CGFloat = 56
}

/// The mockup's type at its point sizes, scaled with Dynamic Type from the standard size.
/// Gelasio (the serif) and DM Mono when the app bundles them (the facelift groundwork, #350,
/// adds them under these names); until then the system serif italic and mono stand in.
struct LNFont: ViewModifier {
    static let serifItalic = "Gelasio-Italic"
    static let serifSemiBoldItalic = "Gelasio-SemiBoldItalic"
    static let mono = "DMMono-Regular"
    static let monoMedium = "DMMono-Medium"

    /// The bundled font for a face and weight, or nil to use the system one.
    static func bundledName(_ face: Face, weight: Font.Weight, italic: Bool) -> String? {
        let name: String
        switch face {
        case .sans: return nil
        case .serif:
            guard italic else { return nil }
            name = weight == .regular || weight == .light ? serifItalic : serifSemiBoldItalic
        case .mono:
            name = weight == .regular || weight == .light ? mono : monoMedium
        }
        return UIFont(name: name, size: 12) != nil ? name : nil
    }

    enum Face { case sans, serif, mono }
    let size: CGFloat
    var weight: Font.Weight = .regular
    var face: Face = .sans
    var italic = false
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: size, compatibleWith: traits)
        if let name = Self.bundledName(face, weight: weight, italic: italic) {
            return content.font(Font.custom(name, fixedSize: scaled))
        }
        let design: Font.Design = face == .serif ? .serif : (face == .mono ? .monospaced : .default)
        var font = Font.system(size: scaled, weight: weight, design: design)
        if italic { font = font.italic() }
        return content.font(font)
    }
}

extension View {
    func ln(_ size: CGFloat, _ weight: Font.Weight = .regular, _ face: LNFont.Face = .sans, italic: Bool = false) -> some View {
        modifier(LNFont(size: size, weight: weight, face: face, italic: italic))
    }

    /// The mockup's headings: Gelasio italic 600.
    func lnSerif(_ size: CGFloat) -> some View { ln(size, .semibold, .serif, italic: true) }

    /// The mockup's mono lines (DM Mono 400).
    func lnMono(_ size: CGFloat) -> some View { ln(size, .regular, .mono) }
}

// MARK: - Haptics

/// The mockup's haptic tags, played on the device. All of it goes through `FaceliftHaptics`, so
/// Lore's haptics switch covers the ritual too, and a pattern of two or more taps is one Core
/// Haptics pattern. Call it on the main thread (every caller is a view).
enum LNHaptics {
    static func play(_ h: RevealHaptic) {
        MainActor.assumeIsolated { FaceliftHaptics.play(h) }
    }

    /// A pattern, one tap after another (`RevealTier.hapticGap` apart).
    static func play(_ pattern: [RevealHaptic], after delay: Double = 0) {
        MainActor.assumeIsolated { FaceliftHaptics.play(pattern, after: delay) }
    }

    static func selection() {
        MainActor.assumeIsolated { FaceliftHaptics.play(.tab) }
    }
}

// MARK: - Small parts

/// `.circ`: a 44 pt round button on the fill.
struct LNCircleButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(LN.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(LN.fill))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// `.lgtop`: a button, a mono label in the middle and a button, 52 pt tall.
struct LNTopBar<Left: View, Right: View>: View {
    let label: String
    var spoken: String? = nil
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        HStack(spacing: 0) {
            left
            Spacer(minLength: 8)
            Text(label).lnMono(12.5).foregroundColor(LN.text2)
                .lineLimit(large ? 2 : 1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: large)
                .accessibilityLabel(spoken ?? label)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            right
        }
        .frame(minHeight: 52)
        .frame(height: large ? nil : 52)
        .padding(.horizontal, LN.barEdge)
    }
}

/// `.cta` (the gradient, ink text, a soft glow) and `.done2` (text-colored, for "Who was there? →").
struct LNButton: View {
    enum Style { case gradient, solid }
    let title: String
    var style: Style = .gradient
    var disabled = false
    var glow = true
    /// Plays the plus's haptic as a finger lands. Only for a button that never sits in a scroll view.
    var answersOnTouch = false
    let action: () -> Void
    /// A finger is on it, and it has already answered.
    @State private var held = false

    var body: some View {
        Button {
            // VoiceOver and Switch Control never press, so they get it here.
            if answersOnTouch && !held { FaceliftHaptics.answer() }
            action()
        } label: {
            Text(title)
                .ln(17, .bold)
                .foregroundColor(style == .gradient ? LN.ink : LN.bg)
                .lineLimit(2).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: LN.ctaHeight)
                .background(
                    Capsule().fill(style == .gradient ? AnyShapeStyle(LN.gradient) : AnyShapeStyle(LN.text))
                )
                .overlay(alignment: .top) {
                    if style == .gradient {
                        Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1).mask(
                            LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
                    }
                }
                .shadow(color: LN.g1.opacity(style == .gradient && glow && !disabled ? 0.4 : 0), radius: 17, y: 10)
                .opacity(disabled ? 0.45 : 1)
                .contentShape(Capsule())
        }
        .buttonStyle(LNPressStyle(onPress: pressed))
        .disabled(disabled)
    }

    private func pressed(_ down: Bool) {
        guard answersOnTouch else { return }
        if down {
            FaceliftHaptics.answer()
            held = true
        } else {
            // After the tap's own action, which reads `held`, whichever comes first.
            DispatchQueue.main.async { held = false }
        }
    }
}

/// The mockup's press: a quick squeeze. Reduce Motion dims instead of moving.
struct LNPressStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    /// Told as a finger lands on it and as it leaves.
    var onPress: ((Bool) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed && reduceMotion && scale < 1 ? 0.7 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, down in onPress?(down) }
    }
}

/// The flow's screens: content that scrolls, with the bottom button under it (no hairline, as in
/// the mockup). At accessibility text sizes the button follows the content inside the scroll
/// view, so nothing is pinned over it (the same rule as `ScreenWithActions`).
struct LNScreen<Content: View, Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var hidesActionsWithKeyboard = false
    /// Room between the page and the pinned actions.
    var actionsTop: CGFloat = 10
    /// Room under the bottom button (the reveal leaves more, as `.rvs` does).
    var actionsBottom: CGFloat = 8
    /// Told the height of the scrolling area above the pinned actions. Not called at the
    /// accessibility sizes, where the actions scroll with the page.
    var onViewportHeight: ((CGFloat) -> Void)? = nil
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions
    @State private var keyboardUp = false

    var body: some View {
        if typeSize.isAccessibilitySize {
            ScrollView {
                VStack(spacing: Theme.spaceXL) {
                    content
                    actions.padding(.horizontal, LN.edge)
                }
                .padding(.bottom, Theme.spaceXL)
            }
        } else {
            VStack(spacing: 0) {
                ScrollView { content }
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { onViewportHeight?($0) }
                if !(hidesActionsWithKeyboard && keyboardUp) {
                    actions
                        .padding(.horizontal, LN.edge)
                        .padding(.top, actionsTop)
                        .padding(.bottom, actionsBottom)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                if hidesActionsWithKeyboard { keyboardUp = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardUp = false
            }
        }
    }
}

// MARK: - The faces (drawn, never emoji)

/// The mockup's `face()`: a ring, two eyes and a mouth on a 24 pt grid. Loved it smiles with
/// closed eyes, Good smiles, Meh is flat.
struct ReactionFace: Shape {
    let kind: Bucket

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let o = CGPoint(x: rect.midX - 12 * s, y: rect.midY - 12 * s)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
        var path = Path()
        path.addEllipse(in: CGRect(x: o.x + 2.4 * s, y: o.y + 2.4 * s, width: 19.2 * s, height: 19.2 * s))
        if kind == .loved {
            path.move(to: p(7.6, 10.4)); path.addQuadCurve(to: p(10.6, 10.4), control: p(9.1, 8.3))
            path.move(to: p(13.4, 10.4)); path.addQuadCurve(to: p(16.4, 10.4), control: p(14.9, 8.3))
        }
        switch kind {
        case .loved:
            path.move(to: p(7.4, 13.6))
            path.addCurve(to: p(16.6, 13.6), control1: p(8.5, 17.2), control2: p(15.5, 17.2))
            path.closeSubpath()
        case .fine:
            path.move(to: p(8.4, 14.3))
            path.addCurve(to: p(15.6, 14.3), control1: p(10.1, 16.2), control2: p(13.9, 16.2))
        case .meh:
            path.move(to: p(8.8, 15.2)); path.addLine(to: p(15.2, 15.2))
        }
        return path
    }
}

/// A face at `size`, in `color`, with the Loved it mouth softly filled and dots for open eyes.
struct ReactionFaceView: View {
    let kind: Bucket
    var size: CGFloat = 40
    var color: Color? = nil

    var body: some View {
        let c = color ?? LN.faceColor(kind)
        ZStack {
            ReactionFace(kind: kind)
                .stroke(c, style: StrokeStyle(lineWidth: 1.6 * size / 24, lineCap: .round, lineJoin: .round))
            if kind == .loved {
                LovedMouth().fill(c.opacity(0.16))
            } else {
                EyeDots().fill(c)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct LovedMouth: Shape {
        func path(in rect: CGRect) -> Path {
            let s = min(rect.width, rect.height) / 24
            let o = CGPoint(x: rect.midX - 12 * s, y: rect.midY - 12 * s)
            var path = Path()
            path.move(to: CGPoint(x: o.x + 7.4 * s, y: o.y + 13.6 * s))
            path.addCurve(to: CGPoint(x: o.x + 16.6 * s, y: o.y + 13.6 * s),
                          control1: CGPoint(x: o.x + 8.5 * s, y: o.y + 17.2 * s),
                          control2: CGPoint(x: o.x + 15.5 * s, y: o.y + 17.2 * s))
            path.closeSubpath()
            return path
        }
    }

    private struct EyeDots: Shape {
        func path(in rect: CGRect) -> Path {
            let s = min(rect.width, rect.height) / 24
            let o = CGPoint(x: rect.midX - 12 * s, y: rect.midY - 12 * s)
            var path = Path()
            for x in [9.1, 14.9] as [CGFloat] {
                path.addEllipse(in: CGRect(x: o.x + (x - 0.95) * s, y: o.y + 9.05 * s, width: 1.9 * s, height: 1.9 * s))
            }
            return path
        }
    }
}

// MARK: - The ribbon

/// The night so far along the top, 9 PM to 1 AM, from the real times (`NightRibbonLayout`). A dot
/// per stop that happened, the line between them, and each dot's face after its gut take. It
/// never shows what's left. Full width, 40 pt tall, as `.rib`.
struct NightRibbonView: View {
    /// Every stop of the night (the range comes from all of them).
    let stops: [NightRibbonStop]
    /// How many have landed so far (pins dropping in); nil for all.
    var shown: Int? = nil
    /// The stop being ranked: a bigger dot with a ring.
    var highlight: Int? = nil
    /// A face still flying up: its dot waits for it.
    var landing: Int? = nil
    /// Log a night, where the dots can be dragged (`LogNightRibbon`): the stretch of night to show,
    /// instead of the stops' own.
    var span: NightRibbonLayout? = nil
    /// Where `highlight`'s dot is while it's dragged, 0...1 along the line.
    var heldAt: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    static let height: CGFloat = 40
    static let inset: CGFloat = 30
    /// The middle of the hour labels, from the ribbon's top.
    static let labelY: CGFloat = 8
    /// How far the hour labels can rise above the ribbon at the accessibility sizes: the room Log a
    /// night leaves over it, so they don't run into what's above.
    static let labelOverhang: CGFloat = 16

    var body: some View {
        let layout = span ?? NightRibbonLayout(stopMinutes: stops.map(\.minutes))
        let order = stops.indices.sorted { nightTimelineKey(stops[$0].minutes) < nightTimelineKey(stops[$1].minutes) }
        let visible = Array(order.prefix(shown ?? order.count))
        GeometryReader { geo in
            let w = geo.size.width - Self.inset * 2
            let x: (Int) -> CGFloat = { i in
                if let heldAt, highlight == i { return Self.inset + w * CGFloat(heldAt) }
                return Self.inset + w * CGFloat(layout?.fraction(stops[i].minutes) ?? 0)
            }
            ZStack(alignment: .topLeading) {
                // The dotted track (`.tr`): 2.2 pt dots every 6 pt.
                Path { p in
                    var cx = Self.inset + 3
                    while cx < geo.size.width - Self.inset {
                        p.addEllipse(in: CGRect(x: cx - 1.1, y: 26.9, width: 2.2, height: 2.2))
                        cx += 6
                    }
                }
                .fill(LN.line)
                if let layout {
                    // Every hour, or fewer on a night too long to fit them.
                    ForEach(layout.ticks(atMost: typeSize.isAccessibilitySize ? 5 : 9), id: \.key) { t in
                        Text(t.label).lnMono(10).foregroundColor(LN.text2).fixedSize()
                            .position(x: Self.inset + w * CGFloat(t.fraction), y: Self.labelY)
                    }
                }
                // The filled line between the first and the last dot (`.fl`).
                if let first = visible.map(x).min(),
                   let last = visible.map(x).max(), last > first {
                    Capsule().fill(LN.gradient)
                        .frame(width: last - first, height: 5)
                        .shadow(color: LN.g1.opacity(0.35), radius: 6)
                        .offset(x: first, y: 25.5)
                }
                ForEach(visible, id: \.self) { i in
                    dot(i)
                        // The night slid past it while another stop is held at an end.
                        .opacity(isOff(i, layout) ? 0 : 1)
                        .position(x: x(i), y: 28)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.2).combined(with: .opacity))
                }
                Image(systemName: "moon").font(.system(size: 13, weight: .regular))
                    .foregroundColor(LN.text2)
                    .position(x: geo.size.width - 16, y: 28)
            }
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NightRibbonText.spoken(visible.map { stops[$0] }))
        .accessibilityAddTraits(.isImage)
    }

    private func isOff(_ i: Int, _ layout: NightRibbonLayout?) -> Bool {
        guard let layout, highlight != i else { return false }
        return !layout.covers(key: nightTimelineKey(stops[i].minutes))
    }

    @ViewBuilder
    private func dot(_ i: Int) -> some View {
        let s = stops[i]
        let hi = highlight == i
        let band = landing == i ? nil : s.band
        let d: CGFloat = hi ? 18 : (band != nil ? 16 : 12)
        ZStack {
            Circle().fill(band.map { AnyShapeStyle(LN.dotColor($0)) } ?? AnyShapeStyle(LN.gradient))
            if let band, !hi {
                ReactionFaceView(kind: band, size: 12, color: LN.ink)
            }
        }
        .frame(width: d, height: d)
        .background(Circle().fill(LN.bg).padding(-3))
        .overlay(Circle().stroke(hi ? LN.g1 : .clear, lineWidth: 2).padding(-4))
        .shadow(color: LN.g1.opacity(hi ? 0.7 : 0.6), radius: hi ? 9 : 6)
    }
}

// MARK: - The sun opens into last night

/// Tapping + flares the sun: it grows to fill the screen, fades into the night ground and last
/// night's stars come out. One smooth move that starts at once: the sun turns to night as it
/// grows, so the screen is never filled with a bright color (going bright then dark that fast
/// flickered). It covers the screen at about 0.55 s, the stars come up as it does, and it's gone by
/// about 1.1 s. Haptic: medium, then soft (played by the nav's
/// sun when + opened it, by this otherwise). Reduce Motion: a plain fade, with the same haptics. It never takes a tap.
struct SunOpeningOverlay: View {
    var reduceMotionOverride: Bool? = nil
    /// Screenshots hold a frame: 0 the sun, 0.5 it opens, 1 the stars.
    var stillAt: Double? = nil
    /// The nav was folded when + was tapped: its sun was smaller and lower.
    var folded = false
    /// Play the opening's own medium-then-soft. Off when the nav's sun was tapped: the nav played
    /// that pair at the tap (`FaceliftHapticPlan.sunOpeningPlaysOwnHaptics`).
    var playsHaptics = true
    /// Opened from the nav's sun: this sun covers it the moment + is tapped, so the plus's flip
    /// (`OrbitFlippingPlus`) plays here, over the opening, and fades as the sun grows past it.
    var flipsPlus = false
    /// The sun now covers the screen: what's under it can show.
    var onCovered: () -> Void = {}
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var scale: CGFloat = 1
    @State private var dusk: Double = 0
    @State private var stars: Double = 0
    @State private var wave: Bool = false
    @State private var gone = false
    @State private var plusTaps = 0
    @State private var plusShown = true
    private var reduce: Bool { reduceMotionOverride ?? systemReduceMotion }

    static let sunSize = CGFloat(OrbitNav.sunDiameter)

    /// The nav's sun is this much of `sunSize` when you tap it.
    private var startScale: CGFloat { folded ? CGFloat(OrbitCollapse.collapsedSunScale) : 1 }

    /// The window's home indicator area, which the nav sits above.
    @MainActor private static var bottomInset: Double {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        return window.map { Double($0.safeAreaInsets.bottom) } ?? OrbitNav.referenceBottomInset
    }

    var body: some View {
        // The sun's place on the nav, measured from the screen's bottom edge.
        let fromBottom = CGFloat(OrbitNav.sunCenterFromBottom(bottomInset: Self.bottomInset, collapsed: folded))
        return GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height - fromBottom)
            let reach = hypot(max(center.x, geo.size.width - center.x), max(center.y, geo.size.height - center.y))
            let k = reach / (Self.sunSize / 2) + 0.4
            ZStack {
                if reduce {
                    LN.bg.opacity(gone ? 0 : 1)
                } else {
                    // One soft ring. The nav's own two are under this.
                    ForEach(0..<1, id: \.self) { i in
                        Circle().stroke(LN.g1, lineWidth: 2)
                            .frame(width: Self.sunSize * startScale, height: Self.sunSize * startScale)
                            .scaleEffect(wave ? 2.3 : 1)
                            .opacity(wave ? 0 : 0.4)
                            .animation(.timingCurve(0.2, 0.7, 0.3, 1, duration: 0.8).delay(Double(i) * 0.15), value: wave)
                            .position(center)
                    }
                    ZStack {
                        Circle().fill(RadialGradient(stops: [
                            .init(color: Color(red: 1, green: 0xF1 / 255, blue: 0xE6 / 255), location: 0),
                            .init(color: LN.g2, location: 0.26), .init(color: LN.g1, location: 0.58),
                            .init(color: LN.g3, location: 1)], center: .center, startRadius: 0, endRadius: Self.sunSize / 2))
                        Circle().fill(LN.bg).opacity(dusk)
                    }
                    .frame(width: Self.sunSize, height: Self.sunSize)
                    .scaleEffect(scale * startScale)
                    .position(center)
                    if flipsPlus {
                        OrbitFlippingPlus(taps: plusTaps)
                            .scaleEffect(startScale)
                            .opacity(plusShown ? 1 : 0)
                            .position(center)
                    }
                    StarField(seed: 19, count: 34, area: CGRect(x: 0, y: 60, width: geo.size.width, height: 300))
                        .opacity(stars)
                }
            }
            .opacity(gone && !reduce ? 0 : 1)
            .onAppear { start(k: k / startScale) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func start(k: CGFloat) {
        if playsHaptics {
            LNHaptics.play(.medium)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { LNHaptics.play(.soft) }
        }
        if let stillAt {
            scale = stillAt <= 0 ? 1 : k
            dusk = stillAt >= 1 ? 1 : (stillAt >= 0.5 ? 0.2 : 0)
            stars = stillAt >= 1 ? 1 : 0
            onCovered()
            return
        }
        // Unit tests and the simulator journeys: the opening's end state at once.
        if MotionEnv.still {
            gone = true
            onCovered()
            onDone()
            return
        }
        if reduce {
            onCovered()
            withAnimation(.easeOut(duration: 0.3).delay(0.1)) { gone = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { onDone() }
            return
        }
        wave = true
        if flipsPlus {
            plusTaps += 1
            withAnimation(.easeInOut(duration: 0.22).delay(0.2)) { plusShown = false }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.58) { onCovered() }
        withAnimation(.timingCurve(0.45, 0, 0.2, 1, duration: 0.6)) { scale = k }
        // Night before it's big: over half dark by a third of the way out, all dark by the time it
        // reaches the edges.
        withAnimation(.easeInOut(duration: 0.3).delay(0.04)) { dusk = 1 }
        withAnimation(.easeInOut(duration: 0.4).delay(0.34)) { stars = 1 }
        withAnimation(.easeInOut(duration: 0.42).delay(0.68)) { gone = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.12) { onDone() }
    }
}

/// The add flow's ground and the sun's opening over it. Opened from the nav's sun, the flow is
/// clear until the sun covers the screen, so the sun is seen flying out of the nav over the page
/// you were on.
struct LogNightSunOpening: ViewModifier {
    @Binding var opening: Bool
    @Binding var contentHidden: Bool
    let folded: Bool
    /// The opening plays its own haptic pair (false when the nav's sun already did).
    var playsHaptics = true
    /// Opened from the nav's sun, whose plus is mid-flip (`SunOpeningOverlay.flipsPlus`).
    var flipsPlus = false

    private var ground: Color { contentHidden ? Color.clear : LN.bg }

    func body(content: Content) -> some View {
        content
            .opacity(contentHidden ? 0 : 1)
            .background(ground)
            .presentationBackground(ground)
            .overlay {
                if opening {
                    SunOpeningOverlay(folded: folded, playsHaptics: playsHaptics, flipsPlus: flipsPlus,
                                      onCovered: { contentHidden = false }) {
                        contentHidden = false
                        opening = false
                    }
                }
            }
    }
}

/// The sun's stars (`.fxstars i`): small warm dots with a glow, placed the same way every time.
struct StarField: View {
    let seed: UInt64
    var count = 34
    var area: CGRect? = nil

    var body: some View {
        Canvas { ctx, size in
            let r = area ?? CGRect(origin: .zero, size: size)
            var state = seed &* 0x9E3779B97F4A7C15 &+ 1
            func next() -> CGFloat {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((state >> 33) % 10_000) / 10_000
            }
            for _ in 0..<count {
                let d = 1 + next() * 2
                let p = CGPoint(x: r.minX + next() * r.width, y: r.minY + next() * r.height)
                let rect = CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)
                ctx.fill(Path(ellipseIn: rect.insetBy(dx: -2, dy: -2)),
                         with: .color(Color(red: 1, green: 0xF1 / 255, blue: 0xE4 / 255).opacity(0.18)))
                ctx.fill(Path(ellipseIn: rect), with: .color(Color(red: 1, green: 0xF1 / 255, blue: 0xE4 / 255)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// The night sky behind the night's name on the reveal (and only there): the dark ground with
/// stars in the mockup's star colors and the moon low on the right. The mockup computes the real
/// sky over the last stop with astronomy-engine; the app has no sky component yet, so this draws a
/// sky seeded by the night, the same every time for the same night.
struct NightSkyBackdrop: View {
    let seed: String
    /// The moon's top, or nil for where it sits with no photo over the sky.
    var moonTop: CGFloat? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var twinkle = false

    private static let starColors: [Color] = [
        Color(red: 0xDC / 255, green: 0xCF / 255, blue: 0xFB / 255), Color(red: 0xF6 / 255, green: 0xF1 / 255, blue: 0xEA / 255),
        Color(red: 1, green: 0xEB / 255, blue: 0xD0 / 255), Color(red: 1, green: 0xD2 / 255, blue: 0xB2 / 255),
        Color(red: 0xFB / 255, green: 0xBC / 255, blue: 0xD4 / 255),
    ]

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(LN.nightGround))
            var state = UInt64(seed.unicodeScalars.reduce(UInt32(17)) { ($0 &* 31) &+ $1.value })
            func next() -> CGFloat {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((state >> 33) % 10_000) / 10_000
            }
            for k in 0..<70 {
                let d = 0.8 + next() * next() * 2.6
                let p = CGPoint(x: next() * size.width, y: next() * size.height)
                let c = Self.starColors[k % Self.starColors.count]
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)),
                         with: .color(c.opacity(0.55 + 0.45 * Double(next()))))
            }
            // The moon, low on the right.
            let m = CGRect(x: size.width - 46, y: moonTop ?? size.height * 0.18, width: 18, height: 18)
            let halo = CGFloat(RevealSky.moonHalo)
            ctx.fill(Path(ellipseIn: m.insetBy(dx: -halo, dy: -halo)),
                     with: .color(Color(red: 0xFC / 255, green: 0xEB / 255, blue: 0xDC / 255).opacity(0.08)))
            ctx.fill(Path(ellipseIn: m), with: .color(Color(red: 0xFC / 255, green: 0xEB / 255, blue: 0xDC / 255)))
            ctx.fill(Path(ellipseIn: m.offsetBy(dx: 5, dy: -2)),
                     with: .color(Color(red: 0x2A / 255, green: 0x24 / 255, blue: 0x30 / 255).opacity(0.55)))
        }
        .opacity(twinkle ? 1 : 0.92)
        .onAppear {
            guard !reduceMotion, !MotionEnv.still else { return }
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { twinkle = true }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Confetti, only for a new #1

/// The mockup's confetti: 26 short strips in the pastel gradient's colors and cream, bursting up
/// and out from the number, then falling away. Reduce Motion: none (the caller leaves it out).
struct LNConfetti: View, Animatable {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private static let colors: [Color] = [LN.g1, LN.g2, LN.g3, Color(red: 0xF6 / 255, green: 0xF1 / 255, blue: 0xEA / 255)]

    var body: some View {
        Canvas { ctx, size in
            let t = min(max(progress, 0), 1)
            guard t > 0, t < 1 else { return }
            let c = CGPoint(x: size.width * 0.5, y: size.height * 0.45)
            var state: UInt64 = 0xC0FFEE
            func next() -> Double {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Double((state >> 33) % 10_000) / 10_000
            }
            for i in 0..<26 {
                let a = (-160 + next() * 140) * .pi / 180
                let d = 70 + next() * 110
                let h = 8 + next() * 9
                let rot = next() * 360
                // Out to 70% of the way, then 8% further while it drops 30 pt and fades.
                let out = min(t / 0.7, 1)
                let fall = max(0, (t - 0.7) / 0.3)
                let dist = d * (out + 0.08 * fall)
                let p = CGPoint(x: c.x + cos(a) * dist, y: c.y + sin(a) * dist + 30 * fall)
                var g = ctx
                g.opacity = 1 - fall
                g.translateBy(x: p.x, y: p.y)
                g.rotate(by: .degrees(rot + 260 * t))
                let s = 0.4 + 0.6 * out
                g.fill(Path(roundedRect: CGRect(x: -2.5 * s, y: -h / 2 * s, width: 5 * s, height: h * s), cornerRadius: 1.5),
                       with: .color(Self.colors[i % 4]))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The flying face

/// The face you tap flies up and lands on its stop's dot on the ribbon (`.flyf`: 44 pt, the
/// gradient, ink). Reduce Motion: none.
struct FlyingFace: View {
    let kind: Bucket
    let from: CGPoint
    let to: CGPoint
    @State private var landed = false

    var body: some View {
        ZStack {
            Circle().fill(LN.gradient)
            ReactionFaceView(kind: kind, size: 30, color: LN.ink)
        }
        .frame(width: 44, height: 44)
        .shadow(color: LN.g1.opacity(0.45), radius: 10, y: 8)
        .scaleEffect(landed ? 16.0 / 44.0 : 1)
        .position(landed ? to : from)
        .opacity(landed ? 0.0 : 1)
        .onAppear {
            withAnimation(.timingCurve(0.3, 1.3, 0.5, 1, duration: 0.55)) { landed = true }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Face-off cards (`.fo`)

/// A this-or-that card: the photo, or Lore's night sky without one (`LNSkyArt`), then the name in italic serif and, under it, a mono
/// line (a spot) or the route of stops (a night), never over the photo. The winner gets the gradient
/// ring and a check; the other goes grey.
struct LNFaceOffCard: View {
    let card: RankCardModel
    var tag: String? = nil
    var won = false
    var lost = false
    /// Accessibility sizes, where the cards are stacked.
    var compact = false
    /// From `FaceOffLayout`, so the cards fill the screen they're on.
    var photoHeight: CGFloat = 222
    /// Stretches to the height it's offered, so two cards side by side match.
    var fillsHeight = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: photoHeight)
                .overlay(photo)
                .clipped()
                .overlay(alignment: .topLeading) {
                    if let tag {
                        Text(tag).ln(11.5, .bold).foregroundColor(.white)
                            .padding(.horizontal, 9).padding(.vertical, 3).frame(minHeight: 24)
                            .background(Capsule().fill(Color(red: 20 / 255, green: 18 / 255, blue: 16 / 255).opacity(0.92)))
                            .padding(10)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title).lnSerif(19).foregroundColor(LN.text)
                    // Night cards side by side keep two lines for the title, so both stop
                    // lists start level.
                    .lineLimit((card.isNight && !compact ? 2 : 1)...3)
                    .fixedSize(horizontal: false, vertical: true)
                if let sub = faceOffSubtitle(card.sub, isNight: card.isNight) {
                    Text(sub.replacingOccurrences(of: "\u{00A0}", with: " "))
                        .lnMono(11).foregroundColor(LN.text2).lineLimit(2)
                }
                if !card.stops.lines.isEmpty { stopList }
            }
            .padding(.horizontal, 13).padding(.top, 11).padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: fillsHeight ? .infinity : nil, alignment: .top)
        .background(LN.card)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
            .strokeBorder(won ? AnyShapeStyle(LN.gradient) : AnyShapeStyle(LN.glassline), lineWidth: won ? 3 : 1))
        .overlay(alignment: .topTrailing) {
            if won {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .heavy)).foregroundColor(LN.ink)
                    .frame(width: 32, height: 32).background(Circle().fill(LN.gradient))
                    .padding(10)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .saturation(lost ? 0.25 : 1)
        .shadow(color: won ? LN.g1.opacity(0.5) : .black.opacity(0.35), radius: won ? 26 : 16, y: won ? 8 : 14)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.spokenLabel)
    }

    /// One stop per line, cut off with "…" rather than wrapped (larger text gets a second line),
    /// each beside a dot on a thin line to the next.
    private var stopList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(card.stops.route.enumerated()), id: \.offset) { _, row in
                Text(row.text).ln(12.5).foregroundColor(row.isMore ? LN.text2 : LN.text)
                    .lineLimit(typeSize > .large ? 2 : 1).truncationMode(.tail)
                    .padding(.vertical, 2)
                    .padding(.leading, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .topLeading) { routeMarker(row) }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.top, 4)
        // Gives the names back some of the width the dots take.
        .padding(.trailing, -5)
    }

    /// The dot level with the name's first line, and the line in and out of it.
    private func routeMarker(_ row: StopListPreview.RouteRow) -> some View {
        let line = LN.text2.opacity(0.45)
        return VStack(spacing: 0) {
            // As tall as one line of the name, whatever the text size.
            Text(" ").ln(12.5).hidden()
                .frame(width: 5)
                .padding(.vertical, 2)
                .overlay {
                    VStack(spacing: 0) {
                        Rectangle().fill(row.lineAbove ? line : .clear)
                        Rectangle().fill(row.lineBelow ? line : .clear)
                    }
                    .frame(width: 1)
                }
                .overlay {
                    if row.isMore {
                        Circle().fill(LN.card).overlay(Circle().strokeBorder(LN.text2, lineWidth: 1))
                            .frame(width: 5, height: 5)
                    } else {
                        Circle().fill(LN.text2).frame(width: 5, height: 5)
                    }
                }
            // Down past a wrapped second line.
            Rectangle().fill(row.lineBelow ? line : .clear).frame(width: 1)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var photo: some View {
        if let image = card.image {
            Image(uiImage: image).resizable().scaledToFill()
        } else if let url = card.url.flatMap(URL.init(string:)) {
            CachedImage(url: url) { phase in
                if let image = phase.image { image.resizable().scaledToFill() } else { fallback }
            }
        } else {
            fallback
        }
    }

    @ViewBuilder
    private var fallback: some View {
        LNSkyArt(seed: card.title, category: card.isNight ? nil : (card.category ?? .other),
                 stopCount: card.stops.names.count + card.stops.hidden)
    }
}

// MARK: - Place art for the stop thumbnails

/// A stop's photo, or a small night sky with its kind.
struct LNThumb: View {
    let image: UIImage?
    let category: LoreCore.Category
    var size: CGFloat = 40
    var corner: CGFloat = 13

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LNSkyArt(seed: category.rawValue, category: category)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// `.sn`: a stop's number on its thumbnail.
struct LNStopNumber: View {
    let number: Int
    var body: some View {
        Text("\(number)").ln(10, .bold).foregroundColor(.white)
            .frame(minWidth: 16, minHeight: 16)
            .background(Capsule().fill(LN.ink))
    }
}

// MARK: - A · the map fills in: the stops screen's parts

/// One of your own past places, for when there's nothing from the photos ("places you've been").
struct LogPastPlace: Identifiable, Equatable {
    var id: String { name.lowercased() }
    let name: String
    let category: LoreCore.Category
    let area: String?
    let latitude: Double?
    let longitude: Double?
    /// "Wine bar", kept on the new stop too.
    var subtype: String? = nil
    /// "wine bar · you were here Dec 5", "cocktail bar · 3 nights".
    let meta: String

    /// Your places, most nights first (then the latest), at most `limit`. Only your own nights.
    static func from(_ db: AppDatabase, limit: Int = 4) -> [LogPastPlace] {
        struct Tally { var venue: Venue; var nights: Set<String>; var last: String }
        var byName: [String: Tally] = [:]
        for v in db.items.values {
            guard let ev = db.evenings[v.eveningId], !v.name.isEmpty, v.subtype != PrivatePlace.subtype else { continue }
            let key = v.name.lowercased()
            var t = byName[key] ?? Tally(venue: v, nights: [], last: ev.date)
            t.nights.insert(ev.id)
            if ev.date >= t.last { t.last = ev.date; t.venue = v }
            byName[key] = t
        }
        let sorted = byName.values.sorted {
            $0.nights.count != $1.nights.count ? $0.nights.count > $1.nights.count
                : ($0.last != $1.last ? $0.last > $1.last : $0.venue.name < $1.venue.name)
        }
        return sorted.prefix(limit).map { t in
            let kind = (t.venue.subtype ?? t.venue.category.label).lowercased()
            let when = t.nights.count == 1
                ? "you were here \(RankFunCopy.savedDateLine(date: t.last, stopCount: 0).split(separator: ",").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? "")"
                : "\(t.nights.count) nights"
            return LogPastPlace(name: t.venue.name, category: t.venue.category, area: t.venue.area,
                                latitude: t.venue.latitude, longitude: t.venue.longitude,
                                subtype: t.venue.subtype, meta: "\(kind) · \(when)")
        }
    }
}

/// Which night this is, at the top of the form: last night and the two before it, one tap each, and
/// "Another night" for the calendar. The one that's on is in Lore's pink on its tint; a date from the
/// calendar takes the last choice's place ("Sat, dec 5"), so the date is always here and only here.
struct LNNightChoices: View {
    @Binding var date: String
    let now: Date
    /// The date the form opened on (`LogNightDates.quick`).
    var openedOn: String? = nil
    /// Nothing is logged yet: last Friday and last Saturday too.
    var firstNight = false
    @State private var picking = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let quick = LogNightDates.quick(now: now, calendar: .current, openedOn: openedOn, firstNight: firstNight)
        let large = typeSize.isAccessibilitySize
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { choices(quick, fills: true) }
            WrapHStack(spacing: large ? 10 : 6) { choices(quick, fills: false) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(NightDate.accessibilityLabel)
        .sheet(isPresented: $picking) { NightDateSheet(date: $date) }
    }

    @ViewBuilder
    private func choices(_ quick: [LogNightChoice], fills: Bool) -> some View {
        ForEach(quick) { night in
            Button {
                guard date != night.date else { return }
                FaceliftHaptics.selection()
                date = night.date
            } label: {
                chip(night.label, night.day, on: date == night.date, fills: fills)
            }
            .buttonStyle(LNPressStyle(scale: 0.95))
            .accessibilityLabel(night.spoken)
            .accessibilityValue(formatDateLabelLong(night.date))
            .accessibilityAddTraits(date == night.date ? .isSelected : [])
        }
        another(on: !quick.contains { $0.date == date }, fills: fills)
    }

    /// VoiceOver: "Another night, Dec 5, 2026, button. Changes the night's date."
    private func another(on: Bool, fills: Bool) -> some View {
        let night = LogNightDates.other(date, now: now, calendar: .current)
        return Button { FaceliftHaptics.play(.open); picking = true } label: {
            chip(on ? night.label : LogNightDates.another, on ? night.day : nil, on: on, fills: fills)
        }
        .buttonStyle(LNPressStyle(scale: 0.95))
        .accessibilityLabel(LogNightDates.spokenAnother)
        .accessibilityValue(on ? formatDateLabelLong(date) : "")
        .accessibilityHint(NightDate.accessibilityHint)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("log.anotherNight")
    }

    private func chip(_ title: String, _ day: String?, on: Bool, fills: Bool) -> some View {
        VStack(spacing: 1) {
            Text(title).ln(13.5, .semibold)
            if let day { Text(day).ln(10.5, .regular, .mono).foregroundColor(on ? LN.pink : LN.text2) }
        }
        .foregroundColor(on ? LN.pink : LN.text)
        .multilineTextAlignment(.center)
        .fixedSize()
        .padding(.horizontal, fills ? 6 : 14).padding(.vertical, 6)
        .frame(minWidth: 44, maxWidth: fills ? .infinity : nil, minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(on ? LN.pinkWash : LN.card))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(on ? LN.pink : LN.line, lineWidth: on ? 1.5 : 1))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// The night's name on Log a night: one quiet line with a pencil. A tap anywhere on it types. With no
/// name yet it asks for one, and the night isn't ranked without it; a name gets a clear button while
/// it's being edited.
struct LNNightNameField: View {
    @Binding var title: String
    /// The name the night has with nothing typed ("New Year's Eve"). Nil asks for one.
    var givenName: String? = nil
    @FocusState.Binding var focused: Bool
    /// The name is being changed: its suggestions show.
    @Binding var naming: Bool
    private let size: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ZStack(alignment: .topLeading) {
                    standIn
                    field
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailingButton
            }
            line
        }
        .contentShape(Rectangle())
        .onTapGesture { start() }
        .onChange(of: focused) { _, on in naming = on }
    }

    private func start() {
        naming = true
        focused = true
    }

    private var field: some View {
        TextField("", text: $title, axis: .vertical)
            .lnSerif(size).tracking(-0.02 * size)
            .foregroundColor(LN.text)
            .lineLimit(1...3)
            .focused($focused)
            .submitLabel(.done)
            .onChange(of: title) { _, t in
                // A name is one line: Return puts the keyboard away instead.
                if t.contains("\n") { title = singleLineText(t); focused = false }
            }
            .accessibilityLabel("Name the night")
            .accessibilityHint(title.isEmpty && givenName == nil ? NightNameField.question : "")
            // Simulator tests find the field by this (LoreAppUITests).
            .accessibilityIdentifier("night.name")
    }

    /// The question where your name will go, while there's none. Not the field's own prompt: that
    /// stays on one line and cut it off beside the pencil.
    @ViewBuilder
    private var standIn: some View {
        if title.isEmpty {
            Text(givenName ?? NightNameField.question)
                .lnSerif(size).tracking(-0.02 * size)
                .foregroundColor(givenName != nil && !focused ? LN.text : LN.text2)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The pencil, or, while a name of yours is being edited, the clear button.
    private var trailingButton: some View {
        let clears = focused && !title.isEmpty
        return Button {
            if clears { title = "" }
            start()
        } label: {
            Image(systemName: clears ? "xmark" : "pencil")
                .font(.system(size: clears ? 13 : 16, weight: .semibold))
                .foregroundColor(clears ? LN.text2 : LN.pink)
                .frame(width: 34, height: 34)
                .background(Circle().fill(clears ? LN.fill : LN.pinkWash))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(LNPressStyle(scale: 0.95))
        .accessibilityLabel(clears ? "Clear the name" : "Type a name")
    }

    private var line: some View {
        Capsule().fill(focused ? LN.pink : LN.line)
            .frame(height: focused ? 2 : 1)
            .frame(height: 2)
            .accessibilityHidden(true)
    }
}

/// `.nch`: a name chip, 44 pt; the picked one wears the gradient.
struct LNNameChip: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).ln(14, .semibold).foregroundColor(on ? LN.ink : LN.text)
                .lineLimit(1)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(Capsule().fill(on ? AnyShapeStyle(LN.gradient) : AnyShapeStyle(LN.card)))
                .overlay(Capsule().stroke(on ? Color.clear : LN.line, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(LNPressStyle(scale: 0.95))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// `.srow`: a stop on the stops screen, 54 pt: its photo with its number, its name and a mono
/// line ("9:10 pm · 3 photos"), or "Smalls?" with an optional Check, then an x that takes it off.
struct LNStopRow: View {
    let stop: StopDraft
    let number: Int
    /// When the person left, on the night's last stop.
    var left: Int? = nil
    let action: () -> Void
    /// The x at the end of the row, a button of its own beside the row's.
    let onRemove: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var leftLine: String { left.map { " to \(NightRibbonText.clockLabelLower($0))" } ?? "" }

    private var photosLine: String {
        let n = stop.photos.count + stop.photosInLibrary
        return n == 0 ? "" : " · \(n) photo\(n == 1 ? "" : "s")"
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: { FaceliftHaptics.play(.open); action() }) { place }
                .buttonStyle(LNPressStyle(scale: 0.98))
                .accessibilityLabel(stop.bestGuess
                    ? "Stop \(number), \(fullClockLabel(stop.timeMinutes)): best guess \(stop.name). Check where you were"
                    : "Stop \(number): \(stop.name), \(fullClockLabel(stop.timeMinutes))\(leftLine)\(photosLine.replacingOccurrences(of: " · ", with: ", ")). Change")
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundColor(LN.text2)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LNPressStyle(scale: 0.9))
            .accessibilityLabel(LogStopUndoText.remove(stop.name))
        }
        .padding(.trailing, 2)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(LN.card))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(stop.bestGuess ? LN.g1.opacity(0.7) : LN.glassline, lineWidth: stop.bestGuess ? 1.5 : 1))
    }

    private var place: some View {
        let large = typeSize.isAccessibilitySize
        return HStack(spacing: 12) {
            LNThumb(image: stop.photos.first, category: stop.category)
                .overlay(alignment: .topLeading) { LNStopNumber(number: number).padding(3) }
            VStack(alignment: .leading, spacing: 1) {
                Text(stop.bestGuess ? BestGuess.label(stop.name) : stop.name)
                    .ln(15.5, .semibold).foregroundColor(LN.text)
                    .lineLimit(large ? nil : 1)
                Text(NightRibbonText.clockLabelLower(stop.timeMinutes) + leftLine + photosLine)
                    .lnMono(11.5).foregroundColor(LN.text2)
                    .lineLimit(large ? nil : 1)
                // Beside the x there's no room for it next to large text.
                if large { status.padding(.top, 4) }
            }
            .multilineTextAlignment(.leading)
            // Wrapped lines push the row taller instead of being cut off.
            .fixedSize(horizontal: false, vertical: large)
            .padding(.vertical, large ? 8 : 0)
            Spacer(minLength: 0)
            if !large { status }
        }
        .padding(.leading, 7)
        .frame(maxWidth: .infinity, minHeight: 54)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var status: some View {
        if stop.pending {
            ProgressView().scaleEffect(0.8)
        } else if stop.bestGuess {
            Text(BestGuess.check).ln(13, .bold).foregroundColor(LN.ink)
                .padding(.horizontal, 13).padding(.vertical, 3).frame(minHeight: 30)
                .background(Capsule().fill(LN.gradient))
        }
    }
}

/// "Removed Smalls · Undo", where the stop was, for a few seconds.
struct LNRemovedLine: View {
    let name: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            Text(LogStopUndoText.removed(name)).ln(13.5).foregroundColor(LN.text2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: onUndo) {
                Text(LogStopUndoText.button).ln(14, .bold).foregroundColor(LN.pink)
                    .padding(.horizontal, 12).frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LNPressStyle(scale: 0.95))
            .accessibilityLabel(LogStopUndoText.spokenUndo(name))
        }
        .padding(.leading, 14)
    }
}

/// "Add a stop": the way to put any place on the night, first on an empty one and under its stops
/// after that. It looks like the
/// search it opens, in Lore's pink with a solid + (it was a faint dashed pill under the place tiles).
struct LNAddStopButton: View {
    var title = LNAddStopButton.title
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    static let title = "Add a stop"
    static let hint = "search bars, restaurants, anywhere"

    var body: some View {
        let lines: Int? = typeSize.isAccessibilitySize ? nil : 1
        Button(action: { FaceliftHaptics.play(.open); action() }) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .bold)).foregroundColor(LN.pink)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).ln(16.5, .bold).foregroundColor(LN.text).lineLimit(lines)
                    Text(Self.hint).lnMono(11.5).foregroundColor(LN.text2).lineLimit(lines).minimumScaleFactor(0.8)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                LNPlusDot()
            }
            .padding(.leading, 18).padding(.trailing, 11).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(LN.pinkWash))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(LN.pink, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        }
        .buttonStyle(LNPressStyle())
        .accessibilityLabel(title)
        .accessibilityHint("Search for a place")
        .accessibilityIdentifier("log.addAStop")
    }
}

/// The + at the end of a row that adds a stop: ink on the gradient.
struct LNPlusDot: View {
    var size: CGFloat = 38
    var body: some View {
        Image(systemName: "plus").font(.system(size: size * 0.42, weight: .heavy)).foregroundColor(LN.ink)
            .frame(width: size, height: size)
            .background(Circle().fill(LN.gradient))
            .accessibilityHidden(true)
    }
}

// MARK: - Places from the day's photos

/// Reads the photos of the night's date and finds the places they were taken, for Log a night's
/// suggestions. The rules (what counts as that day, which photos are one place) are LoreCore's
/// `PhotoSuggestRules`; the photos, the places and the pictures come from the same sources as the
/// morning draft (`NightDraftSources`), so tests and screenshots read nothing from the phone.
///
/// Only the newest `load` lands: a date changed while an earlier one is still being read drops
/// whatever that one finds.
@MainActor
final class PhotoSuggestModel: ObservableObject {
    enum Phase: Equatable {
        /// Nothing read yet, or photos aren't allowed.
        case idle
        /// Reading; `suggestions` grows as each place is found.
        case reading
        case found
        case nothing(PhotoSuggestEmpty)
    }

    /// The date `phase` and `suggestions` are about.
    @Published private(set) var date = ""
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var suggestions: [PhotoPlaceSuggestion] = []
    /// By suggestion id.
    @Published private(set) var thumbnails: [String: UIImage] = [:]
    private var request = LatestRequest<String>()
    private let calendar: Calendar

    init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    /// Finds the places of `date`'s photos, in the order they were taken. `stops` are already on the
    /// night, so their photos aren't looked up again.
    func load(date: String, stops: [PhotoSuggestStop] = [], sources: NightDraftSources, now: Date = Date()) async {
        let ticket = request.begin(date)
        self.date = date
        suggestions = []
        thumbnails = [:]
        guard sources.photoAccess == .allowed,
              let window = PhotoSuggestRules.window(date: date, calendar: calendar) else {
            phase = .idle
            return
        }
        phase = .reading
        // The evening is read on its own: a read stops at its first few hundred photos, and on a day
        // with more than that the night's were the ones left out.
        var photos: [DraftPhoto] = []
        for part in PhotoSuggestRules.reads(window, calendar: calendar) {
            photos += PhotoSuggestRules.photosOfDay(await sources.loadPhotos(in: part), window: part)
            guard isCurrent(ticket) else { return }
        }
        let homes = NightDraftRules.sleepPlaces(in: sources.visits(), now: now, calendar: calendar)
        let clusters = PhotoSuggestRules.clusters(photos, window: window, homes: homes, calendar: calendar)
        let open = PhotoSuggestRules.uncovered(clusters, stops: stops, calendar: calendar)
        for cluster in PhotoSuggestRules.shortlist(open, window: window, calendar: calendar) {
            let stop = cluster.stop
            let places = await sources.places(near: stop.latitude, stop.longitude,
                                              radius: NightDraftRules.lookupRadius(for: stop),
                                              hour: calendar.component(.hour, from: stop.arrival))
            guard isCurrent(ticket) else { return }
            guard let match = NightDraftRules.pickVenue(for: stop, candidates: places, calendar: calendar) else { continue }
            suggestions = PhotoSuggestRules.adding(PhotoPlaceSuggestion(cluster: cluster, match: match), to: suggestions,
                                                   window: window, calendar: calendar)
        }
        // Every place there was is a stop already: that's not a day with nothing in its photos.
        let allOnTheNight = open.isEmpty && !clusters.isEmpty
        phase = suggestions.isEmpty && !allOnTheNight ? .nothing(.reason(photosOfDay: photos)) : .found
        for s in suggestions {
            guard let id = s.photoIds.first, let image = await sources.thumbnail(for: id) else { continue }
            guard isCurrent(ticket) else { return }
            thumbnails[s.id] = image
        }
    }

    /// Still the newest date asked for, on a screen that's still up.
    private func isCurrent(_ ticket: LatestRequest<String>.Ticket) -> Bool {
        request.isCurrent(ticket) && !Task.isCancelled
    }
}

/// "from your photos": the places that day's photos were taken, one tap each, or the
/// quiet line when there are none. This view is only how they look: what's in
/// it comes from `PhotoSuggestModel`, and adding a stop is `LogNightView.add`.
struct LNPhotoSuggestions: View {
    let date: String
    /// Photo access, or nil when nothing reads photos here (the section is then empty).
    let access: DraftPhotoAccess?
    /// Lore only sees the photos picked for it.
    var limited = false
    let phase: PhotoSuggestModel.Phase
    /// The places not on the night yet.
    let suggestions: [PhotoPlaceSuggestion]
    var thumbnails: [String: UIImage] = [:]
    /// The night has stops, so these are the rest, and a day with nothing says nothing.
    var hasStops = false
    let onAdd: (PhotoPlaceSuggestion) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        switch access {
        // Photos off, or not asked yet: the screen's permission row says so (`PermissionNudgeSlot`).
        case nil, .notAsked?, .denied?:
            EmptyView()
        case .allowed?:
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Image(systemName: "photo.on.rectangle").font(.system(size: 12, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(PhotoSuggestText.title(hasStops: hasStops)).ln(12, .medium, .mono)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(LN.pink)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    ForEach(suggestions) { s in row(s) }
                    if phase == .reading { reading }
                }
                .padding(.top, 6)
            } else if phase == .reading, !hasStops {
                reading
            } else if case .nothing(let why) = phase, !hasStops {
                Text(PhotoSuggestText.empty(why, date: date, limited: limited))
                    .ln(13.5).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }

    private var reading: some View {
        HStack(spacing: Theme.spaceSM) {
            ProgressView()
            Text(PhotoSuggestText.reading(date: date)).lnMono(11.5).foregroundColor(LN.text2)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    /// The photo, the place, when and how many photos, and a +. The whole row adds it.
    private func row(_ s: PhotoPlaceSuggestion) -> some View {
        let lines: Int? = typeSize.isAccessibilitySize ? nil : 1
        return Button { onAdd(s) } label: {
            HStack(spacing: 12) {
                LNThumb(image: thumbnails[s.id], category: s.place.category, size: 48, corner: 15)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.isSure ? s.place.name : BestGuess.label(s.place.name)).ln(16, .semibold).foregroundColor(LN.text)
                        .lineLimit(lines)
                    Text(PhotoSuggestText.meta(s, calendar: .current)).lnMono(11.5).foregroundColor(LN.text2)
                        .lineLimit(lines)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                Spacer(minLength: 8)
                LNPlusDot(size: 32)
            }
            .padding(.leading, 8).padding(.trailing, 13).padding(.vertical, 8)
            .frame(minHeight: 64)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LN.card))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(LNPressStyle(scale: 0.98))
        .accessibilityLabel(PhotoSuggestText.spoken(s, calendar: .current))
        .accessibilityIdentifier("log.photoSuggestion")
    }
}

/// "places you've been": a few of your own places as small chips, under everything else and only when
/// the photos have nothing to offer. They were four big tiles that read as Lore's suggestions for the
/// night (Ben, Dec 22).
struct LNPastPlaces: View {
    let places: [LogPastPlace]
    let onAdd: (LogPastPlace) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(PhotoSuggestText.pastTitle).lnMono(11.5).foregroundColor(LN.text2)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(places) { p in
                        LNNameChip(title: p.name, on: false) { onAdd(p) }
                            .accessibilityLabel("Add \(p.name), \(p.meta)")
                    }
                }
                .padding(.horizontal, LN.edge)
            }
            .padding(.horizontal, -LN.edge)
        }
        .padding(.top, 10)
    }
}

/// `.mapc`: the night on a muted map. The pins (each stop's photo in a ring) drop in time order,
/// the route draws between them, and a best guess pulses.
struct LogStopsMap: View {
    let stops: [StopDraft]
    /// How many pins have dropped; nil for all.
    var shown: Int? = nil
    @State private var position: MapCameraPosition = .automatic
    @State private var pulse = false
    /// How far the route has drawn, in segments (`PinDropPlan.routeHead`): it reaches each pin
    /// as the pin lands.
    @State private var routeHead: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// From `LogNightLayout.mapHeight`.
    var height: CGFloat = 206

    struct Pin: Identifiable {
        var id: String { stop.tmpId }
        let number: Int
        let stop: StopDraft
        let coordinate: CLLocationCoordinate2D
    }

    private var located: [Pin] {
        stops.enumerated().compactMap { i, s in
            guard let lat = s.latitude, let lon = s.longitude else { return nil }
            return Pin(number: i + 1, stop: s, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }
    }

    var body: some View {
        let all = located
        let visible = Array(all.prefix(shown ?? all.count))
        LogStopsRouteMap(head: routeHead, position: $position, visible: visible) { item in
            pin(item.stop, number: item.number)
                .transition(reduceMotion ? .opacity : .offset(y: -34).combined(with: .scale(scale: 0.4)).combined(with: .opacity))
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
        .onAppear {
            frame(all.map(\.coordinate))
            routeHead = PinDropPlan.routeHead(shown: visible.count)
            if !reduceMotion && !MotionEnv.still {
                withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { pulse = true }
            }
        }
        .onChange(of: all.count) { _, _ in frame(all.map(\.coordinate)) }
        // A pin landed, or a stop was added or removed: the route draws on to it (or back).
        .onChange(of: visible.count) { old, new in
            let head = PinDropPlan.routeHead(shown: new)
            if reduceMotion || MotionEnv.still || new < old {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { routeHead = head }
            } else {
                withAnimation(.timingCurve(0.5, 0, 0.3, 1, duration: PinDropPlan.gap)) { routeHead = head }
            }
        }
        // The rows under it read the same stops; VoiceOver skips the map.
        .accessibilityHidden(true)
    }

    private func pin(_ s: StopDraft, number: Int) -> some View {
        ZStack {
            if s.bestGuess {
                Circle().stroke(LN.g1, lineWidth: 2).frame(width: 50, height: 50)
                    .scaleEffect(pulse && !reduceMotion ? 1.5 : 0.85)
                    .opacity(pulse && !reduceMotion ? 0 : 0.9)
            }
            Circle().fill(LN.pinRing).frame(width: 42, height: 42)
                .shadow(color: .black.opacity(0.4), radius: 4, y: 4)
            LNThumb(image: s.photos.first, category: s.category, size: 36, corner: 18)
            LNStopNumber(number: number).offset(x: 14, y: -14)
        }
    }

    private func frame(_ coords: [CLLocationCoordinate2D]) {
        guard !coords.isEmpty else { return }
        let lats = coords.map(\.latitude), lons = coords.map(\.longitude)
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2,
                                            longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: min(180, max(0.004, (lats.max()! - lats.min()!) * 1.8)),
                                    longitudeDelta: min(360, max(0.004, (lons.max()! - lons.min()!) * 1.8)))
        position = .region(MKCoordinateRegion(center: center, span: span))
    }
}

/// The map itself, with the route drawn `head` segments of the way. `head` animates, so the line
/// grows from pin to pin instead of appearing whole (the mockup's `.rt` stroke drawing in).
private struct LogStopsRouteMap<PinView: View>: View, Animatable {
    var head: Double
    @Binding var position: MapCameraPosition
    let visible: [LogStopsMap.Pin]
    @ViewBuilder let pin: (LogStopsMap.Pin) -> PinView

    var animatableData: Double {
        get { head }
        set { head = newValue }
    }

    /// The route so far: whole segments, then part of the next one.
    private var route: [CLLocationCoordinate2D] {
        RouteTrim.points(visible.map { CirclePoint(x: $0.coordinate.longitude, y: $0.coordinate.latitude) }, head: head)
            .map { CLLocationCoordinate2D(latitude: $0.y, longitude: $0.x) }
    }

    var body: some View {
        let line = route
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            if line.count > 1 {
                MapPolyline(coordinates: line)
                    .stroke(LN.g1.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            ForEach(visible) { item in
                Annotation("", coordinate: item.coordinate) { pin(item) }
                    .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    }
}

/// A sheet's heading: a mono kicker and the italic title (`.sk`, `.sh2`).
struct LNSheetHeader: View {
    let kicker: String
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(kicker).lnMono(12).foregroundColor(LN.text2).padding(.horizontal, 6)
            Text(title).lnSerif(31).tracking(-0.62).foregroundColor(LN.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6).padding(.top, 2).padding(.bottom, 14)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// `.pcard`: a big place card, 78 pt, nothing to type.
struct LNPlaceCard: View {
    let name: String
    let meta: String
    let category: LoreCore.Category
    var image: UIImage? = nil
    var best = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                LNThumb(image: image, category: category, size: 62, corner: 19)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).lnSerif(21).foregroundColor(LN.text).lineLimit(2)
                    Text(meta).lnMono(11.5).foregroundColor(LN.text2).lineLimit(2)
                }
                Spacer(minLength: 4)
                if best {
                    Text(BestGuess.bestGuessTag).ln(10.5, .regular, .mono).foregroundColor(LN.ink)
                        .padding(.horizontal, 9).padding(.vertical, 3).frame(minHeight: 24)
                        .background(Capsule().fill(LN.gradient))
                }
            }
            .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 8)
            .frame(minHeight: 78)
            .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(LN.fill))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(best ? LN.g1 : .clear, lineWidth: 1.5))
            .shadow(color: best ? LN.g1.opacity(0.16) : .black.opacity(0.18), radius: best ? 11 : 7, y: best ? 8 : 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(LNPressStyle())
        .accessibilityLabel("\(name), \(meta)\(best ? ", best guess" : "")")
    }
}

/// `.tcard`: a small place card in a two-column grid (add a stop).
struct LNTileCard: View {
    let name: String
    let meta: String
    let category: LoreCore.Category
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the accessibility sizes the whole name shows: two places with the same first word
        // looked the same.
        let lines: Int? = typeSize.isAccessibilitySize ? nil : 1
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                LNSkyArt(seed: name, category: category)
                    .frame(maxWidth: .infinity).frame(height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.bottom, 7)
                Text(name).lnSerif(18).foregroundColor(LN.text).lineLimit(lines).padding(.horizontal, 5)
                    .multilineTextAlignment(.leading)
                Text(meta).lnMono(11).foregroundColor(LN.text2).lineLimit(lines).padding(.horizontal, 5)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 7).padding(.top, 7).padding(.bottom, 11)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(LN.fill))
            .contentShape(Rectangle())
        }
        .buttonStyle(LNPressStyle())
        .accessibilityLabel("\(name), \(meta)")
    }
}

/// "Where were you?": a best guess's place cards, the guess first. Picking one is the Check.
struct BestGuessSheet: View {
    let stop: StopDraft
    let onPick: (DraftPlaceCandidate?) -> Void
    let onSomewhereElse: () -> Void
    let onNotAStop: () -> Void

    private func meta(_ p: DraftPlaceCandidate) -> String {
        var parts = [p.category.label.lowercased()]
        if let lat = stop.latitude, let lon = stop.longitude {
            let m = Int(draftDistanceMeters(lat, lon, p.latitude, p.longitude).rounded())
            parts.append(m < 40 ? "next door" : "\(m) m")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let n = stop.photos.count + stop.photosInLibrary
                LNSheetHeader(kicker: NightRibbonText.clockLabelLower(stop.timeMinutes)
                              + (n > 0 ? " · \(n) photo\(n == 1 ? "" : "s")" : "") + (stop.area.map { " · \($0.lowercased())" } ?? ""),
                              title: BestGuess.sheetTitle)
                VStack(spacing: 8) {
                    LNPlaceCard(name: stop.name, meta: "\(stop.category.label.lowercased()) · from your photos",
                                category: stop.category, image: stop.photos.first, best: true) { onPick(nil) }
                    ForEach(Array(stop.guessAlternatives.prefix(2).enumerated()), id: \.offset) { _, p in
                        LNPlaceCard(name: p.name, meta: meta(p), category: p.category) { onPick(p) }
                    }
                }
                HStack(spacing: 8) {
                    Self.sheetButton(BestGuess.somewhereElse, icon: "magnifyingglass", action: onSomewhereElse)
                    Self.sheetButton(BestGuess.notAStop, icon: nil, action: onNotAStop)
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }

    static func sheetButton(_ title: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .semibold)) }
                Text(title).ln(14.5, .semibold)
            }
            .foregroundColor(LN.text)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Capsule().fill(LN.fill))
            .contentShape(Capsule())
        }
        .buttonStyle(LNPressStyle())
    }
}

/// "Anywhere else?": add a stop. Places near the first and the last stop as cards, and the search
/// (the only place in the flow with typing).
struct AddStopSheet: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var stops: [StopDraft]
    /// "Somewhere else" on a best guess, or "Change place": that stop gets the new place, and keeps
    /// its time and photos.
    var replacing: String? = nil
    /// "Anywhere in between?" on a suggested night: places near and between these two stops, at the
    /// middle of the gap.
    var between: NightGap? = nil
    let onDone: () -> Void
    @State private var middle: [DraftPlaceCandidate] = []
    @State private var before: [DraftPlaceCandidate] = []
    @State private var after: [DraftPlaceCandidate] = []

    private var ordered: [StopDraft] { stops.sorted { nightTimelineKey($0.timeMinutes) < nightTimelineKey($1.timeMinutes) } }

    /// The city of the stop being changed, or the night's.
    private var searchCity: PlaceSearchCity? {
        PlaceSearchCity.ofNight(stops.map(\.searchSpot), replacing: stops.first { $0.tmpId == replacing }?.searchSpot)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if replacing != nil {
                    LNSheetHeader(kicker: "change the place", title: BestGuess.sheetTitle)
                } else if between != nil {
                    LNSheetHeader(kicker: "add a stop · optional", title: ImportGapRow.title)
                } else {
                    LNSheetHeader(kicker: stops.isEmpty ? "add a stop" : "add a stop · optional",
                                  title: stops.isEmpty ? "Where did you go?" : "Anywhere else?")
                }
                StopSearchField(stops: $stops, city: searchCity, replacing: replacing, onAdded: onDone, wantsFocus: true)
                if let between {
                    if !middle.isEmpty {
                        group("between \(between.from.place.name.lowercased()) and \(between.to.place.name.lowercased()) · \(NightRibbonText.clockLabelLower(between.minutes))",
                              middle, at: between.minutes)
                    }
                } else if replacing == nil {
                    if let first = ordered.first, !before.isEmpty {
                        group("before \(first.name.lowercased()) · \(NightRibbonText.clockLabelLower(steppedTime(first.timeMinutes, by: -60)))",
                              before, at: steppedTime(first.timeMinutes, by: -60))
                    }
                    if let last = ordered.last, !after.isEmpty {
                        group("after \(last.name.lowercased()) · \(NightRibbonText.clockLabelLower(steppedTime(last.timeMinutes, by: 40)))",
                              after, at: steppedTime(last.timeMinutes, by: 40))
                    }
                }
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
        .task { await loadNearby() }
    }

    private func group(_ title: String, _ places: [DraftPlaceCandidate], at minutes: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).lnMono(11.5).foregroundColor(LN.text2).padding(.horizontal, 6).padding(.top, 14)
            // One per row at the accessibility sizes: half a phone can't hold a name that big.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 1 : 2),
                      spacing: 8) {
                ForEach(Array(places.enumerated()), id: \.offset) { _, p in
                    LNTileCard(name: p.name, meta: p.category.label.lowercased() + (p.area.map { " · \($0.lowercased())" } ?? ""),
                               category: p.category) { add(p, at: minutes) }
                }
            }
        }
    }

    private func add(_ p: DraftPlaceCandidate, at minutes: Int) {
        LNHaptics.selection()
        stops.append(StopDraft(tmpId: IDGen.next(), name: p.name, category: p.category, area: p.area,
                               pending: false, timeMinutes: minutes, latitude: p.latitude, longitude: p.longitude))
        onDone()
    }

    private func loadNearby() async {
        let names = Set(stops.map { $0.name.lowercased() })
        func places(latitude lat: Double, longitude lon: Double) async -> [DraftPlaceCandidate] {
            let found = StadiumGrounds.withoutStands(await nearbyPlaces(latitude: lat, longitude: lon, radius: 300),
                                                     latitude: lat, longitude: lon)
            return Array(found.filter { !names.contains($0.name.lowercased()) && $0.category != .other }.prefix(2))
        }
        func pick(_ s: StopDraft?) async -> [DraftPlaceCandidate] {
            guard let s, let lat = s.latitude, let lon = s.longitude else { return [] }
            return await places(latitude: lat, longitude: lon)
        }
        if let between {
            for spot in between.searchSpots {
                let more = await places(latitude: spot.latitude, longitude: spot.longitude)
                middle += more.filter { p in !middle.contains { $0.name == p.name } }
            }
            return
        }
        before = await pick(ordered.first)
        let a = await pick(ordered.last)
        after = a.filter { p in !before.contains { $0.name == p.name } }
    }
}

/// A sure stop's sheet: change its place, time or photos, or take it off (the old stop card).
struct StopEditSheet: View {
    @Binding var stops: [StopDraft]
    let tmpId: String
    /// True as a pick starts loading, false once it is done, each once.
    let onPhotosLoading: (Bool) -> Void
    /// Opens the search for another place in this sheet's stead.
    let onChangePlace: () -> Void
    /// Takes the stop off, with an Undo on the page behind. Nil only takes it out of `stops`.
    var onRemove: ((String) -> Void)? = nil
    let onDone: () -> Void

    static let changePlace = "Change place"

    private var one: Binding<[StopDraft]> {
        Binding(get: { stops.filter { $0.tmpId == tmpId } }, set: { new in
            guard let i = stops.firstIndex(where: { $0.tmpId == tmpId }) else { return }
            if let s = new.first { stops[i] = s; return }
            if let onRemove { onRemove(tmpId) } else { stops.remove(at: i) }
            onDone()
        })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // A way to close it besides the drag: at accessibility sizes the sheet opens large
                // and a swipe scrolls its content instead (seen in the SE3 ax-xl sim cell).
                HStack {
                    Spacer(minLength: 0)
                    Button(action: onDone) {
                        Text("Done").ln(15.5, .semibold).foregroundColor(LN.text)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // Not plain "Done": the photo picker over this sheet has its own Done.
                    .accessibilityLabel("Done with this stop")
                    .accessibilityIdentifier("stop.done")
                }
                LNSheetHeader(kicker: "change the place or the time", title: stops.first { $0.tmpId == tmpId }?.name ?? "")
                BestGuessSheet.sheetButton(Self.changePlace, icon: "magnifyingglass", action: onChangePlace)
                    .accessibilityHint("Keeps the time and photos")
                    .accessibilityIdentifier("stop.changePlace")
                    .padding(.bottom, 12)
                TimelineSection(stops: one, quiet: true, holdsLast: stops.lastStopId == tmpId,
                                otherTimes: stops.filter { $0.tmpId != tmpId && $0.hasTime }.map(\.timeMinutes))
            }
            .padding(.horizontal, LN.edge).padding(.top, 8).padding(.bottom, 20)
        }
        // Not `PhotosLoadingKey`: this sheet can be closed while photos still load, and then its
        // last word was "loading", which left Rank off for good.
        .environment(\.photosLoadingSink, onPhotosLoading)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }
}

// MARK: - Who was there: one tap each

// Launch 1.1: #366's own "Who was there?" (`WhoQuickView`) is replaced by #357's
// (`WhoSuggestionsView`, in AddFlow), which goes on to the end page below.

#if DEBUG
// MARK: - Screenshots: every step of the mockup, made-up data, no network

/// The mockup's night, step by step: WV Holiday Bar Crawl, Sat Dec 19, with Bar Pisellino at
/// 9:10 PM, Employees Only at 11:05 PM and Smalls (a best guess) at 1:20 AM. `-dark` in Dark mode.
struct LogNightShotScreen: View {
    /// `photos…` are the places from the day's photos: found, with one added already, none that day,
    /// and photos off.
    /// `drag` holds a dot on the ribbon mid-drag; `time` is a stop's sheet, and `time-drag` its time
    /// mid-drag.
    /// `left` is the last stop's sheet, with when the person left; `left-add` before it's known.
    /// `first` is an empty form with no night logged yet.
    /// `evening` is that same night at 11 PM (Tonight leads), `earlier` a date from the calendar with one
    /// of your own stops still on it.
    static let steps = ["sun", "stars", "first", "stops", "evening", "earlier", "drag", "time", "time-drag", "left", "left-add", "named", "guess", "add", "nophotos", "photos", "photos-added",
                        "photos-empty", "photos-off", "gut", "gut-guess",
                        "showdown", "faceoff", "faceoff-plain", "climb", "night", "reveal", "reveal-good", "reveal-meh", "reveal-reduce",
                        "end"]
    /// Dark (the mockup's default) for every step, and light for the four the mockup shows light,
    /// the photo places and a stop's time.
    static let screens: [String] = steps.map { "lognight-\($0)-dark" }
        + ["first", "stops", "drag", "time", "time-drag", "left", "left-add", "photos", "gut", "reveal", "end"].map { "lognight-\($0)" }

    let name: String
    @State private var person = ""
    @State private var tagged: [SBFriend] = []
    @State private var flow = LogNightShotScreen.flow(named: false)

    private var step: String {
        String(name.dropFirst("lognight-".count)).replacingOccurrences(of: "-dark", with: "")
    }

    var body: some View {
        ZStack {
            LN.bg.ignoresSafeArea()
            content
        }
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
        .onAppear {
            if step == "named" { flow.title = "WV Holiday Bar Crawl" }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case "sun", "stars":
            ZStack {
                LogNightView(flow: $flow, auth: AuthModel(), onClose: {}, animatesIn: false, clock: Self.clock)
                SunOpeningOverlay(stillAt: step == "sun" ? 0.5 : 1, onDone: {})
            }
        case "first":
            LogNightView(flow: .constant(Self.first), auth: Self.auth, onClose: {}, firstNight: true, animatesIn: false,
                         clock: { Self.at(23, 11) })
        case "stops", "named":
            LogNightView(flow: $flow, auth: Self.auth, onClose: {}, animatesIn: false, clock: Self.clock)
        case "evening":
            LogNightView(flow: $flow, auth: Self.auth, onClose: {}, animatesIn: false, clock: { Self.at(19, 23) })
        case "earlier":
            LogNightView(flow: .constant(Self.earlier), auth: Self.auth, onClose: {}, animatesIn: false, clock: Self.clock)
        case "drag":
            LogNightView(flow: $flow, auth: Self.auth, onClose: {}, animatesIn: false, clock: Self.clock)
                .environment(\.nightTrackHold, NightTrackHold(from: 0.88, to: 0.28))
        case "time":
            StopEditSheet(stops: $flow.stops, tmpId: "shot-eo", onPhotosLoading: { _ in }, onChangePlace: {}, onDone: {}).background(LN.card)
        case "time-drag":
            StopEditSheet(stops: $flow.stops, tmpId: "shot-eo", onPhotosLoading: { _ in }, onChangePlace: {}, onDone: {}).background(LN.card)
                .environment(\.nightTrackHold, NightTrackHold(from: 0.47, to: 0.7))
        case "left", "left-add":
            StopEditSheet(stops: step == "left" ? $flow.stops : .constant(Self.stops.map { var s = $0; s.leftMinutes = nil; return s }),
                          tmpId: "shot-sm", onPhotosLoading: { _ in }, onChangePlace: {}, onDone: {}).background(LN.card)
        case "guess":
            BestGuessSheet(stop: Self.stops[2], onPick: { _ in }, onSomewhereElse: {}, onNotAStop: {})
                .background(LN.card)
        case "add":
            AddStopSheet(stops: $flow.stops, onDone: {}).background(LN.card)
        case "nophotos":
            photosShot(FixtureNightDraftSources(photoAccess: .notAsked))
        case "photos":
            photosShot(Self.photoSources)
        case "photos-added":
            photosShot(Self.photoSources, stops: [Self.stops[0]])
        case "photos-empty":
            photosShot(FixtureNightDraftSources())
        case "photos-off":
            photosShot(FixtureNightDraftSources(photoAccess: .denied))
        case "gut", "gut-guess", "showdown", "faceoff", "faceoff-plain", "climb", "night":
            RankShot(step: step)
        case "reveal":
            RevealStepView(result: Self.result(.loved, position: 1), onDone: {}, offersShareLink: false,
                           doneTitle: RevealTier.next, animatesIn: false)
        case "reveal-good":
            RevealStepView(result: Self.result(.fine, position: 6), onDone: {}, offersShareLink: false,
                           doneTitle: RevealTier.next, animatesIn: false)
        case "reveal-meh":
            RevealStepView(result: Self.result(.meh, position: 11), onDone: {}, offersShareLink: false,
                           doneTitle: RevealTier.next, animatesIn: false)
        case "reveal-reduce":
            RevealStepView(result: Self.result(.loved, position: 1), onDone: {}, offersShareLink: false,
                           doneTitle: RevealTier.next, reduceMotionOverride: true)
        case "end":
            ShareEndView(data: RevealStepView.shareData(for: Self.result(.loved, position: 1), person: "Sam, Ava and Jake"),
                         headline: ShareEnding.headline(position: 1, total: 15, bucket: .loved,
                                                        passed: "Smalls until close", moment: LogEnd.nightsWith("Ava", 5)),
                         onClose: {}, onWho: {}, animatesIn: false)
                .padding(.horizontal, LN.edge).padding(.top, 6)
        default:
            EmptyView()
        }
    }

    /// Nothing logged yet, on a Wednesday: last Friday and last Saturday are there too.
    private static var first: FlowState {
        var f = FlowState()
        f.date = "2026-12-22"
        return f
    }

    /// Log a night on Sat, Dec 19, reading made-up photos.
    private func photosShot(_ sources: FixtureNightDraftSources, stops: [StopDraft] = []) -> some View {
        var f = FlowState()
        f.date = "2026-12-19"
        f.stops = stops
        return LogNightView(flow: .constant(f), auth: Self.auth, onClose: {}, photoSource: sources,
                            pastPlaces: Self.pastPlaces, animatesIn: false, clock: Self.clock)
    }

    /// The morning after: Dec 19 is last night.
    private static let clock: () -> Date = { at(20, 11) }

    private static func at(_ day: Int, _ hour: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)) ?? Date()
    }

    private static var earlier: FlowState {
        var f = FlowState()
        f.date = "2026-12-05"
        f.stops = [stops[1]]
        return f
    }

    // MARK: The made-up night

    /// One or two photos at each of the night's places: too few for the night to fill itself in
    /// (`NightDraftRules.minPhotosForPhotoStop`), so they're offered instead.
    private static let photoSources: FixtureNightDraftSources = {
        func taken(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
            Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
        }
        let when = [taken(19, 21, 10), taken(19, 23, 5), taken(20, 1, 20)]
        let keys = ["pisellino", "neon", "lucien"]
        var photos: [DraftPhoto] = []
        var images: [String: UIImage] = [:]
        for (i, stop) in stops.enumerated() {
            for n in 0..<(i == 1 ? 1 : 2) {
                let id = "shot-\(keys[i])-\(n)"
                photos.append(DraftPhoto(id: id, takenAt: when[i].addingTimeInterval(Double(n) * 60),
                                         latitude: stop.latitude, longitude: stop.longitude, accuracy: 8))
                images[id] = photo(keys[i])
            }
        }
        return FixtureNightDraftSources(photos: photos, places: stops.compactMap { stop in
            guard let lat = stop.latitude, let lon = stop.longitude else { return nil }
            return DraftPlaceCandidate(name: stop.name, category: stop.category, latitude: lat, longitude: lon, area: stop.area)
        }, images: images)
    }()

    private static let auth: AuthModel = {
        let a = AuthModel()
        a.currentUsername = "noah"
        return a
    }()

    private static func photo(_ key: String) -> UIImage? {
        ProfileShots.photos[key].flatMap(URL.init(string:)).flatMap { UIImage(contentsOfFile: $0.path) }
    }

    static let stops: [StopDraft] = {
        var smalls = StopDraft(tmpId: "shot-sm", name: "Smalls", category: .club, subtype: "Jazz club", area: "West Village",
                               timeMinutes: 80, leftMinutes: 165, latitude: 40.7344, longitude: -74.0027,
                               photos: [photo("lucien")].compactMap { $0 }, photosInLibrary: 4)
        smalls.bestGuess = true
        smalls.guessAlternatives = [
            DraftPlaceCandidate(name: "Mezzrow", category: .club, latitude: 40.73445, longitude: -74.00265, area: "West Village"),
            DraftPlaceCandidate(name: "Village Vanguard", category: .club, latitude: 40.7360, longitude: -74.0017, area: "West Village"),
        ]
        return [
            StopDraft(tmpId: "shot-pis", name: "Bar Pisellino", category: .drinks, subtype: "Wine bar", area: "West Village",
                      timeMinutes: 21 * 60 + 10, latitude: 40.7330, longitude: -74.0033,
                      photos: [photo("pisellino")].compactMap { $0 }, photosInLibrary: 2),
            StopDraft(tmpId: "shot-eo", name: "Employees Only", category: .drinks, subtype: "Cocktail bar", area: "West Village",
                      timeMinutes: 23 * 60 + 5, latitude: 40.7335, longitude: -74.0061,
                      photos: [photo("neon")].compactMap { $0 }, photosInLibrary: 5),
            smalls,
        ]
    }()

    static func flow(named: Bool) -> FlowState {
        var f = FlowState()
        f.date = "2026-12-19"
        f.stops = stops
        if named { f.title = "WV Holiday Bar Crawl" }
        return f
    }

    static let pastPlaces: [LogPastPlace] = [
        LogPastPlace(name: "Bar Pisellino", category: .drinks, area: "West Village", latitude: nil, longitude: nil,
                     meta: "wine bar · you were here Dec 5"),
        LogPastPlace(name: "Employees Only", category: .drinks, area: "West Village", latitude: nil, longitude: nil,
                     meta: "cocktail bar · 3 nights"),
        LogPastPlace(name: "Smalls", category: .club, area: "West Village", latitude: nil, longitude: nil,
                     meta: "jazz club · 2 nights"),
        LogPastPlace(name: "Via Carota", category: .dinner, area: "West Village", latitude: nil, longitude: nil,
                     meta: "dinner · 2 nights"),
    ]

    /// A history to rank against: drinks and club spots, and a few nights.
    private static var db: AppDatabase {
        var db = AppDatabase()
        func spot(_ id: String, _ name: String, _ c: LoreCore.Category, _ b: Bucket, _ night: String) {
            db.items[id] = Venue(id: id, name: name, category: c, eveningId: night, bucket: b, area: "West Village")
            db.catRanks[c, default: []].append(id)
        }
        for (i, n) in ["Summer Friday at Westlight", "Dante's birthday", "Rooftop Fridays"].enumerated() {
            db.evenings["shot-n\(i)"] = Evening(id: "shot-n\(i)", title: n, person: "", date: "2026-11-2\(i)", stopIds: [])
            db.eveningRank.append("shot-n\(i)")
            db.eveningBucket["shot-n\(i)"] = i == 2 ? .fine : .loved
        }
        spot("shot-attaboy", "Attaboy", .drinks, .loved, "shot-n0")
        spot("shot-lb", "Little Branch", .drinks, .loved, "shot-n1")
        spot("shot-bem", "Bemelmans Bar", .drinks, .fine, "shot-n2")
        spot("shot-vg", "Village Vanguard", .club, .loved, "shot-n1")
        for id in db.items.keys.sorted() {
            guard let night = db.items[id]?.eveningId else { continue }
            db.evenings[night]?.stopIds.append(id)
        }
        return db
    }

    /// A rank step with its own session, made once.
    struct RankShot: View {
        let step: String
        @StateObject private var session: RankSession

        init(step: String) {
            self.step = step
            _session = StateObject(wrappedValue: LogNightShotScreen.session(step))
        }

        var body: some View {
            RankFunFlowView(session: session, onClose: {}, loadsPhotos: false,
                            guesses: step == "gut-guess"
                                ? [LogNightShotScreen.smallsId(session): LogNightShotScreen.stops[2].guessAlternatives] : [:])
        }
    }

    static func session(_ step: String) -> RankSession {
        var f = flow(named: true)
        if step != "gut-guess" { f.stops[2].bestGuess = false }
        if step == "faceoff-plain" {
            for i in f.stops.indices { f.stops[i].photos = [] }
        }
        let s = RankSession(flow: f, db: db)
        switch step {
        case "gut-guess":
            s.logGut(.loved); s.logGut(.loved)
        case "showdown":
            s.logGut(.loved); s.logGut(.loved); s.logGut(.loved)
        case "faceoff", "faceoff-plain":
            s.logGut(.loved); s.logGut(.loved); s.logGut(.loved)
            s.answerCompare(newIsBetter: true)
            s.climbs = []
        case "climb":
            // The first stop to land, with the ones it beat under it.
            answer(s) { !s.climbs.isEmpty }
        case "night":
            answer(s) {
                if case .night? = s.ranker?.step { return true }
                return false
            }
            s.climbs = []
        default:
            break
        }
        return s
    }

    /// Loved it, and better every time, until `done`.
    private static func answer(_ s: RankSession, _ done: () -> Bool) {
        // Every answer moves on a step, so this ends well before 40.
        for _ in 0..<40 {
            guard !done(), let step = s.ranker?.step else { return }
            switch step {
            case .gut, .nightGut: s.logGut(.loved)
            case .showdown, .compare, .night: s.answerCompare(newIsBetter: true)
            case .done: return
            }
        }
    }

    static func smallsId(_ s: RankSession) -> String {
        s.work.items.values.first { $0.name == "Smalls" && $0.eveningId == s.eveningId }?.id ?? ""
    }

    static func result(_ bucket: Bucket, position: Int) -> RevealResult {
        let infos = stops.map {
            RevealStopInfo(name: $0.name, category: $0.category, subtype: $0.subtype, score: 9, highlight: false,
                           bucket: .loved, timeMinutes: $0.timeMinutes)
        }
        let score: Double = bucket == .loved ? 9.1 : (bucket == .fine ? 7.4 : 3.1)
        var r = RevealResult(nightScore: score, position: position, total: 15, aggregate: score, stops: infos,
                             person: "", title: "WV Holiday Bar Crawl", bucket: bucket,
                             showNightScore: true, showStopScores: true, date: "2026-12-19")
        r.stopCount = 3
        r.streakWeeks = 3
        r.photos = [photo("neon"), photo("pisellino")].compactMap { $0 }.enumerated().map { RevealPhoto(image: $1, stop: $0 == 0 ? 1 : 0) }
        func placed(_ id: String, _ name: String, _ c: LoreCore.Category, _ i: Int, _ total: Int, _ b: Bucket) -> RevealSpot {
            RevealSpot(id: id, name: name, category: c,
                       placement: SpotPlacement(stopId: id, category: c, bucket: b, index: i, total: total,
                                                estimated: false, faceOffs: 1, firstInList: false))
        }
        r.spots = bucket == .meh
            ? [placed("eo", "Employees Only", .drinks, 6, 11, .fine), placed("pis", "Bar Pisellino", .drinks, 8, 11, .meh),
               placed("sm", "Smalls", .club, 4, 6, .meh)]
            : [placed("eo", "Employees Only", .drinks, 1, 11, .loved), placed("sm", "Smalls", .club, 2, 6, .loved),
               placed("pis", "Bar Pisellino", .drinks, bucket == .fine ? 5 : 3, 11, bucket == .fine ? .fine : .loved)]
        r.spotImages = ["eo": photo("neon"), "pis": photo("pisellino"), "sm": photo("lucien")].compactMapValues { $0 }
        return r
    }

}
#endif
