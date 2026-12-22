import Foundation

// What the Profile shows for badges: names, medal inks, symbols, which badges appear and in
// what order, and the captions. Pure logic, so it is tested in LoreCoreTests.

/// A tier's medal inks as 0xRRGGBB: the light and dark ends of the disc's shading, the mid
/// tone between them, and the ink the kind's symbol is drawn in. Five pastels, one hue per tier
/// (peach, lavender-grey, butter, mint, baby blue), so the tiers are easy to tell apart. `ink`
/// is a deep shade of the same hue that reads at 4.5:1 or more on every part of the disc
/// (light, mid and dark), which `BadgeDisplayTests` checks. The tile's words are never in these
/// colors: the tier name and count use Theme's text colors.
public struct BadgeMetal: Equatable {
    public let light: UInt32
    public let mid: UInt32
    public let dark: UInt32
    public let ink: UInt32

    public init(light: UInt32, mid: UInt32, dark: UInt32, ink: UInt32) {
        self.light = light
        self.mid = mid
        self.dark = dark
        self.ink = ink
    }
}

extension BadgeTier {
    /// "Bronze" through "Diamond".
    public var displayName: String {
        switch self {
        case .bronze: return "Bronze"
        case .silver: return "Silver"
        case .gold: return "Gold"
        case .platinum: return "Platinum"
        case .diamond: return "Diamond"
        }
    }

    /// The medal inks on a light surface. Same as `metal(darkMode: false)`.
    public var metal: BadgeMetal { metal(darkMode: false) }

    /// The medal inks for light or dark mode. In dark mode each pastel is a little deeper, so
    /// the disc doesn't glare on the dark surface, and its ink is darker to keep 4.5:1.
    public func metal(darkMode: Bool) -> BadgeMetal {
        switch (self, darkMode) {
        // Soft peach / apricot.
        case (.bronze, false): return BadgeMetal(light: 0xFFE2CC, mid: 0xF7BD94, dark: 0xE39C6C, ink: 0x5A2A0C)
        case (.bronze, true): return BadgeMetal(light: 0xF5CAA8, mid: 0xE6A378, dark: 0xC9834F, ink: 0x40200A)
        // Cool lavender-grey.
        case (.silver, false): return BadgeMetal(light: 0xF2EEF6, mid: 0xD8CFE2, dark: 0xB3A8C4, ink: 0x34304A)
        case (.silver, true): return BadgeMetal(light: 0xDED6EA, mid: 0xBCB1CE, dark: 0x998DAE, ink: 0x26223A)
        // Butter yellow.
        case (.gold, false): return BadgeMetal(light: 0xFFF5C4, mid: 0xF8DF80, dark: 0xE0BF50, ink: 0x4F3B06)
        case (.gold, true): return BadgeMetal(light: 0xF6E39C, mid: 0xE8C85C, dark: 0xC9A636, ink: 0x3A2B04)
        // Mint / seafoam.
        case (.platinum, false): return BadgeMetal(light: 0xDCF6EA, mid: 0xA8E3CA, dark: 0x79C8A8, ink: 0x154536)
        case (.platinum, true): return BadgeMetal(light: 0xBDEBD7, mid: 0x8CD4B6, dark: 0x5FB491, ink: 0x0D3427)
        // Baby blue.
        case (.diamond, false): return BadgeMetal(light: 0xDCEEFF, mid: 0x9FCBF7, dark: 0x74ABEA, ink: 0x1C3168)
        case (.diamond, true): return BadgeMetal(light: 0xC2DFFB, mid: 0x87BCF0, dark: 0x5E95D8, ink: 0x122454)
        }
    }

    /// The tier above this one, or nil at Diamond.
    public var next: BadgeTier? { BadgeTier(rawValue: rawValue + 1) }
}

extension BadgeKind {
    /// The badge's name, in sentence case.
    public var displayName: String {
        switch self {
        case .regular: return "Regular"
        case .critic: return "Critic"
        case .explorer: return "Explorer"
        case .onARoll: return "On a roll"
        case .nightOwl: return "Night owl"
        // Friends you tagged. Not "Regulars": the Regular badge is nights logged.
        case .crew: return "Familiar faces"
        case .loyal: return "Loyal"
        case .bigNight: return "Big night"
        case .storyteller: return "Storyteller"
        case .weekendWarrior: return "Weekend warrior"
        case .weeknightHero: return "Weeknight hero"
        case .earlyBird: return "Early bird"
        case .plusOne: return "Plus one"
        case .dayTripper: return "Day tripper"
        case .trailblazer: return "Trailblazer"
        case .tastemaker: return "Tastemaker"
        }
    }

    /// SF Symbol drawn on the medal. Outline style, one per kind.
    public var symbol: String {
        switch self {
        case .regular: return "book.closed"           // nights logged
        case .critic: return "list.number"            // stops ranked
        case .explorer: return "map"                  // neighborhoods
        case .onARoll: return "flame"                 // weeks in a row
        case .nightOwl: return "moon.stars"           // stops after midnight
        case .crew: return "person.3"                 // friends tagged
        case .loyal: return "heart"
        case .bigNight: return "sparkles"             // nights with 5+ stops
        case .storyteller: return "photo.on.rectangle" // nights with a photo
        case .weekendWarrior: return "calendar"
        case .weeknightHero: return "briefcase"
        case .earlyBird: return "sunrise"
        case .plusOne: return "tag"
        case .dayTripper: return "car"
        case .trailblazer: return "flag"
        case .tastemaker: return "star"
        }
    }

    /// Position in `BadgeKind.launch`, or nil for a kind the app doesn't show yet.
    public var launchIndex: Int? { BadgeKind.launch.firstIndex(of: self) }
}

extension BadgeProgress {
    /// One `my_badge_progress()` row. Nil for a kind this build doesn't know (the server may
    /// add kinds before the app does). The server sends tier 0 below Bronze, which becomes nil.
    public init?(serverKind: String, value: Int, tier: Int?, nextThreshold: Int?) {
        guard let kind = BadgeKind(rawValue: serverKind) else { return nil }
        self.init(kind: kind, value: value,
                  tier: tier.flatMap { BadgeTier(rawValue: $0) },
                  nextThreshold: nextThreshold)
    }

    /// How much more is needed for the next tier. Nil at Diamond, below Bronze, or when the
    /// server's numbers don't leave anything to go.
    public var remainingToNext: Int? {
        guard tier?.next != nil, let next = nextThreshold, next > value else { return nil }
        return next - value
    }

    /// "12 to Platinum". At Diamond there is nothing left to climb, so it shows the badge's
    /// count instead ("150"). Nil below Bronze, or when the server's numbers leave nothing to show.
    public var progressCaption: String? {
        guard let tier = tier else { return nil }
        if tier == .diamond { return "\(value)" }
        guard let remaining = remainingToNext, let nextTier = tier.next else { return nil }
        return "\(remaining) to \(nextTier.displayName)"
    }

    /// What VoiceOver reads for the whole tile: "Critic, Gold. 12 to Platinum."
    public var accessibilityLabel: String {
        let head = "\(kind.displayName), \(tier?.displayName ?? "not earned yet")."
        guard let caption = progressCaption else { return head }
        return "\(head) \(caption)."
    }
}

public enum BadgeShelf {
    /// The badges the Profile shows: launch kinds the user holds a tier in, highest tier first,
    /// then in launch order. Empty means the section stays hidden. If a kind comes back twice,
    /// the higher tier wins.
    public static func earned(_ rows: [BadgeProgress]) -> [BadgeProgress] {
        var best: [BadgeKind: BadgeProgress] = [:]
        for row in rows where row.kind.isShownAtLaunch {
            guard let tier = row.tier else { continue }
            if let held = best[row.kind]?.tier, held >= tier { continue }
            best[row.kind] = row
        }
        return best.values.sorted { a, b in
            let ta = a.tier?.rawValue ?? 0, tb = b.tier?.rawValue ?? 0
            if ta != tb { return ta > tb }
            return (a.kind.launchIndex ?? Int.max) < (b.kind.launchIndex ?? Int.max)
        }
    }
}

/// The colour behind a person's initial when they have no photo: one of five muted inks, picked
/// from their id, so the same person looks the same on every screen.
public enum FaceColor {
    public static let inks: [UInt32] = [0x5E4B7E, 0x7A5A2E, 0x3F6B5A, 0x7A3B4A, 0x3F5A7A]

    /// "u:<id>" and a bare id, in either case, give the same colour.
    public static func ink(for id: String) -> UInt32 {
        var key = id.lowercased()
        if key.hasPrefix("u:") { key.removeFirst(2) }
        let sum = key.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return inks[sum % inks.count]
    }
}

/// WCAG contrast and CIE color difference for 0xRRGGBB colors, so tests can check that badge
/// inks are readable and that the tiers look different.
public enum ColorMath {
    /// WCAG 2 relative luminance, 0 (black) to 1 (white).
    public static func relativeLuminance(_ hex: UInt32) -> Double {
        func channel(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel((hex >> 16) & 0xFF) + 0.7152 * channel((hex >> 8) & 0xFF)
            + 0.0722 * channel(hex & 0xFF)
    }

    /// WCAG 2 contrast ratio, 1 to 21, in either order.
    public static func contrastRatio(_ a: UInt32, _ b: UInt32) -> Double {
        let la = relativeLuminance(a), lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// The near-black and the white an initial can be drawn in on a coloured circle.
    public static let darkInk: UInt32 = 0x1A1614
    public static let lightInk: UInt32 = 0xFFFFFF

    /// Whichever of `lightInk` and `darkInk` reads better on `ground`. Between them no ground gets
    /// less than 4:1, and the app's face colours and both accents get 4.5:1 or more.
    public static func ink(on ground: UInt32) -> UInt32 {
        contrastRatio(lightInk, ground) >= contrastRatio(darkInk, ground) ? lightInk : darkInk
    }

    /// CIELAB (D65) of an sRGB color: lightness 0...100, then a and b.
    public static func lab(_ hex: UInt32) -> (l: Double, a: Double, b: Double) {
        func linear(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear((hex >> 16) & 0xFF), g = linear((hex >> 8) & 0xFF), bl = linear(hex & 0xFF)
        let x = (0.4124 * r + 0.3576 * g + 0.1805 * bl) / 0.95047
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * bl
        let z = (0.0193 * r + 0.1192 * g + 0.9505 * bl) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? pow(t, 1.0 / 3) : 7.787 * t + 16.0 / 116 }
        let fx = f(x), fy = f(y), fz = f(z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    /// CIE76 color difference (ΔE*ab). About 2 is just noticeable; 20 or more is a clearly
    /// different color.
    public static func deltaE(_ a: UInt32, _ b: UInt32) -> Double {
        let p = lab(a), q = lab(b)
        return ((p.l - q.l) * (p.l - q.l) + (p.a - q.a) * (p.a - q.a) + (p.b - q.b) * (p.b - q.b)).squareRoot()
    }

    /// Hue angle in CIELAB, 0..<360 degrees.
    public static func hue(_ hex: UInt32) -> Double {
        let c = lab(hex)
        let h = atan2(c.b, c.a) * 180 / .pi
        return h < 0 ? h + 360 : h
    }
}
