import Foundation
import Network
import LoreCore

// New nights the server doesn't have yet are kept in the night outbox (`NightOutbox`, in
// LoreCore), which replaced `UnsentNightStore` (#252) and #171's `PendingWriteStore`. This file
// holds the app's side of it: the shared outbox (which moves anything the old stores left on the
// phone into it the first time it is used), the bridge between the outbox's tags and photos and
// the queues `syncNight` reads (`NightTagQueue`, `StopPhotoUploads`), and `ConnectionWatch`.

// MARK: - The app's outbox

extension NightOutbox {
    /// Application Support/NightOutbox. The first use moves nights left in the old stores'
    /// folders into it (`LegacyNightImport`), before anything is read.
    static let shared: NightOutbox = {
        let outbox = NightOutbox(root: NightOutbox.defaultRoot())
        outbox.onError = { error, source in ErrorReporter.shared.report(error, source: source) }
        let support = outbox.root.deletingLastPathComponent()
        let report = LegacyNightImport.runIfNeeded(applicationSupport: support, into: outbox)
        if report.skipped > 0 {
            ErrorReporter.shared.report(LegacyImportSkipped(count: report.skipped), source: "LegacyNightImport")
        }
        return outbox
    }()
}

/// Old records the import left where they were (unreadable, or naming another account).
struct LegacyImportSkipped: Error {
    let count: Int
}

// MARK: - Tags

/// The outbox keeps a stop tag by its stop's id; `syncNight` gets the id and the stop's place now.
func pendingNightTags(_ night: OutboxNight) -> [PendingNightTag] {
    night.tagsWithStopIndex.map { PendingNightTag(taggedUserId: $0.tag.taggedUserId, stopIndex: $0.stopIndex,
                                                  stopId: $0.tag.stopId) }
}

/// Tags staged for a night (`NightTagQueue`), as the outbox keeps them: by stop id.
func outboxTags(_ tags: [PendingNightTag], stopIds: [String]) -> [OutboxTag] {
    tags.compactMap { t in
        if let sid = t.stopId { return OutboxTag(taggedUserId: t.taggedUserId, stopId: sid) }
        guard let i = t.stopIndex else { return OutboxTag(taggedUserId: t.taggedUserId, stopId: nil) }
        return stopIds.indices.contains(i) ? OutboxTag(taggedUserId: t.taggedUserId, stopId: stopIds[i]) : nil
    }
}

// MARK: - Stop photos

/// Copies the stop photos `StopPhotoUploads` holds for each of the account's waiting nights into
/// the outbox (same photo ids), so they outlive log out, which empties that queue. Called when a
/// first save fails and before log out.
@MainActor
func keepStopPhotos(in outbox: NightOutbox, ownerId: String, uploads: StopPhotoUploads? = nil) {
    let uploads = uploads ?? StopPhotoUploads.shared
    for night in outbox.nights(for: ownerId) {
        let known = Set(night.photos.map(\.id))
        var added: [OutboxPhoto] = []
        for p in uploads.pending(for: night.id) where !known.contains(p.id) {
            guard let jpeg = uploads.jpeg(for: p.id), outbox.writePhoto(jpeg, photoId: p.id, ownerId: ownerId) else { continue }
            added.append(OutboxPhoto(id: p.id, stopId: p.localStopId, stopName: p.stopName, sortOrder: p.sortOrder,
                                     uploadedURL: p.url))
        }
        guard !added.isEmpty else { continue }
        let toAdd = added
        outbox.update(night.id, ownerId: ownerId) { n in
            for a in toAdd where !n.photos.contains(where: { $0.id == a.id }) { n.photos.append(a) }
        }
    }
}

/// Puts a waiting night's stop photos back in `StopPhotoUploads` (same ids) when that queue no
/// longer has them (log out emptied it), so the night's save uploads them. A photo already there
/// is left alone, and one that landed has left the outbox (`StopPhotoUploads.photoLanded`).
@MainActor
func restageStopPhotos(_ night: OutboxNight, from outbox: NightOutbox, uploads: StopPhotoUploads? = nil) {
    let uploads = uploads ?? StopPhotoUploads.shared
    for p in night.stopPhotos where !uploads.isQueued(p.id) {
        guard let localStopId = p.stopId, let jpeg = outbox.photoData(p, ownerId: night.ownerId) else { continue }
        let stopIndex = night.stops.firstIndex { $0.id == localStopId }
        uploads.restage(PendingStopPhoto(id: p.id, nightId: night.id, localStopId: localStopId,
                                         stopName: p.stopName ?? "", sortOrder: stopIndex ?? p.sortOrder ?? 0,
                                         stopId: SupabaseAPI.isUUID(localStopId) ? localStopId : nil,
                                         url: p.uploadedURL, problem: nil, ownerId: night.ownerId),
                        jpeg: jpeg)
    }
}

// MARK: - Back online

/// Says when the connection comes back, so nights kept on the phone are sent without a tap.
/// Two signals: iOS's network path turning usable again, and the first answer from the server
/// after a request failed for want of a connection (which also catches a connection that was up
/// but going nowhere). Either posts `cameBack` on the main queue.
final class ConnectionWatch: @unchecked Sendable {
    static let shared = ConnectionWatch()
    static let cameBack = Notification.Name("LoreConnectionCameBack")
    /// `isOffline` changed, either way (`ConnectionStatus`).
    static let changed = Notification.Name("LoreConnectionChanged")

    private let lock = NSLock()
    private var offline = false
    /// iOS says there is no network at all.
    private var noNetwork = false
    private var monitor: NWPathMonitor?
    private let post: () -> Void
    private let postChanged: () -> Void

    init(post: @escaping () -> Void = {
        DispatchQueue.main.async { NotificationCenter.default.post(name: ConnectionWatch.cameBack, object: nil) }
    }, changed: @escaping () -> Void = {
        DispatchQueue.main.async { NotificationCenter.default.post(name: ConnectionWatch.changed, object: nil) }
    }) {
        self.post = post
        postChanged = changed
    }

    /// The last request didn't reach the server, or iOS has no network.
    var isOffline: Bool { lock.withLock { offline } }
    var hasNoNetwork: Bool { lock.withLock { noNetwork } }

    private func wentOffline() {
        let was = lock.withLock { () -> Bool in
            let w = offline
            offline = true
            return w
        }
        if !was { postChanged() }
    }

    /// Errors that mean the request never reached the server.
    static func isConnectionError(_ error: Error) -> Bool {
        guard let e = error as? URLError else { return false }
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
             .timedOut, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed, .callIsActive:
            return true
        default:
            return false
        }
    }

    /// A request failed. Only a connection error counts.
    func requestFailed(_ error: Error) {
        guard Self.isConnectionError(error) else { return }
        wentOffline()
    }

    /// The server answered (any status). The first answer after a connection error posts.
    func requestAnswered() {
        let was = lock.withLock { () -> Bool in
            let w = offline
            offline = false
            return w
        }
        guard was else { return }
        postChanged()
        post()
    }

    func pathChanged(satisfied: Bool) {
        lock.withLock { noNetwork = !satisfied }
        if satisfied { requestAnswered() } else { wentOffline() }
    }

    /// Starts watching iOS's network path. Calling it again does nothing.
    func start() {
        let m: NWPathMonitor? = lock.withLock { () -> NWPathMonitor? in
            guard monitor == nil else { return nil }
            let m = NWPathMonitor()
            monitor = m
            return m
        }
        guard let m else { return }
        m.pathUpdateHandler = { [weak self] path in self?.pathChanged(satisfied: path.status == .satisfied) }
        m.start(queue: DispatchQueue(label: "lore.connection-watch"))
    }
}
