import SwiftUI
import LoreCore

// Profile v2 (behind `LaunchFlags.profileV2`): the month calendar on top of a profile's Nights
// tab. A tap on a day with a night out opens that night (or asks which, when there were two). It
// opens on the month of the latest night, never on an empty month, and steps back and forth
// between the first and last months with nights.
//
// Launch 1.1 (Option A): one card, as near the screen's edge as the night cards under it. The
// month in the facelift's italic, lowercase, with its count of nights in DM Mono (none on a quiet
// month: `NightsTab.monthCountLabel`); each night out is a pastel disc with its date in ink, so
// the month reads at a glance; a day from the month before or after keeps a pastel ring. A day
// with two nights carries a small "+1".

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
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A night's disc: 32 pt at the standard size, growing with the date in it.
    @ScaledMetric(relativeTo: .footnote) private var disc: CGFloat = 32

    /// Gelasio semibold italic, 20 pt at the standard size.
    static let monthFont = Facelift.Fonts.section
    /// DM Mono 12 ("3 nights") and 11 (the weekday letters).
    static let countFont = Facelift.Fonts.label
    static let weekdayFont = Facelift.Fonts.labelSmall
    static let dayFont = Font.system(.footnote)
    static let nightDayFont = Font.system(.footnote, weight: .bold)
    /// A disc never outgrows its 44 pt cell.
    static let discLimit: CGFloat = 40

    private var byDay: [String: [String]] {
        nightIdsByDay(nights.map { (id: $0.id, day: $0.day) })
    }

    var body: some View {
        if let range = calendarMonthsRange(storedDays: nights.map(\.day)) {
            let shown = clamp(month ?? range.upperBound, to: range)
            card(shown, range: range)
                .animation(reduceMotion ? nil : Facelift.Motion.crossfade, value: shown)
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

    /// The month as one card, reaching as near the screen's edge as a night card
    /// (`spruceCardBleed`; both profiles pad the calendar `Theme.pageEdge`).
    private func card(_ shown: CalendarMonth, range: ClosedRange<CalendarMonth>) -> some View {
        let grid = MonthGrid(month: shown, firstWeekday: calendar.firstWeekday)
        return VStack(alignment: .leading, spacing: Theme.spaceSM) {
            header(shown, range: range)
            weekdayRow(grid)
            weeks(grid)
        }
        .padding(.horizontal, nightCardPadding)
        .padding(.top, Theme.spaceMD).padding(.bottom, Theme.spaceMD)
        .spruceNightCard()
        .spruceCardBleed()
    }

    /// "december 2026" over "3 nights", with ‹ and ›.
    private func header(_ shown: CalendarMonth, range: ClosedRange<CalendarMonth>) -> some View {
        let count = NightsTab.nightCount(storedDays: nights.map(\.day), in: shown)
        return HStack(alignment: .center, spacing: 0) {
            monthLabel(title: monthTitle(shown), count: count)
            Spacer(minLength: Theme.spaceSM)
            stepButton("chevron.left", label: "Earlier month", enabled: shown > range.lowerBound) {
                month = shown.previous
            }
            stepButton("chevron.right", label: "Later month", enabled: shown < range.upperBound) {
                month = shown.next
            }
        }
    }

    private func monthLabel(title: String, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(SpruceTitle.text(title))
                .font(Self.monthFont).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                // The italic's last letter leans past its advance.
                .padding(.trailing, Theme.spaceXS)
            if let label = NightsTab.monthCountLabel(count) {
                Text(label)
                    .font(Self.countFont).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NightsTab.monthSpoken(title: title, nightCount: count))
        .accessibilityAddTraits(.isHeader)
    }

    /// A chevron on a 34 pt fill circle, in a 44 pt tap area. The chevron stops growing with the
    /// text before it leaves its circle.
    private func stepButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            FaceliftHaptics.selection()
            action()
        } label: {
            Image(systemName: symbol)
                .font(Theme.caption.weight(.bold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(enabled ? Theme.text : Theme.textSecondary.opacity(0.45))
                .frame(width: 34, height: 34)
                .background(Facelift.Colors.fill.opacity(enabled ? 1 : 0.5), in: Circle())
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
                    .font(Self.weekdayFont).foregroundColor(Theme.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    /// The month's weeks, seven even columns each.
    private func weeks(_ grid: MonthGrid) -> some View {
        let nightsOnDay = byDay
        return VStack(spacing: 2) {
            ForEach(Array(grid.weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(week, id: \.self) { day in
                        cell(day, nights: nightsOnDay[day.day] ?? [])
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ day: MonthGridDay, nights ids: [String]) -> some View {
        if ids.isEmpty {
            quietDay(day)
        } else {
            nightDay(day, ids: ids)
        }
    }

    /// A day with no night out: just its number, quieter still outside the month.
    private func quietDay(_ day: MonthGridDay) -> some View {
        Text("\(day.dayOfMonth)")
            .font(Self.dayFont)
            .foregroundColor(day.inMonth ? Theme.textSecondary : Theme.textSecondary.opacity(0.45))
            .lineLimit(1).minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
            .accessibilityHidden(true)
    }

    /// A day with a night out: a tap opens it, or asks which when there were two.
    private func nightDay(_ day: MonthGridDay, ids: [String]) -> some View {
        let these = ids.compactMap { id in nights.first(where: { $0.id == id }) }
        return Button {
            FaceliftHaptics.play(.open)
            if these.count == 1 {
                onOpen(these[0].id)
            } else {
                choosing = these
            }
        } label: {
            nightDayLabel(day, count: these.count)
                .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressResponseStyle(scale: 0.9))
        .accessibilityLabel("\(formatShareCardDate(day.day)): "
                            + these.map { $0.title.isEmpty ? "a night out" : $0.title }.joined(separator: ", "))
        .accessibilityHint(these.count == 1 ? "Opens the night" : "Choose a night")
    }

    /// The date on its disc: the pastel gradient with ink in this month, a pastel ring around
    /// the plain number for a day of the month before or after.
    private func nightDayLabel(_ day: MonthGridDay, count: Int) -> some View {
        let side = min(disc, Self.discLimit)
        return Text("\(day.dayOfMonth)")
            .font(Self.nightDayFont)
            .foregroundColor(day.inMonth ? Facelift.Colors.ink : Theme.textSecondary)
            .lineLimit(1).minimumScaleFactor(0.5)
            .padding(.horizontal, 2)
            .frame(width: side, height: side)
            .background { discGround(inMonth: day.inMonth) }
            .overlay(alignment: .topTrailing) { extraMark(count) }
    }

    @ViewBuilder
    private func discGround(inMonth: Bool) -> some View {
        if inMonth {
            FaceliftAccentGround(shape: Circle())
        } else {
            Circle().strokeBorder(Facelift.Gradients.mark, lineWidth: 1.5)
        }
    }

    /// "+1" on a day with a second night. Left out at the accessibility sizes, where it would
    /// crowd the date; the day's label and "Which night?" name every night either way.
    @ViewBuilder
    private func extraMark(_ count: Int) -> some View {
        if !typeSize.isAccessibilitySize, let mark = NightsTab.extraNightsMark(nightsOnDay: count) {
            Text(mark)
                .font(.system(.caption2, weight: .bold))
                .foregroundColor(Theme.text)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 3)
                .background(Theme.surface, in: Capsule())
                .offset(x: 7, y: -5)
                .accessibilityHidden(true)
        }
    }

    /// "December 2026", in the phone's language, for the Gregorian month.
    private func monthTitle(_ m: CalendarMonth) -> String { m.title() }
}
