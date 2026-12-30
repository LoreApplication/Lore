import Foundation

// Layout spruce-ups (the Dec 19 layout ideas; Noah and Ben picked all three):
// 1. Big lowercase screen titles in the facelift's Gelasio italic ("lists", "activity"). Feed's
//    title is the lore. wordmark, which is its own change.
// 2. Night cards near edge to edge: one rounded card 6 pt from the screen's edge, with the
//    byline inside and the cover inset 6 pt, on Feed, the profile's nights and the Lists shelves.
// 3. "the details" on the night page: a mono question-and-answer block (when?, where?, first
//    stop?, last stop?, made the night?, how many stops?, out at?, wrapped at?), from data the
//    night already has. A row whose answer is missing is left out.

// MARK: - Big titles

public enum SpruceTitle {
    /// The title's size at the standard text size, in points. The mockup's 58, a touch smaller
    /// so "activity" fits beside its back and search buttons on a 375 pt phone.
    public static let baseSize: Double = 52
    /// It stops growing here: a title this big is already well past what the accessibility
    /// sizes ask of body text (Apple's guidance for large titles), and a single word can't wrap.
    public static let maxSize: Double = 72
    /// What's left still doesn't fit (a narrow phone, a long word): it scales down to fit, to at
    /// most half its size, instead of breaking the word or truncating it.
    public static let minimumScale: Double = 0.5

    /// "Lists" → "lists". The screen's name as VoiceOver reads it stays as it was.
    public static func text(_ title: String, locale: Locale = Locale(identifier: "en_US_POSIX")) -> String {
        title.lowercased(with: locale)
    }

    /// The size to draw at, given the size Dynamic Type scaled `baseSize` to.
    public static func pointSize(scaled: Double) -> Double {
        guard scaled.isFinite, scaled > 0 else { return baseSize }
        return min(scaled, maxSize)
    }
}

// MARK: - Night cards

public enum SpruceCard {
    /// The card's distance from the screen's edge.
    public static let screenEdge: Double = 6
    /// The card's corner radius.
    public static let radius: Double = 36
    /// The cover's inset from the card's edge.
    public static let inset: Double = 6
    /// The text's inset beyond `inset`, so the byline, title and route sit 18 pt in.
    public static let textInset: Double = 12
    /// The cover's corner radius: concentric with the card's.
    public static var coverRadius: Double { radius - inset }
    /// The padding of a profile night card (rank, title, route, thumbnails, footer), whose
    /// content starts at its top left, unlike the feed card's byline.
    public static let rowPadding: Double = 16

    /// Whether content padded `padding` in from both edges keeps its corner inside the card's
    /// rounded corner (radius `radius`).
    public static func cornerClears(padding: Double, radius: Double = radius) -> Bool {
        guard padding < radius else { return true }
        return (radius - padding) * 2.0.squareRoot() <= radius
    }

    /// How far a card reaches past a container padded `containerEdge` from the screen's edge to
    /// sit `screenEdge` from it. Zero when the container is already that close.
    public static func bleed(containerEdge: Double) -> Double {
        max(0, containerEdge - screenEdge)
    }
}

// MARK: - The details

/// One stop as the details block reads it, in the night's order.
public struct NightDetailStop: Equatable {
    public let name: String
    public let area: String?
    public let timeMinutes: Int?
    public let highlight: Bool
    /// When it ended, on the night's last stop.
    public let leftMinutes: Int?

    public init(name: String, area: String?, timeMinutes: Int?, highlight: Bool, leftMinutes: Int? = nil) {
        self.name = name
        self.area = area
        self.timeMinutes = timeMinutes
        self.highlight = highlight
        self.leftMinutes = leftMinutes
    }
}

/// One question and its answer.
public struct NightDetail: Equatable, Identifiable {
    public enum Kind: String, CaseIterable {
        case when, place, onlyStop, firstStop, lastStop, madeTheNight, stopCount, outAt, wrappedAt
    }

    public let kind: Kind
    public let answer: String
    public var id: String { kind.rawValue }

    public init(kind: Kind, answer: String) {
        self.kind = kind
        self.answer = answer
    }

    /// The small mono label, lowercase, as a question.
    public var question: String {
        switch kind {
        case .when: return "when?"
        case .place: return "where?"
        case .onlyStop: return "the stop?"
        case .firstStop: return "first stop?"
        case .lastStop: return "last stop?"
        case .madeTheNight: return "made the night?"
        case .stopCount: return "how many stops?"
        case .outAt: return "out at?"
        case .wrappedAt: return "wrapped at?"
        }
    }

    /// The highlight's answer carries a star.
    public var isHighlight: Bool { kind == .madeTheNight }

    /// What VoiceOver reads: "First stop, Lucien". "Made the night, Insa, the highlight".
    public var spoken: String {
        let label: String
        switch kind {
        case .when: label = "When"
        case .place: label = "Where"
        case .onlyStop: label = "The stop"
        case .firstStop: label = "First stop"
        case .lastStop: label = "Last stop"
        case .madeTheNight: label = "Made the night"
        case .stopCount: label = "How many stops"
        case .outAt: label = "Out at"
        case .wrappedAt: label = "Wrapped at"
        }
        return isHighlight ? "\(label), \(answer), the highlight" : "\(label), \(answer)"
    }
}

public enum NightDetails {
    /// The block's own label.
    public static let title = "the details"

    /// The night's details, in reading order (two to a row): when?, where?, then the stops, then
    /// the times. `date` is the stored yyyy-MM-dd; `stops` are in the night's order.
    ///
    /// - where? is the neighbourhood most of the stops were in (the earlier one on a tie).
    /// - One stop: "the stop?" alone (no first, last, highlight or count).
    /// - made the night? is the starred stop, when there is one.
    /// - out at? is the first time on the night; wrapped at? when the last stop ended, or else its start
    ///   when it's a later stop's.
    public static func rows(date: String, stops: [NightDetailStop],
                            locale: Locale = .current) -> [NightDetail] {
        var rows: [NightDetail] = []
        let day = date.isEmpty ? "" : formatDateLabelWeekday(date, locale: locale)
        if !day.isEmpty { rows.append(NightDetail(kind: .when, answer: day)) }
        if let area = neighbourhood(stops) { rows.append(NightDetail(kind: .place, answer: area)) }

        let named = stops.filter { !trimmed($0.name).isEmpty }
        if named.count == 1 {
            rows.append(NightDetail(kind: .onlyStop, answer: trimmed(named[0].name)))
        } else if named.count > 1 {
            rows.append(NightDetail(kind: .firstStop, answer: trimmed(named[0].name)))
            rows.append(NightDetail(kind: .lastStop, answer: trimmed(named[named.count - 1].name)))
            if let star = named.first(where: \.highlight) {
                rows.append(NightDetail(kind: .madeTheNight, answer: trimmed(star.name)))
            }
            rows.append(NightDetail(kind: .stopCount, answer: "\(named.count)"))
        }

        let timed = named.enumerated().compactMap { i, stop in stop.timeMinutes.map { (i, $0) } }
        if let first = timed.first {
            rows.append(NightDetail(kind: .outAt, answer: routeStartTime(first.1)))
            if let end = named.last, let left = NightEnd.kept(end.leftMinutes, after: end.timeMinutes) {
                rows.append(NightDetail(kind: .wrappedAt, answer: routeStartTime(left)))
            } else if let last = timed.last, last.0 != first.0, last.1 != first.1 {
                rows.append(NightDetail(kind: .wrappedAt, answer: routeStartTime(last.1)))
            }
        }
        return rows
    }

    /// The area most stops were in; the first of them on a tie. Nil when no stop has one.
    public static func neighbourhood(_ stops: [NightDetailStop]) -> String? {
        var counts: [String: Int] = [:]
        var order: [String] = []
        var shown: [String: String] = [:]
        for stop in stops {
            let area = trimmed(stop.area ?? "")
            guard !area.isEmpty else { continue }
            let key = area.lowercased()
            if counts[key] == nil { order.append(key); shown[key] = area }
            counts[key, default: 0] += 1
        }
        var best: String? = nil
        for key in order where best == nil || counts[key, default: 0] > counts[best!, default: 0] {
            best = key
        }
        return best.flatMap { shown[$0] }
    }

    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
}
