import Foundation

// The facelift's pure pieces (Dec 19 mockups: People web, the navs, core memory). Nothing on
// screen uses them yet: the app's `Facelift` tokens and building blocks (LoreApp/Facelift/) turn
// them into colors, faces and haptics once Ben's picks land. They live here, Foundation only, so
// the contrast, the face tone pick, the initials and the haptic plans are checked by unit tests.

// MARK: - Colors

/// One translucent color as light-mode and dark-mode sRGB hex values, each with its own opacity.
public struct TranslucentPair: Equatable, Sendable {
    public let light: UInt32
    public let lightOpacity: Double
    public let dark: UInt32
    public let darkOpacity: Double
    public init(light: UInt32, lightOpacity: Double, dark: UInt32, darkOpacity: Double) {
        self.light = light
        self.lightOpacity = lightOpacity
        self.dark = dark
        self.darkOpacity = darkOpacity
    }
}

/// One stop of a gradient: a hex value and where it sits, 0 to 1.
public struct GradientStop: Equatable, Sendable {
    public let hex: UInt32
    public let location: Double
    public init(_ hex: UInt32, at location: Double) {
        self.hex = hex
        self.location = location
    }
}

/// The facelift's hex values, copied from the mockups' CSS (`#phone` and `#phone.light`).
/// Separate from `Palette`, which the current screens use, so nothing changes until a screen
/// opts in.
public enum FaceliftPalette {
    // Grounds: the page, cards on it, and fills inside a card (chips, round buttons).
    public static let background = ColorPair(light: 0xFFFFFF, dark: 0x141312)   // --bg
    public static let card = ColorPair(light: 0xF6F4F1, dark: 0x1F1D1B)         // --card
    public static let fill = ColorPair(light: 0xEEEBE7, dark: 0x2B2826)         // --fill

    /// Hairlines between rows.
    public static let line = ColorPair(light: 0xE4E0DC, dark: 0x2D2A27)         // --line

    // Text levels.
    public static let text = ColorPair(light: 0x1A1614, dark: 0xF3EEE6)         // --text
    public static let textSecondary = ColorPair(light: 0x6B635C, dark: 0x9E968E) // --text2

    /// Ink on the pastel gradient. The same in both modes, because the gradient doesn't flip.
    public static let ink: UInt32 = 0x1A1614                                   // --ink

    // Translucent chrome.
    /// A card's 1 pt edge (`--glassline`).
    public static let glassLine = TranslucentPair(light: 0x000000, lightOpacity: 0.08,
                                                  dark: 0xFFFFFF, darkOpacity: 0.10)
    /// A toast or floating sheet behind a blur (`--glass`).
    public static let glass = TranslucentPair(light: 0xFFFFFF, lightOpacity: 0.82,
                                              dark: 0x18161C, darkOpacity: 0.72)
    /// A bar behind a blur, such as the status bar over a scrolled page (`--chrome`).
    public static let chrome = TranslucentPair(light: 0xFFFFFF, lightOpacity: 0.90,
                                               dark: 0x12100E, darkOpacity: 0.88)

    /// The one accent: the pastel gradient (`--g`), pink to peach to lilac at 120 degrees. The
    /// same in both modes. Fills under `ink` (pills, the log button).
    public static let pastel: [GradientStop] = [
        GradientStop(0xF9A8C9, at: 0), GradientStop(0xFFCBA4, at: 0.52), GradientStop(0xCDB4F6, at: 1),
    ]
    /// The glowing period's stops (`--gd`). Dark mode is the pastel; light mode is deeper so a
    /// 4 to 6 pt dot still shows on white.
    public static let markDark: [GradientStop] = [
        GradientStop(0xF9A8C9, at: 0), GradientStop(0xFFCBA4, at: 0.55), GradientStop(0xCDB4F6, at: 1),
    ]
    public static let markLight: [GradientStop] = [
        GradientStop(0xEC6C9F, at: 0), GradientStop(0xF2925A, at: 0.55), GradientStop(0x9A7BE3, at: 1),
    ]
    /// The period's glow (`--dglow`).
    public static let markGlow = TranslucentPair(light: 0xEC6C9F, lightOpacity: 0.42,
                                                 dark: 0xF9A8C9, darkOpacity: 0.75)
    /// Gradient text (`.gt`): the pastel in dark mode, these deeper stops on a light page.
    public static let gradientTextLight: [GradientStop] = [
        GradientStop(0xD4578E, at: 0), GradientStop(0xD9773A, at: 0.52), GradientStop(0x8B62D6, at: 1),
    ]

    // The bottom nav (the Orbit pick, nav round 2: `--bar`, `--on`, `--off`).
    /// A planet that isn't the tab you're on.
    public static let navBar = ColorPair(light: 0xF2EFEB, dark: 0x22201E)       // --bar
    /// The tab you're on: its planet's fill and its label.
    public static let navOn = ColorPair(light: 0x1A1614, dark: 0xF6F1EA)        // --on
    /// The other tabs' icons and labels. The mockup's light value, 0x7A716A, was 4.17:1 on the
    /// planet's fill; this is `textSecondary`'s light value, 5.1:1 there and 5.9:1 on white.
    /// Dark is the mockup's.
    public static let navOff = ColorPair(light: 0x6B635C, dark: 0x958C84)       // --off, deepened
    /// A planet's 1 pt edge (`--barline`).
    public static let navBarLine = TranslucentPair(light: 0x1A1614, lightOpacity: 0.08,
                                                   dark: 0xFFFFFF, darkOpacity: 0.07)
    /// A planet's shadow (`--barsh`).
    public static let navShadow = TranslucentPair(light: 0x3C2828, lightOpacity: 0.18,
                                                  dark: 0x000000, darkOpacity: 0.5)

    /// The initial on a matte face (`.fc` color).
    public static let faceInk: UInt32 = 0xFFF8F1
    /// Matte face tones, warm and muted, for a person without a profile photo. The mockups' eight
    /// (`MPAL`), with two deepened a touch so the initial clears 3:1: 0xC4835E became 0xC2805A and
    /// 0xBB9553 became 0xB08946. `FaceTone` picks one per person.
    public static let faceTones: [UInt32] = [
        0xC2805A, 0x8E7DB6, 0x6F977D, 0x6F88AA, 0xC27C93, 0xB08946, 0x5F9095, 0xBC7272,
    ]
}

// MARK: - Faces

/// Which matte tone a face gets: the same person always gets the same tone, on every device and
/// every launch. Keyed by the account id when there is one, so a rename keeps the color, else by
/// the name (someone not on Lore yet). Swift's `hashValue` changes per launch, so this hashes the
/// key's UTF-8 bytes with 32-bit FNV-1a.
public enum FaceTone {
    /// "u:<id>" when the id isn't blank (the key `personFaceColor` uses today), else
    /// "n:<name>" with the name trimmed, lowercased and its spaces collapsed.
    public static func key(id: String?, name: String) -> String {
        if let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return "u:" + id.lowercased()
        }
        let words = name.lowercased().split(whereSeparator: { $0.isWhitespace })
        return "n:" + words.joined(separator: " ")
    }

    /// 32-bit FNV-1a of the UTF-8 bytes.
    public static func stableHash(_ s: String) -> UInt32 {
        var h: UInt32 = 2_166_136_261
        for byte in s.utf8 {
            h ^= UInt32(byte)
            h = h &* 16_777_619
        }
        return h
    }

    /// The tone's index in a palette of `count` tones (0 when `count` is 0 or less).
    public static func index(id: String?, name: String, count: Int = FaceliftPalette.faceTones.count) -> Int {
        guard count > 0 else { return 0 }
        return Int(stableHash(key(id: id, name: name)) % UInt32(count))
    }

    /// The tone itself, from `FaceliftPalette.faceTones`.
    public static func tone(id: String?, name: String) -> UInt32 {
        FaceliftPalette.faceTones[index(id: id, name: name)]
    }
}

/// The one letter on a face without a photo.
public enum FaceInitial {
    /// The first letter of the name in any script ("Ben Wilson" is "B", "ノア" is "ノ", "نوح" is
    /// "ن"), uppercased when that stays one letter ("ß" stays "ß", not "SS"). Emoji, "@" and
    /// punctuation are skipped, so "🎉 Sam" is "S". With no letter, the first digit. With neither
    /// (an empty or emoji-only name) it is "", and the face shows its tone alone.
    public static func of(_ name: String) -> String {
        guard let ch = name.first(where: { $0.isLetter }) ?? name.first(where: { $0.isNumber }) else {
            return ""
        }
        let upper = String(ch).uppercased()
        return upper.count == 1 ? upper : String(ch)
    }
}

// MARK: - Haptics

/// A haptic the facelift plays, named for its moment. The mockups' tags: the tab is "selection",
/// Log is "medium, then soft", a face landing on the web is "soft", the rank chip is "rigid",
/// opening a card is "light", Save is "success", and a reveal is rising taps, then "success".
public enum FaceliftHapticMoment: Equatable, Sendable {
    /// A bottom-nav tab.
    case tab
    /// The log button: medium, then soft.
    case logTap
    /// Opening a card or a night.
    case open
    /// A chip that flips or stamps (the rank chip).
    case chip
    /// A face landing on the people web.
    case faceLanded
    /// A save or send that worked.
    case saved
    /// A reveal: rising taps, then success. `intensity` (0 to 1) only adds taps and strength to
    /// the build-up; every reveal ends on the same success, so a quieter night still lands warm.
    case reveal(intensity: Double)
    /// A night going into your Hall of Fame: three rising soft taps, then success (the mockup's
    /// reward pattern).
    case hallOfFame
    /// Moving from one thing to the next: a swipe from card to card, a filter.
    case selection
    /// Something you asked for didn't work, and the screen says so.
    case failed
}

public enum FaceliftImpactStyle: String, Equatable, Sendable {
    case light, medium, heavy, soft, rigid
}

/// What one step plays. The app maps these to UIKit's feedback generators.
public enum FaceliftHapticKind: Equatable, Sendable {
    /// `UISelectionFeedbackGenerator`.
    case selection
    /// `UIImpactFeedbackGenerator(style:)` at `intensity` (0 to 1).
    case impact(FaceliftImpactStyle, intensity: Double)
    /// `UINotificationFeedbackGenerator`, `.success`.
    case success
    /// `UINotificationFeedbackGenerator`, `.error`.
    case error
}

/// One step of a haptic, `delay` seconds after the moment starts.
public struct FaceliftHapticStep: Equatable, Sendable {
    public let kind: FaceliftHapticKind
    public let delay: Double
    public init(_ kind: FaceliftHapticKind, after delay: Double = 0) {
        self.kind = kind
        self.delay = delay
    }
}

public enum FaceliftHapticPlan {
    /// Seconds between the steps of a pattern.
    public static let stepGap = 0.08
    /// The reveal's taps: at least 1, at most `maxRevealTaps`.
    public static let maxRevealTaps = 3

    /// `x` limited to 0...1; NaN counts as 0.
    public static func clampedIntensity(_ x: Double) -> Double {
        guard !x.isNaN else { return 0 }
        return min(1, max(0, x))
    }

    /// How many rising taps a reveal of `intensity` gets before its success: 1 at 0, 2 at 0.5,
    /// 3 at 1.
    public static func revealTaps(intensity: Double) -> Int {
        let i = clampedIntensity(intensity)
        return min(maxRevealTaps, 1 + Int((i * Double(maxRevealTaps - 1)).rounded()))
    }

    /// Whether Log a night's sun opening plays its own medium-then-soft pair. Opened from the
    /// nav's sun (+), the nav already played `.logTap` the moment it was tapped, so the opening
    /// stays quiet (one pair, not four taps). From any other way in, the opening plays its pair.
    public static func sunOpeningPlaysOwnHaptics(openedFromNavSun: Bool) -> Bool {
        !openedFromNavSun
    }

    /// The steps for `moment`, or none when haptics are off (`enabled` false).
    public static func steps(for moment: FaceliftHapticMoment, enabled: Bool) -> [FaceliftHapticStep] {
        guard enabled else { return [] }
        switch moment {
        case .tab:
            return [FaceliftHapticStep(.selection)]
        case .logTap:
            return [FaceliftHapticStep(.impact(.medium, intensity: 1)),
                    FaceliftHapticStep(.impact(.soft, intensity: 1), after: stepGap)]
        case .open:
            return [FaceliftHapticStep(.impact(.light, intensity: 1))]
        case .chip:
            return [FaceliftHapticStep(.impact(.rigid, intensity: 1))]
        case .faceLanded:
            return [FaceliftHapticStep(.impact(.soft, intensity: 1))]
        case .saved:
            return [FaceliftHapticStep(.success)]
        case .reveal(let raw):
            let i = clampedIntensity(raw)
            let n = revealTaps(intensity: i)
            // Each tap a little stronger than the last: from half strength up to 0.5 + 0.5 * i.
            var out = (0..<n).map { k -> FaceliftHapticStep in
                let strength = 0.5 + 0.5 * i * Double(k + 1) / Double(n)
                return FaceliftHapticStep(.impact(.light, intensity: strength), after: Double(k) * stepGap)
            }
            out.append(FaceliftHapticStep(.success, after: Double(n) * stepGap))
            return out
        case .hallOfFame:
            return [FaceliftHapticStep(.impact(.soft, intensity: 0.4)),
                    FaceliftHapticStep(.impact(.soft, intensity: 0.6), after: 0.06),
                    FaceliftHapticStep(.impact(.soft, intensity: 0.8), after: 0.12),
                    FaceliftHapticStep(.success, after: 0.2)]
        case .selection:
            return [FaceliftHapticStep(.selection)]
        case .failed:
            return [FaceliftHapticStep(.error)]
        }
    }

    /// What an action answers with as it's tapped, before the server does: the plus's own medium,
    /// then soft for a yes (react, save, follow, add someone), a light tick for taking it back or a no.
    public static func answer(adds: Bool) -> FaceliftHapticMoment { adds ? .logTap : .selection }

    /// Whether a screen's failure line changing from `old` to `new` plays `.failed`: when a line
    /// shows up or says something new. Clearing it, or the same line again, plays nothing.
    public static func playsFailure(old: String?, new: String?) -> Bool {
        let next = new?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !next.isEmpty && next != (old?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }
}

// MARK: - Grain

/// The fine grain laid over the gradient and the faces (the mockups' `feTurbulence` noise): a
/// square of alpha values for a black dot pattern, the same every time for the same seed.
public enum FaceliftGrain {
    /// The tile's side, in pixels. It repeats, so it only has to be big enough not to show.
    public static let side = 64
    /// The strongest dot's alpha, 0 to 255 (the mockup's 0.7).
    public static let maxAlpha: UInt8 = 178

    /// `side * side` alpha values, row by row, from a fixed xorshift sequence.
    public static func alphas(side: Int = FaceliftGrain.side, seed: UInt32 = 0x9E37_79B9) -> [UInt8] {
        guard side > 0 else { return [] }
        var state = seed == 0 ? 0x9E37_79B9 : seed
        return (0..<(side * side)).map { _ in
            state ^= state << 13
            state ^= state >> 17
            state ^= state << 5
            return UInt8(UInt32(maxAlpha) * (state & 0xFF) / 255)
        }
    }
}
