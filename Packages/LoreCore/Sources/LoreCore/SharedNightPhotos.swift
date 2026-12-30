import Foundation

// One night out, one set of photos. When a friend adds their side of a night, the app saves a second
// night for them, made from the first (`nights.tagged_from_night_id`). That copy usually has no photos,
// so it showed none though the original had them. Every night of the same shared night now shows the
// others' photos after its own.
//
// Someone tagged on a night can also add theirs straight to it (`add_shared_night_photo`): the row is on
// that night, in their name (`guests`).
//
// Only photos of nights the viewer was already sent. They stay the others': a night's own photos are
// kept apart from them everywhere something is changed (cover, delete, share).

/// A night as this rule sees it.
public struct SharedNight: Equatable, Sendable {
    public let id: String
    public let ownerId: String?
    /// The night this one was made from. Nil for an original.
    public let sourceId: String?
    /// Only me. Its photos never leave it, not even onto a friend's card on its owner's own phone.
    public let isPrivate: Bool
    /// Its owner's photos, oldest first, as they're stored.
    public let photos: [String]
    /// The ones people tagged on it added, oldest first.
    public let guests: [String]

    public init(id: String, ownerId: String? = nil, sourceId: String?, isPrivate: Bool, photos: [String],
                guests: [String] = []) {
        self.id = id
        self.ownerId = ownerId
        self.sourceId = sourceId
        self.isPrivate = isPrivate
        self.photos = photos
        self.guests = guests
    }

    /// `stored`: every photo on the night, whoever added it.
    public init(id: String, ownerId: String, sourceId: String?, isPrivate: Bool, stored: [String]) {
        self.init(id: id, ownerId: ownerId, sourceId: sourceId, isPrivate: isPrivate,
                  photos: stored.filter { StorageObjectRef.isNightPhoto($0, of: ownerId) },
                  guests: stored.filter { !StorageObjectRef.isNightPhoto($0, of: ownerId) })
    }

    /// The original's id, for the original and every copy.
    var key: String { (sourceId ?? id).lowercased() }

    /// The photos `owner` added to this night of a friend's.
    func added(by owner: String?) -> [String] {
        guard let owner = owner?.lowercased() else { return [] }
        return guests.filter { StorageObjectRef.nightPhotoAdder($0) == owner }
    }
}

public enum SharedNightPhotos {
    /// The originals to ask the server about: those of copies with no photos of their own. Empty when
    /// no night needs it, so nothing is asked.
    public static func originalsToLoad(for nights: [SharedNight]) -> [String] {
        var seen = Set<String>()
        return nights.filter { $0.sourceId != nil && $0.photos.isEmpty }
            .map(\.key).filter { seen.insert($0).inserted }
    }

    /// The photos a copy's owner added to the original, by the copy's lowercased id: theirs, so the copy
    /// shows them as its own. They're kept once, on the original.
    public static func addedByOwner(for nights: [SharedNight], known: [SharedNight]) -> [String: [String]] {
        let originals = Dictionary(known.filter { $0.sourceId == nil }.map { ($0.id.lowercased(), $0) },
                                   uniquingKeysWith: { first, _ in first })
        var out: [String: [String]] = [:]
        for night in nights where night.sourceId != nil {
            guard let original = originals[night.key], !original.isPrivate else { continue }
            let own = Set(night.photos)
            let mine = original.added(by: night.ownerId).filter { !own.contains($0) }
            if !mine.isEmpty { out[night.id.lowercased()] = mine }
        }
        return out
    }

    /// The others' photos for each of `nights`, by lowercased night id: the ones added to it, then the
    /// original's, then its copies' in the order given, without any the night has itself. A night with
    /// none has no entry.
    ///
    /// `known` is every night the server let the viewer read. With the original not among them, or
    /// Only me, a copy shows just what is on it.
    public static func others(for nights: [SharedNight], known: [SharedNight]) -> [String: [String]] {
        var groups: [String: [SharedNight]] = [:]
        var added = Set<String>()
        for night in known where added.insert(night.id.lowercased()).inserted {
            groups[night.key, default: []].append(night)
        }
        var out: [String: [String]] = [:]
        for night in nights {
            // What its owner added to the original is theirs (`addedByOwner`).
            var seen = Set(night.photos + (groups[night.key] ?? []).flatMap { $0.added(by: night.ownerId) })
            var photos = night.guests.filter { seen.insert($0).inserted }
            if let group = groups[night.key],
               let original = group.first(where: { $0.id.lowercased() == night.key }), !original.isPrivate {
                for other in [original] + group.filter({ $0.id != original.id }) {
                    guard !other.isPrivate, other.id.lowercased() != night.id.lowercased() else { continue }
                    photos += (other.photos + other.guests).filter { seen.insert($0).inserted }
                }
            }
            if !photos.isEmpty { out[night.id.lowercased()] = photos }
        }
        return out
    }
}
