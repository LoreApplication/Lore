import Foundation

// The local time of a photo or event, worked out on the phone. A photo says when and where it was
// taken but not which time zone that was, and asking a map service for every photo would send
// its location off the phone. So the zone is the one of the nearest city in a short list. Cities
// near a zone's edge are listed on purpose, so the line falls close to the real one.

/// The time zone at a spot: that of the nearest listed city.
func localTimeZone(latitude: Double, longitude: Double) -> TimeZone {
    nearestImportCity(latitude, longitude).zone
}

/// A listed city in `zone`, as the last guess at where someone usually is. Nil when the list has none.
func importCity(in zone: TimeZone) -> ImportSpot? {
    importCities.first { $0.zone.identifier == zone.identifier }?.spot
}

struct ImportCity {
    let spot: ImportSpot
    let zone: TimeZone
}

private func nearestImportCity(_ latitude: Double, _ longitude: Double) -> ImportCity {
    importCities.min {
        distanceMeters(latitude, longitude, $0.spot.latitude, $0.spot.longitude)
            < distanceMeters(latitude, longitude, $1.spot.latitude, $1.spot.longitude)
    }!   // the list is never empty
}

/// The list as written. Tests check that iOS knows every identifier.
let importCityList: [(zone: String, cities: [(Double, Double)])] = [
    // United States. The first city of a zone stands for it in `importCity(in:)`.
    ("America/New_York", [(40.74, -73.99), (42.36, -71.06), (38.91, -77.04), (33.75, -84.39), (25.76, -80.19),
                          (27.95, -82.46), (30.44, -84.28), (39.96, -83.00), (39.10, -84.51), (41.50, -81.69),
                          (40.44, -79.99), (38.25, -85.76), (35.96, -83.92), (35.23, -80.84), (43.66, -70.26)]),
    ("America/Detroit", [(42.33, -83.05), (42.96, -85.67)]),
    ("America/Indiana/Indianapolis", [(39.77, -86.16)]),
    ("America/Chicago", [(41.88, -87.63), (43.04, -87.91), (44.98, -93.27), (38.63, -90.20), (39.10, -94.58),
                         (36.16, -86.78), (35.15, -90.05), (33.52, -86.80), (30.42, -87.22), (29.95, -90.07),
                         (29.76, -95.37), (32.78, -96.80), (30.27, -97.74), (29.42, -98.49), (35.47, -97.52),
                         (41.26, -95.93), (46.88, -96.79), (35.22, -101.83), (31.99, -102.08)]),
    ("America/Denver", [(39.74, -104.99), (35.08, -106.65), (31.76, -106.49), (40.76, -111.89), (45.78, -108.50),
                        (44.08, -103.23), (43.48, -110.76)]),
    ("America/Boise", [(43.62, -116.20)]),
    ("America/Phoenix", [(33.45, -112.07), (32.22, -110.97), (35.20, -111.65)]),
    ("America/Los_Angeles", [(34.05, -118.24), (32.72, -117.16), (37.77, -122.42), (36.17, -115.14),
                             (39.53, -119.81), (45.52, -122.68), (47.61, -122.33), (47.66, -117.43)]),
    ("America/Anchorage", [(61.22, -149.90), (64.84, -147.72), (58.30, -134.42)]),
    ("Pacific/Honolulu", [(21.31, -157.86), (19.64, -155.99)]),
    ("America/Puerto_Rico", [(18.47, -66.11)]),
    // Canada
    ("America/Toronto", [(43.65, -79.38), (45.50, -73.57), (46.81, -71.21)]),
    ("America/Halifax", [(44.65, -63.57)]),
    ("America/St_Johns", [(47.56, -52.71)]),
    ("America/Winnipeg", [(49.90, -97.14)]),
    ("America/Regina", [(50.45, -104.62), (52.13, -106.67)]),
    ("America/Edmonton", [(53.55, -113.49), (51.05, -114.07)]),
    ("America/Vancouver", [(49.28, -123.12), (49.89, -119.50)]),
    // Mexico, Central America and the Caribbean
    ("America/Mexico_City", [(19.43, -99.13), (20.67, -103.35), (17.07, -96.72), (20.97, -89.62)]),
    ("America/Monterrey", [(25.69, -100.32)]),
    ("America/Cancun", [(21.16, -86.85), (20.21, -87.46)]),
    ("America/Mazatlan", [(23.25, -106.41), (22.89, -109.92)]),
    ("America/Tijuana", [(32.51, -117.04)]),
    ("America/Guatemala", [(14.63, -90.51)]),
    ("America/Costa_Rica", [(9.93, -84.08)]),
    ("America/Panama", [(8.98, -79.52)]),
    ("America/Havana", [(23.11, -82.37)]),
    ("America/Nassau", [(25.05, -77.36)]),
    ("America/Jamaica", [(18.02, -76.80), (18.47, -77.92)]),
    ("America/Santo_Domingo", [(18.49, -69.93), (18.58, -68.40)]),
    ("America/Barbados", [(13.10, -59.61)]),
    ("America/Curacao", [(12.11, -68.93), (12.52, -70.03)]),
    // South America
    ("America/Bogota", [(4.71, -74.07), (6.24, -75.58), (10.39, -75.51)]),
    ("America/Guayaquil", [(-2.17, -79.92), (-0.18, -78.47)]),
    ("America/Lima", [(-12.05, -77.04), (-13.53, -71.97)]),
    ("America/Caracas", [(10.48, -66.90)]),
    ("America/La_Paz", [(-16.49, -68.12)]),
    ("America/Santiago", [(-33.45, -70.67)]),
    ("America/Argentina/Buenos_Aires", [(-34.60, -58.38), (-32.89, -68.85)]),
    ("America/Montevideo", [(-34.90, -56.16)]),
    ("America/Sao_Paulo", [(-23.55, -46.63), (-22.91, -43.17), (-30.03, -51.23), (-12.97, -38.50)]),
    // Europe
    ("Atlantic/Reykjavik", [(64.15, -21.94)]),
    ("Europe/London", [(51.51, -0.13), (55.95, -3.19), (53.48, -2.24), (54.60, -5.93)]),
    ("Europe/Dublin", [(53.35, -6.26), (51.90, -8.47)]),
    ("Europe/Lisbon", [(38.72, -9.14), (41.15, -8.61), (37.02, -7.93)]),
    ("Europe/Madrid", [(40.42, -3.70), (41.39, 2.17), (37.39, -5.98), (39.57, 2.65), (43.26, -2.93), (42.24, -8.72)]),
    ("Europe/Paris", [(48.86, 2.35), (45.76, 4.84), (43.70, 7.27), (44.84, -0.58), (48.58, 7.75)]),
    ("Europe/Brussels", [(50.85, 4.35)]),
    ("Europe/Amsterdam", [(52.37, 4.90)]),
    ("Europe/Zurich", [(47.38, 8.54), (46.20, 6.14)]),
    ("Europe/Rome", [(41.90, 12.50), (45.46, 9.19), (40.85, 14.27), (38.12, 13.36), (45.44, 12.32)]),
    ("Europe/Malta", [(35.90, 14.51)]),
    ("Europe/Berlin", [(52.52, 13.40), (48.14, 11.58), (53.55, 9.99), (50.94, 6.96)]),
    ("Europe/Copenhagen", [(55.68, 12.57)]),
    ("Europe/Oslo", [(59.91, 10.75)]),
    ("Europe/Stockholm", [(59.33, 18.07)]),
    ("Europe/Helsinki", [(60.17, 24.94)]),
    ("Europe/Tallinn", [(59.44, 24.75)]),
    ("Europe/Riga", [(56.95, 24.11)]),
    ("Europe/Vilnius", [(54.69, 25.28)]),
    ("Europe/Vienna", [(48.21, 16.37)]),
    ("Europe/Prague", [(50.08, 14.44)]),
    ("Europe/Budapest", [(47.50, 19.04)]),
    ("Europe/Warsaw", [(52.23, 21.01), (50.06, 19.94)]),
    ("Europe/Belgrade", [(44.79, 20.45)]),
    ("Europe/Zagreb", [(45.81, 15.98), (42.65, 18.09), (43.51, 16.44)]),
    ("Europe/Athens", [(37.98, 23.73), (36.39, 25.46), (40.64, 22.94), (35.34, 25.14)]),
    ("Europe/Sofia", [(42.70, 23.32)]),
    ("Europe/Bucharest", [(44.43, 26.10)]),
    ("Europe/Istanbul", [(41.01, 28.98), (39.93, 32.86), (38.42, 27.14), (36.90, 30.70)]),
    ("Europe/Moscow", [(55.76, 37.62), (59.93, 30.34)]),
    // Africa and the Middle East
    ("Africa/Casablanca", [(33.57, -7.59), (31.63, -7.98)]),
    ("Africa/Tunis", [(36.81, 10.18)]),
    ("Africa/Cairo", [(30.04, 31.24)]),
    ("Africa/Accra", [(5.60, -0.19)]),
    ("Africa/Lagos", [(6.52, 3.38)]),
    ("Africa/Nairobi", [(-1.29, 36.82)]),
    ("Africa/Johannesburg", [(-26.20, 28.05), (-33.92, 18.42)]),
    ("Asia/Jerusalem", [(32.09, 34.78), (31.77, 35.21)]),
    ("Asia/Beirut", [(33.89, 35.50)]),
    ("Asia/Riyadh", [(24.71, 46.68)]),
    ("Asia/Qatar", [(25.29, 51.53)]),
    ("Asia/Dubai", [(25.20, 55.27)]),
    // Asia
    ("Asia/Karachi", [(24.86, 67.01), (31.55, 74.34)]),
    ("Asia/Kolkata", [(19.08, 72.88), (28.61, 77.21), (12.97, 77.59), (22.57, 88.36), (15.30, 74.12)]),
    ("Asia/Colombo", [(6.93, 79.86)]),
    ("Asia/Dhaka", [(23.81, 90.41)]),
    ("Asia/Bangkok", [(13.76, 100.50), (18.79, 98.98), (7.88, 98.39)]),
    ("Asia/Ho_Chi_Minh", [(10.82, 106.63), (21.03, 105.85), (16.05, 108.20)]),
    ("Asia/Kuala_Lumpur", [(3.14, 101.69)]),
    ("Asia/Singapore", [(1.35, 103.82)]),
    ("Asia/Jakarta", [(-6.21, 106.85)]),
    ("Asia/Makassar", [(-8.65, 115.22)]),
    ("Asia/Manila", [(14.60, 120.98)]),
    ("Asia/Hong_Kong", [(22.32, 114.17)]),
    ("Asia/Taipei", [(25.03, 121.57)]),
    ("Asia/Shanghai", [(31.23, 121.47), (39.90, 116.41), (30.57, 104.07), (23.13, 113.26)]),
    ("Asia/Seoul", [(37.57, 126.98), (35.18, 129.08)]),
    ("Asia/Tokyo", [(35.68, 139.69), (34.69, 135.50), (43.06, 141.35), (33.59, 130.40), (26.21, 127.68)]),
    // Australia and the Pacific
    ("Australia/Perth", [(-31.95, 115.86)]),
    ("Australia/Darwin", [(-12.46, 130.84)]),
    ("Australia/Adelaide", [(-34.93, 138.60)]),
    ("Australia/Brisbane", [(-27.47, 153.03), (-16.92, 145.77)]),
    ("Australia/Sydney", [(-33.87, 151.21), (-35.28, 149.13)]),
    ("Australia/Melbourne", [(-37.81, 144.96)]),
    ("Australia/Hobart", [(-42.88, 147.33)]),
    ("Pacific/Auckland", [(-36.85, 174.76), (-41.29, 174.78), (-45.03, 168.66)]),
    ("Pacific/Fiji", [(-18.12, 178.45)]),
]

private let importCities: [ImportCity] = importCityList.flatMap { entry -> [ImportCity] in
    guard let zone = TimeZone(identifier: entry.zone) else { return [] }
    return entry.cities.map { ImportCity(spot: ImportSpot(latitude: $0.0, longitude: $0.1), zone: zone) }
}
