import Foundation

/// "Someone's place": a stop at a friend's home or a house party. It keeps its name and photos
/// but never a map spot: the server saves it as `stops.place_kind = 'private'` with no
/// coordinates (its check constraint), shows it only to people who were there, and keeps it
/// off Explore and shared maps. On the phone it's marked by its subtype.
public enum PrivatePlace {
    /// The stop's subtype that marks someone's place.
    public static let subtype = "Someone's place"
    /// The button that makes a stop someone's place.
    public static let actionTitle = "Someone's place"
    /// The stop's name when nothing was typed.
    public static let defaultName = DeepvisionConfig.defaultHousePartyLabel
    /// The button's icon.
    public static let icon = "party.popper"

    public static func isPrivate(subtype: String?) -> Bool { subtype == Self.subtype }

    /// What was typed ("Sam's place"), on one line, else `defaultName`.
    public static func name(typed: String?) -> String {
        let t = (typed ?? "").split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? defaultName : String(t.prefix(60))
    }

    /// The coordinates a stop keeps: none for someone's place, else as given.
    public static func coordinates(subtype: String?, latitude: Double?, longitude: Double?) -> (latitude: Double?, longitude: Double?) {
        isPrivate(subtype: subtype) ? (nil, nil) : (latitude, longitude)
    }
}
