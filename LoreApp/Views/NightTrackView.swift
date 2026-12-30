import SwiftUI
import UIKit
import LoreCore

// Changing when a stop was by dragging its dot along the night: `TimeStepper` on a stop's card, and
// `LogNightRibbon` over Log a night. The rules (quarter hours, how far a night reaches, the night
// sliding by at an end) are LoreCore's `NightTrackDrag`.

// MARK: - A stop's time

/// A stop's time: a dot on the night, dragged or tapped to when it was, with the time in a bubble over
/// it. The night's other stops are small quiet dots, to put this one before or after them. The new
/// time is set when the finger lifts, so the list never reorders under it. Tapping the bubble opens
/// the system's time picker, for an exact time. For VoiceOver it's one adjustable element (swipe up /
/// down for ±15 min), and activating it opens the picker.
struct TimeStepper: View {
    @Binding var minutes: Int
    /// The stop's name, for VoiceOver: "Westlight time".
    var stopName: String = ""
    /// False for a stop saved with no time: it says so until the time is moved.
    var hasTime: Bool = true
    /// When the night's other stops were.
    var others: [Int] = []
    /// A stop from the morning after (`MatchedStop.isNextDay`): it stays past the night's end.
    var morningAfter: Bool = false
    @StateObject private var driver = NightTrackDriver()
    @State private var picking = false
    @State private var picked = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.nightTrackHold) private var hold

    static let inset: CGFloat = 16
    private static let lineHeight: CGFloat = 26

    private var key: Int { morningAfter ? minutes + 24 * 60 : nightTimelineKey(minutes) }
    private var otherKeys: [Int] { others.map(nightTimelineKey) }
    private var restingLayout: NightRibbonLayout { .evening(keys: otherKeys + [key]) }

    var body: some View {
        let layout = driver.drag?.layout ?? restingLayout
        let at = driver.drag?.position ?? layout.position(key: key)
        VStack(spacing: 0) {
            NightTrackSpot(at: at, inset: Self.inset) { bubble }
                .frame(minHeight: 36)
                .overlay {
                    NightTrackTouch(inset: Self.inset, onTap: tapBubble, onDrag: dragged)
                }
            VStack(spacing: 2) {
                line(layout, at: at).frame(height: Self.lineHeight)
                hours(layout)
            }
            .frame(minHeight: Theme.minTarget, alignment: .top)
            .overlay {
                NightTrackTouch(inset: Self.inset, onTap: tapLine, onDrag: dragged)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(timeAdjustLabel(stopName: stopName))
        .accessibilityValue(stopTimeLabel(minutes, hasTime: hasTime))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: minutes = steppedTime(minutes, by: timeStepMinutes)
            case .decrement: minutes = steppedTime(minutes, by: -timeStepMinutes)
            @unknown default: break
            }
        }
        .accessibilityAction { openPicker() }
        .onChange(of: picking) { _, open in
            if !open { set(NightTrackClock.minutes(picked)) }
        }
        .onAppear {
            guard let hold else { return }
            driver.begin(newDrag(touch: layout.position(key: key)), at: hold.to)
        }
        .onDisappear { driver.end() }
    }

    // MARK: Drawing

    private var label: String {
        if let drag = driver.drag { return fullClockLabel(drag.minutes) }
        return stopTimeLabel(minutes, hasTime: hasTime)
    }

    private var bubble: some View {
        NightTrackBubble(time: label, held: driver.drag != nil)
            .popover(isPresented: $picking) {
                DatePicker("Time", selection: $picked, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .padding(Theme.spaceSM)
                    .presentationCompactAdaptation(.popover)
            }
    }

    private func line(_ layout: NightRibbonLayout, at: Double) -> some View {
        GeometryReader { geo in
            let w = geo.size.width - Self.inset * 2
            let y = geo.size.height / 2
            let shown = otherKeys.filter { layout.covers(key: $0) }.map { layout.position(key: $0) }
            let first = min(at, shown.min() ?? at)
            let last = max(at, shown.max() ?? at)
            ZStack(alignment: .topLeading) {
                Capsule().fill(LN.line)
                    .frame(width: max(0, w), height: 3)
                    .position(x: geo.size.width / 2, y: y)
                Capsule().fill(LN.gradient)
                    .frame(width: max(0, w * CGFloat(last - first)), height: 5)
                    .position(x: Self.inset + w * CGFloat((first + last) / 2), y: y)
                ForEach(Array(shown.enumerated()), id: \.offset) { _, other in
                    Circle().fill(LN.text2)
                        .frame(width: 8, height: 8)
                        .position(x: Self.inset + w * CGFloat(other), y: y)
                }
                dot.position(x: Self.inset + w * CGFloat(at), y: y)
            }
        }
    }

    /// Hollow for a stop with no time yet.
    private var dot: some View {
        let held = driver.drag != nil
        let timed = hasTime || held
        return Circle()
            .fill(timed ? AnyShapeStyle(LN.gradient) : AnyShapeStyle(LN.card))
            .overlay(Circle().strokeBorder(timed ? LN.pinRing : LN.text2, lineWidth: 2))
            .frame(width: 22, height: 22)
            .shadow(color: LN.g1.opacity(timed ? 0.7 : 0), radius: held ? 9 : 4)
            .scaleEffect(held && !reduceMotion ? 1.2 : 1)
    }

    private func hours(_ layout: NightRibbonLayout) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(layout.ticks(atMost: typeSize.isAccessibilitySize ? 2 : 6), id: \.key) { tick in
                NightTrackSpot(at: tick.fraction, inset: Self.inset) {
                    Text(tick.label).lnMono(10).foregroundColor(LN.text2).fixedSize()
                }
            }
        }
    }

    // MARK: Touches

    private func newDrag(touch: Double) -> NightTrackDrag {
        NightTrackDrag(key: key, layout: restingLayout, touch: touch,
                       last: morningAfter ? NightTrackDrag.latestMorningAfter : NightTrackDrag.latest)
    }

    private func dragged(_ phase: NightTrackTouch.Phase) {
        switch phase {
        case .began(let start, let now):
            driver.begin(newDrag(touch: start), at: now)
        case .moved(let now):
            driver.move(to: now)
        case .ended:
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                if let drag = driver.end() { set(drag.minutes) }
            }
        case .cancelled:
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { _ = driver.end() }
        }
    }

    /// A tap on the night moves the dot there. One on the dot itself leaves it.
    private func tapLine(_ touch: Double) {
        let layout = restingLayout
        guard abs(layout.position(key: key) - touch) > 0.04 else { return }
        // Picked up from its own place and put down at the finger's.
        var drag = newDrag(touch: layout.position(key: key))
        guard drag.move(to: min(1, max(0, touch))) else { return }
        FaceliftHaptics.selection()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { set(drag.minutes) }
    }

    private func tapBubble(_ touch: Double) {
        guard abs(restingLayout.position(key: key) - touch) < 0.3 else { return }
        openPicker()
    }

    private func openPicker() {
        picked = NightTrackClock.date(minutes)
        picking = true
    }

    private func set(_ new: Int) {
        if new != minutes { minutes = new }
    }
}

/// Under the time of the night's last stop: "Left around 1:30 AM", or a quiet "Add when you left". A tap
/// opens the system's time picker, which can also take it off.
struct StopLeftRow: View {
    @Binding var left: Int?
    /// When the stop started: leaving is after it.
    let start: Int
    var stopName: String = ""
    @State private var picking = false
    @State private var picked = Date()
    /// What the picker opened on. Closing it on that adds nothing, unless it's closed with Done.
    @State private var opened = 0
    @State private var done = false

    private var shown: Int? { NightEnd.kept(left, after: start) }
    private var choice: Int? { NightEnd.kept(NightTrackClock.minutes(picked), after: start) }

    var body: some View {
        Button(action: open) {
            Text(shown.map(NightEnd.line) ?? NightEnd.add)
                .font(Theme.caption).fontWeight(shown == nil ? .regular : .semibold)
                .foregroundColor(shown == nil ? Theme.textSecondary : Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .minTapTarget(alignment: .leading)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel((shown.map(NightEnd.line) ?? NightEnd.add) + (stopName.isEmpty ? "" : ", \(stopName)"))
        .accessibilityHint("Opens a time picker")
        .accessibilityIdentifier("stop.left")
        .popover(isPresented: $picking) { picker }
        .onChange(of: picking) { _, open in
            guard !open, done || NightTrackClock.minutes(picked) != opened, let choice else { return }
            left = choice
        }
    }

    private var picker: some View {
        VStack(spacing: 0) {
            DatePicker("When you left", selection: $picked, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
            if choice == nil {
                Text(NightEnd.tooEarly).font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            HStack {
                if shown != nil {
                    Button("Clear", action: clear).foregroundColor(Theme.textSecondary)
                        .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                }
                Spacer(minLength: Theme.spaceMD)
                Button("Done") { done = true; picking = false }
                    .fontWeight(.semibold).foregroundColor(Theme.accent)
                    .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                    .disabled(choice == nil)
            }
            .font(Theme.body)
            .padding(.horizontal, Theme.spaceSM)
        }
        .padding(Theme.spaceSM)
        .presentationCompactAdaptation(.popover)
    }

    private func open() {
        opened = shown ?? steppedTime(start, by: 60)
        picked = NightTrackClock.date(opened)
        done = false
        picking = true
    }

    private func clear() {
        left = nil
        // Closing the picker sets nothing now.
        opened = NightTrackClock.minutes(picked)
        picking = false
    }
}

/// A time of day for the system's picker, on a day with no clock change.
enum NightTrackClock {
    static func date(_ minutes: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: minutes / 60, minute: minutes % 60))
            ?? Date()
    }

    static func minutes(_ date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

// MARK: - The ribbon on Log a night

/// The ribbon over Log a night, with dots that can be dragged: the stop's name and time show over the
/// finger, and the stops under it and on the map trade places as it passes another.
struct LogNightRibbon: View {
    @Binding var stops: [StopDraft]
    /// Pins dropped so far (`NightRibbonView.shown`). Nothing drags until they're all down.
    var shown: Int? = nil
    @StateObject private var driver = NightTrackDriver()
    @State private var heldId: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.nightTrackHold) private var hold

    private var ordered: [StopDraft] { Self.inOrder(stops) }

    private static func inOrder(_ stops: [StopDraft]) -> [StopDraft] {
        stops.sorted { nightTimelineKey($0.timeMinutes) < nightTimelineKey($1.timeMinutes) }
    }

    private var restingLayout: NightRibbonLayout { .evening(keys: stops.map { nightTimelineKey($0.timeMinutes) }) }

    var body: some View {
        let night = ordered
        let drag = driver.drag
        let held = drag == nil ? nil : night.firstIndex { $0.tmpId == heldId }
        NightRibbonView(stops: night.map { NightRibbonStop(name: $0.name, minutes: $0.timeMinutes) },
                        shown: shown, highlight: held,
                        span: stops.isEmpty ? nil : (drag?.layout ?? restingLayout),
                        heldAt: held == nil ? nil : drag?.position)
            // Under the finger it moves at once; only letting go is animated.
            .transaction { if driver.drag != nil { $0.animation = nil } }
            .overlay {
                NightTrackTouch(inset: NightRibbonView.inset, canBegin: { nearest($0) != nil }, onDrag: dragged)
            }
            .overlay(alignment: .top) {
                if let drag, let held {
                    NightTrackSpot(at: drag.position, inset: NightRibbonView.inset, margin: LN.barEdge) {
                        NightTrackBubble(name: night[held].name, time: fullClockLabel(drag.minutes), held: true)
                    }
                    // Over the hour labels, clear of the dot.
                    .alignmentGuide(.top) { $0[.bottom] - 15 }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .onAppear {
                if let hold { begin(at: hold.from, now: hold.to) }
            }
            .onDisappear { driver.end() }
    }

    private func nearest(_ touch: Double) -> StopDraft? {
        guard shown == nil else { return nil }
        let night = ordered
        let keys = night.map { nightTimelineKey($0.timeMinutes) }
        return NightTrackDrag.nearest(to: touch, keys: keys, layout: restingLayout).map { night[$0] }
    }

    private func begin(at start: Double, now: Double) {
        guard let stop = nearest(start) else { return }
        heldId = stop.tmpId
        let drag = NightTrackDrag(key: nightTimelineKey(stop.timeMinutes), layout: restingLayout, touch: start)
        driver.begin(drag, at: now) { reorder(to: $0) }
    }

    private func dragged(_ phase: NightTrackTouch.Phase) {
        switch phase {
        case .began(let start, let now):
            begin(at: start, now: now)
        case .moved(let now):
            driver.move(to: now)
        case .ended:
            finish { $0.minutes }
        case .cancelled:
            finish { steppedTime($0.origin, by: 0) }
        }
    }

    private func finish(_ minutes: (NightTrackDrag) -> Int) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            guard let drag = driver.end() else { return }
            set(minutes(drag))
            heldId = nil
        }
    }

    /// Past another stop, the night's order changes there and then. Otherwise the time waits for the
    /// finger to lift: every change to a stop saves the draft.
    private func reorder(to minutes: Int) {
        guard let i = stops.firstIndex(where: { $0.tmpId == heldId }) else { return }
        var next = stops
        next[i].timeMinutes = minutes
        guard Self.inOrder(next).map(\.tmpId) != ordered.map(\.tmpId) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { set(minutes) }
    }

    private func set(_ minutes: Int) {
        guard let i = stops.firstIndex(where: { $0.tmpId == heldId }), stops[i].timeMinutes != minutes else { return }
        stops[i].timeMinutes = minutes
    }
}

// MARK: - Shared parts

/// The drag under way, its haptic, and the night sliding by while a finger is held at an end.
@MainActor
final class NightTrackDriver: ObservableObject {
    @Published private(set) var drag: NightTrackDrag?
    private var onChange: (Int) -> Void = { _ in }
    private var sliding: Task<Void, Never>?

    /// Seconds held at an end before the night slides, and between quarter hours after that.
    static let slideDelay = 0.35
    static let slideGap = 0.14

    /// `onChange` gets the new time of day each time it changes.
    func begin(_ drag: NightTrackDrag, at touch: Double, onChange: @escaping (Int) -> Void = { _ in }) {
        end()
        self.onChange = onChange
        self.drag = drag
        move(to: touch)
    }

    func move(to touch: Double) {
        guard var next = drag else { return }
        let changed = next.move(to: touch)
        drag = next
        if changed { ticked(next) }
        followEdge()
    }

    /// The drag as it was let go, or nil if there was none.
    @discardableResult
    func end() -> NightTrackDrag? {
        sliding?.cancel()
        sliding = nil
        onChange = { _ in }
        guard let last = drag else { return nil }
        drag = nil
        return last
    }

    private func ticked(_ drag: NightTrackDrag) {
        FaceliftHaptics.selection()
        onChange(drag.minutes)
    }

    private func followEdge() {
        guard let drag, drag.edge != 0 else {
            sliding?.cancel()
            sliding = nil
            return
        }
        guard sliding == nil else { return }
        sliding = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.slideDelay))
            while !Task.isCancelled {
                guard let self, var next = self.drag else { return }
                let before = next.key
                guard next.slide() else { return }
                self.drag = next
                if next.key != before { self.ticked(next) }
                try? await Task.sleep(for: .seconds(Self.slideGap))
            }
        }
    }
}

/// The time over the dot ("9:15 PM"), in the gradient while it's held; on the ribbon, after the stop's
/// name.
private struct NightTrackBubble: View {
    var name: String? = nil
    let time: String
    let held: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let name { Text(name).lineLimit(1) }
            Text(time).monospacedDigit().fixedSize()
        }
        .ln(14, .semibold)
        .foregroundColor(held ? LN.ink : LN.pink)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(Capsule().fill(held ? AnyShapeStyle(LN.gradient) : AnyShapeStyle(LN.pinkWash)))
        .contentShape(Capsule())
    }
}

/// Puts one view on the night's line, centred at `at` (0...1) and never past the edges.
struct NightTrackSpot: Layout {
    var at: Double
    var inset: CGFloat
    /// How close to the edges it may come.
    var margin: CGFloat = 0

    var animatableData: Double {
        get { at }
        set { at = newValue }
    }

    private func size(_ view: LayoutSubview, width: CGFloat?) -> CGSize {
        let ideal = view.sizeThatFits(.unspecified)
        guard let width, ideal.width > width - margin * 2 else { return ideal }
        return view.sizeThatFits(ProposedViewSize(width: max(0, width - margin * 2), height: nil))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let own = size(view, width: proposal.width)
        return CGSize(width: proposal.width ?? own.width, height: own.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        let own = size(view, width: bounds.width)
        let center = inset + (bounds.width - inset * 2) * CGFloat(at)
        let rightmost = bounds.width - margin - own.width
        let x = max(margin, min(rightmost, center - own.width / 2))
        view.place(at: CGPoint(x: bounds.minX + x, y: bounds.midY - own.height / 2), anchor: .topLeading,
                   proposal: ProposedViewSize(width: own.width, height: own.height))
    }
}

/// Sideways drags and taps along the night. UIKit's own recognizers, so an up or down drag that starts
/// here fails at once and goes to the page (or the sheet), a sideways one never moves either, and the
/// swipe back from the screen's edge still wins.
struct NightTrackTouch: UIViewRepresentable {
    /// Places along the line, 0...1; outside that past its ends.
    enum Phase {
        case began(start: Double, now: Double)
        case moved(Double)
        case ended
        case cancelled
    }

    /// From the view's edges to the line's ends.
    let inset: CGFloat
    var canBegin: (Double) -> Bool = { _ in true }
    /// Nil leaves taps alone.
    var onTap: ((Double) -> Void)? = nil
    let onDrag: (Phase) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        if onTap != nil {
            view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator,
                                                             action: #selector(Coordinator.tapped(_:))))
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.touch = self }

    /// Whether a drag that has gone this far is along the night, not up or down the page.
    static func isSideways(_ moved: CGPoint) -> Bool { abs(moved.x) > abs(moved.y) }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var touch: NightTrackTouch

        init(_ touch: NightTrackTouch) { self.touch = touch }

        private func place(_ x: CGFloat, in view: UIView) -> Double {
            Double((x - touch.inset) / max(1, view.bounds.width - touch.inset * 2))
        }

        /// Where the finger landed, before it moved far enough to be a drag.
        private func start(_ pan: UIPanGestureRecognizer, in view: UIView) -> Double {
            place(pan.location(in: view).x - pan.translation(in: view).x, in: view)
        }

        @objc func panned(_ pan: UIPanGestureRecognizer) {
            guard let view = pan.view else { return }
            let now = place(pan.location(in: view).x, in: view)
            switch pan.state {
            case .began: touch.onDrag(.began(start: start(pan, in: view), now: now))
            case .changed: touch.onDrag(.moved(now))
            case .ended: touch.onDrag(.ended)
            case .cancelled, .failed: touch.onDrag(.cancelled)
            default: break
            }
        }

        @objc func tapped(_ tap: UITapGestureRecognizer) {
            guard let view = tap.view else { return }
            touch.onTap?(place(tap.location(in: view).x, in: view))
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return true }
            return NightTrackTouch.isSideways(pan.translation(in: view)) && touch.canBegin(start(pan, in: view))
        }

        /// The page's scroll and the sheet's drag wait for this to say it isn't sideways.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            recognizer is UIPanGestureRecognizer && other is UIPanGestureRecognizer
                && !(other is UIScreenEdgePanGestureRecognizer)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            other is UIScreenEdgePanGestureRecognizer
        }
    }
}

// MARK: - Screenshots

/// Screenshots hold a drag: the dot picked up at `from` (a stop's card has only its own) and held at `to`.
struct NightTrackHold: Equatable {
    let from: Double
    let to: Double
}

private struct NightTrackHoldKey: EnvironmentKey {
    static let defaultValue: NightTrackHold? = nil
}

extension EnvironmentValues {
    var nightTrackHold: NightTrackHold? {
        get { self[NightTrackHoldKey.self] }
        set { self[NightTrackHoldKey.self] = newValue }
    }
}
