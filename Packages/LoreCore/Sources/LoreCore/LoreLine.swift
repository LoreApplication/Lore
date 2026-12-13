import Foundation

/// The lore line: one optional line about the night ("What's the story?"), typed on the log
/// screen or later in Edit night, and shown as an attributed quote on the night card, the
/// night page and the share card: “Insa at midnight was unreal” — Ben · 2:14 AM.
///
/// Stored on the night (`nights.lore_line`, with `nights.lore_line_at` for when it was
/// written). The rules for typing, saving and showing it live here so they can be tested
/// without the app.
public enum LoreLine {
    /// The field's label on the log screen and in Edit night.
    public static let prompt = "What's the story? (optional)"
    /// The field's placeholder.
    public static let placeholder = "One line you'll all remember"

    /// The most characters a line keeps (as the phone counts them: one emoji is one).
    public static let maxLength = 120
    /// The counter shows once a line is this long: near the limit, not all the time.
    public static let counterFrom = 100

    // MARK: Typing and saving

    /// What the field keeps while someone types or pastes: line breaks become spaces (it is one
    /// line), and anything past `maxLength` characters is dropped. Spaces are kept as typed, so
    /// typing a space between words still works.
    public static func typed(_ text: String) -> String {
        var out = ""
        for ch in text {
            out.append(ch.isNewline ? " " : ch)
            if out.count == maxLength { break }
        }
        return out
    }

    /// The line as saved, or nil when there is nothing to save (empty, or only spaces): one line,
    /// no spaces at either end, at most `maxLength` characters.
    public static func saved(_ text: String) -> String? {
        let one = singleLineText(text).trimmingCharacters(in: .whitespacesAndNewlines)
        let capped = String(one.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        return capped.isEmpty ? nil : capped
    }

    /// Whether the counter shows under the field.
    public static func showsCounter(_ text: String) -> Bool {
        text.count >= counterFrom
    }

    /// The counter under the field: "104/120".
    public static func counter(_ text: String) -> String {
        "\(min(text.count, maxLength))/\(maxLength)"
    }

    /// What VoiceOver reads for the counter: "16 characters left", "1 character left".
    public static func counterSpoken(_ text: String) -> String {
        let left = max(0, maxLength - text.count)
        return left == 1 ? "1 character left" : "\(left) characters left"
    }

    // MARK: Showing it

    /// The line in curly quotes: “Insa at midnight was unreal”.
    public static func quoted(_ line: String) -> String {
        "\u{201C}\(line)\u{201D}"
    }

    /// Who wrote it, and when if it was written during the night itself: "Ben · 2:14 AM".
    /// A line added the next afternoon (or any time outside the night) shows the name alone,
    /// "Ben", so the time never reads like a moment from the night when it wasn't. An empty
    /// name falls back to "Someone".
    public static func attribution(name: String, writtenAt: Date?, nightDate: String,
                                   calendar: Calendar = storedDayCalendar()) -> String {
        let who = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let shownName = who.isEmpty ? "Someone" : who
        guard let at = writtenAt, isDuringNight(at, nightDate: nightDate, calendar: calendar) else {
            return shownName
        }
        return "\(shownName) · \(timeLabel(at, calendar: calendar))"
    }

    /// The attribution as it sits under the quote: "— Ben · 2:14 AM".
    public static func byline(name: String, writtenAt: Date?, nightDate: String,
                              calendar: Calendar = storedDayCalendar()) -> String {
        "\u{2014} " + attribution(name: name, writtenAt: writtenAt, nightDate: nightDate, calendar: calendar)
    }

    /// Whether `date` falls on the night of `nightDate` ("yyyy-MM-dd"): from noon that day until
    /// the night ends the next morning (`nightAfterMidnightEndHour`, 7 AM). False for a date
    /// that isn't stored as "yyyy-MM-dd".
    public static func isDuringNight(_ date: Date, nightDate: String,
                                     calendar: Calendar = storedDayCalendar()) -> Bool {
        let parts = nightDate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                             hour: 12)),
              // From noon, not midnight: some days have no local midnight (clocks go forward at
              // 00:00 in Santiago), and noon always exists.
              let nextNoon = calendar.date(byAdding: .day, value: 1, to: start),
              let end = calendar.date(bySettingHour: nightAfterMidnightEndHour, minute: 0, second: 0, of: nextNoon)
        else { return false }
        return date >= start && date < end
    }

    /// "2:14 AM", in the calendar's time zone.
    public static func timeLabel(_ date: Date, calendar: Calendar = storedDayCalendar()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "h:mm a"
        return f.string(from: date)
    }
}
