import Foundation

// Apple's own "Enjoying Lore?" star prompt, asked at most once per version, right after you log a
// night and only once you have a few. Everyone who gets there is asked, whatever they think of Lore,
// and nothing is offered for it (App Store guideline 5.6.1). Apple decides whether it really shows
// (three times a year at most) and people can turn it off for every app in iOS Settings.

public enum RatingAsk {
    /// How many of your own nights before it asks: enough to have ranked nights against each other.
    public static let nightsBeforeAsking = 3

    /// True when a night was just logged and it's time to ask.
    /// - ownNights: your nights, with the one just logged.
    /// - lastAskedVersion: the app version it last asked on, on this phone.
    /// - somethingElseDue: What's New is waiting for the same calm moment, which goes first.
    public static func isDue(ownNights: Int, version: String, lastAskedVersion: String?,
                             somethingElseDue: Bool) -> Bool {
        ownNights >= nightsBeforeAsking && !version.isEmpty && version != lastAskedVersion && !somethingElseDue
    }
}
