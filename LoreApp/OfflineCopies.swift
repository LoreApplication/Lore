import SwiftUI
import LoreCore

// Lore with no connection, or a bad one: the last library, feed and friends' nights the server sent
// are kept on the phone (`SavedCopies`, LoreCore), shown at once, and replaced when it answers.
// Copies are only ever shown. What still has to be sent is in `NightOutbox`, except a profile photo
// that hasn't uploaded (`ownPhoto`, OwnPhoto.swift) and photos for friends' nights (`SavedFriendPhoto`).

// MARK: - The copies

enum OfflineCopies {
    enum Name: String { case library, feed, friends, explore, profile, photos, wantToTry, lists, ambassador, contacts, ownPhoto, comments }

    /// Off in unit tests unless one sets its own, so no test sees another's nights.
    nonisolated(unsafe) static var store: SavedCopies? =
        ExploreLeadStore.isTesting ? nil : SavedCopies(root: SavedCopies.defaultRoot())
    nonisolated(unsafe) static var photos: PhotoDiskCache? =
        ExploreLeadStore.isTesting ? nil : PhotoDiskCache(root: PhotoDiskCache.defaultRoot())

    private static let lock = NSLock()
    /// People blocked or unfollowed since Lore opened. A page asked for before that still has them.
    nonisolated(unsafe) private static var left: Set<String> = []

    static func load<Body: Codable>(_ type: Body.Type, _ name: Name, maxAge: TimeInterval? = nil) -> Body? {
        guard SupabaseAPI.shared.isLoggedIn, let owner = SupabaseAPI.shared.userId else { return nil }
        return store?.load(type, name.rawValue, for: owner, maxAge: maxAge)
    }

    /// `owner` is the account that asked for it: one that has left writes nothing.
    static func save<Body: Codable>(_ body: Body, _ name: Name, owner: String?) {
        guard let owner, let store else { return }
        // Before the check: a log out in between empties the store, and this write with it.
        let turn = store.turn
        guard SupabaseAPI.shared.isLoggedIn, isStillSignedIn(as: owner) else { return }
        store.save(body, name.rawValue, for: owner, turn: turn)
    }

    /// An account whose profile was just made here has no nights, so its kept library starts as an empty
    /// one: a first night can be ranked before the server's library has ever loaded. It is sent only
    /// once that is in, and placed in it, like any night ranked in a kept library
    /// (`AppModel.isShowingSavedLibrary`).
    static func startEmptyLibrary(owner: String) { save(SavedLibrary(emptyDatabase()), .library, owner: owner) }

    /// Log out, account switch, delete account. Photos still on their way to friends' nights wait for
    /// their own account to sign in again, unless it was deleted.
    static func clear(deleted: Bool = false, owner: String? = nil) {
        lock.withLock { left = [] }
        if !deleted {
            SavedFriendPhoto.setAside()
        } else if let owner {
            SavedFriendPhoto.forgetAside(owner: owner)
        }
        store?.clear()
        photos?.clear()
        PhotoLoader.forgetAll()
    }

    /// As `HomeWidget.clearIfSignedOut`: nobody is signed in as Lore opens.
    static func clearIfSignedOut() {
        guard !SupabaseAPI.shared.isLoggedIn, SupabaseAPI.shared.vault.isReadable else { return }
        clear()
    }

    // MARK: Someone blocked or unfollowed

    static func isGone(_ id: String?) -> Bool {
        guard let id = id?.lowercased() else { return false }
        return lock.withLock { left.contains(id) } || SupabaseAPI.shared.isBlocked(id)
    }

    /// Their nights and photos leave every copy now.
    static func forget(person id: String) {
        lock.withLock { _ = left.insert(id.lowercased()) }
        drop([id])
    }

    /// The same for people the server says you don't follow any more: unfollowed on another phone, or
    /// they blocked you, which ends the follow.
    static func drop(_ people: [String]) {
        let gone = Set(people.map { $0.lowercased() })
        guard !gone.isEmpty, let owner = SupabaseAPI.shared.userId, let store else { return }
        let isGone: (String?) -> Bool = { $0.map { gone.contains($0.lowercased()) } ?? false }
        store.change(SavedFeed.self, Name.feed.rawValue, for: owner) { $0.leaveOut(isGone) }
        store.change([PlaceNight].self, Name.friends.rawValue, for: owner) { $0.removeAll { isGone($0.owner?.id) } }
        store.change([SBProfile].self, Name.contacts.rawValue, for: owner) { $0.removeAll { isGone($0.id) } }
        store.change(SavedExplore.self, Name.explore.rawValue, for: owner) { $0.leaveOut(isGone) }
        // Before, so a download on its way keeps nothing; and after, for one read from here meanwhile.
        // Everything: these are kept by path, not by person.
        PhotoLoader.forgetAll()
        for id in people { photos?.removePerson(id, account: owner) }
        PhotoLoader.forgetAll()
    }

    /// A night of yours that was deleted: the next offline opening doesn't bring its card back.
    static func drop(night id: String) {
        guard let owner = SupabaseAPI.shared.userId, let store else { return }
        store.change(SavedFeed.self, Name.feed.rawValue, for: owner) { $0.leaveOut(night: id) }
    }

    /// Followed again.
    static func welcome(person id: String) {
        lock.withLock { _ = left.remove(id.lowercased()) }
    }
}

// MARK: - What is kept

/// A friend's night, with its photos by their place in Storage: a signed link is a kind of key, and
/// is never written down.
struct SavedNight: Codable {
    private var night: SBNight
    private let cover: String?
    private let topPhotos: [String]?
    /// The others' photos of the same shared night (`SBNight.friendPhotoURLs`), kept apart here too.
    private var friendPhotos: [String]?

    init(_ night: SBNight) {
        var night = night
        night.nightPhotos = night.nightPhotos?.compactMap { row in
            StorageObjectRef.path(row.url, bucket: "night-photos").map { SBPhotoRow(url: $0, stopId: row.stopId, id: row.id) }
        }
        self.night = night
        cover = night.coverPhotoId
        topPhotos = night.topPhotoIds
        friendPhotos = night.friendPhotoURLs.compactMap { StorageObjectRef.path($0, bucket: "night-photos") }
    }

    /// As a page of the feed has it. The links load only from the photos on this phone
    /// (`PhotoCacheKey`, `StorageObjectRef.unsignedURL`), and are signed when the feed refreshes.
    func night(base: String) -> SBNight {
        var out = night
        out.coverPhotoId = cover
        out.topPhotoIds = topPhotos ?? []
        out.nightPhotos = night.nightPhotos?.map {
            SBPhotoRow(url: StorageObjectRef.unsignedURL($0.url, bucket: "night-photos", base: base), stopId: $0.stopId, id: $0.id)
        }
        out.friendPhotoURLs = (friendPhotos ?? []).map { StorageObjectRef.unsignedURL($0, bucket: "night-photos", base: base) }
        return out
    }

    var ownerId: String { night.userId }
    var id: String { night.id.lowercased() }
    var photoKeys: [PhotoCacheKey] {
        (night.nightPhotos ?? []).compactMap { PhotoCacheKey(bucket: "night-photos", path: $0.url) }
    }
    var friendPhotoKeys: [PhotoCacheKey] {
        (friendPhotos ?? []).compactMap { PhotoCacheKey(bucket: "night-photos", path: $0) }
    }

    /// People's tags on it, and the photos they added to it.
    mutating func leaveOutPeople(_ isGone: (String?) -> Bool) {
        night.nightTags = night.nightTags?.filter { !isGone($0.taggedUserId) }
        friendPhotos?.removeAll { isGone(PhotoCacheKey(bucket: "night-photos", path: $0)?.owner) }
    }
}

/// The feed's first page.
struct SavedFeed: Codable {
    private(set) var nights: [SavedNight]
    private(set) var followedIds: [String]

    init(nights: [SBNight], followedIds: [String]) {
        self.nights = nights.map(SavedNight.init)
        self.followedIds = followedIds
    }

    mutating func leaveOut(_ isGone: (String?) -> Bool) {
        nights.removeAll { isGone($0.ownerId) }
        for i in nights.indices { nights[i].leaveOutPeople(isGone) }
        followedIds.removeAll { isGone($0) }
    }

    mutating func leaveOut(night id: String) {
        nights.removeAll { $0.id == id.lowercased() }
    }

    static func load() -> SavedFeed? {
        guard var feed = OfflineCopies.load(SavedFeed.self, .feed, maxAge: OfflineCopy.friendsMaxAge) else { return nil }
        feed.leaveOut(OfflineCopies.isGone)
        return feed.nights.isEmpty ? nil : feed
    }

    /// The server's first page takes the place of the last one. People no longer followed leave every
    /// copy, and so do the photos of friends' nights that aren't on it any more: it doesn't say which
    /// were deleted, made private or only moved down, and one that moved down just loads again. The same
    /// for the others' photos of a shared night that no longer come with it. Reads
    /// and writes files: not on the main thread.
    static func save(_ nights: [SBNight], followedIds: [String], owner: String?) {
        guard let me = owner, isStillSignedIn(as: me) else { return }
        if let last = OfflineCopies.load(SavedFeed.self, .feed) {
            let followed = Set(followedIds.map { $0.lowercased() })
            OfflineCopies.drop(last.followedIds.filter { !followed.contains($0.lowercased()) })
            let still = Set(nights.map { $0.id.lowercased() })
            let shown = Set(nights.map(SavedNight.init).flatMap { $0.photoKeys + $0.friendPhotoKeys })
            let gone = last.nights.filter { !still.contains($0.id) && $0.ownerId.lowercased() != me.lowercased() }
                .flatMap(\.photoKeys)
                + last.nights.flatMap(\.friendPhotoKeys).filter { $0.owner.lowercased() != me.lowercased() }
            PhotoLoader.forget(gone.filter { !shown.contains($0) })
        }
        var feed = SavedFeed(nights: nights, followedIds: followedIds)
        feed.leaveOut(OfflineCopies.isGone)
        OfflineCopies.save(feed, .feed, owner: owner)
    }
}

/// Your people's nights on Explore's map.
struct SavedExplore: Codable {
    private(set) var nights: [SBNight]
    private let owners: [SBFriend]

    init(_ page: ExploreNightsPage) {
        nights = page.nights
        owners = page.owners.values.map {
            SBFriend(id: $0.id, username: $0.username, displayName: $0.displayName, avatarUrl: $0.avatarUrl)
        }
    }

    mutating func leaveOut(_ isGone: (String?) -> Bool) {
        nights.removeAll { isGone($0.userId) }
        for i in nights.indices { nights[i].nightTags = nights[i].nightTags?.filter { !isGone($0.taggedUserId) } }
    }

    var page: ExploreNightsPage {
        ExploreNightsPage(nights: nights, owners: Dictionary(owners.map {
            ($0.id.lowercased(), SBProfile(id: $0.id, username: $0.username, phone: nil, displayName: $0.displayName, bio: nil,
                                           avatarUrl: $0.avatarUrl, tasteTags: nil, inviteCode: nil))
        }, uniquingKeysWith: { first, _ in first }))
    }

    static func load() -> ExploreNightsPage? {
        guard var saved = OfflineCopies.load(SavedExplore.self, .explore, maxAge: OfflineCopy.friendsMaxAge) else { return nil }
        saved.leaveOut(OfflineCopies.isGone)
        return saved.nights.isEmpty ? nil : saved.page
    }

    static func save(_ page: ExploreNightsPage, owner: String?) {
        var saved = SavedExplore(page)
        saved.leaveOut(OfflineCopies.isGone)
        OfflineCopies.save(saved, .explore, owner: owner)
    }
}

/// Your own lists and what's on them.
struct SavedLists: Codable {
    let lists: [SBUserList]
    let items: [SBListItem]
}

/// The top of your profile. Never the phone number.
struct SavedProfile: Codable {
    let displayName: String
    let bio: String
    let avatarUrl: String?
    let tasteTags: [String]
}

/// Which photos your own nights have, by lowercased night id, and their starred stops.
struct SavedNightPhotos: Codable {
    var rows: [String: [SBNightPhotoRow]] = [:]
    var stops: [String: [SBStopRef]] = [:]

    /// Nil when this phone never heard about any of these nights: that isn't "no photos".
    static func rows(for ids: [String]) -> [SBNightPhotoRow]? {
        guard let saved = OfflineCopies.load(SavedNightPhotos.self, .photos),
              ids.contains(where: { saved.rows[$0.lowercased()] != nil }) else { return nil }
        return ids.flatMap { saved.rows[$0.lowercased()] ?? [] }
    }

    static func stops(for ids: [String]) -> [SBStopRef]? {
        guard let saved = OfflineCopies.load(SavedNightPhotos.self, .photos),
              ids.contains(where: { saved.stops[$0.lowercased()] != nil }) else { return nil }
        return ids.flatMap { saved.stops[$0.lowercased()] ?? [] }
    }

    /// The server's answer for these nights replaces what was kept for them.
    static func keep(rows: [SBNightPhotoRow], stops: [SBStopRef]?, for ids: [String], owner: String?) {
        guard let store = OfflineCopies.store, let owner else { return }
        let turn = store.turn
        guard SupabaseAPI.shared.isLoggedIn, isStillSignedIn(as: owner) else { return }
        let byNight = Dictionary(grouping: rows.compactMap { row in
            StorageObjectRef.path(row.url, bucket: "night-photos")
                .map { SBNightPhotoRow(nightId: row.nightId, url: $0, stopId: row.stopId, id: row.id) }
        }) { $0.nightId.lowercased() }
        let stopsByNight = stops.map { Dictionary(grouping: $0) { ($0.nightId ?? "").lowercased() } }
        // In the store's own turn: two screens loading at once each keep theirs.
        store.change(SavedNightPhotos.self, OfflineCopies.Name.photos.rawValue, for: owner, turn: turn,
                     creating: SavedNightPhotos()) { saved in
            for id in ids.map({ $0.lowercased() }) {
                saved.rows[id] = byNight[id] ?? []
                if let stopsByNight { saved.stops[id] = stopsByNight[id] ?? [] }
            }
        }
    }
}

/// A photo you added to a friend's night, from the tap until it's there (`FriendNightPhotos`). As it is
/// sent: resized, with nothing about where it was taken. A file each. At log out they are set aside: nothing
/// shows or sends them until the same account signs in here again (`bringBack`).
struct SavedFriendPhoto: Codable {
    let id: String
    let nightId: String
    let addedAt: Date
    let jpeg: Data

    private static let prefix = "friendPhoto-"

    /// Done when this returns. `turn` is the store's from when it was added: a log out since keeps nothing.
    func keep(owner: String, turn: Int) {
        guard let store = OfflineCopies.store, SupabaseAPI.shared.isLoggedIn, isStillSignedIn(as: owner) else { return }
        store.save(self, Self.prefix + id, for: owner, turn: turn)
        store.flush()
    }

    /// The account's, oldest first.
    static func waiting(for owner: String, except known: Set<String>) -> [SavedFriendPhoto] {
        guard let store = OfflineCopies.store else { return [] }
        return store.names(startingWith: prefix, for: owner)
            .filter { !known.contains(String($0.dropFirst(prefix.count))) }
            .compactMap { store.load(SavedFriendPhoto.self, $0, for: owner) }
            .sorted { $0.addedAt < $1.addedAt }
    }

    static func remove(_ id: String, owner: String?) {
        guard let owner else { return }
        OfflineCopies.store?.remove(prefix + id, for: owner)
    }

    // MARK: Signed out

    /// Beside the copies, so clearing those leaves it.
    private static var aside: SavedCopies? {
        OfflineCopies.store.map {
            SavedCopies(root: $0.root.deletingLastPathComponent()
                .appendingPathComponent($0.root.lastPathComponent + "Aside", isDirectory: true))
        }
    }

    static func setAside() {
        guard let aside else { return }
        OfflineCopies.store?.move(startingWith: prefix, to: aside)
    }

    /// The account signed in again: its own go back with its copies. True when there were any.
    static func bringBack(owner: String?) -> Bool {
        guard let owner, let store = OfflineCopies.store, SupabaseAPI.shared.isLoggedIn, isStillSignedIn(as: owner) else { return false }
        return aside?.move(startingWith: prefix, for: owner, to: store) ?? false
    }

    /// The account was deleted.
    static func forgetAside(owner: String) { aside?.removeAll(for: owner) }
}

// MARK: - Whether there's a connection

/// `ConnectionWatch` for the screens. Off says so after a second, so one lost request doesn't flash.
@MainActor
final class ConnectionStatus: ObservableObject {
    static let shared = ConnectionStatus()
    @Published private(set) var isOffline = false
    private var observer: NSObjectProtocol?

    init(watch: ConnectionWatch = .shared, delay: TimeInterval = 1) {
        observer = NotificationCenter.default.addObserver(forName: ConnectionWatch.changed, object: nil,
                                                          queue: .main) { [weak self] _ in
            Task { @MainActor in
                if watch.isOffline { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                guard let self, self.isOffline != watch.isOffline else { return }
                self.isOffline = watch.isOffline
            }
        }
        isOffline = watch.isOffline
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
}

/// "No connection. Showing your last update." Quiet, small, and gone once there's an answer.
@MainActor
struct OfflineLine: View {
    @ObservedObject var model: AppModel
    /// Over a full-screen page: on its own small ground.
    var floats = false
    @ObservedObject private var status = ConnectionStatus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: AppModel, floats: Bool = false) {
        self.model = model
        self.floats = floats
    }

    private var line: String? {
        OfflineCopy.line(offline: status.isOffline, refreshFailed: model.libraryLoadFailed && model.isShowingSavedLibrary,
                         hasSaved: model.serverLibraryApplied || model.isShowingSavedLibrary,
                         nightsWaiting: model.nightsWaitingForLibrary.count,
                         isEmpty: !model.serverLibraryApplied && model.db.evenings.isEmpty)
    }

    var body: some View {
        Group {
            if let line {
                if floats {
                    OfflineWords(line: line)
                        .padding(.horizontal, Theme.spaceMD).padding(.vertical, 6)
                        .background(Capsule().fill(Theme.surface))
                        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                        .padding(.horizontal, Theme.pageEdge)
                        .transition(.opacity)
                } else {
                    OfflineWords(line: line)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.pageEdge).padding(.bottom, 6)
                        .transition(.opacity)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: line)
    }
}

struct OfflineWords: View {
    let line: String

    var body: some View {
        Text(line)
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("offline.line")
    }
}

/// In place of Edit night and Re-rank while your nights are only a copy.
struct NeedsConnection: View {
    let title: String
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            StepHeader(title: title, sub: nil, onClose: onClose)
            Text(OfflineCopy.editingWaits)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("offline.needsConnection")
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Theme.background.ignoresSafeArea())
    }
}

// MARK: - Places this phone knows

enum PhonePlaces {
    /// Yours, the ones you saved, then your friends'.
    @MainActor
    static var groups: [[PhonePlace]] {
        let wanted = (OfflineCopies.load([SBWantToTry].self, .wantToTry) ?? []).filter { $0.sourceNightId == nil }
            .map { PhonePlace(name: $0.placeName, latitude: $0.lat, longitude: $0.lng) }
        let listed = (OfflineCopies.load(SavedLists.self, .lists)?.items ?? []).filter { $0.sourceNightId == nil }
            .map { PhonePlace(name: $0.placeName, latitude: $0.lat, longitude: $0.lng) }
        let nights = PlacePrivacy.friendsNights(PlaceNightsStore.shared.nightsOnPhone, me: SupabaseAPI.shared.userId,
                                                blocked: SupabaseAPI.shared.blockedIds)
        return [PhonePlace.own(MyNightsSnapshot.shared.db), wanted + listed, PhonePlace.friends(nights)]
    }
}

extension PlaceResult {
    init(_ place: PhonePlace) {
        self.init(name: place.name, category: place.category, tag: place.subtype, area: place.area, price: nil,
                  completion: nil, latitude: place.latitude, longitude: place.longitude,
                  lat: place.latitude, lng: place.longitude, resolved: true)
    }
}
