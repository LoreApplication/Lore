import Foundation

/// Swipe down to close a night or a photo (`LaunchFlags.swipeDownCloses`; Noah, Jan 1 2027). When a drag
/// starts to close, when letting go closes, and how a photo looks on the way. The distances are the profile
/// photo's (`AvatarViewerGesture`), so every photo in Lore lets go at the same place.
public enum SwipeDownClose {
    /// How much more down than sideways a drag has to be. Anything flatter turns the page or swipes a row.
    public static let steepness = 1.2
    /// How far ahead a flick is looked at, in seconds.
    static let flick = 0.2
    /// Moving back up this fast (points a second) as it's let go means you changed your mind.
    static let backUp = 200.0

    /// Whether a drag moving this way starts to close. `atTop`: everything that scrolls under the finger is
    /// at its top. `held`: something there would be lost (a delete on its way, a plan being made).
    public static func begins(velocityX: Double, velocityY: Double, atTop: Bool, held: Bool) -> Bool {
        atTop && !held && velocityY > 0 && velocityY > abs(velocityX) * steepness
    }

    /// Whether a scroll view is at its top. One whose content fits always is.
    public static func isAtTop(offset: Double, topInset: Double, content: Double, height: Double) -> Bool {
        content <= height + 1 || offset <= -topInset + 1
    }

    /// Whether letting go here closes: far enough, or flicked hard enough, and not on the way back up.
    public static func closes(distance: Double, velocity: Double) -> Bool {
        guard distance > 0, velocity > -backUp else { return false }
        return AvatarViewerGesture.shouldDismiss(translationY: distance, predictedEndY: distance + velocity * flick,
                                                 zoom: AvatarViewerGesture.minZoom)
    }

    /// A pulled photo's size: 85% at 300 points, never smaller.
    public static func scale(distance: Double) -> Double {
        max(0.85, 1 - max(0, distance) / 2000)
    }

    /// The words and buttons over a photo are gone by 100 points.
    public static func wordsOpacity(distance: Double) -> Double {
        max(0, 1 - max(0, distance) / 100)
    }
}
