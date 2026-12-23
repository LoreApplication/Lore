import SwiftUI
import UIKit
import LoreCore

// MARK: - The living backdrop behind first run (the welcome and steps 4 to 6)
//
// Star trails (Noah's Dec 20 decision): the arcs a long exposure draws as the sky turns about its
// pole, and each face that lands adds one in color. "Stars into strings" (onboarding-perms
// mockup, direction 3) is the design before it. Each is one `OnboardingBackdropDesign`; another drops in the same way and nothing else in
// the steps changes. Every design keeps the rules in LoreCore's `OnboardingBackdropSpec`: faint
// enough, under the scrim, that text stays 4.5:1 or better, and Reduce Motion gets a still frame.

/// What the backdrop is told about the steps. A design reads only this.
struct OnboardingBackdropState: Equatable {
    var step: PermissionStep = .people
    /// Faces that have landed in your web so far (follows, go-to picks).
    var landedFaces = 0
    /// Goes up on each success moment: Select all done, the inner ring set, You're set.
    var pulses = 0
}

/// One backdrop design. `StarTrailsBackdrop` is the one first run uses; `StarsIntoStringsBackdrop`
/// came before it, and `StarFieldBackdrop` (stars only) was the placeholder.
protocol OnboardingBackdropDesign {
    associatedtype Body: View
    /// The whole backdrop for `state`. With `reduceMotion`, a still frame of it.
    func makeBody(state: OnboardingBackdropState, reduceMotion: Bool) -> Body
}

/// The backdrop as the steps place it: full screen, behind everything, never tappable or read
/// out, faded away above the buttons.
struct OnboardingBackdrop<Design: OnboardingBackdropDesign>: View {
    let state: OnboardingBackdropState
    let design: Design
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: OnboardingBackdropState, design: Design) {
        self.state = state
        self.design = design
    }

    var body: some View {
        // Tests and screenshots get the still frame too.
        design.makeBody(state: state, reduceMotion: reduceMotion || MotionEnv.still)
            // Faded out above the buttons (the mockup's backdrop stops at 700 of 852).
            .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                         .init(color: .black, location: 0.62),
                                         .init(color: .clear, location: 0.82)],
                                 startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension OnboardingBackdrop where Design == StarTrailsBackdrop {
    /// First run's backdrop: star trails.
    init(state: OnboardingBackdropState) {
        self.init(state: state, design: StarTrailsBackdrop())
    }
}

/// Under every word and button: the background again, at `OnboardingBackdropSpec.scrimOpacity`,
/// with soft edges, so text over any backdrop keeps its contrast.
struct OnboardingScrim: ViewModifier {
    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(PermStyle.bg.opacity(OnboardingBackdropSpec.scrimOpacity))
                .padding(-6)
                .blur(radius: 6)
        )
    }
}

extension View {
    func backdropScrim() -> some View { modifier(OnboardingScrim()) }
}

/// The placeholder: a slow, faint star field. Stars twinkle and the sky turns under a degree a
/// second; each landed face adds a few stars (old ones never move). Reduce Motion: still.
struct StarFieldBackdrop: OnboardingBackdropDesign {
    func makeBody(state: OnboardingBackdropState, reduceMotion: Bool) -> some View {
        StarFieldView(count: OnboardingBackdropSpec.starCount(landedFaces: state.landedFaces),
                      pulses: state.pulses, reduceMotion: reduceMotion)
    }
}

private struct StarFieldView: View {
    let count: Int
    let pulses: Int
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var pulse = false

    var body: some View {
        let stars = OnboardingBackdropSpec.stars(count: count)
        let ink = scheme == .dark ? PermStyle.hexColor(0xF3EEE6) : PermStyle.hexColor(0x1A1614)
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let angle = Angle.degrees((t * OnboardingBackdropSpec.driftDegreesPerSecond)
                    .truncatingRemainder(dividingBy: 360))
                let center = CGPoint(x: size.width / 2, y: size.height * 0.42)
                ctx.translateBy(x: center.x, y: center.y)
                ctx.rotate(by: angle)
                ctx.translateBy(x: -center.x, y: -center.y)
                // A bigger square than the screen, so turning never shows an empty corner.
                let side = max(size.width, size.height) * 1.2
                let origin = CGPoint(x: center.x - side / 2, y: center.y - side / 2)
                for star in stars {
                    // A 4 second twinkle, from a quarter to full (the mockup's specks).
                    let tw = reduceMotion ? 1 : 0.25 + 0.75 * (0.5 + 0.5 * sin(t * .pi / 4 + star.phase))
                    let opacity = OnboardingBackdropSpec.maxStarOpacity * star.brightness * tw
                    let r = star.radius
                    let rect = CGRect(x: origin.x + star.x * side - r, y: origin.y + star.y * side - r,
                                      width: r * 2, height: r * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(ink.opacity(opacity)))
                }
            }
        }
        .scaleEffect(pulse && !reduceMotion ? 1.015 : 1)
        .onChange(of: pulses) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.25)) { pulse = true }
            withAnimation(.easeInOut(duration: 0.6).delay(0.25)) { pulse = false }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Star trails

/// First run's backdrop (`StarTrailsSpec`): faint arcs around you, still growing slowly while the
/// page is open. Each face that lands draws one in color, and each success moment draws them all
/// a little longer. Reduce Motion: the finished trails, still.
struct StarTrailsBackdrop: OnboardingBackdropDesign {
    func makeBody(state: OnboardingBackdropState, reduceMotion: Bool) -> some View {
        StarTrailsView(landedFaces: state.landedFaces, pulses: state.pulses, still: reduceMotion)
            .ignoresSafeArea()
    }
}

private struct StarTrailsView: View {
    let landedFaces: Int
    let pulses: Int
    let still: Bool
    /// Set behind the main tabs: this view is a window onto the one sky they share. Nil in first
    /// run, where it is the whole sky.
    var pane: TabSkyPane? = nil
    @Environment(\.colorScheme) private var scheme
    /// December 31 and January 1: the trails are gold and pastel light (`NewYearsLook`).
    @Environment(\.newYears) private var newYears
    /// When the page opened, when each face's trail was born, and the last success moment: seconds
    /// on the timeline's clock.
    @State private var opened: Double? = nil
    @State private var born: [Double] = []
    @State private var pulsed: Double = -60
    /// The success moments already drawn, so a new one eases in from there.
    @State private var drawnPulses = 0

    private static let sky = StarTrailsSpec.trails()

    /// One drawing's numbers.
    private struct Shot {
        let arc: Double
        let turn: Double
        let faces: [Double]
    }

    private func shot(at now: Double) -> Shot {
        let elapsed = pane?.clock.elapsed(at: Date(timeIntervalSinceReferenceDate: now)) ?? max(0, now - (opened ?? now))
        // The main tabs' sky moves faster than first run's (`TabSkySpec`).
        let growth = pane == nil ? StarTrailsSpec.growth : TabSkySpec.growth
        let rate = pane == nil ? OnboardingBackdropSpec.driftDegreesPerSecond : TabSkySpec.driftDegreesPerSecond
        let from = StarTrailsSpec.arc(elapsed: elapsed, pulses: max(0, drawnPulses - 1), still: still, growth: growth)
        let to = StarTrailsSpec.arc(elapsed: elapsed, pulses: drawnPulses, still: still, growth: growth)
        let ease = StarTrailsSpec.faceDraw(life: now - pulsed, still: still)
        // New Year's midnight: every trail draws on, slowly, once.
        let clock = NewYearsClock.now(at: Date(timeIntervalSinceReferenceDate: now))
        let sweep = newYears?.sweep(at: clock, still: still) ?? 0
        return Shot(arc: from + (to - from) * ease + sweep,
                     turn: StarTrailsSpec.turn(elapsed: elapsed, still: still, degreesPerSecond: rate),
                     faces: born.map { StarTrailsSpec.faceDraw(life: max(0, now - $0), still: still) })
    }

    var body: some View {
        let dark = scheme == .dark
        let count = StarTrailsSpec.faceTrailCount(landedFaces: landedFaces)
        let pane = self.pane
        let gold = newYears != nil
        let interval: Double = pane == nil ? 1.0 / 30.0 : 1.0 / TabSkySpec.framesPerSecond
        TimelineView(.animation(minimumInterval: interval, paused: still || pane?.resting == true)) { timeline in
            let shown = shot(at: timeline.date.timeIntervalSinceReferenceDate)
            Canvas { ctx, size in
                Self.draw(ctx, size: size, shot: shown, dark: dark, gold: gold, pane: pane)
            }
        }
        .onAppear {
            if opened == nil { opened = Date().timeIntervalSinceReferenceDate }
            drawnPulses = pulses
            sync(count, animated: false)
        }
        .onChange(of: count) { _, n in sync(n, animated: true) }
        .onChange(of: pulses) { _, n in
            pulsed = Date().timeIntervalSinceReferenceDate
            drawnPulses = n
        }
    }

    /// One birth time per face's trail. Those already there when the page opens are old, so
    /// they're whole at once; a new one draws itself.
    private func sync(_ count: Int, animated: Bool) {
        if born.count > count { born = Array(born.prefix(count)) }
        let at = animated ? Date().timeIntervalSinceReferenceDate : -60
        while born.count < count { born.append(at) }
    }

    /// Every trail in one layer at `maxOpacity`: however many cross, nothing is brighter than the
    /// brightest star the text contrast rule allows for. In a `pane` the sky is laid out on the whole
    /// screen, moved so this view shows its own part of it.
    private static func draw(_ ctx: GraphicsContext, size canvas: CGSize, shot: Shot, dark: Bool, gold: Bool,
                             pane: TabSkyPane?) {
        let size = pane?.screen ?? canvas
        let ink: Color = dark ? PermStyle.hexColor(0xF3EEE6) : PermStyle.hexColor(0x1A1614)
        let tints: [Color] = dark
            ? [PermStyle.hexColor(0xF9A8C9), PermStyle.hexColor(0xFFCBA4), PermStyle.hexColor(0xCDB4F6)]
            : [PermStyle.hexColor(0xD4578E), PermStyle.hexColor(0xD9773A), PermStyle.hexColor(0x8B62D6)]
        let pole = CGPoint(x: size.width * CGFloat(StarTrailsSpec.poleX), y: size.height * CGFloat(StarTrailsSpec.poleY))
        let reach = StarTrailsSpec.reach(width: Double(size.width), height: Double(size.height))
        var group = ctx
        if let pane { group.translateBy(x: -pane.origin.x, y: -pane.origin.y) }
        group.opacity = (pane?.opacity ?? StarTrailsSpec.maxOpacity) * (gold ? NewYearsLook.lift(dark: dark) : 1)
        group.drawLayer { layer in
            for (i, trail) in sky.enumerated() {
                if gold {
                    drawLight(layer, trail, pole: pole, reach: reach, arc: shot.arc, turn: shot.turn,
                              color: PermStyle.hexColor(NewYearsLook.ink(forTrail: i, dark: dark)))
                } else {
                    drawTrail(layer, trail, pole: pole, reach: reach, arc: shot.arc, turn: shot.turn, color: ink)
                }
            }
            for (i, drawn) in shot.faces.enumerated() where drawn > 0 {
                drawTrail(layer, StarTrailsSpec.faceTrail(i), pole: pole, reach: reach,
                          arc: shot.arc * drawn, turn: shot.turn, color: tints[i % tints.count])
            }
            if let pane { fade(layer, pane: pane, canvas: canvas) }
        }
    }

    /// Fades the layer's trails out above the Orbit nav (`TabSkySpec.strength`).
    private static func fade(_ layer: GraphicsContext, pane: TabSkyPane, canvas: CGSize) {
        var mask = layer
        mask.blendMode = .destinationIn
        let gradient = Gradient(colors: [.black, .clear])
        let from = CGPoint(x: 0, y: pane.screen.height * CGFloat(TabSkySpec.fadeStart))
        let to = CGPoint(x: 0, y: pane.screen.height * CGFloat(TabSkySpec.fadeEnd))
        mask.fill(Path(CGRect(origin: pane.origin, size: canvas)),
                  with: .linearGradient(gradient, startPoint: from, endPoint: to))
    }

    /// One arc, and the star at its leading end.
    private static func drawTrail(_ ctx: GraphicsContext, _ trail: StarTrail, pole: CGPoint, reach: Double,
                                  arc: Double, turn: Double, color: Color) {
        let radius = trail.radius * reach
        let tail = trail.start + turn
        let head = tail + arc * trail.share
        let ink: Color = color.opacity(trail.brightness)
        var path = Path()
        path.addArc(center: pole, radius: CGFloat(radius), startAngle: .degrees(tail), endAngle: .degrees(head),
                    clockwise: false)
        ctx.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: CGFloat(trail.width), lineCap: .round))
        let angle = head * Double.pi / 180
        let x = Double(pole.x) + radius * cos(angle), y = Double(pole.y) + radius * sin(angle)
        let r = trail.width * 0.95
        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(ink))
    }
}

extension StarTrailsView {
    /// A New Year's trail: a fine line of light, quieter behind and bright at its leading end.
    fileprivate static func drawLight(_ ctx: GraphicsContext, _ trail: StarTrail, pole: CGPoint, reach: Double,
                                      arc: Double, turn: Double, color: Color) {
        let radius = trail.radius * reach
        let length = arc * trail.share
        let tail = trail.start + turn
        let head = tail + length
        let bright = head - length * NewYearsLook.brightShare
        let width = trail.width * NewYearsLook.trailWidth
        let style = StrokeStyle(lineWidth: CGFloat(width), lineCap: .round)
        var behind = Path()
        behind.addArc(center: pole, radius: CGFloat(radius), startAngle: .degrees(tail), endAngle: .degrees(bright),
                      clockwise: false)
        ctx.stroke(behind, with: .color(color.opacity(trail.brightness * NewYearsLook.tailBrightness)), style: style)
        var ahead = Path()
        ahead.addArc(center: pole, radius: CGFloat(radius), startAngle: .degrees(bright), endAngle: .degrees(head),
                     clockwise: false)
        ctx.stroke(ahead, with: .color(color), style: style)
        let angle = head * Double.pi / 180
        let x = Double(pole.x) + radius * cos(angle), y = Double(pole.y) + radius * sin(angle)
        let r = width * 1.3
        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
    }
}

// MARK: - Star trails behind the main tabs

/// The sky Feed, Explore's sheet, Lists and Profile share (`TabSkySpec`). RootView's `TabSkyHost`
/// puts it in the environment; without one (a sheet's own page, a test) grounds are plain.
struct TabSky: Equatable {
    var faces: Int
    var pulses: Int
    /// Runs only while the sky moves, so it picks up where it stopped.
    var clock: PeopleOrbitClock
    /// The whole screen, safe areas included.
    var screen: CGSize
    var still: Bool
    /// Something covers the tabs: nothing is redrawn.
    var resting: Bool
}

/// One view's window onto the shared sky: where it is on the screen.
struct TabSkyPane: Equatable {
    var origin: CGPoint
    var screen: CGSize
    var opacity: Double
    var clock: PeopleOrbitClock
    var resting: Bool
}

private struct TabSkyKey: EnvironmentKey {
    static let defaultValue: TabSky? = nil
}

extension EnvironmentValues {
    var tabSky: TabSky? {
        get { self[TabSkyKey.self] }
        set { self[TabSkyKey.self] = newValue }
    }
}

/// Holds the shared sky's clock and size, and hands it to the tabs inside.
struct TabSkyHost: ViewModifier {
    /// How many people you follow; nil until it has loaded.
    let following: Int?
    /// Goes up when a night is logged: every trail draws a little longer.
    var pulses = 0
    /// Something covers the tabs.
    var covered = false

    @State private var clock = PeopleOrbitClock()
    @State private var screen = CGSize.zero
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.scenePhase) private var scenePhase

    private var still: Bool {
        MotionEnv.still || TabSkySpec.isStill(reduceMotion: reduceMotion, lowPower: lowPower)
    }
    private var resting: Bool { covered || scenePhase == .background }

    private var sky: TabSky? {
        guard TabSkySpec.isShown(increasedContrast: contrast == .increased), screen.width > 0 else { return nil }
        return TabSky(faces: TabSkySpec.landedFaces(following: following), pulses: pulses, clock: clock,
                      screen: screen, still: still, resting: resting)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.tabSky, sky)
            .background {
                GeometryReader { g in
                    Color.clear
                        .onAppear { screen = g.size }
                        .onChange(of: g.size) { _, size in screen = size }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onChange(of: still || resting, initial: true) { _, stopped in clock.set(running: !stopped) }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .receive(on: DispatchQueue.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }
}

/// A main tab's ground: the page color with its part of the sky on it. Solid, so whatever is behind
/// it (Explore's map, a navigation stack's own white or black) never shows through. The color still
/// takes touches, as a plain background does; the sky never does, and VoiceOver skips it.
struct TabSkyGround: View {
    let tab: AppTab
    var edges: Edge.Set = .all
    @Environment(\.tabSky) private var sky
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Theme.background
            if let sky {
                GeometryReader { g in
                    StarTrailsView(landedFaces: sky.faces, pulses: sky.pulses, still: sky.still,
                                   pane: TabSkyPane(origin: g.frame(in: .global).origin, screen: sky.screen,
                                                    opacity: TabSkySpec.opacity(on: tab, dark: scheme == .dark),
                                                    clock: sky.clock, resting: sky.resting))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea(edges: edges)
    }
}

/// A page's own fill, left out where a `TabSkyGround` is already behind it.
private struct TabPageGround: ViewModifier {
    let color: Color
    @Environment(\.tabSky) private var sky
    /// A sheet opened from a tab inherits its sky, but has a page of its own.
    @Environment(\.isPresented) private var isPresented

    func body(content: Content) -> some View {
        content.background { if sky == nil || isPresented { color.ignoresSafeArea() } }
    }
}

/// First run's scrim under text that sits straight on a tab's page, only where there's a sky.
private struct TabSkyScrim: ViewModifier {
    let on: Bool
    let soft: CGFloat
    @Environment(\.tabSky) private var sky
    /// Not in a sheet opened from a tab: its page has no trails (`TabPageGround`).
    @Environment(\.isPresented) private var isPresented

    func body(content: Content) -> some View {
        content.background {
            if on && sky != nil && !isPresented {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.background.opacity(OnboardingBackdropSpec.scrimOpacity))
                    .padding(-soft)
                    .blur(radius: soft)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    func tabPageGround(_ color: Color) -> some View { modifier(TabPageGround(color: color)) }

    /// For secondary and accent text on a main tab's page. Not for text on a card: cards are solid.
    /// It reaches past the content, so give it the whole block when lines sit close together (or
    /// put it behind its neighbours with `zIndex`).
    /// `soft` is how far its edge fades.
    func tabSkyScrim(_ on: Bool = true, soft: CGFloat = 6) -> some View {
        modifier(TabSkyScrim(on: on, soft: soft))
    }
}

// MARK: - Stars into strings

/// The backdrop before star trails (`StringsBackdropSpec`): the same slow star field, and each face that
/// lands in your web becomes a star with a line to you. The line shoots out straight, relaxes
/// into a hanging string and sways; every string is plucked when a face lands and on each success
/// moment. Reduce Motion: the strings already hanging, still.
struct StarsIntoStringsBackdrop: OnboardingBackdropDesign {
    func makeBody(state: OnboardingBackdropState, reduceMotion: Bool) -> some View {
        StringsBackdropView(landedFaces: state.landedFaces, pulses: state.pulses, reduceMotion: reduceMotion)
    }
}

private struct StringsBackdropView: View {
    let landedFaces: Int
    let pulses: Int
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var scheme
    /// When each string was born, and the last pluck: seconds on the timeline's clock.
    @State private var born: [Double] = []
    @State private var plucked: Double = -60

    var body: some View {
        let dark = scheme == .dark
        let stars = OnboardingBackdropSpec.stars(count: OnboardingBackdropSpec.starCount(landedFaces: landedFaces))
        let count = StringsBackdropSpec.stringCount(landedFaces: landedFaces)
        let births = born
        let pluckedAt = plucked
        let still = reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: still)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                Self.drawSky(ctx, size: size, stars: stars, time: still ? 0 : now, dark: dark, still: still)
                Self.drawStrings(ctx, size: size, count: min(count, births.count), births: births,
                                 plucked: pluckedAt, now: now, dark: dark, still: still)
            }
        }
        .onAppear { sync(count, animated: false) }
        .onChange(of: count) { _, n in sync(n, animated: true) }
        .onChange(of: pulses) { _, _ in plucked = Date().timeIntervalSinceReferenceDate }
        .ignoresSafeArea()
    }

    /// One birth time per string. Strings already there when the backdrop appears are old, so
    /// they hang at once; a new one is born now and shoots out.
    private func sync(_ count: Int, animated: Bool) {
        if born.count > count { born = Array(born.prefix(count)) }
        let at = animated ? Date().timeIntervalSinceReferenceDate : -60
        while born.count < count { born.append(at) }
    }

    /// The star field, as the placeholder draws it: a slow turn and a 4 second twinkle.
    private static func drawSky(_ ctx: GraphicsContext, size: CGSize, stars: [BackdropStar], time t: Double,
                                dark: Bool, still: Bool) {
        var sky = ctx
        let ink = dark ? PermStyle.hexColor(0xF3EEE6) : PermStyle.hexColor(0x1A1614)
        let center = CGPoint(x: size.width * StringsBackdropSpec.youX, y: size.height * StringsBackdropSpec.youY)
        sky.translateBy(x: center.x, y: center.y)
        sky.rotate(by: Angle.degrees((t * OnboardingBackdropSpec.driftDegreesPerSecond)
            .truncatingRemainder(dividingBy: 360)))
        sky.translateBy(x: -center.x, y: -center.y)
        let side = max(size.width, size.height) * 1.2
        let origin = CGPoint(x: center.x - side / 2, y: center.y - side / 2)
        for star in stars {
            let tw = still ? 1 : 0.25 + 0.75 * (0.5 + 0.5 * sin(t * .pi / 4 + star.phase))
            let opacity = OnboardingBackdropSpec.maxStarOpacity * star.brightness * tw
            let r = star.radius
            let rect = CGRect(x: origin.x + star.x * side - r, y: origin.y + star.y * side - r,
                              width: r * 2, height: r * 2)
            sky.fill(Path(ellipseIn: rect), with: .color(ink.opacity(opacity)))
        }
    }

    /// The strings, their stars and you, drawn as one layer at `maxStringOpacity`: however many
    /// lines cross, nothing is brighter than the brightest star.
    private static func drawStrings(_ ctx: GraphicsContext, size: CGSize, count: Int, births: [Double],
                                    plucked: Double, now: Double, dark: Bool, still: Bool) {
        guard count > 0 else { return }
        let tint: [Color] = dark
            ? [PermStyle.hexColor(0xF9A8C9), PermStyle.hexColor(0xFFCBA4), PermStyle.hexColor(0xCDB4F6)]
            : [PermStyle.hexColor(0xD4578E), PermStyle.hexColor(0xD9773A), PermStyle.hexColor(0x8B62D6)]
        let glint = dark ? PermStyle.hexColor(0xFFF0E8) : PermStyle.hexColor(0xB2416F)
        let youPoint = CGPoint(x: size.width * StringsBackdropSpec.youX, y: size.height * StringsBackdropSpec.youY)
        let you = CirclePoint(x: Double(youPoint.x), y: Double(youPoint.y))
        var group = ctx
        group.opacity = StringsBackdropSpec.maxStringOpacity
        group.drawLayer { layer in
            for i in 0..<count {
                let spot = StringsBackdropSpec.star(i)
                let to = CirclePoint(x: spot.x * Double(size.width), y: spot.y * Double(size.height))
                let life = still ? 60 : max(0, now - births[i])
                let pluckAge = still ? 60 : now - max(plucked, births[i])
                let points = StringsBackdropSpec.points(from: you, to: to, life: life, pluckAge: pluckAge,
                                                        time: still ? 0 : now, strings: count, reduceMotion: still)
                var path = Path()
                for (k, p) in points.enumerated() {
                    let point = CGPoint(x: p.x, y: p.y)
                    if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                // A new string fades in over its first 300 ms.
                let shown = still ? 1 : min(1, life / 0.3)
                let end = CGPoint(x: to.x, y: to.y)
                layer.stroke(path, with: .color(tint[0].opacity(0.3 * shown)),
                             style: StrokeStyle(lineWidth: 6, lineCap: .round))
                layer.stroke(path, with: .linearGradient(Gradient(colors: tint.map { $0.opacity(shown) }),
                                                         startPoint: youPoint, endPoint: end),
                             style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                // Its star: a glint that flares when the string is plucked.
                let flare = still ? 0 : max(0, 1 - pluckAge / 1.2)
                let k = max(0.32, flare)
                let halo = CGFloat(11 + 12 * k)
                layer.fill(Path(ellipseIn: CGRect(x: end.x - halo, y: end.y - halo, width: halo * 2, height: halo * 2)),
                           with: .radialGradient(Gradient(colors: [glint.opacity((0.5 + 0.5 * k) * shown), glint.opacity(0)]),
                                                 center: end, startRadius: 0, endRadius: halo))
                layer.fill(Path(ellipseIn: CGRect(x: end.x - 1.6, y: end.y - 1.6, width: 3.2, height: 3.2)),
                           with: .color(glint.opacity(shown)))
            }
            // You, where every string starts, and a ring that spreads from you on a success moment.
            layer.fill(Path(ellipseIn: CGRect(x: youPoint.x - 3.2, y: youPoint.y - 3.2, width: 6.4, height: 6.4)),
                       with: .color(glint))
            let ringLife = still ? 9 : now - plucked
            if ringLife >= 0 && ringLife < 1.1 {
                let k = StringsBackdropSpec.easeOut(ringLife / 1.1)
                let r = CGFloat(10 + 26 * k)
                layer.stroke(Path(ellipseIn: CGRect(x: youPoint.x - r, y: youPoint.y - r, width: r * 2, height: r * 2)),
                             with: .color(glint.opacity(1 - k)), lineWidth: 1.4)
            }
        }
    }
}

// MARK: - Haptics

/// The haptic moments first run's steps use, named as `FaceliftHapticMoment`'s.
enum OnboardingHapticMoment {
    /// A face landing on the people web: soft.
    case faceLanded
    /// A save or send that worked: success.
    case saved
    /// A chip that flips or stamps (a go-to pick, a pin landing).
    case chip
    /// Opening a card (the push sliding in): light.
    case open
}

/// First run's haptics, played by `FaceliftHaptics` (the same switch, the same patterns).
@MainActor
enum OnboardingHaptics {
    static func play(_ moment: OnboardingHapticMoment) {
        FaceliftHaptics.play(faceliftMoment(moment))
    }

    static func faceliftMoment(_ moment: OnboardingHapticMoment) -> FaceliftHapticMoment {
        switch moment {
        case .faceLanded: return .faceLanded
        case .saved: return .saved
        case .chip: return .chip
        case .open: return .open
        }
    }
}

#if DEBUG
// MARK: - Screenshots (`motion-trails`, `motion-trails-dark`, `motion-strings`, `motion-strings-dark`,
// `motion-count-mid`)

enum MotionShots {
    static let screens = ["motion-trails", "motion-trails-dark", "motion-strings", "motion-strings-dark",
                          "motion-count-mid"]
}

/// States of the motion pass held still: each backdrop with five faces landed (its Reduce Motion
/// frame), and the rank at the start, part of the way and the end of its count.
struct MotionShotScreen: View {
    let name: String

    var body: some View {
        ZStack {
            PermStyle.bg.ignoresSafeArea()
            if name == "motion-count-mid" {
                VStack(spacing: 28) {
                    ForEach([0.0, 0.35, 1.0], id: \.self) { progress in
                        RankCountUpText(rank: 2, total: 15, progress: progress, size: 82)
                            .foregroundStyle(LN.gradient)
                    }
                }
            } else if name.hasPrefix("motion-trails") {
                StarTrailsBackdrop()
                    .makeBody(state: OnboardingBackdropState(step: .people, landedFaces: 5, pulses: 0),
                              reduceMotion: true)
            } else {
                StarsIntoStringsBackdrop()
                    .makeBody(state: OnboardingBackdropState(step: .people, landedFaces: 5, pulses: 0),
                              reduceMotion: true)
            }
        }
    }
}
#endif
