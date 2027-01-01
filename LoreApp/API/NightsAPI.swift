import Foundation
import LoreCore

/// Saving your nights, reading them back, who can see one, and deleting one.
protocol NightsAPI: AnyObject {
    func deleteNight(id: String) async throws
    func deleteNightLater(id: String)
    func removeDeletedNightFiles() async
    func serverStopIds(nightId: String) async throws -> [Int: String]
    func nightIsPrivate(nightId: String) async -> Bool?
    func setNightPrivate(nightId: String, _ isPrivate: Bool) async throws
    @discardableResult
    func syncNight(id: String, title: String, person: String, date: String, score: Double?, bucket: Bucket?,
                   rankIndex: Int?, stops: [SyncStop], taggedFromNightId: String?) async throws -> [String]
    @discardableResult
    func syncNight(id: String, title: String, person: String, date: String, score: Double?, bucket: Bucket?,
                   rankIndex: Int?, stops: [SyncStop], taggedFromNightId: String?,
                   onlyMe: Bool) async throws -> [String]
    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws
    func fetchMyLibrary() async throws -> MyLibrary
    func fetchNightVisibility(nightIds: [String]) async -> [String: Bool]?
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension NightsAPI {
    @discardableResult
    func syncNight(id: String, title: String, person: String, date: String, score: Double?, bucket: Bucket?,
                   rankIndex: Int?, stops: [SyncStop]) async throws -> [String] {
        try await syncNight(id: id, title: title, person: person, date: date, score: score, bucket: bucket,
                            rankIndex: rankIndex, stops: stops, taggedFromNightId: nil)
    }
}

extension SupabaseAPI: NightsAPI {}

extension SupabaseAPI {
    // MARK: Delete night, leave a night

    /// Deleted nights whose files may still be in Storage, for the signed-in account. Kept on this
    /// phone so a cleanup that was cut short is finished later: the photo bucket's links are public.
    private var nightsWithFilesLeft: [String] {
        get {
            guard let uid = userId else { return [] }
            return UserDefaults.standard.stringArray(forKey: "lore.deletedNightFiles.\(uid)") ?? []
        }
        set {
            guard let uid = userId else { return }
            let key = "lore.deletedNightFiles.\(uid)"
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: key) }
            else { UserDefaults.standard.set(newValue, forKey: key) }
        }
    }

    /// The `delete_night` call: deletes the night if it is there and yours, and answers with your
    /// files for it that are still in Storage.
    private func deleteNightRow(_ id: String) async throws -> [SBAccountFile] {
        let data = try await call("/rest/v1/rpc/delete_night", method: "POST", body: ["p_night_id": id])
        return try decode([SBAccountFile].self, data)
    }

    func deleteNight(id: String) async throws {
        guard userId != nil else { throw Err.api("Not signed in.") }
        // Its stops leave the record with the next order, which no longer has them.
        defer { forgetRanks(of: [id]) }
        let files = try await deleteNightRow(id)
        if !files.isEmpty, !nightsWithFilesLeft.contains(id) { nightsWithFilesLeft.append(id) }
    }

    func deleteNightLater(id: String) {
        guard isServerUUID(id), !nightsWithFilesLeft.contains(id) else { return }
        nightsWithFilesLeft.append(id)
    }

    /// Only nights you deleted are in the list, so asking `delete_night` again deletes nothing you
    /// kept: it lists the files left, and deletes a night that couldn't be asked about at the time
    /// (`deleteNightLater`). A night comes off the list once nothing is left.
    func removeDeletedNightFiles() async {
        let uid = userId
        for id in nightsWithFilesLeft {
            do {
                var previous: [SBAccountFile]? = nil
                while true {
                    let files = try await deleteNightRow(id)
                    // Signed out meanwhile: the list now belongs to the next account.
                    guard isStillSignedIn(as: uid) else { return }
                    if files.isEmpty {
                        nightsWithFilesLeft.removeAll { $0 == id }
                        break
                    }
                    // A pass that changed nothing means Storage is refusing. Stop instead of looping.
                    guard files != previous else {
                        throw Err.api("A deleted night's files are still in Storage.")
                    }
                    for (bucket, group) in Dictionary(grouping: files, by: { $0.bucketId }) {
                        for names in chunked(group.map { $0.name }, size: 100) {
                            // "prefixes" are whole object names here, as in deleteAccount.
                            _ = try await call("/storage/v1/object/\(bucket)", method: "DELETE",
                                               body: ["prefixes": names])
                        }
                    }
                    previous = files
                }
            } catch {
                ErrorReporter.shared.report(error, source: "deleteNight.files")
            }
        }
    }

    // MARK: Overlapping nights (behind `LaunchFlags.overlappingNights`)

    /// Server ids of a night's stops by `sort_order`, for per-stop people (`set_stop_people`).
    func serverStopIds(nightId: String) async throws -> [Int: String] {
        guard SupabaseAPI.isUUID(nightId) else { return [:] }
        return try await stopIdsBySortOrder(nightId: nightId)
    }

    /// Whether your night is "Only me" (#132's `nights.visibility`). Nil when it can't tell:
    /// a local-only id, no answer, or a database without the column yet (before #132).
    func nightIsPrivate(nightId: String) async -> Bool? {
        guard SupabaseAPI.isUUID(nightId),
              let data = try? await call("/rest/v1/nights", params: ["id": "eq.\(nightId)", "select": "visibility"]),
              let rows = try? decode([SBNightVisibility].self, data),
              let row = rows.first else { return nil }
        return row.isPrivate
    }

    /// Switches your night between "Only me" and public: `PATCH nights?id=eq.<id>` with
    /// `{"visibility": ...}`, the switch #132 documents. Only the owner's row changes; if none
    /// did (not yours, or gone), it throws.
    ///
    /// Making a night private also removes its saved share card: the link in `card_url` and the
    /// file in Storage (`removePrivateNightCards`). The card is read first, because once
    /// 20261216210000 is applied the server clears `card_url` as the night goes private.
    func setNightPrivate(nightId: String, _ isPrivate: Bool) async throws {
        let card = isPrivate ? (try? await nightCardState(nightId))?.cardUrl : nil
        let data = try await call("/rest/v1/nights", method: "PATCH",
                                  params: ["id": "eq.\(nightId)", "select": "visibility"],
                                  body: ["visibility": isPrivate ? "private" : "public"],
                                  prefer: "return=representation")
        let rows = try decode([SBNightVisibility].self, data)
        guard rows.first?.isPrivate == isPrivate else {
            throw Err.api("Couldn't change who can see this night. Try again.")
        }
        guard isPrivate else { return }
        await removePrivateNightCards(nightId: nightId, knownCard: card)
        // Before 20261216210000 the row still names the card; it is gone now.
        if card != nil {
            _ = try? await call("/rest/v1/nights", method: "PATCH",
                                params: ["id": "eq.\(nightId)", "card_url": "not.is.null"],
                                body: ["card_url": NSNull()], prefer: "return=minimal")
        }
    }

    /// Server ids of a night's stops, keyed by `sort_order` (their position in the night).
    private func stopIdsBySortOrder(nightId: String) async throws -> [Int: String] {
        var out: [Int: String] = [:]
        for r in try await stopRows(nightId: nightId) {
            if let i = r.sortOrder { out[i] = r.id }
        }
        return out
    }

    /// Every stop of the night on the server: its id and `sort_order`.
    func stopRows(nightId: String) async throws -> [(id: String, sortOrder: Int?)] {
        let data = try await call("/rest/v1/stops",
                                  params: ["night_id": "eq.\(nightId)", "select": "id,sort_order"])
        struct StopIdRow: Decodable { let id: String; let sort_order: Int? }
        return try decode([StopIdRow].self, data).map { ($0.id, $0.sort_order) }
    }

    private static let rankingKeys = ["bucket", "rank_index", "category_rank"]

    private func stripRankingKeys(_ body: Any) -> Any {
        if let d = body as? [String: Any] {
            return d.filter { !Self.rankingKeys.contains($0.key) }
        }
        if let rows = body as? [[String: Any]] {
            return rows.map { $0.filter { !Self.rankingKeys.contains($0.key) } }
        }
        return body
    }

    /// Sends a write. If it fails only because the ranking columns are missing,
    /// retries once without them and returns true ("columns missing").
    private func writeWithRankingFallback(_ path: String, method: String, params: [String: String] = [:],
                                          body: Any) async throws -> Bool {
        do {
            _ = try await call(path, method: method, params: params, body: body, prefer: "return=minimal")
            return false
        } catch let err where isMissingRankingColumn(err.localizedDescription) {
            let stripped = stripRankingKeys(body)
            if let d = stripped as? [String: Any], d.isEmpty { return true }
            _ = try await call(path, method: method, params: params, body: stripped, prefer: "return=minimal")
            return true
        }
    }

    /// Saves a new night and its stops, including bucket and rank order, then uploads
    /// any staged stop photos and ticks matching want-to-try places. Each ranked stop is saved
    /// with its rank in one call, `add_stop_with_rank` (see `newNightStopWrites`).
    /// Throws `RankingColumnsMissingError` after saving if the nights table lacks the rank columns.
    /// Stops are never saved without their rank: a failed stop write throws `NightSavedStopsFailedError`,
    /// which says how many of the night's stops did save. The staged photos of the stops that did
    /// save still upload; only those of stops that didn't are marked failed (`stagedPhotosBySavedStop`).
    /// Returns lines for things that didn't save even though the night did (tagged friends).
    @discardableResult
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String? = nil) async throws -> [String] {
        try await syncNight(id: id, title: title, person: person, date: date, score: score, bucket: bucket,
                            rankIndex: rankIndex, stops: stops, taggedFromNightId: taggedFromNightId, onlyMe: false)
    }

    /// `onlyMe`: the night's first write already says "visibility":"private", so no push, no feed row
    /// and no friend ever sees it. Nothing here falls back to a shared save.
    @discardableResult
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String?, onlyMe: Bool) async throws -> [String] {
        let staged = await StopPhotoUploads.shared.claim(nightId: id)
        let tags = NightTagQueue.shared.take(nightId: id)
        let ownsPass = !staged.isEmpty
        guard let uid = userId else {
            await StopPhotoUploads.shared.fail(staged, reason: "Sign in again to upload these photos.")
            if ownsPass { await StopPhotoUploads.shared.release(nightId: id) }
            NightTagQueue.shared.stage(tags, nightId: id)
            throw Err.api("Not signed in, so this night was not saved to the server.")
        }
        // Whatever this leaves on the server (all of it, part of it, or an earlier try's older ranks),
        // the next order sends this night's and its stops' places.
        defer { forgetRanks(of: [id] + stops.map(\.id)) }
        var missing = false
        var nightSaved = false
        // Stops that reached the server (or already had), so a partial failure only fails the
        // photos of the stops that didn't save.
        var savedStopIds = Set<String>()
        var warnings: [String] = []
        let stopIdBySort = Dictionary(uniqueKeysWithValues: stops.enumerated().map { ($0.offset, $0.element.id) })
        // A stop tag staged by its place gets that stop's own id (the place is in `stops`, the
        // order this save sends), so it can wait for and follow its stop like any other.
        let nightWideTags = tags.filter { !$0.isStopTag }
        let stopTags = tags.filter(\.isStopTag).map { t -> PendingNightTag in
            guard t.stopId == nil, let i = t.stopIndex, let sid = stopIdBySort[i], SupabaseAPI.isUUID(sid) else { return t }
            var tagged = t
            tagged.stopId = sid
            return tagged
        }
        // Every tag not on the server yet. Whatever is left when this returns or throws goes back
        // in `NightTagQueue`, and from there into the night outbox, to be sent again.
        var tagsLeft = tags
        do {
            // Title and person are one-line values: never send a newline (see `singleLineText`).
            var nb: [String: Any] = ["id": id, "user_id": uid, "title": singleLineText(title),
                                     "person": singleLineText(person), "date": date]
            if let s = score, s.isFinite { nb["score"] = s }
            if let b = bucket { nb["bucket"] = b.rawValue }
            if let r = rankIndex { nb["rank_index"] = r }
            // Your own ranking of a night a friend tagged you in; compare_night() joins on it.
            let source = taggedFromNightId.flatMap { SupabaseAPI.isUUID($0) ? $0 : nil }
            if let source { nb["tagged_from_night_id"] = source }
            if onlyMe { nb["visibility"] = "private" }
            do {
                var copy: RankedCopyRow? = nil
                // `save_ranked_copy` has no way to say Only me and would save it shared: an Only me
                // copy goes in as a row of its own (its insert trigger still allows one link a night).
                if let source, !onlyMe { copy = try await saveRankedCopy(nb, source: source) }
                if let copy, copy.nightId.lowercased() == id.lowercased() {
                    // There from an earlier try: bring it up to date, as below.
                    if !copy.created { try await updateNight(id: id, title: title, person: person, date: date) }
                } else {
                    // You have a copy of that night already. This one isn't saved over it or beside
                    // it, unless stop photos came with it: those are kept, on a night of its own.
                    if let copy {
                        guard !staged.isEmpty else { throw AlreadyRankedCopyError(copyId: copy.nightId) }
                        nb["tagged_from_night_id"] = nil
                    }
                    missing = try await writeWithRankingFallback("/rest/v1/nights", method: "POST", body: nb)
                }
            } catch let error as Err where error.isUniqueViolation {
                // Sent again after a try whose reply never arrived: the night made it last time.
                // Its id is a UUID made on this phone, so it can't be someone else's night. The row
                // there is as it was then, so bring it up to date with edits made since.
                // Only me first: that earlier try may have saved it shared, and nothing more goes
                // on it until the server has it private.
                if onlyMe { try await setNightPrivate(nightId: id, true) }
                try await updateNight(id: id, title: title, person: person, date: date)
            }
            nightSaved = true
            let nightWide = await sendNightTags(nightWideTags, nightId: id, taggedBy: uid)
            if let w = nightWide.failureLine { warnings.append(w) }
            // Stop tags wait for their stops, below.
            tagsLeft = nightWide.left + stopTags

            if !stops.isEmpty {
                let writes = newNightStopWrites(stops, nightId: id)
                // Stops that reached the server, for the banner if a later one fails.
                var savedStops = 0
                // A ranked stop is saved with its rank in one call (add_stop_with_rank), so it
                // never lands unranked. One call per stop, in timeline order; the first failure
                // stops the rest and surfaces as NightSavedStopsFailedError.
                for p in writes.ranked {
                    do {
                        do {
                            try await saveRankedNewStop(p)
                        } catch let err as Err where err.isMissingColumn && p.latitude != nil
                                                   && !isMissingRankingColumn(err.localizedDescription) {
                            // Only before the stop_coordinates migration: same stop and rank, no coordinates.
                            try await saveRankedNewStop(p.withoutCoordinates)
                        }
                    } catch let error where isStopAlreadySaved(error) {
                        // Re-sending a half-saved night: this stop made it last time.
                    } catch {
                        throw NightSavedStopsFailedError(reason: plainMessage(error, fallback: "Try again."), alsoFailed: warnings,
                                                         saved: savedStops, total: stops.count,
                                                         kind: sendFailureKind(error))
                    }
                    savedStops += 1
                    if let sid = p.stopId { savedStopIds.insert(sid) }
                }
                // Stops without a full rank, as rows. Never retried without their rank columns.
                let sb = writes.rows
                let groups = Dictionary(grouping: sb) { $0.keys.sorted().joined(separator: ",") }
                for key in groups.keys.sorted() {
                    let rows = groups[key] ?? []
                    let post: ([[String: Any]]) async throws -> Void = { rows in
                        do {
                            _ = try await self.call("/rest/v1/stops", method: "POST", body: rows,
                                                    prefer: "return=minimal")
                        } catch let err where retriesSyncStopsWithoutCoordinates(err, rows: rows) {
                            _ = try await self.call("/rest/v1/stops", method: "POST",
                                                    body: stopRowsWithoutCoordinates(rows),
                                                    prefer: "return=minimal")
                        }
                    }
                    do {
                        do {
                            try await post(rows)
                        } catch let error where isStopAlreadySaved(error) && rows.count > 1 {
                            // Re-sending a half-saved night: some of these stops made it last
                            // time, and Postgres refuses the whole batch for them. One at a time,
                            // a 23505 counts as saved, as it does for a ranked stop.
                            for row in rows {
                                do { try await post([row]) } catch let e where isStopAlreadySaved(e) {}
                            }
                        } catch let error where isStopAlreadySaved(error) {
                            // The one stop is already there.
                        }
                    } catch {
                        throw NightSavedStopsFailedError(reason: plainMessage(error, fallback: "Try again."), alsoFailed: warnings,
                                                         saved: savedStops, total: stops.count,
                                                         kind: sendFailureKind(error))
                    }
                    savedStops += rows.count
                    savedStopIds.formUnion(rows.compactMap { $0["id"] as? String })
                }
            }
            // Once every stop is there, and before the photos: a try that stops here has sent none twice.
            if let last = stops.last, last.leftMinutes != nil {
                do {
                    try await saveStopEnd(last.leftMinutes, stopId: last.id, nightId: id)
                } catch {
                    throw NightSavedStopsFailedError(reason: plainMessage(error, fallback: "Try again."), alsoFailed: warnings,
                                                     saved: stops.count, total: stops.count,
                                                     kind: sendFailureKind(error))
                }
            }
            // Only to stops that are on the server now (saved, or already there): a tag on any
            // other stop is never sent, so it can't fail. One on a stop of this night waits for
            // it; one on a stop no longer in the night has nothing to go to and is dropped.
            let onStops = await sendNightTags(stopTags, nightId: id, taggedBy: uid, stopsOnServer: savedStopIds)
            if let w = onStops.failureLine { warnings.append(w) }
            let nightStops = Set(stops.map { $0.id.lowercased() })
            tagsLeft = nightWide.left + onStops.left.filter { t in t.stopId.map { nightStops.contains($0.lowercased()) } ?? true }
            await uploadStagedStopPhotos(staged, nightId: id, uid: uid, stopIdBySort: stopIdBySort,
                                         stopNames: stops.map { $0.name })
            let logged = stops.map { s -> (name: String, placeId: String?) in (s.name, nil) }
            do { try await markWantToTryDone(matching: logged) } catch { /* best effort */ }
        } catch {
            // No night to tag yet: the tags wait in the queue for the night's next try. A stop
            // that didn't save: its tags wait (in the night outbox) to follow it.
            if nightSaved {
                NightTagQueue.shared.keepLeft(tagsLeft, nightId: id)
            } else {
                NightTagQueue.shared.requeue(tagsLeft, nightId: id)
            }
            let reason = !isServerUUID(id) ? Self.notOnServer
                : nightSaved ? "This stop didn't save, so its photos have nothing to attach to."
                : "This night didn't save to the server, so its photos can't attach."
            let split = stagedPhotosBySavedStop(staged, stops: stops, savedStopIds: savedStopIds)
            await uploadStagedStopPhotos(split.saved, nightId: id, uid: uid, stopIdBySort: stopIdBySort,
                                         stopNames: stops.map { $0.name })
            await StopPhotoUploads.shared.fail(split.unsaved, reason: reason)
            if ownsPass { await StopPhotoUploads.shared.release(nightId: id) }
            throw error
        }
        if ownsPass { await StopPhotoUploads.shared.release(nightId: id) }
        // Tags that didn't land (a failed write): left for `AppModel` to keep in the outbox.
        NightTagQueue.shared.keepLeft(tagsLeft, nightId: id)
        if missing { throw RankingColumnsMissingError(alsoFailed: warnings) }
        return warnings
    }

    /// What `save_ranked_copy` answered: your copy of the friend's night, and whether this call made it.
    private struct RankedCopyRow: Decodable {
        let nightId: String
        let created: Bool
        enum CodingKeys: String, CodingKey { case created; case nightId = "night_id" }
    }

    /// Saves your own ranking of a friend's night, once per person and night, with the values of its
    /// `nights` row (20261222160000_resilience_idempotency_rpcs.sql). When you already have one it
    /// comes back and nothing is written. Nil when the server doesn't have the function yet: the row
    /// is then inserted as any other night's.
    private func saveRankedCopy(_ row: [String: Any], source: String) async throws -> RankedCopyRow? {
        var body: [String: Any] = ["p_source": source]
        for key in ["id", "title", "person", "date", "score", "bucket", "rank_index"] {
            if let value = row[key] { body["p_\(key)"] = value }
        }
        do {
            let data = try await call("/rest/v1/rpc/save_ranked_copy", method: "POST", body: body)
            guard let copy = try decode([RankedCopyRow].self, data).first else {
                throw Err.api("The server didn't send the saved night back.")
            }
            return copy
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// PATCHes rank fields on nights and stops that already exist, so an insert
    /// that shifts neighbors keeps the server in step.
    /// Takes your whole order, and sends the rows the server isn't known to have (`RankRecord`): no
    /// requests at all when nothing changed. After a write that may or may not have landed, all of
    /// them go again. A record that is getting old is read from the server again first, in one request.
    /// Every row is attempted even if an earlier one fails, unless the connection is gone: then it
    /// stops there. Each row would wait out its own timeout, a minute apiece, and every later write
    /// (the next night included) waits behind this one; the whole order is sent again later anyway.
    /// Afterwards it throws one error: the first unexpected failure, or else `RankingColumnsMissingError`.
    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
        guard let uid = userId else { return }
        try await rereadRanksIfOld(uid)
        let due = rankRecordLock.withLock {
            rankRecord.begin(nights: nights, stops: stops, for: uid, now: rankRecordNow())
        }
        var missing = false
        var firstError: Error? = nil
        // A row may have landed without this phone hearing of it.
        var unsure = false
        defer { rankRecordLock.withLock { rankRecord.finish(due, isCertain: !unsure && !missing) } }
        /// Whether the row went out as this account. Sent as anyone else, it changed nothing however
        /// the server answered.
        func sentAsMe() -> Bool { accessToken != nil && userId == uid }
        for n in due.nights {
            var body: [String: Any] = [:]
            if let s = n.score, s.isFinite { body["score"] = s }
            if !missing {
                body["bucket"] = n.bucket.rawValue
                body["rank_index"] = n.rankIndex
            }
            guard !body.isEmpty else { continue }
            do {
                if try await writeWithRankingFallback("/rest/v1/nights", method: "PATCH",
                                                      params: ["id": "eq.\(n.id)"], body: body) {
                    missing = true
                } else if sentAsMe() {
                    rankRecordLock.withLock { rankRecord.saved(n, in: due) }
                } else {
                    unsure = true
                }
            } catch {
                if !Self.wasRefused(error) { unsure = true }
                if ConnectionWatch.isConnectionError(error) { throw error }
                if firstError == nil { firstError = error }
            }
        }
        if !missing {
            for s in due.stops {
                let body: [String: Any] = ["bucket": s.bucket.rawValue, "category_rank": s.categoryRank]
                do {
                    if try await writeWithRankingFallback("/rest/v1/stops", method: "PATCH",
                                                          params: ["id": "eq.\(s.id)"], body: body) {
                        missing = true
                        break
                    }
                    if sentAsMe() {
                        rankRecordLock.withLock { rankRecord.saved(s, in: due) }
                    } else {
                        unsure = true
                    }
                } catch {
                    if !Self.wasRefused(error) { unsure = true }
                    if ConnectionWatch.isConnectionError(error) { throw error }
                    if firstError == nil { firstError = error }
                }
            }
        }
        if let e = firstError { throw e }
        if missing { throw RankingColumnsMissingError() }
    }

    /// The server read the write and said no, so it changed nothing. Any other failure can have landed.
    private static func wasRefused(_ error: Error) -> Bool {
        error is Err && sendFailureKind(error) == .refused
    }

    /// Another write made, changed or deleted these rows, or may have: the next order sends them.
    func forgetRanks(of ids: [String]) {
        rankRecordLock.withLock { rankRecord.forget(ids) }
    }

    /// Your rankings may have changed on another phone since the server was last asked. Not read, they
    /// go whole (`RankRecord.begin`), unless the connection is gone: then nothing would get through.
    private func rereadRanksIfOld(_ uid: String) async throws {
        let ticket = rankRecordLock.withLock { () -> RankRecord.ReadTicket? in
            let now = rankRecordNow()
            return rankRecord.needsRead(for: uid, now: now) ? rankRecord.startRead(now: now) : nil
        }
        guard let ticket else { return }
        do {
            // Nights past the server's row limit are missing from the answer, so they are sent.
            let data = try await call("/rest/v1/nights", params: [
                "user_id": "eq.\(uid)",
                "select": "id,bucket,rank_index,score,stops(id,bucket,category_rank)",
            ])
            recordServerRanks([data], of: uid, ticket: ticket)
        } catch {
            if ConnectionWatch.isConnectionError(error) { throw error }
        }
    }

    /// Only what places a night and its stops in your rankings.
    private struct ServerRanks: Decodable {
        struct Stop: Decodable {
            let id: String?
            let bucket: String?
            let category_rank: Int?
            var row: StopRankRow? {
                guard let id, let bucket = bucket.flatMap(Bucket.init(rawValue:)), let category_rank else { return nil }
                return StopRankRow(id: id, bucket: bucket, categoryRank: category_rank)
            }
        }
        let id: String
        let bucket: String?
        let rank_index: Int?
        let score: Double?
        let stops: [Stop]?
        var row: NightRankRow? {
            guard let bucket = bucket.flatMap(Bucket.init(rawValue:)), let rank_index else { return nil }
            return NightRankRow(id: id, bucket: bucket, rankIndex: rank_index, score: score)
        }
    }

    /// `pages` are all of an account's nights, as the server answered.
    private func recordServerRanks(_ pages: [Data], of uid: String, ticket: RankRecord.ReadTicket?) {
        guard let nights = try? pages.flatMap({ try decode([ServerRanks].self, $0) }) else { return }
        rankRecordLock.withLock {
            rankRecord.read(nights: nights.compactMap(\.row),
                            stops: nights.flatMap { ($0.stops ?? []).compactMap(\.row) },
                            for: uid, ticket: ticket)
        }
    }

    /// The most rows the server answers with at once.
    private static let libraryPageSize = 1000
    /// Longer than other reads (`ReadLimits`): it is the biggest, editing waits for it, and last time's
    /// nights are on screen meanwhile.
    static let libraryTimeout: TimeInterval = 30

    /// Loads the signed-in user's nights and stops, oldest first, and rebuilds the local database.
    func fetchMyLibrary() async throws -> MyLibrary {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let ranksTicket = rankRecordLock.withLock { rankRecord.startRead(now: rankRecordNow()) }
        let withRanks = "id,user_id,title,person,date,score,created_at,bucket,rank_index,"
            + "stops(id,name,category,subtype,area,highlight,sort_order,time_minutes,latitude,longitude,bucket,category_rank)"
        // "Rank it too" links. Asked for on top of everything else, so a database without the
        // column steps down to `withRanks` and loses only the links.
        let withLinks = "id,user_id,title,person,date,score,created_at,bucket,rank_index,tagged_from_night_id,"
            + "stops(id,name,category,subtype,area,highlight,sort_order,time_minutes,latitude,longitude,bucket,category_rank)"
        let ranksOnly = "id,user_id,title,person,date,score,created_at,bucket,rank_index,"
            + "stops(id,name,category,subtype,area,highlight,sort_order,time_minutes,bucket,category_rank)"
        let withoutRanks = "id,user_id,title,person,date,score,created_at,"
            + "stops(id,name,category,subtype,area,highlight,sort_order,time_minutes)"
        func params(_ select: String) -> [String: String] {
            // By id too, so nights made in the same moment keep their order from page to page.
            ["user_id": "eq.\(uid)", "select": select, "order": "created_at.asc,id.asc"]
        }
        func missingColumn(_ error: Error) -> Bool {
            (error as? Err)?.isMissingColumn == true || isMissingRankingColumn(error.localizedDescription)
        }
        /// Richest first; each step leaves out columns an older database doesn't have.
        let steps = [withLinks, withRanks, ranksOnly, withoutRanks]
        var step = 0
        // Who can see each night (#132), asked for on its own, so a database without it loses only that.
        var asksVisibility = true
        // When the last stop ended, the same way.
        var asksEnds = stopEndsLive != false
        /// The columns this database has, for the pages after the first.
        var settled = ""
        var answer: Data?
        while answer == nil {
            settled = asksVisibility ? "visibility," + steps[step] : steps[step]
            if asksEnds { settled = settled.replacingOccurrences(of: "time_minutes", with: "time_minutes," + Self.stopEnd) }
            do {
                answer = try await call("/rest/v1/nights", params: params(settled), timeout: Self.libraryTimeout)
            } catch let error where missingColumn(error) {
                if asksEnds, Self.isMissingStopEnd(error) {
                    asksEnds = false
                    stopEndsLive = false
                } else if asksVisibility, error.localizedDescription.lowercased().contains("visibility") {
                    asksVisibility = false
                } else if step + 1 < steps.count {
                    step += 1
                } else {
                    throw error
                }
            }
        }
        if asksEnds { stopEndsLive = true }
        let available = step < steps.count - 1
        let linksAsked = step == 0
        let data = answer ?? Data()
        var nights = try decode([SBNight].self, data)
        var pages = [data]
        // The server hands out at most `libraryPageSize` rows at a time, oldest first, so a longer
        // library was missing its newest nights. A full page means there may be more.
        let select = settled
        var known = Set(nights.map(\.id))
        var pageCount = nights.count
        var asked = nights.count
        while pageCount >= Self.libraryPageSize {
            var next = params(select)
            next["offset"] = String(asked)
            next["limit"] = String(Self.libraryPageSize)
            let data = try await call("/rest/v1/nights", params: next, timeout: Self.libraryTimeout)
            let page = try decode([SBNight].self, data)
            pages.append(data)
            pageCount = page.count
            asked += page.count
            nights += page.filter { known.insert($0.id).inserted }
        }
        // A re-rank from here on sends only what it changes.
        if available { recordServerRanks(pages, of: uid, ticket: ranksTicket) }
        return MyLibrary(db: buildLibraryDatabase(nights), rankingColumnsAvailable: available,
                         copyLinks: linksAsked ? libraryCopyLinks(nights) : nil)
    }

    /// Whether each of your nights is "Only me", keyed by lowercased night id ("Try this night"
    /// hides itself on a private night). A read-only select of its own:
    /// `nights?id=in.(…)&select=id,visibility`, in chunks. Before #132 (no `visibility` column)
    /// there are no private nights, so every night comes back public. Nil when it couldn't tell
    /// (signed out, offline, any other error): the caller then treats them as unknown.
    func fetchNightVisibility(nightIds: [String]) async -> [String: Bool]? {
        guard isLoggedIn else { return nil }
        let ids = Array(Set(nightIds.filter { isServerUUID($0) }.map { $0.lowercased() })).sorted()
        guard !ids.isEmpty else { return [:] }
        struct Row: Decodable {
            let id: String
            let visibility: String?
        }
        var out: [String: Bool] = [:]
        for chunk in chunked(ids) {
            do {
                let data = try await call("/rest/v1/nights", params: [
                    "id": "in.(\(chunk.joined(separator: ",")))",
                    "select": "id,visibility",
                ])
                for row in try decode([Row].self, data) {
                    out[row.id.lowercased()] = row.visibility == "private"
                }
            } catch {
                guard (error as? Err)?.isMissingColumn == true else { return nil }
                for id in chunk { out[id] = false }
            }
        }
        return out
    }
}

/// `nights?select=visibility`: "public" or "private" (#132).
struct SBNightVisibility: Decodable, Equatable {
    let visibility: String
    var isPrivate: Bool { visibility == "private" }
}
