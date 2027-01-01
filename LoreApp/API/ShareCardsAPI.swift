import Foundation
import LoreCore

/// A night's saved share card.
protocol ShareCardsAPI: AnyObject {
    @discardableResult
    func saveNightCard(_ jpeg: Data, nightId: String) async throws -> SupabaseAPI.NightCardSave
    func removePrivateNightCards(nightId: String?, knownCard: String?) async
    func nightCardURL(nightId: String) async throws -> String?
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension ShareCardsAPI {
    func removePrivateNightCards() async {
        await removePrivateNightCards(nightId: nil, knownCard: nil)
    }
    func removePrivateNightCards(nightId: String?) async {
        await removePrivateNightCards(nightId: nightId, knownCard: nil)
    }
}

extension SupabaseAPI: ShareCardsAPI {}

extension SupabaseAPI {
    // MARK: Share cards

    /// What `saveNightCard` did.
    enum NightCardSave: Equatable {
        /// Uploaded, and `nights.card_url` now holds this object path.
        case saved(path: String)
        /// The night is private ("Only me"), so nothing was uploaded. Sharing the image itself
        /// through the share sheet still works.
        case skippedPrivate
    }

    /// A night that only exists on this phone (no server id), so trying again won't help.
    static let cardNightNotOnServer =
        "This night isn't saved to your account yet, so the card can't be saved to it. You can still share it."
    /// No row for this night on the server yet (its own insert hasn't landed): nothing was saved.
    static let cardNotSavedMessage = "This night isn't on the server yet, so the card wasn't saved. Try again in a moment."

    /// The parts of a night `saveNightCard` checks first.
    struct SBNightCardState: Decodable {
        let visibility: String?
        let cardUrl: String?
        enum CodingKeys: String, CodingKey {
            case visibility
            case cardUrl = "card_url"
        }
        /// Private nights (#132) say so in `visibility`. Like the server's own check, anything
        /// other than "public" counts as private. No value at all means the column doesn't
        /// exist yet, so no night can be private.
        var isPrivate: Bool { visibility.map { $0 != "public" } ?? false }
    }

    /// The night's visibility and current card. nil when the night isn't there (or isn't yours).
    /// While `nights.visibility` doesn't exist yet (the private nights migration isn't applied),
    /// asks for the card alone.
    func nightCardState(_ nightId: String) async throws -> SBNightCardState? {
        let data: Data
        do {
            data = try await call("/rest/v1/nights", params: ["id": "eq.\(nightId)",
                                                              "select": "visibility,card_url"])
        } catch let e as Err where e.isMissingColumn {
            data = try await call("/rest/v1/nights", params: ["id": "eq.\(nightId)",
                                                              "select": "card_url"])
        }
        return try decode([SBNightCardState].self, data).first
    }

    /// Saves the finished share card on the night: uploads it to the `night-cards` bucket under a
    /// random name (`<uid>/<nightId>/card_<uuid>.jpg`), stores that object path (not a URL) in
    /// `nights.card_url`, then deletes the night's previous card.
    ///
    /// A private night gets no upload at all (`.skippedPrivate`). The old card is deleted only
    /// after the upload and the row update both worked, and a failed delete doesn't fail the save
    /// (the old file is just left behind).
    @discardableResult
    func saveNightCard(_ jpeg: Data, nightId: String) async throws -> NightCardSave {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        guard isServerUUID(nightId) else { throw Err.api(Self.cardNightNotOnServer) }
        guard let night = try await nightCardState(nightId) else { throw Err.api(Self.cardNotSavedMessage) }
        if night.isPrivate {
            // A card saved before the night went private: it goes now.
            if night.cardUrl != nil { await removePrivateNightCards(nightId: nightId, knownCard: night.cardUrl) }
            return .skippedPrivate
        }

        let path = StorageObjectRef.newCardPath(uid: uid, nightId: nightId)
        // The database refuses anything else in card_url (security audit L4); so does the app.
        guard StorageObjectRef.isStorableRef(path, bucket: nightCardBucket, uid: uid, nightId: nightId, base: base) else {
            throw Err.api(Self.cardNotSavedMessage)
        }
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/\(nightCardBucket)/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        rq.httpBody = jpeg
        let (_, resp) = try await send(rq, upload: jpeg, label: "POST /storage/v1/object/night-cards", asSession: true)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            throw StorageUploadError(status: h.statusCode)
        }

        // `return=minimal` reported success even when the filter matched no row, so the editor said
        // "Saved to your night." for nothing (BB-18). Ask for the row back.
        struct IdOnly: Decodable { let id: String }
        let reply: Data
        do {
            reply = try await call("/rest/v1/nights", method: "PATCH",
                                   params: ["id": "eq.\(nightId)", "select": "id"],
                                   body: ["card_url": path], prefer: "return=representation")
        } catch {
            // A plain refusal (4xx) left the night pointing at its old card, so the new file is
            // the one to drop. No reply, or a server error, is unclear: the update may have
            // landed, so both files stay.
            if case .http(let status, _, _)? = error as? Err, status < 500 {
                await deleteNightCardObject(path)
            }
            throw error
        }
        // A reply that can't be read leaves it unknown whether the night points at the new card, so
        // this throws (not "saved") and deletes neither file. Saving again is safe.
        let updated = try decode([IdOnly].self, reply)
        guard !updated.isEmpty else {
            // No row matched: the night still has its old card (if any).
            await deleteNightCardObject(path)
            throw Err.api(Self.cardNotSavedMessage)
        }

        if let old = StorageObjectRef.replacedCardPath(old: night.cardUrl, new: path,
                                                      uid: uid, nightId: nightId) {
            await deleteNightCardObject(old)
        }
        return .saved(path: path)
    }

    /// Best effort: removes one of the user's own share card files. Errors are reported by `call`
    /// and otherwise ignored.
    private func deleteNightCardObject(_ path: String) async {
        _ = try? await call("/storage/v1/object/\(nightCardBucket)", method: "DELETE",
                            body: ["prefixes": [path]])
    }

    /// Deletes the share card files of the signed-in user's nights that aren't public. A private
    /// night keeps no card on the server: Storage already hides it from everyone else, and this
    /// removes the file, so even a link signed before the night went private stops working.
    ///
    /// - `knownCard` is the `card_url` of `nightId` read before it went private (the server
    ///   clears the column once 20261216210000 is applied). It is deleted only when it is in this
    ///   user's folder for that night (`StorageObjectRef.replacedCardPath`).
    /// - Then `my_private_night_card_files` (20261216210000) lists every card file of the user's
    ///   nights that aren't public, including ones made private elsewhere or before this build.
    ///   Until that migration is applied the call is missing and only `knownCard` goes.
    ///
    /// Best effort: a failure is reported and otherwise ignored; the next launch tries again.
    func removePrivateNightCards(nightId: String? = nil, knownCard: String? = nil) async {
        guard let uid = userId else { return }
        var names: [String] = []
        if let nightId, let known = StorageObjectRef.replacedCardPath(old: knownCard, new: "",
                                                                     uid: uid, nightId: nightId) {
            names.append(known)
        }
        do {
            let data = try await call("/rest/v1/rpc/my_private_night_card_files", method: "POST",
                                      body: [String: Any]())
            struct Row: Decodable { let name: String }
            for row in try decode([Row].self, data) {
                // Only the user's own folder, whatever comes back.
                let parts = row.name.split(separator: "/", omittingEmptySubsequences: false)
                guard parts.count >= 3, parts[0].lowercased() == uid.lowercased(),
                      !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { continue }
                names.append(row.name)
            }
        } catch let e as Err where e.isMissingFunction {
            // Before 20261216210000: only the card read from the row.
        } catch {
            ErrorReporter.shared.report(error, source: "privateNightCards.list")
        }
        // Signed out meanwhile: these were the last account's files.
        guard isStillSignedIn(as: uid) else { return }
        var seen = Set<String>()
        for chunk in chunked(names.filter { seen.insert($0).inserted }, size: 100) {
            // "prefixes" are whole object names here, as in removeDeletedNightFiles.
            _ = try? await call("/storage/v1/object/\(nightCardBucket)", method: "DELETE",
                                body: ["prefixes": chunk])
        }
    }

    /// The night's saved share card as a signed URL, or nil when it has none. The only way the app
    /// reads `nights.card_url`, so nothing depends on a public card link.
    func nightCardURL(nightId: String) async throws -> String? {
        guard isServerUUID(nightId) else { return nil }
        let data = try await call("/rest/v1/nights", params: ["id": "eq.\(nightId)", "select": "card_url"])
        guard let stored = try decode([SBNightCardState].self, data).first?.cardUrl,
              !stored.isEmpty else { return nil }
        return await resolveNightCardURLs([stored])[stored]
    }
}
