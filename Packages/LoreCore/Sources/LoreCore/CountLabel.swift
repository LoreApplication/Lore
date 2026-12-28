import Foundation

/// Edit night's place line, "#3 of 12 nights". With one night it reads "#1 of 1 night", not
/// "#1 of 1 nights".
public func nightPlaceLabel(position: Int, of count: Int) -> String {
    "#\(position) of \(count) \(count == 1 ? "night" : "nights")"
}
