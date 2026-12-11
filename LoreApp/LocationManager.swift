import Foundation
import CoreLocation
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

    /// The night (yyyy-MM-dd, the evening) the fresh detected visit belongs to, or nil.
    var pendingVisitNightDate: String? {
        guard let arrivedAt = pendingVisit?.arrivedAt else { return nil }
        return visitNightDate(arrivedAt: arrivedAt, calendar: .current)
    }

    private let manager = CLLocationManager()
    /// Where visit detection is started and stopped: `manager`, or a test's fake.
    lazy var visits: VisitMonitoring = manager
    private let geocoder = CLGeocoder()
    private let key = "lore.pendingVisit"
    private let minDwell: TimeInterval = 25 * 60

    override init() {
        super.init()
        manager.delegate = self
        loadPending()
    }

    func requestPermission() { manager.requestWhenInUseAuthorization() }

    func startMonitoring() {
        let status = visits.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        visits.startMonitoringVisits()
    }
    func stopMonitoring() { visits.stopMonitoringVisits() }

    func clearPending() {
        savedVisit = nil
        UserDefaults.standard.removeObject(forKey: key)
    }

    private func loadPending() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode(PendingVisit.self, from: data) else { return }
        savedVisit = v
    }
    /// Not private so tests can put a visit in place.
    func savePending(_ v: PendingVisit) {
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
        let arrival = visit.arrivalDate
        Task { @MainActor in
            guard dwell >= self.minDwell else { return }
            await self.recordVisit(coord: coord, arrival: arrival)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        Task { @MainActor in
            if status == .authorizedAlways || status == .authorizedWhenInUse {
                self.startMonitoring()
            }
        }
    }

    private func recordVisit(coord: CLLocationCoordinate2D, arrival: Date) async {
        let loc = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        let placemark = try? await geocoder.reverseGeocodeLocation(loc).first
        let name = placemark?.name ?? placemark?.thoroughfare ?? "a spot"
        let area = [placemark?.locality, placemark?.administrativeArea]
            .compactMap { $0 }.joined(separator: ", ")
        savePending(PendingVisit(placeName: name,
                                 area: area.isEmpty ? nil : area,
                                 arrivalISO: storedDayString(arrival),
                                 arrivedAt: arrival))
    }
}
