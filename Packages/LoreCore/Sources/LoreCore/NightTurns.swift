import Foundation

// A night's top photos taking turns: on the card in the middle of the feed and at the top of the
// night's page, up to three photos fade into one another. The app draws it (NightBriefCard.swift,
// NightPhotosSection.swift); when it moves, what is next and which card it is are here.

public enum NightTurns {
    /// The most photos that take turns.
    public static let most = 3
    /// How long each photo is up, and how long the fade to the next takes.
    public static let hold = 4.0
    public static let fade = 1.0
    /// How long the feed rests on a card before it moves, so a scroll past starts nothing.
    public static let settle = 0.6
    /// How long the route takes to draw itself on the card's map.
    public static let draw = 1.8

    /// The photos that take turns: the owner's picks when there are two or more (`NightCover.picked`),
    /// else the first three of the night's photos in the order it shows them (cover first).
    public static func photos(_ shown: [String], picked: [String] = []) -> [String] {
        let picks = picked.filter(shown.contains)
        return Array((picks.count > 1 ? picks : shown).prefix(most))
    }

    /// A tap on a photo while picking: it goes last, or comes off and the rest move up. Nothing more
    /// goes in once three are picked.
    public static func toggled(_ id: String, in picks: [String]) -> [String] {
        if picks.contains(id) { return picks.filter { $0 != id } }
        return picks.count < most ? picks + [id] : picks
    }

    /// The photo after `index`, back to the first after the last. Nil when there is nothing to turn to.
    public static func next(after index: Int, of count: Int) -> Int? {
        count > 1 ? (max(0, index) + 1) % count : nil
    }

    /// Whether a photo may change by itself. Low Power Mode, Reduce Motion, VoiceOver, screenshots and
    /// tests hold it still, as does being out of sight.
    public static func moves(inSight: Bool, still: Bool, reduceMotion: Bool, lowPower: Bool, voiceOver: Bool) -> Bool {
        inSight && !still && !reduceMotion && !lowPower && !voiceOver
    }

    // MARK: Which card

    /// The least of a card that has to be on the screen for it to move.
    static let leastSeen = 0.7
    /// Cards are measured in steps this big, so a scroll isn't followed point by point.
    static let step = 24.0

    /// How far a card's middle is from the screen's, or nil when not enough of it is on the screen.
    public static func distance(top: Double, bottom: Double, screen: Double) -> Double? {
        let height = bottom - top
        guard height > 0, screen > 0,
              min(bottom, screen) - max(top, 0) >= min(height, screen) * leastSeen else { return nil }
        return (abs((top + bottom) / 2 - screen / 2) / step).rounded() * step
    }

    /// The card nearest the middle. `current` keeps its turn against one just as near.
    public static func nearest(_ cards: [String: Double], current: String? = nil) -> String? {
        cards.min { a, b in
            if a.value != b.value { return a.value < b.value }
            if a.key == current || b.key == current { return a.key == current }
            return a.key < b.key
        }?.key
    }
}
