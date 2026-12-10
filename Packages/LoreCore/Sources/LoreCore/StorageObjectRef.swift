import Foundation

/// Reads and writes the values kept in `night_photos.url` and `nights.card_url`.
///
/// New rows hold the bare object path inside the bucket (`<uid>/<nightId>/<file>.jpg`).
/// Rows written by older builds hold a full Storage URL
/// (`https://<project>.supabase.co/storage/v1/object/public/<bucket>/<path>`). Both buckets
/// are being made private, so the app never shows either form as-is: it turns the path into a
/// signed link first. These helpers are the shared reader for both forms.
public enum StorageObjectRef {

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
    /// the bucket's public URL for the path. Only a fallback for when signing fails; once the
    /// bucket is private it no longer loads.
    public static func publicURL(_ stored: String, bucket: String, base: String) -> String {
        if stored.contains("://") { return stored }
        guard let p = path(stored, bucket: bucket) else { return stored }
        return "\(base)/storage/v1/object/public/\(bucket)/\(p)"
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
