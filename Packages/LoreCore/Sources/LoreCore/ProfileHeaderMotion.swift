import Foundation

// The profile's colored header card (the facelift tile: name, photo, and the nights and weeks-in-
// a-row stats) in motion, Launch 1.1 (Noah):
//
//   1. It drops in from the top of the screen each time Profile opens. With Reduce Motion it is
//      simply there, no drop (`ProfileHeaderMotion.entrance`).
//   2. When you scroll, the tile goes up with the page as it always did, and a slim copy of it
//      (name, photo, stats) comes down over the top of the page on a live blur
//      (`ProfileHeaderPin`). It is a real card over the real page, not a picture of the tile: the
//      nights scrolling under it stay visible through it, and move as you scroll.
//
// Pure: the numbers and the words. The app draws them (ProfileHeaderMotion.swift in LoreApp).
// Nothing here is data, a count of other people or a nag: it's the same name and stats the tile
// already shows (docs/emotion-guardrails.md, Profile: self-expression).

// MARK: - The drop

public enum ProfileHeaderMotion {
    public enum Entrance: Equatable, Sendable {
        /// Drops in from above the top of the screen.
        case drop
        /// Already in place, no motion.
        case still
    }

    /// How the tile arrives. Reduce Motion, or a fixed screenshot (`plays` false): in place.
    public static func entrance(reduceMotion: Bool, plays: Bool = true) -> Entrance {
        reduceMotion || !plays ? .still : .drop
    }

    /// The tile's height before it has been measured: photo, name, stats and buttons.
    public static let fallbackHeight = ProfileBannerSpec.height

    /// How far above its place the tile starts: clear of the top edge, so it comes in from
    /// off-screen, whatever its height.
    public static func startOffset(tileHeight: Double?) -> Double {
        let h = tileHeight.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? fallbackHeight
        return -(h + 24)
    }

    /// Where the tile sits: dropped (0, in place) or waiting above the screen. Reduce Motion is
    /// always in place.
    public static func offset(dropped: Bool, entrance: Entrance, tileHeight: Double?) -> Double {
        switch entrance {
        case .still: return 0
        case .drop: return dropped ? 0 : startOffset(tileHeight: tileHeight)
        }
    }

    /// Seconds between putting the tile above the screen and letting it fall, when Profile is
    /// opened again (the tab stays built between visits).
    public static let replayGap = 0.05
}

// MARK: - The slim card over the page

public enum ProfileHeaderPin {
    /// How much of the tile is still showing when the slim card starts to come in: less than the
    /// foot and half a button, so the card never comes down over Following and Edit profile while
    /// you can still tap them.
    public static let tuck = 24.0
    /// Points of scrolling the card takes to come all the way in.
    public static let ramp = 56.0
    /// The slim card starts this far down from its place and settles up into it.
    public static let slide = 14.0

    /// The scroll offset (points scrolled down from the top) the slim card starts coming in at:
    /// the tile's foot is `tuck` from the top. Never so early it shows over the stats or the buttons.
    public static func start(tileHeight: Double?) -> Double {
        let h = tileHeight.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? ProfileHeaderMotion.fallbackHeight
        return max(h - tuck, 40)
    }

    /// 0 while the tile is on screen, rising to 1 as it scrolls out from under the top. Scrolling
    /// back up lowers it again, so the card follows the page in both directions.
    public static func progress(offset: Double?, tileHeight: Double?) -> Double {
        guard let offset, offset.isFinite else { return 0 }
        let p = (offset - start(tileHeight: tileHeight)) / ramp
        return min(1, max(0, p))
    }

    /// Anything to draw.
    public static func isShown(_ progress: Double) -> Bool { progress > 0.001 }

    /// The card's drop from its place: `slide` at 0, 0 at 1. With Reduce Motion it doesn't move
    /// at all and only fades in.
    public static func yOffset(progress: Double, reduceMotion: Bool) -> Double {
        reduceMotion ? 0 : -slide * (1 - min(1, max(0, progress)))
    }

    /// "32 nights · 4 weeks in a row", the tile's own stats on one line.
    public static func statsLine(_ stats: [(value: String, label: String)]) -> String {
        stats.map { "\($0.value) \($0.label)" }.joined(separator: " · ")
    }

    /// Room under the slim card so People · Nights · Gallery stay tappable. At large text the
    /// tabs stack, and after a scroll they sit under the card unless the page leaves this gap.
    /// 0 while the card is away, or before it has been measured.
    public static func tabClearance(shown: Bool, cardHeight: Double) -> Double {
        guard shown, cardHeight.isFinite, cardHeight > 0 else { return 0 }
        return cardHeight
    }

    /// People · Nights · Gallery have reached the top of the page (`headerTop` is their top edge,
    /// measured from the page's), so from here on content passes under them. They need a solid
    /// ground then. Above that point they are part of the page and the page's own ground shows.
    public static func isPinned(headerTop: Double) -> Bool {
        headerTop.isFinite && headerTop <= 0.5
    }

    /// Room kept over a card the page scrolls to, so it lands in the middle of what shows under the
    /// pinned tabs. At the accessibility sizes the tabs stack and take a third of the screen, and the
    /// middle of the whole page was partly behind them. At the other sizes a card in the middle of
    /// the page is already clear of their one row: 0.
    public static func scrollMargin(headerHeight: Double, largeText: Bool) -> Double {
        guard largeText, headerHeight.isFinite, headerHeight > 0 else { return 0 }
        return headerHeight
    }
}
