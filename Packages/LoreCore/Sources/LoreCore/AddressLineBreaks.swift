import Foundation

/// Where a one-value field's text (an email, a username, a phone number) ends a line when it
/// has to wrap at accessibility text sizes. The text itself is never changed: this only picks
/// the line ends, and the field lays its lines out to end there.
///
/// - A line may end after "@", ".", a space, and, before the "@" (the username part, or the
///   whole value when there's no "@"), after "_" or "-".
/// - The break after "@" wins whenever it fits, so "maya.f@email.com" reads "maya.f@" /
///   "email.com" rather than "maya.f@email." / "com".
/// - Otherwise a line takes as many whole pieces as fit.
/// - A piece wider than the whole line is broken between characters, inside that piece only.
/// - No line is a single character when it can be helped ("maya.f@email.co" / "m" was the
///   round-11 bug), and no line ends with a lone character left for the next.
public enum AddressLineBreaks {

    /// The end (exclusive) of the line that starts at `start`, as an index into `text`.
    /// `fits` answers whether `text[range]` fits on one line; trailing spaces are left out of
    /// the range it's asked about, as they hang past the line's end.
    public static func lineEnd(_ text: [Character], from start: Int, fits: (Range<Int>) -> Bool) -> Int {
        let count = text.count
        guard start < count else { return count }
        func lineFits(_ end: Int) -> Bool { fits(trimmingTrailingSpaces(text, start..<end)) }
        if lineFits(count) || count - start < 3 { return count }

        let at = text.lastIndex(of: "@")
        var afterAt: Int?
        var best: Int?
        // A line ending at `end` (exclusive): at least two characters, and never leaving one
        // character alone for the last line.
        for end in (start + 2)..<count where count - end != 1 {
            let last = text[end - 1]
            let usernamePart = at.map { end - 1 < $0 } ?? true
            let canBreak = last == "@" || last == "." || last.isWhitespace
                || (usernamePart && (last == "_" || last == "-"))
            guard canBreak, lineFits(end) else { continue }
            if last == "@" { afterAt = end }
            best = end
        }
        if let afterAt { return afterAt }
        if let best { return best }

        // No piece fits: as many characters as fit, but not leaving a single one behind.
        var end = start + 1
        while end < count, lineFits(end + 1) { end += 1 }
        if count - end == 1, end - start > 2 { end -= 1 }
        return end
    }

    /// Every line of `text`, in order. Joined, they are exactly `text`.
    public static func lines(_ text: [Character], fits: (Range<Int>) -> Bool) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        while start < text.count {
            let end = max(start + 1, lineEnd(text, from: start, fits: fits))
            lines.append(start..<end)
            start = end
        }
        return lines
    }

    private static func trimmingTrailingSpaces(_ text: [Character], _ range: Range<Int>) -> Range<Int> {
        var end = range.upperBound
        while end > range.lowerBound + 1, text[end - 1].isWhitespace { end -= 1 }
        return range.lowerBound..<end
    }
}
