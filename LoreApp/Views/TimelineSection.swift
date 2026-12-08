import SwiftUI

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

    /// Indices into `stops`, sorted into night order (after-midnight hours last).
    private var orderedIndices: [Int] {
        stops.indices.sorted { nightKey(stops[$0].timeMinutes) < nightKey(stops[$1].timeMinutes) }
    }

    private func nightKey(_ minutes: Int) -> Int {
        minutes < 5 * 60 ? minutes + 24 * 60 : minutes
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(orderedIndices.enumerated()), id: \.element) { pos, idx in
                let sid = stops[idx].tmpId
                let rerankable = canRerank(sid)
                TimelineStopCard(
                    isFirst: pos == 0,
                    isLast: pos == orderedIndices.count - 1,
                    stop: binding(for: idx),
                    onRemove: { removeStop(at: idx) },
                    rankLabel: rerankable ? rankLabel(sid) : nil,
                    onRerank: rerankable ? { onRerank(sid) } : nil
                )
            }
        }
    }

    private func binding(for index: Int) -> Binding<StopDraft> {
        Binding(
            get: { stops.indices.contains(index) ? stops[index] : stops[0] },
            set: { if stops.indices.contains(index) { stops[index] = $0 } }
        )
    }

    private func removeStop(at index: Int) {
        guard stops.indices.contains(index) else { return }
        let id = stops[index].tmpId
        stops.removeAll { $0.tmpId == id }
    }
}

private struct TimelineStopCard: View {
    let isFirst: Bool
    let isLast: Bool
    @Binding var stop: StopDraft
    let onRemove: () -> Void
    var rankLabel: String? = nil
    /// Nil hides the re-rank control and menu.
    var onRerank: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Vertical timeline rail with a node
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? Color.clear : Theme.line)
                    .frame(width: 2, height: 14)
                Circle()
                    .fill(stop.highlight ? Color(hex: "FBF1DF") : Theme.blush)
                    .frame(width: 30, height: 30)
                    .overlay(
                        Image(systemName: stop.category.icon)
                            .font(.system(size: 12))
                            .foregroundColor(stop.highlight ? Theme.amber : Theme.rose)
                    )
                Rectangle()
                    .fill(isLast ? Color.clear : Theme.line)
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 30)

            // Stop card
            VStack(alignment: .leading, spacing: 6) {
                // Everything above the time control; the long-press menu lives here so it
                // never competes with dragging the time.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(stop.name)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(Theme.ink)
                            .lineLimit(1)
                        if stop.pending {
                            ProgressView().scaleEffect(0.5)
                        } else if let st = stop.subtype {
                            Text("· \(st)").font(.system(size: 12)).foregroundColor(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button(action: { stop.highlight.toggle() }) {
                            Image(systemName: stop.highlight ? "star.fill" : "star")
                                .font(.system(size: 14))
                                .foregroundColor(stop.highlight ? Theme.amber : Theme.line)
                        }
                        Button(action: onRemove) {
                            Image(systemName: "xmark")
                                .font(.system(size: 12)).foregroundColor(Theme.muted)
                        }
                    }

                    if !stop.pending && (stop.area != nil || stop.price != nil) {
                        PlaceMeta(area: stop.area, price: stop.price, compact: true)
                    }

                    // Visible re-rank control (EditNightView only, saved stops only).
                    if let onRerank = onRerank {
                        HStack(spacing: 8) {
                            Text(rankLabel ?? "Not ranked yet")
                                .font(.system(size: 11.5)).foregroundColor(Theme.muted).lineLimit(1)
                            Spacer(minLength: 4)
                            Button(action: onRerank) {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 10, weight: .semibold))
                                    Text("Re-rank").font(.system(size: 11.5, weight: .semibold))
                                }
                                .foregroundColor(Theme.rose)
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Theme.blush)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .contentShape(Rectangle())
                .modifier(RerankMenu(onRerank: onRerank))

                // Time control — tap − / + for 15-min steps, drag the pill to scrub.
                TimeStepper(minutes: $stop.timeMinutes)
            }
            .padding(12)
            .background(Color.white)
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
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
/// itself can be dragged horizontally to scrub quickly.
private struct TimeStepper: View {
    @Binding var minutes: Int
    @State private var dragAnchor: Int? = nil

    var body: some View {
        HStack(spacing: 0) {
            stepButton(systemName: "minus") { step(-15) }

            Text(timeLabel(minutes))
                .font(.system(size: 14, weight: .semibold, design: .serif))
                .foregroundColor(Theme.rose)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            if dragAnchor == nil { dragAnchor = minutes }
                            // 8 px per 15-min tick
                            let ticks = Int((value.translation.width / 8).rounded())
                            minutes = wrap((dragAnchor ?? minutes) + ticks * 15)
                        }
                        .onEnded { _ in dragAnchor = nil }
                )

            stepButton(systemName: "plus") { step(15) }
        }
        .padding(.vertical, 5)
        .background(Theme.paper)
        .cornerRadius(9)
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.line, lineWidth: 1))
    }

    private func stepButton(systemName: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Theme.ink)
                .frame(width: 38, height: 24)
                .contentShape(Rectangle())
        }
    }

    private func step(_ delta: Int) { minutes = wrap(minutes + delta) }

    private func wrap(_ m: Int) -> Int {
        var v = m % (24 * 60)
        if v < 0 { v += 24 * 60 }
        return v
    }

    private func timeLabel(_ minutes: Int) -> String {
        let h24 = (minutes / 60) % 24
        let m = minutes % 60
        let ampm = h24 < 12 ? "AM" : "PM"
        var h12 = h24 % 12
        if h12 == 0 { h12 = 12 }
        return String(format: "%d:%02d %@", h12, m, ampm)
    }
}
