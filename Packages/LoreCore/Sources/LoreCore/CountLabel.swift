import Foundation

/// A section header count such as "1 NIGHT" or "3 NIGHTS". Uses the singular unit when the
/// count is exactly 1, so the Nights list no longer reads "1 NIGHTS".
public func sectionCountLabel(_ n: Int, singular: String, plural: String) -> String {
    "\(n) \((n == 1 ? singular : plural).uppercased())"
}

/// The edit screen's place line, "#3 of 12 nights". With one night it reads "#1 of 1 night",
/// not "#1 of 1 nights".
public func nightPlaceLabel(position: Int, of count: Int) -> String {
    "#\(position) of \(count) \(count == 1 ? "night" : "nights")"
}
