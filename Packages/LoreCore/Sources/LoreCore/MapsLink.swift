import Foundation

// A place shared from Apple Maps or Google Maps, read from its link (Maps import, part b).
//
// A place comes in one of these ways:
// - the share extension (LoreShare): Share in Maps, pick Lore, which opens a lore://save link
//   built by `MapsLink.saveLink(sharedURLs:texts:)`
// - a lore:// link: `lore://save?url=<the maps link>` or `lore://save?name=Dante&ll=40.73,-74.00`
// - a Maps link pasted into the import sheet ("Paste a Maps link").
// Either opens "Save to Want to try" with the place's name. Short links (maps.app.goo.gl) carry no
// name; the app follows the redirect to the full link and reads that (`needsResolving`).

/// What a Maps link says about a place. Any part can be missing.
public struct SharedMapsPlace: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable { case apple, google }

    public var name: String?
    public var address: String?
    public var latitude: Double?
    public var longitude: Double?
    public var source: Source
    /// A short link with nothing readable in it: follow its redirect, then `MapsLink.parse` again.
    public var needsResolving: Bool
    /// The link it came from, when there was one.
    public var link: String?

    public init(name: String? = nil, address: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                source: Source, needsResolving: Bool = false, link: String? = nil) {
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.source = source
        self.needsResolving = needsResolving
        self.link = link
    }

    /// The name to show on "Save to Want to try": the place's name, else its address.
    public var displayName: String? {
        for candidate in [name, address] {
            if let text = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        }
        return nil
    }
}

public enum MapsLink {
    /// `lore://save`, the in-app way to bring one place in.
    public static let saveHost = "save"

    // MARK: Reading a link

    /// The place in an Apple Maps or Google Maps link, or nil for any other link.
    public static func parse(_ url: URL) -> SharedMapsPlace? {
        guard let host = url.host?.lowercased() else {
            // maps://?q=… (Apple Maps' own scheme) has no host.
            if url.scheme?.lowercased() == "maps" { return parseApple(url) }
            return nil
        }
        if isShortLink(url) {
            return SharedMapsPlace(source: host.contains("apple") ? .apple : .google,
                                   needsResolving: true, link: url.absoluteString)
        }
        if host == "maps.apple.com" || host == "maps.apple" || url.scheme?.lowercased() == "maps" {
            return parseApple(url)
        }
        if isGoogleMapsHost(host, path: url.path) { return parseGoogle(url) }
        return nil
    }

    /// A short link with no place in it: maps.app.goo.gl, goo.gl/maps, or Apple's maps.apple/p.
    public static func isShortLink(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if host == "maps.app.goo.gl" { return true }
        if host == "goo.gl" || host == "www.goo.gl" { return url.path.lowercased().hasPrefix("/maps") }
        if host == "maps.apple" || host == "maps.apple.com" {
            return url.path.lowercased().hasPrefix("/p/")
        }
        return false
    }

    /// The first Maps link in pasted text, with the first plain line as the name when the link has
    /// none (Google's share text is "Dante\n79 MacDougal St…\nhttps://maps.app.goo.gl/…").
    public static func find(inText text: String) -> SharedMapsPlace? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var urls = webLinks(in: text)
        // A bare lore:// or maps:// link isn't something the detector finds.
        if let whole = URL(string: trimmed), whole.scheme != nil { urls.insert(whole, at: 0) }
        guard let place = urls.lazy.compactMap({ parse($0) ?? parseLoreSave($0) }).first else { return nil }
        guard place.name == nil else { return place }
        var named = place
        named.name = firstPlainLine(text)
        return named
    }

    /// The first line of shared text that isn't a link.
    private static func firstPlainLine(_ text: String) -> String? {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.lowercased().contains("http") && !$0.contains("://") && !isBareMapsLink($0) }
    }

    /// "maps.app.goo.gl/AbC": a Maps link typed without its https, which is no place's name.
    private static func isBareMapsLink(_ line: String) -> Bool {
        !line.contains(" ") && webLinks(in: line).contains { parse($0) != nil }
    }

    /// An incoming link that brings a place: `lore://save…`, or a Maps link handed straight over.
    public static func incoming(_ url: URL) -> SharedMapsPlace? {
        if url.scheme?.lowercased() == "lore" { return parseLoreSave(url) }
        return parse(url)
    }

    /// `lore://save?url=…` (a Maps link, read as `parse` would) or
    /// `lore://save?name=…&address=…&ll=lat,lng`. Nil when it's not a save link or says nothing.
    public static func parseLoreSave(_ url: URL) -> SharedMapsPlace? {
        guard url.scheme?.lowercased() == "lore", url.host?.lowercased() == saveHost else { return nil }
        let items = queryItems(url)
        // The link exactly as it was sent: a "+" in it is part of the link, not a form-encoded space.
        let sent = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name.lowercased() == "url" }?.value
        if let link = sent, let inner = URL(string: link), var place = parse(inner) {
            if place.name == nil, let name = clean(items["name"]) { place.name = name }
            return place
        }
        let coordinate = items["ll"].flatMap(coordinatePair)
        let place = SharedMapsPlace(name: clean(items["name"]), address: clean(items["address"]),
                                    latitude: coordinate?.0, longitude: coordinate?.1,
                                    source: items["source"] == "google" ? .google : .apple)
        return place.displayName == nil ? nil : place
    }

    /// The lore:// link that brings `mapsURL` into Lore. `name` is used when the link has none.
    public static func saveLink(for mapsURL: URL, name: String? = nil) -> URL? {
        var parts = URLComponents()
        parts.scheme = "lore"
        parts.host = saveHost
        var items = [URLQueryItem(name: "url", value: mapsURL.absoluteString)]
        if let name = clean(name) { items.append(URLQueryItem(name: "name", value: name)) }
        parts.queryItems = items
        // URLComponents leaves "+" as it is, and `queryItems` reads a bare "+" as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    /// The lore:// link for what the share sheet handed over (LoreShare): the first Maps link among
    /// the shared URLs, else one inside the shared text. One that says which place it is comes
    /// before a short link or a bare map spot. Google's share text starts with the place's
    /// name, which is sent along for links that carry none. Nil when nothing is a Maps link.
    public static func saveLink(sharedURLs: [URL], texts: [String]) -> URL? {
        let inText = texts.flatMap { text -> [URL] in
            let whole = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
            return (whole?.scheme?.lowercased() == "maps" ? [whole!] : []) + webLinks(in: text)
        }
        let found = (sharedURLs + inText).compactMap { url in parse(url).map { (url: url, place: $0) } }
        guard let best = found.first(where: { $0.place.displayName != nil }) ?? found.first else { return nil }
        let name = best.place.name == nil ? texts.lazy.compactMap(firstPlainLine).first : nil
        return saveLink(for: best.url, name: name)
    }

    // MARK: Apple Maps

    private static func parseApple(_ url: URL) -> SharedMapsPlace? {
        let items = queryItems(url)
        let coordinate = ["ll", "coordinate", "sll", "center"].lazy.compactMap { items[$0].flatMap(coordinatePair) }.first
        var name = clean(items["name"])
        var address = clean(items["address"])
        if let q = clean(items["q"]) {
            if coordinatePair(q) == nil {
                if name == nil {
                    // "Dante, 79 MacDougal St": the name, then the address.
                    let split = splitNameAndAddress(q)
                    name = split.name
                    if address == nil { address = split.address }
                }
            }
        }
        if let a = address { address = a.replacingOccurrences(of: "\n", with: ", ") }
        let fallbackCoordinate = clean(items["q"]).flatMap(coordinatePair)
        let place = SharedMapsPlace(name: name, address: address,
                                    latitude: (coordinate ?? fallbackCoordinate)?.0,
                                    longitude: (coordinate ?? fallbackCoordinate)?.1,
                                    source: .apple, link: url.absoluteString)
        return place.displayName == nil && place.latitude == nil ? nil : place
    }

    // MARK: Google Maps

    static func isGoogleMapsHost(_ host: String, path: String) -> Bool {
        // google.com, www.google.com, google.co.uk, maps.google.de…
        let parts = host.split(separator: ".").map(String.init)
        guard let i = parts.firstIndex(of: "google"), i + 1 < parts.count else { return false }
        if parts.first == "maps" { return true }
        let p = path.lowercased()
        return p == "/maps" || p.hasPrefix("/maps/")
    }

    private static func parseGoogle(_ url: URL) -> SharedMapsPlace? {
        let items = queryItems(url)
        // Split before decoding, so "%2F" stays inside a name and "%2B" (a plus) is told apart from
        // "+" (a space).
        let encoded = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? url.path)
            .split(separator: "/").map(String.init)
        let components = encoded.map { $0.removingPercentEncoding ?? $0 }
        var name: String? = nil
        var address: String? = nil

        // /maps/place/<name>/@lat,lng,17z/data=… and /maps/search/<query>/…
        if let i = components.firstIndex(where: { $0 == "place" || $0 == "search" }), i + 1 < components.count {
            let spaced = encoded[i + 1].replacingOccurrences(of: "+", with: " ")
            let raw = spaced.removingPercentEncoding ?? spaced
            if !raw.hasPrefix("@"), !raw.hasPrefix("data="), coordinatePair(raw) == nil {
                let split = splitNameAndAddress(raw)
                name = split.name
                address = split.address
            }
        }
        // ?api=1&query=… or ?q=…
        if name == nil, let q = clean(items["query"] ?? items["q"]), coordinatePair(q) == nil {
            let split = splitNameAndAddress(q)
            name = split.name
            address = split.address
        }

        let coordinate = googleCoordinate(url: url, components: components, items: items)
        let place = SharedMapsPlace(name: name, address: address, latitude: coordinate?.0, longitude: coordinate?.1,
                                    source: .google, link: url.absoluteString)
        return place.displayName == nil && place.latitude == nil && items["cid"] == nil ? nil : place
    }

    /// The place's own spot (data's `!3d…!4d…`) first, then the map's centre (`@lat,lng`), then ll or q.
    private static func googleCoordinate(url: URL, components: [String],
                                         items: [String: String]) -> (Double, Double)? {
        let text = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        if let lat = firstNumber(after: "!3d", in: text), let lng = firstNumber(after: "!4d", in: text),
           isPlausible(lat, lng) {
            return (lat, lng)
        }
        if let at = components.first(where: { $0.hasPrefix("@") }),
           let pair = coordinatePair(String(at.dropFirst())) {
            return pair
        }
        for key in ["ll", "center", "q", "query"] {
            if let pair = items[key].flatMap(coordinatePair) { return pair }
        }
        return nil
    }

    /// Google's place id inside a link: the `cid` (decimal), or the second half of the feature id
    /// `!1s0x…:0x…` (hex), as a decimal string. The same place gives the same id either way, which
    /// is how a CSV row and a Saved Places entry for one place are told to be the same.
    public static func googlePlaceId(_ link: String?) -> String? {
        guard let link else { return nil }
        if let url = URL(string: link), let cid = queryItems(url)["cid"],
           let value = UInt64(cid.trimmingCharacters(in: .whitespaces)) {
            return String(value)
        }
        let text = link.removingPercentEncoding ?? link
        guard let range = text.range(of: #"0x[0-9a-fA-F]+:0x([0-9a-fA-F]+)"#, options: .regularExpression)
        else { return nil }
        let match = String(text[range])
        guard let hex = match.split(separator: ":").last?.dropFirst(2), let value = UInt64(hex, radix: 16)
        else { return nil }
        return String(value)
    }

    // MARK: Pieces

    static func queryItems(_ url: URL) -> [String: String] {
        // Percent-encoded items, so a literal "+" (a space) is told apart from "%2B" (a plus).
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems
        else { return [:] }
        var out: [String: String] = [:]
        for item in items {
            let key = (item.name.removingPercentEncoding ?? item.name).lowercased()
            // The first of a repeated name counts.
            guard let value = item.value, out[key] == nil else { continue }
            let spaced = value.replacingOccurrences(of: "+", with: " ")
            out[key] = spaced.removingPercentEncoding ?? spaced
        }
        return out
    }

    /// "40.7336,-74.0027" (spaces allowed) as a plausible coordinate.
    static func coordinatePair(_ text: String) -> (Double, Double)? {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, let lat = Double(parts[0]), let lng = Double(parts[1]), isPlausible(lat, lng)
        else { return nil }
        // "@40.7,-74.0,17z" has a zoom after; anything else after two numbers isn't a coordinate.
        if parts.count > 2, !parts[2].hasSuffix("z"), !parts[2].hasSuffix("m"), Double(parts[2]) == nil { return nil }
        return (lat, lng)
    }

    static func isPlausible(_ lat: Double, _ lng: Double) -> Bool {
        abs(lat) <= 90 && abs(lng) <= 180 && !(lat == 0 && lng == 0)
    }

    private static func firstNumber(after marker: String, in text: String) -> Double? {
        guard let range = text.range(of: marker) else { return nil }
        let rest = text[range.upperBound...]
        let number = rest.prefix { $0.isNumber || $0 == "." || $0 == "-" }
        return Double(number)
    }

    /// "Dante, 79 MacDougal St, New York" → ("Dante", "79 MacDougal St, New York"). A string that
    /// starts with a house number is all address.
    static func splitNameAndAddress(_ text: String) -> (name: String?, address: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil) }
        if trimmed.first?.isNumber == true { return (nil, trimmed) }
        guard let comma = trimmed.firstIndex(of: ",") else { return (trimmed, nil) }
        let name = trimmed[..<comma].trimmingCharacters(in: .whitespaces)
        let rest = trimmed[trimmed.index(after: comma)...].trimmingCharacters(in: .whitespaces)
        return (name.isEmpty ? nil : name, rest.isEmpty ? nil : rest)
    }

    private static func clean(_ text: String?) -> String? {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private static func webLinks(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, options: [], range: range).compactMap { $0.url }
    }
}
