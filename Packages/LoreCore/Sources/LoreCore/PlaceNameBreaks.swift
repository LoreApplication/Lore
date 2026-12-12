import Foundation

/// A place name for display, with each number kept on the same line as the word before it:
/// "Los Tacos No. 1" becomes "Los Tacos No.\u{00A0}1", so a wrapped line never leaves the "1"
/// alone on the next line. Also "Pier 57", "Bar #1" and "No. # 3". A number is a run of digits,
/// optionally after "#", that isn't the start of a word ("2nd Ave" is left alone).
/// Display only: never store the result.
public func keepingNumbersWithLabels(_ name: String) -> String {
    guard name.contains(" ") else { return name }
    let range = NSRange(name.startIndex..., in: name)
    // Spaces after a word and before "#12" or "12" (not "12th"), and between "#" and its digits.
    return numberGap.stringByReplacingMatches(in: name, range: range, withTemplate: "\u{00A0}")
}

private let numberGap = try! NSRegularExpression(
    pattern: "(?<=\\S) +(?=#? *\\d+(?![\\p{L}\\d]))|(?<=#) +(?=\\d)")
