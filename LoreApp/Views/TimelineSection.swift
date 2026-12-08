import SwiftUI

/// Lets the person place each stop in time across the night, then shows them
/// ordered on a simple vertical timeline. Times are minutes-since-midnight,
/// with the evening wrapping past midnight handled by sorting "early morning"
/// hours (before ~5am) after late-night ones.
struct TimelineSection: View {
    @Binding var stops: [StopDraft]

    /// Stops sorted into night order: 5am..midnight first, then 0..5am (after-hours).
    private var ordered: [(offset: Int, element: StopDraft)] {
        stops.enumerated()
            .map { (offset: $0.offset, element: $0.element) }
            .sorted { a, b in nightKey(a.element.timeMinutes) < nightKey(b.element.timeMinutes) }
    }

    private func nightKey(_ minutes: Int) -> Int {
        // Treat 0:00–4:59 as "after midnight" so a 1am stop sorts after an 11pm one.
        minutes < 5 * 60 ? minutes + 24 * 60 : minutes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldLabel(label: "When did each happen?")
            Text("Drag to set a time. Stops reorder onto the night's timeline.")
                .font(.system(size: 11)).foregroundColor(Theme.muted)

            VStack(spacing: 0) {
                ForEach(Array(ordered.enumerated()), id: \.element.element.id) { pos, item in
                    TimelineRow(
                        isFirst: pos == 0,
                        isLast: pos == ordered.count - 1,
                        stop: binding(for: item.offset)
                    )
                }
            }
            .padding(12)
            .background(Color.white)
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
        }
    }

    private func binding(for index: Int) -> Binding<StopDraft> {
        Binding(
            get: { stops.indices.contains(index) ? stops[index] : stops[0] },
            set: { if stops.indices.contains(index) { stops[index] = $0 } }
        )
    }
}

private struct TimelineRow: View {
    let isFirst: Bool
    let isLast: Bool
    @Binding var stop: StopDraft

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Timeline rail
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? Color.clear : Theme.line)
                    .frame(width: 2, height: 10)
                Image(systemName: stop.category.icon)
                    .font(.system(size: 11))
                    .foregroundColor(stop.highlight ? Theme.amber : Theme.rose)
                    .frame(width: 26, height: 26)
                    .background(stop.highlight ? Color(hex: "FBF1DF") : Theme.blush)
                    .clipShape(Circle())
                Rectangle()
                    .fill(isLast ? Color.clear : Theme.line)
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 26)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(stop.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.ink)
                        .lineLimit(1)
                    Spacer()
                    Text(timeLabel(stop.timeMinutes))
                        .font(.system(size: 13, weight: .semibold, design: .serif))
                        .foregroundColor(Theme.rose)
                        .monospacedDigit()
                }
                // 15-min steps from 3pm (900) to 4am next day (1680 wrapping).
                Slider(
                    value: Binding(
                        get: { Double(sliderValue(stop.timeMinutes)) },
                        set: { stop.timeMinutes = minutesFromSlider(Int($0.rounded())) }
                    ),
                    in: 0...Double((timelineSpanMinutes) / 15),
                    step: 1
                )
                .tint(Theme.rose)
            }
            .padding(.bottom, isLast ? 0 : 14)
        }
    }

    // Timeline runs 3:00 PM (15:00) through 4:00 AM next day = 13 hours = 780 min.
    private let startMinutes = 15 * 60
    private var timelineSpanMinutes: Int { 13 * 60 }

    /// Convert stored minutes-since-midnight to a slider tick (0...span/15).
    private func sliderValue(_ minutes: Int) -> Int {
        let normalized = minutes < 5 * 60 ? minutes + 24 * 60 : minutes
        let clamped = max(startMinutes, min(startMinutes + timelineSpanMinutes, normalized))
        return (clamped - startMinutes) / 15
    }

    private func minutesFromSlider(_ tick: Int) -> Int {
        let total = startMinutes + tick * 15
        return total >= 24 * 60 ? total - 24 * 60 : total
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
