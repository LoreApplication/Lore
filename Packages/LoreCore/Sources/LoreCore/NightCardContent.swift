import Foundation

// What a night's card in the feed says, from the post's fields: the words, the chip and what leads it.
// Foundation only, so each has tests (NightCardContentTests).

public struct NightCardContent: Equatable {
    /// The chip on the cover (or beside the title on a card with no cover).
    public enum Chip: Equatable {
        case none
        /// The score alone ("8.9"), or the band's words while your own scores are locked.
        case score(text: String, visible: Bool)
        /// A friend's place inside their top 10 with the score: "#4 · 8.9" (`FriendRank`).
        case topTen(position: Int, score: String?)
    }

    /// What leads the card.
    public enum Cover: Equatable {
        /// One of the night's own photos.
        case photo
        /// No photo, but its first stop has a place: a picture of the place.
        case place
        /// Neither: the card starts at its title.
        case none
    }

    public let title: String
    /// "maya", "Sam".
    public let who: String
    /// "with Jake and Sam". Nil when nobody is named.
    public let with: String?
    /// When it happened, parts joined by " · ": "Dec 19, 2025 · 10h", "Last night". May be empty.
    public let when: String
    /// The stops' names in order, blank ones left out.
    public let stops: [String]
    public let chip: Chip
    public let cover: Cover
    public let photoCount: Int

    public init(title: String, who: String, with: String? = nil,
                when: String = "", stops: [String] = [], chip: Chip = .none, cover: Cover = .none,
                photoCount: Int = 0) {
        self.title = title
        self.who = who
        let trimmedWith = with?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.with = trimmedWith.isEmpty ? nil : trimmedWith
        self.when = when
        self.stops = stops.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.chip = chip
        self.cover = cover
        self.photoCount = max(0, photoCount)
    }

    public var hasCover: Bool { cover != .none }

    /// "Dante → Bar Pisellino".
    public var routeLine: String { feedRouteLine(stops) }

    /// What leads a night: its own photo, else a picture of its first place, else nothing.
    public static func cover(photoCount: Int, firstStopPlaced: Bool) -> Cover {
        if photoCount > 0 { return .photo }
        return firstStopPlaced ? .place : .none
    }

    // MARK: Feed

    /// A feed post's card.
    ///
    /// - `person` is the night's typed company ("Jake and Sam"); `dateLine` the feed's own
    ///   ("Dec 19, 2025 · 10h").
    /// - The chip: a friend's night inside their top 10 shows its place with the score (never
    ///   on your own night, `FriendRank`); every other night shows the score alone, or the
    ///   band's words while your scores are locked.
    public static func feed(title: String, who: String, person: String, dateLine: String, stops: [String],
                            score: Double, scoresVisible: Bool, bandLabel: String, rankPosition: Int?,
                            isOwn: Bool, photoCount: Int, firstStopPlaced: Bool) -> NightCardContent {
        let number = NightScoreText.text(score) ?? String(format: "%.1f", 0.0)
        let chipScore: String? = scoresVisible ? number : nil
        let chip: Chip
        if !isOwn, let position = rankPosition, FriendRank.feedChip(position: position, score: chipScore) != nil {
            chip = .topTen(position: position, score: chipScore)
        } else {
            chip = .score(text: scoresVisible ? number : bandLabel, visible: scoresVisible)
        }
        return NightCardContent(title: title, who: who, with: withLine(person), when: dateLine, stops: stops,
                                chip: chip, cover: cover(photoCount: photoCount, firstStopPlaced: firstStopPlaced),
                                photoCount: photoCount)
    }
}
