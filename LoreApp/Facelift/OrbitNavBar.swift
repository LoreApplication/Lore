import SwiftUI
import LoreCore

// The bottom nav, "Orbit" (nav round 2, Dec 19 pick): the tabs are planets on one dashed arc,
// the tab you're on fills in and gets a small moon that slowly goes around it, and Log a night
// is a glowing pastel sun in the middle that sends out two soft rings when tapped. Sizes and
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

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// Bumped by each tap, to replay that planet's press or the sun's rings.
    @State private var pressed: [MainTab: Int] = [:]
    @State private var sunTaps = 0
    /// The bottom safe area under the nav (34 on a phone with a home indicator, 0 with a Home button).
    @State private var bottomInset = CGFloat(OrbitNav.referenceBottomInset)

    var body: some View {
        GeometryReader { geo in
            let width = Double(geo.size.width)
            let centers = OrbitNav.planetCenters(count: planets.count, width: width)
            let labelTop = OrbitNav.labelTop(count: planets.count, width: width)
            let sun = OrbitNav.sunCenter(width: width)
            ZStack(alignment: .topLeading) {
                OrbitArc(width: width)
                    .stroke(OrbitColors.arc, style: StrokeStyle(lineWidth: OrbitNav.arcLineWidth, lineCap: .round,
                                                                dash: OrbitNav.arcDash.map { CGFloat($0) }))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                ForEach(Array(planets.enumerated()), id: \.element.tab) { i, planet in
                    planetButton(planet, isOn: i == selected, center: centers[i], labelTop: labelTop)
                        // VoiceOver reads left to right with the sun in its place, not by height.
                        .accessibilitySortPriority(Double(planets.count + 1 - sortRank(i)))
                }
                sunButton(center: sun)
                    .accessibilitySortPriority(Double(planets.count + 1 - (planets.count + 1) / 2))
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
        .background(alignment: .top) { scrim.ignoresSafeArea(edges: .bottom) }
        .accessibilityElement(children: .contain)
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

    private func planetButton(_ planet: OrbitPlanet, isOn: Bool, center: OrbitPoint, labelTop: Double) -> some View {
        let top = center.y - OrbitNav.planetButtonTopAboveCenter
        let planetTop = OrbitNav.planetButtonTopAboveCenter - OrbitNav.planetDiameter / 2
        return Button {
            FaceliftHaptics.play(.tab)
            pressed[planet.tab, default: 0] += 1
            onTab(planet.tab)
        } label: {
            // One column: the planet, then the label on the shared line. The whole column is the
            // tap area (66 wide, from just above the planet to under the label).
            VStack(spacing: 0) {
                OrbitPlanetBody(planet: planet, isOn: isOn, initial: initial,
                                presses: pressed[planet.tab] ?? 0)
                    .padding(.top, CGFloat(planetTop))
                OrbitLabel(text: planet.label, isOn: isOn)
                    .padding(.top, CGFloat(labelTop - top - planetTop - OrbitNav.planetDiameter))
                    .padding(.bottom, 4)
            }
            .frame(width: CGFloat(OrbitNav.planetButtonWidth))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: CGFloat(center.x - OrbitNav.planetButtonWidth / 2), y: CGFloat(top))
        .accessibilityLabel(Text(planet.accessibilityLabel))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(planet.identifier)
        .accessibilityShowsLargeContentViewer {
            Image(systemName: planet.symbol ?? "person")
            Text(planet.accessibilityLabel)
        }
    }

    private func sunButton(center: OrbitPoint) -> some View {
        Button {
            FaceliftHaptics.play(.logTap)
            sunTaps += 1
            onSun()
        } label: {
            OrbitSun(taps: sunTaps)
        }
        .buttonStyle(.plain)
        .offset(x: CGFloat(center.x - OrbitNav.sunDiameter / 2), y: CGFloat(center.y - OrbitNav.sunDiameter / 2))
        .accessibilityLabel(Text(OrbitNavBar.sunLabel))
        .accessibilityIdentifier(OrbitNavBar.sunIdentifier)
        .accessibilityShowsLargeContentViewer {
            Image(systemName: "plus")
            Text(OrbitNavBar.sunLabel)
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
    /// Taps so far; each one plays the press.
    let presses: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dip = false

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
                    .offset(x: d / 2 - 6, y: -d / 2 + 6)
            }
            if isOn { OrbitMoon() }
        }
        .frame(width: d, height: d)
        .scaleEffect(dip ? CGFloat(OrbitNav.planetPressScale(reduceMotion: reduceMotion)) : 1)
        .animation(.easeInOut(duration: 0.2), value: isOn)
        .onChange(of: presses) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.12)) { dip = true }
            withAnimation(Facelift.Motion.pop.delay(0.12)) { dip = false }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        if let symbol = planet.symbol {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium))
        } else if initial.isEmpty {
            Image(systemName: "person").font(.system(size: 19, weight: .medium))
        } else {
            Text(initial)
                .font(Facelift.FontName.isAvailable(Facelift.FontName.serifSemiBoldItalic)
                      ? .custom(Facelift.FontName.serifSemiBoldItalic, fixedSize: 21)
                      : .system(size: 21, weight: .semibold, design: .serif).italic())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

/// The moon going around the tab you're on: one turn every 14 s, still with Reduce Motion.
struct OrbitMoon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !OrbitNav.moonMoves(reduceMotion: reduceMotion))) { context in
            let angle = OrbitNav.moonAngle(elapsed: context.date.timeIntervalSince(start), reduceMotion: reduceMotion)
            let offset = OrbitNav.moonOffset(angle: angle)
            Circle()
                .fill(Facelift.Gradients.pastel)
                .frame(width: CGFloat(OrbitNav.moonDiameter), height: CGFloat(OrbitNav.moonDiameter))
                .shadow(color: OrbitColors.glow.opacity(0.7), radius: 4)
                .offset(x: CGFloat(offset.x), y: CGFloat(offset.y))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

/// Log a night: the glowing pastel sun, with its rings.
struct OrbitSun: View {
    /// Taps so far; each one sends out the rings.
    let taps: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var flare = false
    @State private var bright = false
    @State private var bursts: [Int] = []

    var body: some View {
        let d = CGFloat(OrbitNav.sunDiameter)
        ZStack {
            ForEach(bursts, id: \.self) { _ in
                ZStack {
                    ForEach(Array(OrbitNav.sunRings(reduceMotion: reduceMotion).enumerated()), id: \.offset) { _, ring in
                        OrbitRingView(ring: ring, diameter: d)
                    }
                }
            }
            Circle()
                .fill(Facelift.Gradients.pastel)
                .faceliftGrain(opacity: 0.5)
                .clipShape(Circle())
                .background {
                    // The halo (a 9 pt ring) and the glow around it.
                    Circle()
                        .fill(OrbitColors.glow.opacity(colorScheme == .dark ? 0.12 : 0.18))
                        .padding(-CGFloat(OrbitNav.sunHalo))
                        .shadow(color: OrbitColors.glow.opacity(colorScheme == .dark ? 0.42 : 0.45),
                                radius: colorScheme == .dark ? 23 : 15, y: colorScheme == .dark ? 0 : 10)
                }
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(Facelift.Colors.ink)
                }
                .brightness(bright ? 0.08 : 0)
                .frame(width: d, height: d)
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
            withAnimation(.easeOut(duration: 0.15)) { flare = true }
            withAnimation(Facelift.Motion.pop.delay(0.15)) { flare = false }
            if !OrbitNav.sunRings(reduceMotion: reduceMotion).isEmpty {
                bursts.append(n)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { bursts.removeAll { $0 == n } }
            }
        }
        .accessibilityHidden(true)
    }
}

/// One ring: grows from the sun's edge and fades.
private struct OrbitRingView: View {
    let ring: OrbitRing
    let diameter: CGFloat
    @State private var out = false

    var body: some View {
        Circle()
            .stroke(OrbitColors.glow, lineWidth: 2)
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
