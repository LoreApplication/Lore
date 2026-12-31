import Foundation

// Two Hall of Fame moments that #358 left out on purpose (Noah's Dec 20 handoff):
//
// - The Jan 1 pack (`JanFirstPack`): a matte paper pack (not foil) holding only the nights you put
//   in your Hall of Fame that year. Slide or tap to open it; the nights fan out as cards. It's part
//   of Year in Review (Ben, Dec 28 2026): it sits at the top of its year there, all January. On New
//   Year's Day it still opens by itself, once.
// - "On this day" (`OnThisDay`): one local notification a year after a Hall of Fame night, "A year
//   ago tonight", that opens a short memory screen. The notification is off for now
//   (OnThisDayPush.swift); these rules are kept for turning it back on.
//
// Pure rules and copy only; the views are in LoreApp/Views/HallOfFameMoments.swift and the
// scheduling in LoreApp/OnThisDayPush.swift. Nothing here touches the server.

// MARK: - The Jan 1 pack

public enum JanFirstPack {
    // MARK: Copy

    public static let title = "Happy new year"
    /// The pack's front: the wordmark, the year that ended, "Hall of Fame" and this line.
    public static let packLine = "Only the nights you marked."
    public static let slideToOpen = "Slide to open"
    /// VoiceOver for the slider (a tap opens it too).
    public static let openAction = "Open the pack"
    public static let keepTitle = "The nights you'll keep."
    public static let liftHint = "tap a card to lift it"
    public static let makeCard = "Make the share card"
    public static let done = "Done"
    /// Its card in Year in Review, all January.
    public static func cardTitle(year: Int) -> String { "Your \(year) pack" }
    /// The card's action: "again" only once this account has opened it on this phone.
    public static func cardAction(seen: Bool) -> String { seen ? "Open it again" : "Open it" }
    /// The line on the profile's Year in Review card while the pack is in there.
    public static func insideLine(year: Int) -> String { "Your \(year) pack is inside" }

    // MARK: Rules

    /// The year a pack opened at `now` is about: in January, the year that just ended. Nil in
    /// every other month. Read on the Gregorian calendar in `calendar`'s time zone, as nights are
    /// stored, whatever calendar the phone is set to.
    public static func year(now: Date, calendar: Calendar) -> Int? {
        let parts = storedDayCalendar(timeZone: calendar.timeZone).dateComponents([.year, .month], from: now)
        guard let year = parts.year, parts.month == 1 else { return nil }
        return year - 1
    }

    /// True on January 1 (all day), on the clock in `calendar`'s time zone.
    public static func isNewYearsDay(now: Date, calendar: Calendar) -> Bool {
        let parts = storedDayCalendar(timeZone: calendar.timeZone).dateComponents([.month, .day], from: now)
        return parts.month == 1 && parts.day == 1
    }

    /// The pack's nights: only `year`'s marks (by the night's own date), oldest first so the
    /// cards run through the year in order. Ties keep their order.
    public static func nights(_ marks: [HallOfFameMark], year: Int) -> [HallOfFameMark] {
        marks.enumerated()
            .filter { HallOfFame.year(ofDay: $0.element.day) == year }
            .sorted { a, b in a.element.day != b.element.day ? a.element.day < b.element.day : a.offset < b.offset }
            .map(\.element)
    }

    /// The year whose pack opens by itself at `now`, or nil: only on January 1, only once a year
    /// (`seenYear` is the last year this account's pack was shown on this phone), and only with
    /// at least one Hall of Fame night from the year that ended. No marked nights, nothing at all.
    public static func autoOpenYear(now: Date, calendar: Calendar, marks: [HallOfFameMark],
                                    seenYear: Int?) -> Int? {
        guard isNewYearsDay(now: now, calendar: calendar), let year = year(now: now, calendar: calendar),
              seenYear.map({ $0 < year }) ?? true,
              !nights(marks, year: year).isEmpty else { return nil }
        return year
    }

    /// The year whose pack is in Year in Review: any day in January, when the year that ended has
    /// marked nights. Nil otherwise (then Year in Review shows nothing extra).
    public static func reviewYear(now: Date, calendar: Calendar, marks: [HallOfFameMark]) -> Int? {
        guard let year = year(now: now, calendar: calendar), !nights(marks, year: year).isEmpty else { return nil }
        return year
    }

    /// The date line: "Fri, Jan 1, 2027", in `locale`'s language.
    public static func dateLine(now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        let day = storedDayString(now, timeZone: calendar.timeZone)
        return formatShareCardDay(day, locale: locale) ?? day
    }

    /// The name under "Happy new year": the first word of the display name, else the username
    /// with its first letter capitalized (as the auto-title does). Nil with neither.
    public static func firstName(displayName: String?, username: String) -> String? {
        let display = (displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = display.split(whereSeparator: { $0.isWhitespace }).first { return String(first) }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let initial = user.first else { return nil }
        return initial.uppercased() + user.dropFirst()
    }
}

// MARK: - On this day

/// One Hall of Fame night, as "On this day" needs it. Kept on the phone (Codable) so the push can
/// be worked out again before your nights load.
public struct OnThisDayNight: Equatable, Codable, Sendable {
    public let nightId: String
    /// The night's stored day, "yyyy-MM-dd".
    public let day: String
    public let title: String
    /// The night's typed "with" ("Sam and Maya").
    public let person: String
    /// The night's score, when known: two nights on one day, the higher one gets the push.
    public let score: Double?

    public init(nightId: String, day: String, title: String, person: String, score: Double? = nil) {
        self.nightId = nightId
        self.day = day
        self.title = title
        self.person = person
        self.score = score
    }
}

/// What to set: the one "On this day" notification, for `nightId`, at `fireDate`.
public struct OnThisDayPlan: Equatable {
    public let nightId: String
    public let fireDate: Date
    /// The anniversary, "yyyy-MM-dd".
    public let day: String

    public init(nightId: String, fireDate: Date, day: String) {
        self.nightId = nightId
        self.fireDate = fireDate
        self.day = day
    }
}

public enum OnThisDay {
    // MARK: Config

    /// It goes off at 6 PM on the anniversary: "tonight", and early enough to come before the
    /// evening photo nudge (7 PM at the earliest), which then steps aside for the day.
    public static let fireMinutes = 18 * 60
    /// Never before 9 AM (the mockups' rule for every push).
    public static let earliestMinutes = 9 * 60
    /// People named in the body before "and friends".
    public static let namedMax = HallOfFame.namedMax

    // MARK: Copy

    public static let title = "A year ago tonight"
    public static let bodyLead = "A Hall of Fame night."
    /// The memory screen's title and its "Open the night" button.
    public static let screenTitle = "A year ago tonight"
    public static let openNight = "Open the night"
    /// VoiceOver for the photo stack.
    public static let photosHint = "Tap to see the next photo"
    /// The one-tap mute, on the notification and in Settings.
    public static let turnOffAction = "Turn off On this day"
    public static let settingsTitle = "On this day"
    public static let settingsFooter = "On this day no longer sends a note. Nights from a year ago still show in your feed."

    /// The names in a night's typed "with", without "you", "me" and the like, and without counts
    /// ("2 more"): "Sam and Maya" gives ["Sam", "Maya"].
    public static func friendNames(person: String) -> [String] {
        let notAFriend: Set<String> = ["you", "me", "myself", "just me", "solo", "alone", "no one", "nobody"]
        return personNames(person.replacingOccurrences(of: "&", with: " & ")).filter { name in
            let lower = name.lowercased()
            return !notAFriend.contains(lower) && lower.range(of: #"^\d+(\s|$)"#, options: .regularExpression) == nil
        }
    }

    /// "Sam", "Sam and Maya", "Sam, Nia and Maya", "Sam, Nia, Maya and friends". Nil with nobody.
    public static func withNames(_ names: [String]) -> String? {
        let named = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !named.isEmpty else { return nil }
        if named.count == 1 { return named[0] }
        let shown = Array(named.prefix(namedMax))
        if named.count > namedMax { return shown.joined(separator: ", ") + " and friends" }
        return shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1]
    }

    /// "A Hall of Fame night. WV Holiday Bar Crawl with Sam and Maya." Without friends: "A Hall of
    /// Fame night. WV Holiday Bar Crawl." Without a title either: "A Hall of Fame night."
    public static func body(title: String, person: String) -> String {
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = name.last, ".!?".contains(last) { name.removeLast() }
        let with = withNames(friendNames(person: person))
        switch (name.isEmpty, with) {
        case (true, nil): return bodyLead
        case (true, let w?): return "\(bodyLead) With \(w)."
        case (false, nil): return "\(bodyLead) \(name)."
        case (false, let w?): return "\(bodyLead) \(name) with \(w)."
        }
    }

    /// The memory screen's line under the photos: "Sat, Dec 20, 2025 · West Village", or the
    /// date alone with no neighborhood.
    public static func dateLine(day: String, neighborhood: String?, locale: Locale = .current) -> String {
        let date = formatShareCardDay(day, locale: locale) ?? formatDateLabel(day, locale: locale)
        guard let area = neighborhood?.trimmingCharacters(in: .whitespacesAndNewlines), !area.isEmpty else { return date }
        return "\(date) · \(area)"
    }

    /// The neighborhood most of the night's stops were in ("West Village"): the first one on a
    /// tie, nil when no stop has one.
    public static func neighborhood(_ areas: [String?]) -> String? {
        let named = areas.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var counts: [String: Int] = [:]
        for area in named { counts[area, default: 0] += 1 }
        guard let most = counts.values.max() else { return nil }
        return named.first { counts[$0] == most }
    }

    /// The route: stop names in order, joined by an arrow with two spaces each side.
    public static func route(_ stops: [String]) -> String? {
        let names = stops.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return names.isEmpty ? nil : names.joined(separator: "  →  ")
    }

    // MARK: Rules

    /// A year after `day` ("yyyy-MM-dd"): the same month and day next year, and Feb 28 for a
    /// Feb 29. Nil when `day` isn't a stored day.
    public static func anniversary(of day: String) -> String? {
        guard HallOfFame.year(ofDay: day) != nil else { return nil }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        let year = parts[0] + 1
        var dayOfMonth = parts[2]
        if parts[1] == 2, dayOfMonth == 29 {
            let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            if !leap { dayOfMonth = 28 }
        }
        return String(format: "%04d-%02d-%02d", year, parts[1], dayOfMonth)
    }

    /// When it goes off on `day`: `fireMinutes` (never before `earliestMinutes`) on the clock in
    /// `calendar`'s time zone.
    public static func fireDate(on day: String, calendar: Calendar) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let minutes = max(fireMinutes, earliestMinutes)
        var comps = DateComponents()
        comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
        comps.hour = minutes / 60; comps.minute = minutes % 60
        return storedDayCalendar(timeZone: calendar.timeZone).date(from: comps)
    }

    /// The next "On this day" to set, or nil for none (and any set one comes out):
    /// - only when notifications are allowed and the switch in Settings is on;
    /// - a year after a Hall of Fame night, the next one still to come (`fireDate` after `now`);
    /// - one a day: two nights on the same day give one push, for the higher score (a scored
    ///   night over one without; the first in `nights` when they tie or neither has one);
    /// - the day's one push (`OnePushADay`): a day that already has another Lore notification
    ///   (set, delivered, or gone off) is skipped, and the next anniversary is tried.
    public static func next(nights: [OnThisDayNight], now: Date, calendar: Calendar,
                            authorized: Bool, enabled: Bool, otherPushes: [LorePush]) -> OnThisDayPlan? {
        guard authorized, enabled else { return nil }
        var best: [String: (index: Int, night: OnThisDayNight)] = [:]
        for (i, night) in nights.enumerated() {
            guard let day = anniversary(of: night.day) else { continue }
            if let kept = best[day], !beats(night, kept.night) { continue }
            best[day] = (i, night)
        }
        for day in best.keys.sorted() {
            guard let entry = best[day], let fire = fireDate(on: day, calendar: calendar), fire > now else { continue }
            let push = LorePush(kind: .onThisDay, fireDate: fire, nightDate: nil)
            if OnePushADay.allows(push, alongside: otherPushes, calendar: calendar) {
                return OnThisDayPlan(nightId: entry.night.nightId, fireDate: fire, day: day)
            }
        }
        return nil
    }

    /// `a` takes the day from `b` only with a strictly higher score.
    private static func beats(_ a: OnThisDayNight, _ b: OnThisDayNight) -> Bool {
        guard let sa = a.score else { return false }
        guard let sb = b.score else { return true }
        return sa > sb
    }
}
