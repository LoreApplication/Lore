import Foundation

// V4 "the print" on the Feed (Noah, Launch 1.1): every night's card carries the real sky over its
// last stop, only behind the words; the photo sits on that sky as a print, the moon hanging just
// above it. A tap opens the card into the full V4 night view (the sky block, then the stops on a
// timeline). Mockup: lore-sky-over-your-night-v4-prototype.html (`.v4 .sky4`, `.stops`).
//
// Pure: the layout's numbers, the words and the plan for opening. The app draws them
// (NightSkyView.swift, NightBriefCard.swift, FeedView.swift). The sky itself is NightSkyScene's.

// MARK: - Layout

/// V4's measurements, from the prototype's CSS (a 393 pt phone).
public enum NightSkyV4Layout {
    /// The print: 361 x 276 on the night page (`.v4 .print{height:276px}` inside 16 pt margins).
    public static let printAspect = 361.0 / 276.0
    /// The print's corners on the night page.
    public static let pagePrintRadius = 22.0
    /// The print's distance from the sky's edge on the night page (`.sky4{padding:… 16px}`).
    public static let pagePrintInset = 16.0
    /// The sky block's bottom corners on the night page.
    public static let pageSkyRadius = 34.0
    /// The night's name on the page: Gelasio italic 34 on a 39 pt line.
    public static let pageTitleSize = 34.0
    public static let pageTitleLine = 39.0
    /// How far above the print the moon's centre hangs (the prototype: print at 108, moon at 72).
    public static let moonAbovePrint = 36.0

    /// The Feed card's sky block: its corners sit inside the card's (36 less the 6 pt inset).
    public static var cardSkyRadius: Double { SpruceCard.coverRadius }
    /// The print's distance from the sky's edge on the card.
    public static let cardPrintInset = 10.0
    /// The print's corners on the card, concentric with the sky's.
    public static var cardPrintRadius: Double { max(12, cardSkyRadius - cardPrintInset) }
    /// Sky above the print on the card, where the moon hangs.
    public static let cardMoonRoom = 52.0
    /// The moon's centre from the card sky's top: clear of the print by its own radius and more.
    public static let cardMoonY = 24.0
    /// The words' distance from the sky's edge on the card, so they line up with the route under it.
    public static var cardWordsInset: Double { SpruceCard.textInset }
    /// The night's name on the card: Gelasio italic 26 on a 30 pt line.
    public static let cardTitleSize = 26.0
    public static let cardTitleLine = 30.0
    /// The date line (DM Mono 12 on 16) and the score's caption (10.5 on 14), as in the prototype.
    public static let dateSize = 12.0
    public static let dateLine = 16.0
    public static let captionSize = 10.5
    /// The score on the sky: 30 on the page (`.v4 .sky4 .sk-score`), a little smaller on the card.
    public static let pageScoreSize = 30.0
    public static let cardScoreSize = 26.0
    /// "with Sam and Ava" on the sky: 14.5.
    public static let peopleSize = 14.5

    /// The moon's place on the card: the middle, in the sky above the print.
    public static let cardSlot = NightSkySlot(x: 0.5, y: cardMoonY, xIsFraction: true)

    /// The moon's place on the night page, `top` being where the top bar's buttons start: the
    /// middle, between the buttons, `moonAbovePrint` above the print.
    public static func pageSlot(top: Double) -> NightSkySlot {
        NightSkySlot(x: 0.5, y: max(0, top) + 16, xIsFraction: true)
    }

    /// The moon's disc and corona must sit clear of every word and of the print (the prototype's
    /// check: 12 pt around the slot), wherever the sky has drifted to.
    public static let heroClearRadius = 12.0

    /// True when no `box` comes within the hero's clear radius of `slot` in a `width` x `height`
    /// block, with the sky drifted as far as it goes (`drift` points).
    public static func heroIsClear(slot: NightSkySlot, width: Double, height: Double, of boxes: [NightSkyPocket],
                                   drift: Double = NightSkyDrift.maxTravelAtPivot) -> Bool {
        let p = slot.point(width: width, height: height)
        let r = heroClearRadius + max(0, drift)
        return !boxes.contains { b in
            p.x + r > b.x && p.x - r < b.x + b.width && p.y + r > b.y && p.y - r < b.y + b.height
        }
    }
}

public extension NightSkyPocket {
    /// The same box moved by (`dx`, `dy`): the words' place in a sky drawn larger than its block.
    func offsetBy(dx: Double, dy: Double) -> NightSkyPocket {
        NightSkyPocket(x: x + dx, y: y + dy, width: width, height: height)
    }
}

// MARK: - The calm sky

public extension NightSkySnapshot {
    /// The sky when a night's own can't be drawn (no known date or place, or a viewer who isn't told
    /// where it was): the same quiet stars every time, as seen from the North Pole, with no moon and
    /// no planets. It says nothing about the night.
    static let calm: NightSkySnapshot = {
        var sky = NightSkySnapshot(place: NightSkyPlace(latitude: 90, longitude: 0),
                                   time: Date(timeIntervalSince1970: 946_728_000))
        sky.moon.position.altitude = -90
        sky.planets = []
        return sky
    }()
}

// MARK: - The score on the sky

/// The score as V4 sets it on the sky: the number in the pastel gradient over a small caption.
public struct NightSkyV4Score: Equatable {
    /// "9.1", or "Loved it" while your own scores are locked, or "#4" on a friend's top-ten night
    /// whose score you can't see yet.
    public let text: String
    /// "your score", "score", "their #4". Nil under a band's words.
    public let caption: String?
    /// False for a band's words, which are set smaller.
    public let isNumber: Bool
    /// What VoiceOver reads: "Your score 9.1", "Their number 4, score 8.9", "Loved it".
    public let spoken: String

    public init(text: String, caption: String?, isNumber: Bool, spoken: String) {
        self.text = text
        self.caption = caption
        self.isNumber = isNumber
        self.spoken = spoken
    }
}

// MARK: - The words

public enum NightSkyV4Words {
    /// VoiceOver's hint on the card's name.
    public static let openHint = "Opens the night"
    /// The page's close button.
    public static let closeLabel = "Close"
    /// The stops' section label on the page.
    public static let stopsTitle = "The stops"

    /// The card's chip as V4's score. The rule is the chip's own (`NightCardContent.feed`): a
    /// friend's place shows only inside their top 10, and never on your own night.
    public static func score(_ chip: NightCardContent.Chip, isOwn: Bool) -> NightSkyV4Score? {
        switch chip {
        case .none:
            return nil
        case .score(let text, let visible):
            let shown = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !shown.isEmpty else { return nil }
            guard visible else { return NightSkyV4Score(text: shown, caption: nil, isNumber: false, spoken: shown) }
            return NightSkyV4Score(text: shown, caption: isOwn ? "your score" : "score", isNumber: true,
                                   spoken: isOwn ? "Your score \(shown)" : "Score \(shown)")
        case .topTen(let position, let score):
            let spoken = FriendRank.feedChipSpoken(position: position, score: score) ?? "Number \(position)"
            if let score, !score.isEmpty {
                return NightSkyV4Score(text: score, caption: "their #\(position)", isNumber: true, spoken: spoken)
            }
            return NightSkyV4Score(text: "#\(position)", caption: "of their nights", isNumber: true, spoken: spoken)
        }
    }

    /// The mono line over the name: "Sat, Dec 19 · West Village · 10h". The night's day with its
    /// weekday (the feed's own label, year and all, when the night isn't this year or the date
    /// can't be read), the last stop's neighbourhood when known, then how long ago it was posted.
    public static func dateLine(nightDate: String?, dateLabel: String?, area: String?, posted: String?,
                                now: Date = Date(), locale: Locale = .current) -> String {
        let label = dateLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var day = label
        if let nightDate, let year = year(of: nightDate) {
            let thisYear = storedDayCalendar().component(.year, from: now)
            if year == thisYear || label.isEmpty { day = formatDateLabelWeekday(nightDate, locale: locale) }
        }
        let place = area?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let ago = posted?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return [day, place, ago].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The same line for VoiceOver, without the dots.
    public static func spoken(_ line: String) -> String {
        line.replacingOccurrences(of: nightMetaSeparator, with: ", ").replacingOccurrences(of: " · ", with: ", ")
    }

    /// The neighbourhood the sky is over: the last stop (in the order given) that has one.
    public static func area(_ areas: [String?]) -> String? {
        areas.reversed().lazy
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    /// The place and time of a feed night's sky. Nil when the night's date isn't known: the card
    /// is then the classic one.
    public static func moment(nightDate: String?,
                              stops: [(name: String, minutes: Int?, latitude: Double?, longitude: Double?)],
                              timeZone: TimeZone? = nil) -> NightSkyMoment? {
        guard let nightDate, year(of: nightDate) != nil else { return nil }
        return NightSkyMoment.of(date: nightDate, stops: stops, timeZone: timeZone)
    }

    /// The sky of a night opened by its link: over its last stop whose real place the viewer was
    /// given. Someone's place is never where it's drawn, and there's no stand-in city. Nil (no known
    /// date, or no known place) is the calm sky, `NightSkySnapshot.calm`.
    public static func linkedMoment(nightDate: String,
                                    stops: [(name: String, minutes: Int?, latitude: Double?, longitude: Double?,
                                             isPrivate: Bool)],
                                    timeZone: TimeZone? = nil) -> NightSkyMoment? {
        guard year(of: nightDate) != nil else { return nil }
        let open = stops.filter { !$0.isPrivate }.map {
            (name: $0.name, minutes: $0.minutes, latitude: $0.latitude, longitude: $0.longitude)
        }
        return NightSkyMoment.known(date: nightDate, stops: open, timeZone: timeZone)
    }

    /// The sky in words after the name, for VoiceOver.
    public static func skySpoken(_ sky: NightSkySnapshot, moment: NightSkyMoment) -> String {
        NightSkyWords.voiceOver(sky, stopName: moment.stopName, time: clockLabel(moment.minutes))
    }

    /// "yyyy-MM-dd" only, with a real month and day.
    static func year(of nightDate: String) -> Int? {
        guard nightDate.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let parts = nightDate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        return parts[0]
    }
}

// MARK: - The stops, on a timeline

/// One row of the page's stops card (the prototype's `.st2`): a numbered dot on the rail, the
/// name, the time in mono. The last stop's dot is filled: it's the one the sky is over.
public struct NightSkyV4Stop: Equatable, Identifiable {
    public let number: Int
    public let name: String
    /// "9:10 PM", or "11:15 PM to 1:30 AM" on a last stop with an end. Nil for a stop with no time.
    public let time: String?
    public let isLast: Bool
    public let isHighlight: Bool
    /// Its neighborhood, so Maps finds the right one of two bars with a name.
    public let area: String?
    /// Someone's place: nothing to look up in Maps.
    public let isPrivate: Bool
    public var id: Int { number }

    /// "Stop 3, Smalls, 1:20 AM, the highlight".
    public var spoken: String {
        var parts = ["Stop \(number)", name]
        if let time { parts.append(time) }
        if isHighlight { parts.append("the highlight") }
        return parts.joined(separator: ", ")
    }
}

public enum NightSkyV4Stops {
    /// The rail between two dots (`.dot::after`): 1.5 pt.
    public static let railWidth = 1.5
    /// A row's least height and its dot (`.st2{min-height:58px}`, `.dot{width:26px}`).
    public static let rowMinHeight = 58.0
    public static let dotSize = 26.0

    /// The rows, in the order the night has its stops (the card's route order). Stops with no
    /// name are left out and the rest renumbered.
    public static func rows(_ stops: [(name: String, minutes: Int?, highlight: Bool)]) -> [NightSkyV4Stop] {
        rows(places: stops.map { (name: $0.name, minutes: $0.minutes, highlight: $0.highlight, area: nil, subtype: nil) })
    }

    /// The same, each stop with its neighborhood and kind of place, for its Maps link. `lastLeft`: when
    /// the last of `places` ended.
    public static func rows(places: [(name: String, minutes: Int?, highlight: Bool, area: String?,
                                      subtype: String?)], lastLeft: Int? = nil) -> [NightSkyV4Stop] {
        let endsNamed = places.last.map { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
        let named = places.map { (name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                 minutes: $0.minutes, highlight: $0.highlight, area: $0.area, subtype: $0.subtype) }
            .filter { !$0.name.isEmpty }
        return named.enumerated().map { i, stop in
            NightSkyV4Stop(number: i + 1, name: stop.name, time: stop.minutes.map { NightEnd.range($0, endsNamed && i == named.count - 1 ? lastLeft : nil) },
                           isLast: i == named.count - 1, isHighlight: stop.highlight, area: stop.area,
                           isPrivate: PrivatePlace.isPrivate(subtype: stop.subtype))
        }
    }

    /// "1 stop", "3 stops": the label at the section's trailing edge.
    public static func countLabel(_ count: Int) -> String { countWord(max(0, count), "stop") }
}

// MARK: - Opening the card into the page

/// How the Feed card becomes the full V4 night view.
public enum NightSkyV4Expand {
    public enum Style: Equatable, Sendable {
        /// The card grows into the page, and shrinks back into its place in the feed.
        case zoom
        /// Reduce Motion: nothing grows or slides. The page is there and its content fades in.
        case fade
        /// Screenshots and tests (`MotionEnv.still`): the page is simply there.
        case instant
    }

    /// The page's fade with Reduce Motion.
    public static let fadeDuration = 0.25

    public static func style(reduceMotion: Bool, still: Bool) -> Style {
        if still { return .instant }
        return reduceMotion ? .fade : .zoom
    }

    /// Whether the system's own presentation animation runs (only when the card zooms).
    public static func animatesPresentation(_ style: Style) -> Bool { style == .zoom }

    /// The page's content at first: clear only when it is going to fade in.
    public static func startsVisible(_ style: Style) -> Bool { style != .fade }
}
