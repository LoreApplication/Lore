import Foundation
import CoreLocation

struct PendingVisit: Codable {
    let placeName: String
    let area: String?
    let arrivalISO: String
}

@MainActor
final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationManager()

    @Published var pendingVisit: PendingVisit? = nil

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
    func requestAlways() { manager.requestAlwaysAuthorization() }

    func startMonitoring() {
        let status = manager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        manager.startMonitoringVisits()
    }
    func stopMonitoring() { manager.stopMonitoringVisits() }

    func clearPending() {
        pendingVisit = nil
        UserDefaults.standard.removeObject(forKey: key)
    }

    private func loadPending() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode(PendingVisit.self, from: data) else { return }
        pendingVisit = v
    }
    private func savePending(_ v: PendingVisit) {
        pendingVisit = v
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
                                 arrivalISO: df.string(from: arrival)))
    }
}
