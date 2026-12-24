import SwiftUI
import UIKit
import Combine
import LoreCore

// Explore's pull-up panel (Noah, Dec 23). It has two places, low over the map and the whole
// screen, and one finger moves it and scrolls its list as one thing (`ExplorePanelRules`).
//
// The panel is laid out once at its full height and only slid up and down, and what moves is a
// few view modifiers watching `ExplorePanelMotion`: a drag rebuilds no list and touches no map.

// MARK: - Where the panel is

/// The panel's height, on every frame. Explore keeps it without observing it.
@MainActor
final class ExplorePanelMotion: ObservableObject {
    enum Event { case settling(ExploreDetent), pulledClosed, grabbed }

    /// Points up from the tab bar.
    @Published private(set) var height: Double = 0
    private(set) var bounds: ExplorePanelBounds?
    private(set) var detent: ExploreDetent
    /// Whether it is on its way somewhere by itself.
    private(set) var isSettling = false
    let events = PassthroughSubject<Event, Never>()
    var reduceMotion = false
    /// How many times it locked into a new place, each with one tick.
    private(set) var locks = 0
    /// The browsing list's scroll view.
    weak var list: ExplorePanelScrollProbe.ProbeView?

    private var locked: ExploreDetent
    /// The height the finger asks for, while there's one on the panel.
    private var asked: Double?
    /// This drag has moved the panel, not only the list.
    private var dragged = false
    private var spring = ExplorePanelSpring(position: 0)
    private var link: CADisplayLink?
    /// A scroll view kept still until the panel has settled.
    private weak var held: ExplorePanelScrollProbe.ProbeView?
    /// Screenshots: stopped this far up (0 to 1), as under a finger.
    private let stoppedAt: Double?

    init(detent: ExploreDetent = .low, stoppedAt: Double? = nil) {
        self.detent = detent
        self.locked = detent
        self.stoppedAt = stoppedAt
    }

    private var target: Double {
        guard let bounds else { return 0 }
        return detent == .full ? bounds.full : bounds.low
    }

    // MARK: Without a finger

    /// The panel's sizes were measured or changed (the first time it's simply there).
    func place(_ new: ExplorePanelBounds) {
        let first = bounds == nil
        bounds = new
        if let stoppedAt {
            height = new.low + (new.full - new.low) * stoppedAt
        } else if asked != nil {
            return
        } else if first || reduceMotion {
            arrive()
        } else if abs(target - height) >= 0.5 {
            settle(velocity: isSettling ? spring.velocity : 0)
        }
    }

    /// A tap or VoiceOver asked for a place, or something opened that needs the map.
    func go(to new: ExploreDetent) {
        guard new != detent else { return }
        detent = new
        events.send(.settling(new))
        if new == .low { list?.scrollToTop(animated: !reduceMotion) }
        guard bounds != nil, asked == nil else { return }
        if reduceMotion { arrive() } else { settle(velocity: isSettling ? spring.velocity : 0) }
    }

    /// The handle: up from low, down from the whole screen.
    func toggle() {
        guard let bounds, !bounds.closes else { return }
        go(to: detent == .low ? .full : .low)
    }

    // MARK: Under a finger

    func grab() {
        guard let bounds, stoppedAt == nil else { return }
        stopLink()
        asked = ExplorePanelRules.asked(height, bounds: bounds)
        dragged = false
        events.send(.grabbed)
    }

    /// The finger moved `dy` (down is positive) with the list `offset` from its top. Says where the
    /// list belongs, and whether to keep it there; nil leaves the list to scroll by itself.
    func drag(_ dy: Double, offset: Double = 0) -> (offset: Double, hold: Bool)? {
        guard let bounds, let from = asked else { return nil }
        let to = ExplorePanelRules.move(.init(height: from, offset: offset), dy: dy, full: bounds.full)
        guard to.height != from else { return nil }
        asked = to.height
        dragged = true
        height = ExplorePanelRules.shown(to.height, bounds: bounds)
        return (offset: to.offset, hold: to.height < bounds.full)
    }

    /// The finger lifted at `velocity` (up is positive). `scroll` is what it was on: it's kept
    /// still until the panel is in its place, unless the panel is already there.
    func release(velocity: Double, scroll: ExplorePanelScrollProbe.ProbeView? = nil) {
        guard let bounds, asked != nil else { return }
        asked = nil
        // Only the list moved, or the panel was caught on its way: it goes on to its place.
        guard dragged else {
            if abs(target - height) >= 0.5 { settle(velocity: 0) } else { arrive() }
            return
        }
        dragged = false
        if bounds.closes {
            held = scroll
            settle(velocity: velocity)
            if ExplorePanelRules.closes(height: height, velocity: velocity, low: bounds.low) { events.send(.pulledClosed) }
            return
        }
        let new = ExplorePanelRules.settles(height: height, velocity: velocity, low: bounds.low, full: bounds.full)
        if new != detent {
            detent = new
            events.send(.settling(new))
        }
        if abs(target - height) < 0.5 { return arrive(releasing: scroll) }
        held = scroll
        if new == .low, scroll !== list { list?.scrollToTop(animated: !reduceMotion) }
        settle(velocity: velocity)
    }

    // MARK: The spring

    private func settle(velocity: Double) {
        spring = ExplorePanelSpring(position: height, velocity: velocity)
        isSettling = true
        guard link == nil else { return }
        let new = CADisplayLink(target: ExplorePanelTicker(self), selector: #selector(ExplorePanelTicker.tick(_:)))
        new.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        new.add(to: .main, forMode: .common)
        link = new
    }

    /// One frame of the spring.
    func advance(_ dt: Double) {
        guard isSettling else { return }
        let there = spring.advance(to: target, dt: min(max(dt, 0), 1.0 / 30))
        if there { return arrive() }
        height = spring.position
        // Felt as it reaches its place, not after the last half point.
        if abs(target - height) < 8 { lock() }
    }

    private func arrive(releasing scroll: ExplorePanelScrollProbe.ProbeView? = nil) {
        stopLink()
        if height != target { height = target }
        scroll?.release(stopping: false)
        held?.release(stopping: true)
        held = nil
        lock()
    }

    /// One tick for each new place; an open night has no places of its own.
    private func lock() {
        guard let bounds, !bounds.closes, locked != detent else { return }
        locked = detent
        locks += 1
        FaceliftHaptics.play(.open)
    }

    private func stopLink() {
        isSettling = false
        link?.invalidate()
        link = nil
    }

    /// Explore left the screen: nothing keeps ticking.
    func stop() {
        guard isSettling else { return }
        arrive()
    }
}

/// The display link's target: a link keeps its target alive, so it isn't the panel itself.
@MainActor
private final class ExplorePanelTicker: NSObject {
    weak var motion: ExplorePanelMotion?

    init(_ motion: ExplorePanelMotion) { self.motion = motion }

    @objc func tick(_ link: CADisplayLink) {
        guard let motion else { return link.invalidate() }
        motion.advance(link.targetTimestamp - link.timestamp)
    }
}

// MARK: - The finger

/// Behind the content of a scroll view in the panel: listens to its pan, moves the panel with it,
/// and keeps the content still while the panel is what moves. (SwiftUI's own gestures can't hand
/// one finger from a panel to a scroll view on iOS 17.)
struct ExplorePanelScrollProbe: UIViewRepresentable {
    let motion: ExplorePanelMotion
    /// The browsing list, rather than an open night.
    let isList: Bool

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.motion = motion
        if isList { motion.list = view }
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {}

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) { view.detach() }

    @MainActor
    final class ProbeView: UIView {
        weak var motion: ExplorePanelMotion?
        private(set) weak var scrollView: UIScrollView?
        private var watch: NSKeyValueObservation?
        /// Where the content is kept while the panel moves.
        private var hold: Double?
        /// The offset before the finger's latest move.
        private var offset = 0.0
        private var translation = 0.0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let found = ancestor as? UIScrollView else { return }
            scrollView = found
            offset = current
            found.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
            watch = found.observe(\.contentOffset) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.scrolled()
                }
            }
        }

        func detach() {
            scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
            watch?.invalidate()
            watch = nil
            hold = nil
            scrollView = nil
        }

        /// How far the content is from its top, never less than 0 (a bounce).
        private var current: Double {
            guard let s = scrollView else { return 0 }
            return max(0, Double(s.contentOffset.y + s.adjustedContentInset.top))
        }

        private func move(to offset: Double) {
            guard let s = scrollView else { return }
            let y = CGFloat(offset) - s.adjustedContentInset.top
            if abs(s.contentOffset.y - y) > 0.01 { s.contentOffset.y = y }
        }

        private func scrolled() {
            if let hold { return move(to: hold) }
            if scrollView?.panGestureRecognizer.state == .possible { offset = current }
        }

        /// The panel is in its place: the content scrolls again. `stopping`: without what's left of
        /// the flick that moved the panel.
        func release(stopping: Bool) {
            hold = nil
            if stopping, let s = scrollView { s.setContentOffset(s.contentOffset, animated: false) }
            offset = current
        }

        func scrollToTop(animated: Bool) {
            guard let s = scrollView, current > 0 else { return }
            hold = nil
            s.setContentOffset(CGPoint(x: s.contentOffset.x, y: -s.adjustedContentInset.top), animated: animated)
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            guard let motion else { return }
            switch pan.state {
            case .began:
                translation = 0
                hold = nil
                motion.grab()
                follow(pan, motion)
            case .changed:
                follow(pan, motion)
            case .ended, .cancelled, .failed:
                let velocity = pan.state == .ended ? -Double(pan.velocity(in: window).y) : 0
                // The panel takes the flick, so the content doesn't also run on.
                if hold != nil, let s = scrollView { s.setContentOffset(s.contentOffset, animated: false) }
                motion.release(velocity: velocity, scroll: self)
                offset = current
            default:
                break
            }
        }

        /// The scroll view has already moved its content for this touch: either that stands, or the
        /// panel takes the move and the content is put where it belongs.
        private func follow(_ pan: UIPanGestureRecognizer, _ motion: ExplorePanelMotion) {
            let now = Double(pan.translation(in: window).y)
            let dy = now - translation
            translation = now
            // Nothing moved (sideways, or a second finger): what holds still holds.
            guard dy != 0 else { return }
            if let to = motion.drag(dy, offset: offset) {
                hold = nil
                move(to: to.offset)
                hold = to.hold ? to.offset : nil
            } else {
                hold = nil
            }
            offset = current
        }
    }
}

/// The strip around the handle, which isn't in a scroll view: drag it or tap it.
private struct ExplorePanelGrip: UIViewRepresentable {
    let motion: ExplorePanelMotion

    func makeUIView(context: Context) -> GripView { GripView(motion) }
    func updateUIView(_ view: GripView, context: Context) {}

    final class GripView: UIView {
        private weak var motion: ExplorePanelMotion?
        private var translation = 0.0

        init(_ motion: ExplorePanelMotion) {
            self.motion = motion
            super.init(frame: .zero)
            backgroundColor = .clear
            addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(panned(_:))))
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { return nil }

        @objc private func tapped() { motion?.toggle() }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            guard let motion else { return }
            // In the window: this view moves with the finger.
            let now = Double(pan.translation(in: window).y)
            switch pan.state {
            case .began:
                translation = 0
                motion.grab()
                fallthrough
            case .changed:
                _ = motion.drag(now - translation)
                translation = now
            case .ended:
                motion.release(velocity: -Double(pan.velocity(in: window).y))
            case .cancelled, .failed:
                motion.release(velocity: 0)
            default:
                break
            }
        }
    }
}

// MARK: - What moves

/// The panel's page: rounded over the map, then square and up behind the search bar and the status
/// bar as it reaches the top.
struct ExplorePanelShape: Shape {
    var top: CGFloat
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let y = min(max(top, 0), rect.height)
        let box = CGRect(x: rect.minX, y: rect.minY + y, width: rect.width, height: rect.height - y)
        return UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous).path(in: box)
    }
}

/// Cuts a still, full-screen page to the panel's shape, so the star trails never move or redraw
/// with it.
private struct ExplorePanelPage: ViewModifier {
    @ObservedObject var motion: ExplorePanelMotion
    let total: CGFloat
    let safeTop: CGFloat

    private var shape: ExplorePanelShape {
        guard let b = motion.bounds else { return ExplorePanelShape(top: total + safeTop, radius: 0) }
        let cover = CGFloat(ExplorePanelRules.coverage(height: motion.height, ceiling: b.ceiling, approach: b.approach))
        let over = safeTop + total - CGFloat(b.ceiling)
        return ExplorePanelShape(top: safeTop + total - CGFloat(motion.height) - over * cover,
                                 radius: Facelift.Radius.cardLarge * (1 - cover))
    }

    func body(content: Content) -> some View {
        content
            .clipShape(shape)
            .background { shape.fill(Theme.background).shadow(color: .black.opacity(0.3), radius: 16, y: -2) }
    }
}

/// Slides the panel's content to its height.
private struct ExplorePanelSlide: ViewModifier {
    @ObservedObject var motion: ExplorePanelMotion
    let total: CGFloat

    func body(content: Content) -> some View {
        content.offset(y: total - CGFloat(motion.height))
    }
}

/// The locate button and the map's legend sit on the panel's edge, and fade as it covers the map.
struct ExplorePanelRider: ViewModifier {
    @ObservedObject var motion: ExplorePanelMotion

    func body(content: Content) -> some View {
        let shown = motion.bounds.map { ExplorePanelRules.riderOpacity(height: motion.height, low: $0.low) } ?? 0
        content
            .offset(y: -CGFloat(motion.height))
            .opacity(shown)
            .allowsHitTesting(shown > 0.5)
    }
}

// MARK: - The panel

enum ExplorePanelHandle {
    /// The handle's strip, above what scrolls.
    static let height: CGFloat = 19
}

struct ExplorePanelView<Browse: View, Night: View>: View {
    let motion: ExplorePanelMotion
    let bounds: ExplorePanelBounds
    /// The map's height, down to the tab bar, and the status bar above it.
    let total: CGFloat
    let safeTop: CGFloat
    let detent: ExploreDetent
    @ViewBuilder let browse: Browse
    /// An open night or neighbourhood, over the browsing list, which keeps its place under it.
    @ViewBuilder let night: Night

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var nightOpen: Bool { bounds.closes }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                .frame(height: total)
                .background(alignment: .bottom) {
                    // Solid: at 97% the map's names showed through behind the words.
                    TabSkyGround(tab: .explore, edges: [])
                        .frame(height: total + safeTop)
                        .modifier(ExplorePanelPage(motion: motion, total: total, safeTop: safeTop))
                }
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                handle.zIndex(1)
                ZStack(alignment: .top) {
                    ScrollView {
                        browse.background(ExplorePanelScrollProbe(motion: motion, isList: true))
                    }
                    .scrollBounceBehavior(.always)
                    .scrollDisabled(nightOpen)
                    .frame(height: max(0, CGFloat(bounds.ceiling) - ExplorePanelHandle.height))
                    .opacity(nightOpen ? 0 : 1)
                    .allowsHitTesting(!nightOpen)
                    .accessibilityHidden(nightOpen)
                    if nightOpen {
                        ScrollView {
                            night.background(ExplorePanelScrollProbe(motion: motion, isList: false))
                        }
                        .scrollBounceBehavior(.always)
                        .frame(height: max(0, CGFloat(bounds.low) - ExplorePanelHandle.height))
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: nightOpen)
            }
            .accessibilityAction(named: Text(detent == .low ? "Show more" : "Show less")) { motion.toggle() }
            .modifier(ExplorePanelSlide(motion: motion, total: total))
            .frame(height: total, alignment: .top)
            // Nothing shows through the tab bar.
            .clipped()
        }
        .onChange(of: reduceMotion, initial: true) { _, on in motion.reduceMotion = on }
        .onDisappear { motion.stop() }
    }

    private var handle: some View {
        ExplorePanelGrip(motion: motion)
            .frame(height: ExplorePanelHandle.height)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            .overlay(alignment: .top) {
                Capsule().fill(Theme.textSecondary.opacity(0.4)).frame(width: 36, height: 5)
                    .padding(.top, Theme.spaceSM)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlay {
                // A whole 44 pt to tap, around a handle that looks as small as ever.
                ExplorePanelGrip(motion: motion)
                    .frame(width: 120, height: Facelift.minTarget)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(detent == .low ? "Show more" : "Show less")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { motion.toggle() }
                    .accessibilityIdentifier("explore.handle")
                    // An open night has its ✕.
                    .accessibilityHidden(nightOpen)
            }
    }
}

/// The way back to the map from the whole screen, beside the search bar and as tall. It floated over
/// the list, on top of a row's words.
struct ExploreMapButton: View {
    /// Where the time control needs the room.
    var iconOnly = false
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous) }

    /// Only the picture at the accessibility sizes, so the search bar keeps its word.
    @ViewBuilder private var label: some View {
        if iconOnly || typeSize.isAccessibilitySize {
            Image(systemName: "map")
        } else {
            Label("Map", systemImage: "map")
        }
    }

    var body: some View {
        Button(action: action) {
            label
                .font(.body.weight(.semibold))
                .foregroundColor(Theme.text)
                .lineLimit(1)
                .fixedSize()
                // The search bar keeps the rest of the row at every text size.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal, Theme.spaceMD)
                .frame(minHeight: Facelift.minTarget, maxHeight: .infinity)
                .background(Theme.surface, in: shape)
                .overlay(shape.stroke(Theme.border))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Map")
        .accessibilityHint("Lowers the list")
        .accessibilityIdentifier("explore.map")
    }
}

/// How far back Explore looks, beside the search bar and as tall: the time that's on the map, and a menu
/// of the others.
struct ExploreTimeButton: View {
    let window: ExploreTimeWindow
    /// On the narrowest screens, beside the Map button.
    var iconOnly = false
    let onPick: (ExploreTimeWindow) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous) }
    private var picked: Binding<ExploreTimeWindow> { Binding(get: { window }, set: { onPick($0) }) }

    /// Only the picture at the accessibility sizes, so the search bar keeps its word.
    @ViewBuilder private var label: some View {
        if iconOnly || typeSize.isAccessibilitySize {
            Image(systemName: "calendar")
        } else {
            HStack(spacing: 6) {
                Text(window.title)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundColor(Theme.textSecondary)
            }
        }
    }

    var body: some View {
        Menu {
            Picker(ExplorePeekCopy.timeLabel, selection: picked) {
                ForEach(ExploreTimeWindow.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            label
                .font(.subheadline.weight(.semibold))
                .foregroundColor(Theme.text)
                .lineLimit(1)
                .fixedSize()
                // The search bar keeps the rest of the row at every text size.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.horizontal, Theme.spaceMD)
                .frame(minHeight: Facelift.minTarget, maxHeight: .infinity)
                .background(Theme.surface, in: shape)
                .overlay(shape.stroke(Theme.border))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                .contentShape(shape)
        }
        .accessibilityLabel(ExplorePeekCopy.timeLabel)
        .accessibilityValue(window.title)
        .accessibilityIdentifier("explore.time")
    }
}
