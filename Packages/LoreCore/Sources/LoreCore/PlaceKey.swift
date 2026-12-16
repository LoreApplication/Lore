import Foundation

/// Grouping key: case, accents and extra spaces are ignored in the name, and the
/// coordinate is rounded to four decimal places.
public func placeKey(name: String, latitude: Double, longitude: Double) -> String {
    let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    let words = folded.split(whereSeparator: { $0.isWhitespace })
    let lat = Int((latitude * 10_000).rounded())
    let lng = Int((longitude * 10_000).rounded())
    return "\(words.joined(separator: " "))|\(lat)|\(lng)"
}
