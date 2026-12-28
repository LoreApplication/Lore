import Foundation

// MARK: - First run for someone a friend's night brought
//
// Noah and Ben, Dec 28 2026: they came for the night, so the night opens as soon as their account exists.
// First run's steps (Make it yours, photos, contacts and the rest) follow once they've closed it.
// When it can't open (gone, Only me, a private account's, no connection) one line says so and the steps
// start as usual: never a spinner, never a page with nothing on it.

/// When first run's steps start for someone who came for a night. The app looks every `beat` seconds.
public struct NightFirst: Equatable, Sendable {
    public static let beat = 0.4
    /// The longest anyone waits for the night before the steps start without it.
    public static let patience = 8.0
    /// How long nothing has to be up. Between the night and what it opens (ranking it, Edit night) one
    /// sheet closes before the next comes up.
    static let rest = 0.8

    /// What the app sees now.
    public struct Now: Equatable, Sendable {
        /// The night's page or sheet is up.
        public var nightIsUp = false
        /// Anything else is up, or about to be.
        public var isBusy = false
        /// The night is still being claimed, looked up or opened.
        public var isOnItsWay = false
        /// The server answered: there's no night to show.
        public var isGone = false
        /// No answer (offline, say). It opens after the steps instead.
        public var couldNotAsk = false

        public init(nightIsUp: Bool = false, isBusy: Bool = false, isOnItsWay: Bool = false,
                    isGone: Bool = false, couldNotAsk: Bool = false) {
            self.nightIsUp = nightIsUp
            self.isBusy = isBusy
            self.isOnItsWay = isOnItsWay
            self.isGone = isGone
            self.couldNotAsk = couldNotAsk
        }
    }

    public enum Step: Equatable, Sendable {
        case wait
        /// The steps start, after this line if there is one.
        case start(line: String?)
    }

    public private(set) var hasSeenNight = false
    private var waited = 0.0
    private var calm = 0.0

    public init() {}

    public mutating func tick(_ now: Now, seconds: Double = NightFirst.beat) -> Step {
        if now.nightIsUp { hasSeenNight = true }
        guard !now.nightIsUp, !now.isBusy else {
            calm = 0
            return .wait
        }
        if !hasSeenNight {
            if now.isGone { return .start(line: Self.goneLine) }
            if now.couldNotAsk { return .start(line: Self.laterLine) }
            if now.isOnItsWay {
                calm = 0
                waited += seconds
                return waited < Self.patience ? .wait : .start(line: Self.laterLine)
            }
        }
        calm += seconds
        return calm + 0.001 < Self.rest ? .wait : .start(line: nil)
    }

    /// Deleted, Only me, a block, or a private account's: which one isn't said.
    public static let goneLine = "That night isn't available to you right now."
    public static let laterLine = "Couldn't open the night yet. Lore tries again after these steps."
}

/// Where first run ends.
public enum FirstRunEnding: Equatable, Sendable {
    /// A friend's night that hasn't opened yet.
    case friendsNight
    /// January 1 to 7: building New Year's Eve.
    case newYearsEve(String)
    /// Your profile, with the nights added from your photos over it, to rank.
    case nightsToRank
    case profile

    /// - nightWaits: a friend's night is still to open.
    /// - seenNight: the date of the friend's night they saw first. When that was New Year's Eve, they
    ///   aren't sent to build a second one. The feed's card still offers it.
    public static func at(nightWaits: Bool, newYearsEve: String?, seenNight: String?, hasNightsToRank: Bool) -> FirstRunEnding {
        if nightWaits { return .friendsNight }
        if let newYearsEve, newYearsEve != seenNight { return .newYearsEve(newYearsEve) }
        return hasNightsToRank ? .nightsToRank : .profile
    }
}

// MARK: - Who can follow you

/// Sign-up's one question about privacy. The rules are docs/who-can-see-what.md's.
public enum FollowRule: CaseIterable, Equatable, Sendable {
    /// Picked already (Ben, Dec 28 2026). What a new account is on the server.
    case anyone
    /// Settings' Private account.
    case approved

    public var isPrivate: Bool { self == .approved }
    public init(isPrivate: Bool) { self = isPrivate ? .approved : .anyone }
}

public enum FollowRuleCopy {
    public static let title = "Who can follow you?"
    public static let line = "Followers see the nights you share. Change this anytime in Settings > Who can see what."

    public static func name(_ rule: FollowRule) -> String {
        switch rule {
        case .anyone: return "Anyone on Lore"
        case .approved: return "People you approve"
        }
    }

    public static func detail(_ rule: FollowRule) -> String {
        switch rule {
        case .anyone: return "They can follow you without asking."
        case .approved: return "People ask first, and you say yes or no."
        }
    }

    public static let saving = "Saving…"
    public static let tryAgain = "Try again"
    public static let goOn = "Go on for now"

    /// "People you approve" isn't known to be on the server. May, not can: the answer may be what got lost.
    public static let notPrivateYet = "This isn't saved yet. Until it is, anyone on Lore may be able to follow you. Lore keeps trying."
    /// The same, away from the question: over the feed and in Settings.
    public static let notPrivateYetElsewhere = "\u{201C}People you approve\u{201D} isn't saved yet. Until it is, anyone on Lore may be able to follow you. Lore keeps trying."
    /// Back to "Anyone on Lore", not saved. Nothing retries it.
    public static let notOpenYet = "Couldn't save this. New followers may still need your OK."
    /// An account from before, on a new phone, with no answer about it.
    public static let unknown = "Couldn't check your setting. It stays as it is unless you pick one."
}
