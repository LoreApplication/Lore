import Foundation

// The New Year's look: on December 31 and January 1 the star trails turn to slow gold and pastel
// light, and the wordmark and the sun (the plus) warm to match. This is the one rule for when it's
// on, and its colors. It's worked out from the date each time and saved nowhere, so there is
// nothing to leave on. The app reads it through `NewYearsHost`.

public struct NewYearsLook: Equatable, Sendable {
    public enum Moment: Equatable, Sendable {
        /// December 31.
        case eve
        /// The first minute of January 1.
        case midnight
        /// The rest of January 1.
        case day
    }

    public let moment: Moment
    /// The year that starts at `turn`.
    public let newYear: Int
    /// Midnight between the two days, on the phone's clock.
    public let turn: Date

    /// How long "2026 → 2027" stays under the wordmark.
    public static let midnightLasts: TimeInterval = 60

    /// The look at `now`: all of December 31 and January 1 on the clock in `calendar`'s time zone,
    /// always Gregorian, whatever calendar the phone is set to. Nil every other day.
    public static func at(_ now: Date, calendar: Calendar) -> NewYearsLook? {
        let days = storedDayCalendar(timeZone: calendar.timeZone)
        let parts = days.dateComponents([.year, .month, .day], from: now)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        switch (month, day) {
        case (12, 31):
            guard let turn = days.date(byAdding: .day, value: 1, to: days.startOfDay(for: now)) else { return nil }
            return NewYearsLook(moment: .eve, newYear: year + 1, turn: turn)
        case (1, 1):
            let turn = days.startOfDay(for: now)
            let first = now.timeIntervalSince(turn) < midnightLasts
            return NewYearsLook(moment: first ? .midnight : .day, newYear: year, turn: turn)
        default:
            return nil
        }
    }

    /// When what `at` says next changes: the start of December 31, midnight, a minute later, or the
    /// end of January 1. Nil when that's more than two days off: coming back to Lore looks again.
    public static func nextChange(after now: Date, calendar: Calendar) -> Date? {
        let days = storedDayCalendar(timeZone: calendar.timeZone)
        let today = days.startOfDay(for: now)
        var times: [Date] = []
        for ahead in 0...2 {
            guard let day = days.date(byAdding: .day, value: ahead, to: today) else { continue }
            times.append(day)
            times.append(day.addingTimeInterval(midnightLasts))
        }
        let current = at(now, calendar: calendar)
        return times.first { $0 > now && at($0, calendar: calendar) != current }
    }

    // MARK: Midnight

    /// At midnight every trail draws itself this much longer (degrees), over this many seconds.
    public static let sweepArc = 40.0
    public static let sweepDuration = 14.0

    /// How much longer the trails are at `date`: nothing on the 31st, the whole sweep from a few
    /// seconds into the new year. A still sky (Reduce Motion, Low Power Mode) never sweeps.
    public func sweep(at date: Date, still: Bool) -> Double {
        guard !still else { return 0 }
        let t = min(1, max(0, date.timeIntervalSince(turn) / Self.sweepDuration))
        return Self.sweepArc * t * t * (3 - 2 * t)
    }

    // MARK: Words

    /// The line under the Feed's wordmark, in place of "thursday · dec 31".
    public var kicker: String {
        switch moment {
        case .eve: return "new year's eve · dec 31"
        case .midnight: return "\(newYear - 1) → \(newYear)"
        case .day: return "new year's day · jan 1"
        }
    }

    /// The same for VoiceOver.
    public var spokenKicker: String {
        moment == .midnight ? "\(newYear - 1) to \(newYear)" : kicker
    }

    // MARK: Colors

    /// The trails' colors: two golds, then the pastels the faces' trails already have.
    public static func inks(dark: Bool) -> [UInt32] {
        dark ? [0xF2B84B, 0xF3C877, 0xF9A8C9, 0xFFCBA4, 0xCDB4F6]
             : [0xA8650A, 0xB97F1E, 0xD4578E, 0xD9773A, 0x8B62D6]
    }

    /// Sky trail `index`'s color: gold, with one in six in a pastel.
    public static func ink(forTrail index: Int, dark: Bool) -> UInt32 {
        let i = max(0, index), all = inks(dark: dark)
        if i % 6 == 5 { return all[2 + (i / 6) % 3] }
        return all[i % 6 == 2 || i % 6 == 4 ? 1 : 0]
    }

    /// The trails' opacity over the usual (`TabSkySpec.opacity`, `StarTrailsSpec.maxOpacity`). Gold
    /// is quieter than the usual ink, so it's lifted, but only as far as text over it reads at least
    /// as well as it does every other day (`NewYearsLookTests`).
    public static func lift(dark: Bool) -> Double { dark ? 1.05 : 1.4 }

    /// The last stretch of a trail is the bright one, so it reads as light moving.
    public static let brightShare = 0.4
    public static let tailBrightness = 0.75
    /// Times the usual line width.
    public static let trailWidth = 1.45

    /// The Feed's wordmark runs from the text color to this.
    public static let wordmarkEnd = ColorPair(light: 0x7A4805, dark: 0xF6D9A0)

    /// The sun: champagne, gold, then the everyday pink.
    public static let sun: [GradientStop] = [
        GradientStop(0xFBE3A8, at: 0), GradientStop(0xF6CB7C, at: 0.5), GradientStop(0xF9A8C9, at: 1),
    ]
    public static let sunGlow: UInt32 = 0xF2C46D
}
