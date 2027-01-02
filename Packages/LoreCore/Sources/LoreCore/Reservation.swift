import Foundation

// Reservations (universe/reservations, docs/universe/reservations.md). Not for 1.1: every entry point
// is behind a `LaunchFlags.reservation…` switch that is off in every build. This file is the models
// the rest of the feature is built on. Nothing here talks to a network or a database.

// MARK: - Flags, as a value

/// The four reservation switches as one value. `LaunchFlags` are constants, so a test can't flip them:
/// models, view modifiers and rules take `flags: ReservationFlags = .launch`, and tests pass `.allOn`
/// or `.allOff`.
public struct ReservationFlags: Equatable, Sendable {
    /// `LaunchFlags.reservationImport`
    public var importing: Bool
    /// `LaunchFlags.reservationOnPlans`
    public var onPlans: Bool
    /// `LaunchFlags.reservationReminders`
    public var reminders: Bool
    /// `LaunchFlags.reservationRequests`
    public var requests: Bool

    public init(importing: Bool, onPlans: Bool, reminders: Bool, requests: Bool) {
        self.importing = importing
        self.onPlans = onPlans
        self.reminders = reminders
        self.requests = requests
    }

    /// What this build ships with.
    public static let launch = ReservationFlags(importing: LaunchFlags.reservationImport,
                                                onPlans: LaunchFlags.reservationOnPlans,
                                                reminders: LaunchFlags.reservationReminders,
                                                requests: LaunchFlags.reservationRequests)
    public static let allOn = ReservationFlags(importing: true, onPlans: true, reminders: true, requests: true)
    public static let allOff = ReservationFlags(importing: false, onPlans: false, reminders: false, requests: false)

    public var any: Bool { importing || onPlans || reminders || requests }
}

// MARK: - Where it was booked

public enum ReservationProvider: String, Codable, CaseIterable, Sendable {
    case resy, openTable = "opentable", sevenRooms = "sevenrooms", tock, lore

    /// "Resy", "OpenTable", "SevenRooms", "Tock", "Lore".
    public var name: String { ReservationCopy.name(of: self) }

    /// The hosts a manage link may be on. A link anywhere else is dropped (`ReservationRules.manageURL`).
    /// A Lore reservation has no manage link.
    public var linkHosts: [String] {
        switch self {
        case .resy: return ["resy.com"]
        case .openTable:
            return ["opentable.com", "opentable.co.uk", "opentable.ca", "opentable.com.au", "opentable.de",
                    "opentable.ie", "opentable.es", "opentable.it", "opentable.nl", "opentable.jp", "opentable.com.mx"]
        case .sevenRooms: return ["sevenrooms.com"]
        case .tock: return ["exploretock.com"]
        case .lore: return []
        }
    }

    /// True when `host` is one of the site's own, or a subdomain of one ("www.resy.com").
    public func owns(host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return linkHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

// MARK: - The venue

public struct ReservationVenue: Equatable, Codable, Sendable {
    public var name: String
    public var address: String?
    public var area: String?
    public var latitude: Double?
    public var longitude: Double?
    /// "carbone", from a link.
    public var providerSlug: String?
    /// `.dinner` for the four sites unless the text says otherwise.
    public var category: Category

    public init(name: String, address: String? = nil, area: String? = nil, latitude: Double? = nil,
                longitude: Double? = nil, providerSlug: String? = nil, category: Category = .dinner) {
        self.name = name
        self.address = address
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
        self.providerSlug = providerSlug
        self.category = category
    }
}

// MARK: - Confirmation details

/// What the confirmation says beyond where and when. The number, the manage link and the name on the
/// booking are only ever on the booker's phone (decision D3): `forGroup` is what anyone else gets.
public struct ReservationConfirmation: Equatable, Codable, Sendable {
    public var number: String?
    public var manageURL: URL?
    public var nameOnBooking: String?
    /// "Dining Room", "Chef's Counter".
    public var experience: String?
    public var isPrepaid: Bool

    public init(number: String? = nil, manageURL: URL? = nil, nameOnBooking: String? = nil,
                experience: String? = nil, isPrepaid: Bool = false) {
        self.number = number
        self.manageURL = manageURL
        self.nameOnBooking = nameOnBooking
        self.experience = experience
        self.isPrepaid = isPrepaid
    }

    /// Nothing at all.
    public static let none = ReservationConfirmation()

    /// True while it holds something only the booker may have: the number, the manage link or the name.
    public var hasPrivateDetails: Bool { number != nil || manageURL != nil || nameOnBooking != nil }

    /// What the group may see: the seating ("Chef's Counter") and whether it is prepaid, which are facts
    /// about the table and are in the draft schema. Never the number, the manage link or the name.
    public var forGroup: ReservationConfirmation {
        ReservationConfirmation(experience: experience, isPrepaid: isPrepaid)
    }
}

// MARK: - What a connector read

/// What a connector read. Any part can be missing; `missing` is what the review page asks for.
public struct ParsedReservation: Equatable, Sendable {
    public enum Kind: String, Sendable { case confirmed, changed, cancelled, reminder }
    public enum Field: String, CaseIterable, Sendable { case venue, day, time, partySize }
    public enum Confidence: Int, Comparable, Sendable {
        case guess, likely, exact
        public static func < (a: Confidence, b: Confidence) -> Bool { a.rawValue < b.rawValue }
    }

    public var provider: ReservationProvider
    public var kind: Kind
    public var venue: ReservationVenue?
    /// Year, month and day on the venue's wall clock.
    public var day: DateComponents?
    /// Hour and minute on the venue's wall clock.
    public var time: DateComponents?
    public var partySize: Int?
    public var confirmation: ReservationConfirmation
    public var notes: String?
    public var confidence: Confidence

    public init(provider: ReservationProvider, kind: Kind = .confirmed, venue: ReservationVenue? = nil,
                day: DateComponents? = nil, time: DateComponents? = nil, partySize: Int? = nil,
                confirmation: ReservationConfirmation = .none, notes: String? = nil,
                confidence: Confidence = .likely) {
        self.provider = provider
        self.kind = kind
        self.venue = venue
        self.day = day
        self.time = time
        self.partySize = partySize
        self.confirmation = confirmation
        self.notes = notes
        self.confidence = confidence
    }

    /// What couldn't be read, for the review page to ask for.
    public var missing: Set<Field> {
        var out: Set<Field> = []
        if (venue?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty { out.insert(.venue) }
        if day?.year == nil || day?.month == nil || day?.day == nil { out.insert(.day) }
        if time?.hour == nil { out.insert(.time) }
        if partySize == nil { out.insert(.partySize) }
        return out
    }

    /// When the table is, with the wall-clock day and time read in `calendar`. Nil while either is
    /// missing, and for a day that doesn't exist (February 30).
    public func startsAt(calendar: Calendar) -> Date? {
        guard let year = day?.year, let month = day?.month, let dayOfMonth = day?.day, let hour = time?.hour else { return nil }
        let minute = time?.minute ?? 0
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = dayOfMonth
        parts.hour = hour
        parts.minute = minute
        guard let date = calendar.date(from: parts) else { return nil }
        // `date(from:)` rolls February 30 into March. That isn't the day the mail said.
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == dayOfMonth else { return nil }
        return date
    }
}

// MARK: - A kept reservation

public enum ReservationStatus: Equatable, Codable, Sendable {
    case booked
    case cancelled(at: Date)
    case logged(nightId: String)

    public var isBooked: Bool { self == .booked }
    public var isCancelled: Bool { if case .cancelled = self { return true } else { return false } }
    public var isLogged: Bool { if case .logged = self { return true } else { return false } }
}

/// What last changed, so a plan's page can say "Moved to 8:30 PM" once to each person.
public struct ReservationChange: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case time, partySize, cancelled }
    public var kind: Kind
    public var from: Date?
    public var to: Date?
    public var fromParty: Int?
    public var toParty: Int?
    public var at: Date
    /// The reservation's revision after this change.
    public var revision: Int

    public init(kind: Kind, from: Date? = nil, to: Date? = nil, fromParty: Int? = nil, toParty: Int? = nil,
                at: Date, revision: Int) {
        self.kind = kind
        self.from = from
        self.to = to
        self.fromParty = fromParty
        self.toParty = toParty
        self.at = at
        self.revision = revision
    }
}

public struct Reservation: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var provider: ReservationProvider
    public var venue: ReservationVenue
    public var startsAt: Date
    /// 1...`ReservationRules.maxParty`.
    public var partySize: Int
    public var confirmation: ReservationConfirmation
    /// At most `ReservationRules.maxNotes` characters.
    public var notes: String?
    public var status: ReservationStatus
    /// The booker's user id.
    public var bookedBy: String
    public var bookedByName: String?
    /// `night_plans.id` once it is on a plan.
    public var planId: String?
    /// Goes up with every change. Starts at 1.
    public var revision: Int
    public var lastChange: ReservationChange?
    public var updatedAt: Date

    public init(id: String, provider: ReservationProvider, venue: ReservationVenue, startsAt: Date, partySize: Int,
                confirmation: ReservationConfirmation = .none, notes: String? = nil, status: ReservationStatus = .booked,
                bookedBy: String, bookedByName: String? = nil, planId: String? = nil, revision: Int = 1,
                lastChange: ReservationChange? = nil, updatedAt: Date) {
        self.id = id
        self.provider = provider
        self.venue = venue
        self.startsAt = startsAt
        self.partySize = partySize
        self.confirmation = confirmation
        self.notes = notes
        self.status = status
        self.bookedBy = bookedBy
        self.bookedByName = bookedByName
        self.planId = planId
        self.revision = revision
        self.lastChange = lastChange
        self.updatedAt = updatedAt
    }

    /// The evening is behind us: 12 hours after it starts, as `PlanInvite.isOver`.
    public func isOver(now: Date) -> Bool { now >= startsAt.addingTimeInterval(ReservationRules.overAfter) }
}

// MARK: - Limits and validation

public enum ReservationRules {
    public static let maxParty = 50
    public static let maxNotes = 280
    /// A venue's name, as `venues.name` on the server.
    public static let maxVenueName = 120
    public static let maxAddress = 200
    /// A confirmation number, a name on a booking, a seating type.
    public static let maxDetail = 80
    /// A reservation can be kept from a day after it started...
    public static let earliestStart: TimeInterval = -86_400
    /// ...to a year ahead.
    public static let latestStart: TimeInterval = 365 * 86_400
    /// A reservation is over 12 hours after it starts, as a plan is.
    public static let overAfter: TimeInterval = 12 * 3600

    public enum Problem: String, CaseIterable, Sendable {
        case id, venue, partySize, notes, start, booker, place, manageLink, revision
    }

    public static func isValidParty(_ size: Int) -> Bool { (1...maxParty).contains(size) }

    /// True when a table at `startsAt` can be kept at `now`: from a day ago to a year ahead.
    public static func isValidStart(_ startsAt: Date, now: Date) -> Bool {
        let away = startsAt.timeIntervalSince(now)
        return away >= earliestStart && away <= latestStart
    }

    /// Everything wrong with `reservation`, except when it is: see `isValidStart`.
    public static func problems(_ reservation: Reservation) -> Set<Problem> {
        var out: Set<Problem> = []
        if reservation.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.insert(.id) }
        let name = reservation.venue.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.count > maxVenueName { out.insert(.venue) }
        if !isValidParty(reservation.partySize) { out.insert(.partySize) }
        if (reservation.notes?.count ?? 0) > maxNotes { out.insert(.notes) }
        if reservation.bookedBy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.insert(.booker) }
        if let latitude = reservation.venue.latitude, !(-90...90).contains(latitude) { out.insert(.place) }
        if let longitude = reservation.venue.longitude, !(-180...180).contains(longitude) { out.insert(.place) }
        if (reservation.venue.latitude == nil) != (reservation.venue.longitude == nil) { out.insert(.place) }
        if let link = reservation.confirmation.manageURL, manageURL(link, for: reservation.provider) == nil {
            out.insert(.manageLink)
        }
        if reservation.revision < 1 { out.insert(.revision) }
        return out
    }

    /// True when `reservation` can be saved at `now`.
    public static func isValid(_ reservation: Reservation, now: Date) -> Bool {
        problems(reservation).isEmpty && isValidStart(reservation.startsAt, now: now)
    }

    /// A manage link is kept only when it is `https` and on one of the site's own hosts. Anything else
    /// is dropped: a link from a mail can be anybody's.
    public static func manageURL(_ url: URL?, for provider: ReservationProvider) -> URL? {
        guard let url, url.scheme?.lowercased() == "https", provider.owns(host: url.host),
              url.user == nil, url.password == nil, url.absoluteString.count <= 2_000 else { return nil }
        return url
    }

    /// Notes as they are kept: trimmed, nil when empty, cut to `maxNotes` characters.
    public static func notes(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(maxNotes))
    }
}
