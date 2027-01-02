import Foundation
import LoreCore

// MARK: - The morning after a crawl

extension FlowState {
    /// The crawl as last night's log: its name and the stops you were at, in order, at the times you
    /// got there, there to change. Lore filled them in, so they go with the night's date like anything
    /// else it fills in (`LogDateChange`), as after a plan of your own (`fill(from: SentPlan)`).
    ///
    /// Then one tap for how it was (`nightOnly`). Nobody's night is posted for them, and nobody is
    /// tagged: the seed's people are faces to tap on "Who was there?", and `tagged` is left as it was
    /// until the person saving taps (G7).
    mutating func fill(from seed: CrawlNightSeed) {
        title = seed.title
        filled = LogNightFill(night: date, title: seed.title)
        stops = seed.stops.map { seeded in
            var stop = StopDraft(tmpId: IDGen.next(), name: seeded.place.name, category: seeded.place.category,
                                 area: seeded.place.area, pending: false, timeMinutes: seeded.minutes,
                                 latitude: seeded.place.latitude, longitude: seeded.place.longitude)
            stop.fill = LogStopFill(night: date)
            return stop
        }
        nightOnly = true
    }
}
