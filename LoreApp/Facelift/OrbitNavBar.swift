import SwiftUI
import LoreCore

// The bottom nav, "Orbit" (nav round 2, Dec 19 pick): the tabs are planets on one dashed arc,
// the tab you're on fills in and gets a small moon that slowly goes around it, and Log a night
// is a glowing pastel sun in the middle that sends out two soft rings when tapped, while its plus
// flips over once like a coin (`OrbitFlippingPlus`). Sizes and
// places come from LoreCore's `OrbitNav`, where they are tested.
//
// Accessibility: every planet and the sun are at least 44 pt; the labels grow with Dynamic Type
// up to XXL and past that a long press shows the large content viewer (as iOS's own tab bar
// does); Reduce Motion holds the moon still and drops the rings and presses; Reduce
// Transparency makes the fade behind the nav solid; colors follow light and dark.

/// The colors the nav draws with (FaceliftPalette's nav values).
enum OrbitColors {
    static let bar = orbitAdaptive(FaceliftPalette.navBar)
    static let on = orbitAdaptive(FaceliftPalette.navOn)
    static let off = orbitAdaptive(FaceliftPalette.navOff)
    static let barLine = orbitAdaptive(FaceliftPalette.navBarLine)
    static let shadow = orbitAdaptive(FaceliftPalette.navShadow)
    static let arc = orbitAdaptive(FaceliftPalette.line)
    /// The pink the rings and the moon's glow are drawn in (the gradient's first stop).
    static let glow = Color(red: 0xF9 / 255, green: 0xA8 / 255, blue: 0xC9 / 255)
}

struct OrbitNavBar: View {
    let planets: [OrbitPlanet]
    /// The planet that's filled in, by index into `planets`.
    let selected: Int?
    /// Your initial on Profile's planet ("" shows a person symbol).
    var initial: String = ""
    /// The page under the nav, which the fade runs into.
    var page: Color = Theme.background
    let onTab: (MainTab) -> Void
    let onSun: () -> Void
    /// Folded while the page scrolls down (`OrbitCollapse`): the sun and the tab you're on, small.
    var collapsed: Bool = false
    /// The folded planet was tapped (or activated with VoiceOver): open the nav.
    var onExpand: () -> Void = {}

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Bumped by each tap, to replay that planet's press or the sun's rings.
    @State private var pressed: [MainTab: Int] = [:]
    @State private var sunTaps = 0
    /// A finger is on the sun: it has already dipped and tapped back, before the finger lifts.
    @State private var sunHeld = false
    /// The planet a finger is on: it has already dipped and ticked, before the finger lifts.
    @State private var heldTab: MainTab?
    /// The bottom safe area under the nav (34 on a phone with a home indicator, 0 with a Home button).
    @State private var bottomInset = CGFloat(OrbitNav.referenceBottomInset)

    /// Folded: only when a planet is filled in, so there's always a control that opens it.
    private var folded: Bool {
        OrbitCollapse.isFolded(collapsed: collapsed, selected: selected, count: planets.count)
    }

    private var scrimAlpha: Double { folded ? 0.35 : 1 }

    var body: some View {
        GeometryReader { geo in
            Group {
                if reduceMotion {
                    // Reduce Motion: nothing flies; the open and folded navs cross-fade.
                    ZStack(alignment: .topLeading) {
                        layer(width: Double(geo.size.width), folded: false, shown: !folded)
                        layer(width: Double(geo.size.width), folded: true, shown: folded)
                    }
                } else {
                    layer(width: Double(geo.size.width), folded: folded, shown: true)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .frame(height: CGFloat(OrbitNav.heightAboveSafeArea))
        // The bottom safe area, read from a view that runs down into it (a view inside the safe
        // area reads 0).
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { bottomInset = g.safeAreaInsets.bottom }
                    .onChange(of: g.safeAreaInsets.bottom) { _, inset in bottomInset = inset }
            }
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        // On a phone with a Home button, room under the sun.
        .padding(.bottom, CGFloat(OrbitNav.extraBottomPadding(bottomInset: Double(bottomInset))))
        .background(alignment: .top) {
            // Folded, the page shows through: only a light fade stays under the sun.
            scrim.opacity(scrimAlpha).ignoresSafeArea(edges: .bottom)
        }
        .accessibilityElement(children: .contain)
    }

    /// The nav, open or folded (`OrbitCollapse` places everything). `shown` false: the layer
    /// Reduce Motion fades out, invisible, untappable and silent to VoiceOver.
    private func layer(width: Double, folded: Bool, shown: Bool) -> some View {
        let labelTop: Double = OrbitNav.labelTop(count: planets.count, width: width)
        let visible: Set<Int> = Set(OrbitCollapse.shownPlanets(count: planets.count, selected: selected, collapsed: folded))
        let arcAlpha: Double = folded ? 0 : 1
        let layerAlpha: Double = shown ? 1 : 0
        return ZStack(alignment: .topLeading) {
            OrbitArc(width: width)
                .stroke(OrbitColors.arc, style: StrokeStyle(lineWidth: OrbitNav.arcLineWidth, lineCap: .round,
                                                            dash: OrbitNav.arcDash.map { CGFloat($0) }))
                .opacity(arcAlpha)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            ForEach(planets.indices, id: \.self) { (i: Int) in
                planetSlot(i, planets[i], width: width, labelTop: labelTop, folded: folded,
                           isShown: visible.contains(i), layerShown: shown)
            }
            sunSlot(width: width, folded: folded, layerShown: shown)
        }
        .opacity(layerAlpha)
    }

    /// One planet in a layer: on the arc, or folded beside the sun or into it.
    private func planetSlot(_ i: Int, _ planet: OrbitPlanet, width: Double, labelTop: Double, folded: Bool,
                            isShown: Bool, layerShown: Bool) -> some View {
        let center: OrbitPoint = OrbitCollapse.planetCenter(index: i, count: planets.count, selected: selected,
                                                            width: width, collapsed: folded)
        let scale: CGFloat = isShown ? 1 : 0.2
        let alpha: Double = isShown ? 1 : 0
        let priority: Double = Double(planets.count + 1 - sortRank(i))
        let button: AnyView = AnyView(planetButton(planet, isOn: i == selected, center: center, labelTop: labelTop,
                                                   folded: folded))
        return button
            .scaleEffect(scale)
            .opacity(alpha)
            .allowsHitTesting(isShown && layerShown)
            .accessibilityHidden(!isShown || !layerShown)
            // VoiceOver reads left to right with the sun in its place, not by height.
            .accessibilitySortPriority(priority)
    }

    /// The sun in a layer: in the middle, a little smaller and lower folded.
    private func sunSlot(width: Double, folded: Bool, layerShown: Bool) -> some View {
        let center: OrbitPoint = OrbitCollapse.sunCenter(width: width, collapsed: folded)
        let priority: Double = Double(planets.count + 1 - (planets.count + 1) / 2)
        let button: AnyView = AnyView(sunButton(center: center, folded: folded))
        return button
            .allowsHitTesting(layerShown)
            .accessibilityHidden(!layerShown)
            .accessibilitySortPriority(priority)
    }

    /// The sun sits after the left half in VoiceOver's order.
    private func sortRank(_ index: Int) -> Int {
        let left = (planets.count + 1) / 2
        return index < left ? index : index + 1
    }

    // MARK: Pieces

    /// The fade from the page into the nav, running down through the home indicator area.
    private var scrim: some View {
        let stops = OrbitNav.scrimStops(reduceTransparency: reduceTransparency)
        return LinearGradient(stops: stops.map { Gradient.Stop(color: page.opacity($0.opacity), location: $0.location) },
                              startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func planetButton(_ planet: OrbitPlanet, isOn: Bool, center: OrbitPoint, labelTop: Double,
                              folded: Bool = false) -> some View {
        let top: Double = center.y - OrbitNav.planetButtonTopAboveCenter
        let planetTop: Double = OrbitNav.planetButtonTopAboveCenter - OrbitNav.planetDiameter / 2
        // Folded, the tab you're on is the control that opens every tab again.
        let opens: Bool = folded && isOn
        let labelAlpha: Double = folded ? 0 : 1
        let voiceLabel: String = opens ? OrbitCollapse.collapsedAccessibilityLabel(current: planet.accessibilityLabel)
                                       : planet.accessibilityLabel
        let hint: String = opens ? "Opens the tabs" : ""
        let press = OrbitSunPressStyle(onPress: { down in planetPressed(planet.tab, opens: opens, down: down) })
        let traits: AccessibilityTraits = isOn && !opens ? .isSelected : []
        return Button {
            if opens {
                onExpand()
                return
            }
            // The finger landing played both; VoiceOver and Switch Control never press.
            if heldTab != planet.tab {
                FaceliftHaptics.play(.tab)
                pressed[planet.tab, default: 0] += 1
            }
            onTab(planet.tab)
        } label: {
            // One column: the planet, then the label on the shared line. The whole column is the
            // tap area (66 wide, from just above the planet to under the label).
            VStack(spacing: 0) {
                OrbitPlanetBody(planet: planet, isOn: isOn, initial: initial,
                                presses: pressed[planet.tab] ?? 0, held: heldTab == planet.tab)
                    .padding(.top, CGFloat(planetTop))
                OrbitLabel(text: planet.label, isOn: isOn)
                    .padding(.top, CGFloat(labelTop - top - planetTop - OrbitNav.planetDiameter))
                    .padding(.bottom, 4)
                    .opacity(labelAlpha)
            }
            .frame(width: CGFloat(OrbitNav.planetButtonWidth))
            .contentShape(Rectangle())
        }
        .buttonStyle(press)
        .offset(x: CGFloat(center.x - OrbitNav.planetButtonWidth / 2), y: CGFloat(top))
        .accessibilityLabel(Text(voiceLabel))
        .accessibilityHint(Text(hint))
        .accessibilityAddTraits(traits)
        .accessibilityIdentifier(planet.identifier)
        .accessibilityShowsLargeContentViewer {
            Image(systemName: planet.symbol ?? "person")
            Text(planet.accessibilityLabel)
        }
    }

    private func sunButton(center: OrbitPoint, folded: Bool = false) -> some View {
        let sunScale: CGFloat = folded ? CGFloat(OrbitCollapse.collapsedSunScale) : 1
        return Button {
            // The finger landing played it; VoiceOver and Switch Control never press, so they get it here.
            if !sunHeld { FaceliftHaptics.play(.logTap) }
            sunTaps += 1
            onSun()
        } label: {
            OrbitSun(taps: sunTaps, held: sunHeld)
                .scaleEffect(sunScale)
        }
        .buttonStyle(OrbitSunPressStyle(onPress: sunPressed))
        .offset(x: CGFloat(center.x - OrbitNav.sunDiameter / 2), y: CGFloat(center.y - OrbitNav.sunDiameter / 2))
        .accessibilityLabel(Text(OrbitNavBar.sunLabel))
        .accessibilityIdentifier(OrbitNavBar.sunIdentifier)
        .accessibilityShowsLargeContentViewer {
            Image(systemName: "plus")
            Text(OrbitNavBar.sunLabel)
        }
    }

    /// A planet answers as the finger lands too. Folded, it only dips: the nav opening has its own tap.
    private func planetPressed(_ tab: MainTab, opens: Bool, down: Bool) {
        if down {
            if !opens { FaceliftHaptics.play(.tab) }
            heldTab = tab
        } else {
            // After the tap's own action, which reads `heldTab`.
            DispatchQueue.main.async {
                if heldTab == tab { heldTab = nil }
            }
        }
    }

    /// The sun answers the moment a finger lands on it, not when it lifts (that felt late).
    private func sunPressed(_ down: Bool) {
        if down {
            FaceliftHaptics.play(.logTap)
            sunHeld = true
        } else {
            // After the tap's own action, which reads `sunHeld`, whichever comes first.
            DispatchQueue.main.async { sunHeld = false }
        }
    }

    /// What VoiceOver says for the sun, and the UI tests' identifier (the same as the old +).
    static let sunLabel = "Log a night"
    static let sunIdentifier = "tab.add"
}

/// The dashed half-ellipse the planets ride on.
struct OrbitArc: Shape {
    let width: Double
    func path(in rect: CGRect) -> Path {
        let rx = OrbitNav.arcRadiusX(width: width)
        let c = CGPoint(x: width / 2, y: OrbitNav.arcCenterY)
        var p = Path()
        let steps = 96
        for i in 0...steps {
            let t = Double.pi + Double.pi * Double(i) / Double(steps)
            let pt = CGPoint(x: c.x + CGFloat(rx * cos(t)), y: c.y + CGFloat(OrbitNav.arcRadiusY * sin(t)))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

/// A planet: off, a soft disc in the bar color; on, filled in, with the moon.
struct OrbitPlanetBody: View {
    let planet: OrbitPlanet
    let isOn: Bool
    let initial: String
    /// Taps with no finger (VoiceOver) so far; each one plays the press.
    let presses: Int
    /// A finger is on it: it stays dipped until the finger lifts.
    var held = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dip = false
    /// Your letter is in the name font you picked, as on your profile.
    @AppStorage(NameFontPicker.storageKey) private var nameFontRaw = NameFontChoice.standard.rawValue

    var body: some View {
        let d = CGFloat(OrbitNav.planetDiameter)
        ZStack {
            Circle()
                .fill(isOn ? OrbitColors.on : OrbitColors.bar)
                .overlay {
                    if !isOn { Circle().strokeBorder(OrbitColors.barLine, lineWidth: 1) }
                }
                .shadow(color: isOn ? .clear : OrbitColors.shadow, radius: 6, y: 4)
            glyph
                .foregroundStyle(isOn ? Facelift.Colors.background : OrbitColors.off)
            if planet.hasDot {
                Circle().fill(OrbitColors.glow)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Facelift.Colors.background, lineWidth: 2))
                    .offset(x: d / 2 - 4.5, y: -d / 2 + 4.5)
            }
            if isOn { OrbitMoon() }
        }
        .frame(width: d, height: d)
        .scaleEffect(dip ? CGFloat(OrbitNav.planetPressScale(reduceMotion: reduceMotion)) : 1)
        // Reduce Motion dims instead of moving.
        .opacity(held && reduceMotion ? 0.7 : 1)
        // `transition: background .25s, color .25s` (CSS `ease`).
        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.25), value: isOn)
        .onChange(of: presses) { _, _ in
            guard !reduceMotion else { return }
            // `pop2` .45s var(--spr): to 0.84 at 35%, then back.
            withAnimation(OrbitMotion.spring(0.45 * 0.35)) { dip = true }
            withAnimation(OrbitMotion.spring(0.45 * 0.65).delay(0.45 * 0.35)) { dip = false }
        }
        .onChange(of: held) { _, down in
            guard !reduceMotion else { return }
            withAnimation(OrbitMotion.spring(down ? 0.1 : 0.3)) { dip = down }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        if let icon = OrbitIcon(tab: planet.tab) {
            // The mockup's own icon (`ic(name, 21, 1.9)`), not an SF Symbol.
            OrbitIconView(icon: icon, size: 21, lineWidth: 1.9)
        } else if initial.isEmpty {
            Image(systemName: "person").font(.system(size: 19, weight: .medium))
        } else {
            Text(initial)
                .font(Facelift.Fonts.name(NameFontChoice.decode(nameFontRaw), size: 21, relativeTo: .title3))
                // The bar's icons don't grow with the text either.
                .dynamicTypeSize(.large)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

/// The moon going around the tab you're on: one turn every 14 s, still with Reduce Motion. It rests
/// where it is while something covers the tabs, and goes on from there.
struct OrbitMoon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.orbitCovered) private var covered
    @State private var began = Date()
    @State private var restedAt: Date?

    private var still: Bool { !OrbitNav.moonMoves(reduceMotion: reduceMotion) || MotionEnv.still }

    var body: some View {
        ZStack {
            if still {
                OrbitMoonDot(angle: OrbitNav.moonStartAngle).transition(.identity)
            } else if let restedAt {
                OrbitMoonDot(angle: angle(at: restedAt)).transition(.identity)
            } else {
                OrbitTurningMoon(from: angle(at: Date())).transition(.identity)
            }
        }
        .onChange(of: covered, initial: true) { _, covered in
            if covered {
                restedAt = restedAt ?? Date()
            } else if let rested = restedAt {
                began += Date().timeIntervalSince(rested)
                restedAt = nil
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func angle(at time: Date) -> Double {
        OrbitNav.moonAngle(elapsed: time.timeIntervalSince(began), reduceMotion: false)
    }
}

/// One rotation that repeats, so nothing is worked out again for each frame.
private struct OrbitTurningMoon: View {
    @State private var angle: Double

    init(from angle: Double) { _angle = State(initialValue: angle) }

    var body: some View {
        OrbitMoonDot(angle: angle)
            // Only the moon: the bar folding under it keeps its own motion.
            .animation(.linear(duration: OrbitNav.moonPeriod).repeatForever(autoreverses: false), value: angle)
            .geometryGroup()
            .onAppear { angle += 360 }
    }
}

private struct OrbitMoonDot: View {
    let angle: Double

    var body: some View {
        Circle()
            .fill(Facelift.Gradients.pastel)
            .frame(width: CGFloat(OrbitNav.moonDiameter), height: CGFloat(OrbitNav.moonDiameter))
            .shadow(color: OrbitColors.glow.opacity(0.7), radius: 4)
            // Its colors stay upright on the way round.
            .rotationEffect(.degrees(-angle))
            .offset(x: CGFloat(OrbitNav.moonOrbitRadius))
            .rotationEffect(.degrees(angle))
    }
}

/// The word under a planet: DM Mono Medium capitals, tracked.
struct OrbitLabel: View {
    let text: String
    let isOn: Bool

    var body: some View {
        Text(text)
            .font(Facelift.Fonts.mono(CGFloat(OrbitNav.labelSize), relativeTo: .caption2, medium: true))
            .tracking(CGFloat(OrbitNav.labelSize * OrbitNav.labelTracking))
            .textCase(.uppercase)
            .foregroundStyle(isOn ? OrbitColors.on : OrbitColors.off)
            .lineLimit(1)
            .fixedSize()
            // Past XXL the labels would run into each other; the large content viewer takes over.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityHidden(true)
    }
}

/// The sun's plus (the mockup's `ic("plus", 30, 2.7)`), which turns over once like a coin on each
/// tap (`OrbitNav.plusFlip`). Only the plus turns: it's the one small layer SwiftUI has to spin,
/// and the sun and its rings are left alone. With Reduce Motion it stays still.
struct OrbitFlippingPlus: View {
    /// Taps so far; each one flips it.
    let taps: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.orbitStillFlip) private var stillFlip
    @State private var turn: Double = 0

    var body: some View {
        OrbitIconView(icon: .plus, size: 30, lineWidth: 2.7)
            .foregroundStyle(Facelift.Colors.ink)
            .rotation3DEffect(.degrees(stillFlip ?? turn), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .onChange(of: taps) { _, _ in
                guard let flip = OrbitNav.plusFlip(reduceMotion: reduceMotion) else { return }
                withAnimation(.spring(response: flip.response, dampingFraction: flip.damping)) { turn += flip.degrees }
            }
    }
}

private struct OrbitCoveredKey: EnvironmentKey {
    static let defaultValue = false
}

private struct OrbitStillFlipKey: EnvironmentKey {
    static let defaultValue: Double? = nil
}

extension EnvironmentValues {
    /// Something full screen is over the nav: its moon rests.
    var orbitCovered: Bool {
        get { self[OrbitCoveredKey.self] }
        set { self[OrbitCoveredKey.self] = newValue }
    }

    /// Screenshots: the plus held part way through its flip, in degrees.
    var orbitStillFlip: Double? {
        get { self[OrbitStillFlipKey.self] }
        set { self[OrbitStillFlipKey.self] = newValue }
    }
}

/// Tells the nav when a finger lands on the sun or a planet and when it leaves.
private struct OrbitSunPressStyle: ButtonStyle {
    let onPress: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, down in onPress(down) }
    }
}

/// Log a night: the glowing pastel sun, with its rings.
struct OrbitSun: View {
    /// Taps so far; each one sends out the rings and flips the plus.
    let taps: Int
    /// A finger is on it: it stays dipped until the finger lifts.
    var held = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    /// Champagne and gold on December 31 and January 1 (`NewYearsLook`).
    @Environment(\.newYears) private var newYears
    @State private var flare = false
    @State private var bright = false
    @State private var bursts: [Int] = []

    var body: some View {
        let d = CGFloat(OrbitNav.sunDiameter)
        let glow: Color = newYears == nil ? OrbitColors.glow : NewYearsStyle.sunGlow
        let fill: LinearGradient = newYears == nil ? Facelift.Gradients.pastel : NewYearsStyle.sun
        ZStack {
            ForEach(bursts, id: \.self) { _ in
                ZStack {
                    ForEach(Array(OrbitNav.sunRings(reduceMotion: reduceMotion).enumerated()), id: \.offset) { _, ring in
                        OrbitRingView(ring: ring, diameter: d, color: glow)
                    }
                }
            }
            // The sun scales as one, halo and glow included, as the CSS element does.
            ZStack {
                // `box-shadow: 0 0 0 9px` (the halo) and `0 0 46px` (dark) or `0 10px 30px`
                // (light): the halo ring, then the glow, both from the 74 pt circle.
                Circle()
                    .fill(glow.opacity(colorScheme == .dark ? 0.12 : 0.18))
                    .frame(width: d + 2 * CGFloat(OrbitNav.sunHalo), height: d + 2 * CGFloat(OrbitNav.sunHalo))
                Circle()
                    .fill(glow)
                    .frame(width: d, height: d)
                    .shadow(color: glow.opacity(colorScheme == .dark ? 0.42 : 0.45),
                            radius: colorScheme == .dark ? 23 : 15, y: colorScheme == .dark ? 0 : 10)
                Circle()
                    .fill(fill)
                    // `.grain`: the overlay noise at 0.7.
                    .faceliftGrain()
                    .clipShape(Circle())
                    .overlay { OrbitFlippingPlus(taps: taps) }
                    .brightness(bright ? 0.08 : 0)
                    .frame(width: d, height: d)
            }
            .scaleEffect(flare ? CGFloat(OrbitNav.sunPressScale(reduceMotion: reduceMotion)) : 1)
        }
        .frame(width: d, height: d)
        .contentShape(Circle())
        .onChange(of: taps) { _, n in
            if reduceMotion {
                // No motion: the sun only brightens for a moment.
                withAnimation(.easeOut(duration: 0.12)) { bright = true }
                withAnimation(.easeIn(duration: 0.3).delay(0.12)) { bright = false }
                return
            }
            // `flare`: to 0.88, then back. A finger already dipped it (`held`), and lifting brings
            // it back; with none (VoiceOver) the tap plays both halves.
            if !held {
                withAnimation(OrbitMotion.spring(0.1)) { flare = true }
                withAnimation(OrbitMotion.spring(0.3).delay(0.1)) { flare = false }
            }
            if !OrbitNav.sunRings(reduceMotion: reduceMotion).isEmpty {
                bursts.append(n)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { bursts.removeAll { $0 == n } }
            }
        }
        .onChange(of: held) { _, down in
            guard !reduceMotion else { return }
            withAnimation(OrbitMotion.spring(down ? 0.1 : 0.3)) { flare = down }
        }
        .accessibilityHidden(true)
    }
}

/// The mockup's `--spr` curve, cubic-bezier(.3, 1.3, .5, 1): a small overshoot. CSS applies a
/// keyframe animation's curve to each keyframe step, so each step uses it.
enum OrbitMotion {
    static func spring(_ duration: Double) -> Animation { .timingCurve(0.3, 1.3, 0.5, 1, duration: duration) }
}

/// The mockup's line icons (`ic()` in template.html), on its 24-unit grid.
enum OrbitIcon {
    case feed, map, lists, bell, plus

    init?(tab: MainTab) {
        switch tab {
        case .feed: self = .feed
        case .explore: self = .map
        case .lists: self = .lists
        case .activity: self = .bell
        case .profile: return nil
        }
    }

    /// Points along an arc around `c`, from `a0` to `a1` degrees (y down), for the SVG arcs.
    private static func arc(_ p: inout Path, _ c: CGPoint, _ r: CGFloat, _ a0: Double, _ a1: Double) {
        let steps = 24
        for i in 1...steps {
            let a = (a0 + (a1 - a0) * Double(i) / Double(steps)) * .pi / 180
            p.addLine(to: CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a))))
        }
    }

    /// The path on the 24-unit grid.
    var path: Path {
        var p = Path()
        switch self {
        case .feed:
            // <rect x="4" y="3.5" width="16" height="11" rx="3"/><path d="M5 18.5h14M7 21h10"/>
            p.addRoundedRect(in: CGRect(x: 4, y: 3.5, width: 16, height: 11), cornerSize: CGSize(width: 3, height: 3))
            p.move(to: CGPoint(x: 5, y: 18.5)); p.addLine(to: CGPoint(x: 19, y: 18.5))
            p.move(to: CGPoint(x: 7, y: 21)); p.addLine(to: CGPoint(x: 17, y: 21))
        case .map:
            // M9 4.5L3.5 6.5v13L9 17.5l6 2 5.5-2v-13L15 6.5z  M9 4.5v13  M15 6.5v13
            p.move(to: CGPoint(x: 9, y: 4.5))
            for pt in [(3.5, 6.5), (3.5, 19.5), (9, 17.5), (15, 19.5), (20.5, 17.5), (20.5, 4.5), (15, 6.5)] {
                p.addLine(to: CGPoint(x: pt.0, y: pt.1))
            }
            p.closeSubpath()
            p.move(to: CGPoint(x: 9, y: 4.5)); p.addLine(to: CGPoint(x: 9, y: 17.5))
            p.move(to: CGPoint(x: 15, y: 6.5)); p.addLine(to: CGPoint(x: 15, y: 19.5))
        case .lists:
            // M7 3.5h10a1.5 1.5 0 011.5 1.5v15.5L12 16.5l-6.5 4V5A1.5 1.5 0 017 3.5z
            p.move(to: CGPoint(x: 7, y: 3.5))
            p.addLine(to: CGPoint(x: 17, y: 3.5))
            Self.arc(&p, CGPoint(x: 17, y: 5), 1.5, -90, 0)
            p.addLine(to: CGPoint(x: 18.5, y: 20.5))
            p.addLine(to: CGPoint(x: 12, y: 16.5))
            p.addLine(to: CGPoint(x: 5.5, y: 20.5))
            p.addLine(to: CGPoint(x: 5.5, y: 5))
            Self.arc(&p, CGPoint(x: 7, y: 5), 1.5, 180, 270)
            p.closeSubpath()
        case .bell:
            // M6 16.5V11a6 6 0 0112 0v5.5l1.5 2h-15z  M10 20.5a2.2 2.2 0 004 0
            p.move(to: CGPoint(x: 6, y: 16.5))
            p.addLine(to: CGPoint(x: 6, y: 11))
            Self.arc(&p, CGPoint(x: 12, y: 11), 6, 180, 360)
            p.addLine(to: CGPoint(x: 18, y: 16.5))
            p.addLine(to: CGPoint(x: 19.5, y: 18.5))
            p.addLine(to: CGPoint(x: 4.5, y: 18.5))
            p.closeSubpath()
            let h = (2.2 * 2.2 - 4.0).squareRoot()
            let start = atan2(h, -2.0) * 180 / .pi, end = atan2(h, 2.0) * 180 / .pi
            p.move(to: CGPoint(x: 10, y: 20.5))
            Self.arc(&p, CGPoint(x: 12, y: 20.5 - h), 2.2, start, end)
        case .plus:
            // M12 5v14M5 12h14
            p.move(to: CGPoint(x: 12, y: 5)); p.addLine(to: CGPoint(x: 12, y: 19))
            p.move(to: CGPoint(x: 5, y: 12)); p.addLine(to: CGPoint(x: 19, y: 12))
        }
        return p
    }
}

/// An `OrbitIcon` drawn `size` points square with the mockup's stroke (`stroke-width` in grid
/// units, round caps and joins), in the foreground style.
struct OrbitIconView: View {
    let icon: OrbitIcon
    let size: CGFloat
    let lineWidth: CGFloat

    var body: some View {
        let k = size / 24
        icon.path
            .applying(CGAffineTransform(scaleX: k, y: k))
            .stroke(style: StrokeStyle(lineWidth: lineWidth * k, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Feed's Activity bell, as the Orbit mockup draws it (`.circ#bell`): a 44 pt circle in the fill
/// color with the line bell (22 pt, stroke 1.8) and, while there's something new, the 9 pt
/// gradient dot 11 pt from its right and 10 pt from its top, ringed in the fill color. It dips to
/// 0.92 while pressed (`.circ:active`), except with Reduce Motion.
struct FeedBellButton: View {
    let label: String
    var dot = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Circle().fill(Facelift.Colors.fill)
                OrbitIconView(icon: .bell, size: 22, lineWidth: 1.8)
                    .foregroundStyle(Facelift.Colors.text)
                    .frame(width: 44, height: 44)
                if dot {
                    Circle().fill(Facelift.Gradients.pastel)
                        .frame(width: 9, height: 9)
                        .background(Circle().fill(Facelift.Colors.fill).padding(-2))
                        .padding(.top, 10).padding(.trailing, 11)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(FeedBellPressStyle())
        .accessibilityLabel(Text(label))
    }
}

private struct FeedBellPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.15), value: configuration.isPressed)
    }
}

/// One ring: grows from the sun's edge and fades.
private struct OrbitRingView: View {
    let ring: OrbitRing
    let diameter: CGFloat
    let color: Color
    @State private var out = false

    var body: some View {
        Circle()
            .strokeBorder(color, lineWidth: 2)
            .frame(width: diameter, height: diameter)
            .scaleEffect(out ? CGFloat(ring.endScale) : 1)
            .opacity(out ? 0 : ring.startOpacity)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.timingCurve(0.2, 0.7, 0.3, 1, duration: ring.duration).delay(ring.delay)) { out = true }
            }
    }
}

private func orbitAdaptive(_ pair: ColorPair) -> Color {
    Color(uiColor: UIColor { traits in
        let hex = traits.userInterfaceStyle == .dark ? pair.dark : pair.light
        return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                       blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    })
}

private func orbitAdaptive(_ pair: TranslucentPair) -> Color {
    Color(uiColor: UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        let hex = dark ? pair.dark : pair.light
        return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                       blue: CGFloat(hex & 0xFF) / 255, alpha: CGFloat(dark ? pair.darkOpacity : pair.lightOpacity))
    })
}

#Preview("Orbit, dark") {
    VStack(spacing: 0) {
        Spacer()
        OrbitNavBar(planets: OrbitNav.planets(for: MainNav()), selected: 0, initial: "M",
                    onTab: { _ in }, onSun: {})
    }
    .background(Theme.background)
    .preferredColorScheme(.dark)
}

#Preview("Orbit, light, on you") {
    VStack(spacing: 0) {
        Spacer()
        OrbitNavBar(planets: OrbitNav.planets(for: MainNav()), selected: 3, initial: "M",
                    onTab: { _ in }, onSun: {})
    }
    .background(Theme.background)
    .preferredColorScheme(.light)
}
