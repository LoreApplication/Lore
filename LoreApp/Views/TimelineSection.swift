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
        stops.removeAll { $0.tmpId == id }
    }
}

struct TimelineStopCard: View {
    let isFirst: Bool
    let isLast: Bool
    @Binding var stop: StopDraft
    var savedPhotos: [String] = []
    var photosEnabled: Bool = true
    var photoBlocker: String? = nil
    let onRemove: () -> Void
    var rankLabel: String? = nil
    /// Nil hides the re-rank control and menu.
    var onRerank: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    /// How far the star / ✕ targets reach past the card's content edge, into its 12 pt padding.
    static let trailingInset: CGFloat = 12

    /// At accessibility sizes the subtype and the star / ✕ go under the stop's name.
    static func controlsBelowName(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    private var nameText: some View {
        Text(stop.name)
            .font(Theme.body).fontWeight(.semibold)
            .foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var subtypeOrProgress: some View {
        if stop.pending {
            ProgressView().scaleEffect(0.5)
        } else if let st = stop.subtype {
            Text("· \(st)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Star and remove: 44 pt targets (Apple HIG), glyphs unchanged, with a gap so a tap meant
    /// for the star can't remove the stop.
    private var highlightAndRemove: some View {
        HStack(spacing: Theme.spaceXS) {
            Button(action: { stop.highlight.toggle() }) {
                Image(systemName: stop.highlight ? "star.fill" : "star")
                    .font(Theme.caption)
                    .foregroundColor(stop.highlight ? Theme.accent : Theme.textSecondary)
                    .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(stop.highlight ? "Remove highlight from \(stop.name)" : "Highlight \(stop.name)")
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Remove \(stop.name)")
        }
        .buttonStyle(.borderless)
    }

    /// Height of one line of the stop's name (`Theme.body`) at the current text size.
    private var bodyLineHeight: CGFloat {
        UIFont.preferredFont(forTextStyle: .body,
                             compatibleWith: UITraitCollection(preferredContentSizeCategory:
                                                                Theme.contentSizeCategory(typeSize))).lineHeight
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Vertical timeline rail with a node
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? Color.clear : Theme.border)
                    .frame(width: 2, height: 14)
                Circle()
                    .fill(stop.highlight ? Theme.accentWash : Theme.accentWash)
                    .frame(width: 30, height: 30)
                    .overlay(
                        Image(systemName: stop.category.icon)
                            .font(Theme.caption)
                            .foregroundColor(stop.highlight ? Theme.accent : Theme.accent)
                    )
                Rectangle()
                    .fill(isLast ? Color.clear : Theme.border)
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 30)

            // Stop card
            VStack(alignment: .leading, spacing: 6) {
                // Everything above the time control; the long-press menu lives here so it
                // never competes with dragging the time.
                VStack(alignment: .leading, spacing: 6) {
                    if Self.controlsBelowName(at: typeSize) {
                        // Accessibility sizes: the name, then the subtype, then the star and ✕,
                        // each with the card's whole width. Beside them the name was squeezed
                        // to about 95 pt and broke mid-word.
                        VStack(alignment: .leading, spacing: 4) {
                            nameText
                            subtypeOrProgress
                            HStack(spacing: 0) {
                                Spacer(minLength: 0)
                                highlightAndRemove
                                    .padding(.trailing, -Self.trailingInset)
                            }
                        }
                    } else {
                        HStack(spacing: 6) {
                            nameText
                            subtypeOrProgress
                            Spacer(minLength: 4)
                            // Negative padding keeps the row its old height and the ✕ near the
                            // card's edge: the extra target reaches into the card's padding and
                            // the gap below.
                            highlightAndRemove
                                .padding(.vertical, -Theme.targetOverflow(drawnHeight: bodyLineHeight))
                                .padding(.trailing, -Self.trailingInset)
                        }
                    }

                    if !stop.pending && (stop.area != nil || stop.price != nil) {
                        PlaceMeta(area: stop.area, price: stop.price, compact: true)
                    }

                    // Visible re-rank control (EditNightView only, saved stops only).
                    if let onRerank = onRerank {
                        HStack(spacing: 8) {
                            Text(rankLabel ?? "Not ranked yet")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button(action: onRerank) {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.arrow.down").font(Theme.caption.weight(.semibold))
                                    Text("Re-rank").font(Theme.caption.weight(.semibold))
                                }
                                .foregroundColor(Theme.accent)
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Theme.accentWash)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .contentShape(Rectangle())
                .modifier(RerankMenu(onRerank: onRerank))

                // Time control — tap − / + for 15-min steps, drag the pill to scrub.
                TimeStepper(minutes: $stop.timeMinutes, stopName: stop.name)

                if !savedPhotos.isEmpty {
                    PhotoStrip(urls: savedPhotos, size: 56)
                }
                if photosEnabled {
                    if let note = photoBlocker {
                        Text(note)
                            .font(Theme.caption)
                            .foregroundColor(Theme.textSecondary)
                    } else {
                        NightPhotosSection(images: $stop.photos, maxCount: 6,
                                           alreadySaved: savedPhotos.count, thumbSize: 56)
                    }
                }
            }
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

/// Compact time control: − and + buttons step by 15 min, and the time label
/// itself can be dragged horizontally to scrub quickly. For VoiceOver the time is one
/// adjustable element (swipe up / down for ±15 min) and the buttons name the stop.
struct TimeStepper: View {
    @Binding var minutes: Int
    /// The stop's name, for VoiceOver: "Move Westlight 15 minutes earlier".
    var stopName: String = ""
    @State private var dragAnchor: Int? = nil

    var body: some View {
        HStack(spacing: 0) {
            stepButton(systemName: "minus", earlier: true)

            Text(clockLabel(minutes))
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.accent)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            if dragAnchor == nil { dragAnchor = minutes }
                            // 8 px per 15-min tick
                            let ticks = Int((value.translation.width / 8).rounded())
                            minutes = steppedTime(dragAnchor ?? minutes, by: ticks * timeStepMinutes)
                        }
                        .onEnded { _ in dragAnchor = nil }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(timeAdjustLabel(stopName: stopName))
                .accessibilityValue(clockLabel(minutes))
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
