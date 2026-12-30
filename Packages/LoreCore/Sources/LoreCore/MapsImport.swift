import Foundation

// Maps import (the Dec 19 Growth bits mockup, "Share to Lore"): the places someone saved in Google
// Maps come into Want to try. Everything here runs on the phone: the Takeout download is read in
// memory, never uploaded, and only the spots that match a place go to Want to try. The ones that
// don't wait in Review, on this phone, until the person finds the right place or skips them.
//
// - `GoogleTakeout`: reads the download (the zip, or a Saved Places.json or a list's .csv in it).
// - `MapsImportMatcher`: name and distance rules, dedupe, and what's already in Want to try.
// - `MapsImportCard` and `MapsImportCopy`: when the Want to try card shows, and every line.

/// One saved place from Google Maps.
public struct SavedSpot: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let name: String
    public let address: String?
    public let latitude: Double?
    public let longitude: Double?
    /// The Google Maps link it was saved with.
    public let link: String?
    /// The list it was on ("Want to go"), or nil for starred places.
    public let list: String?

    public init(name: String, address: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                link: String? = nil, list: String? = nil) {
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.link = link
        self.list = list
    }

    /// Stable across imports: Google's place id when the link has one, else the name and spot.
    public var id: String {
        if let gid = MapsLink.googlePlaceId(link) { return "g:\(gid)" }
        let name = MapsImportMatcher.normalizedName(self.name)
        guard let latitude, let longitude else { return "n:\(name)" }
        return "n:\(name)|\(Int((latitude * 1000).rounded()))|\(Int((longitude * 1000).rounded()))"
    }

    var hasCoordinate: Bool { latitude != nil && longitude != nil }
}

/// A place Lore already knows: one of your spots, a Want to try row, a curated recommendation, or
/// an Apple Maps search result.
public struct MapsKnownPlace: Equatable, Sendable {
    public let name: String
    public let latitude: Double?
    public let longitude: Double?
    public let address: String?

    public init(name: String, latitude: Double? = nil, longitude: Double? = nil, address: String? = nil) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.address = address
    }
}

public enum MapsImportError: Error, Equatable {
    /// The file opened, but there were no saved places in it.
    case nothingFound
    /// Not a zip, JSON or CSV this can read.
    case unreadable
}

// MARK: - Reading the Takeout download

public enum GoogleTakeout {
    public static let takeoutURL = URL(string: "https://takeout.google.com/")!

    /// The saved places in a download: the Takeout zip, or one file from it (`fileName` decides
    /// which, by its extension, and the bytes are checked too). Deduplicated, in file order.
    public static func spots(fromFile data: Data, named fileName: String) throws -> [SavedSpot] {
        let lower = fileName.lowercased()
        let found: [SavedSpot]
        if lower.hasSuffix(".zip") || data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            found = try spots(fromZip: data)
        } else if lower.hasSuffix(".json") {
            found = spotsFromSavedPlacesJSON(data)
        } else if lower.hasSuffix(".csv") {
            found = spotsFromCSV(text(data), list: listName(fileName))
        } else {
            throw MapsImportError.unreadable
        }
        let spots = MapsImportMatcher.dedupe(found)
        if spots.isEmpty { throw MapsImportError.nothingFound }
        return spots
    }

    /// Every saved place in a Takeout zip: Saved Places.json (starred places) and each list's CSV
    /// under Saved/. Labeled places (home, work) and reviews are left alone.
    public static func spots(fromZip data: Data) throws -> [SavedSpot] {
        let archive: ZipArchive
        do { archive = try ZipArchive(data: data) } catch { throw MapsImportError.unreadable }
        var spots: [SavedSpot] = []
        for entry in archive.entries where !entry.isDirectory {
            switch kind(of: entry.path) {
            case .savedPlacesJSON:
                guard let bytes = try? archive.contents(of: entry) else { continue }
                spots += spotsFromSavedPlacesJSON(bytes)
            case .listCSV:
                guard let bytes = try? archive.contents(of: entry) else { continue }
                spots += spotsFromCSV(text(bytes), list: listName(entry.fileName))
            case .other:
                continue
            }
        }
        return spots
    }

    enum EntryKind { case savedPlacesJSON, listCSV, other }

    /// Which Takeout files hold saves. Takeout names the "Saved" folder in the account's language,
    /// so any CSV counts (a CSV without Google's Title and URL columns gives nothing anyway).
    static func kind(of path: String) -> EntryKind {
        let lower = path.lowercased()
        let file = lower.split(separator: "/").last.map(String.init) ?? lower
        if file.hasSuffix(".json"), file.contains("saved places") { return .savedPlacesJSON }
        if file.hasSuffix(".csv"), !file.hasPrefix("._"), !lower.contains("__macosx") { return .listCSV }
        return .other
    }

    /// "Want to go.csv" → "Want to go".
    static func listName(_ fileName: String) -> String? {
        let base = (fileName as NSString).lastPathComponent
        let name = (base as NSString).deletingPathExtension.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    private static func text(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    // MARK: Saved Places.json

    /// Google's GeoJSON, in either shape it has used:
    /// - older: `properties.Title`, `properties.Location["Business Name"|Address|"Geo Coordinates"]`,
    ///   `properties["Google Maps URL"]`
    /// - newer: `properties.location.name|address`, `properties.google_maps_url`
    /// `geometry.coordinates` is [longitude, latitude]; [0, 0] means none.
    public static func spotsFromSavedPlacesJSON(_ data: Data) -> [SavedSpot] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = root["features"] as? [[String: Any]] else { return [] }
        return features.compactMap(spot(fromFeature:))
    }

    private static func spot(fromFeature feature: [String: Any]) -> SavedSpot? {
        let props = feature["properties"] as? [String: Any] ?? [:]
        let oldLocation = props["Location"] as? [String: Any] ?? [:]
        let newLocation = props["location"] as? [String: Any] ?? [:]
        let link = string(props["google_maps_url"]) ?? string(props["Google Maps URL"])
        let address = string(newLocation["address"]) ?? string(oldLocation["Address"])
        let fromLink = link.flatMap(URL.init(string:)).flatMap(MapsLink.parse)

        var latitude: Double? = nil
        var longitude: Double? = nil
        if let coordinates = (feature["geometry"] as? [String: Any])?["coordinates"] as? [Any], coordinates.count >= 2,
           let lng = number(coordinates[0]), let lat = number(coordinates[1]), MapsLink.isPlausible(lat, lng) {
            latitude = lat; longitude = lng
        } else if let geo = oldLocation["Geo Coordinates"] as? [String: Any],
                  let lat = number(geo["Latitude"]), let lng = number(geo["Longitude"]), MapsLink.isPlausible(lat, lng) {
            latitude = lat; longitude = lng
        } else if let lat = fromLink?.latitude, let lng = fromLink?.longitude {
            latitude = lat; longitude = lng
        }

        // A dropped pin has no name: its address stands in, and failing that, the link's name.
        let name = string(newLocation["name"]) ?? string(oldLocation["Business Name"]) ?? string(props["Title"])
            ?? fromLink?.name ?? address
        guard let name else { return nil }
        return SavedSpot(name: name, address: address == name ? nil : address,
                         latitude: latitude, longitude: longitude, link: link, list: nil)
    }

    private static func string(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    // MARK: Saved/<list>.csv

    /// A list's CSV: a header row with Title, Note, URL (and in newer exports Tags, Comment).
    /// Rows with neither a title nor a readable link are skipped (Google adds a blank one).
    public static func spotsFromCSV(_ text: String, list: String?) -> [SavedSpot] {
        let rows = csvRows(text)
        guard let header = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }),
              let titleColumn = header.firstIndex(of: "title"), let urlColumn = header.firstIndex(of: "url")
        else { return [] }
        return rows.dropFirst().compactMap { row in
            func cell(_ i: Int) -> String? {
                guard i < row.count else { return nil }
                let t = row[i].trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            let link = cell(urlColumn)
            let fromLink = link.flatMap(URL.init(string:)).flatMap(MapsLink.parse)
            guard let name = cell(titleColumn) ?? fromLink?.name else { return nil }
            return SavedSpot(name: name, address: fromLink?.address,
                             latitude: fromLink?.latitude, longitude: fromLink?.longitude,
                             link: link, list: list)
        }
    }

    /// RFC 4180 CSV: quoted fields with "" for a quote, commas and line breaks inside quotes,
    /// CRLF or LF, and a leading byte-order mark. Blank lines are dropped.
    public static func csvRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text.unicodeScalars)
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        func endRow() {
            row.append(field)
            field = ""
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
        }
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.unicodeScalars.append("\""); i += 1 }
                    else { inQuotes = false }
                } else {
                    field.unicodeScalars.append(c)
                }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": row.append(field); field = ""
                case "\r":
                    if i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
                    endRow()
                case "\n": endRow()
                default: field.unicodeScalars.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }
}

// MARK: - Matching and dedupe

public enum MapsImportMatcher {
    /// A saved spot and a known place with coordinates match within this distance.
    public static let nearMeters: Double = 250
    /// Two saves of the same place (one with a spot, one without) are the same within this.
    public static let sameSpotMeters: Double = 150

    /// Case, accents, punctuation and a leading "The" ignored; "&" read as "and".
    /// "The Ten Bells" and "ten bells" agree, and so do "Joe's Pizza" and "Joes Pizza".
    public static func normalizedName(_ name: String) -> String {
        var s = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        s = s.replacingOccurrences(of: "&", with: " and ")
        s = s.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
        let words = s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        var parts = String(words).split(separator: " ").map(String.init)
        if parts.count > 1, parts.first == "the" { parts.removeFirst() }
        return parts.joined(separator: " ")
    }

    /// The same name, or one name's words starting the other's ("Dante" and "Dante NYC"), as long
    /// as the shorter one isn't a bare word like "Bar".
    public static func namesAgree(_ a: String, _ b: String) -> Bool {
        let x = normalizedName(a), y = normalizedName(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        let (short, long) = x.count <= y.count ? (x, y) : (y, x)
        guard short.count >= 4 else { return false }
        let shortWords = short.split(separator: " "), longWords = long.split(separator: " ")
        return longWords.starts(with: shortWords)
    }

    /// The known place `spot` is, or nil. With a spot on both sides: within `nearMeters` and the
    /// names agree. Otherwise only the very same name counts, since two places can share a name.
    /// The same name wins over a near one; then the nearest. A spot with no place of its own matches
    /// nothing when the name is in several places: which branch was saved can't be told.
    public static func bestMatch(for spot: SavedSpot, among candidates: [MapsKnownPlace]) -> MapsKnownPlace? {
        let target = normalizedName(spot.name)
        let scored: [(place: MapsKnownPlace, exact: Bool, meters: Double)] = candidates.compactMap { place in
            let exact = normalizedName(place.name) == target
            if let d = distance(spot, place) {
                guard d <= nearMeters, exact || namesAgree(spot.name, place.name) else { return nil }
                return (place, exact, d)
            }
            return exact ? (place, true, .greatestFiniteMagnitude) : nil
        }
        if spot.latitude == nil || spot.longitude == nil {
            let placed = scored.map(\.place).filter { $0.latitude != nil && $0.longitude != nil }
            if let first = placed.first, let lat = first.latitude, let lng = first.longitude {
                let apart = placed.contains { meters(lat, lng, $0.latitude ?? lat, $0.longitude ?? lng) > nearMeters }
                return apart ? nil : first
            }
        }
        return scored.min { a, b in
            if a.exact != b.exact { return a.exact }
            return a.meters < b.meters
        }?.place
    }

    /// Already in Want to try: an open row with the same name (the server's own duplicate rule),
    /// or one close by whose name agrees.
    public static func isAlreadySaved(_ spot: SavedSpot, in wantToTry: [MapsKnownPlace]) -> Bool {
        isAlreadySaved(spot, in: wantToTry, names: wantToTry.map { normalizedName($0.name) })
    }

    /// `names` are `wantToTry`'s normalized names, worked out once for a whole import.
    private static func isAlreadySaved(_ spot: SavedSpot, in wantToTry: [MapsKnownPlace], names: [String]) -> Bool {
        let target = normalizedName(spot.name)
        return zip(wantToTry, names).contains { row, name in
            if name == target { return true }
            if let d = distance(spot, row) { return d <= sameSpotMeters && namesAgree(spot.name, row.name) }
            return false
        }
    }

    /// One entry per place: the same Google place id, or the same name with spots close together
    /// (or a spot missing on one side). The entry kept is the first, filled in from the later one.
    ///
    /// Each spot's id and name are read once. Reading them again for every pair parsed each link
    /// hundreds of times over, which froze the screen on a long list.
    public static func dedupe(_ spots: [SavedSpot]) -> [SavedSpot] {
        var out: [SavedSpot] = []
        var keys: [SpotKey] = []
        for spot in spots {
            let key = SpotKey(spot)
            if let i = out.indices.first(where: { isSamePlace(out[$0], keys[$0], spot, key) }) {
                out[i] = merged(out[i], spot)
                keys[i] = SpotKey(out[i])
            } else {
                out.append(spot)
                keys.append(key)
            }
        }
        return out
    }

    /// What tells two saves apart: Google's place id, when the link has one, and the name.
    private struct SpotKey {
        let placeId: String?
        let name: String

        init(_ spot: SavedSpot) {
            placeId = MapsLink.googlePlaceId(spot.link)
            name = normalizedName(spot.name)
        }
    }

    private static func isSamePlace(_ a: SavedSpot, _ x: SpotKey, _ b: SavedSpot, _ y: SpotKey) -> Bool {
        if let p = x.placeId, let q = y.placeId { return p == q }
        guard x.name == y.name else { return false }
        guard let la = a.latitude, let ga = a.longitude, let lb = b.latitude, let gb = b.longitude else { return true }
        return meters(la, ga, lb, gb) <= sameSpotMeters
    }

    private static func merged(_ a: SavedSpot, _ b: SavedSpot) -> SavedSpot {
        SavedSpot(name: a.name, address: a.address ?? b.address,
                  latitude: a.hasCoordinate ? a.latitude : b.latitude,
                  longitude: a.hasCoordinate ? a.longitude : b.longitude,
                  link: a.link ?? b.link, list: a.list ?? b.list)
    }

    /// What an import does with a download: the spots to match, after dropping repeats in the
    /// file and anything already in Want to try (`alreadySaved`, counted nowhere).
    public static func plan(_ spots: [SavedSpot], wantToTry: [MapsKnownPlace]) -> (toMatch: [SavedSpot], alreadySaved: [SavedSpot]) {
        var toMatch: [SavedSpot] = []
        var already: [SavedSpot] = []
        let names = wantToTry.map { normalizedName($0.name) }
        for spot in dedupe(spots) {
            if isAlreadySaved(spot, in: wantToTry, names: names) { already.append(spot) } else { toMatch.append(spot) }
        }
        return (toMatch, already)
    }

    /// The middle of the places you've been: where to look for a saved spot that has no place of its
    /// own. Nil with none.
    public static func middle(of places: [(latitude: Double, longitude: Double)]) -> (latitude: Double, longitude: Double)? {
        guard !places.isEmpty else { return nil }
        let lat = places.map(\.latitude).sorted(), lng = places.map(\.longitude).sorted()
        return (lat[lat.count / 2], lng[lng.count / 2])
    }

    static func distance(_ spot: SavedSpot, _ place: MapsKnownPlace) -> Double? {
        guard let a = spot.latitude, let b = spot.longitude, let c = place.latitude, let d = place.longitude else { return nil }
        return meters(a, b, c, d)
    }

    /// Great-circle distance in meters.
    public static func meters(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
        let r = 6_371_000.0
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = (lat2 - lat1) * .pi / 180, dl = (lng2 - lng1) * .pi / 180
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    /// The words to look a spot up by in Apple Maps: the name, then the address's first part.
    public static func searchQuery(for spot: SavedSpot) -> String {
        guard let street = spot.address?.split(separator: ",").first.map({ $0.trimmingCharacters(in: .whitespaces) }),
              !street.isEmpty, normalizedName(street) != normalizedName(spot.name) else { return spot.name }
        return "\(spot.name), \(street)"
    }
}

// MARK: - The Want to try card

public enum MapsImportCard {
    /// "Bring your saved spots" shows until it's closed or an import has finished.
    public static func shows(dismissed: Bool, importDone: Bool) -> Bool { !dismissed && !importDone }
}

// MARK: - Copy

public enum MapsImportCopy {
    // The Want to try card.
    public static let cardTitle = "Bring your saved spots"
    public static let cardText = "Move your Google Maps saves into Want to try. It only takes a few minutes."
    public static let cardAction = "Import from Google Maps"
    public static let cardAppleLine = "On Apple Maps? Share any place and pick Lore."

    // The import sheet.
    public static let sheetTitle = "Bring your Google Maps saves"
    public struct Step: Equatable, Sendable {
        public let number: Int
        public let title: String
        public let detail: String
    }
    public static let steps: [Step] = [
        Step(number: 1, title: "Open Google Takeout",
             detail: "Tap Deselect all, then tick Saved and Maps (your places)."),
        Step(number: 2, title: "Export once",
             detail: "Google emails you a link, often within minutes."),
        Step(number: 3, title: "Choose the download here",
             detail: "Pick the zip from Files. We match each spot and add it to Want to try."),
    ]
    public static let appleNote = "Apple Maps has no export. Share any place from Apple Maps and pick Lore."
    public static let pasteHint = "Or copy a place's link from Apple Maps or Google Maps and paste it here."
    public static let pasteAction = "Paste a Maps link"
    public static let pasteNotALink = "That isn't a Maps link. Copy the place's link in Maps and try again."
    public static let openTakeout = "Open Google Takeout"
    public static let chooseDownload = "Choose the download"
    /// The row on Lists.
    public static let linkTitle = "Import from Maps"
    public static let linkLine = "Bring your saved places"

    // Matching and the result.
    public static let matching = "Matching your spots"
    public static func progress(done: Int, total: Int) -> String { "\(done) of \(total)" }

    public static func resultTitle(added: Int) -> String {
        added == 1 ? "1 spot added" : "\(added) spots added"
    }

    /// "They're in Want to try. 3 had no match, so they're waiting in Review."
    public static func resultDetail(added: Int, unmatched: Int) -> String {
        var parts: [String] = []
        if added > 0 { parts.append(added == 1 ? "It's in Want to try." : "They're in Want to try.") }
        if unmatched == 1 {
            parts.append("1 had no match, so it's waiting in Review.")
        } else if unmatched > 1 {
            parts.append("\(unmatched) had no match, so they're waiting in Review.")
        }
        if parts.isEmpty { parts.append("Everything in it is already in Want to try.") }
        return parts.joined(separator: " ")
    }

    /// Ends a running import. What was matched stays; the rest waits in Review.
    public static let stop = "Stop"
    public static let stopping = "Stopping…"
    /// Under the progress while it runs.
    public static let matchingNote = "A long list takes a while. You can stop any time: what's left waits in Review."

    /// After Stop: "They're in Want to try. The other 40 are waiting in Review."
    public static func stoppedDetail(added: Int, waiting: Int) -> String {
        guard waiting > 0 else { return resultDetail(added: added, unmatched: 0) }
        if added == 0 {
            return waiting == 1 ? "Your spot is waiting in Review." : "Your \(waiting) spots are waiting in Review."
        }
        return (added == 1 ? "It's in Want to try. " : "They're in Want to try. ")
            + (waiting == 1 ? "The other one is waiting in Review." : "The other \(waiting) are waiting in Review.")
    }

    public static func reviewAction(_ unmatched: Int) -> String { "Review \(unmatched)" }
    public static let done = "Done"

    public static func readError(_ error: MapsImportError) -> String {
        switch error {
        case .nothingFound: return "Couldn't find saved places in that file. Choose the Takeout zip."
        case .unreadable: return "Couldn't read that file. Choose the zip Google sent."
        }
    }

    // Review.
    public static let reviewTitle = "Review"
    public static let reviewIntro = "We couldn't match these. Find the right place, or skip it."
    public static let findAction = "Find it"
    public static let skipAction = "Skip"
    public static let reviewEmpty = "All caught up. Your spots are in Want to try."
    /// The quiet row on Want to try while some wait.
    public static func reviewRow(_ waiting: Int) -> String {
        waiting == 1 ? "1 saved spot to review" : "\(waiting) saved spots to review"
    }

    // One shared place.
    public static let saveTitle = "Save to Want to try"
    public static let saveAction = "Save"
    public static let saveNameLabel = "Place"
    public static let saveFindingName = "Finding the place…"
    public static func saved(_ name: String) -> String { "\(name) is in Want to try." }
    public static func alreadySaved(_ name: String) -> String { "\(name) is already in Want to try." }
}
