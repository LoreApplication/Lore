import Foundation

// Sharing a reservation into Lore (docs/universe/reservations.md, section 11). The share extension
// links LoreCore, so it reads the confirmation on the spot and hands the app only the few fields it
// read, in a `lore://reservation?…` link. This does for reservations what `MapsLink.saveLink` does for
// places. Nothing is fetched and nothing is kept: the link only ever opens the review page, and nothing
// is saved until the person taps.

/// What a share or a paste turned out to be.
public enum SharedReservation: Equatable, Sendable {
    /// A reservation, with whatever could be read. The review page asks for the rest.
    case parsed(ParsedReservation)
    /// Something one of the sites sent, or may have, with no table Lore could read in it. `text` is the
    /// start of what was shared, so the person can see it and paste the rest.
    case unread(provider: ReservationProvider?, text: String)
}

public enum ReservationShareLink {
    /// `lore://reservation`.
    public static let host = "reservation"
    static let version = "1"
    /// How much unread text a link carries.
    public static let maxRaw = 1_500
    /// A link longer than this is nobody's reservation.
    static let maxLink = 32_000
    /// Words beside a link that are still "just the link": a page's title, say. Past this it is prose.
    static let maxWordsBesideALink = 120

    // MARK: Reading what was shared or pasted

    /// What `source` is: a reservation to review, something from one of the sites that can't be read,
    /// or nil when no connector thinks it is theirs.
    ///
    /// A venue's link on its own is a reservation with everything but the venue to ask for: the person
    /// shared that page on purpose. The same link inside a newsletter is not: a venue guessed from a
    /// link, with no day, no time and no party size, beside a page of prose, is `unread`.
    public static func read(_ source: ReservationSource, connectors: [any ReservationConnector] = ReservationConnectors.all,
                            calendar: Calendar) -> SharedReservation? {
        let parsed = ReservationConnectors.parse(source, connectors: connectors, calendar: calendar)
        if let parsed, isWorthReviewing(parsed, from: source) { return .parsed(parsed) }
        guard let provider = parsed?.provider ?? surest(source, connectors) else { return nil }
        return .unread(provider: provider, text: raw(source))
    }

    /// False for a guess with nearly everything missing that came out of prose.
    static func isWorthReviewing(_ parsed: ParsedReservation, from source: ReservationSource) -> Bool {
        guard parsed.confidence == .guess, parsed.missing.isSuperset(of: [.day, .time, .partySize]) else { return true }
        let words = ReservationText.replace(ReservationSiteReader.linkPattern, in: source.text, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return words.count <= maxWordsBesideALink
    }

    /// The site that is surest this is theirs, when any is.
    private static func surest(_ source: ReservationSource, _ connectors: [any ReservationConnector]) -> ReservationProvider? {
        var best: (match: ReservationMatch, provider: ReservationProvider)?
        for connector in connectors {
            let match = connector.recognizes(source)
            if match > (best?.match ?? .no) { best = (match, connector.provider) }
        }
        return best?.provider
    }

    /// The start of what was shared, with any link that came beside the text.
    private static func raw(_ source: ReservationSource) -> String {
        var text = source.text
        for url in source.urls where !text.contains(url.absoluteString) { text += "\n" + url.absoluteString }
        return String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxRaw))
    }

    /// What the share sheet handed over, as one source: the texts once each, and the links.
    static func source(sharedURLs: [URL], texts: [String], now: Date) -> ReservationSource {
        var seen: Set<String> = []
        let once = texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        return ReservationSource(text: once.joined(separator: "\n\n"), urls: sharedURLs, receivedAt: now)
    }

    // MARK: Making the link

    /// The link for what the share sheet handed over, or nil when no connector recognises it.
    /// Recognised but not readable: `lore://reservation?v=1&p=resy&raw=<first 1,500 characters>`.
    public static func link(sharedURLs: [URL], texts: [String], now: Date, calendar: Calendar) -> URL? {
        read(source(sharedURLs: sharedURLs, texts: texts, now: now), calendar: calendar).flatMap(link(for:))
    }

    /// `lore://reservation?v=1&p=resy&k=confirmed&n=Carbone&d=2027-01-14&t=20:00&s=4&…`
    public static func link(for shared: SharedReservation) -> URL? {
        var items: [(String, String)] = [("v", version)]
        switch shared {
        case .unread(let provider, let text):
            if let provider { items.append(("p", provider.rawValue)) }
            items.append(("raw", String(text.prefix(maxRaw))))
        case .parsed(let parsed):
            items += fields(of: parsed)
        }
        var parts = URLComponents()
        parts.scheme = "lore"
        parts.host = host
        parts.percentEncodedQuery = items.map { "\($0.0)=\(encoded($0.1))" }.joined(separator: "&")
        return parts.url
    }

    private static func fields(of parsed: ParsedReservation) -> [(String, String)] {
        var items: [(String, String)] = [("p", parsed.provider.rawValue), ("k", parsed.kind.rawValue)]
        func add(_ key: String, _ value: String?) {
            if let value, !value.isEmpty { items.append((key, value)) }
        }
        if let venue = parsed.venue {
            add("n", venue.name)
            add("a", venue.address)
            add("r", venue.area)
            if let latitude = venue.latitude, let longitude = venue.longitude { add("ll", "\(latitude),\(longitude)") }
            add("g", venue.providerSlug)
            if venue.category != .dinner { add("cat", venue.category.rawValue) }
        }
        if let year = parsed.day?.year, let month = parsed.day?.month, let day = parsed.day?.day {
            add("d", String(format: "%04d-%02d-%02d", year, month, day))
        }
        if let hour = parsed.time?.hour { add("t", String(format: "%02d:%02d", hour, parsed.time?.minute ?? 0)) }
        add("s", parsed.partySize.map(String.init))
        add("c", parsed.confirmation.number)
        add("b", parsed.confirmation.nameOnBooking)
        add("x", parsed.confirmation.experience)
        if parsed.confirmation.isPrepaid { add("pp", "1") }
        add("o", parsed.notes)
        add("u", parsed.confirmation.manageURL?.absoluteString)
        add("q", name(of: parsed.confidence))
        return items
    }

    /// Everything but letters, digits and a few marks is percent-encoded, a plus sign too: `MapsLink`'s
    /// reader takes a bare "+" for a space.
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:,")

    private static func encoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static func name(of confidence: ParsedReservation.Confidence) -> String {
        switch confidence {
        case .guess: return "guess"
        case .likely: return "likely"
        case .exact: return "exact"
        }
    }

    // MARK: Reading the link

    /// What a `lore://reservation` link says, or nil for any other link. Any app can open a `lore://`
    /// link, so nothing in it is trusted: every field is cut to its limit, a party size, a day or a
    /// time that can't be one is left out for the review page to ask about, and a manage link is
    /// dropped unless it is `https` on the site's own hosts.
    public static func parse(_ url: URL) -> SharedReservation? {
        guard url.scheme?.lowercased() == "lore", url.host?.lowercased() == host,
              url.absoluteString.utf8.count <= maxLink else { return nil }
        let items = MapsLink.queryItems(url)
        guard items["v"] == version else { return nil }
        // Lore is not a site to import from: a table asked for through Lore is made by its request.
        let provider = items["p"].flatMap { ReservationProvider(rawValue: $0.lowercased()) }.flatMap { $0 == .lore ? nil : $0 }
        if let raw = items["raw"] {
            return .unread(provider: provider, text: clean(raw, limit: maxRaw, lines: true) ?? "")
        }
        guard let provider else { return nil }

        var venue: ReservationVenue?
        if let name = clean(items["n"], limit: ReservationRules.maxVenueName) {
            let spot = items["ll"].flatMap(MapsLink.coordinatePair)
            venue = ReservationVenue(name: name, address: clean(items["a"], limit: ReservationRules.maxAddress),
                                     area: clean(items["r"], limit: ReservationRules.maxDetail),
                                     latitude: spot?.0, longitude: spot?.1,
                                     providerSlug: items["g"].flatMap(ReservationSiteReader.cleanSlug),
                                     category: items["cat"].flatMap(Category.init(rawValue:)) ?? .dinner)
        }
        let size = items["s"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        var parsed = ParsedReservation(
            provider: provider,
            kind: items["k"].flatMap { ParsedReservation.Kind(rawValue: $0.lowercased()) } ?? .confirmed,
            venue: venue,
            day: items["d"].flatMap(day),
            time: items["t"].flatMap(ReservationSiteReader.linkTime),
            partySize: size.flatMap { ReservationRules.isValidParty($0) ? $0 : nil },
            confirmation: ReservationConfirmation(
                number: clean(items["c"], limit: ReservationRules.maxDetail),
                manageURL: ReservationRules.manageURL(items["u"].flatMap { URL(string: $0) }, for: provider),
                nameOnBooking: clean(items["b"], limit: ReservationRules.maxDetail),
                experience: clean(items["x"], limit: ReservationRules.maxDetail),
                isPrepaid: items["pp"] == "1"),
            notes: ReservationRules.notes(clean(items["o"], limit: ReservationRules.maxNotes, lines: true)))
        // A link that says nothing about a table only opens the page that asks for one.
        guard parsed.missing.count < ParsedReservation.Field.allCases.count else { return .unread(provider: provider, text: "") }
        switch items["q"]?.lowercased() {
        case "guess": parsed.confidence = .guess
        // Sure of everything is only true when everything is there.
        case "exact" where parsed.missing.isEmpty: parsed.confidence = .exact
        default: parsed.confidence = .likely
        }
        return parsed.isEmpty ? nil : .parsed(parsed)
    }

    /// "2027-01-14" and nothing else: a real day in a year near ours.
    private static func day(_ value: String) -> DateComponents? {
        guard ReservationText.matches(#"^\d{4}-\d{2}-\d{2}$"#, in: value) else { return nil }
        return ReservationSiteReader.linkDay(value)
    }

    /// A field as it is shown: no control or invisible characters, spaces made single, trimmed, cut to
    /// `limit`, and nil when nothing is left. One line unless `lines`.
    static func clean(_ text: String?, limit: Int, lines: Bool = false) -> String? {
        guard let text else { return nil }
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars.prefix(limit * 8) {
            if scalar == "\n" || scalar == "\r" { out.append(lines ? "\n" : " "); continue }
            if scalar == "\t" { out.append(" "); continue }
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator: continue
            default: out.append(scalar)
            }
        }
        var cleaned = ReservationText.replace(#"[^\S\n]+"#, in: String(out), with: " ")
        cleaned = ReservationText.replace(#" ?\n ?"#, in: cleaned, with: "\n")
        cleaned = ReservationText.replace(#"\n{3,}"#, in: cleaned, with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : String(cleaned.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: What the share extension opens

    /// What the extension opens. With the flag off it is exactly `MapsLink.saveLink`'s answer, and no
    /// connector is asked anything. With it on, a reservation that can be reviewed comes first (its
    /// mail can hold a Maps directions link), then the Maps answer, then something one of the sites
    /// sent that Lore couldn't read.
    public static func handOff(sharedURLs: [URL], texts: [String], flag: Bool, now: Date, calendar: Calendar) -> URL? {
        let place = MapsLink.saveLink(sharedURLs: sharedURLs, texts: texts)
        guard flag, let shared = read(source(sharedURLs: sharedURLs, texts: texts, now: now), calendar: calendar) else { return place }
        if case .parsed = shared { return link(for: shared) ?? place }
        return place ?? link(for: shared)
    }
}

private extension ParsedReservation {
    /// Nothing at all was read.
    var isEmpty: Bool { missing.count == Field.allCases.count && confirmation == .none && notes == nil }
}
