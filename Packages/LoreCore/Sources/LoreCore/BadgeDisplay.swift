import Foundation

// What the Profile shows for badges: names, medal inks, symbols, which badges appear and in
// what order, and the captions. Pure logic, so it is tested in LoreCoreTests.

/// A tier's three medal inks as 0xRRGGBB: the light and dark ends of the disc's shading and
/// the mid tone between them (also the rim). The symbol is drawn in `dark`, which reads at
/// 3.9 to 5.7:1 on `mid`. Same values as the badge design (`gen_badges5.py`, METAL).
/// A medal is artwork with fixed colors, like the share card, so these do not change in dark mode.
public struct BadgeMetal: Equatable {
    public let light: UInt32
    public let mid: UInt32
    public let dark: UInt32

    public init(light: UInt32, mid: UInt32, dark: UInt32) {
        self.light = light
        self.mid = mid
        self.dark = dark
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

    public var metal: BadgeMetal {
        switch self {
        case .bronze: return BadgeMetal(light: 0xEBC7A5, mid: 0xC98E5E, dark: 0x5E3214)
        case .silver: return BadgeMetal(light: 0xEEF0F2, mid: 0xB9BEC4, dark: 0x3E444C)
        case .gold: return BadgeMetal(light: 0xF6DE8F, mid: 0xD4A73A, dark: 0x5A410A)
        case .platinum: return BadgeMetal(light: 0xEEF3F4, mid: 0xBFCDD2, dark: 0x344B52)
        case .diamond: return BadgeMetal(light: 0xE6F4FC, mid: 0x9CCBEA, dark: 0x164A70)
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
        case .crew: return "Crew"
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
