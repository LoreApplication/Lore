import Foundation

// Dragging a stop along the night: the time control on a stop, and the ribbon over Log a night.
// Times here are night keys (`nightTimelineKey`): 1500 is 1 AM, so later is always further right.

extension NightRibbonLayout {
    /// The usual evening, 9 PM to 1 AM, reaching out to the hours of any stop outside it. It doesn't
    /// depend on where in the evening the stops are, so letting go of one doesn't move the rest.
    public static func evening(keys: [Int]) -> NightRibbonLayout {
        let first = min(keys.min() ?? 21 * 60, 21 * 60) / 60 * 60
        let last = max(keys.max() ?? 25 * 60, 25 * 60) / 60 * 60
        return NightRibbonLayout(spanStart: first - leadIn, spanEnd: last + leadOut)
    }

    /// Any stretch of the night, with the hours that fit inside it.
    init(spanStart: Int, spanEnd: Int) {
        self.spanStart = spanStart
        self.spanEnd = spanEnd
        // A quarter hour in from each end, so a label is never cut off.
        firstHour = (spanStart + 15 + 59) / 60 * 60
        lastHour = (spanEnd - 15) / 60 * 60
    }

    /// The same stretch of time, earlier or later. The scale stays, so nothing moves under a finger.
    public func shifted(by minutes: Int) -> NightRibbonLayout {
        NightRibbonLayout(spanStart: spanStart + minutes, spanEnd: spanEnd + minutes)
    }

    /// Where a key sits, 0 at the left end and 1 at the right. Outside 0...1 when it's off the line.
    public func position(key: Int) -> Double {
        Double(key - spanStart) / Double(max(1, spanEnd - spanStart))
    }

    /// The time at a place on the line, as a key.
    public func key(at position: Double) -> Double {
        Double(spanStart) + position * Double(spanEnd - spanStart)
    }

    public func covers(key: Int) -> Bool { key >= spanStart && key <= spanEnd }

    /// The hour labels, thinned to every second, third, fourth or sixth hour until no more than
    /// `limit` are left, so a long night's don't run into each other.
    public func ticks(atMost limit: Int) -> [Tick] {
        let hours = (lastHour - firstHour) / 60
        let step = [1, 2, 3, 4, 6].first { hours / $0 + 1 <= limit } ?? 12
        let keys = Array(stride(from: firstHour, through: lastHour, by: step * 60))
        return keys.map { key in
            Tick(key: key, label: Self.hourLabel(key, withPeriod: key == keys.first || key == keys.last),
                 fraction: position(key: key))
        }
    }
}

/// One drag of a stop along the night. The dot follows the finger and its time lands on quarter
/// hours. Held at an end, the night slides by (`slide`) at the same scale.
public struct NightTrackDrag: Equatable {
    /// 7 AM, where a night starts.
    public static let earliest = nightAfterMidnightEndHour * 60
    /// 6:45 AM, a night's last quarter hour.
    public static let latest = 24 * 60 + nightAfterMidnightEndHour * 60 - timeStepMinutes
    /// The last quarter hour a stop from the morning after can have (`MatchedStop.setClock`).
    public static let latestMorningAfter = 24 * 60 + NightImportConfig.standard.nextDayEndHour * 60 - timeStepMinutes
    /// How close to an end, as a part of the line, a finger has to be for the night to slide by.
    static let edgeZone = 0.03
    /// How close to the dot a finger has to land to pick it up where it is. Further away, the dot
    /// comes to the finger.
    static let reach = 0.1

    public private(set) var layout: NightRibbonLayout
    /// The time it's at, as a night key.
    public private(set) var key: Int
    /// Where the dot is on the line, 0...1: under the finger, between quarter hours too.
    public private(set) var position: Double
    /// The time it had. It can always be put back there, on a quarter hour or not (9:10 PM).
    public let origin: Int
    private let last: Int
    private let grab: Double
    private var touch: Double

    public init(key: Int, layout: NightRibbonLayout, touch: Double, last: Int = NightTrackDrag.latest) {
        self.layout = layout
        self.key = key
        self.last = last
        origin = key
        position = layout.position(key: key)
        let away = layout.position(key: key) - touch
        grab = abs(away) <= Self.reach ? away : 0
        self.touch = touch
    }

    /// The time of day it's at, 0..<1440.
    public var minutes: Int { steppedTime(key, by: 0) }

    /// -1 with the finger at the left end, 1 at the right end, 0 between them.
    public var edge: Int { touch <= Self.edgeZone ? -1 : (touch >= 1 - Self.edgeZone ? 1 : 0) }

    /// The finger moved. True when the time changed.
    @discardableResult
    public mutating func move(to touch: Double) -> Bool {
        self.touch = touch
        return settle()
    }

    /// A quarter hour of the night goes by under a finger held at an end. False once there's no more
    /// night that way, or the finger isn't at an end.
    public mutating func slide() -> Bool {
        let way = edge
        guard way != 0, way < 0 ? layout.spanStart > Self.earliest - NightRibbonLayout.leadIn
                                : layout.spanEnd < last + timeStepMinutes else { return false }
        layout = layout.shifted(by: way * timeStepMinutes)
        settle()
        return true
    }

    @discardableResult
    private mutating func settle() -> Bool {
        let before = key
        let low = max(0, layout.position(key: Self.earliest)), high = min(1, layout.position(key: last))
        position = min(max(low, high), max(low, touch + grab))
        let raw = layout.key(at: position)
        let quarter = Int((raw / Double(timeStepMinutes)).rounded()) * timeStepMinutes
        let nearest = abs(raw - Double(origin)) < abs(raw - Double(quarter)) ? origin : quarter
        key = min(last, max(Self.earliest, nearest))
        return key != before
    }

    /// The stop a finger lands on: the nearest one within reach, or nil. Of two at one time, the
    /// later one in the list, which is drawn on top.
    public static func nearest(to touch: Double, keys: [Int], layout: NightRibbonLayout) -> Int? {
        var best: (index: Int, distance: Double)?
        for (i, key) in keys.enumerated() {
            let distance = abs(layout.position(key: key) - touch)
            guard distance <= reach, distance <= (best?.distance ?? .infinity) else { continue }
            best = (i, distance)
        }
        return best?.index
    }
}
