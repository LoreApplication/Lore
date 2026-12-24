import Foundation

// Hall of Fame (Dec 19 2026, Noah and Ben; "core memory" in the mockups). The one special mark in
// Lore: right after the rank reveal you can put the night in your Hall of Fame, and it gets the
// orb. It's an honour, not a sticker, so it stays rare: a few nights a year (`perYearLimit`).
//
// Where it shows: next to the night's title on its page, as a "Hall of Fame" shelf on your
// profile, and on the share card's ticket stub. On a night you can see, the friends who put their
// own side of it in their Hall of Fame are named: "Ben and Jake put this in their Hall of Fame".
//
// Only the night's owner marks it (`nights.hall_of_fame_at`, owner-only, set from the reveal or
// the night's •••). A friend's mark is on their own copy of the night (Rank it too, or a linked
// overlapping night), so nobody can say they were part of a night they weren't tagged on.
//
// Pure logic and copy only; the views are in LoreApp/Views/HallOfFameViews.swift. The Jan 1 pack
// and the "On this day" push are in HallOfFameMoments.swift.

/// One night in someone's Hall of Fame.
public struct HallOfFameMark: Equatable, Codable, Sendable {
    public let nightId: String
    /// The night's stored day, "yyyy-MM-dd". Which year it counts for.
    public let day: String

    public init(nightId: String, day: String) {
        self.nightId = nightId
        self.day = day
    }
}

/// Someone who put their side of a night in their Hall of Fame, as the server sends it.
public struct HallOfFamePerson: Equatable, Sendable {
    public let userId: String
    /// First name or username. Empty when the profile can't be read (then they aren't named).
    public let name: String
    public let avatarURL: String?

    public init(userId: String, name: String, avatarURL: String? = nil) {
        self.userId = userId
        self.name = name
        self.avatarURL = avatarURL
    }
}

/// The orb's sizes (the mockup's), in one place, and its flight onto the photo. The orb is the
/// mark: never a sticker, so it sits straight (no tilt) and carries no outline of its own.
public enum HallOfFameSeal {
    /// The ask's slot on the reveal (`.cm-slot`).
    public static let slot = 62.0
    /// The seal on a night's photo, where the flight lands, and its room from the photo's edges.
    public static let photo = 56.0
    public static let photoInset = 14.0
    /// Beside the friends' line, and on the shelf's tiles.
    public static let friends = 50.0
    public static let shelf = 48.0
    /// In a row of text.
    public static let row = 44.0

    /// How much of the gold seal is drawn at a size.
    public enum Detail: Equatable, Sendable {
        /// Beside a line of text: the bezel, its dark backing and a bigger north star.
        case small
        /// The whole seal: inner ring, ticks, laurels, "HALL OF FAME" and its two dots.
        case full
    }

    /// Only the tiny sizes (about 18 to 26 pt) are simplified.
    public static func detail(size: Double) -> Detail {
        size < 30 ? .small : .full
    }

    /// The gold bezel's outer edge as a share of the seal's size: radius 45.5 plus half of its
    /// 2.3 stroke, in the 100 box.
    public static let outerEdge = (45.5 + 2.3 / 2) * 2 / 100
    /// The empty slot's dashed ring, and the clear space between it and the ghost seal.
    public static let emptyRingWidth = 1.5
    public static let emptyRingGap = 2.0

    /// The dashed ring's outer diameter: outside the whole ghost seal, so a little wider than
    /// `size` at the ask's 62.
    public static func emptyRingDiameter(size: Double) -> Double {
        size * outerEdge + 2 * (emptyRingGap + emptyRingWidth)
    }

    /// The reveal's photo: its full height, and the least it gives up to for the ask.
    public static let revealPhotoFull = 318.0
    public static let revealPhotoMin = 120.0
    /// The marked card's pink glow (`#cm.on`): its blur radius and how far down it's thrown.
    public static let markedGlowRadiusDark = 14.0
    public static let markedGlowYDark = 22.0
    public static let markedGlowRadiusLight = 12.0
    public static let markedGlowYLight = 18.0
    /// Clear space under the ask's card, above the buttons: the whole glow. A blurred shadow
    /// fades out about two radii past where it's thrown, and the scroll view cuts it off at its
    /// bottom edge, so with less room than this the glow ended in a flat line.
    public static let revealCardGap = markedGlowYDark + 2 * markedGlowRadiusDark

    /// How tall the reveal's photo is, so the Hall of Fame card under the rank is on screen
    /// without scrolling: the reveal's buttons are pinned, and under a full photo the card sat
    /// hidden behind them. `viewport` is the scrolling area's height and `belowPhoto` everything
    /// from the photo's bottom to the card's bottom. Zero for either (not measured, or no card):
    /// the full photo.
    public static func revealPhotoHeight(viewport: Double, belowPhoto: Double) -> Double {
        guard viewport > 0, belowPhoto > 0 else { return revealPhotoFull }
        let room = (viewport - belowPhoto - revealCardGap).rounded(.down)
        return min(revealPhotoFull, max(revealPhotoMin, room))
    }

    public static let flightDuration = 0.7
    /// The ask's orb fills first, then the second one lifts off.
    public static let flightDelay = 0.35

    /// The seal's centre on a photo from (`minX`, `minY`) to (`maxX`, `maxY`): its bottom right
    /// corner. A photo too small for the inset gets it in the middle.
    public static func landing(minX: Double, minY: Double, maxX: Double, maxY: Double) -> CirclePoint {
        let reach = photo / 2 + photoInset
        return CirclePoint(x: max((minX + maxX) / 2, maxX - reach), y: max((minY + maxY) / 2, maxY - reach))
    }

    /// Whether marking a night flies the orb onto its photo, rather than it simply being there:
    /// only when it was marked on this page, with motion on.
    public static func flies(markedOnArrival: Bool, animates: Bool, still: Bool) -> Bool {
        animates && !still && !markedOnArrival
    }
}

/// The reveal's night sky behind the night's name, under its photo.
public enum RevealSky {
    /// How far up behind the photo the sky starts.
    public static let overlap = 58.0
    /// The moon's halo, beyond the moon itself.
    public static let moonHalo = 8.0
    /// The moon's top, from the sky's top, under a photo: wholly below it, halo too. Higher up it
    /// showed as a sliver under the photo's rounded corner, like a half-hidden button.
    public static let moonTop = overlap + 14
    /// Room the night's day line leaves on the right, beside the moon.
    public static let moonColumn = 32.0
}

public enum HallOfFame {
    // MARK: Config

    /// Nights a year, by the night's own date. The proposal in the PR: 5, so it's a handful of
    /// nights a year (about one in ten for someone out every week) and never a running tally.
    /// The server enforces the same number from `algo_params` ('hall_of_fame_per_year',
    /// 20261219200000_hall_of_fame_reactions.sql); `HallOfFameTests` checks they match.
    public static let perYearLimit = 5

    /// People named in one line before "and friends". Never a number.
    public static let namedMax = 3

    // MARK: Logic

    /// 2026 from "2026-12-18". Nil when it isn't a stored day.
    public static func year(ofDay day: String) -> Int? {
        guard day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        return Int(day.prefix(4))
    }

    /// The marks that count for `year`, newest night first (ties keep their order).
    public static func marks(_ marks: [HallOfFameMark], in year: Int) -> [HallOfFameMark] {
        marks.enumerated()
            .filter { self.year(ofDay: $0.element.day) == year }
            .sorted { a, b in a.element.day != b.element.day ? a.element.day > b.element.day : a.offset < b.offset }
            .map(\.element)
    }

    public static func isMarked(_ nightId: String, in marks: [HallOfFameMark]) -> Bool {
        marks.contains { $0.nightId.lowercased() == nightId.lowercased() }
    }

    /// What the reveal (and the night's •••) can offer for one night.
    public enum Ask: Equatable {
        /// "Hall of Fame?" with a Yes.
        case ask
        /// Already in. A second tap takes it out.
        case marked
        /// That year already holds `limit` nights: "Swap one out", listing them (newest first).
        case full(year: Int, nights: [HallOfFameMark])
        /// No date to count it against (a night that was never saved with one): nothing shows.
        case unavailable
    }

    public static func ask(nightId: String, day: String, marks: [HallOfFameMark],
                           limit: Int = perYearLimit) -> Ask {
        if isMarked(nightId, in: marks) { return .marked }
        guard let year = year(ofDay: day) else { return .unavailable }
        let that = self.marks(marks, in: year)
        return that.count >= max(limit, 1) ? .full(year: year, nights: that) : .ask
    }

    /// Adds a night. Nil when that year is full or the night has no date: the caller swaps first.
    public static func adding(_ mark: HallOfFameMark, to marks: [HallOfFameMark],
                              limit: Int = perYearLimit) -> [HallOfFameMark]? {
        switch ask(nightId: mark.nightId, day: mark.day, marks: marks, limit: limit) {
        case .marked: return marks
        case .ask: return marks + [mark]
        case .full, .unavailable: return nil
        }
    }

    public static func removing(_ nightId: String, from marks: [HallOfFameMark]) -> [HallOfFameMark] {
        marks.filter { $0.nightId.lowercased() != nightId.lowercased() }
    }

    /// Swap: `out` leaves, `mark` goes in. Nil if `out` isn't one of that year's nights.
    public static func swapping(_ out: String, for mark: HallOfFameMark, in marks: [HallOfFameMark],
                                limit: Int = perYearLimit) -> [HallOfFameMark]? {
        guard let year = year(ofDay: mark.day),
              self.marks(marks, in: year).contains(where: { $0.nightId.lowercased() == out.lowercased() })
        else { return nil }
        return adding(mark, to: removing(out, from: marks), limit: limit)
    }

    /// The profile's Hall of Fame shelf: newest night first, across every year. Only nights the
    /// person looking can open are passed in (`visible`); the rest are left out without a trace.
    public static func shelf(_ marks: [HallOfFameMark], visible: Set<String>? = nil) -> [HallOfFameMark] {
        let keep = visible.map { Set($0.map { $0.lowercased() }) }
        return marks.enumerated()
            .filter { keep?.contains($0.element.nightId.lowercased()) ?? true }
            .sorted { a, b in a.element.day != b.element.day ? a.element.day > b.element.day : a.offset < b.offset }
            .map(\.element)
    }

    // MARK: Who can see whose mark

    /// The friends to name on a night: everyone the server sent (it only sends marks on copies
    /// the person looking may read), less the person looking, the night's owner (their mark is
    /// the orb by the title), anyone blocked either way, and anyone without a name. Each once,
    /// in the server's order.
    public static func friendsToName(_ people: [HallOfFamePerson], ownerId: String, viewerId: String?,
                                     blockedIds: Set<String> = []) -> [HallOfFamePerson] {
        let blocked = Set(blockedIds.map { $0.lowercased() })
        var seen: Set<String> = [ownerId.lowercased()]
        if let viewerId { seen.insert(viewerId.lowercased()) }
        return people.filter { p in
            let id = p.userId.lowercased()
            let name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !blocked.contains(id) else { return false }
            return seen.insert(id).inserted
        }
    }

    /// True when the person looking put their own side of this night in their Hall of Fame.
    public static func viewerMarked(_ people: [HallOfFamePerson], viewerId: String?) -> Bool {
        guard let viewerId else { return false }
        return people.contains { $0.userId.lowercased() == viewerId.lowercased() }
    }

    // MARK: Copy

    public static let title = "Hall of Fame"

    // The ask on the reveal, after the rank lands. It never pulses and there's nothing to dismiss.
    public static let askTitle = "Hall of Fame?"
    public static let askLine = "The year's best nights, on your profile."
    public static let askYes = "Yes"
    public static let markedTitle = "Hall of Fame"
    public static let markedLine = "On your profile. Tap to undo."
    public static let undo = "Take it out"
    public static func fullTitle(year: Int) -> String { "Your \(year) Hall of Fame is full" }
    /// `fullTitle` as the reveal's card draws it: "Hall of Fame" and "is full" each stay on one
    /// line (non-breaking spaces), so the title never wraps inside either.
    public static func fullTitleKeepingPhrases(year: Int) -> String {
        fullTitle(year: year)
            .replacingOccurrences(of: title, with: title.replacingOccurrences(of: " ", with: "\u{00A0}"))
            .replacingOccurrences(of: "is full", with: "is\u{00A0}full")
    }
    public static func fullLine(limit: Int = perYearLimit) -> String {
        "It keeps \(limit) nights a year. Swap one out to make room."
    }
    public static let swapAction = "Swap one out"
    public static let swapSheetTitle = "Make room"
    public static func swapSheetLine(year: Int) -> String { "Pick a \(year) night to take out. This one goes in." }
    public static let swapOut = "Take out"
    public static let menuAdd = "Put in Hall of Fame"
    public static let menuRemove = "Take out of Hall of Fame"
    public static let shelfTitle = "Hall of Fame"
    /// The shelf's right-hand label, as the mockup's "nights you marked".
    public static let shelfDetail = "nights you marked"
    public static let saveFailed = "Couldn't save. Check your connection and try again."

    /// The line naming friends who put their side in their Hall of Fame, as the mockup's
    /// "**Ben and Jake** called this a core memory": "Ben put this in their Hall of Fame",
    /// "Ben and Jake put this in their Hall of Fame", "Ben, Jake, Sam and friends put this in
    /// their Hall of Fame". Nil with nobody to name.
    public static func friendsLine(_ names: [String]) -> String? {
        friendsLineParts(names).map { $0.bold + $0.rest }
    }

    /// The same line in two parts: the names (drawn bold) and the rest.
    public static func friendsLineParts(_ names: [String]) -> (bold: String, rest: String)? {
        let named = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !named.isEmpty else { return nil }
        let shown = Array(named.prefix(namedMax))
        let who: String
        switch named.count {
        case 1: who = named[0]
        case _ where named.count > namedMax: who = shown.joined(separator: ", ") + " and friends"
        default: who = shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1]
        }
        return (who, " put this in their Hall of Fame")
    }

    /// Under the friends' line when you put yours in too (the mockup's "You did too").
    public static let youToo = "You did too"

    /// On a friend's night: their own mark. "In Maya's Hall of Fame".
    public static func ownerLine(_ ownerName: String) -> String {
        let name = ownerName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "In their Hall of Fame" : "In \(possessive(name)) Hall of Fame"
    }

    /// The Send button: "Send to Ben and Jake", up to 3 names then "and friends"; "Send the card"
    /// on a night with nobody else on it. It opens the iOS share sheet with the card.
    public static func sendTitle(_ names: [String]) -> String {
        let named = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        switch named.count {
        case 0: return "Send the card"
        case 1: return "Send to \(named[0])"
        default:
            let shown = Array(named.prefix(namedMax))
            if named.count > namedMax { return "Send to " + shown.joined(separator: ", ") + " and friends" }
            return "Send to " + shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1]
        }
    }

    /// The line that goes with the card in Messages.
    public static func shareText(title: String) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "In my Hall of Fame." : "In my Hall of Fame: \(t)"
    }

    /// VoiceOver for a shelf tile: "Hall of Fame, Dec 18: WV Holiday Bar Crawl".
    public static func tileAccessibilityLabel(title: String, day: String, locale: Locale = .current) -> String {
        let when = year(ofDay: day) != nil ? formatDateLabel(day, locale: locale) : ""
        return when.isEmpty ? "Hall of Fame: \(title)" : "Hall of Fame, \(when): \(title)"
    }

    /// "Sam's", "Chris'".
    private static func possessive(_ name: String) -> String {
        name.hasSuffix("s") ? "\(name)'" : "\(name)'s"
    }
}
