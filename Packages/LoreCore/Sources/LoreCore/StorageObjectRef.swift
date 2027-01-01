import Foundation

/// Reads and writes the values kept in `night_photos.url` and `nights.card_url`.
///
/// New rows hold the bare object path inside the bucket (`<uid>/<nightId>/<file>.jpg`).
/// Rows written by older builds hold a full Storage URL
/// (`https://<project>.supabase.co/storage/v1/object/public/<bucket>/<path>`). Both buckets
/// are private, so the app never shows either form as-is: it turns the path into a
/// signed link first. These helpers are the shared reader for both forms.
public enum StorageObjectRef {

    /// The buckets that open only with a signed link. Avatars are public.
    public static let privateBuckets = ["night-photos", "night-cards", VenueInfo.bucket]

    /// The object path inside `bucket` for a stored value, or nil when the value is empty or is
    /// a URL that isn't in `bucket`.
    ///
    /// Accepts a public, signed, authenticated or plain object URL (any query string is
    /// dropped), a bare path, a path with leading slashes, and a path that starts with the
    /// bucket name.
    public static func path(_ stored: String, bucket: String) -> String? {
        let markers = ["/storage/v1/object/public/\(bucket)/",
                       "/storage/v1/object/sign/\(bucket)/",
                       "/storage/v1/object/authenticated/\(bucket)/",
                       "/storage/v1/object/\(bucket)/"]
        for m in markers {
            if let r = stored.range(of: m) {
                let rest = String(stored[r.upperBound...])
                let path = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
                    .first.map(String.init) ?? ""
                return path.isEmpty ? nil : path
            }
        }
        if stored.contains("://") { return nil }
        var p = Substring(stored)
        while p.hasPrefix("/") { p = p.dropFirst() }
        if p.hasPrefix("\(bucket)/") { p = p.dropFirst(bucket.count + 1) }
        return p.isEmpty ? nil : String(p)
    }

    /// The public URL for a stored value: the value itself when it is already a URL, otherwise
    /// the bucket's public URL for the path. Only for what the server stores or compares (older
    /// rows, `add_shared_night_photo`). The buckets are private, so it never loads: a photo to show
    /// is a signed link or `unsignedURL`.
    public static func publicURL(_ stored: String, bucket: String, base: String) -> String {
        if stored.contains("://") { return stored }
        guard let p = path(stored, bucket: bucket) else { return stored }
        return "\(base)/storage/v1/object/public/\(bucket)/\(p)"
    }

    /// Stands for a photo or card that couldn't be signed: it says which file it is, so a copy on this
    /// phone still shows (`PhotoCacheKey`) and it can be signed later (`SignedLinkRefresh`). Never
    /// requested (`isUnsignedPrivate`), and not a public link. A value with no path comes back as it is.
    public static func unsignedURL(_ stored: String, bucket: String, base: String) -> String {
        guard let p = path(stored, bucket: bucket) else { return stored }
        return "\(base)/storage/v1/object/authenticated/\(bucket)/\(p)"
    }

    /// Whether `stored` is a signed link into `bucket` (it may have run out).
    public static func isSigned(_ stored: String, bucket: String) -> Bool {
        stored.contains("://") && stored.contains("/storage/v1/object/sign/\(bucket)/")
    }

    /// Whether `url` is a file in one of our private buckets without a signature (a public link, or
    /// `unsignedURL`). The server only refuses those, so they are never sent.
    public static func isUnsignedPrivate(_ url: URL, base: String) -> Bool {
        guard let host = url.host?.lowercased(), host == URL(string: base)?.host?.lowercased() else { return false }
        // storage / v1 / object (or render / image) / [public, sign, authenticated] / bucket / …
        var parts = url.path.split(separator: "/").map(String.init)[...]
        guard parts.starts(with: ["storage", "v1"]) else { return false }
        parts = parts.dropFirst(2)
        parts = parts.dropFirst(parts.first == "render" ? 2 : 1)
        let access = parts.first.flatMap { ["public", "sign", "authenticated"].contains($0) ? $0 : nil }
        if access != nil { parts = parts.dropFirst() }
        guard let bucket = parts.first, privateBuckets.contains(bucket) else { return false }
        return access != "sign"
    }

    /// Who added a night photo (lowercased id): its path starts with their folder. Nil when it doesn't say.
    public static func nightPhotoAdder(_ stored: String) -> String? {
        guard let first = path(stored, bucket: "night-photos")?.split(separator: "/").first.map(String.init),
              UUID(uuidString: first) != nil else { return nil }
        return first.lowercased()
    }

    /// False only for a photo that says someone else added it.
    public static func isNightPhoto(_ stored: String, of ownerId: String?) -> Bool {
        guard let ownerId, let adder = nightPhotoAdder(stored) else { return true }
        return adder == ownerId.lowercased()
    }

    // MARK: Only our own Storage (security audit L4)

    /// Characters an object path may hold, besides the "/" between folders. Every name the app
    /// has ever written (uuids, `<seconds>_<4 digits>.jpg`, `card_<…>.jpg`) fits.
    private static let pathCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")

    /// The object path for a stored value, but only when it points into `bucket` in our own
    /// project: a bare path, or a Storage URL on `base`'s host. A URL on any other host, a path
    /// with an empty, "." or ".." folder, or one with any other character gives nil, so the app
    /// never loads it and never builds a link from it.
    public static func ownedPath(_ stored: String, bucket: String, base: String) -> String? {
        if stored.contains("://") {
            guard let url = URLComponents(string: stored), let ours = URLComponents(string: base),
                  url.scheme?.lowercased() == "https",
                  let host = url.host?.lowercased(), host == ours.host?.lowercased(),
                  url.port == ours.port, url.user == nil, url.password == nil else { return nil }
        }
        guard let p = path(stored, bucket: bucket), p.count <= 512 else { return nil }
        let parts = p.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2,
              parts.allSatisfy({ $0 != "." && $0 != ".." && !$0.isEmpty && $0.allSatisfy(pathCharacters.contains) })
        else { return nil }
        return p
    }

    /// The public URL in our own project for a stored value, or nil when it isn't ours
    /// (`ownedPath`). Unlike `publicURL`, a URL somewhere else is never handed back.
    public static func ownedPublicURL(_ stored: String, bucket: String, base: String) -> String? {
        ownedPath(stored, bucket: bucket, base: base).map { "\(base)/storage/v1/object/public/\(bucket)/\($0)" }
    }

    /// Whether `stored` may be written to `night_photos.url` (bucket `night-photos`) or
    /// `nights.card_url` (bucket `night-cards`) for the night `nightId` of the user `uid`.
    /// The same rule as the database's `lore_private.storage_ref_ok`
    /// (20261216210000_storage_refs_l4_private_cards.sql):
    /// - the bare path, or our project's public URL for it (what older builds write), nothing else;
    /// - `<uid>/<nightId>/<file>`, or for photos also `<uid>/<nightId>/<stop uuid>/<file>`, with
    ///   the ids compared without case (the app has written night folders in upper case);
    /// - `<file>` is 1-100 of `[A-Za-z0-9_.-]` and starts with a letter or digit.
    public static func isStorableRef(_ stored: String, bucket: String, uid: String, nightId: String,
                                     base: String) -> Bool {
        guard stored.count <= 600 else { return false }
        let prefix = "\(base)/storage/v1/object/public/\(bucket)/"
        let p: Substring
        if stored.hasPrefix(prefix) {
            p = stored.dropFirst(prefix.count)
        } else if stored.contains("://") {
            return false
        } else {
            p = Substring(stored)
        }
        let parts = p.split(separator: "/", omittingEmptySubsequences: false)
        let maxParts = bucket == "night-photos" ? 4 : 3
        guard parts.count >= 3, parts.count <= maxParts,
              parts[0].lowercased() == uid.lowercased(),
              parts[1].lowercased() == nightId.lowercased() else { return false }
        if parts.count == 4, UUID(uuidString: String(parts[2])) == nil { return false }
        guard let file = parts.last, (1...100).contains(file.count),
              let first = file.first, first.isASCII, first.isLetter || first.isNumber,
              file.allSatisfy(pathCharacters.contains) else { return false }
        return true
    }

    /// Storage's sign endpoint answers with a URL relative to `/storage/v1`
    /// (`/object/sign/<bucket>/<path>?token=…`). This makes it absolute.
    public static func absoluteURL(_ signed: String, base: String) -> String {
        if signed.hasPrefix("http") { return signed }
        if signed.hasPrefix("/storage/v1") { return base + signed }
        return base + "/storage/v1" + (signed.hasPrefix("/") ? signed : "/" + signed)
    }

    /// Where a new share card goes: `<uid>/<nightId>/card_<random uuid>.jpg`. The random name
    /// means a card's link can't be guessed from the night id and the time it was saved.
    public static func newCardPath(uid: String, nightId: String, id: UUID = UUID()) -> String {
        "\(uid)/\(nightId.lowercased())/card_\(id.uuidString.lowercased()).jpg"
    }

    /// The previous card's object path, when saving a new card should delete it: the old value
    /// is a `night-cards` object in this user's folder for this night, and it isn't the new
    /// card. Anything else (no old card, a URL elsewhere, someone else's folder, another
    /// night's folder) returns nil, so nothing is deleted.
    public static func replacedCardPath(old: String?, new: String, uid: String, nightId: String,
                                        bucket: String = "night-cards") -> String? {
        guard let old, let oldPath = path(old, bucket: bucket) else { return nil }
        guard oldPath != new else { return nil }
        let parts = oldPath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 3,
              parts[0].lowercased() == uid.lowercased(),
              parts[1].lowercased() == nightId.lowercased(),
              !parts.contains(where: { $0.isEmpty || $0 == ".." || $0 == "." }) else { return nil }
        return oldPath
    }
}
