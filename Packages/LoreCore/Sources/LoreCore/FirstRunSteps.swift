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

public enum FirstRunCopy {
    public static let namePrompt = "What do your friends call you?"
    public static let namePlaceholder = "Your name"
    public static let continueAction = "Continue"
    public static let styleTitle = "Make it yours"
    public static let styleAction = "Looks good"
    public static let nightsTitle = "Find your nights"
    public static let nightsSubtitle = "Lore reads when and where your photos were taken, on this phone. Nothing is uploaded."
    public static let nightsAction = "Find my nights"
    public static let needsATake = "Needs a take"
    public static let nightsLaterTitle = "Without photos"
    public static let nightsLaterSubtitle = "You'd add past nights one at a time."
    public static let nightsLaterRows: [(title: String, detail: String)] = [
        ("No past nights found for you", "Lore finds them from when and where you took photos."),
        ("Fewer stops filled in", "Photos help Lore name the bar."),
    ]

    public static func foundTitle(_ count: Int) -> String {
        switch count {
        case 0: return "No nights yet"
        case 1: return "We found 1 night"
        default: return "We found \(count) nights"
        }
    }
    public static func foundSubtitle(_ count: Int) -> String {
        count == 0 ? "Your next one will be the first." : "from the last \(monthsBack) months"
    }
    public static let monthsBack = 3
    public static let foundNote = "They're kept on this phone, marked Needs a take. Friends see one once you rank it."
    public static func addAll(_ count: Int) -> String {
        count == 1 ? "Add it" : "Add all \(count)"
    }
    public static func waitingTitle(_ count: Int) -> String {
        count == 1 ? "1 night needs a take" : "\(count) nights need a take"
    }
    public static let waitingDetail = "one take, two picks"
    public static let waitingAction = "Rank a few"
}
