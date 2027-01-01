import Foundation
import LoreCore

/// A night's photos: reading, cover and top picks, deleting, and friends' photos.
protocol NightPhotosAPI: AnyObject {
    var coverColumnMissing: Bool { get }
    func myPhotoCount(nightId: String) async -> Int?
    func friendsAddedPhotos(nightId: String) async -> Bool
    func fetchOwnerNightPhotos(nightId: String, ownerId: String) async throws -> [String]
    func deleteNightPhoto(nightId: String, photoId: String) async throws
    func removeFriendsPhoto(_ url: String, fromMyNight nightId: String) async throws
    func addPhotoToFriendsNight(_ jpeg: Data, nightId: String, photoId: String,
                                isRetry: Bool) async throws -> String
    func fetchMyPhotosOn(nightId: String, copyId: String?) async throws -> (hasMine: Bool, postedAt: Date?)
    func friendsNightPhotoPath(nightId: String, photoId: String) -> String?
    func removePhotoFromFriendsNight(_ url: String, nightId: String) async throws
    func fetchNightPhotos(nightId: String) async throws -> [String]
    func fetchStopRefs(nightIds: [String]) async throws -> [SBStopRef]
    func fetchNightPhotoRows(nightIds: [String], withStops: Bool) async throws -> [SBNightPhotoRow]
    func fetchCoverPhotoIds(nightIds: [String]) async -> [String: String]?
    func setCoverPhoto(nightId: String, photoId: String) async throws
    func fetchTopPhotoIds(nightIds: [String]) async -> [String: [String]]?
    func setTopPhotos(nightId: String, photoIds: [String]) async throws
    func photoIndex(for nights: [Evening], db: AppDatabase, perStop: Bool, covers: Bool,
                    orSaved: Bool) async -> NightPhotoIndex
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension NightPhotosAPI {
    func photoIndex(for nights: [Evening], db: AppDatabase, perStop: Bool) async -> NightPhotoIndex {
        await photoIndex(for: nights, db: db, perStop: perStop, covers: false, orSaved: false)
    }
    func photoIndex(for nights: [Evening], db: AppDatabase, perStop: Bool, covers: Bool) async -> NightPhotoIndex {
        await photoIndex(for: nights, db: db, perStop: perStop, covers: covers, orSaved: false)
    }
}

extension SupabaseAPI: NightPhotosAPI {}

extension SupabaseAPI {
    /// How many photos of yours are on your night, for the text that invites someone to it. Nil when it
    /// can't tell.
    func myPhotoCount(nightId: String) async -> Int? {
        struct Row: Decodable { let id: String }
        guard let uid = userId, isServerUUID(nightId),
              let data = try? await call("/rest/v1/night_photos", params: [
                  "night_id": "eq.\(nightId)", "user_id": "eq.\(uid)", "select": "id",
              ]) else { return nil }
        return (try? decode([Row].self, data))?.count
    }

    /// Whether anyone but you added photos to your night. False when it can't tell.
    func friendsAddedPhotos(nightId: String) async -> Bool {
        struct Row: Decodable { let id: String }
        guard let uid = userId, isServerUUID(nightId),
              let data = try? await call("/rest/v1/night_photos", params: [
                  "night_id": "eq.\(nightId)", "user_id": "neq.\(uid)", "select": "id", "limit": "1",
              ]),
              let rows = try? decode([Row].self, data) else { return false }
        return !rows.isEmpty
    }

    /// The photos the night's owner added (not friends' contributions), oldest first, signed.
    func fetchOwnerNightPhotos(nightId: String, ownerId: String) async throws -> [String] {
        guard SupabaseAPI.isUUID(nightId), SupabaseAPI.isUUID(ownerId) else { return [] }
        let data = try await call("/rest/v1/night_photos", params: [
            "night_id": "eq.\(nightId)", "user_id": "eq.\(ownerId)",
            "select": "url", "order": "created_at.asc"
        ])
        struct UrlRow: Codable { let url: String }
        let stored = try decode([UrlRow].self, data).map(\.url)
        guard !stored.isEmpty else { return [] }
        let resolved = await resolveNightPhotoURLs(stored)
        return stored.compactMap { resolved[$0] }
    }

    // MARK: Deleting one photo

    static let photoNotDeleted = "Couldn't delete this photo. Try again."

    /// Deletes one photo of your own night: its `night_photos` row, then its file, as a removed
    /// stop's photos go. Row level security (`night_photos_delete_own_night`) lets only the person
    /// who added it to their own night do this, and the server clears the night's cover if this was
    /// it. A photo that's already gone counts as deleted. Throws when the row is still there; a file
    /// that couldn't be removed is only logged, as nothing shows it any more.
    func deleteNightPhoto(nightId: String, photoId: String) async throws {
        guard let uid = userId, isServerUUID(nightId), isServerUUID(photoId) else {
            throw Err.api(Self.photoNotDeleted)
        }
        let row = ["id": "eq.\(photoId.lowercased())", "night_id": "eq.\(nightId.lowercased())", "select": "url"]
        let found = try decode([SBPhotoRow].self, try await call("/rest/v1/night_photos", params: row))
        guard let url = found.first?.url else { return }
        let deleted = try await call("/rest/v1/night_photos", method: "DELETE", params: row,
                                     prefer: "return=representation")
        guard !(try decode([SBPhotoRow].self, deleted)).isEmpty else { throw Err.api(Self.photoNotDeleted) }
        await deleteNightPhotoFile(url, uid: uid, nightId: nightId)
    }

    /// The file of a photo whose row is gone, from here and from Storage. Only ever one of yours.
    private func deleteNightPhotoFile(_ url: String, uid: String, nightId: String) async {
        PhotoLoader.delete(nightPhotos: [url])
        guard let path = Self.ownNightPhotoPath(url, uid: uid, nightId: nightId) else { return }
        dropSignedLink(path)
        do {
            // Only once no row shows the file.
            guard !(try await photoRowExists(url)) else { return }
            _ = try await call("/storage/v1/object/\(nightPhotoBucket)", method: "DELETE",
                               body: ["prefixes": [path]])
        } catch {
            ErrorReporter.shared.report(error, source: "nightPhoto.delete.file")
        }
    }

    /// A link signed earlier would go on showing it.
    private func dropSignedLink(_ path: String) {
        signedCacheLock.withLock {
            signedCache = signedCache.filter { !$0.key.hasSuffix("|\(nightPhotoBucket)|\(path)") }
        }
    }

    /// Takes a photo a friend added off your own night (`remove_shared_night_contribution`: the night's
    /// owner may). One that's already gone counts. The file stays in their folder: only they can delete it.
    func removeFriendsPhoto(_ url: String, fromMyNight nightId: String) async throws {
        guard let me = userId, let path = Self.friendsPhotoPath(url, me: me, nightId: nightId) else {
            throw Err.api(Self.photoNotDeleted)
        }
        try await removeContributedPhotos([
            "url": Self.photoRowURLFilter(path, base: base), "night_id": "eq.\(nightId.lowercased())", "select": "id"])
        PhotoLoader.delete(nightPhotos: [path])
        dropSignedLink(path)
    }

    /// The path of a photo someone else added to this very night. Nil for yours, and for one from their
    /// own copy of the night, which isn't on this one.
    static func friendsPhotoPath(_ url: String, me: String, nightId: String) -> String? {
        guard let adder = StorageObjectRef.nightPhotoAdder(url), adder != me.lowercased() else { return nil }
        return ownNightPhotoPath(url, uid: adder, nightId: nightId)
    }

    private func removeContributedPhotos(_ filter: [String: String]) async throws {
        struct Row: Decodable { let id: String }
        for row in try decode([Row].self, try await call("/rest/v1/night_photos", params: filter)) {
            let removed = try await call("/rest/v1/rpc/remove_shared_night_contribution", method: "POST",
                                         body: ["p_kind": "photo", "p_id": row.id])
            guard try decode(Bool.self, removed) else { throw Err.api(Self.photoNotDeleted) }
        }
    }

    // MARK: Your photos on a friend's night

    /// Adds a photo to a friend's night you're tagged on, in your name (`add_shared_night_photo`), and
    /// returns its link. `photoId` names the file, so trying again never adds it twice.
    func addPhotoToFriendsNight(_ jpeg: Data, nightId: String, photoId: String, isRetry: Bool) async throws -> String {
        guard isServerUUID(nightId), let path = friendsNightPhotoPath(nightId: nightId, photoId: photoId) else {
            throw Err.api("Not signed in.")
        }
        let me = userId
        // Its row may have gone in last time even though the reply never arrived.
        let isIn = isRetry ? try await photoRowExists(path) : false
        if !isIn {
            // Never with another account's session.
            guard isStillSignedIn(as: me) else { throw CancellationError() }
            _ = try await putStopPhotoObject(jpeg, path: path)
            guard isStillSignedIn(as: me) else { throw CancellationError() }
            // The server takes only the file's full address in Lore's own Storage. Stored, never loaded.
            let url = StorageObjectRef.publicURL(path, bucket: nightPhotoBucket, base: base)
            _ = try await call("/rest/v1/rpc/add_shared_night_photo", method: "POST",
                               body: ["p_night_id": nightId.lowercased(), "p_url": url])
        }
        return await resolveNightPhotoURLs([path])[path] ?? StorageObjectRef.unsignedURL(path, bucket: nightPhotoBucket, base: base)
    }

    /// Whether photos of yours are on a friend's night, or on your copy of it, and when it was posted.
    func fetchMyPhotosOn(nightId: String, copyId: String?) async throws -> (hasMine: Bool, postedAt: Date?) {
        struct Row: Decodable {
            struct Photo: Decodable { let user_id: String? }
            let id: String
            let created_at: String?
            let night_photos: [Photo]?
        }
        guard let me = userId?.lowercased(), isServerUUID(nightId) else { return (false, nil) }
        let ids = [nightId, copyId].compactMap { $0?.lowercased() }.filter(isServerUUID)
        let rows = try decode([Row].self, try await call("/rest/v1/nights", params: [
            "id": "in.(\(ids.joined(separator: ",")))", "select": "id,created_at,night_photos(user_id)"]))
        return (rows.contains { ($0.night_photos ?? []).contains { $0.user_id?.lowercased() == me } },
                rows.first { $0.id.lowercased() == ids[0] }?.created_at.flatMap(ActivityEvent.parseTimestamp))
    }

    /// Lowercased: the server compares these letter for letter.
    func friendsNightPhotoPath(nightId: String, photoId: String) -> String? {
        userId.map { "\($0)/\(nightId)/\(photoId).jpg".lowercased() }
    }

    /// Takes a photo you added off a friend's night (`remove_shared_night_contribution`), then its file.
    /// One that's already gone counts as removed. Never anyone else's: only one in your own folder.
    func removePhotoFromFriendsNight(_ url: String, nightId: String) async throws {
        guard let uid = userId, let path = Self.ownNightPhotoPath(url, uid: uid, nightId: nightId) else {
            throw Err.api(Self.photoNotDeleted)
        }
        try await removeContributedPhotos([
            "url": Self.photoRowURLFilter(path, base: base), "user_id": "eq.\(uid)", "select": "id"])
        await deleteNightPhotoFile(path, uid: uid, nightId: nightId)
    }

    /// Why a photo couldn't go on a friend's night.
    static func addPhotoProblem(_ error: Error) -> NightAddPhotos.Problem {
        if error is URLError { return .offline }
        guard case .http(_, let code, _)? = error as? Err else { return .failed }
        switch code {
        case "42501": return .refused
        case "54000": return .full
        default: return .failed
        }
    }

    /// The Storage object of a photo in this user's own folder for this night
    /// (`<uid>/<nightId>/<file>`, or with the stop's folder before the file). Nil for any other.
    static func ownNightPhotoPath(_ stored: String, uid: String, nightId: String) -> String? {
        guard let path = StorageObjectRef.path(stored, bucket: "night-photos") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 || parts.count == 4, parts[0] == uid.lowercased(),
              parts[1].lowercased() == nightId.lowercased(),
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return path
    }

    /// The photos you added to a night, signed (`resolveNightPhotoURLs`): not the ones friends added.
    func fetchNightPhotos(nightId: String) async throws -> [String] {
        let data = try await call("/rest/v1/night_photos",
                                  params: ["night_id": "eq.\(nightId)", "select": "url",
                                           "order": "created_at.asc"])
        struct UrlRow: Codable { let url: String }
        let stored = (try decode([UrlRow].self, data)).map { $0.url }
            .filter { StorageObjectRef.isNightPhoto($0, of: userId) }
        guard !stored.isEmpty else { return [] }
        let resolved = await resolveNightPhotoURLs(stored)
        // A row that doesn't point into our own bucket (security audit L4), or that Storage won't
        // sign for this person, isn't shown.
        return stored.compactMap { resolved[$0] }
    }

    /// Server stops for these nights (only uuid ids can have any).
    func fetchStopRefs(nightIds: [String]) async throws -> [SBStopRef] {
        let ids = nightIds.filter { isServerUUID($0) }.map { $0.lowercased() }
        var out: [SBStopRef] = []
        for chunk in chunked(ids) {
            let data = try await call("/rest/v1/stops", params: [
                "night_id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,night_id,name,sort_order,highlight,subtype,latitude,longitude",
                "order": "sort_order.asc"
            ])
            out += try decode([SBStopRef].self, data)
        }
        return out
    }

    /// Photo rows for these nights, oldest first. `withStops` also asks for `stop_id`; while that column
    /// is missing (42703) it falls back to `night_id,url`, and every `stopId` comes back nil. Any other
    /// failure is thrown: the rows are kept on the phone, and would lose their stops there too. `url` is
    /// the stored value (a path, or an older row's public URL): never show it as-is; `photoIndex` signs it.
    func fetchNightPhotoRows(nightIds: [String], withStops: Bool) async throws -> [SBNightPhotoRow] {
        let ids = nightIds.filter { isServerUUID($0) }.map { $0.lowercased() }
        var out: [SBNightPhotoRow] = []
        for chunk in chunked(ids) {
            func rows(_ select: String) async throws -> [SBNightPhotoRow] {
                try await callForAllRows(SBNightPhotoRow.self, "/rest/v1/night_photos", params: [
                    "night_id": "in.(\(chunk.joined(separator: ",")))",
                    "select": select
                ], order: "created_at.asc,id.asc")
            }
            if withStops && !stopColumnMissing {
                do {
                    out += try await rows("id,night_id,url,stop_id")
                    continue
                } catch let e as Err where e.isMissingColumn {
                    stopColumnMissing = true
                }
            }
            out += try await rows("id,night_id,url")
        }
        return out
    }

    // MARK: Cover photo

    /// `ranked_feed` returns photos without `night_photos.id`, so a chosen cover can't be matched
    /// and the card falls back to the default cover. For each night with a chosen cover whose
    /// photos have no ids, look the cover photo up by id and give the matching photo (same stored
    /// url) its id (`applyCoverPhotoIds`). One request, only when needed; on failure the
    /// card keeps the default cover, as before. Stored URLs by lowercased photo id.
    func coverPhotoURLs(for nights: [SBNight]) async -> [String: String] {
        var wanted: [String] = []
        for night in nights {
            guard let photos = night.nightPhotos, !photos.isEmpty else { continue }
            wanted += ([night.coverPhotoId].compactMap { $0 } + night.topPhotoIds).filter { id in
                isServerUUID(id) && !photos.contains { $0.id?.lowercased() == id }
            }
        }
        guard !wanted.isEmpty else { return [:] }
        struct Row: Decodable { let id: String; let url: String }
        var urlById: [String: String] = [:]
        for chunk in chunked(Array(Set(wanted)).sorted()) {
            guard let data = try? await call("/rest/v1/night_photos", params: [
                "id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,url",
            ]), let rows = try? decode([Row].self, data) else { return [:] }
            for row in rows { urlById[row.id.lowercased()] = row.url }
        }
        return urlById
    }

    /// Gives each night's chosen cover photo, and its picks for the top, their ids, matching by stored
    /// url. Pure, for tests.
    static func applyCoverPhotoIds(_ nights: inout [SBNight], urlById: [String: String]) {
        for i in nights.indices {
            for id in Set([nights[i].coverPhotoId].compactMap { $0 } + nights[i].topPhotoIds) {
                guard let url = urlById[id], var photos = nights[i].nightPhotos,
                      let j = photos.firstIndex(where: { $0.url == url && $0.id == nil }) else { continue }
                photos[j].id = id
                nights[i].nightPhotos = photos
            }
        }
    }

    /// The chosen cover of each night that has one, keyed by lowercased night id. Asked for in its
    /// own select, never in a nights select, so nights load the same before
    /// 20261213225937_night_cover_photo.sql is applied. Nil when it couldn't tell (the column
    /// isn't there yet, or the request failed): callers keep the default cover.
    func fetchCoverPhotoIds(nightIds: [String]) async -> [String: String]? {
        guard !coverColumnMissing else { return nil }
        let ids = Array(Set(nightIds.filter { isServerUUID($0) }.map { $0.lowercased() })).sorted()
        guard !ids.isEmpty else { return [:] }
        struct Row: Decodable {
            let id: String
            let coverPhotoId: String?
            enum CodingKeys: String, CodingKey {
                case id
                case coverPhotoId = "cover_photo_id"
            }
        }
        var out: [String: String] = [:]
        for chunk in chunked(ids) {
            do {
                let data = try await call("/rest/v1/nights", params: [
                    "id": "in.(\(chunk.joined(separator: ",")))",
                    "cover_photo_id": "not.is.null",
                    "select": "id,cover_photo_id",
                ])
                for row in try decode([Row].self, data) {
                    if let photo = row.coverPhotoId { out[row.id.lowercased()] = photo.lowercased() }
                }
            } catch {
                if (error as? Err)?.isMissingColumn == true { coverColumnMissing = true }
                return nil
            }
        }
        return out
    }

    /// Makes `photoId` the night's cover: `PATCH nights?id=eq.<id>` with `{"cover_photo_id": ...}`.
    /// Row level security lets only the owner change the row, and the server checks the photo is
    /// one of this night's. If no row changed (not yours, or gone) it throws.
    func setCoverPhoto(nightId: String, photoId: String) async throws {
        guard isServerUUID(nightId), isServerUUID(photoId) else {
            throw Err.api(Self.coverNotSaved)
        }
        if coverColumnMissing { throw Err.api(Self.coverUnavailable) }
        do {
            let data = try await call("/rest/v1/nights", method: "PATCH",
                                      params: ["id": "eq.\(nightId.lowercased())", "select": "id"],
                                      body: ["cover_photo_id": photoId.lowercased()],
                                      prefer: "return=representation")
            struct IdOnly: Decodable { let id: String }
            guard !(try decode([IdOnly].self, data)).isEmpty else { throw Err.api(Self.coverNotSaved) }
        } catch let error as Err where error.isMissingColumn {
            coverColumnMissing = true
            throw Err.api(Self.coverUnavailable)
        }
    }

    /// The photos picked for the top of each night that has some, in order, keyed by lowercased night id.
    /// In a select of its own, so nothing else changes before 20261229150000_night_top_photos.sql is
    /// applied. Nil when it couldn't tell.
    func fetchTopPhotoIds(nightIds: [String]) async -> [String: [String]]? {
        guard !topPhotosColumnMissing else { return nil }
        let ids = Array(Set(nightIds.filter { isServerUUID($0) }.map { $0.lowercased() })).sorted()
        struct Row: Decodable {
            let id: String
            let top_photo_ids: [String]?
        }
        var out: [String: [String]] = [:]
        for chunk in chunked(ids) {
            do {
                let data = try await call("/rest/v1/nights", params: [
                    "id": "in.(\(chunk.joined(separator: ",")))",
                    "top_photo_ids": "not.is.null",
                    "select": "id,top_photo_ids",
                ])
                for row in try decode([Row].self, data) {
                    out[row.id.lowercased()] = (row.top_photo_ids ?? []).map { $0.lowercased() }
                }
            } catch {
                if (error as? Err)?.isMissingColumn == true { topPhotosColumnMissing = true }
                return nil
            }
        }
        return out
    }

    /// Saves the picks for the top of your night, the first of them as its cover, in one write.
    func setTopPhotos(nightId: String, photoIds: [String]) async throws {
        guard isServerUUID(nightId), let cover = photoIds.first, photoIds.allSatisfy(isServerUUID),
              !topPhotosColumnMissing else { throw Err.api(Self.topPhotosNotSaved) }
        do {
            let data = try await call("/rest/v1/nights", method: "PATCH",
                                      params: ["id": "eq.\(nightId.lowercased())", "select": "id"],
                                      body: ["cover_photo_id": cover.lowercased(),
                                             "top_photo_ids": photoIds.map { $0.lowercased() }],
                                      prefer: "return=representation")
            struct IdOnly: Decodable { let id: String }
            guard !(try decode([IdOnly].self, data)).isEmpty else { throw Err.api(Self.topPhotosNotSaved) }
        } catch let error as Err where error.isMissingColumn {
            topPhotosColumnMissing = true
            throw Err.api(Self.topPhotosNotSaved)
        }
    }

    static let topPhotosNotSaved = "Couldn't save your picks. Try again."
    static let coverNotSaved = "Couldn't set the cover. Try again."
    static let coverUnavailable = "Covers aren't available yet."

    /// Signed photo URLs for this phone's nights that exist on the server (uuid ids). `perStop` also
    /// loads those nights' stops and ties them to local stops by sort_order, then name. Any error
    /// just leaves part of the index empty, so a strip doesn't show.
    /// `covers` also loads what the cover rule needs: each photo's id and stop, and the starred
    /// stops (`refsByNight`, `starredStopIds`). The chosen covers come from `NightCoverStore`.
    ///
    /// All the rows are signed in one batch (`resolveNightPhotoURLs`); one that couldn't be
    /// signed shows from this phone, or as its placeholder. Each stored value maps to one URL, so the same photo has the same
    /// URL in `byNight`, `byStop`, `unattached` and `refsByNight`, and views can still de-duplicate
    /// by URL.
    ///
    /// On your copy of a friend's night, the photos you added to theirs are in too, after the copy's own.
    /// Only your own photos: one a friend added to your night can't be its cover or go on your share
    /// card (`fetchFriendPhotos` has those).
    ///
    /// `orSaved`: when the server can't be reached, what it said last (`SavedNightPhotos`).
    func photoIndex(for nights: [Evening], db: AppDatabase, perStop: Bool,
                    covers: Bool = false, orSaved: Bool = false) async -> NightPhotoIndex {
        var index = NightPhotoIndex()
        var localNightId: [String: String] = [:]   // lowercased server id -> local id
        for ev in nights where isServerUUID(ev.id) { localNightId[ev.id.lowercased()] = ev.id }
        guard !localNightId.isEmpty else {
            // Nothing to ask for: no server nights, so no photos and no server stops either.
            index.photosLoaded = true
            index.stopsLoaded = true
            return index
        }
        let ids = Array(localNightId.keys)
        let owner = userId
        var freshStops: [SBStopRef]?

        var venueForStop: [String: String] = [:]   // lowercased stops.id -> local venue id
        // Asked for together: neither needs the other's answer.
        // The nights your copies were made from, for the photos you added there.
        let copyOf = Dictionary(ids.compactMap { id in
            RankedCopies.source(of: id).flatMap { source -> (String, String)? in
                isServerUUID(source) && localNightId[source.lowercased()] == nil ? (source.lowercased(), id) : nil
            }
        }, uniquingKeysWith: { first, _ in first })
        let asked = ids + copyOf.keys
        async let askedRows = try? fetchNightPhotoRows(nightIds: asked, withStops: perStop || covers)
        if perStop || covers { freshStops = try? await fetchStopRefs(nightIds: ids) }
        if perStop || covers, let refs = freshStops ?? (orSaved ? SavedNightPhotos.stops(for: ids) : nil) {
            index.stopsLoaded = true
            let refsByNight = Dictionary(grouping: refs) { ($0.nightId ?? "").lowercased() }
            for (serverId, localId) in localNightId {
                // Already in sort_order; the first starred stop leads.
                let starred = (refsByNight[serverId] ?? []).filter { $0.highlight == true }.map(\.id)
                if !starred.isEmpty { index.starredStopIds[localId] = starred }
            }
            for ev in nights where isServerUUID(ev.id) {
                // Same list commit sent to syncNight, so the offset is the stop's sort_order.
                let named: [(id: String, name: String)] = ev.stopIds.compactMap { sid in
                    guard let venue = db.items[sid] else { return nil }
                    return (id: sid, name: venue.name)
                }
                let local: [(key: String, sortOrder: Int, name: String)] = named.enumerated().map { offset, stop in
                    (key: stop.id, sortOrder: offset, name: stop.name)
                }
                for (venueId, stopId) in matchStops(local, to: refsByNight[ev.id.lowercased()] ?? []) {
                    index.serverStopIds[venueId] = stopId
                    venueForStop[stopId.lowercased()] = venueId
                }
            }
        }

        let freshRows = (await askedRows).map { Self.withPhotosAdded($0, copyOf: copyOf, by: owner) }
        if let freshRows, perStop || covers, !Task.isCancelled {
            SavedNightPhotos.keep(rows: freshRows, stops: freshStops, for: ids, owner: owner)
        }
        guard let everyones = freshRows ?? (orSaved && !Task.isCancelled ? SavedNightPhotos.rows(for: ids) : nil) else { return index }
        let rows = everyones.filter { StorageObjectRef.isNightPhoto($0.url, of: owner) }
        index.photosLoaded = true
        let shown = await resolveNightPhotoURLs(rows.map { $0.url })
        for row in rows {
            // A row that doesn't point into our own bucket (security audit L4) isn't shown.
            guard let nightId = localNightId[row.nightId.lowercased()], let url = shown[row.url] else { continue }
            index.byNight[nightId, default: []].append(url)
            index.refsByNight[nightId, default: []].append(NightPhotoRef(id: row.id, url: url, stopId: row.stopId))
            if let sid = row.stopId, let venueId = venueForStop[sid.lowercased()] {
                index.byStop[venueId, default: []].append(url)
            } else {
                index.unattached[nightId, default: []].append(url)
            }
        }
        return index
    }

    /// Photo rows with the ones `owner` added to a friend's night moved to their own copy of it (`copyOf`:
    /// friend's night id → copy's id), last and with no id, and the rest of that night's left out.
    static func withPhotosAdded(_ rows: [SBNightPhotoRow], copyOf: [String: String], by owner: String?) -> [SBNightPhotoRow] {
        guard !copyOf.isEmpty else { return rows }
        let added = rows.compactMap { row -> SBNightPhotoRow? in
            guard let copy = copyOf[row.nightId.lowercased()], let owner,
                  StorageObjectRef.nightPhotoAdder(row.url) == owner.lowercased() else { return nil }
            return SBNightPhotoRow(nightId: copy, url: row.url, stopId: nil)
        }
        return rows.filter { copyOf[$0.nightId.lowercased()] == nil } + added
    }
}
