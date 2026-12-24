import SwiftUI
import UIKit
import LoreCore

/// The combined stop list + timeline. Each stop is a card beside a vertical
/// rail; its time is set with a compact stepper (tap − / +, or scroll the time),
/// and the list reorders live by time — like laying blocks on a calendar.
/// This replaces the old numbered stop list entirely.
struct TimelineSection: View {
    @Binding var stops: [StopDraft]
    /// Re-rank hooks, used by EditNightView. A stop gets a re-rank control (and a long-press
    /// menu) only when `canRerank` says it is saved in the user's rankings.
    var canRerank: (String) -> Bool = { _ in false }
    /// Short rank line for a stop, e.g. "#2 in Dinner · Loved it".
    var rankLabel: (String) -> String? = { _ in nil }
    var onRerank: (String) -> Void = { _ in }
    /// Photos already on the server, keyed by stop id (edit only).
    var savedPhotos: [String: [String]] = [:]
    /// false hides the per-stop photo picker, e.g. for a night that only exists on this phone.
    var photosEnabled: Bool = true
    /// Stops that can't take photos, with the reason to show instead of the picker.
    var photoBlockers: [String: String] = [:]
    /// "Set as cover" on a long press of a saved photo (Edit night, your own night).
    var cover: NightCoverControl? = nil
    /// New night out's quieter cards: the time as a pill that opens the stepper on tap, and one
    /// "Photos" link until a photo is picked.
    var quiet: Bool = false

    /// Stop ids, sorted into night order (after-midnight hours last).
    private var orderedIds: [String] {
        stops.sorted { nightTimelineKey($0.timeMinutes) < nightTimelineKey($1.timeMinutes) }.map { $0.tmpId }
    }

    var body: some View {
        let order = orderedIds
        VStack(spacing: 0) {
            ForEach(Array(order.enumerated()), id: \.element) { pos, id in
                let rerankable = canRerank(id)
                TimelineStopCard(
                    isFirst: pos == 0,
                    isLast: pos == order.count - 1,
                    stop: binding(for: id),
                    savedPhotos: savedPhotos[id] ?? [],
                    photosEnabled: photosEnabled,
                    photoBlocker: photoBlockers[id],
                    cover: cover,
                    quiet: quiet,
                    onRemove: { removeStop(id: id) },
                    rankLabel: rerankable ? rankLabel(id) : nil,
                    onRerank: rerankable ? { onRerank(id) } : nil
                )
            }
        }
    }

    /// Bound by stop id, not array index: photo loading finishes later, and by then a stop may
    /// have been removed. Writes to a stop that is gone are dropped.
    private func binding(for id: String) -> Binding<StopDraft> {
        Binding(
            get: { stops.first(where: { $0.tmpId == id }) ?? StopDraft(tmpId: id, name: "", category: .other) },
            set: { newValue in
                if let i = stops.firstIndex(where: { $0.tmpId == id }) { stops[i] = newValue }
            }
        )
    }

    private func removeStop(id: String) {
        FaceliftHaptics.answer(adds: false)
        stops.removeAll { $0.tmpId == id }
    }
}

/// The stop icon's circle on the timeline rail: 30 pt at the default text size, growing with
/// the text up to 48 (`IconInCircle`).
enum TimelineNodeMetrics {
    static let base: CGFloat = 30
    static let cap: CGFloat = 48
}

/// Internal, not private, so tests can reach its layout rules.
struct TimelineStopCard: View {
    let isFirst: Bool
    let isLast: Bool
    @Binding var stop: StopDraft
    var savedPhotos: [String] = []
    var photosEnabled: Bool = true
    var photoBlocker: String? = nil
    var cover: NightCoverControl? = nil
    /// See `TimelineSection.quiet`.
    var quiet: Bool = false
    let onRemove: () -> Void
    var rankLabel: String? = nil
    /// Nil hides the re-rank control and menu.
    var onRerank: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 1 at the default text size (the rail is as wide as its node).
    @ScaledMetric(relativeTo: .body) private var nodeScale: CGFloat = 1
    /// Quiet cards: the time pill was tapped, so the stepper shows.
    @State private var editingTime = false

    /// How far the ✕ target reaches past the card's content edge, into its 12 pt padding.
    static let trailingInset: CGFloat = 12

    /// At accessibility sizes the subtype and the ✕ go under the stop's name.
    static func controlsBelowName(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    /// Remove: a 44 pt target (Apple HIG) around the unchanged glyph.
    private var removeButton: some View {
        Button(action: onRemove) {
            Image(systemName: "xmark")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Remove \(stop.name)")
    }

    /// At accessibility sizes it's on a line of its own, where a bare ✕ between the name and the
    /// address didn't say what it was for.
    private var labelledRemoveButton: some View {
        Button(action: onRemove) {
            HStack(spacing: Theme.spaceXS) {
                Image(systemName: "xmark")
                Text("Remove").fontWeight(.semibold)
            }
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .minTapTarget(alignment: .leading)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Remove \(stop.name)")
    }

    /// Height of one line of the stop's name (`Theme.body`) at the current text size.
    private var bodyLineHeight: CGFloat {
        UIFont.preferredFont(forTextStyle: .body,
                             compatibleWith: UITraitCollection(preferredContentSizeCategory:
                                                                Theme.contentSizeCategory(typeSize))).lineHeight
    }

    var body: some View {
        // At accessibility sizes the place type and the remove button go under the name,
        // and Re-rank under the rank, so names don't break mid-word ("Staye / d in") and the
        // button isn't cut off.
        let large = Self.controlsBelowName(at: typeSize)
        let titleRow = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))
        let nameRow = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        let rankRow = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        HStack(alignment: .top, spacing: 10) {
            // Vertical timeline rail with a node
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? Color.clear : Theme.border)
                    .frame(width: 2, height: 14)
                // Grows with the text (capped), the icon sized from the circle: a caption-size
                // icon in a fixed 30 pt circle spilled out at XL.
                IconInCircle(systemName: stop.category.icon, base: TimelineNodeMetrics.base, cap: TimelineNodeMetrics.cap,
                             fill: Theme.accentWash, tint: Theme.accent)
                Rectangle()
                    .fill(isLast ? Color.clear : Theme.border)
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: IconCircleMetrics.circle(base: TimelineNodeMetrics.base, scale: nodeScale, cap: TimelineNodeMetrics.cap))

            // Stop card
            VStack(alignment: .leading, spacing: 6) {
                // Everything above the time control; the long-press menu lives here so it
                // never competes with dragging the time.
                VStack(alignment: .leading, spacing: 6) {
                    titleRow {
                        nameRow {
                            Text(stop.name)
                                .font(Theme.body).fontWeight(.semibold)
                                .foregroundColor(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            if stop.pending {
                                ProgressView().scaleEffect(0.5)
                            } else if let st = stop.subtype {
                                Text(large ? st : "· \(st)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if !large { Spacer(minLength: 4) }
                        // No best-stop star (rank-fun R3): every stop is ranked, and a new #1 is the highlight.
                        // At accessibility sizes it goes under the place's details, below.
                        if !large {
                            // Negative padding keeps the row its old height and the ✕ near the
                            // card's edge: the extra target reaches into the card's padding and
                            // the gap below.
                            removeButton
                                .padding(.vertical, -Theme.targetOverflow(drawnHeight: bodyLineHeight))
                                .padding(.trailing, -Self.trailingInset)
                        }
                    }

                    if !stop.pending && (stop.area != nil || stop.price != nil) {
                        PlaceMeta(area: stop.area, price: stop.price, compact: true)
                    }
                    if large { labelledRemoveButton }

                    // Visible re-rank control (EditNightView only, saved stops only).
                    if let onRerank = onRerank {
                        rankRow {
                            ChoiceCardView.MetaLine(line: rankLabel ?? "Not ranked yet")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            if !large { Spacer(minLength: 4) }
                            Button(action: { FaceliftHaptics.play(.open); onRerank() }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.arrow.down").font(Theme.caption.weight(.semibold))
                                    Text("Re-rank").font(Theme.caption.weight(.semibold))
                                }
                                .foregroundColor(Theme.accent)
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Theme.accentWash)
                                .clipShape(Capsule())
                                .minTapTarget()
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .contentShape(Rectangle())
                .modifier(RerankMenu(onRerank: onRerank))

                // Time control — tap − / + for 15-min steps, drag the pill to scrub. Quiet cards
                // show the time as a pill first; a tap opens the stepper.
                if quiet && !editingTime {
                    TimePill(minutes: stop.timeMinutes, stopName: stop.name) { editingTime = true }
                } else {
                    TimeStepper(minutes: $stop.timeMinutes, stopName: stop.name, hasTime: stop.hasTime)
                }

                if !savedPhotos.isEmpty {
                    PhotoStrip(urls: savedPhotos, size: 56, cover: cover)
                }
                if photosEnabled {
                    if let note = photoBlocker {
                        Text(note)
                            .font(Theme.caption)
                            .foregroundColor(Theme.textSecondary)
                    } else {
                        NightPhotosSection(images: $stop.photos, maxCount: 6,
                                           alreadySaved: savedPhotos.count, thumbSize: 56, compact: quiet)
                        if stop.photosInLibrary > 0 {
                            // Quiet: the stop took its 6, the rest are still on the phone.
                            Text(NightDraftText.moreInLibrary(stop.photosInLibrary))
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            // The row's full width even when nothing in the card asks for it: at accessibility sizes
            // a stop with no photos hugged its words and sat indented.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.surface)
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
            .padding(.bottom, isLast ? 0 : 10)
        }
    }
}

/// Long-press "Re-rank" menu, attached only when the stop can be re-ranked.
private struct RerankMenu: ViewModifier {
    let onRerank: (() -> Void)?
    @ViewBuilder
    func body(content: Content) -> some View {
        if let onRerank = onRerank {
            content.contextMenu {
                Button(action: onRerank) {
                    Label("Re-rank", systemImage: "arrow.up.arrow.down")
                }
            }
        } else {
            content
        }
    }
}

/// A quiet card's time: "7:00 PM" in a pill. A tap opens the `TimeStepper` in its place.
struct TimePill: View {
    let minutes: Int
    var stopName: String = ""
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text(fullClockLabel(minutes))
                .font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(Theme.accent)
                .monospacedDigit()
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.accentWash)
                .clipShape(Capsule())
                // A 44 pt target around the pill (Apple HIG).
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(timeAdjustLabel(stopName: stopName))
        .accessibilityValue(fullClockLabel(minutes))
        .accessibilityHint("Shows the time controls")
    }
}

/// Compact time control: − and + buttons step by 15 min, and the time label
/// itself can be dragged horizontally to scrub quickly. For VoiceOver the time is one
/// adjustable element (swipe up / down for ±15 min) and the buttons name the stop.
struct TimeStepper: View {
    @Binding var minutes: Int
    /// The stop's name, for VoiceOver: "Move Westlight 15 minutes earlier".
    var stopName: String = ""
    /// False for a stop saved with no time: it says so until the time is moved.
    var hasTime: Bool = true
    @State private var dragAnchor: Int? = nil
    /// A drag that started up or down: it was meant to scroll, so it leaves the time alone.
    @State private var scrolling = false
    /// True while a finger is dragging. Unlike `onEnded`, it also goes back when the drag is taken
    /// away (the page scrolls), so the next one never starts from an old time.
    @GestureState private var dragging = false

    var body: some View {
        HStack(spacing: 0) {
            stepButton(systemName: "minus", earlier: true)

            Text(stopTimeLabel(minutes, hasTime: hasTime))
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.accent)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .updating($dragging) { _, state, _ in state = true }
                        .onChanged { value in
                            if dragAnchor == nil {
                                dragAnchor = minutes
                                scrolling = abs(value.translation.height) > abs(value.translation.width)
                            }
                            guard !scrolling else { return }
                            // 8 px per 15-min tick
                            let ticks = Int((value.translation.width / 8).rounded())
                            minutes = steppedTime(dragAnchor ?? minutes, by: ticks * timeStepMinutes)
                        }
                )
                .onChange(of: dragging) { _, now in
                    guard !now else { return }
                    dragAnchor = nil
                    scrolling = false
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(timeAdjustLabel(stopName: stopName))
                .accessibilityValue(stopTimeLabel(minutes, hasTime: hasTime))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: step(timeStepMinutes)
                    case .decrement: step(-timeStepMinutes)
                    @unknown default: break
                    }
                }

            stepButton(systemName: "plus", earlier: false)
        }
        .background(Theme.background)
        .cornerRadius(9)
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.border, lineWidth: 1))
    }

    /// The − / + glyph is drawn the same size as before; its target is 44 × 44 pt (Apple HIG),
    /// which is also the control's height (it was 24 pt plus 5 pt padding above and below).
    private func stepButton(systemName: String, earlier: Bool) -> some View {
        Button(action: { step(earlier ? -timeStepMinutes : timeStepMinutes) }) {
            Image(systemName: systemName)
                .font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(Theme.text)
                .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(timeStepLabel(stopName: stopName, earlier: earlier))
    }

    private func step(_ delta: Int) { minutes = steppedTime(minutes, by: delta) }
}
