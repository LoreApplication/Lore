import Foundation
import EventKit
import Photos
import UIKit
import LoreCore

// "Add past nights": reads the calendar and photo library on the phone, and steps through the
// nights they suggest. The clustering and matching are in LoreCore (NightImport.swift).
// Plan and privacy rules: docs/onboarding-imports-plan.md.

// MARK: - Sources

/// Whether Lore may read a source.
enum ImportAccess: Equatable {
    case notAsked, allowed, denied
    /// Photos only: "Select Photos". Lore sees just the photos picked, so it finds less.
    case limited

    var canRead: Bool { self == .allowed || self == .limited }
}

/// The calendar, or a test's fake.
protocol ImportEventReading {
    var access: ImportAccess { get }
    func requestAccess() async -> ImportAccess
    func events(from start: Date, to end: Date) async -> [ImportEvent]
}

/// The photo library, or a test's fake.
protocol ImportPhotoReading {
    var access: ImportAccess { get }
    func requestAccess() async -> ImportAccess
    func photos(from start: Date, to end: Date) async -> [ImportPhoto]
}

struct CalendarEventReader: ImportEventReading {
    var access: ImportAccess { Self.access(EKEventStore.authorizationStatus(for: .event)) }

    static func access(_ status: EKAuthorizationStatus) -> ImportAccess {
        switch status {
        case .fullAccess: return .allowed
        // "Add only" can't read events. Asking again offers the upgrade.
        case .notDetermined, .writeOnly: return .notAsked
        default: return .denied
        }
    }

    func requestAccess() async -> ImportAccess {
        let store = EKEventStore()
        do {
            _ = try await store.requestFullAccessToEvents()
        } catch {
            ErrorReporter.shared.report(error, source: "NightImport.calendarAccess")
        }
        return access
    }

    func events(from start: Date, to end: Date) async -> [ImportEvent] {
        await Task.detached(priority: .userInitiated) { Self.readEvents(from: start, to: end) }.value
    }

    /// The most of an event's notes kept: a booking's place is near the top, and the rest is
    /// boilerplate.
    static let maxNotes = 600

    /// The events between `start` and `end`, read on the phone. Empty without full calendar access
    /// (it never asks). Synchronous: a night's window is a quick read.
    /// Only an event with a place in its location can become a stop (`venueHint`,
    /// `NightDraftRules.nightEvents`). One that names its place only in its title or notes
    /// ("Resy: Dante", a Partiful invite) is kept as a plan Deepvision can line up with a stop the
    /// phone was at (`CalendarVenueMatch`). Titles and notes stay on the phone.
    static func readEvents(from start: Date, to end: Date) -> [ImportEvent] {
        guard access(EKEventStore.authorizationStatus(for: .event)) == .allowed else { return [] }
        do {
            let store = EKEventStore()
            // Birthdays, holidays and team schedules aren't places you went.
            let calendars = store.calendars(for: .event).filter { $0.type != .birthday && $0.type != .subscription }
            guard !calendars.isEmpty else { return [] }
            return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars))
                .filter(Self.went)
                .compactMap { e in
                    let location = e.location ?? ""
                    let title = e.title ?? ""
                    let notes = e.notes.map { String($0.prefix(Self.maxNotes)) }
                    // Nothing that could name a place: not a plan.
                    guard !location.isEmpty || !title.isEmpty else { return nil }
                    let spot = e.structuredLocation?.geoLocation?.coordinate
                    // A repeating event shares one identifier, so its start keeps each one apart.
                    return ImportEvent(id: "\(e.eventIdentifier ?? "event")-\(Int(e.startDate.timeIntervalSince1970))",
                                       title: title, startsAt: e.startDate, endsAt: e.endDate,
                                       isAllDay: e.isAllDay, location: location,
                                       latitude: spot?.latitude, longitude: spot?.longitude, notes: notes)
                }
        }
    }

    /// Not cancelled, and not an invitation the person declined.
    private static func went(_ e: EKEvent) -> Bool {
        guard e.status != .canceled else { return false }
        return e.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined
    }
}

struct PhotoLibraryReader: ImportPhotoReading {
    var access: ImportAccess { Self.access(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    static func access(_ status: PHAuthorizationStatus) -> ImportAccess {
        switch status {
        case .authorized: return .allowed
        case .limited: return .limited
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    func requestAccess() async -> ImportAccess {
        Self.access(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
    }

    /// Only when and where each photo and video clip was taken. A clip from the dance floor says
    /// where you were as well as a photo does, and some stops have nothing else. The card shows a
    /// night's photos later (a clip as its still frame), from `PhotoLibraryImages`. With limited
    /// access this reads the photos and clips the person chose, like any other fetch.
    func photos(from start: Date, to end: Date) async -> [ImportPhoto] {
        await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.predicate = Self.mediaPredicate(from: start, to: end)
            var found: [ImportPhoto] = []
            PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
                guard asset.mediaType == .image || asset.mediaType == .video,
                      !asset.mediaSubtypes.contains(.photoScreenshot),
                      let taken = asset.creationDate else { return }
                // One with no location makes no stop, but it's still one of the night's photos: it goes
                // to the stop at its time (`LooseNightPhotos`). Not a picture saved from somewhere.
                guard let spot = asset.location else {
                    if asset.mediaType == .image,
                       LooseNightPhotos.looksSaved(pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight) { return }
                    found.append(ImportPhoto(id: asset.localIdentifier, takenAt: taken, latitude: 0, longitude: 0,
                                             isVideo: asset.mediaType == .video))
                    return
                }
                // How high up, too: it can tell a rooftop bar from the one below it. And how fast
                // the phone was going: a photo from a cab isn't a stop.
                found.append(ImportPhoto(id: asset.localIdentifier, takenAt: taken,
                                         latitude: spot.coordinate.latitude, longitude: spot.coordinate.longitude,
                                         accuracy: spot.horizontalAccuracy,
                                         altitude: PhotoAltitude(meters: spot.altitude, accuracy: spot.verticalAccuracy),
                                         speed: spot.speed >= 0 ? spot.speed : nil,
                                         isVideo: asset.mediaType == .video))
            }
            return found
        }.value
    }

    /// Photos and video clips taken from `start` to `end`.
    static func mediaPredicate(from start: Date, to end: Date) -> NSPredicate {
        NSPredicate(format: "creationDate >= %@ AND creationDate <= %@ AND (mediaType == %d OR mediaType == %d)",
                    start as NSDate, end as NSDate, PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
    }
}

/// The photos on a suggested night's card, read from the phone's library by local identifier.
/// They're shown on the phone only: never uploaded, and not saved with a kept night.
protocol ImportPhotoImages {
    /// A small square picture for a map pin.
    func thumbnail(_ id: String) async -> UIImage?
    /// A square picture for a tile in a grid.
    func tile(_ id: String) async -> UIImage?
    /// A screen-sized picture for the pager.
    func image(_ id: String) async -> UIImage?
}

extension ImportPhotoImages {
    func tile(_ id: String) async -> UIImage? { await thumbnail(id) }
}

struct PhotoLibraryImages: ImportPhotoImages {
    func tile(_ id: String) async -> UIImage? {
        await image(id, size: CGSize(width: 400, height: 400), mode: .aspectFill)
    }

    func thumbnail(_ id: String) async -> UIImage? {
        await image(id, size: CGSize(width: 180, height: 180), mode: .aspectFill)
    }

    func image(_ id: String) async -> UIImage? {
        await image(id, size: CGSize(width: 1600, height: 1600), mode: .aspectFit)
    }

    private func image(_ id: String, size: CGSize, mode: PHImageContentMode) async -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        // One answer, not a blurry one first. A photo kept only in iCloud comes down to the phone.
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        return await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            let once = ResumeOnce()
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: mode,
                                                  options: options) { image, _ in
                guard once.claim() else { return }
                cont.resume(returning: image)
            }
        }
    }
}

// MARK: - Skipped nights

/// The nights skipped, per account on this phone. Dates only; nothing else from a scan is kept.
struct SkippedNightStore {
    var defaults: UserDefaults = .standard
    var userId: () -> String? = { SupabaseAPI.shared.userId }

    private var key: String { "lore.import.skipped.\(userId() ?? "")" }

    var dates: Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }
    func add(_ date: String) { defaults.set(dates.union([date]).sorted(), forKey: key) }
    func remove(_ date: String) { defaults.set(dates.subtracting([date]).sorted(), forKey: key) }
    func clear() { defaults.removeObject(forKey: key) }
}

/// The places picked over Lore's guess (`PlaceCorrection`), per account on this phone, for both
/// photo flows: "Add past nights" and the morning draft. Each is where the stop was (rounded to
/// about 11 m) and the place picked. Never uploaded; someone's place is never kept.
struct PlaceCorrectionStore {
    var defaults: UserDefaults = .standard
    var userId: () -> String? = { SupabaseAPI.shared.userId }

    private var key: String { "lore.placeGuess.corrections.\(userId() ?? "")" }

    var all: [PlaceCorrection] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([PlaceCorrection].self, from: data)) ?? []
    }

    /// The stop at `latitude`, `longitude` was `place`.
    func remember(_ place: KnownPlace, atLatitude latitude: Double, longitude: Double, now: Date = Date()) {
        save(PlaceHistory.remembering(place, atLatitude: latitude, longitude: longitude, in: all, now: now))
    }

    /// The stop at `latitude`, `longitude` turned out to be someone's place, not `place`.
    func forget(_ place: KnownPlace, atLatitude latitude: Double, longitude: Double) {
        let before = all
        let next = PlaceHistory.forgetting(place, atLatitude: latitude, longitude: longitude, in: before)
        if next != before { save(next) }
    }

    private func save(_ next: [PlaceCorrection]) {
        guard let data = try? JSONEncoder().encode(next) else { return }
        defaults.set(data, forKey: key)
    }

    func clear() { defaults.removeObject(forKey: key) }
}

/// Brings "Add past nights" back after a trip to iOS Settings. iOS closes an app when its
/// calendar or photo access changes there, so the next launch would land on the feed.
/// Per account, and only for a short while.
struct ImportResumeStore {
    static let window: TimeInterval = 30 * 60
    var defaults: UserDefaults = .standard
    var userId: () -> String? = { SupabaseAPI.shared.userId }

    private var key: String { "lore.import.resume.\(userId() ?? "")" }

    /// The Settings button was tapped.
    func leftForSettings(now: Date = Date()) { defaults.set(now, forKey: key) }
    /// Back without being closed, or the screen was closed: nothing to bring back.
    func clear() { defaults.removeObject(forKey: key) }
    /// Whether to reopen the screen. Answers yes once.
    func take(now: Date = Date()) -> Bool {
        guard let left = defaults.object(forKey: key) as? Date else { return false }
        clear()
        return (0...Self.window).contains(now.timeIntervalSince(left))
    }
}

// MARK: - The review

/// A suggested night with its places, as shown on the card. The person can change or remove
/// stops and name it before keeping it.
struct ImportCard: Equatable, Identifiable {
    let date: String
    var stops: [MatchedStop]
    /// Starts as the calendar event's name, when there is one. Empty: the night gets the usual name.
    var title: String
    /// Takes picked for single stops, by stop id. A stop that isn't here copies the night's.
    private(set) var takes: [String: Bucket] = [:]
    /// Photos the person unchecked. Every photo starts checked, to be added to its stop when the
    /// night is kept.
    private(set) var unchecked: Set<String> = []
    /// "Only me": the night is saved private from the start.
    var onlyMe = false
    /// "Anywhere in between?" rows closed with their x, by the middle of each gap.
    private(set) var gapsPutAway: [Date] = []
    var id: String { date }

    /// `clipIds`: which of the night's photos are video clips. A clip says where you were, and the
    /// card shows its still frame, but it starts unchecked: a frame of a video isn't a photo
    /// anyone chose to take, so it's only added if the person checks it.
    init(date: String, stops: [MatchedStop], clipIds: Set<String> = []) {
        self.date = date
        self.stops = stops
        title = suggestedNightName(stops) ?? ""
        unchecked = clipIds.intersection(stops.flatMap(\.photoIds))
    }

    /// The name is still the calendar's, so the card says who will see it.
    var namedFromCalendar: Bool { !title.isEmpty && title == suggestedNightName(stops) }

    /// Removes a stop. A name that came with it goes too, unless the person has changed it.
    mutating func removeStop(_ id: String) {
        let fromCalendar = namedFromCalendar
        stops.removeAll { $0.id == id }
        takes[id] = nil
        if fromCalendar { title = suggestedNightName(stops) ?? "" }
    }

    /// Gives one stop its own take, for the one bad bar on a great night. Nil goes back to the
    /// night's. It stays when the place is changed: that corrects Lore's guess, not the take.
    mutating func setTake(_ id: String, _ take: Bucket?) {
        guard stops.contains(where: { $0.id == id }) else { return }
        takes[id] = take
    }

    // MARK: Times and places

    /// Moves a stop to another time (`MatchedStop.setClock`); the stops stay in the night's order.
    mutating func setTime(_ id: String, _ minutes: Int) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[i].setClock(minutes, nightDate: date)
        stops = inNightOrder(stops)
    }

    /// When the person left the night's last stop. Nil takes it off.
    mutating func setLeft(_ id: String, _ minutes: Int?) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[i].setLeft(minutes)
    }

    /// The id an added place's stop gets.
    static func addedId(_ place: StopDraft) -> String { "added-\(place.tmpId)" }

    /// A place with no photo, from "Add a place", at its time in the night.
    mutating func add(_ place: StopDraft) {
        let name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        // No spot on the map (someone's place, or a name search couldn't place) is 0,0, as a missing one
        // comes in: it has no pin, and none is saved.
        let found = ImportPlace(name: name, category: place.category, subtype: place.subtype, area: place.area,
                                latitude: place.latitude ?? 0, longitude: place.longitude ?? 0)
        stops.append(MatchedStop.added(id: Self.addedId(place), place: found, minutes: place.timeMinutes,
                                       nightDate: date, beside: stops))
        stops = inNightOrder(stops)
    }

    /// Where the card asks "Anywhere in between?".
    var gaps: [NightGap] { nightGaps(stops, putAway: gapsPutAway) }

    mutating func putAway(_ gap: NightGap) { gapsPutAway.append(gap.middle) }

    /// The night as "Add a place" sees it. A stop from the morning after is left out: a place is
    /// added to the night, before it.
    var placesSoFar: [StopDraft] {
        stops.filter { !$0.isNextDay }.map { StopDraft($0, tmpId: $0.id) }
    }

    var photoCount: Int { stops.reduce(0) { $0 + $1.photoCount } }

    // MARK: Photos to add

    /// Checks or unchecks one of the night's photos.
    mutating func togglePhoto(_ id: String) {
        guard stops.contains(where: { $0.photoIds.contains(id) }) else { return }
        if unchecked.contains(id) { unchecked.remove(id) } else { unchecked.insert(id) }
    }

    func isChecked(_ id: String) -> Bool { !unchecked.contains(id) }

    /// Whether the photo goes up with the night: checked, and one of the few its stop has room for.
    func isAdded(_ id: String) -> Bool {
        stops.first { $0.photoIds.contains(id) }.map { addedPhotoIds($0).contains(id) } ?? false
    }

    /// A tap on one of the night's photos: leaves it out, or puts it back. On a stop with more photos
    /// than it takes, the ones shown as in are the ones that go, so from the first tap on they're the
    /// only ones checked. False when there's no room for another.
    @discardableResult
    mutating func tapPhoto(_ id: String) -> Bool {
        guard let stop = stops.first(where: { $0.photoIds.contains(id) }) else { return false }
        let added = addedPhotoIds(stop)
        if added.contains(id) {
            unchecked.formUnion(stop.photoIds.filter { !added.contains($0) })
            unchecked.insert(id)
            return true
        }
        guard added.count < NightDraftRules.maxPhotosPerStop else { return false }
        unchecked.remove(id)
        return true
    }

    /// A stop has more photos than go up with it.
    var hasSpareRoomLimit: Bool { stops.contains { $0.photoIds.count > NightDraftRules.maxPhotosPerStop } }

    /// The stop's photos that go up with the night: the checked ones, up to the stop photo cap
    /// (`NightDraftRules.maxPhotosPerStop`), spread across the stay.
    func addedPhotoIds(_ stop: MatchedStop) -> [String] {
        NightDraftRules.pickPhotos(stop.photoIds.filter(isChecked))
    }

    /// Every photo that goes up with the night, stop by stop.
    var allAddedPhotoIds: [String] { stops.flatMap { addedPhotoIds($0) } }

    /// Checked photos over a stop's cap, which stay in the library.
    func photosLeftInLibrary(_ stop: MatchedStop) -> Int {
        stop.photoIds.filter(isChecked).count - addedPhotoIds(stop).count
    }

    /// How many photos keeping the night adds, so the card never promises more than go up.
    var addedPhotoCount: Int { stops.reduce(0) { $0 + addedPhotoIds($1).count } }

    /// "9 photos will be added"
    var addedPhotosLine: String {
        switch addedPhotoCount {
        case 0: return "No photos will be added"
        case 1: return "1 photo will be added"
        case let n: return "\(n) photos will be added"
        }
    }

    /// Reads the photos to add from the phone, for the stops they belong to. Only after Keep:
    /// nothing is read at full size, or sent anywhere, before. Shrunk as any logged night's are.
    ///
    /// `within`: seconds they may take in all. One only in iCloud can take minutes on a bad
    /// connection, and the night waited for it. Those left count as missed (`missedPhotoCount`).
    @MainActor
    func loadAddedPhotos(from images: ImportPhotoImages,
                         within seconds: TimeInterval = ImportCard.photoLoadLimit) async -> [String: [UIImage]] {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        var out: [String: [UIImage]] = [:]
        for stop in stops {
            var found: [UIImage] = []
            for id in addedPhotoIds(stop) {
                let left = end - ProcessInfo.processInfo.systemUptime
                guard left > 0 else { break }
                let answer = PhotoAnswer()
                let read = Task { @MainActor in answer.image = await images.image(id) }
                guard await awaitTask(read, within: left), let image = answer.image else { continue }
                found.append(await UploadJPEGs.screenCopyInBackground(of: image))
            }
            if !found.isEmpty { out[stop.id] = found }
        }
        return out
    }

    static let photoLoadLimit: TimeInterval = 60
    @MainActor private final class PhotoAnswer { var image: UIImage? }

    /// How many of the photos to add `loadAddedPhotos` couldn't read (in iCloud only, with no
    /// signal).
    func missedPhotoCount(in loaded: [String: [UIImage]]) -> Int {
        max(0, addedPhotoCount - loaded.values.reduce(0) { $0 + $1.count })
    }

    var eventTitles: [String] {
        stops.compactMap(\.eventTitle).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Why this night is suggested: "Sarah's birthday · 6 photos".
    var reason: String {
        (eventTitles + (photoCount > 0 ? [photoCountLabel(photoCount)] : [])).joined(separator: " · ")
    }
}

/// What the person changed on a suggested night's card, kept on this phone until the night is kept or
/// put away, so closing the screen part way loses nothing.
struct ImportCardEdits: Codable, Equatable {
    struct Place: Codable, Equatable {
        var name: String
        var category: LoreCore.Category
        var subtype: String?
        var area: String?
        /// Nil for someone's place: where a home is isn't written down.
        var latitude: Double?
        var longitude: Double?

        init(_ place: ImportPlace) {
            name = place.name
            category = place.category
            subtype = place.subtype
            area = place.area
            let spot = PrivatePlace.coordinates(subtype: place.subtype, latitude: place.latitude,
                                                longitude: place.longitude)
            latitude = spot.latitude
            longitude = spot.longitude
        }

        /// `spot`: where the stop was, for a place that kept none of its own.
        func importPlace(at spot: ImportSpot? = nil) -> ImportPlace {
            ImportPlace(name: name, category: category, subtype: subtype, area: area,
                        latitude: latitude ?? spot?.latitude ?? 0, longitude: longitude ?? spot?.longitude ?? 0)
        }
    }

    struct Stop: Codable, Equatable {
        var id: String
        /// The place picked. Nil: as Lore guessed it.
        var place: Place?
        /// The time it was moved to. Nil: as it was.
        var arrivedAt: Date?
        var isNextDay = false
        /// The clock an added place is on.
        var timeZone: TimeZone?
        /// When they left, as the person set it, and whether they took it off. Both nil: as it was.
        var leftAt: Date?
        var leftOff: Bool?
    }

    /// Nil: as it was suggested.
    var title: String?
    var removed: [String] = []
    var changed: [Stop] = []
    var added: [Stop] = []
    var takes: [String: Bucket] = [:]
    /// Photos checked or unchecked, by the person.
    var toggledPhotos: Set<String> = []
    var onlyMe = false
    /// `ImportCard.gapsPutAway`. Nil: none, and in edits kept by a version without it.
    var gapsPutAway: [Date]?

    var isEmpty: Bool { self == ImportCardEdits() }
}

extension ImportCard {
    /// What's different from the night as it was suggested.
    func edits(since original: ImportCard) -> ImportCardEdits {
        var out = ImportCardEdits()
        let before = Dictionary(original.stops.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Set(stops.map(\.id))
        out.removed = original.stops.map(\.id).filter { !now.contains($0) }
        // Taking a stop off can take the calendar's name with it (`removeStop`), so then the name is
        // kept even when it's the one that was suggested.
        if title != original.title || !out.removed.isEmpty { out.title = title }
        for stop in stops {
            guard let old = before[stop.id] else {
                out.added.append(ImportCardEdits.Stop(id: stop.id, place: ImportCardEdits.Place(stop.place),
                                                      arrivedAt: stop.arrivedAt, isNextDay: stop.isNextDay,
                                                      timeZone: stop.timeZone, leftAt: stop.leftAt))
                continue
            }
            let picked = stop.pickedByHand && !old.pickedByHand
            let moved = stop.arrivedAt != old.arrivedAt
            let left = stop.leftAt != old.leftAt
            guard picked || moved || left else { continue }
            out.changed.append(ImportCardEdits.Stop(id: stop.id, place: picked ? ImportCardEdits.Place(stop.place) : nil,
                                                    arrivedAt: moved ? stop.arrivedAt : nil, isNextDay: stop.isNextDay,
                                                    leftAt: left ? stop.leftAt : nil,
                                                    leftOff: left && stop.leftAt == nil ? true : nil))
        }
        out.takes = takes
        out.toggledPhotos = unchecked.symmetricDifference(original.unchecked)
        out.onlyMe = onlyMe
        out.gapsPutAway = gapsPutAway.isEmpty ? nil : gapsPutAway
        return out
    }

    /// Puts the person's changes back on the night as it's suggested now. A change to a stop that
    /// isn't there any more (its photos were deleted) is left out.
    mutating func apply(_ edits: ImportCardEdits) {
        for id in edits.removed { removeStop(id) }
        for change in edits.changed {
            guard let i = stops.firstIndex(where: { $0.id == change.id }) else { continue }
            if let place = change.place {
                let was = ImportSpot(latitude: stops[i].place.latitude, longitude: stops[i].place.longitude)
                stops[i].choose(place.importPlace(at: stops[i].photoSpot ?? was))
            }
            if let moved = change.arrivedAt {
                stops[i].arrivedAt = moved
                stops[i].isNextDay = change.isNextDay
            }
            if change.leftAt != nil || change.leftOff == true { stops[i].leftAt = change.leftAt }
        }
        for new in edits.added {
            guard let place = new.place, let arrived = new.arrivedAt else { continue }
            var stop = MatchedStop(id: new.id, place: place.importPlace(), alternatives: [], arrivedAt: arrived,
                                   photoCount: 0, eventTitle: nil, timeZone: new.timeZone, isNextDay: new.isNextDay)
            stop.choose(stop.place)
            stop.leftAt = new.leftAt
            stops.append(stop)
        }
        stops = inNightOrder(stops)
        for (id, take) in edits.takes { setTake(id, take) }
        for id in edits.toggledPhotos { togglePhoto(id) }
        if let title = edits.title { self.title = title }
        onlyMe = edits.onlyMe
        gapsPutAway = edits.gapsPutAway ?? []
    }
}

/// The changes on nights not kept yet, by date, per account on this phone.
struct ImportEditStore {
    var defaults: UserDefaults = .standard
    var userId: () -> String? = { SupabaseAPI.shared.userId }

    private var key: String { "lore.import.edits.\(userId() ?? "")" }

    var all: [String: ImportCardEdits] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: ImportCardEdits].self, from: data)) ?? [:]
    }

    /// Nil, or nothing changed: the night has none.
    func save(_ edits: ImportCardEdits?, for date: String) {
        var next = all
        let kept = edits.flatMap { $0.isEmpty ? nil : $0 }
        guard next[date] != kept else { return }
        next[date] = kept
        guard !next.isEmpty else { return defaults.removeObject(forKey: key) }
        guard let data = try? JSONEncoder().encode(next) else { return }
        defaults.set(data, forKey: key)
    }
}

@MainActor
final class NightImportModel: ObservableObject {
    enum Phase: Equatable {
        /// What Lore will read, and the buttons that ask for it.
        case sources
        /// Reading the calendar and photos, or looking up the next night's places.
        case working
        case card(ImportCard)
        /// Places couldn't be looked up. The night is still first in line.
        case lookupFailed
        case done

        /// Changes when a different screen or night shows, not when a card is edited.
        var screenId: String {
            switch self {
            case .sources: return "sources"
            case .working: return "working"
            case .card(let card): return "card-\(card.date)"
            case .lookupFailed: return "lookupFailed"
            case .done: return "done"
            }
        }
    }

    @Published private(set) var phase: Phase = .sources
    @Published private(set) var calendarAccess: ImportAccess
    @Published private(set) var photoAccess: ImportAccess
    /// Nights kept and ranked since this screen opened.
    @Published private(set) var keptCount = 0
    /// At least one night has been on a card, so the last screen comes after one.
    @Published private(set) var showedCard = false

    /// Nights not shown yet, newest first. The one on the card is first.
    private var queue: [SuggestedNight] = []
    /// Older nights, handed to the queue a few months at a time.
    private var lookback = NightLookback([], now: Date())
    /// Nights shown in this pass, which decides whether to look further back by itself.
    private var turnedUp = 0
    private let calendar: ImportEventReading
    private let photos: ImportPhotoReading
    private let places: ImportPlaceSearching
    private let skipped: SkippedNightStore
    /// The changes on the card, kept beside the skipped nights until the night is kept or put away.
    private let edits: ImportEditStore
    /// The night on the card as it was suggested.
    private var original: ImportCard?
    /// The last "Not a night out", which Undo brings back. Until the next night is answered.
    private struct Skipped {
        let night: SuggestedNight
        let edits: ImportCardEdits?
    }
    @Published private var lastSkipped: Skipped?
    /// The night Undo would bring back. Nil while the next one is still being looked up.
    var undoableSkip: String? { phase == .working ? nil : lastSkipped?.night.date }
    private let now: () -> Date
    /// The phone's, for events that don't say where they were.
    private let timeZone: TimeZone
    /// Nights already logged. Read each time, so a library that loads late still counts.
    var loggedDates: () -> Set<String> = { [] }
    /// The places on your logged nights (`PlaceHistory.loggedPlaces`), which a guess prefers.
    var loggedPlaces: () async -> [KnownPlace] = { [] }
    /// Where a stop's place changed by hand is remembered, so the next guess near there gets it
    /// right. Nil: nothing is remembered (tests that don't ask).
    var corrections: PlaceCorrectionStore?
    /// Reads the signs in a stop's photos, for the guess, and reads them once more, closer, when
    /// the guess is still unsure (`DeepvisionCloserRead`). Nil: the photos aren't opened (tests
    /// that don't ask).
    var photoText: PhotoTextReading?
    /// Asks Lore's server what the crowd and your friends logged around a night's stops
    /// (`deepvision_signals`). Nil: not asked, and nothing about the night leaves the phone
    /// before it's kept. Only set behind `LaunchFlags.deepvisionCrowd`, which is on.
    var crowd: ((DeepvisionCrowdQuery) async -> [String: DeepvisionCrowd])?
    /// Asks Apple Maps whether a spot was a night venue (`NightVenueLookup`), for the evenings only
    /// that makes a night. Nil: not asked (tests that don't ask).
    var venues: (@Sendable (VenueCheck) async -> Bool?)?
    /// Nights found before ("Rank a few"), which stay when Apple Maps can't say.
    private var known: Set<String> = []
    /// Looks at what a stop's photos and clips show, for the guess, and so a lone photo from the
    /// back of a cab isn't offered as a stop (`DeepvisionTransit`). Nil: the photos aren't looked
    /// at (tests that don't ask).
    var photoScenes: PhotoSceneReading?
    /// Where opening hours and popularity come from (`PlaceEnrichmentProvider`). The one here is on
    /// the phone: no key, no network. The app's own (`DeepvisionPlaces.shared`, set behind
    /// `LaunchFlags.deepvisionPlaces`) also takes a closer look at a stop the guess can't call:
    /// that sends Lore's server the names and pins of the stop's top three places, so swapping one
    /// in is a privacy decision as well as wiring.
    var enricher: PlaceEnrichmentProvider = DeepvisionPlaceEnricher()
    /// Where an answer about a stop's place waits until its night is kept (`DeepvisionFeedback`).
    /// Nil: answers aren't held (tests that don't ask). Held and sent only while
    /// `LaunchFlags.deepvisionFeedback` is on, which it is.
    var feedback: DeepvisionFeedbackOutbox?
    /// The calendar as last scanned, for plans at a stop's time and place (`Deepvision.signals`).
    private var scannedEvents: [ImportEvent] = []
    /// The scanned photos that say how high up they were, for telling floors apart.
    private var altitudes: [LocatedAltitude] = []
    /// Which of the scanned photos are video clips: they start unchecked on a card (`ImportCard`).
    private var clipIds: Set<String> = []
    /// The scanned photos whose own fix says the phone was drifting along (`DeepvisionTransit.driftSpeed`),
    /// with how fast: one sign that a lone photo was taken on a ride.
    private var speeds: [String: Double] = [:]
    /// When each scanned photo was taken, by id.
    private var takenAt: [String: Date] = [:]
    /// The scan read only as far back as the nights already found (`scan(since:)`). The rest is read
    /// when those run out.
    private var readRecentOnly = false
    /// Every night the last read suggested, so reading further back doesn't bring one up again.
    private(set) var suggested: Set<String> = []
    /// Sign-up: the best nights first (`SimpleStart.bestFirst`), and only this many of them. Nil: newest
    /// first, as far back as they go.
    var bestFirst: Int?

    // MARK: The nights after the card

    /// A night's places, looked up. It becomes the card's only when the night does.
    private struct NightMatch {
        var stops: [MatchedStop]
        /// Photos from a stop that turned out to be a ride.
        var rides: [LoosePhoto]
        /// How vague each stop's location was, by stop id.
        var accuracies: [String: Double]
        /// Your places and corrections near its stops when it was guessed. Others don't matter to it.
        var history: PlaceHistory
    }
    private struct Looking {
        let date: String
        let task: Task<NightMatch, Error>
    }
    /// How many nights after the card are looked up while it's up.
    var nightsAhead = 2
    private var ready: [String: NightMatch] = [:]
    /// The one being looked up now: one at a time, so Apple Maps isn't asked too much at once.
    private var looking: Looking?
    private var lookingAhead: Task<Void, Never>?
    /// Couldn't be looked up ahead. Tried again when their turn comes, and not before.
    private var failedAhead: Set<String> = []
    /// The account the nights were read for.
    private var account: String?
    private var isOpen = true

    /// What Lore guessed for each stop on the card, and where its photos were, by stop id: what an
    /// answer about the stop is made from (`DeepvisionFeedbackContext`). Stays on the phone.
    private var asked: [String: DeepvisionFeedbackContext] = [:]

    init(calendar: ImportEventReading = CalendarEventReader(), photos: ImportPhotoReading = PhotoLibraryReader(),
         places: ImportPlaceSearching? = nil, skipped: SkippedNightStore = SkippedNightStore(),
         now: @escaping () -> Date = Date.init, timeZone: TimeZone = .current) {
        self.calendar = calendar
        self.photos = photos
        self.places = places ?? AppleMapsImportPlaces()
        self.skipped = skipped
        edits = ImportEditStore(defaults: skipped.defaults, userId: skipped.userId)
        self.now = now
        self.timeZone = timeZone
        calendarAccess = calendar.access
        photoAccess = photos.access
    }

    var canScan: Bool { calendarAccess.canRead || photoAccess.canRead }
    var hasSkipped: Bool { !skipped.dates.isEmpty }
    /// Lore stopped with older nights left, so the last screen can offer them.
    var hasOlder: Bool { lookback.hasOlder }
    /// Another night is waiting, so a night whose places can't be looked up can wait.
    var canTryAnother: Bool {
        var further = lookback
        return queue.count > 1 || !further.next(shown: turnedUp).isEmpty
    }
    /// The calendar was asked for from this screen.
    private var askedForCalendar = false

    func askForCalendar() async {
        let answer = await calendar.requestAccess()
        askedForCalendar = true
        calendarAccess = afterAsking(answer)
    }
    func askForPhotos() async { photoAccess = await photos.requestAccess() }

    /// Back from iOS Settings, where either may have changed.
    func refreshAccess() {
        calendarAccess = afterAsking(calendar.access)
        photoAccess = photos.access
    }

    /// "Add events only" still can't be read after asking, and iOS may not ask again. Then the
    /// way on is Settings, not an Allow button that does nothing.
    private func afterAsking(_ access: ImportAccess) -> ImportAccess {
        askedForCalendar && access == .notAsked ? .denied : access
    }

    /// From the last screen back to the sources, to turn on another one and look again.
    func showSources() {
        guard phase == .done else { return }
        phase = .sources
    }

    /// Reads the allowed sources and shows the first night. Only spots leave the phone, to
    /// Apple Maps: in the scan, of evenings only a place would make a night (`venues`); then of the
    /// night about to be shown, and the next two, to name their places.
    ///
    /// `oldest`: the oldest night first run already found ("Rank a few"). Only photos since then (and
    /// at least as far back as first run looked, so home is told apart the same way) are read first:
    /// two years of them held up the first card.
    /// `known`: every night first run found.
    func scan(since oldest: String? = nil, known: [String] = []) async {
        guard canScan, phase != .working else { return }
        self.known = Set(known)
        phase = .working
        account = skipped.userId()
        lastSkipped = nil
        turnedUp = 0
        suggested = []
        await read(since: oldest)
        await showNext()
    }

    /// Which of `dates`, all within the last look, it didn't suggest. None unless it read every photo.
    func notSuggested(of dates: [String]) -> Set<String> {
        guard photoAccess == .allowed, phase != .sources, phase != .working else { return [] }
        return Set(dates).subtracting(suggested)
    }

    private func read(since oldest: String?) async {
        stopLookingAhead()
        ready = [:]
        failedAhead = []
        let end = now()
        let calendarHere = storedDayCalendar(timeZone: timeZone)
        // A day more, so the first night is whole in any time zone.
        func back(_ months: Int) -> Date {
            calendarHere.date(byAdding: DateComponents(month: -months, day: -1), to: end) ?? end
        }
        var start = back(NightImportConfig.standard.maxLookbackMonths)
        readRecentOnly = false
        if let day = oldest.flatMap({ storedDayDate($0, timeZone: timeZone) }) {
            let recent = min(back(FirstRunCopy.monthsBack), day.addingTimeInterval(-86_400))
            if recent > start {
                start = recent
                readRecentOnly = true
            }
        }
        let events = calendarAccess.canRead ? await calendar.events(from: start, to: end) : []
        let taken = photoAccess.canRead ? await photos.photos(from: start, to: end) : []
        scannedEvents = events
        altitudes = taken.compactMap { LocatedAltitude($0) }
        clipIds = Set(taken.filter(\.isVideo).map(\.id))
        speeds = Dictionary(taken.compactMap { p in
            p.speed.flatMap { $0 >= DeepvisionTransit.driftSpeed ? (p.id, $0) : nil }
        }, uniquingKeysWith: { first, _ in first })
        takenAt = Dictionary(taken.map { ($0.id, $0.takenAt) }, uniquingKeysWith: { first, _ in first })
        let excluded = loggedDates().union(skipped.dates).union(suggested)
        let zone = timeZone
        let found = await Task.detached(priority: .userInitiated) {
            findNights(photos: taken, events: events, excludedDates: excluded, now: end, timeZone: zone)
        }.value
        let nights = await found.settled(known: known, ask: venues ?? { _ in nil })
        suggested.formUnion(nights.map(\.date))
        lookback = NightLookback(bestFirst == nil ? nights : [], now: end, timeZone: zone)
        queue = bestFirst == nil ? [] : SimpleStart.bestFirst(nights)
        // The rest of the two years isn't read for one night.
        if bestFirst != nil { readRecentOnly = false }
    }

    /// Goes on to older nights, from the last screen.
    func lookFurtherBack() async {
        guard phase == .done, hasOlder else { return }
        turnedUp = 0
        await showNext()
    }

    /// Tries the same night again after a failed lookup.
    func retry() async {
        guard phase == .lookupFailed else { return }
        await showNext()
    }

    /// Goes on to another night after a failed lookup. The one that failed comes back last, so it
    /// can't hold up the rest and isn't lost.
    func tryAnother() async {
        guard phase == .lookupFailed, canTryAnother else { return }
        if queue.count == 1 { queue += lookback.next(shown: turnedUp) }
        queue.append(queue.removeFirst())
        await showNext()
    }

    /// The night on the card turned out to be logged already.
    var cardIsLogged: Bool {
        guard case .card(let card) = phase else { return false }
        return loggedDates().contains(card.date)
    }

    /// Your nights finished loading after the card came up. If its night is among them, moves on:
    /// keeping it would log the night twice.
    func passOverLogged() async {
        guard cardIsLogged else { return }
        turnedUp -= 1
        await showNext()
    }

    func skip() async {
        guard case .card(let card) = phase else { return }
        skipped.add(card.date)
        // A skipped night's answers are forgotten: nothing about it is ever sent.
        feedback?.discard(nightDate: card.date)
        let left = edits.all[card.date]
        lastSkipped = queue.first { $0.date == card.date }.map { Skipped(night: $0, edits: left) }
        await finishCard(card)
    }

    /// Sign-up's "Not this one": on to the next best. Unlike `skip`, it can still be offered later.
    func pass() async {
        guard case .card(let card) = phase else { return }
        feedback?.discard(nightDate: card.date)
        await finishCard(card)
    }

    /// "Undo" after "Not a night out": the night is on the card again, as it was left. The one that
    /// had come up since is next.
    func undoSkip() async {
        guard let back = lastSkipped, undoableSkip != nil else { return }
        lastSkipped = nil
        skipped.remove(back.night.date)
        edits.save(back.edits, for: back.night.date)
        if case .card = phase { turnedUp -= 1 }
        queue.insert(back.night, at: 0)
        await showNext()
    }

    /// The card's night was ranked and saved.
    func kept() async {
        guard case .card(let card) = phase else { return }
        keptCount += 1
        lastSkipped = nil
        await finishCard(card)
    }

    func showSkippedAgain() async {
        skipped.clear()
        await scan()
    }

    // MARK: Editing the card

    func setTitle(_ title: String) { edit { $0.title = title } }
    func removeStop(_ id: String) {
        edit { $0.removeStop(id) }
        if let stop = asked[id] { feedback?.forget(stop) }
    }
    func setTake(_ id: String, _ take: Bucket?) { edit { $0.setTake(id, take) } }
    func togglePhoto(_ id: String) { edit { $0.tapPhoto(id) } }
    func setTime(_ id: String, _ minutes: Int) { edit { $0.setTime(id, minutes) } }
    func setLeft(_ id: String, _ minutes: Int?) { edit { $0.setLeft(id, minutes) } }
    func addPlace(_ place: StopDraft) { edit { $0.add(place) } }
    func putAway(_ gap: NightGap) { edit { $0.putAway(gap) } }
    func setOnlyMe(_ on: Bool) { edit { $0.onlyMe = on } }
    /// To one of the stop's alternatives, or a place found with Search.
    /// The guess was wrong, so the pick is remembered where the photos were (`corrections`).
    /// Either way it's the person's answer about the stop (the guess kept, the second or third
    /// choice, another place), held for Lore's crowd data until the night is kept (`feedback`).
    func change(_ id: String, to place: ImportPlace) {
        var before: MatchedStop?
        var fromSearch = false
        edit { card in
            guard let i = card.stops.firstIndex(where: { $0.id == id }) else { return }
            before = card.stops[i]
            fromSearch = place != card.stops[i].place && !card.stops[i].alternatives.contains(place)
                && !card.stops[i].topOptions.contains { $0.place == place }
            card.stops[i].choose(place)
        }
        // The stop was taken off the card, or its night is being kept: nothing was answered.
        guard let old = before else { return }
        if let answer = asked[id]?.answer(picked: place, fromSearch: fromSearch, others: [old.place] + old.alternatives) {
            feedback?.hold(answer)
        } else if let stop = asked[id] {
            // Someone's place, or a name with no pin: an earlier pick for this stop no longer
            // stands either.
            feedback?.forget(stop)
        }
        guard let spot = old.photoSpot, let corrections else { return }
        if PrivatePlace.isPrivate(subtype: place.subtype) {
            // The bar it was isn't remembered here either.
            corrections.forget(KnownPlace(old.place), atLatitude: spot.latitude, longitude: spot.longitude)
        } else {
            corrections.remember(KnownPlace(place, subtype: place.subtype, area: place.area),
                                 atLatitude: spot.latitude, longitude: spot.longitude, now: now())
        }
    }

    private func edit(_ change: (inout ImportCard) -> Void) {
        guard case .card(var card) = phase else { return }
        change(&card)
        phase = .card(card)
        if let original, original.date == card.date { edits.save(card.edits(since: original), for: card.date) }
    }

    private func finishCard(_ card: ImportCard) async {
        phase = .working
        edits.save(nil, for: card.date)
        queue.removeAll { $0.date == card.date }
        await showNext()
    }

    // MARK: Looking ahead

    /// The screen is up (again): the nights after the card can be looked up.
    func opened() {
        isOpen = true
        lookAhead()
    }

    /// The screen closed: nothing more is looked up.
    func closed() {
        isOpen = false
        stopLookingAhead()
        ready = [:]
    }

    /// While a card is up, looks up the next nights' places (`nightsAhead`), one after the other, so
    /// they're there when it's their turn. Only once the card is up: its own lookup comes first.
    private func lookAhead() {
        if case .card(let card) = phase { ready[card.date] = nil }
        guard isOpen, nightsAhead > 0, lookingAhead == nil, nextAhead() != nil else { return }
        lookingAhead = Task { [weak self] in
            while !Task.isCancelled, let night = self?.nextAhead() { await self?.prepare(night) }
            // Stopped: whoever stopped it may have started another.
            if !Task.isCancelled { self?.lookingAhead = nil }
        }
    }

    /// The closest night after the card that isn't looked up yet.
    private func nextAhead() -> SuggestedNight? {
        guard case .card(let card) = phase, isOpen, skipped.userId() == account,
              bestFirst.map({ turnedUp < $0 }) ?? true else { return nil }
        var coming = queue.filter { $0.date != card.date }
        if coming.isEmpty {
            // The card is the last of these: the ones `showNext` would go on to.
            var further = lookback
            coming = further.next(shown: turnedUp)
        }
        let logged = loggedDates()
        return coming.filter { !logged.contains($0.date) }.prefix(nightsAhead)
            .first { ready[$0.date] == nil && !failedAhead.contains($0.date) }
    }

    private func prepare(_ night: SuggestedNight) async {
        let task = Task { try await match(night, ahead: true) }
        looking = Looking(date: night.date, task: task)
        let found = try? await task.value
        // Stopped, or read again since.
        guard looking?.task == task else { return }
        looking = nil
        if let found { ready[night.date] = found } else { failedAhead.insert(night.date) }
    }

    private func stopLookingAhead() {
        lookingAhead?.cancel()
        lookingAhead = nil
        looking?.task.cancel()
        looking = nil
    }

    /// Tests: until nothing more is being looked up ahead.
    func settleAhead() async { await lookingAhead?.value }

    /// The night's places: looked up already, being looked up, or looked up now.
    private func matched(_ night: SuggestedNight) async throws -> NightMatch {
        var found = ready.removeValue(forKey: night.date)
        if found == nil, let looking, looking.date == night.date { found = try? await looking.task.value }
        if let found {
            // A place picked by hand or a night kept since can change the guess: then it's made again.
            let known = await placeHistory()
            if found.history == known.near(night.stops) { return found }
        }
        stopLookingAhead()
        return try await match(night)
    }

    private func placeHistory() async -> PlaceHistory {
        PlaceHistory(logged: await loggedPlaces(), corrections: corrections?.all ?? [])
    }

    /// Shows the next night that has a place to show. When they run out, looks further back if too
    /// few turned up. The two after it are looked up while it's on screen (`lookAhead`).
    private func showNext() async {
        phase = .working
        while bestFirst.map({ turnedUp < $0 }) ?? true {
            if queue.isEmpty { queue = lookback.next(shown: turnedUp) }
            if queue.isEmpty, readRecentOnly, !lookback.hasOlder {
                // The nights already found are done: the rest of the two years, now.
                await read(since: nil)
                queue = lookback.next(shown: turnedUp)
            }
            guard let night = queue.first else { break }
            if loggedDates().contains(night.date) {
                edits.save(nil, for: night.date)
                queue.removeFirst()
                continue
            }
            do {
                let match = try await matched(night)
                let stops = match.stops
                // Your nights can finish loading while the places are looked up: the check above, again,
                // or a night you've logged comes up to be kept twice.
                if loggedDates().contains(night.date) { continue }
                if !stops.isEmpty {
                    turnedUp += 1
                    showedCard = true
                    // The night starts over (the screen was closed, or its nights read again): an
                    // answer from the time before may be about a stop that's grouped differently now.
                    feedback?.discard(nightDate: night.date)
                    asked = Self.asked(stops, nightDate: night.date, altitudes: altitudes, accuracies: match.accuracies)
                    // The night's other photos, on the stops they were taken at. After the guesses:
                    // a photo that doesn't say where it was says nothing about the place.
                    let filled = LooseNightPhotos.adding(night.loosePhotos + match.rides, to: stops, takenAt: takenAt)
                    var card = ImportCard(date: night.date, stops: filled, clipIds: clipIds)
                    original = card
                    // Left part way through: it's as it was left.
                    if let left = edits.all[night.date] { card.apply(left) }
                    phase = .card(card)
                    lookAhead()
                    return
                }
                queue.removeFirst()
            } catch {
                phase = .lookupFailed
                return
            }
        }
        phase = .done
    }

    /// What an answer about each of a card's stops is made from: where its photos were (the
    /// stop's own spot, how high, how vague), when, and what Lore guessed and offered. Nothing for
    /// a stop Lore took for someone's place (`DeepvisionFeedbackContext.init(about:)`).
    static func asked(_ stops: [MatchedStop], nightDate: String, altitudes: [LocatedAltitude],
                      accuracies: [String: Double]) -> [String: DeepvisionFeedbackContext] {
        var out: [String: DeepvisionFeedbackContext] = [:]
        for stop in stops {
            out[stop.id] = DeepvisionFeedbackContext(about: stop, nightDate: nightDate, altitudes: altitudes,
                                                     accuracy: accuracies[stop.id])
        }
        return out
    }

    /// Looks a night's places up. Changes nothing here: the night may not be on the card yet
    /// (`ahead`), and then it stops as soon as it's cancelled or the account has changed.
    private func match(_ night: SuggestedNight, ahead: Bool = false) async throws -> NightMatch {
        func checkStillWanted() throws {
            guard ahead else { return }
            try Task.checkCancellation()
            if skipped.userId() != account { throw CancellationError() }
        }
        let history = await placeHistory()
        try checkStillWanted()
        let reader = photoText
        let looks = photoScenes
        let enricher = self.enricher
        // Every hint about a stop goes into the one scorer (`Deepvision.rank`, through
        // `matchStop`): the words in its photos and what they show, the calendar's plans at its
        // time and place, how high up its photos were, how long the stay was and where it came in
        // the night and, when asked, what Lore's crowd and your friends logged there.
        let events = scannedEvents
        let heights = altitudes
        // A lone photo from the back of a cab isn't a stop. The few photos that would be a stop
        // all by themselves are looked at first, and the ones that plainly show a ride left out.
        var seen: [String: [PhotoScene]] = [:]
        if let looks {
            for stop in night.stops where stop.placeHint == nil && (1...DeepvisionTransit.maxPhotos).contains(stop.photoIds.count) {
                seen[stop.id] = await looks.scenes(of: stop.photoIds, alone: true)
            }
        }
        let sceneOf = Dictionary(seen.values.flatMap { $0 }.map { ($0.photoId, $0) }, uniquingKeysWith: { first, _ in first })
        let readings = DeepvisionTransit.readings(night.stops, scenes: sceneOf, speeds: speeds)
        let stops = night.stops.filter { readings[$0.id] != .transit }
        let rides: [LoosePhoto] = night.stops.filter { readings[$0.id] == .transit && !$0.isNextDay }.flatMap { stop in
            let spot = stop.latitude.flatMap { lat in stop.longitude.map { ImportSpot(latitude: lat, longitude: $0) } }
            return stop.photoIds.map { LoosePhoto(id: $0, takenAt: takenAt[$0] ?? stop.arrivedAt, spot: spot) }
        }
        let accuracies = Dictionary(stops.compactMap { stop in stop.accuracy.map { (stop.id, $0) } },
                                uniquingKeysWith: { first, _ in first })
        try checkStillWanted()
        // Asked while Apple Maps looks up the first stop.
        let askCrowd = crowd
        async let answers = Self.crowdAnswers(for: stops, from: askCrowd)
        var found: [MatchedStop] = []
        // What the stops so far turned out to be: a night rarely has two dinners.
        var earlier: [StopStay.Earlier] = []
        for (index, stop) in stops.enumerated() {
            try checkStillWanted()
            // Read while Apple Maps looks, so the card comes up no later.
            async let text = reader?.text(in: stop.photoIds) ?? []
            let first = seen[stop.id]
            async let looked = Self.scenes(of: stop, alreadySeen: first, with: looks)
            var candidates: [ImportPlace] = []
            if let hint = stop.placeHint {
                candidates += try await places.places(named: hint, city: stop.city, near: stop.near)
            }
            if stop.photoCount > 0, let lat = stop.latitude, let lng = stop.longitude {
                candidates += try await places.places(nearLatitude: lat, longitude: lng,
                                                      radius: photoStopRadius(accuracy: stop.accuracy),
                                                      hour: storedDayCalendar(timeZone: stop.timeZone)
                                                          .component(.hour, from: stop.arrivedAt))
            }
            let stay = DateInterval(start: stop.arrivedAt, end: max(stop.arrivedAt, stop.departedAt ?? stop.arrivedAt))
            let enrichments = await enricher.enrichments(for: candidates.map { PlaceEnrichmentRequest($0) }, during: stay)
            let crowdHere = await answers[stop.id]
            var clues = Deepvision.signals(for: stop, photoText: await text, events: events, altitudes: heights,
                                           crowd: crowdHere, scene: StopScene.pooling(await looked),
                                           position: (index, stops.count), earlier: earlier,
                                           enrichments: enrichments, transit: readings[stop.id] ?? .venue)
            var guess = matchStop(stop, candidates: candidates, history: history, clues: clues)
            // A stop the first read left unsure gets one closer read of the same photos, on the
            // phone: bigger, for smaller letters, and mirrored when the words look it
            // (`DeepvisionCloserRead`). It comes before the closer look below, so a sign that
            // settles the stop means nothing is asked of the server at all.
            if let reader, let first = guess,
               DeepvisionCloserRead.isWorthIt(verdict: first.verdict, photoCount: stop.photoIds.count) {
                let more = await reader.closerText(in: stop.photoIds, alreadyRead: clues.photoText)
                let fuller = DeepvisionCloserRead.adding(more, to: clues.photoText)
                if fuller != clues.photoText {
                    clues.photoText = fuller
                    guess = matchStop(stop, candidates: candidates, history: history, clues: clues) ?? first
                }
            }
            // A stop the guess can't call gets one closer look: the listed hours of its top three
            // places. Never for a stop it's sure of (the ask is empty), and once per stop at most
            // (`SupabasePlaceEnrichmentProvider`). Whatever comes back goes ahead of the phone's
            // own guess at usual hours; nothing back, and the first guess stands.
            if let first = guess {
                let ask = PlaceEnrichmentAsk(
                    stopKey: PlaceEnrichmentAsk.stopKey(latitude: stop.latitude, longitude: stop.longitude,
                                                        arrival: stop.arrivedAt),
                    verdict: first.verdict, options: first.topOptions, stay: stay)
                let listed = ask.isWorthAsking ? await enricher.closerLook(ask) : []
                if !listed.isEmpty {
                    clues.enrichments = listed + enrichments
                    guess = matchStop(stop, candidates: candidates, history: history, clues: clues) ?? first
                }
            }
            if let m = guess {
                found.append(m)
                earlier.append(StopStay.Earlier(m.place))
            } else if var home = DeepvisionHouseParty.match(for: stop, transit: readings[stop.id] ?? .venue) {
                // No bar or restaurant near the photos: someone's place. There's no guess for a closer
                // look to settle, so nothing is asked of Google Places, and it says nothing about
                // where the night went next.
                home.friendTags = Deepvision.tagSuggestions(clues, place: nil)
                found.append(home)
            }
        }
        try checkStillWanted()
        return NightMatch(stops: mergingSamePlace(found), rides: rides, accuracies: accuracies,
                          history: history.near(night.stops))
    }

    private static func crowdAnswers(for stops: [SuggestedStop],
                                     from crowd: ((DeepvisionCrowdQuery) async -> [String: DeepvisionCrowd])?) async
        -> [String: DeepvisionCrowd] {
        let query = Deepvision.crowdQuery(for: stops)
        guard let crowd, !query.stops.isEmpty else { return [:] }
        return await crowd(query)
    }

    /// What a stop's photos and clips show: what the first look found, or a look now.
    private static func scenes(of stop: SuggestedStop, alreadySeen: [PhotoScene]?,
                               with looks: PhotoSceneReading?) async -> [PhotoScene] {
        if let alreadySeen { return alreadySeen }
        guard let looks, !stop.photoIds.isEmpty else { return [] }
        return await looks.scenes(of: stop.photoIds, alone: false)
    }
}

// MARK: - Into the add flow

extension FlowState {
    /// A kept suggestion as a night to rank, through the same flow and save as any other night. Its
    /// card is where it was edited, so it starts at ranking, which asks for one take for the whole
    /// night (`RankSession.oneTake`). `photos` are the checked photos read at Keep
    /// (`ImportCard.loadAddedPhotos`), by stop id: they go up with the night through the same upload
    /// as photos added in New night out.
    init(importing card: ImportCard, username: String, photos: [String: [UIImage]] = [:]) {
        self.init()
        isImport = true
        phase = "rank"
        let name = singleLineText(card.title)
        title = name.isEmpty ? autoTitle(date: card.date, username: username) : name
        date = card.date
        onlyMe = card.onlyMe
        stops = card.stops.map { s in
            var stop = StopDraft(s, tmpId: IDGen.next())
            stop.photos = photos[s.id] ?? []
            stop.photosInLibrary = card.photosLeftInLibrary(s)
            stop.take = card.takes[s.id]
            return stop
        }
    }
}

extension StopDraft {
    /// A suggested night's stop: its place and its time in the night.
    init(_ stop: MatchedStop, tmpId: String) {
        // Someone's place keeps no map spot, not even on the phone.
        let spot = PrivatePlace.coordinates(subtype: stop.place.subtype, latitude: stop.place.latitude,
                                            longitude: stop.place.longitude)
        self.init(tmpId: tmpId, name: stop.place.name, category: stop.place.category, subtype: stop.place.subtype,
                  area: stop.place.area, timeMinutes: stop.timeMinutes(), leftMinutes: stop.leftMinutes(), latitude: spot.latitude,
                  longitude: spot.longitude)
    }
}
