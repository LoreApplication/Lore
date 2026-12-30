import Foundation

/// Your own letter circle, wherever you see yourself (Noah, Dec 29 2026: "we should encourage people to
/// add a profile picture"): a small plus and a tap that opens the photo picker. Only you see it.
public enum OwnFace {
    /// `isKnown`: the profile has loaded. Until then it may well have a photo, so nothing asks.
    /// `tapIsFree`: a tap there does nothing else.
    public static func asksForPhoto(isKnown: Bool, url: String?, hasPhotoOnPhone: Bool, tapIsFree: Bool = true) -> Bool {
        isKnown && tapIsFree && !hasPhotoOnPhone && !avatarHasPhoto(url)
    }

    /// Storage will never take this file (too big, or not a picture it accepts), so trying again is no
    /// use. Anything else, a lost connection or an old session, is worth another try.
    public static func isRefusedForGood(status: Int) -> Bool { status == 413 || status == 415 }
}
