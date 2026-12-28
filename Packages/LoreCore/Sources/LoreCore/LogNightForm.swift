import Foundation

// Log a night's form: what Lore filled in by itself, what goes when the date changes, Undo for a
// stop taken off, the quick dates at the top and how tall the map is. No UI, no network.

/// A stop Lore put on the night by itself, from the photos, places and calendar of `night`.
public struct LogStopFill: Codable, Equatable, Sendable {
    /// The date it was found for ("yyyy-MM-dd").
    public var night: String
    /// The person changed it or said it's right, so it's theirs now.
    public var checked: Bool

    public init(night: String, checked: Bool = false) {
        self.night = night
        self.checked = checked
    }
}

/// What else Lore set for `night` when it filled it in.
public struct LogNightFill: Codable, Equatable, Sendable {
    public var night: String
    /// The name it put in, or nil when it put none.
    public var title: String?
    /// It turned Only me on.
    public var onlyMe: Bool

    public init(night: String, title: String? = nil, onlyMe: Bool = false) {
        self.night = night
        self.title = title
        self.onlyMe = onlyMe
    }
}

/// What a new date leaves on the form. Everything the person entered stays; what Lore found for
/// another night goes.
public enum LogDateChange {
    /// Whether a stop stays on a night dated `date`: one the person added (no `fill`), one they changed
    /// or checked, or one Lore found for that very night.
    public static func stays(_ fill: LogStopFill?, on date: String) -> Bool {
        guard let fill, !fill.checked else { return true }
        return fill.night == date
    }

    /// The name on `date`: Lore's own for another night goes, a typed one stays.
    public static func title(_ title: String, from fill: LogNightFill?, on date: String) -> String {
        guard let fill, fill.night != date, let filled = fill.title, filled == title else { return title }
        return ""
    }

    /// Only me on `date`: off again when Lore turned it on for another night.
    public static func onlyMe(_ onlyMe: Bool, from fill: LogNightFill?, on date: String) -> Bool {
        guard let fill, fill.night != date, fill.onlyMe else { return onlyMe }
        return false
    }

    /// Back on a date: which of the stops that left it come back, as indexes into `away`. Not one whose
    /// place was added by hand meanwhile.
    public static func returning(_ away: [PhotoSuggestStop], onNight: [PhotoSuggestStop]) -> [Int] {
        away.indices.filter { i in !onNight.contains { PhotoSuggestRules.isSamePlace($0, away[i]) } }
    }
}

/// A stop just taken off the night, which Undo puts back.
public struct LogStopUndo<Stop: Identifiable> {
    public let stop: Stop
    /// Where it was in the night's stops.
    public let index: Int
    /// The date on the form then.
    public let night: String

    public init(stop: Stop, index: Int, night: String) {
        self.stop = stop
        self.index = index
        self.night = night
    }

    /// The stops with it back where it was. Unchanged on another date, or when it's there already.
    public func putBack(into stops: [Stop], on date: String) -> [Stop] {
        guard date == night, !stops.contains(where: { $0.id == stop.id }) else { return stops }
        var out = stops
        out.insert(stop, at: min(max(0, index), out.count))
        return out
    }
}

public enum LogStopUndoText {
    /// How long Undo is offered. Longer with VoiceOver, which has to get to it first.
    public static func seconds(voiceOver: Bool) -> Double { voiceOver ? 20 : 6 }
    public static let button = "Undo"
    public static func removed(_ name: String) -> String { "Removed \(name)" }
    public static func remove(_ name: String) -> String { "Remove \(name)" }
    public static func spokenUndo(_ name: String) -> String { "Undo, put \(name) back" }
}

/// One of the dates offered at the top of the form.
public struct LogNightChoice: Identifiable, Equatable, Sendable {
    /// "yyyy-MM-dd".
    public let date: String
    /// "Last night", "Thu".
    public let label: String
    /// "Last night", "Thursday".
    public let spoken: String
    /// "dec 24".
    public let day: String
    public var id: String { date }
}

public enum LogNightDates {
    public static let tonight = "Tonight"
    public static let lastNight = "Last night"
    /// Opens the calendar. Two lines, as every choice has.
    public static let another = "Another\nnight"
    public static let spokenAnother = "Another night"
    /// Over an empty form with no night logged yet, until a date is picked: any night will do.
    public static let firstHeadline = "Which night comes to mind?"

    /// Last night and the two nights before it. A night runs to 7 AM (`currentNightDate`), so at 1 AM on
    /// Sunday it's still Saturday night and last night was Friday. While Lore opens on tonight
    /// (`defaultLogNightDate`: from 5 PM, until 7 AM, or once last night is logged, `openedOn`), tonight
    /// leads. Never a date still to come. `firstNight`: nothing is logged yet, so last Friday and last
    /// Saturday are there too.
    public static func quick(now: Date, calendar: Calendar, openedOn: String? = nil,
                             firstNight: Bool = false) -> [LogNightChoice] {
        let night = currentNightDate(now: now, calendar: calendar)
        guard let start = storedDayDate(night, timeZone: calendar.timeZone) else { return [] }
        let gregorian = storedDayCalendar(timeZone: calendar.timeZone)
        let pastMidnight = night != todayLabel(now: now, timeZone: calendar.timeZone)
        let evening = gregorian.component(.hour, from: now) >= logLastNightUntilHour
        let first = pastMidnight || evening || openedOn == night ? 0 : 1
        var backs = Array(first...3)
        if firstNight {
            let weekday = gregorian.component(.weekday, from: start)
            // 6 is Friday, 7 is Saturday. A week back when tonight is one.
            for day in [6, 7] {
                let back = (weekday - day + 7) % 7
                backs.append(back == 0 ? 7 : back)
            }
            backs = Array(Set(backs)).sorted()
        }
        return backs.compactMap { back in
            guard let day = gregorian.date(byAdding: .day, value: -back, to: start) else { return nil }
            let date = storedDayString(day, timeZone: calendar.timeZone)
            let name: String? = back == 0 ? tonight : (back == 1 ? lastNight : nil)
            return choice(date, label: name, calendar: gregorian)
        }
    }

    /// Any other date as a choice: "Sat" over "dec 5", with the year when it isn't this one.
    public static func other(_ date: String, now: Date, calendar: Calendar) -> LogNightChoice {
        let year = todayLabel(now: now, timeZone: calendar.timeZone).prefix(4)
        return choice(date, label: nil, withYear: date.prefix(4) != year,
                      calendar: storedDayCalendar(timeZone: calendar.timeZone))
    }

    private static func choice(_ date: String, label: String?, withYear: Bool = false, calendar: Calendar) -> LogNightChoice {
        let english = Locale(identifier: "en_US_POSIX")
        func text(_ format: String) -> String {
            guard let day = storedDayDate(date, timeZone: calendar.timeZone) else { return date }
            return DateLabelFormatters.shared.string(day, format, locale: english, calendar: calendar)
        }
        return LogNightChoice(date: date, label: label ?? text("EEE"), spoken: label ?? text("EEEE"),
                              day: text(withYear ? "MMM d, yyyy" : "MMM d").lowercased())
    }
}

public enum LogNightLayout {
    /// The map over the stops: a quarter of the page, so the first stops are on screen under it on a small
    /// phone too. `page` is the height that scrolls, 0 until it's known.
    public static func mapHeight(page: Double) -> Double { min(206, max(110, page * 0.25)) }
}
