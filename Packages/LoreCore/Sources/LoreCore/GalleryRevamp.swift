import Foundation

// The Gallery tab's pure pieces (Launch 1.1, Option A): the photos grouped by month under small
// lowercase labels, the grid's column math, and the full-screen viewer's counter, caption and
// link to the parent night. Foundation only, so GalleryRevampTests can check every rule.
//
// The gallery only ever shows what `profileGallery` was given (nights the viewer can already
// read), so nothing here adds a photo: it drops, orders and words what is there.

// MARK: - Sections

/// One month of the gallery: its photos, newest night first, under "december 2026".
public struct GallerySection: Equatable, Identifiable, Sendable {
    /// "2026-12", or `GalleryLayout.undatedKey` for photos whose night has no readable date.
    public let id: String
    /// "December 2026" (the label lowercases it), or "Undated".
    public let title: String
    public let photos: [GalleryPhoto]

    /// How many different nights the month's photos are from.
    public var nightCount: Int { Set(photos.map(\.nightId)).count }

    /// The label's trailing count: "14 photos".
    public var countLabel: String { GalleryLayout.photoCount(photos.count) }

    /// What VoiceOver reads for the label: "December 2026, 14 photos".
    public var spoken: String { "\(title), \(countLabel)" }
}

/// The words under a photo in the full-screen viewer.
public struct GalleryCaption: Equatable, Sendable {
    /// The night's name, or "A night" when it has none.
    public let title: String
    /// "Sat, Dec 12, 2026", then the photo's place among its night's when there are several:
    /// "Sat, Dec 12, 2026 · 2 of 5". Empty when the night has no date and one photo.
    public let detail: String
    /// What VoiceOver reads for the whole caption.
    public let spoken: String
}

public enum GalleryLayout {

    // MARK: Photos

    /// The photos as given, without blank links and with each link once (the first one wins).
    /// `profileGallery` already does both; this keeps the grid's ids unique for any other caller.
    public static func deduped(_ photos: [GalleryPhoto]) -> [GalleryPhoto] {
        var seen = Set<String>()
        return photos.filter { photo in
            let url = photo.url.trimmingCharacters(in: .whitespacesAndNewlines)
            return !url.isEmpty && seen.insert(photo.url).inserted
        }
    }

    // MARK: Sections

    public static let undatedKey = "undated"
    public static let undatedTitle = "Undated"

    /// "2026-12" for a stored "2026-12-09"; nil for anything that isn't a real stored date.
    public static func monthKey(_ date: String) -> String? {
        guard date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
              storedDayDate(date, timeZone: utc) != nil else { return nil }
        return String(date.prefix(7))
    }

    /// "December 2026" for "2026-12", in `locale`'s language. Read in the Gregorian calendar, like
    /// every stored date. Anything else comes back unchanged.
    public static func monthTitle(_ key: String, locale: Locale = .current) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard key.range(of: #"^\d{4}-\d{2}$"#, options: .regularExpression) != nil, parts.count == 2,
              (1...12).contains(parts[1]) else { return key }
        var comps = DateComponents()
        comps.year = parts[0]; comps.month = parts[1]; comps.day = 1
        let calendar = storedDayCalendar(timeZone: utc)
        guard let date = calendar.date(from: comps) else { return key }
        let f = DateFormatter()
        f.locale = locale   // set before `calendar`: a new locale resets it
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return f.string(from: date)
    }

    /// The gallery by month, in the order the months first appear (newest first, as
    /// `profileGallery` orders the nights), each month's photos in the order given. A month
    /// that shows up again later joins its first section, so a section's id is never repeated.
    /// Photos from a night with no readable date go last, under "Undated".
    public static func sections(_ photos: [GalleryPhoto], locale: Locale = .current) -> [GallerySection] {
        var order: [String] = []
        var grouped: [String: [GalleryPhoto]] = [:]
        // One date check per night's date, not per photo.
        var keys: [String: String] = [:]
        for photo in deduped(photos) {
            let key: String
            if let known = keys[photo.date] {
                key = known
            } else {
                key = monthKey(photo.date) ?? undatedKey
                keys[photo.date] = key
            }
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(photo)
        }
        let dated = order.filter { $0 != undatedKey }
        let ordered = grouped[undatedKey] == nil ? dated : dated + [undatedKey]
        return ordered.map { key in
            GallerySection(id: key,
                           title: key == undatedKey ? undatedTitle : monthTitle(key, locale: locale),
                           photos: grouped[key] ?? [])
        }
    }

    /// The sections' photos in the order the grid draws them: what the viewer pages through.
    public static func flattened(_ sections: [GallerySection]) -> [GalleryPhoto] {
        sections.flatMap(\.photos)
    }

    /// Whether the month labels are worth drawing: with one dated month they'd only repeat the
    /// line over the grid.
    public static func showsSectionLabels(_ sections: [GallerySection]) -> Bool {
        sections.count > 1
    }

    /// "1 photo", "14 photos".
    public static func photoCount(_ count: Int) -> String {
        count == 1 ? "1 photo" : "\(max(0, count)) photos"
    }

    // MARK: Grid

    /// The gap between two photos, and the grid's distance from the screen's edge (the night
    /// cards' `SpruceCard.screenEdge`), in points.
    public static let spacing: Double = 3
    public static let screenEdge: Double = SpruceCard.screenEdge
    /// A photo's corner radius: subtle, so the grid still reads as one sheet of photos.
    public static let cornerRadius: Double = 8
    /// Grey squares drawn while the photos load.
    public static let placeholderRows = 3

    /// Three photos to a row; two at the accessibility text sizes, so each is a bigger target.
    public static func columns(accessibilitySize: Bool) -> Int { accessibilitySize ? 2 : 3 }

    /// A square photo's side in a grid `width` points wide (the screen, before `edge`).
    public static func tileSide(width: Double, columns: Int, spacing: Double = spacing,
                                edge: Double = screenEdge) -> Double {
        guard width.isFinite, columns > 0 else { return 0 }
        let room = width - 2 * edge - spacing * Double(columns - 1)
        return max(0, room / Double(columns))
    }

    public static func placeholderCount(columns: Int) -> Int { max(0, columns) * placeholderRows }

    // MARK: Viewer

    /// `index` kept inside `0..<count` (0 when there are no photos).
    public static func clampedIndex(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index, 0), count - 1)
    }

    /// Whether the viewer draws `page`'s photo while it stands on `current`: that page and the
    /// one on each side, so a long gallery never holds more than three full photos at once.
    public static func loadsPage(_ page: Int, current: Int) -> Bool {
        abs(page - current) <= 1
    }

    /// Where the viewer opens for a tapped photo: its place in `photos`, or the start.
    public static func startIndex(of photo: GalleryPhoto, in photos: [GalleryPhoto]) -> Int {
        photos.firstIndex { $0.url == photo.url } ?? 0
    }

    /// The viewer's counter: "3 of 128". Nil with no photos.
    public static func position(index: Int, count: Int) -> String? {
        guard count > 0 else { return nil }
        return "\(clampedIndex(index, count: count) + 1) of \(count)"
    }

    /// The photo's place among its own night's photos, and how many that night has: (2, 5).
    public static func nightPosition(at index: Int, in photos: [GalleryPhoto]) -> (position: Int, total: Int)? {
        guard photos.indices.contains(index) else { return nil }
        let night = photos[index].nightId
        let same = photos.indices.filter { photos[$0].nightId == night }
        guard let place = same.firstIndex(of: index) else { return nil }
        return (place + 1, same.count)
    }

    public static let untitledNight = "A night"

    /// The night's name as the caption shows it.
    public static func nightTitle(_ photo: GalleryPhoto) -> String {
        let title = photo.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? untitledNight : title
    }

    /// "Sat, Dec 12, 2026" for a stored date; "" for anything else.
    public static func dateLine(_ date: String, locale: Locale = .current) -> String {
        guard monthKey(date) != nil else { return "" }
        let parts = date.split(separator: "-").compactMap { Int($0) }
        var comps = DateComponents()
        comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
        let calendar = storedDayCalendar(timeZone: utc)
        guard let day = calendar.date(from: comps) else { return "" }
        let f = DateFormatter()
        f.locale = locale   // set before `calendar`: a new locale resets it
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("EEEMMMdyyyy")
        return f.string(from: day)
    }

    /// The viewer's caption for the photo at `index`. Nil when `index` is out of range.
    public static func caption(at index: Int, in photos: [GalleryPhoto],
                               locale: Locale = .current) -> GalleryCaption? {
        guard photos.indices.contains(index) else { return nil }
        let photo = photos[index]
        let title = nightTitle(photo)
        let date = dateLine(photo.date, locale: locale)
        var parts = date.isEmpty ? [] : [date]
        var spoken = date.isEmpty ? title : "\(title), \(date)"
        if let place = nightPosition(at: index, in: photos), place.total > 1 {
            parts.append("\(place.position) of \(place.total)")
            spoken += ", photo \(place.position) of \(place.total) from this night"
        }
        return GalleryCaption(title: title, detail: parts.joined(separator: " \u{00B7} "), spoken: spoken)
    }

    /// A grid photo for VoiceOver: "Photo from WV Holiday Bar Crawl, Dec 12, 2026".
    public static func spokenLabel(_ photo: GalleryPhoto, locale: Locale = .current) -> String {
        let date = photo.date.isEmpty ? "" : ", \(formatShareCardDate(photo.date, locale: locale))"
        let title = photo.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Photo from \(title.isEmpty ? "a night" : title)\(date)"
    }

    /// The link from a photo to its night. Only for a photo that knows its night.
    public static let nightLinkTitle = "See the night"

    public static func showsNightLink(_ photo: GalleryPhoto) -> Bool {
        !photo.nightId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Stored dates are plain days: read them in UTC so a month never shifts with the phone's zone.
    private static var utc: TimeZone { TimeZone(identifier: "UTC") ?? .current }
}
