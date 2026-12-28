import Foundation

// "Only me" (docs/private-nights.md): who can see one of your nights. The server decides; what is
// here is what this phone knows about it, and the words.

/// What this phone knows about a night that isn't shared. A shared night has none (nil).
public enum NightPrivacy: String, Codable, Equatable, Sendable {
    /// Only you: the server said so, or the night has never been sent any other way.
    case onlyMe
    /// Only me was asked for a shared night still waiting to save. An earlier try may have landed,
    /// shared, with its reply lost: so it is never shown as private until the server has it so.
    case onlyMePending

    /// A waiting night's own record against the server's copy of it, once that has loaded. The
    /// server's word wins; only a request it hasn't had yet stays.
    public static func merged(kept: NightPrivacy?, server: NightPrivacy?, savedBefore: Bool) -> NightPrivacy? {
        if server == .onlyMe { return .onlyMe }
        return kept == .onlyMePending && !savedBefore ? .onlyMePending : nil
    }
}

extension AppDatabase {
    /// Who can see each night, from `other`: for a copy made before something changed there.
    public mutating func keepPrivacy(from other: AppDatabase) {
        for (id, night) in other.evenings where evenings[id] != nil { evenings[id]?.privacy = night.privacy }
    }

    /// Only the nights others can see: for anything made to be shared.
    public var withoutOnlyMe: AppDatabase {
        let mine = evenings.values.filter { $0.privacy != nil }.map(\.id)
        return mine.reduce(self) { db, id in removingNight(id, from: db) }
    }
}

/// Who else has something on a night, asked for before it is switched.
public struct OnlyMeFacts: Equatable, Sendable {
    /// First names, or usernames, of the friends tagged on it. Nil when they couldn't be read.
    public var tagged: [String]?
    public var friendsAddedTakes: Bool
    public var friendsAddedPhotos: Bool
    /// Your account is private: a friend tagged on your night only sees it if they follow you. Nil
    /// when it isn't known.
    public var isPrivateAccount: Bool?

    public init(tagged: [String]? = nil, friendsAddedTakes: Bool = false, friendsAddedPhotos: Bool = false,
                isPrivateAccount: Bool? = nil) {
        self.tagged = tagged
        self.friendsAddedTakes = friendsAddedTakes
        self.friendsAddedPhotos = friendsAddedPhotos
        self.isPrivateAccount = isPrivateAccount
    }
}

public enum OnlyMeCopy {
    public static let title = "Only me"
    /// Where it is chosen: logging a night, and Edit night.
    public static let line = "Nobody else can see this night, not even friends tagged on it."

    // MARK: Beside the date

    public static let switching = "Switching…"
    public static let waiting = "Only me once it saves"

    // MARK: Before switching

    public static func question(toOnlyMe on: Bool) -> String { on ? "Only me?" : "Share this night?" }
    public static func action(toOnlyMe on: Bool) -> String { on ? title : "Share it" }

    public static func message(toOnlyMe on: Bool, facts: OnlyMeFacts) -> String {
        on ? goingPrivate(facts) : goingShared(facts)
    }

    private static func goingPrivate(_ facts: OnlyMeFacts) -> String {
        var parts = ["Nobody else will see this night."]
        if let tagged = facts.tagged {
            if let names = names(tagged) {
                parts.append("\(names) \(tagged.count == 1 ? "is" : "are") tagged and won't see it either.")
            }
        } else {
            parts.append("Friends tagged on it won't either.")
        }
        if let added = added(facts) {
            parts.append("The \(added) friends added stay on it, and come back if you share it again.")
        }
        parts.append(sentLinks)
        return parts.joined(separator: " ")
    }

    /// A link is a copy (docs/night-link.md): one already sent keeps what it carries.
    static let sentLinks = "A link you've already sent may still show its name and places."

    private static func goingShared(_ facts: OnlyMeFacts) -> String {
        let followers = "The people who follow you will see it"
        guard facts.isPrivateAccount == false else {
            // A private account's night is only for its followers, tagged on it or not.
            return facts.tagged?.isEmpty == true ? followers + "."
                : followers + ". Friends tagged on it will too, if they follow you."
        }
        guard let tagged = facts.tagged else { return followers + ", and anyone tagged on it." }
        guard let names = names(tagged) else { return followers + "." }
        return followers + ", and so will \(names), tagged on it."
    }

    private static func added(_ facts: OnlyMeFacts) -> String? {
        switch (facts.friendsAddedTakes, facts.friendsAddedPhotos) {
        case (true, true): return "takes and photos"
        case (true, false): return "takes"
        case (false, true): return "photos"
        case (false, false): return nil
        }
    }

    /// "Sam", "Sam and Ava", "Sam, Ava and 2 more".
    static func names(_ all: [String]) -> String? {
        switch all.count {
        case 0: return nil
        case 1: return all[0]
        case 2: return "\(all[0]) and \(all[1])"
        case 3: return "\(all[0]), \(all[1]) and \(all[2])"
        default: return "\(all[0]), \(all[1]) and \(all.count - 2) more"
        }
    }

    // MARK: When it can't, or didn't

    public static let failedTitle = "That didn't switch"
    public static let stillSaving = "This night is still saving. Give it a moment, then try again."
    public static let shareOnceSaved = "This night hasn't saved yet. You can share it once it has."
    public static let notSaved = "This night isn't saved to your account, so there is nobody to hide it from."

    /// The server said no, or never heard: the night is as it was.
    public static func unchanged(toOnlyMe on: Bool) -> String {
        on ? "This night is still shared. Check your connection and try again."
           : "This night is still Only me. Check your connection and try again."
    }

    /// The reply was lost and the server couldn't be asked again.
    public static func unsure(toOnlyMe on: Bool) -> String {
        on ? "Lore couldn't check that it switched, so take this night as still shared. Try again."
           : "Lore couldn't check that it switched, so take this night as shared now."
    }
}
