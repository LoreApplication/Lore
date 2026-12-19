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
// - Words that any bar's walls say ("bar", "menu", "NYC", "open") never match on their own.
// - A name of two or more words has to show up in order, together.
// - A one-word name has to have a line to itself ("DANTE", "Dante NYC"). Inside a longer line it
//   counts for half.

/// What else is known about a stop when its place is guessed. `none` changes nothing.
public struct StopClues: Equatable, Sendable {
    /// The text read in the stop's photos: for each photo, its lines from the top down. Used for
    /// the guess and dropped: never stored, logged or sent anywhere.
    public var photoText: [[String]]

    public static let none = StopClues()

    public init(photoText: [[String]] = []) {
        self.photoText = photoText
    }
}

public enum PlaceText {
    /// Words left out of names and text alike.
    static let fillers: Set<String> = ["the", "a", "an", "at", "and", "of", "by"]

    /// Words that say what a place is, where it is, or what any sign or menu says. They never
    /// match on their own.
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

    /// A name with one of these has to be read whole: "Prince St Pizza" isn't every "Prince St"
    /// street sign.
    static let streetWords: Set<String> = ["st", "street", "ave", "avenue", "rd", "road", "blvd", "boulevard",
                                           "square", "sq", "broadway", "bowery"]

    /// How sure a match is: the name itself, a good part of it, or a one-word name mentioned in a
    /// longer line.
    static let wholeName = 1.0
    static let partOfName = 0.6
    static let mentioned = 0.5
    /// A longer line than this is a paragraph, not a sign: no one-word name is taken from it.
    static let maxMentionWords = 6

    /// A photo's text, split into words once for all the candidates.
    struct Photo {
        /// Each line's words, as read (for names printed with spaces or without: "D A N T E").
        let joinedLines: [String]
        /// Each line's words without fillers.
        let lines: [[String]]
        /// The same, without generic words either.
        let tellingLines: [[String]]

        init(_ text: [String]) {
            let words = text.map(nameWords)
            joinedLines = words.map { $0.joined() }
            lines = words.map { $0.filter { !PlaceText.fillers.contains($0) } }
            tellingLines = lines.map { $0.filter { !PlaceText.generic.contains($0) } }
        }
    }

    /// 0 (the photos don't say it) to 1 (a photo says the name) for a place called `name`.
    static func strength(of name: String, in photos: [Photo]) -> Double {
        let all = nameWords(name)
        let words = all.filter { !fillers.contains($0) }
        let telling = words.filter { !generic.contains($0) }
        // "The Bar", "New York Wine Bar": nothing there tells it apart.
        guard !telling.isEmpty else { return 0 }
        // A short telling word ("House of Yes", "Bar Goto") needs the rest of the name with it.
        let needsWhole = telling.joined().count < 5 || !streetWords.isDisjoint(with: words)
        let needed = needsWhole ? words : telling
        guard needed.joined().count >= 4 else { return 0 }
        return photos.map { strength(needed, whole: all.joined(), in: $0, keepingGeneric: needsWhole) }.max() ?? 0
    }

    private static func strength(_ needed: [String], whole: String, in photo: Photo, keepingGeneric: Bool) -> Double {
        let letters = needed.joined()
        // Read without its spaces, or with one between every letter.
        if letters.count >= 5, photo.joinedLines.contains(where: { $0 == letters || $0 == whole }) { return wholeName }

        let lines = keepingGeneric ? photo.lines : photo.tellingLines
        if needed.count == 1 {
            let word = needed[0]
            if lines.contains(where: { $0.count == 1 && sameWord($0[0], word) }) { return wholeName }
            guard word.count >= 5 else { return 0 }
            return photo.lines.contains { $0.count <= maxMentionWords && $0.contains(word) } ? mentioned : 0
        }
        // A name often runs over two lines of a sign, so lines are read on into each other.
        let text = lines.flatMap { $0 }
        if contains(needed, in: text) { return wholeName }

        // Part of it: something covers the rest of the sign. At least 60% of the name's letters,
        // and one word only when it has a line to itself. Never for a name that has to be whole.
        guard !keepingGeneric else { return 0 }
        for length in stride(from: needed.count - 1, through: 1, by: -1) {
            for start in 0...(needed.count - length) {
                let part = Array(needed[start..<(start + length)])
                guard Double(part.joined().count) >= 0.6 * Double(letters.count) else { continue }
                let found = length > 1
                    ? contains(part, in: text)
                    : part[0].count >= 5 && photo.lines.contains { $0.count == 1 && sameWord($0[0], part[0]) }
                if found { return partOfName }
            }
        }
        return 0
    }

    /// `words` in order, next to each other, somewhere in `text`.
    private static func contains(_ words: [String], in text: [String]) -> Bool {
        guard !words.isEmpty, text.count >= words.count else { return false }
        return (0...(text.count - words.count)).contains { start in
            words.indices.allSatisfy { sameWord(text[start + $0], words[$0]) }
        }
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
