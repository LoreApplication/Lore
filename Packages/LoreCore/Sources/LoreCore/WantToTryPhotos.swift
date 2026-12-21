import Foundation

// The Want to try photo grid: which night photo goes on which saved item, and what a tile
// says to VoiceOver. A saved night (`source_night_id`) shows that night's first photo.

public enum WantToTryPhotos {
    /// The night ids to ask photos for, from the items' source night ids: lowercased, each
    /// once, sorted (so re-sorting or adding a place doesn't count as a change).
    public static func nightIds(_ sourceNightIds: [String?]) -> [String] {
        Set(sourceNightIds.compactMap { key($0) }).sorted()
    }

    /// Each night's first photo. `photos` are oldest first, as the server returns them.
    /// Keyed by lowercased night id; the value is the stored url, which still needs signing.
    public static func firstPhotos(_ photos: [(nightId: String, url: String)]) -> [String: String] {
        var out: [String: String] = [:]
        for photo in photos {
            guard let night = key(photo.nightId), !photo.url.isEmpty, out[night] == nil else { continue }
            out[night] = photo.url
        }
        return out
    }

    /// The photo for an item, or nil when it has no source night or that night has no photo.
    public static func photo(forNight sourceNightId: String?, in byNight: [String: String]) -> String? {
        key(sourceNightId).flatMap { byNight[$0] }
    }

    /// "Blue Room, Night, added 2h ago, Note: try the patio".
    public static func accessibilityLabel(name: String, meta: String, note: String?) -> String {
        var parts = [name, meta.replacingOccurrences(of: " · ", with: ", ")]
        if let note, !note.isEmpty { parts.append("Note: \(note)") }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private static func key(_ id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        return id.lowercased()
    }
}
