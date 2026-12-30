import Foundation

// Reactions as stars (Noah and Ben, Dec 29 2026), in place of the words from Dec 19. You pick one of
// five for a friend's night, and it joins the constellation in that night's sky (`Constellation`).
// Their names are only ever spoken, by VoiceOver. Never a count. One reaction per person per night
// (`night_likes`, one row each, with a `kind`). Picking yours again takes it back.
//
// Hall of Fame isn't a reaction: it's the owner's own mark (`HallOfFame`).

/// The raw value is `night_likes.kind` (20261229172000_star_reactions.sql).
public enum ReactionKind: String, Sendable {
    case shootingStar = "shooting_star"
    case northStar = "north_star"
    case planet
    case eclipse
    case supernova
    /// One a newer Lore added: it's still their star, drawn plain. Never offered or sent.
    case other

    /// What you can pick, in order.
    public static let five: [ReactionKind] = [.shootingStar, .northStar, .planet, .eclipse, .supernova]

    /// Its name, for VoiceOver.
    public var spoken: String {
        switch self {
        case .shootingStar: return "Shooting star"
        case .northStar: return "North Star"
        case .planet: return "Ringed planet"
        case .eclipse: return "Eclipse"
        case .supernova: return "Supernova"
        case .other: return "Star"
        }
    }

    /// From the server's `night_likes.kind`. The words Lore 1.0 saved are read as the star nearest
    /// them, and a plain like (nil) was a Legendary. Never nil: everyone who reacted has a star.
    public init(server: String?) {
        switch server {
        case nil, "legendary": self = .supernova
        case "next": self = .shootingStar
        case "there": self = .eclipse
        case let kind?: self = ReactionKind(rawValue: kind) ?? .other
        }
    }

    /// What is saved. A supernova goes as `legendary`, which is what it was: every server takes it,
    /// and friends still on 1.0.1 see it.
    public var saved: String { self == .supernova || self == .other ? "legendary" : rawValue }

    /// What a server that doesn't know the new stars yet saves for one. The card shows it too, so
    /// you never see a star that nobody else does.
    public static let standIn = ReactionKind.supernova
}

/// One person's reaction to a night.
public struct NightReaction: Equatable, Sendable {
    public let userId: String
    /// First name or username. Empty when the profile can't be read.
    public let name: String
    public let avatarURL: String?
    public let kind: ReactionKind

    public init(userId: String, name: String, avatarURL: String? = nil, kind: ReactionKind) {
        self.userId = userId
        self.name = name
        self.avatarURL = avatarURL
        self.kind = kind
    }
}

public enum Reactions {
    /// How many names the line has, and how many VoiceOver reads.
    public static let namedMax = 3
    public static let spokenMax = 10

    /// The reaction after tapping `picked`: the same one again takes it back.
    public static func toggled(current: ReactionKind?, picked: ReactionKind) -> ReactionKind? {
        current == picked ? nil : picked
    }

    /// Whose stars show, newest first, each person once. Blocked people and people without a name are
    /// left out; yours always shows, as "You".
    public static func shown(_ reactions: [NightReaction], viewerId: String?,
                             blockedIds: Set<String> = []) -> [NightReaction] {
        let blocked = Set(blockedIds.map { $0.lowercased() })
        let me = viewerId?.lowercased()
        var seen = Set<String>()
        return reactions.compactMap { r in
            let id = r.userId.lowercased()
            let isMe = id == me
            let named = !r.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard isMe || (named && !blocked.contains(id)), seen.insert(id).inserted else { return nil }
            return isMe ? NightReaction(userId: r.userId, name: "You", avatarURL: r.avatarURL, kind: r.kind) : r
        }
    }

    /// Under a night: "You, Jo and Mia reacted", "You, Jo, Mia and others reacted". Nil for nobody.
    public static func line(_ shown: [NightReaction]) -> String? {
        guard !shown.isEmpty else { return nil }
        var names = shown.prefix(namedMax).map(\.name)
        if shown.count > namedMax { names.append("others") }
        let last = names.removeLast()
        return (names.isEmpty ? last : names.joined(separator: ", ") + " and " + last) + " reacted"
    }

    /// "Jo: North Star. Mia: Shooting star. And others."
    public static func spoken(_ shown: [NightReaction]) -> String {
        shown.prefix(spokenMax).map { "\($0.name): \($0.kind.spoken)." }.joined(separator: " ")
            + (shown.count > spokenMax ? " And others." : "")
    }

    /// The button's VoiceOver label: "React", or "Your reaction: Supernova".
    public static func buttonLabel(mine: ReactionKind?) -> String {
        mine.map { "Your reaction: \($0.spoken)" } ?? react
    }

    /// The words beside the two buttons while they have nothing else to show, so neither is a bare
    /// icon or a "0". "Comment" gives way once you've reacted.
    public static let react = "React"
    public static let comment = "Comment"

    public static let saveFailed = "Couldn't save your reaction. Try again."
}
