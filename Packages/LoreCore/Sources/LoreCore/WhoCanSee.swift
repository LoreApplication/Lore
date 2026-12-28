import Foundation

// Who can see what, in words. The rules are the server's; docs/who-can-see-what.md has the table they
// come from, and supabase/tests/who_can_see_what.sql holds the server to it.
//
// - A night: its owner's followers. On an account anyone can follow, the people on it too. On a
//   private account, someone on it only if they follow its owner.
// - Being on someone's night: everyone who can see that night, whatever your own account is. Its link
//   names you too, unless your account is private.
//
// Every line has to be true whatever the phone knows. What isn't known (`nil`) gets words that are
// true either way.

/// Where one of your nights stands, for the line that says who can see it.
public enum NightStanding: Equatable, Sendable {
    /// The server said so, or it has never been sent any other way.
    case onlyMe
    /// Only me, asked for on a shared night still waiting to save.
    case onlyMeWaiting
    /// On its way to Only me or back.
    case switching
    /// `saved` false: still waiting to reach the server.
    case shared(saved: Bool)

    /// What a tap on the line asks for: Only me, or shared again. Nil while there's nothing to ask.
    public var tapAsksForOnlyMe: Bool? {
        switch self {
        case .onlyMe: return false
        case .shared: return true
        case .onlyMeWaiting, .switching: return nil
        }
    }
}

public enum NightAudience {
    /// The line on your night's page and on Edit night.
    /// - isPrivateAccount: nil until the server has said.
    /// - tagged: first names of the friends on Lore the server has on it. Nil when that isn't known.
    ///   Never someone who isn't on Lore: they can't see it yet.
    public static func line(_ standing: NightStanding, isPrivateAccount: Bool?, tagged: [String]?) -> String {
        switch standing {
        case .onlyMe: return "Only you can see this."
        case .onlyMeWaiting: return OnlyMeCopy.waiting
        case .switching: return OnlyMeCopy.switching
        case .shared(saved: false): return "Your followers can see this once it saves."
        case .shared(saved: true):
            let names = (tagged ?? []).filter { !$0.isEmpty }
            switch isPrivateAccount {
            case .none: return "Your followers can see this."
            case .some(true):
                return names.isEmpty ? "Your followers can see this."
                    : "Your followers can see this. Friends on it can too, if they follow you."
            case .some(false):
                guard let who = OnlyMeCopy.names(names) else { return "Your followers can see this." }
                return "Your followers\(names.count == 1 ? " and" : ",") \(who) can see this."
            }
        }
    }

    /// Beside the line, when a tap can switch it.
    public static let change = "Change"

    /// Beside the Only me switch on a night being logged: nothing has been sent yet.
    public static func logLine(onlyMe: Bool, isPrivateAccount: Bool?) -> String {
        if onlyMe { return OnlyMeCopy.line }
        return isPrivateAccount == false ? "Your followers will see this night. So will friends on Lore you add to it."
                                         : "Your followers will see this night."
    }
}

/// Being on a night someone else logged.
public enum OnFriendsNight {
    /// - owner: whose night it is; nil or empty when there's no name to say.
    /// - myAccountIsPrivate: a night's link never names a private account. Nil until known.
    public static func line(owner: String?, myAccountIsPrivate: Bool?) -> String {
        let followers = possessiveName(owner ?? "") + " followers"
        return myAccountIsPrivate == false
            ? "\(followers), and anyone with this night's link, can see you were there."
            : "\(followers) can see you were there."
    }

    /// The same words as in the •••.
    public static let leave = "Leave this night"

    // MARK: The list in Settings

    public static let listTitle = "Nights you're on"
    public static let empty = "When someone adds you to their night, it shows up here."
    public static let failed = "Couldn't load these. Check your connection and try again."
    /// Its owner's account is private and you don't follow them: you can't open it, but you can leave.
    public static let unseen = "A night you can't open"

    /// "Added by Sam · Dec 20". `date` nil: the night can't be read, so its date isn't known.
    public static func detail(owner: String?, date: String?) -> String {
        let name = owner?.trimmingCharacters(in: .whitespaces) ?? ""
        return [name.isEmpty ? nil : "Added by \(name)", date].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

/// Settings > Privacy > Who can see what: a short answer for each, over its control.
public enum WhoCanSeeCopy {
    public static let title = "Who can see what"

    public static let nightsTitle = "Your nights"
    /// Someone who signs up from your invite follows you without asking (`redeem_invite`), so it says so.
    /// Once a migration makes them ask on a private account, take "unless…" out.
    public static func nights(isPrivateAccount: Bool?) -> String {
        let who: String
        switch isPrivateAccount {
        case .some(true):
            who = "Your followers can see your nights. New followers need your OK, unless they join Lore with your invite."
        case .some(false):
            who = "Anyone on Lore can follow you and see your nights. Friends you add to a night can see that one too."
        case .none:
            who = "Your followers can see your nights."
        }
        return who + " A night set to Only me is just for you."
    }

    public static let taggedTitle = "Being on someone's night"
    public static func tagged(isPrivateAccount: Bool?) -> String {
        let who: String
        switch isPrivateAccount {
        case .some(true): who = "their followers can see you were there, even though your account is private."
        case .some(false): who = "their followers, and anyone with its link, can see you were there."
        case .none: who = "their followers can see you were there."
        }
        return "When someone adds you to a night they share, \(who) You can take yourself off."
    }

    public static let profileTitle = "Your profile"
    /// Badges go with the account: a private one's are for its followers (`badges_can_view`).
    public static func profile(isPrivateAccount: Bool?) -> String {
        let what = isPrivateAccount == false ? "bio, taste tags and badges" : "bio and taste tags"
        return "Anyone on Lore can see your name, username, photo, \(what), except people you block."
    }

    public static let linksTitle = "Links you share"
    /// `clip_night` and `NightLink`: what a night's link shows.
    public static let links = "Anyone with a night's link can see its name, date, cover photo, stops and who was there. Private accounts aren't named. Only you can make a link to your night, and never while it's Only me."

    public static let exploreTitle = "Explore"
    /// `explore_people`: a private account never counts, whatever the switch says.
    /// - counts: the Anonymous trends switch; nil while it isn't known.
    public static func explore(isPrivateAccount: Bool?, counts: Bool?) -> String {
        let base = "Popular spots are counted from people's nights and never name anyone."
        switch (isPrivateAccount, counts) {
        case (.some(true), .some(true)):
            return base + " Private accounts don't count. Turn this off and friends won't see your Top % either."
        case (.some(true), .some(false)):
            return base + " Private accounts don't count, and friends don't see your Top %."
        case (.some(true), .none): return base + " Private accounts don't count."
        case (_, .some(true)):
            return base + " Turn this off and yours won't count, and friends won't see your Top %."
        case (_, .some(false)): return base + " Yours don't count, and friends don't see your Top %."
        case (_, .none): return base
        }
    }

    /// Hidden from your people is kept on this phone and changes nothing anyone else sees.
    public static let hiddenNote = "Hiding someone only changes Your people on this phone. Anyone who can see a night still sees who was there."
}
