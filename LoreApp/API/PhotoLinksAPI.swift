import Foundation
import LoreCore

/// Signed links for private photos and cards.
protocol PhotoLinksAPI: AnyObject {
    func resolveNightPhotoURLs(_ stored: [String]) async -> [String: String]
    func refreshedPhotoLinks(_ shown: [String]) async -> SignedPhotoLinks
    func resolveNightCardURLs(_ stored: [String]) async -> [String: String]
    func signingFailed(during body: () async -> Void) async -> Bool
    @discardableResult
    func signedImageFailed(_ url: String) -> Bool
}

extension SupabaseAPI: PhotoLinksAPI {}

/// One entry from Storage's batch sign endpoint.
private struct SBSignedURL: Decodable {
    let path: String?
    let signedURL: String?
}

extension SupabaseAPI {
    /// How long a signed link works.
    static let signedURLLifetime: TimeInterval = 3600
    /// A signed link made earlier is handed out again only while it has at least this long
    /// left. Reusing it keeps the same URL across reloads, so images come from the cache
    /// instead of downloading again.
    static let signedURLMinRemaining: TimeInterval = 35 * 60
    /// Screens that stay open reload their signed links this often (`signedPhotoReload`).
    /// Shorter than `signedURLMinRemaining`, so a link on screen always has at least 15 minutes
    /// left.
    static let signedURLRefreshInterval: TimeInterval = 20 * 60

    /// The object path in night-photos, whatever host the stored URL names. Only for deleting the
    /// user's own files through our Storage API, which checks the folder itself. Anything that
    /// loads or writes a photo uses `StorageObjectRef.ownedPath` / `isStorableRef` instead.
    func nightPhotoPath(_ stored: String) -> String? {
        StorageObjectRef.path(stored, bucket: nightPhotoBucket)
    }

    /// Maps each stored night-photo value (a path, or an older row's full URL) to a signed URL.
    /// When the sign call fails, a link signed earlier that still works is used; anything else
    /// that can't be signed gets its `StorageObjectRef.unsignedURL`, never a public link: the photo
    /// shows from this phone if it is kept here, and as its placeholder if not. Two kinds
    /// get no entry at all, and
    /// callers drop them: a value that isn't in our own night-photos bucket (another host, an odd
    /// path), and a photo Storage answered it won't sign (gone, or not this person's to see).
    func resolveNightPhotoURLs(_ stored: [String]) async -> [String: String] {
        await resolveSignedURLs(stored, bucket: nightPhotoBucket)
    }

    /// Signs the night photo links a screen is showing again, before they run out or after one
    /// didn't load.
    func refreshedPhotoLinks(_ shown: [String]) async -> SignedPhotoLinks {
        SignedPhotoLinks(asked: shown, fresh: await resolveNightPhotoURLs(shown), base: base)
    }

    /// Maps each stored `nights.card_url` value (a path, or an older row's full URL) to a signed
    /// URL, the same way as night photos.
    func resolveNightCardURLs(_ stored: [String]) async -> [String: String] {
        await resolveSignedURLs(stored, bucket: nightCardBucket)
    }

    /// How many sign calls have failed outright (no answer, a server error) since launch.
    var signFailureCount: Int { signedCacheLock.withLock { signFailures } }
    /// Sign calls that failed inside one `signingFailed(during:)`.
    private final class SignFailureTally: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.withLock { count += 1 } }
        var any: Bool { lock.withLock { count > 0 } }
    }
    @TaskLocal private static var signFailureTally: SignFailureTally?

    /// Runs `body` and says whether a sign call it made (itself, or in a child task) failed
    /// outright, so the screen tries again soon (`SignedLinkRefresh`). Only its own calls count:
    /// another screen's sign call failing at the same time (one still open, or closing with a
    /// request in flight) doesn't, as the global `signFailureCount` would.
    func signingFailed(during body: () async -> Void) async -> Bool {
        let tally = SignFailureTally()
        await Self.$signFailureTally.withValue(tally) { await body() }
        return tally.any
    }

    /// A night photo or card on screen didn't load from `url`. If it is one of our signed links,
    /// it is dropped from the cache, so the next load signs that photo again instead of handing
    /// the same dead link back. True when `url` is a night photo or card link (signed or not)
    /// that signing again could fix.
    @discardableResult
    func signedImageFailed(_ url: String) -> Bool {
        guard SignedLinkRefresh.isResignable(url, base: base) else { return false }
        signedCacheLock.withLock {
            signedCache = signedCache.filter { $0.value.url != url }
        }
        return true
    }

    /// One sign call for every path not already signed recently (in batches of 100).
    func resolveSignedURLs(_ stored: [String], bucket: String) async -> [String: String] {
        let owner = (userId ?? "").lowercased()
        func cacheKey(_ path: String) -> String { "\(owner)|\(bucket)|\(path)" }
        func ownedPath(_ s: String) -> String? { StorageObjectRef.ownedPath(s, bucket: bucket, base: base) }
        var seen = Set<String>()
        let paths = stored.compactMap(ownedPath).filter { seen.insert($0).inserted }
        var signed: [String: String] = [:]
        // Paths Storage answered it won't sign.
        var refused = Set<String>()
        // Cached links that still work but have too little time left to hand out again. Used
        // only if the sign call itself fails.
        var stillWorking: [String: String] = [:]
        let now = signedURLNow()
        signedCacheLock.withLock {
            for p in paths {
                guard let hit = signedCache[cacheKey(p)], hit.expires > now else { continue }
                if hit.expires.timeIntervalSince(now) >= Self.signedURLMinRemaining {
                    signed[p] = hit.url
                } else {
                    stillWorking[p] = hit.url
                }
            }
        }
        let missing = paths.filter { signed[$0] == nil }
        for chunk in chunked(missing, size: 100) {
            // Counted from before the request, so the cached expiry is never later than the real one.
            let expires = signedURLNow().addingTimeInterval(Self.signedURLLifetime)
            guard let data = try? await call("/storage/v1/object/sign/\(bucket)", method: "POST",
                                             body: ["expiresIn": Int(Self.signedURLLifetime),
                                                    "paths": chunk] as [String: Any]),
                  let rows = try? decode([SBSignedURL].self, data) else {
                // No answer (offline, a server error). A link signed earlier that still works
                // beats none. A path
                // Storage does answer without a link (gone, or no longer yours to see) never
                // gets here, so it never gets an old link back.
                for p in chunk { if let old = stillWorking[p] { signed[p] = old } }
                signedCacheLock.withLock { signFailures += 1 }
                Self.signFailureTally?.add()
                continue
            }
            var fresh: [String: String] = [:]
            for (i, row) in rows.enumerated() {
                let key: String? = rows.count == chunk.count ? chunk[i] : row.path
                guard let k = key else { continue }
                if let url = row.signedURL {
                    fresh[k] = StorageObjectRef.absoluteURL(url, base: base)
                } else {
                    refused.insert(k)
                }
            }
            signed.merge(fresh) { _, new in new }
            signedCacheLock.withLock {
                let cutoff = signedURLNow()
                signedCache = signedCache.filter { $0.value.expires > cutoff }
                // A path that came back without a link is dropped too, or its old link would
                // return as `stillWorking` the next time signing fails.
                for p in chunk { signedCache[cacheKey(p)] = fresh[p].map { (url: $0, expires: expires) } }
            }
        }
        // Gone, or no longer this person's to see: off this phone too.
        if !refused.isEmpty { PhotoLoader.forget(refused.compactMap { PhotoCacheKey(bucket: bucket, path: $0) }) }
        var out: [String: String] = [:]
        for s in stored {
            // Refused: nothing to show.
            guard let p = ownedPath(s), !refused.contains(p) else { continue }
            // Not signed this time: a link already in hand (a card left open keeps its signed
            // link when signing fails) stays as it is; it is on our own host, or `ownedPath`
            // would have refused it. Anything else, an older row's public URL too, gets the link
            // that is never requested.
            out[s] = signed[p] ?? (StorageObjectRef.isSigned(s, bucket: bucket)
                ? s : StorageObjectRef.unsignedURL(p, bucket: bucket, base: base))
        }
        return out
    }

    /// Forgets every signed link (sign-out, and tests).
    func clearSignedURLCache() {
        signedCacheLock.withLock { signedCache = [:] }
    }
}
