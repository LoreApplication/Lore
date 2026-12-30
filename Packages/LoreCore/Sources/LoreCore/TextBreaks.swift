import Foundation

/// Where a username or an email address may wrap, so it breaks cleanly instead of being cut
/// short or hyphenated mid-word at large text sizes.
///
/// Text wraps at spaces, and a handle or address has none, so a long one either got cut to
/// "alexandra_mont…" or hyphenated ("montgom-ery"). `wrappable` marks break points with a
/// zero-width space (U+200B), which draws as nothing and adds no hyphen:
/// - after each `_`, `.`, `@`, `-` and `+` inside a word ("alexandra_|montgomery",
///   "maya.|fernandez@|example.|com"). Not after a leading one ("@sam" stays together) or a
///   trailing one.
/// - between every character of a run longer than `longRun` characters, so even a long name
///   with no separators wraps without a hyphen at the largest sizes.
///
/// The text itself doesn't change: `plain` takes the marks back out, for copying and for
/// VoiceOver.
public enum TextBreaks {
    public static let zeroWidthSpace: Character = "\u{200B}"
    /// Characters a line may end after.
    public static let separators: Set<Character> = ["_", ".", "@", "-", "+"]
    /// A run of characters longer than this, with no separator, may break anywhere. Ten fits
    /// on one line at the largest accessibility size on an iPhone.
    public static let longRun = 10

    public static func wrappable(_ text: String, longRun: Int = TextBreaks.longRun) -> String {
        var out = ""
        out.reserveCapacity(text.count * 2)
        let chars = Array(text)
        var run: [Character] = []

        func flushRun() {
            if run.count > longRun {
                for (i, c) in run.enumerated() {
                    if i > 0 { out.append(zeroWidthSpace) }
                    out.append(c)
                }
            } else {
                out.append(contentsOf: run)
            }
            run.removeAll(keepingCapacity: true)
        }

        for (i, c) in chars.enumerated() {
            if c.isWhitespace || c == zeroWidthSpace {
                flushRun()
                out.append(c)
            } else if separators.contains(c) {
                flushRun()
                out.append(c)
                // Only inside a word: something before it, and a letter (not another
                // separator, a space or the end) after it.
                let hasBefore = i > 0 && !chars[i - 1].isWhitespace
                let next = i + 1 < chars.count ? chars[i + 1] : nil
                if hasBefore, let next, !next.isWhitespace, !separators.contains(next),
                   next != zeroWidthSpace {
                    out.append(zeroWidthSpace)
                }
            } else {
                run.append(c)
            }
        }
        flushRun()
        return out
    }

    /// The pieces of a person's name a line can't end inside: its words, with a hyphenated word
    /// split after each hyphen ("Montgomery-", "Whitfield"). A column at least as wide as the
    /// widest one never breaks the name mid-word.
    public static func nameParts(_ name: String) -> [String] {
        var parts: [String] = []
        for word in name.split(whereSeparator: \.isWhitespace) {
            var part = ""
            for c in word {
                part.append(c)
                if c == "-" {
                    parts.append(part)
                    part = ""
                }
            }
            if !part.isEmpty { parts.append(part) }
        }
        return parts
    }

    /// The text without the break marks `wrappable` added.
    public static func plain(_ text: String) -> String {
        text.filter { $0 != zeroWidthSpace }
    }
}

/// WCAG 2 contrast between two colors, from their sRGB components (0...1).
/// AA asks for 4.5:1 for text and 3:1 for large text and icons.
public enum Contrast {
    public static func relativeLuminance(red: Double, green: Double, blue: Double) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    public static func ratio(_ a: (red: Double, green: Double, blue: Double),
                             _ b: (red: Double, green: Double, blue: Double)) -> Double {
        let la = relativeLuminance(red: a.red, green: a.green, blue: a.blue)
        let lb = relativeLuminance(red: b.red, green: b.green, blue: b.blue)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Same, from 0xRRGGBB values.
    public static func ratio(hex a: UInt32, _ b: UInt32) -> Double {
        ratio(components(a), components(b))
    }

    public static func components(_ hex: UInt32) -> (red: Double, green: Double, blue: Double) {
        (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }
}
