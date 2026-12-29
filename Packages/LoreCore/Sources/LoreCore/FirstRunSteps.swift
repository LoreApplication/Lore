import Foundation

// MARK: - First run, steps 1 to 3: you, make it yours, your nights
//
// Mockup: first-run-v3. The rules and words; the views are in `FirstRunStepsView`.

/// The username that fills itself in from your name.
public enum FirstRunHandle {
    public static let maxLength = 20
    public static let minLength = 3

    /// "Maya Chen" to "mayachen": what a username can hold (`username_is_available`).
    public static func slug(_ raw: String) -> String {
        let plain = raw.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .lowercased()
        let kept = plain.unicodeScalars.filter {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." || $0 == "_"
        }
        return String(String.UnicodeScalarView(kept).prefix(maxLength))
    }

    /// Names to try, best first. The endings always fit: the start is cut to make room.
    public static func candidates(for base: String) -> [String] {
        let start = slug(base)
        guard !start.isEmpty else { return [] }
        let number = (start.count * 7) % 90 + 10
        let endings = ["", ".nyc", "_out", "\(number)", "\(number + 7)"]
        return endings.map { String(start.prefix(maxLength - $0.count)) + $0 }.filter { $0.count >= minLength }
    }

    public enum State: Equatable, Sendable {
        case empty, short, checking
        /// Free. `insteadOf`: the plain one was taken, so this is the next best.
        case free(insteadOf: String?)
        case taken
        /// Couldn't ask: sign-up asks again, so this doesn't stop anyone.
        case unknown

        public var canContinue: Bool {
            switch self {
            case .free, .unknown: return true
            case .empty, .short, .checking, .taken: return false
            }
        }
    }

    /// Whether the name page goes on. `needsName`: not after Continue with Apple, which may not have
    /// given one. Without a name, friends see the username.
    public static func canGoOn(name: String, needsName: Bool, state: State) -> Bool {
        state.canContinue && !(needsName && name.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// The line under the username. `named`: a name is typed, so an empty username is one the name
    /// had no letters for ("李", an emoji), and the line says what to do.
    public static func note(_ state: State, handle: String, named: Bool = false) -> String {
        switch state {
        case .empty where named: return "Pick one in English letters or numbers. It's how friends find you."
        case .empty: return "It's how friends find you."
        case .short: return "At least \(minLength) letters or numbers."
        case .checking: return "Checking…"
        case .free(let wanted?): return "@\(wanted)'s taken, so here's @\(handle). Tap to change it."
        case .free(nil): return "@\(handle) is yours. It's how friends find you."
        case .taken: return "That username's taken. Try another."
        case .unknown: return "Couldn't check that one yet. You can go on."
        }
    }
}

/// The color of your profile header. Kept on this phone per account, like the name font.
public enum ProfileAccent: String, CaseIterable, Identifiable, Equatable, Sendable {
    case dusk, sorbet, lagoon, meadow

    public static let standard: ProfileAccent = .dusk
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }

    /// The header's four colors, from the light by your photo outwards.
    public var colors: [UInt32] {
        switch self {
        case .dusk: return [0xFFE3EC, 0xF9A8C9, 0xFFCBA4, 0xCDB4F6]
        case .sorbet: return [0xFFF6D8, 0xFFB3A7, 0xFFD6A0, 0xFFF1B5]
        case .lagoon: return [0xE6FFFB, 0x9FE3DA, 0xB5D3FF, 0xD6C4FF]
        case .meadow: return [0xF3FFE0, 0xD3F3A6, 0xA7EBCB, 0xA9DBF5]
        }
    }

    public static func decode(_ raw: String?) -> ProfileAccent {
        raw.flatMap(ProfileAccent.init(rawValue:)) ?? standard
    }

    public static func key(userId: String?) -> String? {
        guard let id = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return "lore.profileAccent.\(id.lowercased())"
    }
}

/// The nights the photo scan found, waiting for a take. On this phone only: friends see nothing
/// until a night is ranked.
public struct FoundNights: Equatable, Sendable {
    /// Stored night dates ("yyyy-MM-dd"), newest first, each once.
    public let dates: [String]

    public init(dates: [String]) {
        self.dates = Array(Set(dates)).sorted(by: >)
    }

    /// Without the ones logged since, or put away as not a night out.
    public func waiting(logged: Set<String>, skipped: Set<String>) -> FoundNights {
        FoundNights(dates: dates.filter { !logged.contains($0) && !skipped.contains($0) })
    }

    public static func key(userId: String?) -> String? {
        guard let id = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return "lore.foundNights.\(id.lowercased())"
    }
}

/// The nights on the found page: which are kept, which were taken off, and which rows show.
public struct FoundNightsList: Equatable, Sendable {
    public enum Row: Equatable, Identifiable, Sendable {
        case night(String)
        /// The last one taken off, where it was, with Undo.
        case removed(String)

        public var id: String {
            switch self {
            case .night(let date), .removed(let date): return date
            }
        }
    }

    /// How many show before "See all 14".
    public static let firstShown = 3

    /// Stored night dates, in the order they show.
    public let found: [String]
    /// Taken off, in the order they went.
    public private(set) var removed: [String] = []
    public private(set) var showsAll = false
    public private(set) var isAdded = false

    public init(found: [String]) { self.found = found }

    public var kept: [String] {
        let gone = Set(removed)
        return found.filter { !gone.contains($0) }
    }

    /// The one Undo brings back. Nil once the nights are added.
    public var undoable: String? { isAdded ? nil : removed.last }

    public var rows: [Row] {
        let gone = Set(removed)
        var rows: [Row] = []
        var shown = 0
        for date in found {
            if gone.contains(date) {
                if date == undoable { rows.append(.removed(date)) }
                continue
            }
            if !showsAll && shown == Self.firstShown { break }
            rows.append(.night(date))
            shown += 1
        }
        return rows
    }

    /// "See all 14" has something to show.
    public var hidesSome: Bool { !showsAll && kept.count > Self.firstShown }

    public mutating func remove(_ date: String) {
        guard !isAdded, found.contains(date), !removed.contains(date) else { return }
        removed.append(date)
    }

    public mutating func undo() {
        guard !isAdded else { return }
        _ = removed.popLast()
    }

    public mutating func showAll() { showsAll = true }

    public mutating func markAdded() {
        if !kept.isEmpty { isAdded = true }
    }
}

/// What your own profile offers after "Start fresh": nothing is gone for good.
public enum PastNightsOffer: Equatable, Sendable {
    case none
    /// They started fresh before Lore looked at any photos.
    case notLooked
    /// They saw their nights and started fresh.
    case waiting(FoundNights)
}

/// The found nights on this phone for one account: added ("nights to rank"), set aside for later,
/// and taken off. A night is only ever offered from one of them.
public struct FoundNightsShelf: Equatable, Sendable {
    public private(set) var added: [String]
    /// Nil: nothing to offer (never skipped, or the row was put away). Empty: skipped before looking.
    public private(set) var later: [String]?
    /// Taken off with the x, or skipped in Add past nights.
    public private(set) var removed: Set<String>

    public init(added: [String] = [], later: [String]? = nil, removed: Set<String> = []) {
        self.added = added
        self.later = later
        self.removed = removed
    }

    /// "Add 11 nights".
    public mutating func add(_ list: FoundNightsList) {
        removed.formUnion(list.removed)
        added = FoundNights(dates: added.filter { !list.removed.contains($0) } + list.kept).dates
        later = nil
    }

    /// Left the found page without adding them.
    public mutating func setAside(_ list: FoundNightsList) {
        removed.formUnion(list.removed)
        added = added.filter { !list.found.contains($0) }
        later = list.kept.isEmpty ? nil : list.kept
    }

    /// Back from the found page, with nothing chosen: only the ones taken off count.
    public mutating func takeOff(_ list: FoundNightsList) {
        removed.formUnion(list.removed)
        added = added.filter { !list.removed.contains($0) }
    }

    /// "Start fresh" before looking. Nights from an earlier look (Back, then this) wait too.
    public mutating func startFresh() {
        later = FoundNights(dates: (later ?? []) + added).dates
        added = []
    }

    /// Added nights that Add past nights read the photos of and doesn't suggest (any more): "nights to
    /// rank" would count them for good. They're only no longer offered: not skipped, and a logged
    /// night isn't here at all.
    public mutating func forget(_ dates: Set<String>) { added = added.filter { !dates.contains($0) } }

    /// The x on the profile's row.
    public mutating func putAway() { later = nil }

    public func offer(logged: Set<String>) -> PastNightsOffer {
        guard let later else { return .none }
        guard !later.isEmpty else { return .notLooked }
        let waiting = FoundNights(dates: later).waiting(logged: logged.union(added), skipped: removed)
        return waiting.dates.isEmpty ? .none : .waiting(waiting)
    }

    /// Where `later` is kept, beside `FoundNights.key`.
    public static func laterKey(userId: String?) -> String? {
        FoundNights.key(userId: userId).map { $0 + ".later" }
    }
}

/// "Saturday night" and "Dec 12" for a found night.
public struct FoundNightName: Equatable, Sendable {
    public let title: String
    public let day: String
    /// "Saturday night, Dec 12": two Saturdays never sound the same.
    public var spoken: String { "\(title), \(day)" }

    public init(date: String) {
        func label(_ format: String) -> String? {
            storedDayDate(date).map {
                DateLabelFormatters.shared.string($0, format, locale: Locale(identifier: "en_US"),
                                                  calendar: storedDayCalendar())
            }
        }
        title = isNewYearsEve(date) ? NewYearsEveOnboarding.nightName : (label("EEEE").map { $0 + " night" } ?? date)
        day = label("MMM d") ?? date
    }
}

public enum FirstRunCopy {
    public static let namePrompt = "What do your friends call you?"
    /// After Continue with Apple.
    public static let namePromptOptional = "What do your friends call you? (optional)"
    public static let namePlaceholder = "Your name"
    public static let continueAction = "Continue"
    /// Under the question, beside your face. The photo is optional, so nothing says so twice.
    public static func photoAction(hasPhoto: Bool, failed: Bool) -> String {
        if failed { return "Couldn't load that photo. Try again" }
        return hasPhoto ? "Change photo" : "Add a photo"
    }
    public static let styleTitle = "Make it yours"
    /// The font and color are kept on this phone: friends see the usual ones, so this doesn't say they see yours.
    public static let styleLine = "The font and color you see on your profile. Change them anytime."
    public static let styleAction = "Looks good"
    public static let nightsTitle = "Where do you want to start?"
    /// Why Lore asks for photos, and what happens to them. Strictly true of the search
    /// (`FirstRunNightsModel.find`): it runs on the phone, and only a spot goes out, to Apple Maps
    /// (`NightFinds.settled`), never a photo or a time.
    public static let nightsLine = "Lore can find your past nights from when and where your photos were taken. Your photos stay on your phone, and Lore asks Apple Maps which spots were bars or restaurants."
    public static let nightsAction = "Look for past nights"
    public static let startFresh = "Start fresh"
    public static let needsATake = "Not ranked yet"
    public static let nightsLaterTitle = "Without photos"
    public static let nightsLaterSubtitle = "You'd add past nights one at a time."
    public static let nightsLaterRows: [(title: String, detail: String)] = [
        ("No past nights found for you", "Lore finds them from when and where you took photos."),
        ("Fewer stops filled in", "Photos help Lore name the bar."),
    ]

    /// Counts the ones left on the list.
    public static func foundTitle(_ list: FoundNightsList) -> String {
        let count = list.kept.count
        // Added isn't logged: they still have to be ranked.
        if list.isAdded { return waitingTitle(count) }
        if list.found.isEmpty { return "No nights in your photos" }
        if count == 0 { return "No nights yet" }
        return list.removed.isEmpty ? "We found \(nights(count))" : "\(nights(count)) to add"
    }
    /// `later`: they were found a while ago, and open again from the profile.
    public static func foundSubtitle(_ list: FoundNightsList, later: Bool = false) -> String {
        if list.kept.isEmpty { return "Add one from memory. Any night counts." }
        return later ? "from your photos" : "from the last \(monthsBack) months"
    }
    public static let monthsBack = 3
    /// What Add does, over the list.
    public static let foundNote = "Added nights stay on your phone until you rank them."
    /// The found page's main button. `fromProfile`: opened again from your profile.
    public static func foundAction(_ list: FoundNightsList, fromProfile: Bool = false) -> String {
        let count = list.kept.count
        if count > 0 { return "Add \(nights(count))" }
        if fromProfile { return "Done" }
        return list.found.isEmpty ? PermissionStepsCopy.next : startFresh
    }
    public static func seeAll(_ count: Int) -> String { "See all \(count)" }
    public static let undo = "Undo"
    public static func removed(_ night: FoundNightName) -> String { "Removed \(night.spoken)" }
    public static func removeLabel(_ night: FoundNightName) -> String { "Remove \(night.spoken)" }
    public static func undoLabel(_ night: FoundNightName) -> String { "Undo, \(night.spoken)" }
    private static func nights(_ count: Int) -> String { count == 1 ? "1 night" : "\(count) nights" }

    /// The row at the bottom of your own profile after "Start fresh". Nil: no row.
    public static func pastNightsRow(_ offer: PastNightsOffer) -> (title: String, detail: String, action: String)? {
        switch offer {
        case .none: return nil
        case .notLooked: return ("Past nights in your photos", "find them whenever you like", "Take a look")
        case .waiting(let found):
            let count = found.dates.count
            return (count == 1 ? "1 night is waiting" : "\(count) nights are waiting",
                    "from your photos, whenever you like", "See them")
        }
    }
    public static let putAwayLabel = "Put away past nights"
    public static func waitingTitle(_ count: Int) -> String {
        count == 1 ? "1 night to rank" : "\(count) nights to rank"
    }
    /// Over the first of them, while no night is logged.
    public static let waitingLine = "Nothing is logged yet. Your followers can see a night once you rank it, unless you turn on Only me."
    public static let waitingDetail = "a few taps each"
    public static let waitingAction = "Rank a few"
}
