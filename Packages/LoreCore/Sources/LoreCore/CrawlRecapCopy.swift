import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the words for the morning after. Everyone's take,
// the photo roll and the recap card. docs/universe/bar-crawls.md, sections 3 and 5.8, Part 5.
//
// The rules these follow (section 3):
//   G7  Nothing is posted for anyone. The log is filled in and waiting, and the page says so.
//   Takes  Someone else's Fine or Meh is never said: they "added their side" (NightTakes.swift).
//          The crawl's favorite is a name, never a count of who picked it.
//   G6  The roll says who sees it before the first photo goes on.
//   The card has no score, no rank and no count of people: first names, "and others" past three.
public enum CrawlRecapCopy {

    // MARK: Around it

    public static let kicker = "the morning after"
    public static let failed = "Couldn't save that. Try again."

    /// While the log is filled in and waiting (G7).
    public static let logWaiting = "Your log has last night filled in, there to change. Nothing is posted until you save it."
    public static let nightSaved = "Your night is saved."

    // MARK: "How was the crawl?"

    public static let ask = "How was the crawl?"
    public static let favoriteAsk = "Favorite stop?"
    public static let change = "Change"
    public static let done = "Done"
    public static let takesKicker = "everyone's take"

    /// The viewer's own, read back: "You loved it. Favorite: Dante".
    public static func mine(_ gut: ClipGut, favorite: String?) -> String {
        let said: String
        switch gut {
        case .loved: said = "You loved it."
        case .fine: said = "You said it was fine."
        case .meh: said = "You said meh."
        }
        return said + (favorite.map { " " + favoriteLine($0) } ?? "")
    }

    /// Someone else's: "Sam loved it. Favorite: Smalls". Anything but a Loved is "Ava added their side."
    public static func side(_ name: String, lovedIt: Bool, favorite: String?) -> String {
        (lovedIt ? "\(name) loved it." : "\(name) added their side.") + (favorite.map { " " + favoriteLine($0) } ?? "")
    }

    /// "Favorite: Dante".
    public static func favoriteLine(_ stop: String) -> String { "Favorite: \(stop)" }

    public static let crawlFavoriteKicker = "the crawl's favorite"

    // MARK: The roll

    public static let rollKicker = "the roll"
    public static let addYours = "Add yours"
    public static let adding = "Adding\u{2026}"
    public static let rollEmpty = "No photos yet."
    public static let alongTheWay = "Along the way"
    public static let yours = "Yours"
    public static let takeBack = "Take it back"
    public static let hide = "Hide from the roll"
    public static let hideTitle = "Hide this photo from the roll?"
    public static let hideMessage = "It stays with whoever added it. Nobody else sees it on the roll."
    public static let keep = "Keep it"
    /// On your own photo, once the host has hidden it.
    public static let offTheRoll = "Off the roll, and still yours."
    public static let rollFull = "Thirty photos each is as many as the roll takes."
    public static let photoFailed = "Couldn't add that photo. Try again."
    public static let close = "Close"
    public static let photoHint = "Opens the photo"

    /// Who'll see, under "Add yours", before the first photo goes on (G6).
    public static func whoSeesRoll(_ plan: CrawlPlan) -> String {
        plan.host.venue != nil ? "Friends who went on the crawl see yours. The bars never do."
            : "People who went on the crawl see the roll."
    }

    /// Under a photo: "Ava \u{00B7} Dante", "Yours \u{00B7} Dante", "Ava" along the way.
    public static func credit(_ owner: CrawlPerson, isMine: Bool, stop: String?) -> String {
        [isMine ? yours : owner.firstName, stop].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// For VoiceOver: "Photo by Ava, at Dante", "Your photo, along the way".
    public static func creditSpoken(_ owner: CrawlPerson, isMine: Bool, stop: String?) -> String {
        (isMine ? "Your photo" : "Photo by \(owner.firstName)") + (stop.map { ", at \($0)" } ?? ", along the way")
    }

    // MARK: The card

    public static let share = "Share the recap"
    public static let cardKicker = "a bar crawl"
    public static let cardMark = "Lore"
    public static let shareFailed = "Couldn't make the card. Try again."
    public static func with(_ names: String) -> String { "With \(names)" }

    /// "Noah", "Noah and Sam", "Noah, Sam and Ava", then "Noah, Sam and others". Never a number.
    public static func who(_ people: [CrawlPerson]) -> String? {
        let names = people.map(\.firstName).filter { !$0.isEmpty }
        switch names.count {
        case 0: return nil
        case 1, 2, 3: return sharedNightNameList(names)
        default: return names.prefix(2).joined(separator: ", ") + " and others"
        }
    }

    /// A long name, cut to `limit` characters with an ellipsis: cut, not shrunk.
    public static func cut(_ text: String, to limit: Int) -> String {
        let spaced = whoSpaced(text)
        guard spaced.count > limit, limit > 1 else { return spaced }
        return spaced.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }
}

// MARK: - What the recap's part of the page says

/// Every word the morning after draws, made from what one viewer may see (`CrawlRecap`). Pure, so
/// each line is tested without a view.
public struct CrawlRecapContent: Equatable, Sendable {

    /// Loved, Fine or Meh: one tap.
    /// `ClipGut` is a plain value that AppClip.swift doesn't mark `Sendable` (see `CrawlTake`).
    public struct Gut: Equatable, Identifiable, @unchecked Sendable {
        public let gut: ClipGut
        public let title: String
        public let isPicked: Bool
        public var id: String { gut.rawValue }
    }

    /// One of the crawl's bars, to pick as the favorite.
    public struct StopChoice: Equatable, Identifiable, Sendable {
        /// The stop's id.
        public let id: String
        public let name: String
        public let isPicked: Bool
    }

    /// Someone else's side, as a line.
    public struct SideLine: Equatable, Identifiable, Sendable {
        public let person: CrawlPerson
        public let text: String
        public var id: String { person.id }
    }

    /// One photo on the roll.
    public struct Tile: Equatable, Identifiable, Sendable {
        public let id: String
        /// A local file or a seed asset's name.
        public let ref: String
        /// "Ava \u{00B7} Dante".
        public let credit: String
        public let spoken: String
        public let isMine: Bool
        /// The host can hide it from the roll.
        public let canHide: Bool
        /// "Off the roll, and still yours.", on your own photo once the host has hidden it.
        public let note: String?
    }

    public struct Section: Equatable, Identifiable, Sendable {
        public let id: String
        /// The bar's name, or "Along the way".
        public let title: String
        /// The number on its pin. Nil along the way.
        public let number: Int?
        public let tiles: [Tile]
    }

    /// The viewer, for the face beside their own line.
    public let me: CrawlPerson?
    /// "How was the crawl?", until the viewer has said.
    public let ask: String?
    public let guts: [Gut]
    /// "Favorite stop?", once they've said how it was.
    public let favoriteAsk: String?
    public let stopChoices: [StopChoice]
    /// "You loved it. Favorite: Dante".
    public let mine: String?
    public let sides: [SideLine]
    /// The crawl's favorite, as a name.
    public let favorite: String?
    /// "Your log has last night filled in…", or "Your night is saved."
    public let logLine: String?
    public let sections: [Section]
    /// "No photos yet."
    public let rollEmpty: String?
    /// "Add yours". Nil at thirty.
    public let add: String?
    /// "Thirty photos each is as many as the roll takes."
    public let rollFull: String?
    public let whoSees: String
    public let share: String

    /// Every photo in the order the roll shows them: what the pager swipes through.
    public var tiles: [Tile] { sections.flatMap(\.tiles) }

    /// `logIsFilled`: the viewer's log would open filled in from this crawl right now
    /// (`CrawlConversion.morning`), so the page may say so.
    public init(_ recap: CrawlRecap, logIsFilled: Bool = false) {
        let plan = recap.plan
        func name(_ stopId: String?) -> String? { stopId.flatMap { id in plan.stops.first { $0.id == id } }?.place.name }

        me = recap.me
        ask = recap.mine == nil ? CrawlRecapCopy.ask : nil
        guts = ClipGut.allCases.map { Gut(gut: $0, title: $0.title, isPicked: recap.mine?.gut == $0) }
        favoriteAsk = recap.mine == nil ? nil : CrawlRecapCopy.favoriteAsk
        stopChoices = plan.stops.map { StopChoice(id: $0.id, name: $0.place.name, isPicked: recap.mine?.favoriteStopId == $0.id) }
        mine = recap.mine.map { CrawlRecapCopy.mine($0.gut, favorite: name($0.favoriteStopId)) }
        sides = recap.sides.map {
            SideLine(person: $0.person, text: CrawlRecapCopy.side($0.person.firstName, lovedIt: $0.lovedIt, favorite: name($0.favoriteStopId)))
        }
        favorite = recap.favorite?.place.name
        logLine = recap.myNightId != nil ? CrawlRecapCopy.nightSaved : logIsFilled ? CrawlRecapCopy.logWaiting : nil
        sections = recap.roll.map { section in
            let stop = section.stop?.place.name
            return Section(id: section.id, title: stop ?? CrawlRecapCopy.alongTheWay, number: section.number, tiles: section.tiles.map { tile in
                Tile(id: tile.id, ref: tile.photo.ref,
                     credit: CrawlRecapCopy.credit(tile.owner, isMine: tile.isMine, stop: stop),
                     spoken: CrawlRecapCopy.creditSpoken(tile.owner, isMine: tile.isMine, stop: stop),
                     isMine: tile.isMine, canHide: recap.isHost && !tile.photo.isHidden,
                     note: tile.isMine && tile.photo.isHidden ? CrawlRecapCopy.offTheRoll : nil)
            })
        }
        rollEmpty = recap.tiles.isEmpty ? CrawlRecapCopy.rollEmpty : nil
        add = recap.photosLeft > 0 ? CrawlRecapCopy.addYours : nil
        rollFull = recap.photosLeft > 0 ? nil : CrawlRecapCopy.rollFull
        whoSees = CrawlRecapCopy.whoSeesRoll(plan)
        share = CrawlRecapCopy.share
    }
}
