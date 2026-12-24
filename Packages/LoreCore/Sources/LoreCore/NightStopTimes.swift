import Foundation

// Times and order while a suggested night is edited on its own page: "Was this a night out?" and
// last night's morning draft.

/// The moment a time of night was: `minutes` since midnight on the night with this stored date.
/// Before 7 AM is after midnight, so it's the next calendar day (`nightTimelineKey`). `nextDay`: a
/// daytime moment on that next day (brunch the morning after). Nil when the date can't be read.
public func nightMoment(nightDate: String, minutes: Int, nextDay: Bool = false, timeZone: TimeZone) -> Date? {
    guard storedDayDate(nightDate, timeZone: timeZone) != nil, var parts = storedDayParts(nightDate),
          let day = parts.day else { return nil }
    let clock = steppedTime(minutes, by: 0)
    if nextDay || clock < nightAfterMidnightEndHour * 60 { parts.day = day + 1 }
    parts.hour = clock / 60
    parts.minute = clock % 60
    return storedDayCalendar(timeZone: timeZone).date(from: parts)
}

extension MatchedStop {
    /// Moves the stop to another time on its own clock. Past 7 AM a stop from after midnight goes on
    /// into the morning after, so it stays last instead of jumping to the top of the night.
    public mutating func setClock(_ minutes: Int, nightDate: String) {
        let clock = steppedTime(minutes, by: 0)
        let nightEnd = nightAfterMidnightEndHour * 60
        let fromTheEnd = isNextDay || clockMinutes() < nightEnd
        let next = fromTheEnd && clock >= nightEnd && clock < NightImportConfig.standard.nextDayEndHour * 60
        guard let moment = nightMoment(nightDate: nightDate, minutes: clock, nextDay: next, timeZone: timeZone)
        else { return }
        arrivedAt = moment
        isNextDay = next
    }

    /// A place the person added themselves: no photos, and nothing left to ask about it. One with no
    /// map spot (someone's place) is on the clock of the stops it's with.
    public static func added(id: String, place: ImportPlace, minutes: Int, nightDate: String,
                             beside stops: [MatchedStop]) -> MatchedStop {
        let zone = place.spot.isReal ? localTimeZone(latitude: place.latitude, longitude: place.longitude)
            : stops.first?.timeZone ?? .current
        let moment = nightMoment(nightDate: nightDate, minutes: minutes, timeZone: zone)
        var stop = MatchedStop(id: id, place: place, alternatives: [],
                               arrivedAt: moment ?? stops.last?.arrivedAt ?? Date(),
                               photoCount: 0, eventTitle: nil, timeZone: zone)
        stop.choose(place)
        return stop
    }
}

/// A night's stops in the order they happened: the evening, after midnight, then the morning after.
/// Stops at one time keep the order they were in.
public func inNightOrder(_ stops: [MatchedStop]) -> [MatchedStop] {
    func key(_ i: Int) -> (Int, Int, Int) {
        let stop = stops[i]
        return (stop.isNextDay ? 1 : 0, stop.isNextDay ? stop.clockMinutes() : nightTimelineKey(stop.clockMinutes()), i)
    }
    return stops.indices.sorted { key($0) < key($1) }.map { stops[$0] }
}
