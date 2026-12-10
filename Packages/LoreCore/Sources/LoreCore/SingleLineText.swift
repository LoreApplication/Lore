import Foundation

/// Flattens the text of a single-value field (a night's name, who it was with) onto one line:
/// every line break becomes a space, and leading and trailing whitespace is trimmed.
///
/// A run of line breaks (CRLF, a blank line) and any spaces or tabs around it collapse to one
/// space, so pasted multi-line text reads as one line. Spaces elsewhere stay as typed.
/// Used live by `AppTextField` (only once a line break gets in, so typing a trailing space
/// still works) and again on save, so a value sent to the server never contains a newline.
public func singleLineText(_ text: String) -> String {
    var out = ""
    var pendingBreak = false
    for ch in text {
        if ch.isNewline {
            // "\n", "\r", "\r\n" (one Character), U+2028 and the like.
            pendingBreak = true
            while let last = out.last, last.isWhitespace { out.removeLast() }
        } else if pendingBreak && ch.isWhitespace {
            continue
        } else {
            if pendingBreak {
                out.append(" ")
                pendingBreak = false
            }
            out.append(ch)
        }
    }
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// True when `new` is `old` with one line break typed into it: the Return key in a
/// vertical-axis text field (which inserts a newline instead of submitting), as opposed to
/// pasted text. `AppTextField` drops the break and dismisses the keyboard for a Return.
public func isReturnKeyPress(old: String, new: String) -> Bool {
    let chars = Array(new)
    guard chars.count == old.count + 1 else { return false }
    for (i, ch) in chars.enumerated() where ch.isNewline {
        var rest = chars
        rest.remove(at: i)
        if String(rest) == old { return true }
    }
    return false
}
