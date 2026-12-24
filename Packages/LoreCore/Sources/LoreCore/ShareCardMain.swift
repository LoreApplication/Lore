import Foundation

// The share card's Main photo is the night's cover (bug 7). These are the editor's rules for
// keeping it that way, and the covers kept on the phone so Share knows the chosen cover offline.

/// The share editor's rules for slot 1 (the Main photo).
public enum ShareCardMain {
    /// The photos the editor's starting picks are made from: every photo that downloaded, plus
    /// the cover even when it hasn't (yet). The cover keeps slot 1 while it loads, so the card
    /// never quietly opens with a different Main.
    public static func startingCandidates(urls: [String], loaded: Set<String>, cover: String?) -> [String] {
        urls.filter { loaded.contains($0) || $0 == cover }
    }

    /// Whether Share and Save have to wait: slot 1 holds a photo whose image isn't here yet. The
    /// card skips a picked photo with no image, so it would draw slot 2 as the Main.
    public static func mainIsWaiting(main: String?, loaded: Set<String>) -> Bool {
        guard let main else { return false }
        return !loaded.contains(main)
    }

    /// Whether Share waits for the night's photos: they're still loading and the card's own isn't here
    /// yet. Not once the person has taken the photo off (`leftOff`).
    public static func photosAreComing(loading: Bool, leftOff: Bool, main: String?, loaded: Set<String>) -> Bool {
        guard loading, !leftOff else { return false }
        guard let main else { return true }
        return !loaded.contains(main)
    }

    /// What to do instead of waiting for the photo card's photo: another one, or none.
    public static func wayOut(hasOthers: Bool) -> String {
        hasOthers ? "Or tap another photo to use that one." : "Or tap the photo below to share without it."
    }

    /// The photo that just took slot 1, or nil when slot 1 didn't change. Make main and the
    /// arrows both put a photo there, and either one saves it as the cover.
    public static func newMain(before: String?, after: String?) -> String? {
        guard let after, after != before else { return nil }
        return after
    }

    /// Seconds before each new try at a cover that didn't download (`attempt` 0 is the first
    /// retry): quick at first, then every 10 s for as long as the editor is open.
    public static func coverRetryDelay(attempt: Int) -> Double {
        let quick: [Double] = [1, 2, 4, 8]
        return quick.indices.contains(attempt) ? quick[attempt] : 10
    }
}

/// The signed-in user's chosen covers as the server last confirmed them (`CoverChoices.confirmed`),
/// kept on the phone across launches. Share then opens with the chosen cover even when covers
/// can't be loaded (offline). It belongs to one account and is dropped on log out.
public struct SavedCovers: Codable, Equatable, Sendable {
    public let userId: String
    /// Chosen photo id by night id, both lowercased.
    public let covers: [String: String]

    public init(userId: String, covers: [String: String]) {
        self.userId = userId
        self.covers = covers
    }

    /// The covers, when they're `userId`'s. Someone else's (or nobody signed in) gets none.
    public func covers(for userId: String?) -> [String: String] {
        guard let me = NightCover.key(userId), NightCover.key(self.userId) == me else { return [:] }
        return covers
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    public static func decode(_ data: Data?) -> SavedCovers? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(SavedCovers.self, from: data)
    }
}
