import SwiftUI
import LoreCore

// Loading, on every page: nothing for the first moment, then a night drawing itself (LoreCore's
// `RouteLoader`), held briefly and cross-faded with what it was waiting for (`LoaderTiming`). And
// the wordmark's period glowing once as Lore opens. No page waits for any of it.
//
// A page shows `ScreenLoading` while its first answer is out, and puts `.loaderFades(_:)` on the
// scroll view or stack that holds both the loader and the content.

// MARK: - A page loading

/// When the loader under a `loaderFades` came on screen.
final class LoaderClock {
    /// On `ProcessInfo.systemUptime`; nil until it shows.
    var shownAt: Double?
    /// The answer is in: the loader is on its way out.
    var isOver = false
}

private struct LoaderClockKey: EnvironmentKey {
    static let defaultValue: LoaderClock? = nil
}

extension EnvironmentValues {
    fileprivate var loaderClock: LoaderClock? {
        get { self[LoaderClockKey.self] }
        set { self[LoaderClockKey.self] = newValue }
    }
}

/// Fades the content in for the loader. A loader that has only just shown stays a moment first; one
/// that never showed isn't waited for.
private struct LoaderFades: ViewModifier {
    let loading: Bool
    @State private var clock = LoaderClock()

    func body(content: Content) -> some View {
        content
            .environment(\.loaderClock, clock)
            .animation(fade, value: loading)
            .onChange(of: loading, initial: true) { _, now in
                clock.isOver = !now
                if now { clock.shownAt = nil }
            }
    }

    private var fade: Animation? {
        guard !MotionEnv.still else { return nil }
        let base = Animation.easeInOut(duration: LoaderTiming.crossfade)
        guard !loading else { return base }
        return base.delay(LoaderTiming.holdLeft(shownAt: clock.shownAt, now: ProcessInfo.processInfo.systemUptime))
    }
}

extension View {
    /// On the scroll view or stack that shows a `ScreenLoading` while `loading`, and its content after.
    func loaderFades(_ loading: Bool) -> some View { modifier(LoaderFades(loading: loading)) }
}

/// A screen, or a part of one, while its first answer is out: a route drawing itself, and after two
/// seconds the screen's line. `compact`, a row in a card, has the screen's small mark and its line.
struct ScreenLoading: View {
    let screen: StateScreen
    /// A row in a list or a card: the mark small, beside its line.
    var compact = false
    /// Room above and below.
    var padding: CGFloat = Theme.spaceXXL
    /// The line, when the screen already has its own words for it.
    var line: String? = nil

    @Environment(\.loaderClock) private var clock
    /// Tests and screenshots see it whole at once.
    @State private var shown = ScreenLoading.opensWhole
    @State private var saysLine = ScreenLoading.opensWhole

    private static var opensWhole: Bool {
        #if DEBUG
        if LoadingShots.isLaunch { return false }
        #endif
        return MotionEnv.still
    }

    private var words: String { line ?? screen.loadingLine }

    var body: some View {
        Group {
            if compact { row } else { page }
        }
        .opacity(shown ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
        .accessibilityAddTraits(.isStaticText)
        .task { await arrive() }
    }

    private var row: some View {
        HStack(alignment: .center, spacing: Theme.spaceSM) {
            ScreenStateMark(screen: screen, size: 28)
            Text(words)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
    }

    private var page: some View {
        VStack(alignment: .center, spacing: Theme.spaceMD) {
            RouteLoaderView(running: shown)
            Text(words)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
                .opacity(saysLine ? 1 : 0)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, padding)
    }

    @MainActor private func arrive() async {
        guard !MotionEnv.still else { return }
        if !shown {
            guard await Self.wait(LoaderTiming.quiet) else { return }
            // The answer just came: it's fading in, so don't come up under it.
            if clock?.isOver == true {
                guard await Self.wait(LoaderTiming.hold + LoaderTiming.crossfade) else { return }
            }
            clock?.shownAt = ProcessInfo.processInfo.systemUptime
            withAnimation(.easeInOut(duration: LoaderTiming.arrives)) { shown = true }
        }
        guard !saysLine, await Self.wait(LoaderTiming.wordsAfterShowing) else { return }
        withAnimation(.easeInOut(duration: LoaderTiming.arrives)) { saysLine = true }
    }

    /// False when the loader went away meanwhile.
    private static func wait(_ seconds: Double) async -> Bool {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        return !Task.isCancelled
    }
}

// MARK: - The route

/// The night drawing itself. One Canvas at 30 frames a second at most, resting whenever it can't be
/// seen; Reduce Motion, tests and screenshots get the finished route, still.
struct RouteLoaderView: View {
    /// False until the loader shows.
    let running: Bool
    @State private var began = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabPageHidden) private var tabPageHidden
    @Environment(\.tabSky) private var sky
    @Environment(\.isPresented) private var isPresented
    @Environment(\.scenePhase) private var scenePhase

    private var still: Bool { reduceMotion || MotionEnv.still }

    /// Something is in front: another tab, another app, or a sheet over the tabs (a loader in a sheet
    /// of its own inherits the tabs' resting sky, and goes on).
    private var unseen: Bool {
        let covered = sky?.resting == true && !isPresented
        return !running || tabPageHidden || covered || scenePhase == .background
    }

    var body: some View {
        let holds = still
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: holds || unseen)) { timeline in
            let time: Double? = holds ? nil : timeline.date.timeIntervalSince(began)
            let frame = RouteLoader.frame(at: time)
            Canvas { context, size in RouteLoaderPainter.draw(frame, in: context, size: size) }
        }
        .frame(height: CGFloat(RouteLoader.height))
        .frame(maxWidth: CGFloat(RouteLoader.width))
        .allowsHitTesting(false)
        .onChange(of: running, initial: true) { _, on in if on { began = Date() } }
    }
}

private enum RouteLoaderPainter {
    /// The glowing period's pastels: a step deeper in light mode, so they show on the page.
    private static let tints: [Color] = zip(FaceliftPalette.markLight, FaceliftPalette.markDark).map { light, dark in
        faceliftAdaptive(ColorPair(light: light.hex, dark: dark.hex))
    }

    /// The dot at the line's head: the share card's white in dark mode, the period's pink on a light page.
    private static let headInk: Color = faceliftAdaptive(ColorPair(light: FaceliftPalette.markLight[0].hex,
                                                                   dark: StoryCardSpec.ink))

    /// Stops go pink, peach, lilac along the line, as its gradient does.
    private static func tint(_ stop: Int, of count: Int) -> Color {
        let along = Double(stop) / Double(max(1, count - 1))
        return tints[min(tints.count - 1, Int((along * Double(tints.count - 1)).rounded()))]
    }

    static func draw(_ frame: RouteLoader.Frame, in canvas: GraphicsContext, size: CGSize) {
        guard frame.opacity > 0 else { return }
        var context = canvas
        context.opacity = frame.opacity
        let points = RouteLoader.routes[frame.route].map { point in
            RouteLoader.place(point, width: Double(size.width), height: Double(size.height))
        }
        let legs = RouteLeg.through(points)
        for (stop, point) in points.enumerated() where frame.lit[stop] < 1 {
            let waiting = RouteLoader.waiting * (1 - frame.lit[stop])
            dot(context, at: point, radius: RouteLoader.waitingDot, color: Theme.textSecondary.opacity(waiting))
        }
        let head = line(frame, legs: legs, in: context, size: size)
        for (stop, point) in points.enumerated() where frame.lit[stop] > 0 {
            let lit = frame.lit[stop]
            let color = tint(stop, of: points.count)
            glow(context, at: point, radius: RouteLoader.stopGlow, color: color, strength: 0.38 * lit)
            dot(context, at: point, radius: RouteLoader.litDot, color: color.opacity(lit))
        }
        if frame.head > 0 {
            glow(context, at: head, radius: RouteLoader.headGlow, color: Facelift.Colors.markGlow, strength: frame.head)
            dot(context, at: head, radius: RouteLoader.headDot, color: headInk.opacity(frame.head))
        }
    }

    /// The line as far as it has gone, in the share card's curve. Returns where its head is.
    private static func line(_ frame: RouteLoader.Frame, legs: [RouteLeg], in context: GraphicsContext,
                             size: CGSize) -> CGPoint {
        guard let first = legs.first else { return .zero }
        var path = Path()
        path.move(to: first.from)
        var head = first.from
        for (i, leg) in legs.enumerated() where i <= frame.wholeLegs {
            let drawn = i < frame.wholeLegs ? leg : leg.first(frame.share)
            path.addCurve(to: drawn.to, control1: drawn.control1, control2: drawn.control2)
            head = drawn.to
        }
        let ink = GraphicsContext.Shading.linearGradient(Gradient(colors: tints), startPoint: .zero,
                                                         endPoint: CGPoint(x: size.width, y: 0))
        context.stroke(path, with: ink,
                       style: StrokeStyle(lineWidth: CGFloat(RouteLoader.lineWidth), lineCap: .round, lineJoin: .round))
        return head
    }

    private static func circle(_ center: CGPoint, _ radius: Double) -> Path {
        let r = CGFloat(radius)
        return Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }

    private static func dot(_ context: GraphicsContext, at center: CGPoint, radius: Double, color: Color) {
        context.fill(circle(center, radius), with: .color(color))
    }

    /// A gradient, not a blur: it costs next to nothing to redraw.
    private static func glow(_ context: GraphicsContext, at center: CGPoint, radius: Double, color: Color,
                             strength: Double) {
        let fade = Gradient(colors: [color.opacity(strength), color.opacity(0)])
        context.fill(circle(center, radius),
                     with: .radialGradient(fade, center: center, startRadius: 0, endRadius: CGFloat(radius)))
    }
}

// MARK: - The small one

/// Every `ProgressView()` in Lore: the feed's stars, small (LoreCore's `SmallLoader`), in the tint around
/// it. Set once, where the app begins (LoreApp.swift). One with a value (a bar filling) stays a bar.
struct StarsProgressStyle: ProgressViewStyle {
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if let done = configuration.fractionCompleted {
            ProgressView(value: done).progressViewStyle(.linear)
        } else {
            HStack(spacing: Theme.spaceSM) {
                SmallLoaderView()
                configuration.label
            }
        }
    }
}

struct SmallLoaderView: View {
    @State private var began = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabPageHidden) private var tabPageHidden
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let still = MotionEnv.still
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                paused: still || tabPageHidden || scenePhase == .background)) { timeline in
            let time = timeline.date.timeIntervalSince(began)
            let frame = SmallLoader.frame(at: still || reduceMotion ? nil : time)
            let breath = reduceMotion && !still ? SmallLoader.breath(at: time) : 1
            Canvas { context, size in Self.draw(frame, breath: breath, in: context, size: size) }
        }
        .frame(width: CGFloat(SmallLoader.side), height: CGFloat(SmallLoader.side))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }

    private static func draw(_ frame: SmallLoader.Frame, breath: Double, in canvas: GraphicsContext, size: CGSize) {
        let points = SmallLoader.stars.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let ink = GraphicsContext.Shading.style(.tint)
        func circle(_ center: CGPoint, _ radius: Double) -> Path {
            let r = CGFloat(radius)
            return Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        }
        var waiting = canvas
        waiting.opacity = SmallLoader.waiting
        for point in points { waiting.fill(circle(point, SmallLoader.dot), with: ink) }

        var line = canvas
        line.opacity = frame.opacity * breath * 0.8
        var path = Path()
        path.move(to: points[0])
        for (i, leg) in RouteLeg.through(points).enumerated() where frame.drawn > Double(i) {
            let part = leg.first(min(1, frame.drawn - Double(i)))
            path.addCurve(to: part.to, control1: part.control1, control2: part.control2)
        }
        line.stroke(path, with: ink, style: StrokeStyle(lineWidth: CGFloat(SmallLoader.lineWidth),
                                                        lineCap: .round, lineJoin: .round))
        for (i, point) in points.enumerated() where frame.lit[i] > 0 {
            var star = canvas
            star.opacity = 0.22 * frame.lit[i] * frame.opacity * breath
            star.fill(circle(point, SmallLoader.glow), with: ink)
            star.opacity = frame.lit[i] * frame.opacity * breath
            star.fill(circle(point, SmallLoader.dot * (0.8 + 0.2 * frame.lit[i])), with: ink)
        }
    }
}

// MARK: - Lore opening

/// Over the Feed's wordmark: as Lore opens its period warms to the pastels, glows and settles, once
/// a launch (`LaunchGlowSpec`). Nothing waits for it. Not with Reduce Motion.
struct LaunchGlow: View {
    @MainActor private static var hasPlayed = false
    @State private var lit = LaunchGlow.opensLit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static var opensLit: Bool {
        #if DEBUG
        if LoadingShots.isLaunch { return true }
        #endif
        return false
    }

    var body: some View {
        GeometryReader { g in
            let side = g.size.height * CGFloat(LaunchGlowSpec.period)
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Facelift.Colors.markGlow, .clear], center: .center,
                                         startRadius: 0, endRadius: side * 1.5))
                    .frame(width: side * 3, height: side * 3)
                Circle().fill(Facelift.Gradients.mark).frame(width: side, height: side)
            }
            .position(x: g.size.width - side / 2, y: g.size.height - side / 2)
        }
        .opacity(lit ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task { await play() }
    }

    @MainActor private func play() async {
        guard LaunchGlowSpec.plays(hasPlayed: Self.hasPlayed, reduceMotion: reduceMotion, still: MotionEnv.still) else { return }
        Self.hasPlayed = true
        try? await Task.sleep(nanoseconds: UInt64(LaunchGlowSpec.delay * 1_000_000_000))
        withAnimation(.easeInOut(duration: LaunchGlowSpec.rise)) { lit = true }
        try? await Task.sleep(nanoseconds: UInt64(LaunchGlowSpec.rise * 1_000_000_000))
        withAnimation(.easeInOut(duration: LaunchGlowSpec.fall)) { lit = false }
    }
}

// MARK: - Screenshots

#if DEBUG
/// Debug builds only: loading, held still for PR screenshots (`-LoreShotScreen <name>`).
/// - `loading-feed`, `loading-explore`: a slow load, the route drawn and its line under it.
/// - `loading-launch`: the feed's first moment: the period lit, and nothing else new.
enum LoadingShots {
    static let screens: Set<String> = {
        let base = ["loading-feed", "loading-explore", "loading-launch"]
        return Set(base + base.map { $0 + "-dark" })
    }()

    /// On the real tabs, as Feed is.
    static func showsTabs(_ screen: String) -> Bool {
        screens.contains(screen) && !screen.hasPrefix("loading-explore")
    }

    static let isOn: Bool = screens.contains(ScreenshotHarness.screen ?? "")
    static let isLaunch: Bool = isOn && (ScreenshotHarness.screen ?? "").hasPrefix("loading-launch")
}

struct LoadingShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @StateObject private var explore = ExploreModel()

    var body: some View {
        if name.hasPrefix("loading-explore") {
            VStack(spacing: 0) {
                ExploreView(model: model, explore: explore, loads: false)
                TabBarView(tab: .explore, onTab: { _ in }, onAdd: {})
            }
            .modifier(TabSkyHost(following: 5))
        } else if !auth.isLoggedIn {
            // The real tabs, on a feed whose first load never comes back (`FeedView.loadFirstPage`).
            // Signed out only: signed in, it would load that account's nights.
            RootView(auth: auth)
        }
    }
}
#endif
