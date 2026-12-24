import Foundation

/// The filter App Review 1.2 asks for on what people write to each other: slurs and telling someone to
/// hurt themselves are turned away before they're posted, in comments, usernames, names and bios.
/// Swearing is fine. Everything else is what Report and Block are for.
///
/// Whole words only, so a place or a surname that happens to contain one is never caught.
public enum PostFilter {
    /// What the form says. Everything typed stays where it is.
    public static let refusal = "That has a word Lore doesn't allow. Change it and try again."

    /// ROT13, so nobody has to read them here.
    private static let words: Set<String> = Set([
        "avttre", "avttn", "snttbg", "snt", "xvxr", "fcvp",
        "puvax", "tbbx", "jrgonpx", "genaal", "ergneq", "enturnq",
        "gbjryurnq", "cnxv", "xlf",
    ].map { PostFilter.rot13($0) })
    private static let phrases = ["kill yourself", "kill urself"]

    public static func allows(_ texts: String?...) -> Bool {
        texts.compactMap { $0 }.allSatisfy { !isRefused($0) }
    }

    private static func isRefused(_ text: String) -> Bool {
        let found = plain(text).split(whereSeparator: { !("a"..."z").contains($0) }).map(String.init)
        if found.contains(where: { words.contains($0) || ($0.hasSuffix("s") && words.contains(String($0.dropLast()))) }) {
            return true
        }
        let line = " " + found.joined(separator: " ") + " "
        return phrases.contains { line.contains(" \($0) ") }
    }

    /// Lowercased, accents off, and the usual stand-ins for letters read as the letters.
    private static func plain(_ text: String) -> String {
        let swaps: [Character: Character] = ["0": "o", "1": "i", "!": "i", "3": "e", "4": "a", "@": "a", "5": "s", "$": "s"]
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                  locale: Locale(identifier: "en_US")).lowercased()
        return String(folded.map { swaps[$0] ?? $0 })
    }

    static func rot13(_ word: String) -> String {
        String(String.UnicodeScalarView(word.unicodeScalars.map { c -> Unicode.Scalar in
            guard ("a"..."z").contains(c) else { return c }
            return Unicode.Scalar(UInt8((c.value - 97 + 13) % 26 + 97))
        }))
    }
}
