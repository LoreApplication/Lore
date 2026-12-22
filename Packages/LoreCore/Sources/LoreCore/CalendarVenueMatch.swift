import Foundation

// MARK: - The calendar's plan for a stop
//
// "Reservation at Carbone" at 8 and photos on that block at 8:40: it was Carbone. The two photo
// flows already use an event whose location field starts with a place's name (NightImport's
// `venueHint`, NightDraft's `addingEvents`). This reads the rest of what invites look like: the
// place in the title ("Drinks at Dante"), in "NAME - address", or in the notes, from Resy,
// OpenTable, Partiful, Luma and people typing.
//
// `CalendarVenueMatch.plans` gives the plans that fit a stop: at its time, and at its place when the
// event has one on the map. Deepvision (`Deepvision.rank`) then leans hard towards a place nearby
// with that name, and locks the stop when the phone was there too (photos or a visit at that time).
// It only ever picks among the places already found near the stop: a plan on its own isn't a stop,
// and nothing from the calendar is looked up or sent anywhere. With no events, nothing changes.

/// What the calendar says about an event besides when and where.
public struct CalendarEventStatus: Equatable, Sendable {
    public var isCancelled: Bool
    public var isDeclined: Bool
    /// From the birthday calendar, or one the person subscribes to (holidays, a team's schedule).
    public var isFromOthersCalendar: Bool

    public static let going = CalendarEventStatus()

    public init(isCancelled: Bool = false, isDeclined: Bool = false, isFromOthersCalendar: Bool = false) {
        self.isCancelled = isCancelled
        self.isDeclined = isDeclined
        self.isFromOthersCalendar = isFromOthersCalendar
    }

    /// The person may well have gone.
    public var counts: Bool { !isCancelled && !isDeclined && !isFromOthersCalendar }
}

/// Where an invite came from.
public enum InviteSource: Equatable, Sendable {
    case resy, openTable, partiful, luma
    /// Typed in, or from somewhere else.
    case other
}

/// An evening at a named place, from one calendar event.
public struct PlannedVenue: Equatable, Sendable {
    /// What the place may be called, likeliest first ("Carbone").
    public let names: [String]
    /// The rest of "NAME, 181 Thompson St, New York", when the event has it.
    public let address: String?
    public let source: InviteSource
    public let startsAt: Date
    public let endsAt: Date
    public let spot: ImportSpot?

    /// This plan is for `place`: one of its names, and near the event when that's on the map.
    func names<P: GuessablePlace>(_ place: P) -> Bool {
        if let spot, !spot.isWithin(CalendarVenueMatch.sameSpotMeters,
                                    of: ImportSpot(latitude: place.latitude, longitude: place.longitude)) { return false }
        return names.contains { PlaceGuess.sameName($0, place.name) }
    }
}

public enum CalendarVenueMatch {
    /// Score for the place a plan names.
    public static let plannedBoost = 3.0
    /// Plans start from 2 PM until 4 AM, as in "Add past nights".
    public static let firstHour = NightImportConfig.standard.eveningStartHour
    public static let lastHour = NightImportConfig.standard.lastEventStartHour
    /// A stop this long before or after an event (minutes early, or staying on) can still be it.
    public static let slack = NightDraftRules.eventSlack
    /// Many invites say only when it starts, so an event lasts at least this long.
    static let minLength: TimeInterval = 2 * 60 * 60
    /// An event on the map has to be this close to the stop (meters).
    public static let sameSpotMeters = NightDraftRules.eventMatchMeters

    // MARK: For a stop

    /// The plans that fit a stop from `arrival` to `departure` at `latitude`, `longitude`, the one
    /// starting closest to it first. `calendar` is in the stop's time zone.
    public static func plans(_ events: [ImportEvent], arrival: Date, departure: Date? = nil,
                             latitude: Double, longitude: Double, calendar: Calendar) -> [PlannedVenue] {
        let stop = ImportSpot(latitude: latitude, longitude: longitude)
        let left = max(arrival, departure ?? arrival)
        return events.compactMap { e -> PlannedVenue? in
            // The time first: it rules out nearly everything, and reading names is the slow part.
            let ends = max(e.endsAt, e.startsAt.addingTimeInterval(minLength))
            guard e.startsAt <= left.addingTimeInterval(slack), ends >= arrival.addingTimeInterval(-slack) else { return nil }
            if let spot = e.spot, !spot.isWithin(sameSpotMeters, of: stop) { return nil }
            return plan(e, calendar: calendar)
        }
        .sorted { abs($0.startsAt.timeIntervalSince(arrival)) < abs($1.startsAt.timeIntervalSince(arrival)) }
    }

    /// The afternoon or evening plan in an event, or nil when it isn't one: cancelled, declined, all day, from a
    /// birthday or subscribed calendar, outside 2 PM to 4 AM, longer than 12 hours, travel or an
    /// appointment, or naming no place.
    public static func plan(_ e: ImportEvent, calendar: Calendar) -> PlannedVenue? {
        guard e.status.counts, !e.isAllDay, e.endsAt >= e.startsAt,
              e.endsAt.timeIntervalSince(e.startsAt) <= NightImportConfig.standard.maxEventHours * 3600 else { return nil }
        let hour = calendar.component(.hour, from: e.startsAt)
        guard hour >= firstHour || hour < lastHour else { return nil }
        guard !isPrivateOrTravel(e.title), !isPrivateOrTravel(e.location) else { return nil }
        let notes = String((e.notes ?? "").prefix(maxNotes))
        let source = source(e.title, e.location, notes)
        let place = inLocation(e.location)
        var names: [String] = []
        for found in [place.name].compactMap({ $0 }) + inTitle(e.title, source: source) + inNotes(notes) {
            guard let name = clean(found), !names.contains(name) else { continue }
            names.append(name)
        }
        guard !names.isEmpty else { return nil }
        return PlannedVenue(names: names, address: place.address ?? addressInTitle(e.title), source: source,
                            startsAt: e.startsAt, endsAt: e.endsAt, spot: e.spot)
    }

    /// Notes can hold a whole email. The place is near the top.
    static let maxNotes = 2_000

    private static func source(_ texts: String...) -> InviteSource {
        let all = texts.joined(separator: "\n").lowercased()
        func says(_ pattern: String) -> Bool { all.range(of: pattern, options: .regularExpression) != nil }
        if says(#"\bresy\b"#) { return .resy }
        if says(#"\bopen ?table\b"#) { return .openTable }
        if says(#"\bpartiful\b"#) { return .partiful }
        if says(#"\blu\.ma\b|\bluma\b"#) { return .luma }
        return .other
    }

    // MARK: Where the name is

    /// "Dante, 79 MacDougal St", "Dante - 79 MacDougal St", Calendar's two lines, or only an address.
    private static func inLocation(_ location: String) -> (name: String?, address: String?) {
        let parts = parts(location, splitting: #"\s+[-–—|]\s+|[,;\n]"#)
        guard let first = parts.first else { return (nil, nil) }
        guard let name = placeName(inLocation: first), placeName(inLocation: location) != nil else {
            return (nil, isStreetAddress(nameWords(first)) ? parts.joined(separator: ", ") : nil)
        }
        let rest = parts.dropFirst().joined(separator: ", ")
        return (name, rest.isEmpty ? nil : rest)
    }

    /// The words an invite is called by, before the place.
    private static let kinds = "reservation|booking|table|dinner|supper|drinks|cocktails|happy hour|party|"
        + "birthday|birthday (?:dinner|drinks|party)|show|concert|gig|comedy|late night|night out|resy|open ?table|partiful|luma"

    private static func inTitle(_ title: String, source: InviteSource) -> [String] {
        let text = singleLineText(title)
        var out: [String] = []
        // "Reservation at Carbone", "Drinks @ Dante at 8": everything after the first "at" ("The Bar
        // at Baccarat" is one place), then each piece of it ("Dinner at 8 at Carbone").
        if let after = capture(#"(?i)(?:^|\s)(?:at\s+|@\s*)(.+)$"#, text) {
            let pieces = parts(after, splitting: #"(?i)\s+(?:at|@)\s+"#)
            out.append(after)
            if pieces.count > 1 { out += pieces }
        }
        // "Resy: Carbone", "Dinner - Via Carota"
        if let named = capture("(?i)^(?:your )?(?:\(kinds))(?: (?:for|party of) \\d+)?\\s*[:\\-–—|]\\s*(.+)$", text) {
            out.append(named)
        }
        // "Carbone reservation", "Carbone - Resy", "Carbone (OpenTable)"
        if let named = capture("(?i)^(.+?)\\s*[:\\-–—|(]?\\s*\\b(?:\(kinds))\\)?$", text) { out.append(named) }
        // "Carbone - 181 Thompson St"
        let halves = parts(text, splitting: #"\s+[-–—|]\s+"#)
        if halves.count == 2, let i = halves.firstIndex(where: { isStreetAddress(nameWords($0)) }) {
            out.append(halves[1 - i])
        }
        // A booking app's event is often just the place.
        if source == .resy || source == .openTable { out.append(text) }
        return out
    }

    private static func addressInTitle(_ title: String) -> String? {
        let halves = parts(singleLineText(title), splitting: #"\s+[-–—|]\s+"#)
        return halves.count > 1 ? halves.first { isStreetAddress(nameWords($0)) } : nil
    }

    private static func inNotes(_ notes: String) -> [String] {
        var out: [String] = []
        for line in notes.split(whereSeparator: \.isNewline).prefix(40) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if let named = capture(#"(?i)^(?:venue|where|location|restaurant|place)\s*:\s*(.+)$"#, text) {
                if let name = inLocation(named).name { out.append(name) }
            } else if let named = capture(#"(?i)\b(?:reservation|table|booking|dinner|drinks|show)\b[^.]{0,40}?\s(?:at|@)\s+([^.!?]+)"#, text) {
                out.append(named)
            }
        }
        return out
    }

    // MARK: Names

    /// A name without what comes after it ("with Sam", "for 4", "at 8", "(Resy)", an address), or nil
    /// when what's left isn't a place's: someone's home, a call, a street address, or only words like
    /// "dinner" and "bar".
    static func clean(_ raw: String) -> String? {
        var name = raw
        for tail in [#"\s*[(\[].*$"#, #"\s+[-–—|]\s+.*$"#, #"\s*[,;].*$"#,
                     #"(?i)\s+(?:with|w/|hosted by|feat\.?|ft\.?|until|till)\s.*$"#,
                     #"(?i)\s+for\s+(?:\d|two|three|four|five|six|a\s|the\s|my\s|\w+['’]s).*$"#,
                     #"(?i)\s+on\s+(?:mon|tue|wed|thu|fri|sat|sun|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|\d).*$"#,
                     #"(?i)\s+(?:today|tonight|tomorrow)$"#,
                     #"(?i)\s+(?:at|@|from)\s*\d{1,2}(?::\d{2})?\s*(?:[ap]m?)?\b.*$"#,
                     #"(?i)\s+\d{1,2}(?::\d{2}\s*(?:[ap]m)?|\s*[ap]m)$"#] {
            name = name.replacingOccurrences(of: tail, with: "", options: .regularExpression)
        }
        // An emoji or a "!" around it.
        name = name.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard name.count <= 80, placeName(inLocation: name) != nil else { return nil }
        let plain: Set<String> = ["the", "a", "an", "my", "our", "your", "his", "her", "their", "home", "house", "place",
                                  "apartment", "apt", "flat", "office", "work", "bar", "bars", "cafe", "restaurant", "club",
                                  "lounge", "grill", "pub", "hotel", "party", "dinner", "supper", "lunch", "brunch", "drinks",
                                  "cocktails", "reservation", "booking", "table", "birthday", "show", "concert", "resy",
                                  "opentable", "partiful", "luma", "night", "out", "somewhere", "with", "for", "and"]
        guard !Set(nameWords(name)).isSubset(of: plain) else { return nil }
        return name
    }

    private static func parts(_ text: String, splitting pattern: String) -> [String] {
        text.replacingOccurrences(of: pattern, with: "\n", options: .regularExpression)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The first group of the first match.
    private static func capture(_ pattern: String, _ text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        let found = text[range].trimmingCharacters(in: .whitespaces)
        return found.isEmpty ? nil : found
    }
}
