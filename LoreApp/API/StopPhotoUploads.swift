import Foundation
import Combine
import LoreCore

// Matching photos to stops, and the queue of stop photos waiting to upload.

// MARK: - Stop photo matching

/// True for ids a uuid column accepts. Seed nights ("e1") and IDGen ids ("id1001") only exist on
/// this phone and never have server rows.
func isServerUUID(_ id: String) -> Bool { UUID(uuidString: id) != nil }

private func sameServerId(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

func sameStopName(_ a: String?, _ b: String?) -> Bool {
    func norm(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    return norm(a) == norm(b)
}

/// Pairs this phone's stops with server `stops` rows: the same id first (a stop whose place was just
/// changed has another name there), then the same sort_order and name, then the first unclaimed row
/// with the same name. A stop with no server row is left out. `claimed` are
/// server ids already taken by other photos.
func matchStops(_ local: [(key: String, sortOrder: Int, name: String)], to server: [SBStopRef],
                claimed: Set<String> = []) -> [String: String] {
    let rows = server.sorted { ($0.sortOrder ?? Int.max) < ($1.sortOrder ?? Int.max) }
    var taken = claimed
    var out: [String: String] = [:]
    for l in local {
        if let row = rows.first(where: { sameServerId($0.id, l.key) && !taken.contains($0.id) }) {
            out[l.key] = row.id
            taken.insert(row.id)
        }
    }
    for l in local where out[l.key] == nil {
        if let row = rows.first(where: { $0.sortOrder == l.sortOrder && sameStopName($0.name, l.name) && !taken.contains($0.id) }) {
            out[l.key] = row.id
            taken.insert(row.id)
        }
    }
    for l in local where out[l.key] == nil {
        if let row = rows.first(where: { sameStopName($0.name, l.name) && !taken.contains($0.id) }) {
            out[l.key] = row.id
            taken.insert(row.id)
        }
    }
    return out
}

/// Photo URLs for the photo strips, keyed by this phone's night and venue ids.
struct NightPhotoIndex {
    /// Every photo of a night, oldest first.
    var byNight: [String: [String]] = [:]
    /// A night's photos that aren't tied to one of its stops: old night-level photos, or all of
    /// them while `night_photos.stop_id` doesn't exist yet.
    var unattached: [String: [String]] = [:]
    /// Photos of one stop, keyed by local venue id.
    var byStop: [String: [String]] = [:]
    /// Local venue id -> `stops.id`.
    var serverStopIds: [String: String] = [:]
    /// The stops fetch worked (or there was nothing to ask for), so a stop missing from
    /// `serverStopIds` really has no server row.
    var stopsLoaded = false
    /// The photo rows came back (or there was nothing to ask for). False after a failed load, so
    /// a screen reloading its signed links can keep the photos it already shows.
    var photosLoaded = false

    /// For a per-stop screen: whether this reload should replace `shown`, the index already on
    /// screen. Not when the reload failed at something `shown` got. A failed stops fetch puts
    /// every photo under `unattached` and empties `byStop` and `serverStopIds`, which would
    /// blank the stop strips until the next reload.
    func shouldReplace(_ shown: NightPhotoIndex) -> Bool {
        (photosLoaded || !shown.photosLoaded) && (stopsLoaded || !shown.stopsLoaded)
    }

    /// Every photo of a night with its id and stop, oldest first: what the cover rule reads.
    var refsByNight: [String: [NightPhotoRef]] = [:]
    /// `stops.id` of each night's starred stops, in night order. Filled when stops were loaded.
    var starredStopIds: [String: [String]] = [:]

    /// A night's photos for the share card: each stop's photos in `stopIds` order, then the
    /// night's other photos, each once. A photo's stop is its index in `stopIds`, the card's list.
    func shareCardPhotos(nightId: String, stopIds: [String]) -> (urls: [String], stops: [String: Int]) {
        var urls: [String] = []
        var stops: [String: Int] = [:]
        for (i, id) in stopIds.enumerated() {
            for url in byStop[id] ?? [] where stops[url] == nil {
                urls.append(url)
                stops[url] = i
            }
        }
        var seen = Set(urls)
        urls += (unattached[nightId] ?? []).filter { seen.insert($0).inserted }
        return (urls, stops)
    }
}

// MARK: - Stop photo uploads (queue + retry)

/// One stop photo that still has to reach the server. Its JPEG sits on disk beside the queue file.
struct PendingStopPhoto: Codable, Identifiable, Equatable {
    /// Local uuid. Names the JPEG on disk and the object in the bucket.
    let id: String
    let nightId: String
    /// Venue id on this phone.
    let localStopId: String
    let stopName: String
    /// Where the stop sat in the night when the photo was added; compared with `stops.sort_order`.
    let sortOrder: Int
    /// `stops.id`, once known.
    var stopId: String?
    /// The object path once the bucket upload worked, so a retry only redoes the row. Items queued
    /// by older builds hold the object's full public URL here; `uploadStopPhoto` reads both.
    var url: String?
    /// Why the last try failed. nil means it hasn't been tried yet.
    var problem: String?
    /// The account that added it. Only that account ever sends it. Nil in a queue written before this
    /// was kept, which was always the signed-in account's.
    var ownerId: String? = nil

    func belongs(to userId: String?) -> Bool {
        guard let ownerId else { return true }
        return ownerId.caseInsensitiveCompare(userId ?? "") == .orderedSame
    }
}

extension Notification.Name {
    /// `StopPhotoUploads.finish`: a stop photo reached the server (`userInfo`: "id", "nightId").
    static let stopPhotoLanded = Notification.Name("LoreStopPhotoLanded")
}

/// Photos picked for one stop, ready to stage.
struct StopPhotoGroup {
    let localStopId: String
    let stopName: String
    let sortOrder: Int
    var stopId: String? = nil
    let jpegs: [Data]
}

/// Stop photos on their way to Supabase, kept on disk until they land.
///
/// RevealStep stages a new night's JPEGs here before `AppModel.commit`, and `syncNight` claims them
/// once the stop rows come back with ids. Edit night stages photos for stops that already have
/// rows. Whatever fails stays here (JPEG bytes, night id, stop id, local stop id) so Nights and Edit
/// night can offer a retry after the reveal screen is gone. A retry never inserts the night again.
@MainActor
final class StopPhotoUploads: ObservableObject {
    static let shared = StopPhotoUploads()

    @Published private(set) var items: [PendingStopPhoto] = []
    /// Nights with an upload pass running right now.
    @Published private(set) var busyNights: Set<String> = []
    /// Goes up each time a photo lands, so photo strips know to reload.
    @Published private(set) var landed = 0

    private let folder: URL
    /// Photos of accounts signed out on this phone, a folder each (`setAside`).
    private let keptFolder: URL
    /// Bytes staged during this run, so the first upload doesn't read them back from disk.
    private var fresh: [String: Data] = [:]
    /// Nights that asked for another pass while one was running.
    private var again: Set<String> = []

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        folder = base.appendingPathComponent("StopPhotoUploads", isDirectory: true)
        keptFolder = base.appendingPathComponent("StopPhotosKept", isDirectory: true)
        readQueue()
    }

    /// True while queue.json is there but couldn't be read (the phone hasn't been unlocked since it
    /// restarted, a brief disk error). That isn't "no photos", so nothing is written over it.
    private var queueUnread = false

    /// Adds the photos an earlier run left in queue.json.
    private func readQueue() {
        let url = folder.appendingPathComponent("queue.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            queueUnread = false
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            queueUnread = true
            return
        }
        queueUnread = false
        let saved = (try? JSONDecoder().decode([PendingStopPhoto].self, from: data)) ?? []
        let here = Set(items.map { $0.id })
        // Nothing from an earlier run is still uploading.
        var earlier = saved.filter { !here.contains($0.id) }
        for i in earlier.indices where earlier[i].problem == nil {
            earlier[i].problem = "The upload was interrupted."
        }
        items = earlier + items
    }

    /// Sends every photo that didn't upload again, on its own: on reconnect and on coming to the
    /// foreground. Not for `waiting` nights, whose own save sends theirs.
    func retryFailed(except waiting: Set<String>) {
        if queueUnread { readQueue() }
        let skip = Set(waiting.map { $0.lowercased() })
        for id in Set(items.filter { $0.problem != nil }.map { $0.nightId })
        where !skip.contains(id.lowercased()) && !busyNights.contains(id) {
            retry(nightId: id)
        }
    }

    func pending(for nightId: String) -> [PendingStopPhoto] { items.filter { $0.nightId == nightId } }
    func isBusy(_ nightId: String) -> Bool { busyNights.contains(nightId) }

    /// Keeps each JPEG (in memory and on disk) and queues it for the night.
    func stage(_ groups: [StopPhotoGroup], nightId: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var added: [PendingStopPhoto] = []
        for group in groups {
            for jpeg in group.jpegs {
                let id = UUID().uuidString.lowercased()
                fresh[id] = jpeg
                // Kept in memory for this run either way; the disk copy is what survives a relaunch.
                do { try jpeg.write(to: file(id), options: .atomic) } catch {
                    ErrorReporter.shared.report(error, source: "StopPhotoUploads.stage write")
                }
                added.append(PendingStopPhoto(id: id, nightId: nightId, localStopId: group.localStopId,
                                              stopName: group.stopName, sortOrder: group.sortOrder,
                                              stopId: group.stopId, url: nil, problem: nil,
                                              ownerId: SupabaseAPI.shared.userId))
            }
        }
        guard !added.isEmpty else { return }
        items += added
        save()
    }

    /// The night's photos that haven't been tried yet. Marks the night busy until `release`.
    /// While another pass runs for the night it takes nothing and has that pass run once more when it
    /// ends, so the same photo is never uploaded by two passes at once.
    func claim(nightId: String) -> [PendingStopPhoto] {
        guard !busyNights.contains(nightId) else {
            again.insert(nightId)
            return []
        }
        let batch = items.filter { $0.nightId == nightId && $0.problem == nil }
        if !batch.isEmpty { busyNights.insert(nightId) }
        return batch
    }

    func release(nightId: String) {
        busyNights.remove(nightId)
        if again.remove(nightId) != nil { retry(nightId: nightId) }
    }

    /// Runs an upload pass over every waiting photo of the night. Never re-inserts the night.
    func retry(nightId: String) {
        guard !busyNights.contains(nightId) else {
            again.insert(nightId)
            return
        }
        let batch = pending(for: nightId)
        guard !batch.isEmpty else { return }
        busyNights.insert(nightId)
        Task {
            await SupabaseAPI.shared.uploadPendingStopPhotos(batch, nightId: nightId)
            self.release(nightId: nightId)
        }
    }

    /// Saves progress (the uploaded URL) or a failure for one photo.
    func update(_ item: PendingStopPhoto) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i] = item
        save()
    }

    /// Marks these photos failed for the same reason.
    func fail(_ batch: [PendingStopPhoto], reason: String) {
        let ids = Set(batch.map { $0.id })
        guard !ids.isEmpty else { return }
        var next = items
        for i in next.indices where ids.contains(next[i].id) { next[i].problem = reason }
        items = next
        save()
    }

    /// The photo and its row are on the server: forget it. Posts `photoLanded`, so the night
    /// outbox drops its copy and never puts it back here.
    func finish(_ item: PendingStopPhoto) {
        forget([item.id])
        landed += 1
        NotificationCenter.default.post(name: .stopPhotoLanded, object: nil,
                                        userInfo: ["id": item.id, "nightId": item.nightId])
    }

    /// Puts back a photo the night outbox kept (same id), when this queue no longer has it (log
    /// out empties it). Not tried yet, so the night's save uploads it.
    func restage(_ item: PendingStopPhoto, jpeg: Data) {
        guard !isQueued(item.id) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fresh[item.id] = jpeg
        do { try jpeg.write(to: file(item.id), options: .atomic) } catch {
            ErrorReporter.shared.report(error, source: "StopPhotoUploads.restage write")
        }
        items.append(item)
        save()
    }

    /// Throws away a night's waiting photos and their files.
    func discard(nightId: String) {
        guard !busyNights.contains(nightId) else { return }
        forget(Set(pending(for: nightId).map { $0.id }))
    }

    /// Sign-out, chosen or not: the queue is emptied (`removeAll`), and the photos that hadn't
    /// uploaded wait in their own account's folder until it signs in again (`bringBack`). Nothing
    /// shows or sends them meanwhile. `fallbackOwner` is whose the queue is, for a photo that doesn't
    /// say; with neither, it is dropped.
    func setAside(fallbackOwner: String?) {
        // Written before the phone was unlocked: read now, or it would be deleted unseen.
        if queueUnread { readQueue() }
        for (owner, photos) in Dictionary(grouping: items, by: { Self.folderName($0.ownerId ?? fallbackOwner) }) {
            guard let owner else { continue }
            let home = keptFolder.appendingPathComponent(owner, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
                var kept = keptPhotos(in: home)
                for photo in photos where !kept.contains(where: { $0.id == photo.id }) {
                    let copy = home.appendingPathComponent("\(photo.id).jpg")
                    // Moved, so a full phone can keep them too. Written only when its file never was.
                    let moved = (try? FileManager.default.moveItem(at: file(photo.id), to: copy)) != nil
                    let written = moved || (fresh[photo.id].map { (try? $0.write(to: copy, options: .atomic)) != nil } ?? false)
                    if written { kept.append(photo) }
                }
                try JSONEncoder().encode(kept).write(to: home.appendingPathComponent("queue.json"), options: .atomic)
            } catch {
                ErrorReporter.shared.report(error, source: "StopPhotoUploads.setAside")
            }
        }
        removeAll()
    }

    /// The account signed in again: its photos go back in the queue, to be sent like any that failed.
    /// Only `ownerId`'s own folder is read. True when there were any.
    @discardableResult
    func bringBack(ownerId: String?) -> Bool {
        guard let name = Self.folderName(ownerId), let ownerId else { return false }
        let home = keptFolder.appendingPathComponent(name, isDirectory: true)
        let kept = keptPhotos(in: home)
        guard !kept.isEmpty else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var back: [PendingStopPhoto] = []
        for var photo in kept where !isQueued(photo.id) {
            guard let jpeg = try? Data(contentsOf: home.appendingPathComponent("\(photo.id).jpg")),
                  (try? jpeg.write(to: file(photo.id), options: .atomic)) != nil else { continue }
            photo.ownerId = ownerId
            photo.problem = photo.problem ?? "The upload was interrupted."
            back.append(photo)
        }
        items += back
        guard save() else {
            // Not on disk: they stay where they are for the next load, never in both places.
            let ids = Set(back.map(\.id))
            items.removeAll { ids.contains($0.id) }
            return false
        }
        // One whose file couldn't be read now stays for next time; one with no file is gone.
        let unread = kept.filter { photo in
            !isQueued(photo.id)
                && FileManager.default.fileExists(atPath: home.appendingPathComponent("\(photo.id).jpg").path)
        }
        if !unread.isEmpty, let data = try? JSONEncoder().encode(unread) {
            try? data.write(to: home.appendingPathComponent("queue.json"), options: .atomic)
            for photo in back { try? FileManager.default.removeItem(at: home.appendingPathComponent("\(photo.id).jpg")) }
        } else {
            try? FileManager.default.removeItem(at: home)
        }
        return !back.isEmpty
    }

    /// Delete account: what waited for it here goes too.
    func forgetKept(ownerId: String) {
        guard let name = Self.folderName(ownerId) else { return }
        try? FileManager.default.removeItem(at: keptFolder.appendingPathComponent(name, isDirectory: true))
    }

    private func keptPhotos(in home: URL) -> [PendingStopPhoto] {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("queue.json")) else { return [] }
        return (try? JSONDecoder().decode([PendingStopPhoto].self, from: data)) ?? []
    }

    /// An account's folder, or nil without one.
    private static func folderName(_ ownerId: String?) -> String? {
        let name = NightOutbox.safeName(ownerId ?? "")
        return name.isEmpty ? nil : name
    }

    /// Delete account (and `setAside`): drops every waiting photo and its file, busy or not. A pass
    /// that is still running checks `isQueued` before each request, so it stops at its next step
    /// instead of sending this account's photos with whatever session is stored next, and its
    /// later `update`/`fail`/`finish`/`release` calls find nothing to change.
    func removeAll() {
        items = []
        fresh = [:]
        busyNights = []
        again = []
        queueUnread = false
        try? FileManager.default.removeItem(at: folder)
    }

    /// False once the photo has left the queue: landed, discarded, or dropped by `removeAll`.
    func isQueued(_ id: String) -> Bool { items.contains { $0.id == id } }

    /// JPEG bytes for a photo, from this run's memory or from disk.
    func jpeg(for id: String) -> Data? { fresh[id] ?? (try? Data(contentsOf: file(id))) }

    private func forget(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        for id in ids {
            fresh[id] = nil
            try? FileManager.default.removeItem(at: file(id))
        }
        items.removeAll { ids.contains($0.id) }
        save()
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent("\(id).jpg") }

    /// False when the queue isn't on disk as it is now.
    @discardableResult
    private func save() -> Bool {
        if queueUnread { readQueue() }
        // Still can't be read: the photos stay in memory for this run, and the next change tries again.
        guard !queueUnread else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let data = try JSONEncoder().encode(items)
            try data.write(to: folder.appendingPathComponent("queue.json"), options: .atomic)
            return true
        } catch {
            ErrorReporter.shared.report(error, source: "StopPhotoUploads.save queue")
            return false
        }
    }
}
