import Foundation
import EventKit
import Photos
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

    /// The events between `start` and `end` that have a place, read on the phone. Empty without
    /// full calendar access (it never asks). Synchronous: a night's window is a quick read.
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
                    guard let location = e.location, !location.isEmpty else { return nil }
                    let spot = e.structuredLocation?.geoLocation?.coordinate
                    // A repeating event shares one identifier, so its start keeps each one apart.
                    return ImportEvent(id: "\(e.eventIdentifier ?? "event")-\(Int(e.startDate.timeIntervalSince1970))",
                                       title: e.title ?? "", startsAt: e.startDate, endsAt: e.endDate,
                                       isAllDay: e.isAllDay, location: location,
                                       latitude: spot?.latitude, longitude: spot?.longitude)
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

    /// Only when and where each photo was taken. No image is opened.
    func photos(from start: Date, to end: Date) async -> [ImportPhoto] {
        await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                                            start as NSDate, end as NSDate)
            var found: [ImportPhoto] = []
            PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
                guard !asset.mediaSubtypes.contains(.photoScreenshot),
                      let taken = asset.creationDate, let spot = asset.location else { return }
                found.append(ImportPhoto(id: asset.localIdentifier, takenAt: taken,
                                         latitude: spot.coordinate.latitude, longitude: spot.coordinate.longitude,
                                         accuracy: spot.horizontalAccuracy))
            }
            return found
        }.value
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
    var id: String { date }

    init(date: String, stops: [MatchedStop]) {
        self.date = date
        self.stops = stops
        title = suggestedNightName(stops) ?? ""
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

    var photoCount: Int { stops.reduce(0) { $0 + $1.photoCount } }
    var eventTitles: [String] {
        stops.compactMap(\.eventTitle).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Why this night is suggested: "Sarah's birthday · 6 photos".
    var reason: String {
        (eventTitles + (photoCount > 0 ? [photoCountLabel(photoCount)] : [])).joined(separator: " · ")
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
    private let now: () -> Date
    /// The phone's, for events that don't say where they were.
    private let timeZone: TimeZone
    /// Nights already logged. Read each time, so a library that loads late still counts.
    var loggedDates: () -> Set<String> = { [] }

    init(calendar: ImportEventReading = CalendarEventReader(), photos: ImportPhotoReading = PhotoLibraryReader(),
         places: ImportPlaceSearching? = nil, skipped: SkippedNightStore = SkippedNightStore(),
         now: @escaping () -> Date = Date.init, timeZone: TimeZone = .current) {
        self.calendar = calendar
        self.photos = photos
        self.places = places ?? AppleMapsImportPlaces()
        self.skipped = skipped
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

    /// Reads the allowed sources and shows the first night. Nothing leaves the phone in the scan;
    /// only the night about to be shown has its places looked up.
    func scan() async {
        guard canScan, phase != .working else { return }
        phase = .working
        let end = now()
        let months = NightImportConfig.standard.maxLookbackMonths
        // A day more, so the first night is whole in any time zone.
        let start = storedDayCalendar(timeZone: timeZone)
            .date(byAdding: DateComponents(month: -months, day: -1), to: end) ?? end
        let events = calendarAccess.canRead ? await calendar.events(from: start, to: end) : []
        let taken = photoAccess.canRead ? await photos.photos(from: start, to: end) : []
        let excluded = loggedDates().union(skipped.dates)
        let zone = timeZone
        lookback = await Task.detached(priority: .userInitiated) {
            NightLookback(suggestNights(photos: taken, events: events, excludedDates: excluded, now: end, timeZone: zone),
                          now: end, timeZone: zone)
        }.value
        queue = []
        turnedUp = 0
        await showNext()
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
        await finishCard(card)
    }

    /// The card's night was ranked and saved.
    func kept() async {
        guard case .card(let card) = phase else { return }
        keptCount += 1
        await finishCard(card)
    }

    func showSkippedAgain() async {
        skipped.clear()
        await scan()
    }

    // MARK: Editing the card

    func setTitle(_ title: String) { edit { $0.title = title } }
    func removeStop(_ id: String) { edit { $0.removeStop(id) } }
    func setTake(_ id: String, _ take: Bucket?) { edit { $0.setTake(id, take) } }
    func change(_ id: String, to place: ImportPlace) {
        edit { card in
            guard let i = card.stops.firstIndex(where: { $0.id == id }) else { return }
            card.stops[i].change(to: place)
        }
    }

    private func edit(_ change: (inout ImportCard) -> Void) {
        guard case .card(var card) = phase else { return }
        change(&card)
        phase = .card(card)
    }

    private func finishCard(_ card: ImportCard) async {
        phase = .working
        queue.removeAll { $0.date == card.date }
        await showNext()
    }

    /// Shows the next night that has a place to show. One at a time: later nights are looked up
    /// only when it's their turn. When they run out, looks further back if too few turned up.
    private func showNext() async {
        phase = .working
        while true {
            if queue.isEmpty { queue = lookback.next(shown: turnedUp) }
            guard let night = queue.first else { break }
            if loggedDates().contains(night.date) {
                queue.removeFirst()
                continue
            }
            do {
                let stops = try await match(night)
                if !stops.isEmpty {
                    turnedUp += 1
                    showedCard = true
                    phase = .card(ImportCard(date: night.date, stops: stops))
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

    private func match(_ night: SuggestedNight) async throws -> [MatchedStop] {
        var found: [MatchedStop] = []
        for stop in night.stops {
            var candidates: [ImportPlace] = []
            if let hint = stop.placeHint {
                candidates += try await places.places(named: hint, city: stop.city, near: stop.near)
            }
            if stop.photoCount > 0, let lat = stop.latitude, let lng = stop.longitude {
                candidates += try await places.places(nearLatitude: lat, longitude: lng)
            }
            if let m = matchStop(stop, candidates: candidates) { found.append(m) }
        }
        return mergingSamePlace(found)
    }
}

// MARK: - Into the add flow

extension FlowState {
    /// A kept suggestion as a night to rank, through the same flow and save as any other night.
    /// `editFirst` opens New night out filled in; otherwise it starts at ranking. Either way the
    /// ranking asks for one take for the whole night (`RankSession.oneTake`).
    init(importing card: ImportCard, username: String, editFirst: Bool) {
        self.init()
        isImport = true
        phase = editFirst ? "log" : "rank"
        let name = singleLineText(card.title)
        title = name.isEmpty ? autoTitle(date: card.date, username: username) : name
        date = card.date
        stops = card.stops.map { s in
            StopDraft(tmpId: IDGen.next(), name: s.place.name, category: s.place.category,
                      subtype: s.place.subtype, area: s.place.area, timeMinutes: s.timeMinutes(),
                      latitude: s.place.latitude, longitude: s.place.longitude, take: card.takes[s.id])
        }
    }
}
