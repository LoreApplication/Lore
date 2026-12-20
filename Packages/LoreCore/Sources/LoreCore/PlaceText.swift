import Foundation

// MARK: - Place names in a stop's photos
//
// A sign, an awning, a menu or a coaster often says where a photo was taken. The app reads the
// words in a few of a stop's photos on the phone (PhotoTextReader.swift, Apple's Vision), and this
// file decides whether they name one of the places nearby. `PlaceGuess.rank` then favors that
// place. The words only ever pick between places that were already candidates.
//
// Reading text in photos is noisy and menus are full of ordinary words, so a match has to be
// telling:
// - Words that any bar's walls say ("bar", "menu", "NYC", "open") never match on their own, and
//   neither does what's on every door, menu and receipt ("restroom", "wifi", "cash", "tax").
// - A name of two or more words has to show up in order, together.
// - A one-word name has to have a line to itself ("DANTE", "Dante NYC"). Inside a longer line it
//   counts for half.
// - A map listing's long name ("The Halcyon, a Grand Hotel, New York") is also read by the part
//   before its first comma or dash: that is what the sign says.
// - The name run together in a handle or a web address ("@dantenyc", "viacarota.com") is the name.
// - The first word of a longer name, when it's a long one with a line to itself ("MARLOW" for
//   "Marlow Supper Club"), counts for half: enough to break a tie, never enough to overrule one.

// The words ride along with a stop's other hints in `StopClues` (`DeepvisionSignals.photoText`,
// Deepvision.swift).

public enum PlaceText {
    /// Words left out of names and text alike.
    static let fillers: Set<String> = ["the", "a", "an", "at", "and", "of", "by"]

    /// Words that say what a place is, where it is, or what any sign or menu says. They never
    /// match on their own, and a name made only of them never matches at all.
    static let generic: Set<String> = [
        // What it is.
        "bar", "bars", "cafe", "coffee", "restaurant", "ristorante", "trattoria", "pizzeria", "pizza", "club",
        "nightclub", "lounge", "grill", "grille", "pub", "tavern", "hotel", "kitchen", "house", "room", "rooftop",
        "garden", "brewery", "brewing", "taproom", "bistro", "brasserie", "diner", "deli", "bakery", "eatery",
        "steakhouse", "karaoke", "theater", "theatre", "cinema", "museum", "park", "shop", "market",
        // Where it is.
        "nyc", "ny", "new", "york", "city", "brooklyn", "manhattan", "queens", "usa",
        // What it serves.
        "wine", "wines", "beer", "beers", "cocktail", "cocktails", "spirits", "food", "drink", "drinks", "sushi",
        "ramen", "taco", "tacos", "bbq", "burger", "burgers", "oyster", "oysters", "steak",
        // Signs, menus and receipts. "Employees only" is on a door in every bar.
        "exit", "open", "closed", "menu", "welcome", "entrance", "restroom", "restrooms", "employees", "only",
        "happy", "hour", "please", "thank", "you", "no", "smoking", "total", "tip", "check", "table", "server",
        "co", "company", "inc", "llc",
    ]

    /// More of what's printed in every place: doors, menus, receipts, opening hours, web addresses.
    /// Like `generic` they never match on their own and are left out of a photo's telling words.
    /// Unlike `generic`, a name made of them can still be read whole ("The Rum House").
    static let boilerplate: Set<String> = [
        // Doors and walls.
        "toilet", "toilets", "bathroom", "bathrooms", "ladies", "gents", "push", "pull", "wifi", "password",
        "private", "reserved", "reservations", "staff", "caution", "notice", "hours", "daily", "tonight", "est",
        "since",
        // The notice by every lift and stairwell: "In case of fire use stairs unless otherwise instructed".
        "fire", "stairs", "emergency", "elevator", "elevators", "case", "use", "unless", "otherwise", "instructed",
        "alarm", "extinguisher", "occupancy", "maximum", "persons", "warning", "danger",
        // Menus.
        "appetizers", "starters", "entrees", "mains", "desserts", "sides", "salads", "specials", "special",
        "served", "draft", "bottle", "bottles", "glass", "liquor", "whiskey", "vodka", "tequila", "gin", "rum",
        // Receipts.
        "cash", "credit", "debit", "card", "cards", "visa", "mastercard", "amex", "atm", "subtotal", "tax",
        "receipt", "order", "guest", "guests", "date", "time",
        // Days and times.
        "mon", "tue", "tues", "wed", "thu", "thur", "thurs", "fri", "sat", "sun", "monday", "tuesday", "wednesday",
        "thursday", "friday", "saturday", "sunday", "am", "pm",
        // Web addresses.
        "www", "http", "https", "com", "net", "org",
    ]

    /// A name with one of these has to be read whole: "Prince St Pizza" isn't every "Prince St"
    /// street sign.
    static let streetWords: Set<String> = ["st", "street", "ave", "avenue", "rd", "road", "blvd", "boulevard",
                                           "square", "sq", "broadway", "bowery"]

    /// What a handle puts around a name: "@thedantenyc", "@dantebar". Short and few on purpose:
    /// "ny" or "com" would turn "harmony" and "intercom" into places called Harmo and Inter.
    static let handlePrefixes = ["the"]
    static let handleSuffixes = ["nyc", "bk", "bar", "usa", "official"]

    /// How sure a match is: the name itself, a good part of it, a one-word name mentioned in a
    /// longer line, or the first word of a longer name.
    static let wholeName = 1.0
    static let partOfName = 0.6
    static let mentioned = 0.5
    static let leadWord = 0.5
    /// A longer line than this is a paragraph, not a sign: no one-word name is taken from it.
    static let maxMentionWords = 6
    /// The first word of a longer name counts from this many letters: a short one could be anything.
    static let minLeadLetters = 6
    /// A name run together inside a handle counts from this many letters.
    static let minHandleLetters = 5

    /// Where a listing's own name ends and its description begins:
    /// "The Halcyon, a Grand Hotel, New York", "Joe's Pizza - Greenwich Village".
    static let headBreaks = [",", " - ", " – ", " — ", " | ", ":", "("]

    // MARK: Words

    /// A word any sign, menu, receipt or street corner has: it says nothing about which place this is.
    public static func isBoilerplate(_ word: String) -> Bool {
        let w = nameWords(word).joined()
        // A number, or a time ("5pm", "1030am"): opening hours and prices.
        let afterDigits = String(w.drop(while: \.isNumber))
        return w.isEmpty || fillers.contains(w) || generic.contains(w) || boilerplate.contains(w)
            || streetWords.contains(w) || afterDigits.isEmpty
            || (afterDigits.count < w.count && ["am", "pm"].contains(afterDigits))
    }

    /// The words in `text` (each photo's lines) that could tell a place apart: lowercased, without
    /// accents, each once, in the order read, with the boilerplate left out. Empty when the photos
    /// have no words, or only ordinary ones. A word of one or two letters is left out: no name is
    /// ever matched on so little. So is what a mirror made of the letters, when the words look
    /// mirrored (`looksMirrored`): those aren't words. For a report; matching reads the lines
    /// themselves (`matches`).
    public static func tellingWords(in text: [[String]]) -> [String] {
        let lines = text.flatMap { $0 }
        let mirrored = looksMirrored(lines)
        var seen = Set<String>()
        var out: [String] = []
        for line in lines {
            for word in nameWords(line) where word.count >= minTellingLetters && !isBoilerplate(word)
                && !(mirrored && hasMirrorLetters(word)) && seen.insert(word).inserted {
                out.append(word)
            }
        }
        return out
    }

    /// A telling word has at least this many letters.
    static let minTellingLetters = 3

    /// The alphabet backwards Latin letters get read as (`looksMirrored`).
    private static func isMirrorLetter(_ scalar: Unicode.Scalar) -> Bool {
        (0x0400...0x04FF).contains(scalar.value)
    }

    private static func hasMirrorLetters(_ word: String) -> Bool {
        word.unicodeScalars.contains(where: isMirrorLetter)
    }

    /// Words read off a mirror: a selfie in a lift, a front camera that flips. Latin letters
    /// backwards look like another alphabet's, and that is how Vision reads them ("ЗЯН" is "FIRE"
    /// in a mirror), so a couple of Cyrillic letters among a stop's words are worth one more read
    /// the other way round. Real Cyrillic signs get the extra read too; it only costs the time.
    public static func looksMirrored(_ lines: [String]) -> Bool {
        var found = 0
        for scalar in lines.joined().unicodeScalars where isMirrorLetter(scalar) {
            found += 1
            if found >= mirroredLetters { return true }
        }
        return false
    }

    /// This many letters from the other alphabet and the words look mirrored. One can be a smudge.
    static let mirroredLetters = 2

    /// A photo's text, split into words once for all the candidates.
    struct Photo {
        /// The lines as read.
        let raw: [String]
        /// Each line's words, all of them.
        let all: [[String]]
        /// Each line's words, as read (for names printed with spaces or without: "D A N T E").
        let joinedLines: [String]
        /// Each line's words without fillers.
        let lines: [[String]]
        /// The same, without generic words or boilerplate either.
        let tellingLines: [[String]]

        init(_ text: [String]) {
            raw = text
            all = text.map(nameWords)
            joinedLines = all.map { $0.joined() }
            lines = all.map { $0.filter { !PlaceText.fillers.contains($0) } }
            tellingLines = lines.map { $0.filter { !PlaceText.generic.contains($0) && !PlaceText.boilerplate.contains($0) } }
        }
    }

    // MARK: Matches

    /// How a photo's words name a place.
    public enum MatchKind: String, Codable, Sendable {
        /// The name itself: on a line, or over two.
        case wholeName
        /// The name run together in a handle or a web address.
        case handle
        /// A good part of a long name.
        case partOfName
        /// The first word of a longer name, on a line to itself.
        case leadWord
        /// A one-word name inside a longer line.
        case mentioned
    }

    /// One place the photos' words name, for a report. The scorer only needs `strength`.
    public struct Match: Equatable, Sendable {
        public let name: String
        /// 0 to 1 (`PlaceText.strength`).
        public let strength: Double
        public let kind: MatchKind
        /// The line that says it, as read. Nil when it ran over several.
        public let line: String?
    }

    /// The places among `names` that `text` (each photo's lines) names, surest first, each once.
    public static func matches(names: [String], in text: [[String]]) -> [Match] {
        let photos = text.map(Photo.init)
        var out: [Match] = []
        var seen = Set<String>()
        for name in names where seen.insert(name).inserted {
            guard let hit = best(of: name, in: photos) else { continue }
            out.append(Match(name: name, strength: hit.strength, kind: hit.kind, line: hit.line))
        }
        // Stable: equally sure matches stay in the order given.
        return out.enumerated().sorted { ($0.element.strength, -$0.offset) > ($1.element.strength, -$1.offset) }
            .map(\.element)
    }

    /// 0 (the photos don't say it) to 1 (a photo says the name) for a place called `name`.
    static func strength(of name: String, in photos: [Photo]) -> Double {
        best(of: name, in: photos)?.strength ?? 0
    }

    private struct Hit {
        let strength: Double
        let kind: MatchKind
        let line: String?
    }

    /// The surest way any photo names the place: by its whole name, or by the part of a long
    /// listing name that a sign would say (`head`). A listing with a head only counts in full or
    /// by its head: "GREENWICH VILLAGE" on a street banner is most of the letters of "Joe's Pizza
    /// - Greenwich Village" and says nothing about Joe's.
    private static func best(of name: String, in photos: [Photo]) -> Hit? {
        let head = head(of: name)
        var found: Hit?
        for (spelling, fullOnly) in [(name, head != nil), (head, false)] {
            guard let spelling else { continue }
            for photo in photos {
                guard let hit = hit(for: spelling, in: photo), hit.strength > (found?.strength ?? 0),
                      !fullOnly || hit.strength >= wholeName else { continue }
                found = hit
            }
        }
        return found
    }

    /// The part of a listing's name before its first comma, dash or bracket, when there is one.
    static func head(of name: String) -> String? {
        var cut = name.endIndex
        for mark in headBreaks {
            if let range = name.range(of: mark), range.lowerBound < cut { cut = range.lowerBound }
        }
        guard cut < name.endIndex else { return nil }
        let head = name[..<cut].trimmingCharacters(in: .whitespaces)
        return head.isEmpty ? nil : head
    }

    private static func hit(for name: String, in photo: Photo) -> Hit? {
        let all = nameWords(name)
        let words = all.filter { !fillers.contains($0) }
        let telling = words.filter { !generic.contains($0) && !boilerplate.contains($0) }
        // "The Bar", "New York Wine Bar": nothing there tells it apart.
        guard words.contains(where: { !generic.contains($0) }) else { return nil }
        // A short telling word ("House of Yes", "Bar Goto") needs the rest of the name with it, and
        // so does a name made of what's printed everywhere ("The Rum House").
        let needsWhole = telling.joined().count < 5 || !streetWords.isDisjoint(with: words)
        let needed = needsWhole ? words : telling
        guard needed.joined().count >= 4 else { return nil }
        return hit(needed, whole: all.joined(), in: photo, keepingGeneric: needsWhole)
    }

    private static func hit(_ needed: [String], whole: String, in photo: Photo, keepingGeneric: Bool) -> Hit? {
        let letters = needed.joined()
        // Read without its spaces, or with one between every letter.
        if letters.count >= 5, let i = photo.joinedLines.firstIndex(where: { $0 == letters || $0 == whole }) {
            return Hit(strength: wholeName, kind: .wholeName, line: photo.raw[i])
        }

        let lines = keepingGeneric ? photo.lines : photo.tellingLines
        if needed.count == 1 {
            let word = needed[0]
            if let i = lines.firstIndex(where: { $0.count == 1 && sameWord($0[0], word) }) {
                return Hit(strength: wholeName, kind: .wholeName, line: photo.raw[i])
            }
            if let handle = handle(letters, whole: whole, oneWord: true, in: photo) { return handle }
            guard word.count >= 5,
                  let i = photo.lines.firstIndex(where: { $0.count <= maxMentionWords && $0.contains(word) }) else { return nil }
            return Hit(strength: mentioned, kind: .mentioned, line: photo.raw[i])
        }
        // A name often runs over two lines of a sign, so lines are read on into each other.
        let text = lines.flatMap { $0 }
        if let start = position(of: needed, in: text) {
            return Hit(strength: wholeName, kind: .wholeName, line: line(holding: start, count: needed.count, in: lines, of: photo))
        }
        if let handle = handle(letters, whole: whole, oneWord: false, in: photo) { return handle }

        // Part of it: something covers the rest of the sign. At least 60% of the name's letters,
        // and one word only when it has a line to itself. Never for a name that has to be whole.
        guard !keepingGeneric else { return nil }
        for length in stride(from: needed.count - 1, through: 1, by: -1) {
            for start in 0...(needed.count - length) {
                let part = Array(needed[start..<(start + length)])
                guard Double(part.joined().count) >= 0.6 * Double(letters.count) else { continue }
                if length > 1 {
                    if let at = position(of: part, in: text) {
                        return Hit(strength: partOfName, kind: .partOfName,
                                   line: line(holding: at, count: length, in: lines, of: photo))
                    }
                } else if part[0].count >= 5,
                          let i = photo.lines.firstIndex(where: { $0.count == 1 && sameWord($0[0], part[0]) }) {
                    return Hit(strength: partOfName, kind: .partOfName, line: photo.raw[i])
                }
            }
        }
        // The name's first word, a long one, with a line to itself: "MARLOW" for "Marlow Supper
        // Club". Half a match: it can settle a tie between neighbours, and no more.
        if let lead = needed.first, lead.count >= minLeadLetters,
           let i = lines.firstIndex(where: { $0.count == 1 && sameWord($0[0], lead) }) {
            return Hit(strength: leadWord, kind: .leadWord, line: photo.raw[i])
        }
        return nil
    }

    /// The name run together as one word of a line, alone or with what a handle puts around it:
    /// "viacarota.com", "@dantenyc", "#thedeadrabbit". `oneWord`: the name is one word, which among
    /// other words is only a mention.
    private static func handle(_ letters: String, whole: String, oneWord: Bool, in photo: Photo) -> Hit? {
        guard letters.count >= minHandleLetters else { return nil }
        let spellings = Set([letters, whole])
        for (i, line) in photo.all.enumerated() where line.count <= maxMentionWords {
            for word in line where word.count >= letters.count {
                if spellings.contains(word) {
                    if !oneWord || word != letters || line.count == 1 { return handleHit(photo.raw[i]) }
                    continue
                }
                var cores = [word]
                for prefix in handlePrefixes where word.hasPrefix(prefix) {
                    cores.append(String(word.dropFirst(prefix.count)))
                }
                for core in cores {
                    for suffix in handleSuffixes where core.hasSuffix(suffix) {
                        cores.append(String(core.dropLast(suffix.count)))
                    }
                }
                if cores.dropFirst().contains(where: spellings.contains) { return handleHit(photo.raw[i]) }
            }
        }
        return nil
    }

    private static func handleHit(_ line: String) -> Hit { Hit(strength: wholeName, kind: .handle, line: line) }

    /// Where `words` start in `text`, in order and next to each other. Nil when they aren't there.
    private static func position(of words: [String], in text: [String]) -> Int? {
        guard !words.isEmpty, text.count >= words.count else { return nil }
        return (0...(text.count - words.count)).first { start in
            words.indices.allSatisfy { sameWord(text[start + $0], words[$0]) }
        }
    }

    /// The line as read that holds the `count` words from `start` of the lines run together. Nil
    /// when they run over more than one.
    private static func line(holding start: Int, count: Int, in lines: [[String]], of photo: Photo) -> String? {
        var offset = 0
        for (i, line) in lines.enumerated() {
            if start >= offset, start + count <= offset + line.count { return photo.raw[i] }
            offset += line.count
        }
        return nil
    }

    /// The same word, give or take a misread letter: one in a word of 6 to 9 letters, two in a
    /// longer one, never the first. Short words must match exactly ("Dante" isn't "dance"), and so
    /// must anything with a number in it.
    static func sameWord(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let shorter = min(a.count, b.count)
        guard shorter >= 6, a.first == b.first,
              !a.contains(where: \.isNumber), !b.contains(where: \.isNumber) else { return false }
        let allowed = shorter >= 10 ? 2 : 1
        return abs(a.count - b.count) <= allowed && edits(Array(a), Array(b)) <= allowed
    }

    /// Letters added, dropped or changed to turn one word into the other (Levenshtein).
    private static func edits(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let change = diagonal + (a[i] == b[j] ? 0 : 1)
                diagonal = row[j + 1]
                row[j + 1] = min(change, row[j] + 1, diagonal + 1)
            }
        }
        return row[b.count]
    }
}

// MARK: - A closer read, for a stop the first read left unsure
//
// The first read of a stop's photos is quick: its sharpest two, shrunk (`PhotoSharpness`). That
// misses small lettering: an awning across the room, the name at the top of a menu, a matchbook.
// When the guess is still unsure after it, the same photos are worth one closer read, bigger and
// looking for smaller letters (`DeepvisionTextReader.Depth.closer`). It runs on the device, costs
// nothing, and happens before anything is asked of a server: a sign that settles the stop saves
// the question.

public enum DeepvisionCloserRead {
    /// The most photos or clips of one stop read closer.
    public static let maxPhotos = PhotoSharpness.maxTextPhotos

    /// Whether a stop with this first `verdict` is worth a closer read of its photos.
    /// - Never when Deepvision is sure (locked or confident): nothing to settle.
    /// - Never when the words already read name the pick, or name another place: reading the same
    ///   photos again would say the same.
    /// - Never when the stop may be a moment on a ride: a sign out of a cab window isn't a stop.
    /// - Never without photos.
    /// A stop with no pick at all (`verdict` nil, nothing nearby fit) isn't worth it either: words
    /// only ever choose between candidates.
    public static func isWorthIt(verdict: DeepvisionVerdict?, photoCount: Int) -> Bool {
        guard photoCount > 0, let verdict, verdict.isUnsure, !verdict.transitDoubt else { return false }
        return !verdict.fired.contains(.ocr) && !verdict.conflicts.contains(.ocr)
    }

    /// `first` (what the quick read found) with what the closer read added: each photo's new
    /// lines, without the ones already read. A closer read that found nothing new changes nothing.
    public static func adding(_ closer: [[String]], to first: [[String]]) -> [[String]] {
        var seen = Set(first.flatMap { $0 })
        var out = first
        for photo in closer {
            let fresh = photo.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert($0).inserted }
            if !fresh.isEmpty { out.append(fresh) }
        }
        return out
    }
}
