import Foundation

// Log a night's form: what Lore filled in by itself, what goes when the date changes, and Undo for a
// stop taken off. No UI, no network.

/// A stop Lore put on the night by itself, from the photos, places and calendar of `night`.
public struct LogStopFill: Codable, Equatable, Sendable {
    /// The date it was found for ("yyyy-MM-dd").
    public var night: String
    /// The person changed it or said it's right, so it's theirs now.
    public var checked: Bool

    public init(night: String, checked: Bool = false) {
        self.night = night
        self.checked = checked
    }
}

/// What else Lore set for `night` when it filled it in.
public struct LogNightFill: Codable, Equatable, Sendable {
    public var night: String
    /// The name it put in, or nil when it put none.
    public var title: String?
    /// It turned Only me on.
    public var onlyMe: Bool

    public init(night: String, title: String? = nil, onlyMe: Bool = false) {
        self.night = night
        self.title = title
        self.onlyMe = onlyMe
    }
}

/// What a new date leaves on the form. Everything the person entered stays; what Lore found for
/// another night goes.
public enum LogDateChange {
    /// Whether a stop stays on a night dated `date`: one the person added (no `fill`), one they changed
    /// or checked, or one Lore found for that very night.
    public static func stays(_ fill: LogStopFill?, on date: String) -> Bool {
        guard let fill, !fill.checked else { return true }
        return fill.night == date
    }

    /// The name on `date`: Lore's own for another night goes, a typed one stays.
    public static func title(_ title: String, from fill: LogNightFill?, on date: String) -> String {
        guard let fill, fill.night != date, let filled = fill.title, filled == title else { return title }
        return ""
    }

    /// Only me on `date`: off again when Lore turned it on for another night.
    public static func onlyMe(_ onlyMe: Bool, from fill: LogNightFill?, on date: String) -> Bool {
        guard let fill, fill.night != date, fill.onlyMe else { return onlyMe }
        return false
    }

    /// Back on a date: which of the stops that left it come back, as indexes into `away`. Not one whose
    /// place was added by hand meanwhile.
    public static func returning(_ away: [PhotoSuggestStop], onNight: [PhotoSuggestStop]) -> [Int] {
        away.indices.filter { i in !onNight.contains { PhotoSuggestRules.isSamePlace($0, away[i]) } }
    }
}

/// A stop just taken off the night, which Undo puts back.
public struct LogStopUndo<Stop: Identifiable> {
    public let stop: Stop
    /// Where it was in the night's stops.
    public let index: Int
    /// The date on the form then.
    public let night: String

    public init(stop: Stop, index: Int, night: String) {
        self.stop = stop
        self.index = index
        self.night = night
    }

    /// The stops with it back where it was. Unchanged on another date, or when it's there already.
    public func putBack(into stops: [Stop], on date: String) -> [Stop] {
        guard date == night, !stops.contains(where: { $0.id == stop.id }) else { return stops }
        var out = stops
        out.insert(stop, at: min(max(0, index), out.count))
        return out
    }
}

public enum LogStopUndoText {
    /// How long Undo is offered. Longer with VoiceOver, which has to get to it first.
    public static func seconds(voiceOver: Bool) -> Double { voiceOver ? 20 : 6 }
    public static let button = "Undo"
    public static func removed(_ name: String) -> String { "Removed \(name)" }
    public static func remove(_ name: String) -> String { "Remove \(name)" }
    public static func spokenUndo(_ name: String) -> String { "Undo, put \(name) back" }
}
