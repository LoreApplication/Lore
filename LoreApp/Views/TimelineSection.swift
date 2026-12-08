import SwiftUI

/// The combined stop list + timeline. Each stop is a card beside a vertical
/// rail; its time is set with a compact stepper (tap − / +, or scroll the time),
/// and the list reorders live by time — like laying blocks on a calendar.
/// This replaces the old numbered stop list entirely.
struct TimelineSection: View {
    @Binding var stops: [StopDraft]
    /// The friend tagged at each stop, keyed by `StopDraft.tmpId`. When set (the
    /// add flow), every card gets a control to tag one followed friend there.
    var stopTags: Binding<[String: SBFriend]>? = nil
    @State private var taggingStop: StopRef? = nil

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
                let tmpId = stops[idx].tmpId
                TimelineStopCard(
                    isFirst: pos == 0,
                    isLast: pos == orderedIndices.count - 1,
                    stop: binding(for: idx),
                    onRemove: { removeStop(at: idx) },
                    tag: tagBinding(for: tmpId),
                    onTag: { taggingStop = StopRef(id: tmpId) }
                )
            }
        }
        .sheet(item: $taggingStop) { ref in
            FriendPicker(title: "Who was at \(stopName(ref.id))?",
                         selection: pickerSelection(for: ref.id), single: true)
        }
    }

    private func tagBinding(for tmpId: String) -> Binding<SBFriend?>? {
        guard let tags = stopTags else { return nil }
        return Binding(get: { tags.wrappedValue[tmpId] },
                       set: { tags.wrappedValue[tmpId] = $0 })
    }

    /// The picker works on a list; a stop holds at most one friend.
    private func pickerSelection(for tmpId: String) -> Binding<[SBFriend]> {
        Binding(
            get: {
                guard let friend = stopTags?.wrappedValue[tmpId] else { return [] }
                return [friend]
            },
            set: { picked in
                if let tags = stopTags { tags.wrappedValue[tmpId] = picked.first }
            }
        )
    }

    private func stopName(_ tmpId: String) -> String {
        stops.first { $0.tmpId == tmpId }?.name ?? "this stop"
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
        if let tags = stopTags { tags.wrappedValue[id] = nil }
    }
}

private struct StopRef: Identifiable {
    let id: String
}

private struct TimelineStopCard: View {
    let isFirst: Bool
    let isLast: Bool
    @Binding var stop: StopDraft
    let onRemove: () -> Void
    /// The friend tagged at this stop; nil hides the tag control (EditNightView).
    var tag: Binding<SBFriend?>? = nil
    var onTag: () -> Void = {}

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

                // Time control — tap − / + for 15-min steps, drag the pill to scrub.
                TimeStepper(minutes: $stop.timeMinutes)

                if let tag {
                    StopTagControl(tagged: tag, onPick: onTag)
                }
            }
            .padding(12)
            .background(Color.white)
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
            .padding(.bottom, isLast ? 0 : 10)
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
