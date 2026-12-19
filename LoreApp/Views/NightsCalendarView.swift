import SwiftUI
import LoreCore

// Profile v2 (behind `LaunchFlags.profileV2`): the month calendar on top of a profile's Nights
// tab. A dot on each day with a night out; a tap opens that night (or asks which, when there were
// two). It opens on the month of the latest night, never on an empty month, and steps back and
// forth between the first and last months with nights.

/// One night for the calendar.
struct CalendarNight: Equatable {
    let id: String
    /// Stored "yyyy-MM-dd".
    let day: String
    let title: String
}

struct NightsCalendarView: View {
    /// Newest first.
    let nights: [CalendarNight]
    let onOpen: (String) -> Void

    @State private var month: CalendarMonth?
    @State private var choosing: [CalendarNight] = []
    @Environment(\.calendar) private var calendar

    private var byDay: [String: [String]] {
        nightIdsByDay(nights.map { (id: $0.id, day: $0.day) })
    }

    var body: some View {
        if let range = calendarMonthsRange(storedDays: nights.map(\.day)) {
            let shown = clamp(month ?? range.upperBound, to: range)
            let grid = MonthGrid(month: shown, firstWeekday: calendar.firstWeekday)
            let nightsOnDay = byDay
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                header(shown, range: range)
                weekdayRow(grid)
                ForEach(Array(grid.weeks.enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 0) {
                        ForEach(week, id: \.self) { day in
                            cell(day, nights: nightsOnDay[day.day] ?? [])
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .padding(.bottom, Theme.spaceSM)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
            .confirmationDialog("Which night?", isPresented: Binding(get: { !choosing.isEmpty },
                                                                    set: { if !$0 { choosing = [] } }),
                                titleVisibility: .visible) {
                ForEach(choosing, id: \.id) { night in
                    Button(night.title.isEmpty ? "A night out" : night.title) { onOpen(night.id) }
                }
            }
        }
    }

    private func clamp(_ m: CalendarMonth, to range: ClosedRange<CalendarMonth>) -> CalendarMonth {
        min(max(m, range.lowerBound), range.upperBound)
    }

    /// "December 2026" with ‹ and ›.
    private func header(_ shown: CalendarMonth, range: ClosedRange<CalendarMonth>) -> some View {
        HStack(spacing: Theme.spaceSM) {
            Text(monthTitle(shown))
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            stepButton("chevron.left", label: "Earlier month", enabled: shown > range.lowerBound) {
                month = shown.previous
            }
            stepButton("chevron.right", label: "Later month", enabled: shown < range.upperBound) {
                month = shown.next
            }
        }
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.body.weight(.semibold))
                .foregroundColor(enabled ? Theme.accent : Theme.border)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func weekdayRow(_ grid: MonthGrid) -> some View {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return HStack(spacing: 0) {
            ForEach(MonthGrid.columnWeekdays(firstWeekday: grid.firstWeekday), id: \.self) { weekday in
                Text(symbols.indices.contains(weekday - 1) ? symbols[weekday - 1] : "")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func cell(_ day: MonthGridDay, nights ids: [String]) -> some View {
        let number = Text("\(day.dayOfMonth)")
            .font(Theme.caption.weight(ids.isEmpty ? .regular : .semibold))
            .foregroundColor(!day.inMonth ? Theme.textSecondary.opacity(0.5) : (ids.isEmpty ? Theme.textSecondary : Theme.text))
            .lineLimit(1).minimumScaleFactor(0.5)
        let dot = Circle().fill(ids.isEmpty ? Color.clear : Theme.accent).frame(width: 6, height: 6)
        if ids.isEmpty {
            VStack(spacing: 2) { number; dot }
                .frame(minHeight: 36)
                .accessibilityHidden(true)
        } else {
            let these = ids.compactMap { id in nights.first(where: { $0.id == id }) }
            Button {
                if these.count == 1 {
                    onOpen(these[0].id)
                } else {
                    choosing = these
                }
            } label: {
                VStack(spacing: 2) { number; dot }
                    .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(formatShareCardDate(day.day)): "
                                + these.map { $0.title.isEmpty ? "a night out" : $0.title }.joined(separator: ", "))
            .accessibilityHint(these.count == 1 ? "Opens the night" : "Choose a night")
        }
    }

    /// "December 2026", in the phone's language, for the Gregorian month.
    private func monthTitle(_ m: CalendarMonth) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "GMT") ?? .current
        let formatter = DateFormatter()
        formatter.calendar = gregorian
        formatter.timeZone = gregorian.timeZone
        formatter.locale = Locale.current
        formatter.setLocalizedDateFormatFromTemplate("MMMMy")
        guard let date = gregorian.date(from: DateComponents(year: m.year, month: m.month, day: 1)) else {
            return "\(m.month)/\(m.year)"
        }
        return formatter.string(from: date)
    }
}
