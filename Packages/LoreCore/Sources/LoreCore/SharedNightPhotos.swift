import Foundation

// One night out, one set of photos. When a friend adds their side of a night, the app saves a second
// night for them, made from the first (`nights.tagged_from_night_id`). That copy usually has no photos,
// so it showed none though the original had them. Every night of the same shared night now shows the
// others' photos after its own.
//
// Only photos of nights the viewer was already sent. They stay the others': a night's own photos are
// kept apart from them everywhere something is changed (cover, delete, share).

/// A night as this rule sees it.
public struct SharedNight: Equatable, Sendable {
    public let id: String
    /// The night this one was made from. Nil for an original.
    public let sourceId: String?
    /// Only me. Its photos never leave it, not even onto a friend's card on its owner's own phone.
    public let isPrivate: Bool
    /// Its own photos, oldest first, as they're stored.
    public let photos: [String]

    public init(id: String, sourceId: String?, isPrivate: Bool, photos: [String]) {
        self.id = id
        self.sourceId = sourceId
        self.isPrivate = isPrivate
        self.photos = photos
    }

    /// The original's id, for the original and every copy.
    var key: String { (sourceId ?? id).lowercased() }
}

public enum SharedNightPhotos {
    /// The originals to ask the server about: those of copies with no photos of their own. Empty when
    /// no night needs it, so nothing is asked.
    public static func originalsToLoad(for nights: [SharedNight]) -> [String] {
        var seen = Set<String>()
        return nights.filter { $0.sourceId != nil && $0.photos.isEmpty }
            .map(\.key).filter { seen.insert($0).inserted }
    }

    /// The others' photos for each of `nights`, by lowercased night id: the original's first, then its
    /// copies' in the order given, without any the night has itself. A night with none has no entry.
    ///
    /// `known` is every night the server let the viewer read. With the original not among them, or
    /// Only me, a copy shows just its own.
    public static func others(for nights: [SharedNight], known: [SharedNight]) -> [String: [String]] {
        var groups: [String: [SharedNight]] = [:]
        var added = Set<String>()
        for night in known where added.insert(night.id.lowercased()).inserted {
            groups[night.key, default: []].append(night)
        }
        var out: [String: [String]] = [:]
        for night in nights {
            guard let group = groups[night.key],
                  let original = group.first(where: { $0.id.lowercased() == night.key }), !original.isPrivate
            else { continue }
            var seen = Set(night.photos)
            var photos: [String] = []
            for other in [original] + group.filter({ $0.id != original.id }) {
                guard !other.isPrivate, other.id.lowercased() != night.id.lowercased() else { continue }
                photos += other.photos.filter { seen.insert($0).inserted }
            }
            if !photos.isEmpty { out[night.id.lowercased()] = photos }
        }
        return out
    }
}
