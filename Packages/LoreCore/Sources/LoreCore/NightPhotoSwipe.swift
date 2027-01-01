import Foundation

/// A swipe across a feed card's photo, through all of the night's (`LaunchFlags.feedPhotoSwipe`). Pure: where
/// the photos are under the finger, and which one it settles on. It ends at the last photo, it doesn't go round.
public enum NightPhotoSwipe {
    /// Past this much of the photo's width, or this fast (points a second), it goes on to the next one.
    static let share = 0.35
    static let fast = 250.0

    /// Mostly sideways, or the feed scrolls.
    public static func begins(x: Double, y: Double) -> Bool { abs(x) > abs(y) * 1.2 }

    /// The photo it settles on. `moved` and `speed` are the finger's, to the right positive. One swipe is one photo.
    public static func settles(from index: Int, of count: Int, moved: Double, speed: Double, width: Double) -> Int {
        guard count > 0, width > 0 else { return 0 }
        let here = clamped(index, of: count)
        // A quick flick back means back, however far it had gone.
        let way: Int
        if abs(speed) >= fast {
            way = speed * moved > 0 ? (speed < 0 ? 1 : -1) : 0
        } else {
            way = abs(moved) >= width * share ? (moved < 0 ? 1 : -1) : 0
        }
        return clamped(here + way, of: count)
    }

    /// How far the photos are moved under the finger: with it, and a third as far past either end.
    public static func offset(_ moved: Double, at index: Int, of count: Int, width: Double) -> Double {
        let held = max(-width, min(width, moved))
        let isPastAnEnd = (held > 0 && index <= 0) || (held < 0 && index >= count - 1)
        return isPastAnEnd ? held / 3 : held
    }

    /// The photos that are loaded: this one and the one each side.
    public static func near(_ index: Int, of count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let here = clamped(index, of: count)
        return Array(max(0, here - 1)...min(count - 1, here + 1))
    }

    /// Photos can be taken off a night while its card is up.
    public static func clamped(_ index: Int, of count: Int) -> Int { max(0, min(count - 1, index)) }

    /// "2 of 5", on the photo and for VoiceOver.
    public static func place(_ index: Int, of count: Int) -> String { "\(clamped(index, of: count) + 1) of \(count)" }
}
