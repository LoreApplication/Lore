import Foundation

/// Minutes in a day. Stop times wrap around midnight.
private let minutesPerDay = 24 * 60

/// The step the time control's − / + buttons (and VoiceOver's swipe up / down) move a stop by.
public let timeStepMinutes = 15

/// `minutes` moved by `delta`, wrapped into 0..<1440 (11:45 PM + 15 min is 12:00 AM).
public func steppedTime(_ minutes: Int, by delta: Int) -> Int {
    let v = (minutes + delta) % minutesPerDay
    return v < 0 ? v + minutesPerDay : v
}

/// Minutes after midnight as a 12-hour clock time, always with the minutes: 1290 → "9:30 PM",
/// 1260 → "9:00 PM". (Named apart from the share card's shorter "9 PM" `clockLabel`.)
public func fullClockLabel(_ minutes: Int) -> String {
    let m = steppedTime(minutes, by: 0)
    let h24 = m / 60
    var h12 = h24 % 12
    if h12 == 0 { h12 = 12 }
    return String(format: "%d:%02d %@", h12, m % 60, h24 < 12 ? "AM" : "PM")
}

/// The time control's label: the clock time, or "No time" for a stop saved without one.
public func stopTimeLabel(_ minutes: Int, hasTime: Bool) -> String {
    hasTime ? fullClockLabel(minutes) : "No time"
}

/// The stop's name for a VoiceOver label, or "this stop" while it has none.
private func spokenStopName(_ name: String) -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "this stop" : trimmed
}

/// VoiceOver label for a time step button, naming the stop: "Move Westlight 15 minutes earlier".
public func timeStepLabel(stopName: String, earlier: Bool) -> String {
    "Move \(spokenStopName(stopName)) \(timeStepMinutes) minutes \(earlier ? "earlier" : "later")"
}

/// VoiceOver label for the adjustable time itself: "Westlight time". Its value is the clock time.
public func timeAdjustLabel(stopName: String) -> String {
    let name = spokenStopName(stopName)
    return name == "this stop" ? "Stop time" : "\(name) time"
}
