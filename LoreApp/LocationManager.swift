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

    /// Location is allowed (While Using or Always). The morning debrief only takes a night
    /// from the "Out last night?" reminder while it is (`lastNightPrompt` in LoreCore).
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
        let status = manager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        manager.startMonitoringVisits()
    }
    func stopMonitoring() { manager.stopMonitoringVisits() }

    func clearPending() {
        savedVisit = nil
        UserDefaults.standard.removeObject(forKey: key)
    }

    private func loadPending() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode(PendingVisit.self, from: data) else { return }
        savedVisit = v
    }
    private func savePending(_ v: PendingVisit) {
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
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        savePending(PendingVisit(placeName: name,
                                 area: area.isEmpty ? nil : area,
                                 arrivalISO: df.string(from: arrival),
                                 arrivedAt: arrival))
        // The morning debrief asks about this night now, so a reminder for it that hasn't
        // gone off is dropped (one that has keeps the night).
        if hasPermission {
            LastNightReminderScheduler.visitDetected(nightDate: visitNightDate(arrivedAt: arrival, calendar: .current))
        }
    }
}
