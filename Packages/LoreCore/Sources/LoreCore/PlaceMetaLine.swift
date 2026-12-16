import Foundation

/// "West Village · $$$" under a place: its area and price. The dot is joined to both sides
/// with non-breaking spaces, so when the line wraps the price stays with the area's last word
/// instead of sitting alone on its own line. Either part is left out when empty.
public func placeMetaLine(area: String?, price: Int?) -> String {
    let nbsp = "\u{00A0}"
    let area = area?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let bits = [area, priceStr(price)].filter { !$0.isEmpty }
    return bits.joined(separator: nbsp + nbsp + "·" + nbsp + nbsp)
}
