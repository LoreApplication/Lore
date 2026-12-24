import Foundation

// Reactions without stickers (Dec 19 2026, Ben's pick: "Faces + words"). The heart and its count
// become a reaction: you pick one word for a friend's night, and the card shows the faces of who
// reacted and what they said ("Sam Legendary · Jo Take me next time"). Never a count, never a
// sticker. One reaction per person per night (`night_likes`, one row each, now with a `kind`;
// every like from before is a Legendary). Picking your word again takes it back.
//
// "I was there" is offered only to people tagged on the night, so nobody can say they were part
// of a night they weren't on (Noah, Dec 19). It doesn't add anyone to the night either.
// Hall of Fame isn't a reaction: it's the owner's own mark (`HallOfFame`).

public enum ReactionKind: String, CaseIterable, Codable, Sendable {
    case legendary
    case there
    case next

    /// The word, as the tray and the card show it.
    public var word: String {
        switch self {
        case .legendary: return "Legendary"
        case .there: return "I was there"
        case .next: return "Take me next time"
        }
    }

    /// From the server's `night_likes.kind`. A row from before the column (nil) is a Legendary;
    /// a kind this build doesn't know is nil (left out).
    public init?(server: String?) {
        guard let server else { self = .legendary; return }
        self.init(rawValue: server)
    }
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

/// What the card shows under a night: up to 3 faces, then who said what.
public struct ReactionSummary: Equatable, Sendable {
    /// Newest first, at most `Reactions.facesMax`.
    public let faces: [NightReaction]
    /// "Sam Legendary · Jo Take me next time", then " and others" past `Reactions.namedMax`.
    /// "You" for your own. Empty when nobody reacted.
    public let line: String
    /// "Sam: Legendary. Jo: Take me next time. And others."
    public let spoken: String

    public var isEmpty: Bool { faces.isEmpty }
}

public enum Reactions {
    public static let facesMax = 3
    public static let namedMax = 2

    /// The words the tray offers. "I was there" only to people tagged on the night.
    public static func trayKinds(viewerTagged: Bool) -> [ReactionKind] {
        viewerTagged ? [.legendary, .there, .next] : [.legendary, .next]
    }

    /// The reaction after tapping `picked` in the tray: the same word again takes it back.
    public static func toggled(current: ReactionKind?, picked: ReactionKind) -> ReactionKind? {
        current == picked ? nil : picked
    }

    /// The card's faces and words. `reactions` newest first; blocked people and people without
    /// a name are left out (yours always shows, as "You"). Each person once.
    public static func summary(_ reactions: [NightReaction], viewerId: String?,
                               blockedIds: Set<String> = []) -> ReactionSummary {
        let blocked = Set(blockedIds.map { $0.lowercased() })
        let me = viewerId?.lowercased()
        var seen = Set<String>()
        var shown: [NightReaction] = []
        for r in reactions {
            let id = r.userId.lowercased()
            let isMe = id == me
            let named = !r.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard isMe || (named && !blocked.contains(id)), seen.insert(id).inserted else { continue }
            shown.append(r)
        }
        guard !shown.isEmpty else { return ReactionSummary(faces: [], line: "", spoken: "") }
        func who(_ r: NightReaction) -> String { r.userId.lowercased() == me ? "You" : r.name }
        let named = shown.prefix(namedMax)
        var line = named.map { "\(who($0)) \($0.kind.word)" }.joined(separator: " · ")
        var spoken = named.map { "\(who($0)): \($0.kind.word)." }.joined(separator: " ")
        if shown.count > namedMax {
            line += " and others"
            spoken += " And others."
        }
        return ReactionSummary(faces: Array(shown.prefix(facesMax)), line: line, spoken: spoken)
    }

    /// The tray button's VoiceOver label: "React", or "Your reaction: Legendary".
    public static func buttonLabel(mine: ReactionKind?) -> String {
        mine.map { "Your reaction: \($0.word)" } ?? "React"
    }

    /// The words beside the two buttons while they have nothing else to show, so neither is a bare
    /// icon or a "0". Your own reaction's words need the row, so "Comment" gives way to them.
    public static let react = "React"
    public static let comment = "Comment"

    public static let saveFailed = "Couldn't save your reaction. Try again."
}
