import Foundation

// The night's cover photo: the one photo a night shows big. The profile's #1 hero, the first
// thumb on a night card, the photo that leads a feed card's strip, and (once #185 lands) the
// share card's Main photo all use it.
//
// Its owner can choose it ("Set as cover"). Until they do, or when the chosen photo is gone,
// it is the first photo of the starred stop, and failing that the night's first photo, so a
// night looks the way it always did until someone picks.

/// One saved photo of a night, as the cover rule sees it.
public struct NightPhotoRef: Equatable, Hashable, Sendable {
    /// `night_photos.id`. Nil when the select didn't ask for it; such a photo can still be the
    /// default cover, it just can't be chosen.
    public let id: String?
    public let url: String
    /// `night_photos.stop_id`. Nil for a whole-night photo, or when the stop isn't known.
    public let stopId: String?

    public init(id: String?, url: String, stopId: String? = nil) {
        self.id = id
        self.url = url
        self.stopId = stopId
    }
}

public enum NightCover {
    /// Where the cover sits in `photos` (the night's photos, oldest first), or nil with no photos.
    ///
    /// 1. `chosen` (`nights.cover_photo_id`), while it is still one of the photos. A chosen photo
    ///    that was deleted falls through to the default.
    /// 2. The first photo of the starred stop. `starredStopIds` is in night order; the first of
    ///    them that has a photo wins.
    /// 3. The night's first photo.
    public static func index(in photos: [NightPhotoRef], chosen: String?, starredStopIds: [String]) -> Int? {
        guard !photos.isEmpty else { return nil }
        if let chosen = key(chosen),
           let i = photos.firstIndex(where: { key($0.id) == chosen }) {
            return i
        }
        for stop in starredStopIds {
            guard let stop = key(stop) else { continue }
            if let i = photos.firstIndex(where: { key($0.stopId) == stop }) { return i }
        }
        return 0
    }

    /// The cover photo, or nil with no photos.
    public static func cover(in photos: [NightPhotoRef], chosen: String?, starredStopIds: [String]) -> NightPhotoRef? {
        index(in: photos, chosen: chosen, starredStopIds: starredStopIds).map { photos[$0] }
    }

    /// Whether `chosen` is one of these photos (its row may have been deleted since).
    public static func isChosen(_ chosen: String?, in photos: [NightPhotoRef]) -> Bool {
        key(chosen).map { chosen in photos.contains { key($0.id) == chosen } } ?? false
    }

    /// The cover for a card that goes out with nobody having looked its photos over: the chosen one, as
    /// ever, else the default among the photos that weren't taken at someone's place. On a night with
    /// one, a photo tied to no stop could be from there, so it isn't picked either. When every photo is
    /// (or could be) from there, the usual default.
    public static func sharedCover(in photos: [NightPhotoRef], chosen: String?, starredStopIds: [String],
                                   privateStopIds: [String]) -> NightPhotoRef? {
        let hidden = Set(privateStopIds.compactMap(key))
        if !hidden.isEmpty, !isChosen(chosen, in: photos) {
            let open = photos.filter { photo in key(photo.stopId).map { !hidden.contains($0) } ?? false }
            if !open.isEmpty { return cover(in: open, chosen: nil, starredStopIds: starredStopIds) }
        }
        return cover(in: photos, chosen: chosen, starredStopIds: starredStopIds)
    }

    /// The photos with the cover moved to the front; the rest keep their order. Everything that
    /// shows "the first photo" of a night shows the cover this way.
    public static func coverFirst(_ photos: [NightPhotoRef], chosen: String?, starredStopIds: [String]) -> [NightPhotoRef] {
        guard let i = index(in: photos, chosen: chosen, starredStopIds: starredStopIds), i > 0 else { return photos }
        var out = photos
        out.insert(out.remove(at: i), at: 0)
        return out
    }

    /// The owner's picks for the top of the night (`nights.top_photo_ids`), in order, while they're still
    /// photos of it. The chosen cover leads: "Set as cover" changes only that, here and in older builds.
    /// Empty with fewer than two, so the night's photos take turns by themselves.
    public static func picked(in photos: [NightPhotoRef], chosen: String?, picks: [String]) -> [NightPhotoRef] {
        guard !picks.isEmpty else { return [] }
        var seen = Set<String>()
        let found = ([chosen] + picks).compactMap(key).filter { seen.insert($0).inserted }.compactMap { id in
            photos.first { key($0.id) == id }
        }
        return found.count > 1 ? Array(found.prefix(NightTurns.most)) : []
    }

    /// `urls` with `cover` moved to the front, when it's one of them; otherwise unchanged.
    /// For a strip that holds only part of a night's photos.
    public static func leading(_ cover: String?, in urls: [String]) -> [String] {
        guard let cover, let i = urls.firstIndex(of: cover), i > 0 else { return urls }
        var out = urls
        out.insert(out.remove(at: i), at: 0)
        return out
    }

    /// Whether `photoId` is the night's cover right now (chosen, or the default).
    public static func isCover(_ photoId: String?, in photos: [NightPhotoRef], chosen: String?,
                               starredStopIds: [String]) -> Bool {
        guard let id = key(photoId),
              let cover = cover(in: photos, chosen: chosen, starredStopIds: starredStopIds) else { return false }
        return key(cover.id) == id
    }

    /// Only the night's owner can set its cover. Both ids have to be known.
    public static func canSetCover(viewerId: String?, ownerId: String?) -> Bool {
        guard let viewer = key(viewerId), let owner = key(ownerId) else { return false }
        return viewer == owner
    }

    /// Ids from Postgres are lowercase uuids; ids made on the phone may not be.
    static func key(_ id: String?) -> String? {
        guard let id = id?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        return id.lowercased()
    }
}

// MARK: - Choosing a cover (optimistic)

/// One "Set as cover" tap that hasn't been answered yet.
public struct CoverEdit: Equatable, Sendable {
    public let nightId: String
    public let photoId: String
    let serial: Int
}

/// Every night's chosen cover as this phone knows it, with taps shown at once and taken back if
/// the save fails. Keys are lowercased night ids.
public struct CoverChoices: Equatable, Sendable {
    private var chosen: [String: String] = [:]
    /// The newest unanswered tap of each night.
    private var latest: [String: Int] = [:]
    private var serial = 0
    /// What the server has said or saved for each night: the covers `merge` loaded and the taps
    /// that saved. Never a tap still in flight or one that was rolled back, so it's safe to keep
    /// across launches (`SavedCovers`) and show offline.
    public private(set) var confirmed: [String: String] = [:]
    /// The tap behind each night's `confirmed` value, so an older save answered late can't
    /// replace a newer one.
    private var confirmedSerial: [String: Int] = [:]

    public init() {}

    /// Starts from covers kept from an earlier launch, as if the server had just sent them.
    public init(saved: [String: String]) {
        for (night, photo) in saved {
            guard let n = NightCover.key(night), let p = NightCover.key(photo) else { continue }
            chosen[n] = p
            confirmed[n] = p
        }
    }

    /// The night's chosen photo id, or nil for the default rule.
    public func chosen(for nightId: String) -> String? {
        NightCover.key(nightId).flatMap { chosen[$0] }
    }

    /// Whether a tap on this night is still waiting for the server.
    public func isSaving(_ nightId: String) -> Bool {
        NightCover.key(nightId).map { latest[$0] != nil } ?? false
    }

    /// Whether this is still the night's newest tap. A write that waited behind another is only worth
    /// sending if it is.
    public func isLatest(_ edit: CoverEdit) -> Bool { latest[edit.nightId] == edit.serial }

    /// What the server says for `nightIds`: `loaded` holds the ones with a cover; the others have
    /// none. A night with a tap still in flight keeps the tap.
    public mutating func merge(_ loaded: [String: String], for nightIds: [String]) {
        var byKey: [String: String] = [:]
        for (night, photo) in loaded {
            if let n = NightCover.key(night), let p = NightCover.key(photo) { byKey[n] = p }
        }
        for night in nightIds {
            guard let n = NightCover.key(night) else { continue }
            // The server's answer is confirmed either way; a tap still in flight keeps showing.
            confirmed[n] = byKey[n]
            // A tap on this night still in flight wins if it saves; older taps can't.
            confirmedSerial[n] = latest[n] ?? serial
            guard latest[n] == nil else { continue }
            chosen[n] = byKey[n]
        }
    }

    /// The tap: the new cover shows straight away. Hand the edit back to `finish`.
    public mutating func begin(nightId: String, photoId: String) -> CoverEdit? {
        guard let n = NightCover.key(nightId), let p = NightCover.key(photoId) else { return nil }
        serial += 1
        let edit = CoverEdit(nightId: n, photoId: p, serial: serial)
        chosen[n] = p
        latest[n] = serial
        return edit
    }

    /// The server answered. A failed save puts the server's cover back, unless a newer tap on the
    /// same night has replaced it since (that tap's own answer decides). Returns true when it
    /// rolled back.
    @discardableResult
    public mutating func finish(_ edit: CoverEdit, saved: Bool) -> Bool {
        let n = edit.nightId
        // A load records the newest tap's serial, so a tap answered after it still counts (`>=`).
        if saved, edit.serial >= (confirmedSerial[n] ?? 0) {
            confirmed[n] = edit.photoId
            confirmedSerial[n] = edit.serial
            // Every newer tap has already failed, so this one is the night's cover after all.
            if latest[n] == nil { chosen[n] = edit.photoId }
        }
        guard latest[n] == edit.serial else { return false }
        latest[n] = nil
        guard !saved else { return false }
        // What the server has, not what showed before the tap: that may be an earlier tap that failed.
        chosen[n] = confirmed[n]
        return true
    }
}
