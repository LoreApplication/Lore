import Photos
import PhotosUI
import SwiftUI
import LoreCore

// Your photos on a friend's night you're tagged on (NightAddPhotos.swift in LoreCore has the rules and
// the words). They go up one at a time and show on the page at once. They're on the night in your name:
// never its cover, its top photos' picks or its owner's share card.

// MARK: - On their way

/// Photos on their way to friends' nights. Each is kept on the phone from the tap until it's there
/// (`SavedFriendPhoto`), so closing Lore or losing the connection never loses one: what's left goes by
/// itself when Lore opens or is back online (`resume`). One that can't go says so.
@MainActor
final class FriendNightPhotos: ObservableObject {
    static let shared = FriendNightPhotos()
    /// Posted when a night's have all gone and some made it: your copy of the night shows them too.
    static let didLand = Notification.Name("LoreFriendNightPhotosLanded")
    /// Posted with the line to show when ones going by themselves can't be added after all.
    static let gaveUp = Notification.Name("LoreFriendNightPhotosGaveUp")

    struct Item: Identifiable {
        let id: String
        let nightId: String
        /// The account that added it, the only one that ever sends it.
        let owner: String?
        let image: UIImage
        var problem: NightAddPhotos.Problem?
        /// Tried before, so it may be on the night already.
        var isRetry = false
        /// Written to the phone (or it couldn't be), so it can be sent.
        var isKept = false
        /// Going by itself, not from a tap just now.
        var isResumed = false
    }

    typealias Send = (_ jpeg: Data, _ nightId: String, _ photoId: String, _ isRetry: Bool) async throws -> String
    typealias Keep = (_ photo: SavedFriendPhoto, _ owner: String, _ turn: Int) async -> Void

    @Published private(set) var items: [Item] = []
    /// The links of the ones that made it, by lowercased night id, until the night's page has them.
    @Published private(set) var landed: [String: [String]] = [:]

    private let send: Send
    /// Takes back one that may have made it, though its answer didn't.
    private let undo: (_ nightId: String, _ photoId: String) async -> Void
    /// Writes one to the phone. Done when it returns.
    private let keep: Keep
    private let currentUser: () -> String?
    /// The least time between two tries begun by the connection coming back.
    private let gap: TimeInterval
    private var sending: Set<String> = []
    /// The nights with some that made it since their last `didLand`.
    private var landedNow: Set<String> = []
    /// Goes up when the account changes: what was on its way is let go.
    private var generation = 0
    /// Done with since Lore opened, so one being read from the phone meanwhile isn't put back.
    private var done: Set<String> = []
    /// Reading what an earlier run left on the phone. Those were added first, so nothing goes meanwhile.
    private var isReading = false
    /// When the last one was added. The next is always later, even if the phone's clock went back, so
    /// the ones on the phone keep their order.
    private var lastAdded = Date.distantPast
    /// Goes up with each `resume`.
    private var resumes = 0
    private var backOnline: Task<Void, Never>?
    private var backOnlineAt: TimeInterval?

    init(send: @escaping Send = {
        try await SupabaseAPI.shared.addPhotoToFriendsNight($0, nightId: $1, photoId: $2, isRetry: $3)
    }, undo: @escaping (_ nightId: String, _ photoId: String) async -> Void = {
        guard let path = SupabaseAPI.shared.friendsNightPhotoPath(nightId: $0, photoId: $1) else { return }
        try? await SupabaseAPI.shared.removePhotoFromFriendsNight(path, nightId: $0)
    }, keep: @escaping Keep = { photo, owner, turn in
        await Task.detached(priority: .userInitiated) { photo.keep(owner: owner, turn: turn) }.value
    }, currentUser: @escaping () -> String? = { SupabaseAPI.shared.isLoggedIn ? SupabaseAPI.shared.userId : nil },
         gap: TimeInterval = AppModel.stopPhotoRetryGap) {
        self.send = send
        self.undo = undo
        self.keep = keep
        self.currentUser = currentUser
        self.gap = gap
    }

    func items(on nightId: String) -> [Item] { items.filter { $0.nightId == nightId.lowercased() } }

    func add(_ image: UIImage, to nightId: String) {
        let item = Item(id: UUID().uuidString.lowercased(), nightId: nightId.lowercased(), owner: currentUser(), image: image)
        items.append(item)
        let started = generation, turn = OfflineCopies.store?.turn ?? 0
        let now = max(Date(), lastAdded.addingTimeInterval(0.001))
        lastAdded = now
        Task {
            let hold = BackgroundHold(name: "lore.friendNightPhotos.keep")
            defer { hold.end() }
            await UploadJPEGs.encode([image])
            if let owner = item.owner, let jpeg = image.uploadJPEG() {
                let kept = SavedFriendPhoto(id: item.id, nightId: item.nightId, addedAt: now, jpeg: jpeg)
                await keep(kept, owner, turn)
            }
            guard generation == started else { return }
            // Left out, or given up on, while it was being written: nothing stays for a later run to send.
            if done.contains(item.id) { SavedFriendPhoto.remove(item.id, owner: item.owner) }
            if let i = items.firstIndex(where: { $0.id == item.id }) {
                items[i].isKept = true
                // Added after the night's others were cut off: they're tried again with it, before it.
                if items[i].problem == nil {
                    for j in items[..<i].indices where items[j].nightId == item.nightId && items[j].problem == .offline {
                        items[j].problem = nil
                    }
                }
            }
            run(item.nightId)
        }
    }

    func retry(_ nightId: String) {
        let night = nightId.lowercased()
        for i in items.indices where items[i].nightId == night {
            items[i].problem = nil
            items[i].isResumed = false
        }
        run(night)
    }

    /// Lore opened, or is back online: what's left goes on, with what an earlier run left on the phone.
    func resume() async {
        guard !isReading, let owner = currentUser() else { return }
        isReading = true
        let started = generation, known = Set(items.map(\.id)).union(done)
        let left = await Task.detached(priority: .userInitiated) {
            SavedFriendPhoto.waiting(for: owner, except: known).compactMap { photo in
                UploadJPEGs.screenCopy(ofUpload: photo.jpeg).map { (photo: photo, image: PickedImage(image: $0)) }
            }
        }.value
        isReading = false
        // Whatever happened, the ones that waited for this go.
        defer { for night in Set(items.map(\.nightId)) { run(night) } }
        guard generation == started, isStillSignedIn(as: owner) else { return }
        var earlier: [Item] = []
        for (photo, picture) in left where !done.contains(photo.id) && !items.contains(where: { $0.id == photo.id }) {
            guard let image = picture.image else { continue }
            earlier.append(Item(id: photo.id, nightId: photo.nightId, owner: owner, image: image,
                                isRetry: true, isKept: true, isResumed: true))
            lastAdded = max(lastAdded, photo.addedAt)
        }
        // Before any added since Lore opened.
        items.insert(contentsOf: earlier, at: 0)
        resumes += 1
        for i in items.indices where items[i].problem?.canRetry == true {
            items[i].problem = nil
            items[i].isResumed = true
        }
    }

    /// A connection that drops uploads but answers the rest looks like "back online" again and again, so
    /// these keep their distance. One that comes too soon waits its turn.
    func connectionCameBack() {
        guard backOnline == nil else { return }
        let wait = backOnlineAt.map { max(0, gap - (ProcessInfo.processInfo.systemUptime - $0)) } ?? 0
        backOnline = Task {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            backOnline = nil
            backOnlineAt = ProcessInfo.processInfo.systemUptime
            await resume()
        }
    }

    /// Leaves out the ones that couldn't be added.
    func drop(_ nightId: String) {
        let gone = items(on: nightId).filter { $0.problem != nil }
        forget(gone)
        items.removeAll { item in gone.contains { $0.id == item.id } }
        // The others were taken back when Lore gave up on them.
        let mayBeOn = gone.filter { $0.problem?.canRetry == true }
        Task { for item in mayBeOn { await undo(item.nightId, item.id) } }
    }

    /// You took this one off the night.
    func removed(_ url: String) {
        guard let path = StorageObjectRef.path(url, bucket: "night-photos") else { return }
        let gone = items.filter { path.hasSuffix("/\($0.nightId)/\($0.id).jpg") }
        forget(gone)
        items.removeAll { item in gone.contains { $0.id == item.id } }
        // Taken off on your own copy, before the friend's page had it: it would come back there, broken.
        for (night, links) in landed {
            let left = links.filter { StorageObjectRef.path($0, bucket: "night-photos")?.lowercased() != path.lowercased() }
            if left.count < links.count { landed[night] = left.isEmpty ? nil : left }
        }
    }

    /// The page has them now.
    func taken(_ nightId: String) { landed[nightId.lowercased()] = nil }

    /// Signing out. The ones on the phone are set aside (`OfflineCopies.clear`).
    func removeAll() {
        generation += 1
        items = []
        landed = [:]
        sending = []
        landedNow = []
        done = []
        backOnline?.cancel()
        backOnline = nil
        backOnlineAt = nil
    }

    /// Off the phone, for good.
    private func forget(_ gone: [Item]) {
        for item in gone {
            done.insert(item.id)
            SavedFriendPhoto.remove(item.id, owner: item.owner)
        }
    }

    /// The night's next one to send, in the order they were added: that is the order the night shows them
    /// in for good. Each is written to the phone on its own, so a later one can be ready first. It waits,
    /// and `add` runs the night again once the one before it is ready. That one always gets there: one
    /// that couldn't be written is sent all the same, and one that can't be sent has a `problem`.
    private func next(on night: String) -> Item? {
        guard !isReading else { return nil }
        return items.first { $0.nightId == night && $0.problem == nil }.flatMap { $0.isKept ? $0 : nil }
    }

    private func run(_ night: String) {
        guard sending.insert(night).inserted else { return }
        let started = generation
        Task {
            // Left mid-way, iOS gives the ones on their way a little longer.
            let hold = BackgroundHold(name: "lore.friendNightPhotos")
            defer { hold.end() }
            while generation == started, let item = next(on: night) {
                await sendOne(item, started: started)
            }
            guard generation == started else { return }
            sending.remove(night)
            guard landedNow.remove(night) != nil else { return }
            NotificationCenter.default.post(name: Self.didLand, object: nil)
            if let copy = RankedCopies.copy(of: night) {
                NotificationCenter.default.post(name: .ownNightClosed, object: copy)
            }
        }
    }

    private func sendOne(_ item: Item, started: Int) async {
        guard item.owner?.lowercased() == currentUser()?.lowercased() else {
            items.removeAll { $0.id == item.id }
            return
        }
        let resumesBefore = resumes
        do {
            guard let jpeg = item.image.uploadJPEG() else { return fail([item.id], .failed, tried: item.id) }
            let link = try await send(jpeg, item.nightId, item.id, item.isRetry)
            // On this phone already, so its place never goes grey while it loads.
            let shown = await item.image.uploadSized.byPreparingForDisplay()
            guard generation == started else { return }
            forget([item])
            guard items.contains(where: { $0.id == item.id }) else { return }
            if let shown { PhotoLoader.keep(shown, for: link) }
            landed[item.nightId, default: []].append(link)
            landedNow.insert(item.nightId)
            items.removeAll { $0.id == item.id }
        } catch {
            guard generation == started else { return }
            let problem = SupabaseAPI.addPhotoProblem(error)
            // Cut off while Lore was away, and it's back: once more.
            if problem == .offline, resumes != resumesBefore {
                for i in items.indices where items[i].id == item.id { items[i].isRetry = true }
                return
            }
            // The rest would go the same way, each after its own wait.
            let ids = problem == .failed ? [item.id] : Set(items(on: item.nightId).filter { $0.problem == nil }.map(\.id))
            fail(ids, problem, tried: item.id)
        }
    }

    private func fail(_ ids: Set<String>, _ problem: NightAddPhotos.Problem, tried: String) {
        let failed = items.filter { ids.contains($0.id) }
        guard !failed.isEmpty else { return }
        for i in items.indices where ids.contains(items[i].id) {
            items[i].problem = problem
            items[i].isRetry = true
        }
        let byItself = failed.contains(where: \.isResumed)
        if !problem.canRetry {
            // Nothing left to wait for: off the phone, and any file that did go up comes down.
            forget(failed)
            let mayBeUp = failed.filter { $0.isRetry || $0.id == tried }
            Task { for item in mayBeUp { await undo(item.nightId, item.id) } }
            if byItself {
                // Said once, wherever you are: the night may have no page to say it on.
                items.removeAll { ids.contains($0.id) }
                NotificationCenter.default.post(name: Self.gaveUp, object: NightAddPhotos.gaveUp(failed.count, problem))
                return
            }
        }
        if !byItself {
            UIAccessibility.post(notification: .announcement, argument: NightAddPhotos.notAdded(failed.count, problem))
        }
    }
}

// MARK: - The ones on this phone

/// Your photos from the night, found on the phone when Lore can read your library, and any you chose
/// yourself. One for a night, wherever it shows (`NightAddFinder`), so what was found or left out stays.
@MainActor
final class NightAddModel: ObservableObject {
    /// From the night, oldest first, by their id on the phone.
    @Published private(set) var found: [String] = []
    /// Picked in the system's photo picker.
    @Published private(set) var chosen: [String] = []
    @Published private(set) var thumbs: [String: UIImage] = [:]
    @Published private(set) var leftOut: Set<String> = []
    @Published private(set) var access: ImportAccess
    /// The phone has been looked through, or couldn't be.
    @Published private(set) var hasLooked = false
    /// Photos of yours are on the night, or on your copy of it. Nil until the server says.
    @Published private(set) var hasMine: Bool?
    /// Reading what was just picked in the picker.
    @Published private(set) var choosing = false
    /// Reading the ones to add.
    @Published private(set) var getting = false
    /// Picked ones that couldn't be read.
    @Published private(set) var missed = 0
    /// How many made it onto the night while the page is open.
    @Published var added = 0
    /// A few of the last ones added, for the page after ranking: they may still be on their way.
    private(set) var lastAdded: [UIImage] = []

    typealias Mine = (_ nightId: String, _ copyId: String?) async throws -> (hasMine: Bool, postedAt: Date?)

    private let library: ImportPhotoReading
    private let images: ImportPhotoImages
    private let visits: () -> [DraftVisit]
    private let uploads: FriendNightPhotos
    private let fetchMine: Mine
    private var chosenImages: [String: UIImage] = [:]
    private var looking: Task<Void, Never>?
    private var asking: Task<Void, Never>?
    private var postedAt: Date?

    init(library: ImportPhotoReading = PhotoLibraryReader(), images: ImportPhotoImages = PhotoLibraryImages(),
         visits: (() -> [DraftVisit])? = nil, uploads: FriendNightPhotos? = nil,
         fetchMine: @escaping Mine = { try await SupabaseAPI.shared.fetchMyPhotosOn(nightId: $0, copyId: $1) }) {
        self.library = library
        self.images = images
        self.visits = visits ?? { DeviceNightDraftSources.shared.visits() }
        self.uploads = uploads ?? .shared
        self.fetchMine = fetchMine
        access = library.access
    }

    /// For adding your side: looks through the phone and asks whether yours are on the night, both at
    /// once and in the background. Never asks for access.
    func start(_ post: FeedPost) {
        guard let nightId = post.nightId else { return }
        let me = SupabaseAPI.shared.userId?.lowercased() ?? ""
        // Yours may have been taken off since.
        if hasMine == true { hasMine = nil }
        if post.photosCoverFirst.nightPhotoAdders.contains(me) || !uploads.items(on: nightId).isEmpty {
            hasMine = true
            return
        }
        guard asking == nil else { return }
        asking = Task {
            let answer = try? await fetchMine(nightId, RankedCopies.copy(of: nightId))
            // Not known (offline): offered. The server has the last word on how many fit.
            hasMine = answer?.hasMine ?? false
            postedAt = answer?.postedAt
            asking = nil
            if hasMine == false, !hasLooked { await look(for: post) }
        }
        // The time it was posted says which evening it was. When it's known already, no need to wait.
        if post.postedAt != nil { Task { await look(for: post) } }
    }

    /// Whether yours are on it already, waiting a moment for the server.
    func knowsMine(within seconds: TimeInterval = 1.5) async -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while hasMine == nil, Date() < until { try? await Task.sleep(for: .milliseconds(30)) }
        return hasMine ?? false
    }

    /// "Find my photos": iOS asks, once ever.
    func ask(for post: FeedPost) async {
        access = await library.requestAccess()
        hasLooked = false
        await look(for: post)
    }

    func look(for post: FeedPost, now: Date = Date()) async {
        if let looking { return await looking.value }
        access = library.access
        guard access.canRead, found.isEmpty else {
            hasLooked = true
            return
        }
        let task = Task { await read(post, now: now) }
        looking = task
        await task.value
        looking = nil
        hasLooked = true
    }

    private func read(_ post: FeedPost, now: Date) async {
        guard let date = post.nightDate else { return }
        let visits = visits()
        let calendar = NightDraftRules.nightCalendar(nightDate: date, visits: visits, calendar: .current)
        guard let window = NightAddPhotos.window(date: date, loggedAt: post.postedAt ?? postedAt,
                                                 stopMinutes: post.stops.map(\.timeMinutes), calendar: calendar) else { return }
        let photos = await library.photos(from: window.start, to: window.end)
        var spots: [ImportSpot?] = post.stops.map { stop in
            let spot = PrivatePlace.coordinates(subtype: stop.subtype, latitude: stop.latitude, longitude: stop.longitude)
            guard let latitude = spot.latitude, let longitude = spot.longitude else { return nil }
            return ImportSpot(latitude: latitude, longitude: longitude)
        }
        // Your own night that date may have stops the friend didn't log: photos from those stay.
        for stop in OverlapUI.ownStops(on: post.nightDate, in: MyNightsSnapshot.shared.db,
                                       friendStops: OverlapUI.joinStops(post.stops)) {
            let spot = PrivatePlace.coordinates(subtype: stop.subtype, latitude: stop.latitude, longitude: stop.longitude)
            if let latitude = spot.latitude, let longitude = spot.longitude {
                spots.append(ImportSpot(latitude: latitude, longitude: longitude))
            } else {
                spots.append(nil)
            }
        }
        found = NightAddPhotos.fromNight(photos, window: window, stops: spots,
                                         homes: NightDraftRules.sleepPlaces(in: visits, now: now, calendar: calendar))
    }

    /// The night's page offers them only from the whole library: with some photos picked, what's missing
    /// would look like none.
    var offersOnPage: Bool { access == .allowed && !found.isEmpty }

    /// The ones offered: all of them, or as many as fit, spread across the night, then the chosen ones.
    func offered(room: Int) -> [String] {
        NightDraftRules.pickPhotos(found, max: max(0, room - chosen.count)) + chosen.prefix(room)
    }

    func picked(room: Int) -> [String] { offered(room: room).filter { !leftOut.contains($0) } }

    func toggle(_ id: String) {
        if leftOut.remove(id) == nil { leftOut.insert(id) }
    }

    func loadThumb(_ id: String) async {
        guard thumbs[id] == nil, let image = await images.tile(id) else { return }
        thumbs[id] = image
    }

    /// Adds the picked ones to the night. Nothing left the phone before this.
    func add(to nightId: String, room: Int) async {
        let ids = picked(room: room)
        guard !getting, !ids.isEmpty else { return }
        lastAdded = []
        await add(ids.count, to: nightId) { [images, chosenImages] i in
            if let image = chosenImages[ids[i]] { return image }
            guard let full = await images.image(ids[i]) else { return nil }
            return await UploadJPEGs.screenCopyInBackground(of: full)
        }
        found = []
        chosen = []
        chosenImages = [:]
        thumbs = [:]
        hasMine = true
    }

    /// The same for what was picked in the system's photo picker on the night's page.
    func add(_ items: [PhotosPickerItem], to nightId: String) async {
        await add(items.count, to: nightId) { await PickedPhoto.load(items[$0]) }
    }

    /// Picked in the picker while adding your side: they join the others, picked, and nothing is sent yet.
    func choose(_ items: [PhotosPickerItem]) async {
        guard !choosing else { return }
        choosing = true
        missed = 0
        for item in items {
            // One Lore had found already.
            if let id = item.itemIdentifier, found.contains(id) {
                leftOut.remove(id)
            } else if let image = await PickedPhoto.load(item) {
                choose(image)
            } else {
                missed += 1
            }
        }
        choosing = false
    }

    func choose(_ image: UIImage) {
        let id = "chosen-" + UUID().uuidString
        chosenImages[id] = image
        thumbs[id] = image
        chosen.append(id)
    }

    /// Internal, not private, so tests can add what a picker would (a `PhotosPickerItem` can't be made).
    func add(_ count: Int, to nightId: String, read: (Int) async -> UIImage?) async {
        guard !getting, count > 0 else { return }
        getting = true
        // Left while they're read: each is only safe once `uploads` has it.
        let hold = BackgroundHold(name: "lore.friendNightPhotos.read")
        defer { hold.end() }
        missed = 0
        var some = false
        let me = SupabaseAPI.shared.userId
        for i in 0..<count {
            let image = await read(i)
            // Signed out meanwhile.
            guard SupabaseAPI.shared.userId == me else { break }
            guard let image else { missed += 1; continue }
            if lastAdded.count < NightDraftRules.maxPhotosPerStop { lastAdded.append(image) }
            uploads.add(image, to: nightId)
            some = true
        }
        // Whichever way they were picked: the ones found on the phone aren't offered again on top.
        if some { hasMine = true }
        getting = false
    }
}

/// Each night's one model, so the search that began as "Noah added you" came up is done by the time
/// "Add your side" is tapped. The last few nights only.
@MainActor
final class NightAddFinder {
    static let shared = NightAddFinder()
    private var models: [(nightId: String, model: NightAddModel)] = []
    /// The photos step was just answered for this night on another screen, which goes on to ranking.
    private var answered: String?

    func model(_ nightId: String) -> NightAddModel {
        let night = nightId.lowercased()
        if let known = known(night) { return known }
        let model = NightAddModel()
        models = models.suffix(3) + [(night, model)]
        return model
    }

    /// What's known already, without looking.
    func known(_ nightId: String?) -> NightAddModel? {
        models.first { $0.nightId == nightId?.lowercased() }?.model
    }

    func start(_ post: FeedPost) -> NightAddModel {
        let model = model(post.nightId ?? post.id)
        model.start(post)
        return model
    }

    func answer(_ nightId: String?) { answered = nightId?.lowercased() }

    /// Whether ranking this night begins with your photos.
    /// Never with one button (`LaunchFlags.inviteIsTheNight`): they're added from the night's page.
    func asks(_ nightId: String, _ model: NightAddModel, oneButton: Bool = LaunchFlags.inviteIsTheNight) async -> Bool {
        guard !oneButton else { return false }
        if answered == nightId.lowercased() {
            answered = nil
            return false
        }
        return !(await model.knowsMine())
    }

    /// Signing out.
    func removeAll() {
        models = []
        answered = nil
    }
}

// MARK: - On the page

/// The way to add yours, and what became of them: under the night's photos, or under the takes just
/// after you gave yours. Only ever in one of the two.
struct NightAddYours: View {
    let nightId: String
    /// How many more fit.
    let room: Int
    let underTakes: Bool
    /// "You have 6 photos from this night": only while none on the night are yours.
    let offers: Bool
    /// "Add your photos", when nothing else here says so.
    let showsRow: Bool
    @ObservedObject var model: NightAddModel
    @ObservedObject var uploads: FriendNightPhotos
    let onPick: () -> Void

    var body: some View {
        let mine = uploads.items(on: nightId)
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            if mine.contains(where: { $0.problem != nil }) {
                PhotosNotAdded(nightId: nightId, uploads: uploads)
            } else if model.getting {
                status(NightAddPhotos.getting, busy: true)
            } else if underTakes, !mine.isEmpty {
                status(NightAddPhotos.adding(mine.count), busy: true)
            } else if offers, mine.isEmpty, room > 0, model.offersOnPage {
                offer
            } else if underTakes, model.added > 0 {
                status(NightAddPhotos.added(model.added), busy: false)
            } else if showsRow, mine.isEmpty, room > 0 {
                row
            }
            if model.missed > 0 {
                Text(PickedPhotoCopy.missed(model.missed))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var row: some View {
        Button(action: onPick) {
            HStack(spacing: Theme.spaceMD) {
                Image(systemName: "plus")
                Text(NightAddPhotos.addRow).fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(Theme.body).foregroundColor(Theme.text)
            .padding(.horizontal, Theme.spaceLG).padding(.vertical, Theme.spaceMD)
            .frame(minHeight: 56)
            .faceliftCard(radius: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(NightAddPhotos.addRow)
        .accessibilityIdentifier("night.addPhotos")
    }

    private var offer: some View {
        let ids = model.offered(room: room), picked = model.picked(room: room)
        return VStack(alignment: .leading, spacing: Theme.spaceMD) {
            Text(NightAddPhotos.found(model.found.count, room: room))
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Theme.spaceSM) {
                    ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                        NightAddThumb(id: id, number: i + 1, count: ids.count, model: model).frame(width: 66, height: 80)
                    }
                }
            }
            .frame(height: 80)
            Text(NightAddPhotos.note)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: NightAddPhotos.add(picked.count, of: ids.count), disabled: picked.isEmpty) {
                FaceliftHaptics.answer()
                Task { await model.add(to: nightId, room: room) }
            }
        }
        .padding(Theme.spaceLG)
        .faceliftCard(radius: 24)
    }

    private func status(_ text: String, busy: Bool) -> some View {
        HStack(spacing: Theme.spaceSM) {
            if busy { LineLoader().accessibilityHidden(true) }
            Text(text).font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: Theme.minTarget)
        .accessibilityElement(children: .combine)
    }
}

/// Yours that couldn't be added: why, and what to do.
struct PhotosNotAdded: View {
    let nightId: String
    @ObservedObject var uploads: FriendNightPhotos

    var body: some View {
        let failed = uploads.items(on: nightId).filter { $0.problem != nil }
        if let problem = failed.first?.problem {
            VStack(alignment: .leading, spacing: 0) {
                Text(NightAddPhotos.notAdded(failed.count, problem))
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                WrapHStack(spacing: Theme.spaceLG) {
                    if problem.canRetry { TextLinkButton(title: NightAddPhotos.retry) { uploads.retry(nightId) } }
                    TextLinkButton(title: NightAddPhotos.drop) { uploads.drop(nightId) }
                }
            }
        }
    }
}

/// One of your photos, picked until a tap leaves it out. It fills the frame it's given.
struct NightAddThumb: View {
    let id: String
    let number: Int
    let count: Int
    @ObservedObject var model: NightAddModel

    var body: some View {
        let on = !model.leftOut.contains(id)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button {
            FaceliftHaptics.selection()
            model.toggle(id)
        } label: {
            Theme.border
                .overlay { if let image = model.thumbs[id] { Image(uiImage: image).resizable().scaledToFill() } }
                .opacity(on ? 1 : 0.35)
                .clipShape(shape)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white, .black.opacity(0.55))
                        .padding(5)
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .task { await model.loadThumb(id) }
        .accessibilityLabel("Photo \(number) of \(count)")
        .accessibilityHint(on ? "Leaves it out" : "Puts it back")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The system's photo picker, which needs no permission: what's picked goes on the night.
struct NightAddPicker: ViewModifier {
    @Binding var isPresented: Bool
    let nightId: String?
    let room: Int
    let model: NightAddModel
    @State private var picked: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $isPresented, selection: $picked, maxSelectionCount: max(1, room), matching: .images)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty, let nightId else { return }
                picked = []
                Task { await model.add(items, to: nightId) }
            }
    }
}
