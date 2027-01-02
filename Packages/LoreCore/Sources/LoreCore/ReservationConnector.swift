import Foundation

// The connector boundary (docs/universe/reservations.md, section 8): what was shared or pasted, the
// protocol each site's parser meets, and the text helpers they share. Nothing here fetches anything
// (decision D7): a parser reads characters, and a link is read for its own characters only.

// MARK: - What was shared or pasted

/// What was shared or pasted. No network, no files: only characters.
public struct ReservationSource: Equatable, Sendable {
    public var subject: String?
    public var sender: String?
    /// Plain text, cut to `ReservationText.maxBody` characters.
    public var body: String
    public var urls: [URL]
    /// Resolves "Thu, Jan 14" to a year.
    public var receivedAt: Date

    /// The parts, already apart. The body is taken as it is, and cut.
    public init(subject: String? = nil, sender: String? = nil, body: String, urls: [URL] = [], receivedAt: Date) {
        self.subject = ReservationText.headerValue(subject)
        self.sender = ReservationText.headerValue(sender)
        self.body = ReservationText.cut(body)
        self.urls = ReservationText.unique(urls)
        self.receivedAt = receivedAt
    }

    /// Pasted or shared text: HTML and forwarded-mail chrome come off, "Subject:" and "From:" lines are
    /// split off the top, and the links in the text join `urls`.
    public init(text: String, urls: [URL] = [], receivedAt: Date) {
        let raw = String(text.prefix(ReservationText.maxRaw))
        let split = ReservationText.splitHeaders(ReservationText.plain(raw))
        self.subject = ReservationText.headerValue(split.subject)
        self.sender = ReservationText.headerValue(split.sender)
        self.body = ReservationText.cut(split.body)
        self.urls = ReservationText.unique(urls + ReservationText.links(in: raw))
        self.receivedAt = receivedAt
    }

    /// "resy.com", from "Resy <no-reply@resy.com>". Lowercased. Nil when the sender has no address.
    public var senderDomain: String? {
        guard let sender, let at = sender.lastIndex(of: "@") else { return nil }
        let tail = sender[sender.index(after: at)...]
        let domain = String(tail.prefix { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" })
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-")).lowercased()
        return domain.contains(".") ? domain : nil
    }

    /// The hosts of its links, lowercased.
    public var linkHosts: [String] { urls.compactMap { $0.host?.lowercased() } }

    /// The subject and the body together, for a parser that looks for a phrase in either.
    public var text: String { [subject, body].compactMap { $0 }.joined(separator: "\n") }
}

// MARK: - The connector protocol

public enum ReservationMatch: Int, Comparable, Sendable {
    case no, maybe, yes
    public static func < (a: ReservationMatch, b: ReservationMatch) -> Bool { a.rawValue < b.rawValue }
}

/// One site's parser. Pure: the same characters always read the same way.
public protocol ReservationConnector: Sendable {
    var provider: ReservationProvider { get }
    /// Cheap: the sender's domain, a link's host, or the site's own words.
    func recognizes(_ source: ReservationSource) -> ReservationMatch
    /// The reservation in a confirmation, change, cancellation or reminder. Nil when it isn't one.
    func parse(_ source: ReservationSource, calendar: Calendar) -> ParsedReservation?
    /// A bare booking link: the venue from its path, the day, time and party size from its query.
    func parse(link: URL) -> ParsedReservation?
}

public enum ReservationConnectors {
    /// Every site's parser, one per site: each in its own file, with its own fixtures under
    /// `Tests/LoreCoreTests/Resources/Reservations/<site>/`. Lore is not a site to import from.
    public static let all: [any ReservationConnector] = [ResyConnector(), OpenTableConnector(),
                                                         SevenRoomsConnector(), TockConnector()]

    /// The best reading: the connector that is surest it is theirs, then the fullest parse. A connector
    /// that can't read the text is asked about each link instead.
    public static func parse(_ source: ReservationSource, connectors: [any ReservationConnector] = all,
                             calendar: Calendar) -> ParsedReservation? {
        var best: (match: ReservationMatch, parsed: ParsedReservation)?
        for connector in connectors {
            let match = connector.recognizes(source)
            guard match > .no else { continue }
            guard let parsed = connector.parse(source, calendar: calendar)
                    ?? source.urls.lazy.compactMap({ connector.parse(link: $0) }).first else { continue }
            if let current = best, !isBetter(match, parsed, than: current) { continue }
            best = (match, parsed)
        }
        return best?.parsed
    }

    /// True when some connector thinks this is, or may be, one of its own.
    public static func recognizes(_ source: ReservationSource, connectors: [any ReservationConnector] = all) -> Bool {
        connectors.contains { $0.recognizes(source) > .no }
    }

    /// Surer of the site first, then fewer things missing, then a surer reading. A tie keeps the earlier one.
    static func isBetter(_ match: ReservationMatch, _ parsed: ParsedReservation,
                         than current: (match: ReservationMatch, parsed: ParsedReservation)) -> Bool {
        if match != current.match { return match > current.match }
        if parsed.missing.count != current.parsed.missing.count { return parsed.missing.count < current.parsed.missing.count }
        return parsed.confidence > current.parsed.confidence
    }
}

// MARK: - Text helpers

/// What the parsers share: reading a day, a time, a party size and a labelled value out of mail text,
/// and making pasted mail plain first. Tolerant on purpose. What can't be read is left out, never
/// guessed: the review page asks for it.
enum ReservationText {
    /// The body is cut to this many characters, so the share extension stays well inside its memory limit.
    static let maxBody = 20_000
    /// Raw text is cut to this before HTML comes off: a mail's styles can run to many times its words.
    static let maxRaw = 200_000
    static let maxLinks = 40
    static let maxHeader = 300

    static func cut(_ text: String) -> String { text.count > maxBody ? String(text.prefix(maxBody)) : text }

    /// A header's value: one line, trimmed, capped, nil when empty.
    static func headerValue(_ text: String?) -> String? {
        guard let first = text?.split(whereSeparator: \.isNewline).first else { return nil }
        let line = first.trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : String(line.prefix(maxHeader))
    }

    static func unique(_ urls: [URL]) -> [URL] {
        var seen: Set<String> = []
        return Array(urls.filter { seen.insert($0.absoluteString).inserted }.prefix(maxLinks))
    }

    // MARK: Plain text

    /// Pasted mail as plain text: HTML tags and entities, forwarded-mail chrome ("---------- Forwarded
    /// message ---------", "Begin forwarded message:", `>` quote marks, "Fwd:" and "FW:" prefixes),
    /// zero-width characters and repeated blank lines all come off.
    static func plain(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // A tag's name is followed by a space, a slash or its end, so "<no-reply@resy.com>" is not a tag.
        if matches(#"<\s*/?\s*[a-z][a-z0-9]*(?:\s[^<>]*)?/?>|<!--"#, in: s) {
            s = replace(#"<!--.*?-->"#, in: s, with: " ", [.caseInsensitive, .dotMatchesLineSeparators])
            s = replace(#"<(style|script|head|title)\b[^>]*>.*?</\1\s*>"#, in: s, with: " ",
                        [.caseInsensitive, .dotMatchesLineSeparators])
            // In a whole HTML mail a line break in the source is only a space.
            if matches(#"<\s*(html|body|table|div|p|br|td)\b"#, in: s) { s = replace(#"\s+"#, in: s, with: " ") }
            s = replace(#"<br\s*/?>"#, in: s, with: "\n")
            s = replace(#"</?(p|div|tr|table|h[1-6]|li|ul|ol|blockquote|hr)\b[^>]*>"#, in: s, with: "\n")
            s = replace(#"</t[dh]\s*>"#, in: s, with: " ")
            s = replace(#"<\s*/?\s*[a-z][a-z0-9]*(?:\s[^<>]*)?/?>|<![^>]*>"#, in: s, with: "")
        }
        s = decodingEntities(s)
        s = String(String.UnicodeScalarView(s.unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
            if zeroWidth.contains(scalar.value) { return nil }
            if spaces.contains(scalar.value) { return " " }
            return scalar
        }))

        var lines: [String] = []
        for var line in s.components(separatedBy: "\n") {
            line = replace(#"^(?:[ \t]*>)+[ \t]?"#, in: line, with: "")
            line = replace(#"[ \t]+"#, in: line, with: " ").trimmingCharacters(in: .whitespaces)
            if matches(#"^-{2,} ?(forwarded message|original message) ?-{2,}$"#, in: line)
                || matches(#"^begin forwarded message:$"#, in: line)
                || matches(#"^on .{6,120} wrote:$"#, in: line) {
                continue
            }
            line = replace(#"^(subject: ?)?(?:(?:fwd|fw) ?: ?)+"#, in: line, with: "$1")
            if line.isEmpty, lines.last?.isEmpty ?? true { continue }
            lines.append(line)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// Zero-width and invisible characters mail is padded with: they split "Carbone" in two for a parser.
    private static let zeroWidth: Set<UInt32> = [0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD, 0x034F, 0x061C,
                                                 0x200E, 0x200F]
    /// Spaces that aren't the space: no-break, narrow no-break (iOS puts one in "8:00 PM"), thin, figure.
    private static let spaces: Set<UInt32> = [0x00A0, 0x202F, 0x2007, 0x2009, 0x200A, 0x2002, 0x2003]

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ensp": " ", "emsp": " ",
        "thinsp": " ", "ndash": "\u{2013}", "mdash": "\u{2014}", "lsquo": "\u{2018}", "rsquo": "\u{2019}",
        "ldquo": "\u{201C}", "rdquo": "\u{201D}", "hellip": "\u{2026}", "middot": "\u{00B7}", "bull": "\u{2022}",
        "copy": "\u{00A9}", "reg": "\u{00AE}", "trade": "\u{2122}", "deg": "\u{00B0}", "zwnj": "", "zwj": "",
        "eacute": "\u{00E9}", "egrave": "\u{00E8}", "ecirc": "\u{00EA}", "aacute": "\u{00E1}", "agrave": "\u{00E0}",
        "acirc": "\u{00E2}", "iacute": "\u{00ED}", "oacute": "\u{00F3}", "ocirc": "\u{00F4}", "uacute": "\u{00FA}",
        "ntilde": "\u{00F1}", "ouml": "\u{00F6}", "uuml": "\u{00FC}", "auml": "\u{00E4}", "ccedil": "\u{00E7}",
        "Eacute": "\u{00C9}", "aring": "\u{00E5}", "oslash": "\u{00F8}",
    ]

    /// `&amp;`, `&#39;` and `&#x2019;`, each read once (so "&amp;lt;" stays "&lt;"). A name that isn't
    /// known is left as it is.
    static func decodingEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let ns = text as NSString
        var out = "", last = 0
        for m in regex(#"&(#[0-9]{1,7}|#x[0-9a-f]{1,6}|[a-z][a-z0-9]{1,9});"#).matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1))
            var value: String?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                value = UInt32(name.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
            } else if name.hasPrefix("#") {
                value = UInt32(name.dropFirst()).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
            } else {
                value = entities[name] ?? entities[name.lowercased()]
            }
            guard let value else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + value
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    // MARK: Headers and links

    /// "Subject:" and "From:" split off pasted or forwarded mail. The mail's own header block (its
    /// "Date:" and "To:" lines too) leaves the body, so the day the mail was sent is never read as the
    /// day of the table. A confirmation's own "Date:" label, the line above its "Time:", stays.
    static func splitHeaders(_ plain: String) -> (subject: String?, sender: String?, body: String) {
        var lines = plain.components(separatedBy: "\n")
        func header(_ i: Int) -> (key: String, value: String)? {
            guard lines.indices.contains(i),
                  let m = firstMatch(#"^(subject|from|date|sent|to|cc|bcc|reply-to) ?: ?(.*)$"#, in: lines[i]) else { return nil }
            if m[1].lowercased() == "date", lines.indices.contains(i + 1), matches(#"^time ?:"#, in: lines[i + 1]) { return nil }
            return (m[1].lowercased(), m[2].trimmingCharacters(in: .whitespaces))
        }
        guard let start = lines.indices.prefix(30).first(where: { ["subject", "from"].contains(header($0)?.key ?? "") }) else {
            return (nil, nil, plain)
        }
        var end = start, subject: String?, sender: String?
        while let found = header(end) {
            if found.key == "subject", subject == nil { subject = found.value }
            if found.key == "from", sender == nil { sender = found.value }
            end += 1
        }
        // A lone "From: the team at Carbone" is the mail's own words, not a header.
        guard subject != nil || sender?.contains("@") == true else { return (nil, nil, plain) }
        lines.removeSubrange(start..<end)
        let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (subject, sender, replace(#"\n{3,}"#, in: body, with: "\n\n"))
    }

    /// The `http` and `https` links in raw text, in order, each once. Read for their characters only.
    static func links(in text: String) -> [URL] {
        var out: [URL] = []
        for m in allMatches(#"https?://[^\s<>"'()\[\]]+"#, in: text) {
            var link = m[0].replacingOccurrences(of: "&amp;", with: "&")
            while let last = link.last, ".,;:!?".contains(last) { link.removeLast() }
            if let url = URL(string: link), url.host != nil { out.append(url) }
            if out.count >= maxLinks * 2 { break }
        }
        return unique(out)
    }

    // MARK: The day

    private static let weekdayPattern = #"(mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)"#
    private static let monthPattern = #"(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"#
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    /// `Calendar`'s numbers: Sunday is 1.
    private static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    /// The first day written in `text`: "Thursday, January 14, 2027", "Thu, Jan 14", "Jan 14, 2027",
    /// "1/14/27", "2027-01-14", "14 January 2027". With no year it is the next such day on or after
    /// `reference`. A named weekday has to agree, or that day isn't read.
    static func day(in text: String, reference: Date, calendar: Calendar) -> DateComponents? {
        struct Found { let location: Int; let range: NSRange; let monthFirst: Bool; let day: DateComponents }
        var found: [Found] = []
        func add(_ m: Match, monthFirst: Bool = false, year: String?, month: Int?, day: String, weekday: String? = nil) {
            guard let month, let dayNumber = Int(day) else { return }
            let named = weekday.flatMap { w in weekdays.firstIndex(of: String(w.lowercased().prefix(3))).map { $0 + 1 } }
            guard let parts = resolve(year: year.flatMap { Int($0) }, month: month, day: dayNumber, weekday: named,
                                      reference: reference, calendar: calendar) else { return }
            found.append(Found(location: m.range.location, range: m.range, monthFirst: monthFirst, day: parts))
        }
        func monthNumber(_ name: String) -> Int? { months.firstIndex(of: String(name.lowercased().prefix(3))).map { $0 + 1 } }

        // "Thursday, January 14, 2027", "Thu, Jan 14", "Jan 14th". Not "Jan 8:00 PM".
        for m in allMatches(#"\b(?:"# + weekdayPattern + #"\b[.,]?\s+)?"# + monthPattern
                            + #"\b\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?![:.]\d|\d|\s*[ap]\.?m\b)(?:,?\s+(\d{4})\b)?"#, in: text) {
            add(m, monthFirst: true, year: m[4], month: monthNumber(m[2]), day: m[3], weekday: m[1].isEmpty ? nil : m[1])
        }
        // "14 January 2027", "Thu 14 Jan".
        for m in allMatches(#"\b(?:"# + weekdayPattern + #"\b[.,]?\s+)?(?<![\d:/.\-])(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?"#
                            + monthPattern + #"\b\.?(?:,?\s+(\d{4})\b)?"#, in: text) {
            add(m, year: m[4], month: monthNumber(m[3]), day: m[2], weekday: m[1].isEmpty ? nil : m[1])
        }
        // "1/14/27", "01/14/2027": month first, as the four sites write it. Never without a year.
        for m in allMatches(#"(?<![\d/.\-])(\d{1,2})/(\d{1,2})/(\d{4}|\d{2})(?![\d/])"#, in: text) {
            add(m, year: m[3].count == 2 ? "20" + m[3] : m[3], month: Int(m[1]), day: m[2])
        }
        // "2027-01-14", and the front of "2027-01-14T19:30".
        for m in allMatches(#"(?<![\d\-])(\d{4})-(\d{2})-(\d{2})(?!\d)"#, in: text) {
            add(m, year: m[1], month: Int(m[2]), day: m[3])
        }
        // "4 Jan 14" is "Jan 14" after a 4, not the 4th of January.
        let monthFirst = found.filter(\.monthFirst)
        found.removeAll { f in !f.monthFirst && monthFirst.contains { NSIntersectionRange($0.range, f.range).length > 0 } }
        return found.min { $0.location < $1.location }?.day
    }

    /// A real day, with the year worked out when it wasn't written. Nil for a day that doesn't exist,
    /// and when a named weekday disagrees.
    static func resolve(year: Int?, month: Int, day: Int, weekday: Int?, reference: Date, calendar: Calendar) -> DateComponents? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        // Always Gregorian, as a confirmation is: the phone's own calendar may not be.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        func date(_ y: Int) -> Date? {
            var parts = DateComponents()
            parts.year = y
            parts.month = month
            parts.day = day
            parts.hour = 12
            guard let date = gregorian.date(from: parts) else { return nil }
            let back = gregorian.dateComponents([.month, .day], from: date)
            return back.month == month && back.day == day ? date : nil
        }
        var picked: (year: Int, date: Date)?
        // A four-digit number that isn't a year near ours is a street number, not a year.
        if let year, (2000...2100).contains(year) {
            picked = date(year).map { (year, $0) }
        } else {
            let today = gregorian.startOfDay(for: reference)
            let first = gregorian.component(.year, from: reference)
            // February 29 can be a few years off.
            for y in first...(first + 8) {
                if let d = date(y), d >= today { picked = (y, d); break }
            }
        }
        guard let picked else { return nil }
        if let weekday, gregorian.component(.weekday, from: picked.date) != weekday { return nil }
        return DateComponents(year: picked.year, month: month, day: day)
    }

    // MARK: The time

    /// The first time written in `text`: "8:00 PM", "8 PM", "8:00pm", "8.00 pm", "20:00". A time with no
    /// AM or PM is read only when it can't be mistaken ("20:00", "09:30"): a bare "7:30" is left for the
    /// review page to ask about. `twentyFourHour` is for a link's query, where "10:30" is the morning.
    static func time(in text: String, twentyFourHour: Bool = false) -> DateComponents? {
        var found: [(location: Int, time: DateComponents)] = []
        for m in allMatches(#"(?<![\d:.])(\d{1,2})(?:[:.](\d{2}))?\s*([ap])\.?m\b"#, in: text) {
            guard let hour = Int(m[1]), (1...12).contains(hour) else { continue }
            let minute = Int(m[2]) ?? 0
            guard (0...59).contains(minute) else { continue }
            let pm = m[3].lowercased() == "p"
            found.append((m.range.location, DateComponents(hour: hour % 12 + (pm ? 12 : 0), minute: minute)))
        }
        for m in allMatches(#"(?<![\d:.])(\d{1,2}):(\d{2})(?::\d{2})?(?![\d:]|\s*[ap]\.?m\b)"#, in: text) {
            guard let hour = Int(m[1]), let minute = Int(m[2]), (0...23).contains(hour), (0...59).contains(minute) else { continue }
            guard twentyFourHour || hour >= 13 || m[1].hasPrefix("0") else { continue }
            found.append((m.range.location, DateComponents(hour: hour, minute: minute)))
        }
        for m in allMatches(#"\bnoon\b"#, in: text) { found.append((m.range.location, DateComponents(hour: 12, minute: 0))) }
        return found.min { $0.location < $1.location }?.time
    }

    // MARK: The party

    private static let numberWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
                                      "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12]
    private static let wordPattern = "two|three|four|five|six|seven|eight|nine|ten|eleven|twelve"

    /// How many the table is for: "Party Size: 4", "Guests: 4", "Party of 4", "Table for 4", "4 guests",
    /// "4 people", "2 adults", "for 4". A label is believed before a loose "for 4". Nil when it isn't
    /// written, or isn't 1 to `ReservationRules.maxParty`.
    static func partySize(in text: String) -> Int? {
        let number = #"(?<![\d:/.])(\d{1,3})(?![\d:/]|\.\d)"#
        let patterns = [
            #"\bparty\s+size\s*[:\-]?\s*"# + number,
            #"\b(?:guests|people|covers|party|seats|adults|number\s+of\s+(?:guests|people))\s*:\s*"# + number,
            #"\bparty\s+of\s+(?:"# + number + "|(one|" + wordPattern + #")\b)"#,
            #"\btable\s+for\s+(?:"# + number + "|(one|" + wordPattern + #")\b)"#,
            number + #"\s+(?:guests?|people|persons?|adults?|diners|seats|covers)\b"#,
            #"\bfor\s+(?:"# + number + "|(" + wordPattern + #")\b)(?!\s*(?:[ap]\.?m\b|minutes?|hours?|days?|nights?|weeks?|months?|years?|%|dollars|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec))"#,
        ]
        for pattern in patterns {
            for m in allMatches(pattern, in: text) {
                let size = Int(m[1]) ?? numberWords[m[2].lowercased()]
                if let size, ReservationRules.isValidParty(size) { return size }
            }
        }
        return nil
    }

    // MARK: Labelled values

    /// The labels a confirmation number goes by, most exact first.
    static let confirmationLabels = ["Confirmation #", "Confirmation Number", "Confirmation No.", "Confirmation Code",
                                     "Reservation ID", "Reservation Number", "Reservation #", "Booking Reference",
                                     "Booking ID", "Confirmation"]

    /// The value after the first of `labels` that is in `text`: the rest of its line, or the next line
    /// when the label has a line to itself (as a table cell does). A label needs its colon, unless it
    /// ends in "#". Capped at `ReservationRules.maxDetail` characters.
    static func labelled(_ labels: [String], in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        for label in labels {
            let words = label.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
            let pattern = #"(?:^|[^\p{L}\p{N}])"# + words.joined(separator: #"\s*"#)
                + (label.hasSuffix("#") ? #"\s*:?"# : #"\s*:"#) + #"\s*(.*)$"#
            for (i, line) in lines.enumerated() {
                guard let m = firstMatch(pattern, in: line) else { continue }
                var value = m[1].trimmingCharacters(in: .whitespaces)
                if value.isEmpty { value = lines[(i + 1)...].first { !$0.isEmpty } ?? "" }
                if !value.isEmpty { return String(value.prefix(ReservationRules.maxDetail)) }
            }
        }
        return nil
    }

    /// The confirmation number in `text`: the first word after a confirmation label that looks like one
    /// (letters, digits and hyphens, with a digit in it or all capitals). "Confirmation: see below" isn't.
    static func confirmationNumber(in text: String) -> String? {
        for label in confirmationLabels {
            guard let value = labelled([label], in: text),
                  let word = value.split(whereSeparator: { $0 == " " || $0 == "," || $0 == ";" }).first else { continue }
            let code = word.trimmingCharacters(in: CharacterSet(charactersIn: "#.:()"))
            guard (4...40).contains(code.count), code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
                  code.contains(where: \.isNumber) || code == code.uppercased() else { continue }
            return code
        }
        return nil
    }

    // MARK: Slugs

    private static let smallWords: Set<String> = ["a", "an", "and", "at", "by", "de", "del", "for", "in", "la", "le", "of", "on", "the", "to"]

    /// "bar-pisellino" to "Bar Pisellino", "the-bar-at-baccarat" to "The Bar at Baccarat". A name made
    /// this way is a `guess`: the review page shows it as something to confirm.
    static func deslug(_ slug: String) -> String {
        let decoded = slug.removingPercentEncoding ?? slug
        let words = decoded.split(whereSeparator: { "-_+ /".contains($0) }).map { $0.lowercased() }
        let named = words.enumerated().map { i, word -> String in
            if i > 0, smallWords.contains(word) { return word }
            return word.prefix(1).uppercased() + word.dropFirst()
        }
        return String(named.joined(separator: " ").prefix(ReservationRules.maxVenueName))
    }

    // MARK: Regular expressions

    /// One match's groups as strings: `[0]` is the whole match, and a group that didn't take part is "".
    struct Match {
        let range: NSRange
        let groups: [String]
        subscript(_ i: Int) -> String { groups.indices.contains(i) ? groups[i] : "" }
    }

    private static let lock = NSLock()
    /// Matches nothing.
    private static let never = try! NSRegularExpression(pattern: "(?!)")
    private static var compiled: [String: NSRegularExpression] = [:]

    /// A compiled pattern, kept: the same few are run on every line of a mail.
    static func regex(_ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) -> NSRegularExpression {
        let key = "\(options.rawValue)|\(pattern)"
        lock.lock()
        defer { lock.unlock() }
        if let made = compiled[key] { return made }
        // Every pattern is a literal in this feature's own code. One that doesn't compile matches nothing.
        let made = (try? NSRegularExpression(pattern: pattern, options: options)) ?? never
        compiled[key] = made
        return made
    }

    static func allMatches(_ pattern: String, in text: String,
                           _ options: NSRegularExpression.Options = [.caseInsensitive]) -> [Match] {
        let ns = text as NSString
        return regex(pattern, options).matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            Match(range: m.range, groups: (0..<m.numberOfRanges).map { i in
                m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
            })
        }
    }

    static func firstMatch(_ pattern: String, in text: String,
                           _ options: NSRegularExpression.Options = [.caseInsensitive]) -> Match? {
        let ns = text as NSString
        guard let m = regex(pattern, options).firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return Match(range: m.range, groups: (0..<m.numberOfRanges).map { i in
            m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
        })
    }

    static func matches(_ pattern: String, in text: String) -> Bool {
        let ns = text as NSString
        return regex(pattern).firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }

    static func replace(_ pattern: String, in text: String, with template: String,
                        _ options: NSRegularExpression.Options = [.caseInsensitive]) -> String {
        let ns = text as NSString
        return regex(pattern, options).stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length),
                                                                withTemplate: template)
    }
}

// MARK: - What the four sites' parsers share

/// One site's wording, as a table: its subjects, its labels, its links. A wording change is a one-line
/// fix here with a new fixture. Each site's connector file holds its own table.
///
/// The shapes are modelled from memory of these sites' mail and links, and are not verified against
/// today's mail (docs/universe/reservations.md, section 8). Real, redacted confirmations become
/// fixtures before `LaunchFlags.reservationImport` turns on.
struct ReservationSiteFormat: Sendable {
    /// A subject, or a sentence in the body, that says what kind of mail this is. Group 1, when the
    /// pattern has one, is the venue.
    struct Shape: Sendable {
        let pattern: String
        let kind: ParsedReservation.Kind
        init(_ pattern: String, _ kind: ParsedReservation.Kind) {
            self.pattern = pattern
            self.kind = kind
        }
    }

    var provider: ReservationProvider
    /// The site's name as mail writes it, as patterns ("Resy", "Powered by SevenRooms").
    var names: [String]
    var subjects: [Shape]
    /// Sentences of the site's own, beside `ReservationSiteReader.commonPhrases`.
    var phrases: [Shape] = []
    var venueLabels: [String] = ["Restaurant", "Venue", "Restaurant Name", "Venue Name"]
    /// The labels a seating type or an experience goes by.
    var seatingLabels: [String] = []
    /// Lines that are a seating type all by themselves ("Dining Room").
    var seatings: [String] = []
    var nameLabels: [String] = []
    var notesLabels: [String] = []
    /// True when the mail comes "on behalf of" the venue, with the venue's name as the sender's.
    var senderIsVenue = false
    /// A link's path and query, when it manages a booking. Only the booker ever keeps one (decision D3).
    var manageLinks: [String]
    /// Words that say the table is paid for already.
    var prepaid: [String] = []
    /// The keys of a booking link's query.
    var dayKeys: [String]
    var timeKeys: [String]
    var dateTimeKeys: [String] = []
    var partyKeys: [String]
}

/// Reads one site's mail and links with its table. Pure: only characters, and nothing is ever fetched
/// (decision D7). What can't be read is left out, and the review page asks for it.
struct ReservationSiteReader: Sendable {
    let format: ReservationSiteFormat
    /// The venue's slug in a link's path, and for a site that has them, the experience's.
    let slug: @Sendable (_ path: [String]) -> (venue: String, experience: String?)?
    /// A site's own way to find the seating or the experience, given the lines, the venue and the line the day is on.
    var experience: (@Sendable (_ lines: [String], _ venue: String?, _ dayLine: Int?) -> String?)?

    private var provider: ReservationProvider { format.provider }

    // MARK: Whose is it

    /// Theirs for sure: the sender is on the site, a link manages a booking there, or the site's link is
    /// all that was shared. Maybe: some other link to the site, or its name in the words.
    func recognizes(_ source: ReservationSource) -> ReservationMatch {
        if provider.owns(host: source.senderDomain) { return .yes }
        let own = source.urls.filter { provider.owns(host: $0.host) }
        if own.contains(where: { manageLink($0) != nil }) { return .yes }
        if !own.isEmpty {
            let words = ReservationText.replace(Self.linkPattern, in: source.text, with: "")
            return words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .yes : .maybe
        }
        let text = source.text + "\n" + (source.sender ?? "")
        return format.names.contains { ReservationText.matches($0, in: text) } ? .maybe : .no
    }

    /// `url` when it manages a booking on this site: `https`, on the site's own hosts, and one of the
    /// table's shapes. Anything else is dropped.
    func manageLink(_ url: URL) -> URL? {
        guard let kept = ReservationRules.manageURL(url, for: provider) else { return nil }
        let tail = kept.path + "?" + (kept.query ?? "")
        return format.manageLinks.contains { ReservationText.matches($0, in: tail) } ? kept : nil
    }

    // MARK: Mail

    /// The reservation in a confirmation, a change, a cancellation or a reminder. Nil when the mail
    /// isn't this site's, or isn't about a table.
    func parse(_ source: ReservationSource, calendar: Calendar) -> ParsedReservation? {
        guard recognizes(source) > .no else { return nil }
        let subject = source.subject.map { ReservationText.replace(#"^(?:(?:fwd?|fw|re)\s*:\s*)+"#, in: $0, with: "") }
        let lines = Self.lines(of: source.body)
        let text = lines.joined(separator: "\n")

        // What kind of mail, and the venue when the subject names it.
        var kind: ParsedReservation.Kind?
        var venue: String?
        var venueIsWritten = true
        if let subject, let found = Self.first(of: format.subjects, in: subject) {
            kind = found.kind
            venue = Self.venueName(found.venue)
        }
        if kind == nil { kind = Self.first(of: format.phrases + Self.commonPhrases, in: text)?.kind }

        // The day and the time: a label first, then the first line a day is written on.
        let when = Self.when(in: lines, reference: source.receivedAt, calendar: calendar)
        let partySize = ReservationText.partySize(in: text) ?? subject.flatMap { ReservationText.partySize(in: $0) }

        // The venue, from the surest place to the least sure.
        if venue == nil, let labelled = Self.value(after: format.venueLabels, in: lines).flatMap(Self.venueName),
           isNameLike(labelled, inASentence: true) {
            venue = labelled
        }
        if venue == nil, format.senderIsVenue, provider.owns(host: source.senderDomain) { venue = senderVenue(source.sender) }
        if venue == nil { venue = venueInASentence(text) ?? subject.flatMap(venueInASentence) }
        if venue == nil, let heading = heading(in: lines, above: when.dayLine) {
            venue = heading
            venueIsWritten = false
        }

        // The site's own links: one that manages the booking, and the venue's slug.
        let own = source.urls.filter { provider.owns(host: $0.host) }
        let linked = own.compactMap { parse(link: $0)?.venue }
        var slug = venue.flatMap { name in linked.first { PlaceGuess.sameName($0.name, name) }?.providerSlug }
        var venueIsAGuess = false
        if venue == nil, kind != nil, let first = linked.first {
            venue = first.name
            slug = first.providerSlug
            venueIsAGuess = true
        }

        // Is it a reservation at all? Mail that says so needs a venue or a day. Mail that doesn't has
        // to read like a booking's own block: a day on a short line, with the time and the party size
        // beside it. A newsletter's paragraph with a date in it is not one.
        if kind != nil {
            guard venue != nil || when.day != nil else { return nil }
        } else {
            guard let dayLine = when.dayLine, when.timeIsBeside, lines[dayLine].count <= Self.blockLine else { return nil }
            let beside = lines[max(0, dayLine - 4)...min(lines.count - 1, dayLine + 4)].joined(separator: "\n")
            guard ReservationText.partySize(in: beside) != nil else { return nil }
        }

        // A seating type on a line of its own is kept as the table writes it, whatever the mail's capitals.
        let seating = Self.value(after: format.seatingLabels, in: lines)
            ?? lines.lazy.compactMap { line in format.seatings.first { $0.caseInsensitiveCompare(line) == .orderedSame } }.first
            ?? experience?(lines, venue, when.dayLine)
        let confirmation = ReservationConfirmation(
            number: ReservationText.confirmationNumber(in: text),
            manageURL: own.lazy.compactMap { manageLink($0) }.first,
            nameOnBooking: Self.value(after: format.nameLabels + ["Name"], in: lines),
            experience: seating.map { String($0.prefix(ReservationRules.maxDetail)) },
            isPrepaid: format.prepaid.contains { ReservationText.firstMatch($0, in: source.body, [.caseInsensitive, .anchorsMatchLines]) != nil })

        var parsed = ParsedReservation(
            provider: provider, kind: kind ?? .confirmed,
            venue: venue.map { ReservationVenue(name: $0, address: Self.address(in: lines), providerSlug: slug) },
            day: when.day, time: when.time, partySize: partySize, confirmation: confirmation,
            notes: ReservationRules.notes(Self.value(after: format.notesLabels, in: lines, limit: ReservationRules.maxNotes)))
        if venueIsAGuess {
            parsed.confidence = .guess
        } else if kind != nil, venueIsWritten, parsed.missing.isEmpty {
            parsed.confidence = .exact
        } else {
            parsed.confidence = .likely
        }
        return parsed
    }

    // MARK: Links

    /// A booking link: the venue from its path, the day, the time and the party size from its query.
    /// The name is the slug made readable, so it is only ever a guess. Nil for a link with no venue in it.
    func parse(link url: URL) -> ParsedReservation? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              provider.owns(host: url.host), url.absoluteString.count <= 2_000 else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        // A logo or a tracking pixel on the site's host is not a venue's page.
        guard !ReservationText.matches(#"\.(?:png|gif|jpe?g|svg|webp|ico|css|js)$"#, in: url.path),
              let found = slug(path), let venueSlug = Self.cleanSlug(found.venue) else { return nil }
        var query: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            if let value = item.value, query[item.name.lowercased()] == nil { query[item.name.lowercased()] = value }
        }
        func value(_ keys: [String]) -> String? { keys.lazy.compactMap { query[$0.lowercased()] }.first }

        let stamp = value(format.dateTimeKeys)
        let day = value(format.dayKeys).flatMap(Self.linkDay) ?? stamp.flatMap(Self.linkDay)
        let time = value(format.timeKeys).flatMap(Self.linkTime)
            ?? stamp.flatMap { ReservationText.firstMatch(#"[T ](\d{1,2}:\d{2})"#, in: $0) }.flatMap { Self.linkTime($0[1]) }
        let partySize = value(format.partyKeys).flatMap { Int($0) }.flatMap { ReservationRules.isValidParty($0) ? $0 : nil }
        let experience = found.experience.flatMap(Self.cleanSlug).map(ReservationText.deslug)
        return ParsedReservation(
            provider: provider, kind: .confirmed,
            venue: ReservationVenue(name: ReservationText.deslug(venueSlug), providerSlug: venueSlug),
            day: day, time: time, partySize: partySize,
            confirmation: ReservationConfirmation(manageURL: manageLink(url),
                                                  experience: experience.map { String($0.prefix(ReservationRules.maxDetail)) }),
            confidence: .guess)
    }

    /// A slug as the sites write them: letters, digits and hyphens, with a letter in it. Lowercased.
    static func cleanSlug(_ raw: String) -> String? {
        let slug = raw.lowercased()
        guard (1...80).contains(slug.count), slug.contains(where: \.isLetter),
              slug.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }) else { return nil }
        return slug
    }

    /// "2027-01-14", or the front of "2027-01-15T19:30". A real day in a year near ours.
    static func linkDay(_ value: String) -> DateComponents? {
        guard let m = ReservationText.firstMatch(#"^(\d{4})-(\d{2})-(\d{2})(?!\d)"#, in: value),
              let year = Int(m[1]), let month = Int(m[2]), let day = Int(m[3]), (2000...2100).contains(year) else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        return ReservationText.resolve(year: year, month: month, day: day, weekday: nil, reference: .distantPast, calendar: utc)
    }

    /// "20:00", on a 24-hour clock as a link writes it.
    static func linkTime(_ value: String) -> DateComponents? {
        guard let m = ReservationText.firstMatch(#"^(\d{1,2}):(\d{2})(?::\d{2})?$"#, in: value),
              let hour = Int(m[1]), let minute = Int(m[2]), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return DateComponents(hour: hour, minute: minute)
    }

    // MARK: The words every site uses

    static let linkPattern = #"https?://[^\s<>"'()\[\]]+"#
    private static let lineOptions: NSRegularExpression.Options = [.caseInsensitive, .anchorsMatchLines]
    /// The lines of a mail that are read. Past this it is footer.
    static let maxLines = 400
    /// A line of a booking's own block ("Table for 2 on Friday, January 15, 2027 at 7:30 PM") is no
    /// longer than this. A paragraph is.
    static let blockLine = 64

    /// " on Friday", " on Jan 15", " on 1/15": a day after a venue's name. Not the "on" in "Tavern on the Green".
    static let onADay = #"(?:\s+on\s+(?:mon|tue|wed|thu|fri|sat|sun|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|\d).*)?"#

    /// What kind of mail it is, from a body pasted with no subject. Surest first within each kind. Each
    /// is about your table or stands at the head of a line, so a newsletter's "every table is booked"
    /// is not a confirmation. A policy line ("if your reservation is cancelled late...") is not a
    /// cancellation: it has to have happened.
    static let commonPhrases: [ReservationSiteFormat.Shape] = [
        .init(#"\b(?:your|this|the)\s+(?:reservation|booking|table)\b[^.\n]{0,80}?\b(?:has been|was|is now)\s+cancell?ed\b"#, .cancelled),
        .init(#"\byou(?:['\x{2019}]ve| have)\s+cancell?ed\b"#, .cancelled),
        .init(#"^\W*cancell?ation\s+(?:confirmation|confirmed|details)\b"#, .cancelled),
        .init(#"\b(?:your|this|the)\s+(?:reservation|booking|table)\b[^.\n]{0,80}?\b(?:has been|was)\s+(?:updated|changed|modified|moved|rescheduled)\b"#, .changed),
        .init(#"^\W*(?:updated|modified|new)\s+reservation\s+details\b"#, .changed),
        .init(#"^\W*(?:a\s+)?(?:friendly\s+|quick\s+)?reminder\b"#, .reminder),
        .init(#"\byour\s+(?:reservation|booking|table)\b[^.\n]{0,80}?\bis\s+(?:coming up|tomorrow|tonight|today)\b"#, .reminder),
        .init(#"\byour\s+upcoming\s+reservation\b"#, .reminder),
        .init(#"\b(?:your|this)\s+(?:reservation|booking|table)\b[^.\n]{0,80}?\b(?:is|has been)\s+(?:confirmed|booked|reserved|all set)\b"#, .confirmed),
        .init(#"\byou(?:['\x{2019}]re| are)\s+(?:all set|confirmed|booked)\b"#, .confirmed),
        .init(#"^\W*(?:reservation|booking)\s+(?:confirmation|confirmed)\b"#, .confirmed),
        .init(#"^\W*(?:confirmation|reservation|booking)\s*(?:#|number|code|id|no\.?)?\s*:"#, .confirmed),
        .init(#"\bthanks?(?: you)? for (?:booking|reserving|your reservation)\b"#, .confirmed),
    ]

    /// The first shape that matches, a cancellation before a change before a reminder before a
    /// confirmation: "your reservation has been cancelled" in a mail outranks "reservation confirmation".
    static func first(of shapes: [ReservationSiteFormat.Shape], in text: String) -> (kind: ParsedReservation.Kind, venue: String)? {
        for kind in [ParsedReservation.Kind.cancelled, .changed, .reminder, .confirmed] {
            for shape in shapes where shape.kind == kind {
                if let m = ReservationText.firstMatch(shape.pattern, in: text, lineOptions) { return (kind, m[1]) }
            }
        }
        return nil
    }

    /// Where a venue's name stops in a sentence: "...at Carbone is confirmed", "...at Carbone on Thursday",
    /// "...at Carbone for 4", a comma, the end of the sentence or the line. The period in "St. Anselm"
    /// and "Le B." is not the end of a sentence.
    private static let nameEnd = #"(?=\s+(?:is|has been|was|tonight|tomorrow|today)\b"#
        + #"|\s+on\s+(?:mon|tue|wed|thu|fri|sat|sun|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|\d)"#
        + #"|\s+for\s+(?:\d|one\b|two\b|three\b|four\b|five\b|six\b|seven\b|eight\b|a\s+party\b|tonight\b|tomorrow\b|today\b)"#
        + #"|\s+at\s+\d{1,2}(?:[:.]\d{2}|\s*[ap]\.?m\b)"#
        + #"|\s*[,!?]|(?<!\bst|\bmt|\bdr|\b\p{L})\.|\s*$)"#
    /// "at" before a name, not before a time or the words of a policy ("at least 24 hours").
    private static let at = #"at\s+(?!least\b|any\b|all\b|this\b|that\b|our\b|your\b|a\s|an\s|\d{1,2}[:.]\d{2}|\d{1,2}\s*[ap]\.?m\b)"#
    /// A venue's name is at most `ReservationRules.maxVenueName` characters, so the search for its end is too.
    private static let name = "(.{1,120}?)"
    private static let venuePhrases = [
        #"\b(?:reservation|booking|table|dinner|lunch|brunch|drinks|seats?|spot)\s+"# + at + name + nameEnd,
        #"\bsee you (?:soon |tonight |tomorrow )?"# + at + name + nameEnd,
        #"\b(?:booking|reserving|dining) (?:with|"# + at + ")" + name + nameEnd,
        #"\bconfirmation for "# + name + nameEnd,
        #"\b(?:welcom(?:e|ing) you|seeing you|hosting you) (?:back )?(?:to|"# + at + ")" + name + nameEnd,
    ]
    /// What a sentence puts where a name would go: "booking with us", "welcoming you to our restaurant".
    private static let notANameInASentence = #"^(?:us|you|them|it|here|there|the (?:restaurant|venue|bar|team)|(?:our|your)\b.*)$"#

    /// "Your reservation at Carbone is confirmed": the venue a sentence names.
    private func venueInASentence(_ text: String) -> String? {
        for pattern in Self.venuePhrases {
            for m in ReservationText.allMatches(pattern, in: text, Self.lineOptions).prefix(5) {
                if let name = Self.venueName(m[1]), isNameLike(name, inASentence: true) { return name }
            }
        }
        return nil
    }

    /// A venue's name as it is kept: trimmed, out of its quotes, nil when empty or far too long to be one.
    static func venueName(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespaces)
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"\u{201C}\u{201D}"))
        while name.hasSuffix("!") || name.hasSuffix(":") { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name.count > ReservationRules.maxVenueName ? nil : name
    }

    /// "Dante", from "Dante <reservations@sevenrooms.com>" and "Dante via SevenRooms <...>". Nil when the
    /// sender is the site itself, or a mailbox's name rather than a venue's.
    private func senderVenue(_ sender: String?) -> String? {
        guard let sender, let open = sender.firstIndex(of: "<") else { return nil }
        var name = String(sender[..<open]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'\u{201C}\u{201D}"))
        // "Dante via SevenRooms" is Dante. "The Bar at Baccarat" keeps its "at".
        let site = "(?:" + format.names.joined(separator: "|") + ")"
        name = ReservationText.replace(#"\s+(?:via|on|at|through|by|powered by)\s+"# + site + #"\s*$"#, in: name, with: "")
        guard !ReservationText.matches(#"\b(?:reservations?|bookings?|no-?reply|do-?not-?reply|team|support|notifications?)\b|@"#, in: name),
              !format.names.contains(where: { ReservationText.matches($0, in: name) }) else { return nil }
        return Self.venueName(name)
    }

    // MARK: The body

    /// The value after the first of `labels` that heads a line ("Date: Saturday, January 16"): the rest
    /// of the line, or the next line when the label has its line to itself, as a table cell does. Only
    /// at the head of a line: "we sent this to your email address: ..." is not the venue's address, and
    /// "call the restaurant: ..." is not its name.
    static func value(after labels: [String], in lines: [String], limit: Int = ReservationRules.maxDetail) -> String? {
        for label in labels {
            let words = label.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
            let pattern = #"^\W*"# + words.joined(separator: #"\s+"#) + #"\s*:\s*(.*)$"#
            for (i, line) in lines.enumerated() {
                guard let m = ReservationText.firstMatch(pattern, in: line) else { continue }
                let value = (m[1].isEmpty ? (lines[(i + 1)...].first { !$0.isEmpty } ?? "") : m[1]).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { return String(value.prefix(limit)) }
            }
        }
        return nil
    }

    /// The body as lines to read: links out (their characters hold dates of their own), what the table
    /// was before a change out, the day it was booked out, a receipt's sums out, and no more than `maxLines`.
    static func lines(of body: String) -> [String] {
        var text = ReservationText.replace(linkPattern, in: body, with: "")
        text = ReservationText.replace(#"\b(moved|changed|updated|rescheduled)\s+from\s+[^\n]{1,60}?\s+to\s+"#, in: text, with: "$1 to ")
        var lines = text.components(separatedBy: "\n").prefix(maxLines * 2).map { $0.trimmingCharacters(in: .whitespaces) }
        lines.removeAll { ReservationText.matches(notTheTable, in: $0) }
        return Array(cuttingReceipt(lines).prefix(maxLines))
    }

    /// Lines that give a day and a time that are not the table's: what it was before a change
    /// ("Previously: ...", "Was: ..."), and when the booking was made ("Booked on Jan 2", "Booking date: ...").
    private static let notTheTable = #"^(?:previous(?:ly)?|was|old|original(?:ly)?|before|formerly)\b[^:]{0,30}:"#
        + #"|^(?:booked|purchased|ordered|reserved|made|created|placed|sent)\s+on\b|^(?:booking|purchase|order)\s+date\b"#

    private static let receiptHeading = #"^(?:your\s+)?(?:receipt|order summary|payment summary|payment details|purchase summary|payment)\s*:?$"#
    private static let money = #"[$\x{20AC}\x{00A3}]\s?\d|\b(?:subtotal|total|tax|tip|gratuity|service charge|paid|deposit|visa|mastercard|amex|card ending)\b"#

    /// A prepaid booking's receipt says it is prepaid and is otherwise ignored (decision D8): its
    /// quantities and sums are not a party size. The block runs from its heading to the first gap that
    /// isn't followed by more money.
    static func cuttingReceipt(_ lines: [String]) -> [String] {
        guard let start = lines.firstIndex(where: { ReservationText.matches(receiptHeading, in: $0) }) else { return lines }
        var end = start + 1
        while end < lines.count {
            if lines[end].isEmpty {
                guard let next = lines[end...].first(where: { !$0.isEmpty }), ReservationText.matches(money, in: next) else { break }
            }
            end += 1
        }
        return Array(lines[..<start] + lines[end...])
    }

    private static let dayLabels = ["Date", "Reservation Date", "Date & Time", "Date and Time", "When", "Day"]
    private static let timeLabels = ["Time", "Reservation Time", "Arrival Time", "Date & Time", "Date and Time", "When"]

    /// The day, the time and the line the day is on. A "Date:" and a "Time:" label are believed first.
    /// Otherwise the day is the first one written, and the time is the one beside it: on its line, on
    /// the lines just below, or on the line above. Failing that it is the first time anywhere, and
    /// `timeIsBeside` is false.
    static func when(in lines: [String], reference: Date, calendar: Calendar)
        -> (day: DateComponents?, time: DateComponents?, dayLine: Int?, timeIsBeside: Bool) {
        let text = lines.joined(separator: "\n")
        func day(_ line: String) -> DateComponents? { ReservationText.day(in: line, reference: reference, calendar: calendar) }

        var found = value(after: dayLabels, in: lines).flatMap(day)
        var dayLine: Int?
        // Only look line by line when there is a day to find.
        if found != nil || day(text) != nil {
            for (i, line) in lines.enumerated() where !line.isEmpty {
                guard let here = day(line), found == nil || here == found else { continue }
                found = here
                dayLine = i
                break
            }
        }
        var time = value(after: timeLabels, in: lines).flatMap { ReservationText.time(in: $0) }
        if time == nil, let dayLine {
            let below = lines[(dayLine + 1)...].filter { !$0.isEmpty }.prefix(3)
            let above = lines[..<dayLine].last { !$0.isEmpty }
            time = ([lines[dayLine]] + below + [above].compactMap { $0 }).lazy.compactMap { ReservationText.time(in: $0) }.first
        }
        if let time { return (found, time, dayLine, true) }
        return (found, ReservationText.time(in: text), dayLine, false)
    }

    /// Words a venue's heading never has: the mail's own.
    private static let notAName = #"\b(?:reservation|reserved|confirm\w*|booking|booked|cancel\w*|reminder|updated?|changed|modified|"#
        + #"manage|modify|directions|calendar|unsubscribe|details|receipt|privacy|terms|help|view|click|download|hello|thanks?|"#
        + #"welcome|dear|all set|see you|your|you|we|our|us)\b|^(?:hi|hey)\b|\x{00A9}|[@$:]"#

    /// True when `line` could be a venue's name on a line of its own: short, no label, none of the
    /// mail's own words, and not a day, a time, a party size, an address, a phone number or the site.
    func isNameLike(_ line: String, inASentence: Bool = false) -> Bool {
        let words = line.split(separator: " ")
        guard (1...60).contains(line.count), words.count <= 8, line.contains(where: \.isLetter) else { return false }
        if !inASentence {
            if ReservationText.matches(Self.notAName, in: line) { return false }
            if line.hasSuffix(",") || line.hasSuffix("?") || (line.hasSuffix(".") && words.count > 3) { return false }
            if format.seatings.contains(where: { $0.caseInsensitiveCompare(line) == .orderedSame }) { return false }
        } else if ReservationText.matches(Self.notANameInASentence, in: line) {
            return false
        }
        if format.names.contains(where: { ReservationText.matches($0, in: line) }) { return false }
        if ReservationText.time(in: line) != nil || ReservationText.partySize(in: line) != nil { return false }
        if ReservationText.matches(#"\b(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*\.?,|\b\d{4}\b|^[\d\s().+\-]{7,}$"#, in: line) { return false }
        return !Self.isStreet(line)
    }

    /// The venue as a heading: the first name-like line above the day, or anywhere near the top when
    /// there is no day. The least sure way to read a venue from mail, so it is never `exact`.
    private func heading(in lines: [String], above dayLine: Int?) -> String? {
        let top = lines.prefix(dayLine ?? 40).prefix(60)
        return top.first { isNameLike($0) }.flatMap(Self.venueName)
    }

    private static let street = #"^\d{1,5}(?:-\d{1,5})?\s+(?:[\p{L}\d.'\-]+\s+){0,5}?(?:st|street|ave|avenue|blvd|boulevard|rd|road|pl|place|"#
        + #"ln|lane|dr|drive|way|sq|square|broadway|bowery|pkwy|parkway|ct|court|ter|terrace|hwy|highway|row|alley|plaza|pier)\b\.?(?:[,\s].*)?$"#
    private static let cityLine = #"^[\p{L} .'\-]+,\s*[a-z]{2}\.?\s+\d{5}(?:-\d{4})?$"#

    static func isStreet(_ line: String) -> Bool { ReservationText.matches(street, in: line) }

    /// The venue's address: an "Address:" label, or the first line that is a street address, with the
    /// city line under it. Capped at `ReservationRules.maxAddress` characters.
    static func address(in lines: [String]) -> String? {
        if let labelled = value(after: ["Address", "Venue Address", "Restaurant Address"], in: lines, limit: ReservationRules.maxAddress) {
            return labelled
        }
        guard let i = lines.firstIndex(where: { isStreet($0) && ReservationText.time(in: $0) == nil }) else { return nil }
        var address = lines[i]
        if lines.indices.contains(i + 1), ReservationText.matches(cityLine, in: lines[i + 1]) { address += ", " + lines[i + 1] }
        return String(address.prefix(ReservationRules.maxAddress))
    }
}
