import Foundation
import LoreCore

/// Changing a night that is already saved, and adding a ranked stop to it.
protocol NightEditingAPI: AnyObject {
    var stopEndsLive: Bool? { get }
    func updateNightPerson(id: String, person: String) async throws
    func fetchEditedNight(nightId: String) async throws -> NightEditSnapshot?
    func updateNight(id: String, title: String, person: String, date: String) async throws
    func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws
    func saveEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>) async throws
    func refreshSavedStops(nightId: String, ordered: [SyncStop]) async throws
    func canChangeStopPlace() async -> Bool
    @discardableResult
    func addStopWithRank(_ params: AddStopWithRankParams) async throws -> AddedStopWithRank
    func saveRankedNewStop(_ params: AddStopWithRankParams) async throws
}

extension SupabaseAPI: NightEditingAPI {}

extension SupabaseAPI {
    /// Sets only who a night was with ("Who was there?"), leaving title and date as they are.
    func updateNightPerson(id: String, person: String) async throws {
        _ = try await call("/rest/v1/nights", method: "PATCH",
                           params: ["id": "eq.\(id)"],
                           body: ["person": singleLineText(person)],
                           prefer: "return=minimal")
    }

    func fetchEditedNight(nightId: String) async throws -> NightEditSnapshot? {
        guard isServerUUID(nightId) else { return nil }
        func read(_ columns: String) async throws -> Data {
            try await call("/rest/v1/nights", params: [
                "id": "eq.\(nightId)",
                "select": "title,person,date,stops(id,name,category,subtype,area,highlight,sort_order,\(columns))"
            ])
        }
        let data: Data
        do {
            data = try await read(stopEndsLive == true ? "time_minutes," + Self.stopEnd : "time_minutes")
        } catch let error where Self.isMissingStopEnd(error) {
            stopEndsLive = false
            data = try await read("time_minutes")
        }
        return try decode([EditedNightRow].self, data).first?.snapshot
    }

    func updateNight(id: String, title: String, person: String, date: String) async throws {
        _ = try await call("/rest/v1/nights", method: "PATCH",
                           params: ["id": "eq.\(id)"],
                           body: ["title": singleLineText(title), "person": singleLineText(person), "date": date],
                           prefer: "return=minimal")
    }

    /// Writes the stops from an Edit Night save.
    /// Stops that don't have a row yet are inserted with the same columns as `syncNight`,
    /// bucket and category_rank included. They are never saved without their rank: a failed
    /// insert throws `EditedStopsFailedError`.
    /// Stops that already have a row keep that id (so photos stay attached) and get their
    /// time, highlight, name, and order patched. Stops the edit removed are deleted only
    /// after the inserts land, so a failed insert never leaves the night with fewer stops.
    func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {
        try await writeEditedStops(nightId: nightId, ordered: ordered, removed: nil)
    }

    func saveEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>) async throws {
        try await writeEditedStops(nightId: nightId, ordered: ordered, removed: removed)
    }

    private func writeEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>?) async throws {
        guard isServerUUID(nightId) else { return }
        guard userId != nil else {
            throw Err.api("Not signed in, so these stops were not saved to the server.")
        }
        // New stops go in with the rank they had when this was queued, and one an earlier try sent can
        // have landed late: the next order sends this night's stops again.
        defer { forgetRanks(of: ordered.map(\.id) + (removed ?? [])) }
        let refs = try await fetchStopRefs(nightIds: [nightId])
        let plan = planEditedStopSync(ordered: ordered, serverStopIds: refs.map { $0.id }, removed: removed)

        if !plan.insert.isEmpty {
            // New stops always go with the rank they have. If the insert fails (rank columns included),
            // it surfaces as EditedStopsFailedError; it is never retried without rank.
            let rows = editedStopInsertRows(plan.insert, nightId: nightId)
            let groups = Dictionary(grouping: rows) { $0.keys.sorted().joined(separator: ",") }
            for key in groups.keys.sorted() {
                let rows = groups[key] ?? []
                do {
                    do {
                        _ = try await call("/rest/v1/stops", method: "POST", body: rows,
                                           prefer: "return=minimal")
                    } catch let err where retriesSyncStopsWithoutCoordinates(err, rows: rows) {
                        // Before the stop_coordinates migration runs: once more without
                        // latitude/longitude only. The rank columns stay in the rows.
                        _ = try await call("/rest/v1/stops", method: "POST",
                                           body: stopRowsWithoutCoordinates(rows),
                                           prefer: "return=minimal")
                    }
                } catch {
                    throw EditedStopsFailedError(reason: plainMessage(error, fallback: "Try again."),
                                                 kind: sendFailureKind(error))
                }
            }
            for write in plan.insert {
                do {
                    try await saveStopEnd(write.stop.leftMinutes, stopId: write.stop.id, nightId: nightId)
                } catch {
                    throw EditedStopsFailedError(reason: plainMessage(error, fallback: "Try again."),
                                                 kind: sendFailureKind(error))
                }
            }
            let logged = plan.insert.map { (name: $0.stop.name, placeId: nil as String?) }
            do { try await markWantToTryDone(matching: logged) } catch { /* best effort */ }
        }

        try await patchStops(plan.update, saved: refs, nightId: nightId)

        if !plan.deleteIds.isEmpty {
            // BB-36: read the removed stops' photos while their rows still name the stop. Once
            // the stop is deleted, stop_id is cleared (ON DELETE SET NULL) or the row is gone
            // (ON DELETE CASCADE, 20261212170000_night_photos_stop_delete.sql).
            let removedPhotos = await photoURLs(ofStops: plan.deleteIds, nightId: nightId)
            do {
                _ = try await call("/rest/v1/stops", method: "DELETE", params: [
                    "night_id": "eq.\(nightId)",
                    "id": "in.(\(plan.deleteIds.joined(separator: ",")))"
                ])
            } catch {
                throw EditedStopsFailedError(reason: plainMessage(error, fallback: "Try again."),
                                                 kind: sendFailureKind(error))
            }
            await deleteFiles(ofRemovedStops: plan.deleteIds, urls: removedPhotos, nightId: nightId)
        }
    }

    /// The details (time, highlight, name, place in the night) of stops that have a row already, after
    /// the place of any that moved. `saved` is what the server had.
    private func patchStops(_ writes: [StopWrite], saved: [SBStopRef], nightId: String) async throws {
        let before = Dictionary(saved.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        for write in writes {
            do {
                if let old = before[write.stop.id.lowercased()], stopPlaceChanged(write.stop, from: old) {
                    try await setStopPlace(write.stop, from: old)
                }
                var body = stopDetailPatch(write.stop, sortOrder: write.sortOrder)
                // Also when there's none, so one taken off goes: once the server is known to keep it.
                if stopEndsLive == true || (stopEndsLive == nil && write.stop.leftMinutes != nil) {
                    body[Self.stopEnd] = write.stop.leftMinutes.map { $0 as Any } ?? NSNull()
                }
                do {
                    try await patchStop(write.stop.id, nightId: nightId, body)
                } catch let error where body[Self.stopEnd] != nil && Self.isMissingStopEnd(error) {
                    stopEndsLive = false
                    body[Self.stopEnd] = nil
                    try await patchStop(write.stop.id, nightId: nightId, body)
                }
            } catch {
                throw EditedStopsFailedError(reason: plainMessage(error, fallback: "Try again."),
                                             kind: sendFailureKind(error))
            }
        }
    }

    private func patchStop(_ id: String, nightId: String, _ body: [String: Any]) async throws {
        _ = try await call("/rest/v1/stops", method: "PATCH",
                           params: ["id": "eq.\(id)", "night_id": "eq.\(nightId)"],
                           body: body, prefer: "return=minimal")
    }

    // MARK: When the night's last stop ended

    static let stopEnd = "left_minutes"

    static func isMissingStopEnd(_ error: Error) -> Bool {
        (error as? Err)?.isMissingColumn == true && error.localizedDescription.contains(stopEnd)
    }

    /// The end of a stop whose row has just been saved: `add_stop_with_rank` has no input for it. Throws
    /// only what a later try can fix. A server that refuses it doesn't make the stop look unsaved.
    func saveStopEnd(_ left: Int?, stopId: String, nightId: String) async throws {
        guard let left else { return }
        try await patchStopEnd(left, stopId: stopId, nightId: nightId)
    }

    func clearStopEnd(stopId: String, nightId: String) async throws {
        try await patchStopEnd(NSNull(), stopId: stopId, nightId: nightId)
    }

    private func patchStopEnd(_ end: Any, stopId: String, nightId: String) async throws {
        guard stopEndsLive != false, isServerUUID(stopId) else { return }
        do {
            try await patchStop(stopId, nightId: nightId, [Self.stopEnd: end])
        } catch let error where Self.isMissingStopEnd(error) {
            stopEndsLive = false
        } catch {
            guard sendFailureKind(error) != .passing else { throw error }
            ErrorReporter.shared.report(error, source: "stop.left")
        }
    }

    /// A stop the server has that isn't in `ordered` was added elsewhere, and stays.
    func refreshSavedStops(nightId: String, ordered: [SyncStop]) async throws {
        guard isServerUUID(nightId), !ordered.isEmpty else { return }
        let refs = try await fetchStopRefs(nightIds: [nightId])
        try await patchStops(planEditedStopSync(ordered: ordered, serverStopIds: refs.map { $0.id }).update,
                             saved: refs, nightId: nightId)
    }

    /// Asks with no stop, which changes nothing. False when it isn't there, or couldn't be asked: Edit
    /// night then has no "Change place".
    func canChangeStopPlace() async -> Bool {
        if stopPlaceIsLive == true { return true }
        guard isLoggedIn else { return false }
        do {
            _ = try await call("/rest/v1/rpc/set_stop_place", method: "POST", body: Self.stopPlaceBody(id: nil, nil))
            stopPlaceIsLive = true
        } catch let error as Err where error.isMissingFunction {
            stopPlaceIsLive = false
        } catch {}
        return stopPlaceIsLive == true
    }

    /// Every argument is always there: PostgREST finds the function by their names.
    static func stopPlaceBody(id: String?, _ stop: SyncStop?) -> [String: Any] {
        let spot = PrivatePlace.coordinates(subtype: stop?.subtype, latitude: stop?.latitude, longitude: stop?.longitude)
        let values: [String: Any?] = [
            "p_stop_id": id, "p_name": stop?.name, "p_category": stop?.category.rawValue, "p_subtype": stop?.subtype,
            "p_area": stop?.area, "p_latitude": spot.latitude, "p_longitude": spot.longitude,
        ]
        return values.mapValues { $0 ?? NSNull() }
    }

    /// Before the function is there, the stop's details are patched as they always were. Except a
    /// stop that became someone's place: its row would stay public, on the map, under that name.
    private func setStopPlace(_ stop: SyncStop, from saved: SBStopRef) async throws {
        let becamePrivate = PrivatePlace.isPrivate(subtype: stop.subtype) && !PrivatePlace.isPrivate(subtype: saved.subtype)
        if stopPlaceIsLive == false, !becamePrivate { return }
        do {
            _ = try await call("/rest/v1/rpc/set_stop_place", method: "POST",
                               body: Self.stopPlaceBody(id: stop.id, stop))
            stopPlaceIsLive = true
        } catch let error as Err where error.isMissingFunction {
            stopPlaceIsLive = false
            if becamePrivate { throw error }
        }
    }

    // MARK: Removed stops' photos (BB-36)

    /// The `night_photos` urls tied to these stops of this night. Best effort: an error (no
    /// connection, or 42703 before the stop_id column exists) is logged and gives no urls, so the
    /// save goes on and no file is touched.
    private func photoURLs(ofStops stopIds: [String], nightId: String) async -> [String] {
        var urls: [String] = []
        for chunk in chunked(stopIds) {
            do {
                let data = try await call("/rest/v1/night_photos", params: [
                    "night_id": "eq.\(nightId)",
                    "stop_id": "in.(\(chunk.joined(separator: ",")))",
                    "select": "url"
                ])
                urls += try decode([SBPhotoRow].self, data).map { $0.url }
            } catch {
                ErrorReporter.shared.report(error, source: "editNight.removedStopPhotos.read")
                return []
            }
        }
        return urls
    }

    /// The Storage objects a save may delete for stops it removed: only
    /// `<uid>/<nightId>/<stopId>/<file>` for one of `stopIds`, in the signed-in user's own folder.
    /// That is where `uploadStopPhoto` puts stop photos, and the first folder is the one the
    /// night-photos Storage delete policies check against `auth.uid()`. Night-level photos
    /// (`<uid>/<nightId>/<file>`), other people's folders and urls outside the bucket are never
    /// returned.
    func removedStopPhotoPaths(urls: [String], uid: String, nightId: String, stopIds: [String]) -> [String] {
        let owner = uid.lowercased()
        let night = nightId.lowercased()
        let stops = Set(stopIds.map { $0.lowercased() })
        var seen = Set<String>()
        var out: [String] = []
        for url in urls {
            guard let path = nightPhotoPath(url) else { continue }
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4,
                  parts[0] == owner,
                  parts[1].lowercased() == night,
                  stops.contains(parts[2].lowercased()),
                  !parts[3].isEmpty, parts[3] != ".", parts[3] != "..",
                  seen.insert(path).inserted else { continue }
            out.append(path)
        }
        return out
    }

    /// After the stops are deleted: removes their photo files from Storage, but only files whose
    /// `night_photos` row is gone too. Before the cascade migration the rows stay (their stop_id
    /// is set to null and the app has no delete on that table); deleting their files then would
    /// leave broken photos on the night, so those are kept and the case is logged. Never throws:
    /// the stops are already saved, and a failure here is logged and doesn't fail the save.
    private func deleteFiles(ofRemovedStops stopIds: [String], urls: [String], nightId: String) async {
        guard !urls.isEmpty, let uid = userId else { return }
        let left: Set<String>
        do {
            let data = try await call("/rest/v1/night_photos", params: [
                "night_id": "eq.\(nightId)",
                "select": "url"
            ])
            left = Set(try decode([SBPhotoRow].self, data).map { $0.url })
        } catch {
            ErrorReporter.shared.report(error, source: "editNight.removedStopPhotos.check")
            return
        }
        let gone = urls.filter { !left.contains($0) }
        if gone.count < urls.count {
            ErrorReporter.shared.report(
                message: "Removed stops' photo rows are still on the night (night_photos stop_id cascade not applied); their files were kept.",
                source: "editNight.removedStopPhotos.rowsKept")
        }
        PhotoLoader.delete(nightPhotos: gone)
        let paths = removedStopPhotoPaths(urls: gone, uid: uid, nightId: nightId, stopIds: stopIds)
        for names in chunked(paths, size: 100) {
            do {
                // "prefixes" are whole object names here, as in deleteAccount.
                _ = try await call("/storage/v1/object/\(nightPhotoBucket)", method: "DELETE",
                                   body: ["prefixes": names])
            } catch {
                ErrorReporter.shared.report(error, source: "editNight.removedStopPhotos.files")
            }
        }
    }

    /// Saves one stop together with its rank in a single database call,
    /// `add_stop_with_rank` (supabase/migrations/20261209191500_add_stop_with_rank.sql):
    /// both land, or neither does. The night must already be on the server and be the
    /// signed-in user's. Moving the user's other stops in that category is not part of it;
    /// send those with `syncRankPositions` afterwards, as for any rank.
    /// Throws `Err.isMissingFunction` until that migration is applied.
    @discardableResult
    func addStopWithRank(_ params: AddStopWithRankParams) async throws -> AddedStopWithRank {
        guard userId != nil else {
            throw Err.api("Not signed in, so this stop was not saved to the server.")
        }
        let data = try await call("/rest/v1/rpc/add_stop_with_rank", method: "POST", body: params.rpcBody)
        guard let saved = addedStopWithRank(fromRPCBody: data) else {
            throw Err.api("The server didn't confirm this stop was saved.")
        }
        return saved
    }

    /// Edit Night's save for a stop that was just ranked: `addStopWithRank`. Until that
    /// function is on the server (its migration not applied yet), one plain insert of the stop
    /// row with its bucket and category_rank in it instead. That is also a single write, and it
    /// is never retried without the rank columns, so neither path saves the stop unranked.
    ///
    /// Someone's place always goes as that plain row: the function has no `place_kind` input, so a
    /// stop it saves is a public venue whatever its subtype says.
    func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {
        // Saved, refused or lost, and with an older rank if an earlier try saved it: the next order
        // sends this stop's place.
        defer { forgetRanks(of: [params.stopId].compactMap { $0 }) }
        do {
            try await insertRankedNewStop(params)
        } catch let error where isStopAlreadySaved(error) {
            // An earlier try saved it. That one may not have got as far as its end.
            if let id = params.stopId { try await saveStopEnd(params.leftMinutes, stopId: id, nightId: params.nightId) }
            throw error
        }
        if let id = params.stopId { try await saveStopEnd(params.leftMinutes, stopId: id, nightId: params.nightId) }
    }

    private func insertRankedNewStop(_ params: AddStopWithRankParams) async throws {
        if PrivatePlace.isPrivate(subtype: params.subtype), let row = rankedStopRow(params) {
            _ = try await call("/rest/v1/stops", method: "POST", body: row, prefer: "return=minimal")
            return
        }
        do {
            try await addStopWithRank(params)
        } catch let err as Err where err.isMissingFunction {
            guard let row = rankedStopRow(params) else { throw err }
            _ = try await call("/rest/v1/stops", method: "POST", body: row, prefer: "return=minimal")
        }
    }
}
