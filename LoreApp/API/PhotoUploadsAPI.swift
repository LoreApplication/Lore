import Foundation
import LoreCore

/// Sending night and stop photos to the server.
protocol PhotoUploadsAPI: AnyObject {
    func uploadNightPhoto(_ jpeg: Data, nightId: String) async throws -> String
    @discardableResult
    func uploadNightPhotos(_ images: [Data], nightId: String, landed: @Sendable (Int) -> Void) async -> [String]
    func uploadKeptNightPhoto(_ jpeg: Data, nightId: String, photoId: String, landedAt known: String?,
                              noteURL: (String) -> Void) async throws
    func uploadPendingStopPhotos(_ batch: [PendingStopPhoto], nightId: String) async
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension PhotoUploadsAPI {
    @discardableResult
    func uploadNightPhotos(_ images: [Data], nightId: String) async -> [String] {
        await uploadNightPhotos(images, nightId: nightId, landed: { _ in })
    }
}

extension SupabaseAPI: PhotoUploadsAPI {}

extension SupabaseAPI {
    /// Uploads a night photo to the `night-photos` bucket and adds its row. The row (and the
    /// return value) is the object path, not a URL: screens sign it before showing it.
    func uploadNightPhoto(_ jpeg: Data, nightId: String) async throws -> String {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        // A random name, so the link can't be guessed from the night id and upload time.
        let path = "\(uid)/\(nightId)/\(UUID().uuidString.lowercased()).jpg"
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/night-photos/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        rq.httpBody = jpeg
        let (_, resp) = try await send(rq, upload: jpeg, label: "POST /storage/v1/object/night-photos", asSession: true)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            throw StorageUploadError(status: h.statusCode)
        }
        _ = try await call("/rest/v1/night_photos", method: "POST",
                           body: ["night_id": nightId, "user_id": uid, "url": path],
                           prefer: "return=minimal")
        return path
    }

    /// Uploads several photos for a night. Returns one message per failed photo. `landed` is
    /// called with each photo's index as soon as that photo is on the server.
    @discardableResult
    func uploadNightPhotos(_ images: [Data], nightId: String,
                           landed: @Sendable (Int) -> Void = { _ in }) async -> [String] {
        var errors: [String] = []
        for (i, data) in images.enumerated() {
            do {
                _ = try await uploadNightPhoto(data, nightId: nightId)
                landed(i)
            } catch {
                errors.append("Photo \(i + 1) didn't upload. \(plainMessage(error, fallback: "Try again."))")
            }
        }
        return errors
    }

    /// Uploads one photo of a new night kept in the night outbox, so that sending it again never
    /// stores it twice: the object is named by the photo's own id (made on the phone), so a second
    /// upload lands on the same object, and once the bytes are up `noteURL` records where (the
    /// outbox keeps it) before the photo's row is added. A try that already has `landedAt` only
    /// adds the row, and only if the earlier try didn't.
    func uploadKeptNightPhoto(_ jpeg: Data, nightId: String, photoId: String, landedAt known: String?,
                              noteURL: (String) -> Void) async throws {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let url: String
        if let known {
            url = known
            if try await photoRowExists(url) { return }
        } else {
            let path = "\(uid)/\(nightId.lowercased())/\(photoId.lowercased()).jpg"
            url = try await putStopPhotoObject(jpeg, path: path)
            noteURL(url)
        }
        _ = try await call("/rest/v1/night_photos", method: "POST",
                           body: ["night_id": nightId, "user_id": uid, "url": url],
                           prefer: "return=minimal")
    }

    // MARK: Stop photos

    static let notOnServer = "This night only exists on this phone, so its photos can't attach."

    /// Short reason for a failed stop photo, shown next to Retry.
    static func photoProblem(_ error: Error) -> String {
        if let e = error as? Err, e.isMissingColumn {
            return "The photo uploaded, but the server can't link photos to stops until the night_photos.stop_id migration is applied."
        }
        if error is URLError { return "No connection. The photos are kept on this phone for a retry." }
        return plainMessage(error, fallback: "The photo didn't upload. Try again.")
    }

    /// Right after `syncNight` inserted the stops: ties each staged photo to the stop row made for
    /// it (by sort_order, and only if the name there still matches) and uploads it on its own.
    func uploadStagedStopPhotos(_ staged: [PendingStopPhoto], nightId: String, uid: String,
                                        stopIdBySort: [Int: String], stopNames: [String]) async {
        for var item in staged where item.belongs(to: uid) {
            if item.stopId == nil, let sid = stopIdBySort[item.sortOrder],
               stopNames.indices.contains(item.sortOrder),
               sameStopName(stopNames[item.sortOrder], item.stopName) {
                item.stopId = sid
            }
            guard let stopId = item.stopId else {
                item.problem = "Couldn't find this stop on the server yet."
                await StopPhotoUploads.shared.update(item)
                continue
            }
            await uploadStopPhoto(item, stopId: stopId, nightId: nightId, uid: uid)
        }
    }

    /// One pass over a night's waiting stop photos (the Retry button, or photos added in Edit night).
    /// Looks up stop ids it doesn't have yet, uploads each photo on its own, and writes every failure
    /// back to `StopPhotoUploads`. Never inserts the night or its stops.
    func uploadPendingStopPhotos(_ batch: [PendingStopPhoto], nightId: String) async {
        guard !batch.isEmpty else { return }
        guard let uid = userId else {
            await StopPhotoUploads.shared.fail(batch, reason: "Sign in again to upload these photos.")
            return
        }
        guard isServerUUID(nightId) else {
            await StopPhotoUploads.shared.fail(batch, reason: Self.notOnServer)
            return
        }
        // Photos dropped since the batch was taken (log out clears the queue) are not sent.
        var work: [PendingStopPhoto] = []
        for photo in batch where photo.belongs(to: uid) {
            if await StopPhotoUploads.shared.isQueued(photo.id) { work.append(photo) }
        }
        guard !work.isEmpty else { return }
        // Another photo of the same stop may already carry its stops.id (Edit night stages photos
        // with it). Reuse it first. Otherwise that id counts as "claimed" below and this stop's other
        // photos fail, or land on a different stop that has the same name.
        var known: [String: String] = [:]   // local stop id -> stops.id
        for photo in work {
            if let sid = photo.stopId { known[photo.localStopId] = sid }
        }
        for i in work.indices where work[i].stopId == nil {
            work[i].stopId = known[work[i].localStopId]
        }
        if work.contains(where: { $0.stopId == nil }) {
            do {
                let refs = try await fetchStopRefs(nightIds: [nightId])
                var seen = Set<String>()
                let unresolved = work.filter { $0.stopId == nil && seen.insert($0.localStopId).inserted }
                let local: [(key: String, sortOrder: Int, name: String)] = unresolved.map { photo in
                    (key: photo.localStopId, sortOrder: photo.sortOrder, name: photo.stopName)
                }
                // Rows already tied to other local stops can't be matched again.
                let matched = matchStops(local, to: refs, claimed: Set(known.values))
                for i in work.indices where work[i].stopId == nil {
                    work[i].stopId = matched[work[i].localStopId]
                }
                let lost = work.filter { $0.stopId == nil }
                if !lost.isEmpty {
                    var nightThere = true
                    if refs.isEmpty { nightThere = try await nightExists(nightId) }
                    await StopPhotoUploads.shared.fail(lost, reason: nightThere
                        ? "This stop isn't on the server, so its photos can't attach."
                        : "This night never reached the server, so its photos can't attach.")
                }
            } catch {
                await StopPhotoUploads.shared.fail(work.filter { $0.stopId == nil },
                                                   reason: Self.photoProblem(error))
            }
        }
        for item in work {
            guard let stopId = item.stopId else { continue }
            await uploadStopPhoto(item, stopId: stopId, nightId: nightId, uid: uid)
        }
    }

    /// One photo: the bucket object (unless an earlier try already put it there), then its row.
    /// Checks the photo is still queued before each request: after log out (`StopPhotoUploads.removeAll`)
    /// a pass that was already running sends nothing more, so the last account's photos never go out
    /// with the next account's session.
    private func uploadStopPhoto(_ item: PendingStopPhoto, stopId: String, nightId: String, uid: String) async {
        guard await StopPhotoUploads.shared.isQueued(item.id) else { return }
        var item = item
        item.stopId = stopId
        do {
            let stored: String
            // Only a value the database accepts for this night (security audit L4) is reused.
            // Anything else in the queue is dropped and the photo uploaded again from the phone.
            if let uploaded = item.url, let path = nightPhotoPath(uploaded),
               StorageObjectRef.isStorableRef(path, bucket: nightPhotoBucket, uid: uid, nightId: nightId, base: base) {
                // Queued by an older build, this is the object's full public URL; the row gets
                // the path either way.
                stored = path
                // The row may have gone in last time even though the reply never arrived.
                if try await photoRowExists(stored) {
                    await StopPhotoUploads.shared.finish(item)
                    return
                }
            } else {
                guard let jpeg = await StopPhotoUploads.shared.jpeg(for: item.id) else {
                    item.problem = "This photo isn't on the phone any more. Discard it."
                    await StopPhotoUploads.shared.update(item)
                    return
                }
                let path = "\(uid)/\(nightId.lowercased())/\(stopId.lowercased())/\(item.id).jpg"
                stored = try await putStopPhotoObject(jpeg, path: path)
                item.url = stored
                await StopPhotoUploads.shared.update(item)
            }
            guard await StopPhotoUploads.shared.isQueued(item.id) else { return }
            _ = try await call("/rest/v1/night_photos", method: "POST",
                               body: ["night_id": nightId, "user_id": uid, "url": stored, "stop_id": stopId],
                               prefer: "return=minimal")
            await StopPhotoUploads.shared.finish(item)
        } catch {
            item.problem = Self.photoProblem(error)
            await StopPhotoUploads.shared.update(item)
        }
    }

    /// Puts JPEG bytes in the `night-photos` bucket and returns the object path (what the row
    /// stores). Object names are one uuid per photo, so "already exists" means an earlier try of
    /// this same photo landed.
    func putStopPhotoObject(_ jpeg: Data, path: String) async throws -> String {
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/night-photos/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        // Goes through `send` like the other uploads, so an expired login is refreshed and the
        // upload retried once with the new token (#50, #60).
        let (data, resp) = try await send(rq, upload: jpeg, label: "POST /storage/v1/object/night-photos", asSession: true)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            let body = String(data: data, encoding: .utf8) ?? ""
            if h.statusCode == 409 || body.contains("Duplicate") || body.contains("already exists") { return path }
            throw StorageUploadError(status: h.statusCode)
        }
        return path
    }

    /// Whether a `night_photos` row already points at this object. A row from an older build
    /// holds the full public URL and a newer one the path, so both forms are asked for.
    func photoRowExists(_ stored: String) async throws -> Bool {
        let data = try await call("/rest/v1/night_photos",
                                  params: ["url": Self.photoRowURLFilter(stored, base: base),
                                           "select": "url", "limit": "1"])
        return !((try? decode([SBPhotoRow].self, data)) ?? []).isEmpty
    }

    /// PostgREST filter matching a night photo row by its object, stored either way:
    /// `in.("<path>","<public URL>")`.
    static func photoRowURLFilter(_ stored: String, base: String) -> String {
        var forms: [String] = []
        if let path = StorageObjectRef.path(stored, bucket: "night-photos") {
            forms = [path, StorageObjectRef.publicURL(path, bucket: "night-photos", base: base)]
        }
        if !forms.contains(stored) { forms.append(stored) }
        let quoted = forms.map { "\"" + $0.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        return "in.(\(quoted.joined(separator: ",")))"
    }

    private func nightExists(_ id: String) async throws -> Bool {
        let data = try await call("/rest/v1/nights", params: ["id": "eq.\(id)", "select": "id"])
        struct IdOnly: Codable { let id: String }
        return !((try? decode([IdOnly].self, data)) ?? []).isEmpty
    }

    /// Splits ids so an `in.(...)` filter never makes an over-long URL.
    func chunked(_ ids: [String], size: Int = 50) -> [[String]] {
        stride(from: 0, to: ids.count, by: size).map { Array(ids[$0..<min($0 + size, ids.count)]) }
    }
}
