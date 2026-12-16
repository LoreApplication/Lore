import Foundation

/// The stop each share-card photo was taken at, keyed by the photo's url, as an index into
/// `stopOrder` (the card's list of stops). The card uses it to caption photos and to spread its
/// first picks across the stops (BB-40).
///
/// - `venueForStop`: lowercased `stops.id` → the app's venue id (`NightPhotoIndex.serverStopIds`
///   turned around). A photo's `stopId` that isn't in it is tried as a venue id as it is.
/// - Photos with no stop, or a stop not on the card, get no entry. A url listed twice keeps its
///   first stop.
public func sharePhotoStops(refs: [NightPhotoRef], venueForStop: [String: String],
                            stopOrder: [String]) -> [String: Int] {
    var position: [String: Int] = [:]
    for (i, id) in stopOrder.enumerated() where position[id] == nil { position[id] = i }
    var out: [String: Int] = [:]
    for ref in refs where out[ref.url] == nil {
        guard let stopId = ref.stopId else { continue }
        let venueId = venueForStop[stopId.lowercased()] ?? stopId
        if let i = position[venueId] { out[ref.url] = i }
    }
    return out
}
