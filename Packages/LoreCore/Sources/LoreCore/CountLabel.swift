import Foundation

/// A section header count such as "1 NIGHT" or "3 NIGHTS". Uses the singular unit when the
/// count is exactly 1, so the Nights list no longer reads "1 NIGHTS".
public func sectionCountLabel(_ n: Int, singular: String, plural: String) -> String {
    "\(n) \((n == 1 ? singular : plural).uppercased())"
}
