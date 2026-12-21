import Foundation

// One night card for Feed and Explore (Noah, Launch 1.1: "the same card in both places"). This
// is what the card shows, built from a feed post's fields or from an Explore route; the app's
// `SharedNightCard` draws it one way for both. Foundation only, so the words, the chip and the
// cover rule have tests (NightCardContentTests).
//
// The card, top to bottom: the cover (4:3) with its chip, the title, who and when, the route.
// Feed adds its own footer (reactions, the ••• menu) under it; the card itself never changes.

public struct NightCardContent: Equatable {
    /// The chip on the cover (or beside the title on a card with no cover).
    public enum Chip: Equatable {
        case none
        /// The score alone ("8.9"), or the band's words while your own scores are locked.
        case score(text: String, visible: Bool)
        /// A friend's place inside their top 10 with the score: "#4 · 8.9" (`FriendRank`).
        case topTen(position: Int, score: String?)
    }

    /// Whose night it is, for the colour of its label.
    public enum Tone: String, Equatable {
        /// A posted night: a friend's or your own.
        case person
        /// A Pick: a suggestion, never worded as if people went.
        case pick
        /// A crowd route: unnamed, no face.
        case crowd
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
    /// "maya", "Sam", "You". Empty for a Pick or a crowd route.
    public let who: String
    /// "with Jake and Sam". Nil when nobody is named.
    public let with: String?
    /// A Pick's or a crowd route's label, in place of a person.
    public let label: String?
    public let tone: Tone
    /// When it happened, parts joined by " · ": "Dec 19, 2025 · 10h", "Last night". May be empty.
    public let when: String
    /// The stops' names in order, blank ones left out.
    public let stops: [String]
    public let chip: Chip
    public let cover: Cover
    public let photoCount: Int

    public init(title: String, who: String, with: String? = nil, label: String? = nil, tone: Tone = .person,
                when: String = "", stops: [String] = [], chip: Chip = .none, cover: Cover = .none,
                photoCount: Int = 0) {
        self.title = title
        self.who = who
        let trimmedWith = with?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.with = trimmedWith.isEmpty ? nil : trimmedWith
        let trimmedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.label = trimmedLabel.isEmpty ? nil : trimmedLabel
        self.tone = tone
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

    // MARK: Explore

    /// An Explore route's card.
    ///
    /// - A friend's night: their short name, "with …", and when it happened (`exploreCardWhen`:
    ///   never "tonight" or "now"). The score shows only when `scoreVisible`.
    /// - Your own: "You".
    /// - A Pick: its label, no person, no score. A crowd route: its label and the server's
    ///   bucket line, no person, no score.
    public static func explore(route: ExploreRoute, window: ExploreTimeWindow, scoreVisible: Bool,
                               photoCount: Int = 0, now: Date = Date(),
                               calendar: Calendar = .current) -> NightCardContent {
        let cover = self.cover(photoCount: photoCount, firstStopPlaced: !route.stops.isEmpty)
        let names = route.stopNames.isEmpty ? route.stops.map(\.name) : route.stopNames
        switch route.kind {
        case .pick:
            return NightCardContent(title: route.title, who: "", label: ExplorePeekCopy.pickShortLabel, tone: .pick,
                                    stops: names, cover: cover, photoCount: photoCount)
        case .crowd:
            return NightCardContent(title: route.title, who: "", label: ExplorePeekCopy.crowdLabel(window),
                                    tone: .crowd, when: route.note ?? "", stops: names, cover: cover,
                                    photoCount: photoCount)
        case .friend, .mine:
            let chip: Chip
            if scoreVisible, let text = NightScoreText.text(route.score) {
                chip = .score(text: text, visible: true)
            } else {
                chip = .none
            }
            return NightCardContent(title: route.title, who: route.kind == .mine ? "You" : route.ownerShortName,
                                    with: route.withLine.map { "with \($0)" },
                                    when: exploreCardWhen(nightDate: route.nightDate, now: now, calendar: calendar) ?? "",
                                    stops: names, chip: chip, cover: cover, photoCount: photoCount)
        }
    }

    // MARK: VoiceOver

    /// The chip in words: "Their number 4, score 8.9", "Score 8.9", "Loved it". Nil with no chip.
    public var chipSpoken: String? {
        switch chip {
        case .none: return nil
        case .score(let text, let visible): return visible ? "Score \(text)" : text
        case .topTen(let position, let score):
            return FriendRank.feedChipSpoken(position: position, score: score) ?? "Number \(position)"
        }
    }

    /// The whole card as one sentence, for where the card is one button (Explore's rows):
    /// "WV Holiday Bar Crawl, Sam, with Kemi, Last night, Dante then Bar Pisellino, Score 8.9".
    public var spoken: String {
        var parts = [title]
        if let label { parts.append(label.replacingOccurrences(of: " · ", with: ", ")) }
        if !who.isEmpty { parts.append(who) }
        if let with { parts.append(with) }
        if !when.isEmpty { parts.append(when.replacingOccurrences(of: " · ", with: ", ")) }
        if !stops.isEmpty { parts.append(stops.joined(separator: " then ")) }
        if let chipSpoken { parts.append(chipSpoken) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
