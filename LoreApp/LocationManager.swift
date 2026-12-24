import Foundation
import CoreLocation
import SwiftUI
import LoreCore

struct PendingVisit: Codable {
    let placeName: String
    let area: String?
    let arrivalISO: String
    /// When the visit began. Nil for visits saved before this was stored; those count as stale.
    var arrivedAt: Date? = nil

    /// How long a detected visit is worth asking about in the morning debrief.
    static let freshFor: TimeInterval = 24 * 60 * 60

    /// True while the visit is recent enough for "Looks like you were at …". Nothing else
    /// clears a visit, so without this one detection brought the full-screen debrief back
    /// every day, naming an older and older place.
    func isFresh(now: Date = Date()) -> Bool {
        guard let arrivedAt else { return false }
        return now.timeIntervalSince(arrivedAt) < Self.freshFor
    }
}

/// Starts and stops visit detection. `CLLocationManager` in the app; tests put a fake in
/// `LocationManager.visits` so they never touch Core Location.
protocol VisitMonitoring: AnyObject {
    var authorizationStatus: CLAuthorizationStatus { get }
    func requestWhenInUseAuthorization()
    /// Asks iOS to upgrade While Using to Always. Visits are only delivered in the background
    /// with Always (BB-25), so without it Lore only knows about stops made while it's open.
    func requestAlwaysAuthorization()
    func startMonitoringVisits()
    func stopMonitoringVisits()
}

extension CLLocationManager: VisitMonitoring {}

@MainActor
final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationManager()

    /// The last detected visit, as saved. Read `pendingVisit`, which leaves out a stale one.
    @Published private var savedVisit: PendingVisit? = nil

    /// The last detected visit, while it is fresh enough for the morning debrief to ask about.
    var pendingVisit: PendingVisit? {
        guard let visit = savedVisit, visit.isFresh() else { return nil }
        return visit
    }

    /// Location is allowed (While Using or Always). Only then does a detected visit make the
    /// "Out last night?" reminder open the morning debrief (`lastNightPrompt` in LoreCore).
    var hasPermission: Bool {
        let status = manager.authorizationStatus
        return status == .authorizedAlways || status == .authorizedWhenInUse
    }

    /// Where the phone last was (iOS's cached fix), while location is allowed. Explore's
    /// location button goes there. Read on the phone only, never sent anywhere.
    var lastKnownCoordinate: ExploreCoordinate? {
        guard hasPermission, let loc = manager.location else { return nil }
        let c = ExploreCoordinate(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        return c.isValid ? c : nil
    }

    /// Every recent visit (two weeks, oldest first), for the morning draft ("the night writes
    /// itself"). Kept on this phone only, never sent anywhere; log out clears it.
    @Published private(set) var visitLog: [DraftVisit] = []

    /// The night (yyyy-MM-dd, the evening) the fresh detected visit belongs to, or nil.
    var pendingVisitNightDate: String? {
        guard let arrivedAt = pendingVisit?.arrivedAt else { return nil }
        return visitNightDate(arrivedAt: arrivedAt, calendar: .current)
    }

    private let manager = CLLocationManager()
    /// Where visit detection is started and stopped: `manager`, or a test's fake.
    lazy var visits: VisitMonitoring = manager
    /// True while someone is signed in. Visit detection and saving a visit need it: Core
    /// Location reports authorization each time the manager is created, including at launch
    /// on the login screen after a log out, and a visit saved then would greet the next
    /// account. Tests can replace it.
    var isSignedIn: () -> Bool = { SupabaseAPI.shared.isLoggedIn }
    /// Whether iOS has shown its Always prompt. Tests pass their own suite.
    var alwaysAskStore = AlwaysLocationAskStore()
    /// The clock the visit log is trimmed by. Tests can replace it.
    var now: () -> Date = { Date() }
    private let geocoder = CLGeocoder()
    private let key = "lore.pendingVisit"
    private let visitLogKey = "lore.visitLog"
    private let minDwell: TimeInterval = 25 * 60

    override init() {
        super.init()
        manager.delegate = self
        loadPending()
        loadVisitLog()
    }

    /// A session started: at launch with a stored session, or after a sign-in, sign-up or new
    /// password. Starts visit detection if location is allowed. It never asks: first run does, after
    /// a screen that says why, and later only a row where it would have helped (`PermissionNudgeRule`).
    func sessionDidStart() {
        startMonitoring()
    }

    /// First run's step 5, "Turn on location", and the row's button (`askFromNudge`): While Using
    /// now, and Always straight after it is granted (Ben's pick), when iOS shows its upgrade prompt
    /// once. False when nothing was asked (signed out, or the phone has answered already), so the
    /// step goes straight on.
    @discardableResult
    func requestForFirstRun() -> Bool {
        guard isSignedIn(), visits.authorizationStatus == .notDetermined else { return false }
        firstRunAlwaysPending = true
        visits.requestWhenInUseAuthorization()
        return true
    }

    /// Step 5 asked for While Using and the Always ask follows the answer.
    private(set) var firstRunAlwaysPending = false

    /// Goes up each time Core Location reports an answer, so step 5 knows iOS's prompt closed.
    @Published private(set) var authorizationAnswers = 0

    /// Starts visit detection when someone is signed in and location is allowed. Signing in
    /// calls it after the session is stored; log out and delete account stop it.
    func startMonitoring() {
        guard isSignedIn() else { return }
        let status = visits.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        visits.startMonitoringVisits()
    }
    /// Log out and delete account.
    func stopMonitoring() {
        visits.stopMonitoringVisits()
    }

    // MARK: The row (`PermissionNudgeRule`)

    /// Location as the row sees it.
    var nudgeAccess: NudgeLocationAccess {
        switch visits.authorizationStatus {
        case .notDetermined: return .notAsked
        case .authorizedAlways: return .always
        case .authorizedWhenInUse: return .whileUsing(canAskAlways: !alwaysAskStore.systemPromptShown)
        default: return .denied
        }
    }

    /// The row's button: iOS's While Using prompt with Always straight after, as first run asks, or
    /// just Always when While Using is on already.
    func askFromNudge() {
        guard isSignedIn(), !requestForFirstRun() else { return }
        guard nudgeAccess == .whileUsing(canAskAlways: true) else { return }
        askAlways()
    }

    /// iOS shows its Always prompt once per install, so the phone remembers that it did.
    private func askAlways() {
        alwaysAskStore.markSystemPromptShown()
        visits.requestAlwaysAuthorization()
    }

    /// Log out (and tests): forgets the detected visit and the visit log, which belong to the
    /// account that left.
    func clearPending() {
        savedVisit = nil
        UserDefaults.standard.removeObject(forKey: key)
        visitLog = []
        UserDefaults.standard.removeObject(forKey: visitLogKey)
    }

    private func loadVisitLog() {
        guard let data = UserDefaults.standard.data(forKey: visitLogKey),
              let log = try? JSONDecoder().decode([DraftVisit].self, from: data) else { return }
        visitLog = log
    }

    /// Adds a visit Core Location reported (or updates it: it reports arrival, then departure)
    /// to the log the morning draft reads (`NightVisitLog`). Only while someone is signed in,
    /// like the detected visit. `departure` is nil while the phone is still there.
    /// `accuracy` is in meters; negative when Core Location doesn't know.
    func logVisit(latitude: Double, longitude: Double, arrival: Date, departure: Date?, accuracy: Double? = nil) {
        // Core Location gives distantPast when it doesn't know when the visit began.
        guard isSignedIn(), arrival != Date.distantPast else { return }
        let visit = DraftVisit(arrival: arrival, departure: departure, latitude: latitude, longitude: longitude,
                               accuracy: accuracy, timeZoneId: TimeZone.current.identifier)
        visitLog = NightVisitLog.upsert(visit, into: visitLog, now: now())
        if let data = try? JSONEncoder().encode(visitLog) {
            UserDefaults.standard.set(data, forKey: visitLogKey)
        }
    }

    private func loadPending() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode(PendingVisit.self, from: data) else { return }
        savedVisit = v
    }
    /// Not private so tests can put a visit in place.
    func savePending(_ v: PendingVisit) {
        guard visitMayReplace(savedArrival: savedVisit?.arrivedAt, with: v.arrivedAt) else { return }
        savedVisit = v
        if let data = try? JSONEncoder().encode(v) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        let dwell: TimeInterval = visit.departureDate == Date.distantFuture
            ? Date().timeIntervalSince(visit.arrivalDate)
            : visit.departureDate.timeIntervalSince(visit.arrivalDate)
        let coord = visit.coordinate
        let accuracy = visit.horizontalAccuracy
        let arrival = visit.arrivalDate
        // Core Location's arrival report has no departure yet (distantFuture).
        let departure: Date? = visit.departureDate == Date.distantFuture ? nil : visit.departureDate
        Task { @MainActor in
            // Every visit goes in the draft's log, short ones too ("Were you here?").
            self.logVisit(latitude: coord.latitude, longitude: coord.longitude,
                          arrival: arrival, departure: departure, accuracy: accuracy)
            self.photoNudgeVisit(arrival: arrival, departure: departure)
            await self.visitDetected(coord: coord, arrival: arrival, dwell: dwell)
        }
    }

    /// The evening photo nudge's "Settled in somewhere good?" (`EveningNudgeScheduler`): only with
    /// Always location and someone signed in. Only the arrival time is kept, on the phone; the
    /// nudge never names the place.
    func photoNudgeVisit(arrival: Date, departure: Date?) {
        guard isSignedIn(), visits.authorizationStatus == .authorizedAlways,
              arrival != Date.distantPast else { return }
        if departure == nil {
            EveningNudgeScheduler.visitArrived(arrival)
        } else {
            EveningNudgeScheduler.visitDeparted(arrival: arrival)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        Task { @MainActor in
            self.authorizationChanged(status)
        }
    }

    /// Location permission changed, or the manager was just created. Starts visit detection
    /// only for a signed-in account (`startMonitoring`).
    func authorizationChanged(_ status: CLAuthorizationStatus) {
        if status == .authorizedAlways || status == .authorizedWhenInUse {
            startMonitoring()
        }
        if firstRunAlwaysPending, status != .notDetermined {
            firstRunAlwaysPending = false
            if FirstRunLocationAsk.asksAlwaysNext(after: status) {
                askAlways()
            }
        }
        if status != .notDetermined { authorizationAnswers += 1 }
    }

    /// Core Location reported a visit. Saved only when it was long enough and someone is
    /// signed in; while signed out it is dropped before the place is looked up.
    func visitDetected(coord: CLLocationCoordinate2D, arrival: Date, dwell: TimeInterval) async {
        // Core Location says distantPast when it doesn't know the arrival: no night to put it on.
        guard isSignedIn(), dwell >= minDwell, arrival != Date.distantPast else { return }
        await recordVisit(coord: coord, arrival: arrival)
    }

    private func recordVisit(coord: CLLocationCoordinate2D, arrival: Date) async {
        let loc = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        let placemark = try? await geocoder.reverseGeocodeLocation(loc).first
        // Logged out while the place was being looked up: the visit isn't for whoever is next.
        guard isSignedIn() else { return }
        let name = placemark?.name ?? placemark?.thoroughfare ?? "a spot"
        let area = [placemark?.locality, placemark?.administrativeArea]
            .compactMap { $0 }.joined(separator: ", ")
        savePending(PendingVisit(placeName: name,
                                 area: area.isEmpty ? nil : area,
                                 arrivalISO: storedDayString(arrival),
                                 arrivedAt: arrival))
    }
}

// MARK: - First run's step 5

enum FirstRunLocationAsk {
    /// Always is asked right after While Using is granted, and only then (Allow Once also reads
    /// as While Using; iOS doesn't tell them apart).
    static func asksAlwaysNext(after status: CLAuthorizationStatus) -> Bool {
        status == .authorizedWhenInUse
    }

    /// What step 5 tells the flow about Core Location's answer so far.
    static func answer(_ status: CLAuthorizationStatus) -> PermissionAnswer {
        switch status {
        case .notDetermined: return .notAsked
        case .authorizedAlways, .authorizedWhenInUse: return .allowed
        default: return .denied
        }
    }
}

// MARK: - Whether iOS has asked for Always

/// Whether iOS's Always prompt was shown, for the whole phone: iOS shows it once per install, so
/// after that only Settings can change it. `UserDefaults.standard` in the app; tests pass a suite.
struct AlwaysLocationAskStore {
    static let systemPromptKey = "lore.alwaysAsk.systemPromptShown"

    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var systemPromptShown: Bool { defaults.bool(forKey: Self.systemPromptKey) }
    func markSystemPromptShown() { defaults.set(true, forKey: Self.systemPromptKey) }
}
