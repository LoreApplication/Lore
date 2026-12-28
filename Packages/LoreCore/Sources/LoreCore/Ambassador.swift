import Foundation

// Lore's ambassadors: the people Noah and Ben picked. Their profile carries the Hall of Fame's gold
// seal with a pastel ring and AMBASSADOR on it, and they're told once. Only the service role gives it
// (supabase/migrations/20261229120000_ambassador_seal.sql, docs/ambassadors.md).

// MARK: - The seals' drawing

/// What differs between Lore's two seals, in their 100 x 100 box. The app draws both with the same
/// code (`SealArt`): the laurels, the north star and the ticks are the same.
public struct SealStyle: Equatable, Sendable {
    public struct Stop: Equatable, Sendable {
        public let hex: String
        public let at: Double
        public init(_ hex: String, _ at: Double) {
            self.hex = hex
            self.at = at
        }
    }

    /// The ring: its colors, where its gradient runs, and its width on the whole and the small seal.
    public let ring: [Stop]
    public let ringFrom: CirclePoint
    public let ringTo: CirclePoint
    public let ringWidth: Double
    public let smallRingWidth: Double
    public let backingOpacity: Double
    public let innerRingOpacity: Double
    public let stemOpacity: Double
    public let tickOpacity: Double
    public let compassTickOpacity: Double
    public let tickOuter: Double
    /// The arc with no ticks, in degrees clockwise from the right: the lettering's.
    public let tickGap: ClosedRange<Int>
    public let word: String
    public let letterRadius: Double
    /// Added between letters, on top of DM Mono's .6 em.
    public let letterSpace: Double
    /// The two dots either side of the word.
    public let dotRadius: Double
    public let dotDegrees: Double

    /// The Hall of Fame's gold seal, for nights.
    public static let hallOfFame = SealStyle(
        ring: [Stop("FFF0C4", 0), Stop("ECC273", 0.32), Stop("C99642", 0.68), Stop("F7D998", 1)],
        ringFrom: CirclePoint(x: 15.42, y: 11.78), ringTo: CirclePoint(x: 84.58, y: 88.22),
        ringWidth: 2.3, smallRingWidth: 5, backingOpacity: 0.94, innerRingOpacity: 0.82, stemOpacity: 0.92,
        tickOpacity: 0.78, compassTickOpacity: 0.95, tickOuter: 42.8, tickGap: 42...138,
        word: HallOfFame.title.uppercased(), letterRadius: 42.3, letterSpace: 1.05, dotRadius: 40.9, dotDegrees: 52)

    /// An ambassador's, for people: Lore's pastel ring, never the gold one.
    public static let ambassador = SealStyle(
        ring: [Stop("F9A8C9", 0), Stop("FFCBA4", 0.5), Stop("CDB4F6", 1)],
        ringFrom: CirclePoint(x: 15, y: 12), ringTo: CirclePoint(x: 85, y: 88),
        ringWidth: 3, smallRingWidth: 6, backingOpacity: 1, innerRingOpacity: 1, stemOpacity: 1,
        tickOpacity: 1, compassTickOpacity: 1, tickOuter: 42.4, tickGap: 28...152,
        word: "AMBASSADOR", letterRadius: 42.2, letterSpace: 1.6, dotRadius: 40.6, dotDegrees: 36.02)
}

// MARK: - Ambassadors

public enum Ambassador {
    /// The one line on their profile.
    public static let line = "Lore ambassador"

    public static let welcomeTitle = "You're a Lore ambassador."
    public static let welcomeText = "You were here at the start. Your seal is on your profile now."
    public static let welcomeButton = "See my profile"

    /// The seal on a profile photo, and how far past the photo's corner it reaches.
    public static let onPhoto = 22.0
    public static let overhangX = 5.0
    public static let overhangY = 3.0
    /// The seal on the welcome.
    public static let onWelcome = 228.0

    /// The whole seal only where its lettering can be read; the ring, backing and star below that.
    public static func detail(size: Double) -> HallOfFameSeal.Detail { size < 60 ? .small : .full }

    /// Whether to show the welcome: the server says it's due, and this phone hasn't shown it. The phone
    /// remembers too because telling the server can fail, and it's shown once.
    public static func showsWelcome(due: Bool, shownHere: Bool) -> Bool { due && !shownHere }

    /// The server still has to hear that this phone showed it.
    public static func owesServer(due: Bool, shownHere: Bool) -> Bool { due && shownHere }

    /// The welcome's stars (x, y, radius, opacity), on its 390 pt wide page.
    public static let stars: [(x: Double, y: Double, r: Double, o: Double)] = [
        (173, 85, 1.5, 0.8), (32, 45, 0.7, 0.55), (306, 37, 0.9, 0.35), (52, 230, 1.5, 0.35), (131, 54, 1.5, 0.35),
        (297, 71, 0.9, 0.8), (329, 306, 0.7, 0.8), (307, 211, 0.7, 0.35), (31, 293, 0.9, 0.55), (222, 81, 0.7, 0.8),
        (165, 294, 0.9, 0.35), (305, 300, 0.9, 0.55), (57, 288, 0.7, 0.8), (38, 324, 0.9, 0.55), (356, 280, 1.5, 0.55),
        (246, 307, 1.5, 0.55), (161, 135, 0.9, 0.8), (132, 49, 1.2, 0.8), (261, 183, 1.5, 0.55), (319, 45, 0.7, 0.8),
        (222, 92, 1.2, 0.35), (258, 223, 0.7, 0.8), (47, 399, 1.2, 0.55), (363, 187, 1.5, 0.8), (241, 43, 0.7, 0.55),
        (250, 364, 0.7, 0.35), (382, 367, 1.2, 0.8), (303, 356, 1.5, 0.55), (374, 205, 1.2, 0.35), (244, 189, 0.9, 0.8),
        (67, 260, 0.7, 0.35), (155, 74, 0.9, 0.55), (208, 262, 0.7, 0.35), (237, 213, 1.2, 0.35), (228, 289, 1.2, 0.8),
        (220, 191, 1.5, 0.35), (85, 50, 0.9, 0.35), (126, 345, 0.9, 0.35), (256, 433, 0.9, 0.55), (152, 10, 0.9, 0.55),
        (281, 197, 1.2, 0.35), (361, 271, 0.7, 0.55), (356, 416, 1.5, 0.55), (212, 209, 0.7, 0.55), (332, 213, 0.7, 0.35),
        (42, 114, 1.5, 0.35), (64, 182, 0.7, 0.35), (8, 298, 0.9, 0.8), (59, 194, 0.7, 0.35), (114, 322, 1.5, 0.35),
        (332, 137, 1.2, 0.8), (194, 250, 0.7, 0.35), (257, 246, 1.5, 0.55), (167, 51, 0.9, 0.35), (183, 387, 1.2, 0.55),
        (362, 90, 0.7, 0.35), (278, 193, 0.9, 0.8), (286, 21, 1.2, 0.8), (54, 364, 1.2, 0.8), (195, 93, 1.2, 0.35),
        (280, 285, 1.2, 0.8), (122, 321, 0.9, 0.35), (213, 386, 0.9, 0.35), (273, 260, 1.2, 0.8), (22, 22, 1.2, 0.55),
        (140, 107, 1.2, 0.55), (378, 186, 1.2, 0.35), (120, 60, 0.9, 0.55), (108, 180, 0.9, 0.55), (327, 320, 0.7, 0.55),
    ]
}
