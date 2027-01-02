import Foundation

/// Made-up reservations for tests, screenshots and the Debug demo (docs/universe/reservations.md,
/// section 10). New York, January 2027, with the made-up people the plan screenshots already use.
/// The restaurants are places a person might book on the four sites. The partner bars are invented
/// (Juniper Room is the invented venue of docs/venue-pilot.md), so no real venue is ever shown as a
/// partner. Every number, link and name here is made up. Nothing here is read from anywhere.
public enum ReservationSeed {

    // MARK: The clock

    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        return calendar
    }()

    /// A time on a day of January 2027, in New York.
    public static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    /// The seed's "now": noon on Tuesday, January 12, with every table still ahead.
    public static let now = at(12, 12)

    // MARK: People

    /// The person whose phone it is. `store(viewer:)` gives the part to anyone.
    public static let you = "you"
    public static let yourName = "Ben"
    public static let sam = "Sam", ava = "Ava", jo = "Jo", leo = "Leo", noah = "Noah"

    // MARK: Plans

    /// "Thursday at Carbone": yours. Sam and Ava are in.
    public static let planCarbone = "seed-plan-carbone"
    public static let planCarboneTitle = "Thursday at Carbone"
    /// Noah's Saturday at Dante. You are on it, and so is Jo: the member's view.
    public static let planDante = "seed-plan-dante"
    /// The same plan after Noah moved the table, so both states can be drawn side by side.
    public static let planDanteMoved = "seed-plan-dante-moved"
    /// Sam's Wednesday at Bar Pisellino, whose table was cancelled. You and Leo are on it.
    public static let planPisellino = "seed-plan-pisellino"
    /// Yours: the night that stops at Juniper Room. Jo and Leo are in.
    public static let planJuniper = "seed-plan-juniper"

    /// Everyone on each plan (its owner and the people who are in), with `viewer` as "you".
    public static func members(viewer: String = you) -> [String: [String]] {
        [planCarbone: [viewer, sam, ava],
         planDante: [noah, viewer, jo],
         planDanteMoved: [noah, viewer, jo],
         planPisellino: [sam, viewer, leo],
         planJuniper: [viewer, jo, leo]]
    }

    // MARK: Venues

    public static let carbone = ReservationVenue(name: "Carbone", address: "181 Thompson St, New York, NY 10012",
                                                 area: "Greenwich Village", latitude: 40.7280, longitude: -74.0003,
                                                 providerSlug: "carbone")
    public static let gramercyTavern = ReservationVenue(name: "Gramercy Tavern", address: "42 E 20th St, New York, NY 10003",
                                                        area: "Flatiron", latitude: 40.7385, longitude: -73.9885,
                                                        providerSlug: "gramercy-tavern")
    public static let dante = ReservationVenue(name: "Dante", address: "79-81 MacDougal St, New York, NY 10012",
                                               area: "Greenwich Village", latitude: 40.7289, longitude: -74.0017,
                                               providerSlug: "dante", category: .drinks)
    public static let atomix = ReservationVenue(name: "Atomix", address: "104 E 30th St, New York, NY 10016",
                                                area: "NoMad", latitude: 40.7443, longitude: -73.9828,
                                                providerSlug: "atomix")
    public static let barPisellino = ReservationVenue(name: "Bar Pisellino", address: "52 Grove St, New York, NY 10014",
                                                      area: "West Village", latitude: 40.7331, longitude: -74.0030,
                                                      providerSlug: "bar-pisellino", category: .drinks)
    /// Invented, as in docs/venue-pilot.md.
    public static let juniperRoomVenue = ReservationVenue(name: "Juniper Room", area: "West Village",
                                                          latitude: 40.7336, longitude: -74.0027, category: .drinks)

    // MARK: Reservations

    /// Resy, Carbone, Thursday January 14 at 8:00 PM, for 4. Yours, on "Thursday at Carbone".
    public static func resy(viewer: String = you) -> Reservation {
        Reservation(id: "seed-resy", provider: .resy, venue: carbone, startsAt: at(14, 20), partySize: 4,
                    confirmation: ReservationConfirmation(number: "RESY-7H2K9Q",
                                                          manageURL: URL(string: "https://resy.com/account/reservations-and-notify?made-up=7H2K9Q"),
                                                          nameOnBooking: yourName, experience: "Dining Room"),
                    bookedBy: viewer, bookedByName: yourName, planId: planCarbone, updatedAt: at(2, 15, 4))
    }

    /// OpenTable, Gramercy Tavern, Friday January 15 at 7:30 PM, for 2. Yours, not on a plan yet.
    public static func openTable(viewer: String = you) -> Reservation {
        Reservation(id: "seed-opentable", provider: .openTable, venue: gramercyTavern, startsAt: at(15, 19, 30), partySize: 2,
                    confirmation: ReservationConfirmation(number: "2110045873",
                                                          manageURL: URL(string: "https://www.opentable.com/booking/view?made-up=2110045873"),
                                                          nameOnBooking: yourName),
                    notes: "A quiet table if there is one.",
                    bookedBy: viewer, bookedByName: yourName, updatedAt: at(3, 9, 30))
    }

    /// SevenRooms, Dante, Saturday January 16 at 9:15 PM, for 6. Noah booked it, and you are on his plan.
    public static let sevenRooms = Reservation(
        id: "seed-sevenrooms", provider: .sevenRooms, venue: dante, startsAt: at(16, 21, 15), partySize: 6,
        confirmation: ReservationConfirmation(number: "SR-48213",
                                              manageURL: URL(string: "https://www.sevenrooms.com/reservations/dante/made-up-48213"),
                                              nameOnBooking: noah),
        bookedBy: noah, bookedByName: noah, planId: planDante, updatedAt: at(4, 18))

    /// The same table after Noah moved it from 9:15 to 9:45 PM: a time change you haven't seen.
    public static let sevenRoomsMoved = Reservation(
        id: "seed-sevenrooms-moved", provider: .sevenRooms, venue: dante, startsAt: at(16, 21, 45), partySize: 6,
        confirmation: sevenRooms.confirmation, bookedBy: noah, bookedByName: noah, planId: planDanteMoved, revision: 2,
        lastChange: ReservationChange(kind: .time, from: at(16, 21, 15), to: at(16, 21, 45), at: at(11, 18), revision: 2),
        updatedAt: at(11, 18))

    /// Tock, Atomix, Saturday January 23 at 6:00 PM, for 2. Yours, prepaid, "Chef's Counter".
    public static func tock(viewer: String = you) -> Reservation {
        Reservation(id: "seed-tock", provider: .tock, venue: atomix, startsAt: at(23, 18), partySize: 2,
                    confirmation: ReservationConfirmation(number: "TK-318842",
                                                          manageURL: URL(string: "https://www.exploretock.com/atomix/made-up/318842"),
                                                          nameOnBooking: yourName, experience: "Chef's Counter", isPrepaid: true),
                    bookedBy: viewer, bookedByName: yourName, updatedAt: at(5, 11))
    }

    /// Resy, Bar Pisellino, Wednesday January 13 at 6:30 PM, for 3. Sam booked it, then cancelled.
    public static let cancelled = Reservation(
        id: "seed-cancelled", provider: .resy, venue: barPisellino, startsAt: at(13, 18, 30), partySize: 3,
        status: .cancelled(at: at(11, 10)), bookedBy: sam, bookedByName: sam, planId: planPisellino, revision: 2,
        lastChange: ReservationChange(kind: .cancelled, from: at(13, 18, 30), at: at(11, 10), revision: 2),
        updatedAt: at(11, 10))

    /// Lore, Juniper Room (invented), Thursday January 14 at 10:30 PM, for 6. Yours: the table a confirmed
    /// request makes. `request(_:)` is that request in each of its states.
    public static func lore(viewer: String = you) -> Reservation {
        Reservation(id: "seed-lore", provider: .lore, venue: juniperRoomVenue, startsAt: at(14, 22, 30), partySize: 6,
                    bookedBy: viewer, bookedByName: yourName, planId: planJuniper, updatedAt: at(12, 10, 40))
    }

    /// All seven rows, with `viewer` as "you".
    public static func reservations(viewer: String = you) -> [Reservation] {
        [resy(viewer: viewer), openTable(viewer: viewer), sevenRooms, sevenRoomsMoved, tock(viewer: viewer), cancelled,
         lore(viewer: viewer)]
    }

    /// What "you" have already seen: everything but Noah's move.
    public static func seen(viewer: String = you) -> [String: [String: Int]] {
        [sevenRooms.id: [viewer: 1], sevenRoomsMoved.id: [viewer: 1], cancelled.id: [viewer: 2]]
    }

    /// One store with every row and everyone on each plan, so any of the seed's people can look at it.
    /// `viewer` plays "you": pass a signed-in account's id to make the seed that person's. The store's
    /// clock is the seed's `now` unless another is given.
    public static func store(viewer: String = you, now: @escaping @Sendable () -> Date = { ReservationSeed.now }) -> InMemoryReservationStore {
        InMemoryReservationStore(reservations: reservations(viewer: viewer), members: members(viewer: viewer),
                                 seen: seen(viewer: viewer), now: now)
    }

    // MARK: What a connector might read

    /// A whole confirmation, as the Resy connector would read it: nothing missing.
    public static let parsedResy = ParsedReservation(
        provider: .resy, kind: .confirmed, venue: carbone,
        day: DateComponents(year: 2027, month: 1, day: 14), time: DateComponents(hour: 20, minute: 0), partySize: 4,
        confirmation: ReservationConfirmation(number: "RESY-7H2K9Q", nameOnBooking: yourName, experience: "Dining Room"),
        confidence: .exact)

    /// A bare venue link: the name is a guess from the link, and everything else is missing.
    public static let parsedBareLink = ParsedReservation(
        provider: .resy, kind: .confirmed,
        venue: ReservationVenue(name: "Bar Pisellino", providerSlug: "bar-pisellino"), confidence: .guess)

    // MARK: Partner bars (all invented)

    public static let juniperRoom = ReservablePartner(id: "seed-partner-juniper", name: "Juniper Room", area: "West Village",
                                                      latitude: 40.7336, longitude: -74.0027, takesRequests: true,
                                                      opensAt: 17 * 60, closesAt: 26 * 60, largestParty: 10)
    public static let lowTide = ReservablePartner(id: "seed-partner-low-tide", name: "Low Tide", area: "East Village",
                                                  latitude: 40.7265, longitude: -73.9838, takesRequests: true,
                                                  opensAt: 16 * 60, closesAt: 24 * 60, largestParty: 8)
    /// A partner that isn't taking requests: its page has only its links.
    public static let paperLantern = ReservablePartner(id: "seed-partner-paper-lantern", name: "Paper Lantern",
                                                       area: "Lower East Side", latitude: 40.7196, longitude: -73.9880,
                                                       takesRequests: false, opensAt: 18 * 60, closesAt: 26 * 60, largestParty: 6)
    public static let partners = [juniperRoom, lowTide, paperLantern]

    /// "West Village crawl, stop 2: Juniper Room, 9:30 to 10:15 PM", on Saturday January 16.
    public static let crawlSlot = ReservableSlot(id: "seed-slot-juniper", partnerId: juniperRoom.id,
                                                 label: "West Village crawl, stop 2", startsAt: at(16, 21, 30),
                                                 endsAt: at(16, 22, 15), largestParty: 8)

    // MARK: The request, in each of its states

    /// When the seed request was made: 10 AM on the seed's day.
    public static let requestedAt = at(12, 10)

    /// The request for Juniper Room at 10:30 PM on Thursday, for 6, as it stands in `status`, with the
    /// steps that got it there. The bar learns the first name and nothing else about who.
    public static func request(_ status: ReservationRequestStatus, viewer: String = you) -> ReservationRequest {
        let asked = at(14, 22, 30), other = at(14, 22, 45)
        var steps: [(ReservationRequestStatus, ReservationRequestRules.Side, Date, Date?)] = [(.requested, .guest, requestedAt, asked)]
        var offered: Date?, venueNote: String?
        switch status {
        case .requested: break
        case .confirmed: steps.append((.confirmed, .venue, at(12, 10, 40), asked))
        case .alternateOffered:
            steps.append((.alternateOffered, .venue, at(12, 10, 40), other))
            offered = other
            venueNote = "The back booth is free then."
        case .cantDo:
            steps.append((.cantDo, .venue, at(12, 10, 40), nil))
            venueNote = "A full house on Thursday."
        case .withdrawn: steps.append((.withdrawn, .guest, at(12, 11), nil))
        case .cancelledByVenue:
            steps.append((.confirmed, .venue, at(12, 10, 40), asked))
            steps.append((.cancelledByVenue, .venue, at(12, 11, 30), nil))
            venueNote = "A private event came in. Sorry."
        case .expired: steps.append((.expired, .clock, at(13, 10), nil))
        }
        let history = steps.enumerated().map { i, step in
            ReservationRequestEvent(status: step.0, side: step.1, at: step.2, revision: i + 1, time: step.3,
                                    partySize: step.0 == .requested ? 6 : nil)
        }
        return ReservationRequest(id: "seed-request-juniper", partnerId: juniperRoom.id, planId: planJuniper,
                                  requestedBy: viewer, firstName: yourName, partySize: 6, requestedFor: asked,
                                  offered: offered, note: "A birthday, nothing fancy.", venueNote: venueNote,
                                  status: status, history: history, revision: history.count,
                                  // 24 hours after it was made, which here comes before 2 hours ahead of the table.
                                  expiresAt: requestedAt.addingTimeInterval(24 * 3600),
                                  // Confirmed: the table that stands (`seed-lore`).
                                  confirmedFor: status == .confirmed ? asked : nil,
                                  confirmedParty: status == .confirmed ? 6 : nil)
    }

    /// A request for the crawl's set time at Juniper Room, just made.
    public static func slotRequest(viewer: String = you) -> ReservationRequest {
        ReservationRequest(id: "seed-request-slot", partnerId: juniperRoom.id, slotId: crawlSlot.id, requestedBy: viewer,
                           firstName: yourName, partySize: 8, requestedFor: crawlSlot.startsAt,
                           history: [ReservationRequestEvent(status: .requested, side: .guest, at: requestedAt, revision: 1,
                                                             time: crawlSlot.startsAt, partySize: 8)],
                           expiresAt: requestedAt.addingTimeInterval(24 * 3600))
    }

    /// Every set time there is: the one crawl stop.
    public static let slots = [crawlSlot]

    /// One request store with the invented bars, the crawl's set time and whatever requests are handed
    /// in, on the seed's calendar. Guest and bar act on it together, as they do in the Debug demo.
    public static func requestStore(_ requests: [ReservationRequest] = []) -> InMemoryReservationRequestStore {
        InMemoryReservationRequestStore(partners: partners, slots: slots, requests: requests, calendar: calendar)
    }

    /// The night that stops at Juniper Room, as a plan's stops: the bar itself, on the map where the bar is.
    public static let juniperStop = InviteStop(name: juniperRoom.name, at: at(14, 22, 30), area: juniperRoom.area,
                                               latitude: juniperRoom.latitude, longitude: juniperRoom.longitude,
                                               category: .drinks)
}

/// The rule every reservation screenshot screen's name follows, so the parts that add screens side by
/// side stay in step: it starts with `reservation-`, it is there once, and it has its `-dark` twin.
public enum ReservationShotNames {
    public static let prefix = "reservation-"
    public static let dark = "-dark"

    /// What is wrong with a list of screen names, one line each. Empty when nothing is.
    public static func problems(in screens: [String]) -> [String] {
        var out: [String] = []
        var counts: [String: Int] = [:]
        for name in screens { counts[name, default: 0] += 1 }
        for name in counts.keys.sorted() {
            let base = name.hasSuffix(dark) ? String(name.dropLast(dark.count)) : name
            if !name.hasPrefix(prefix) || base.count <= prefix.count {
                out.append("\(name): a reservation screen's name starts with \(prefix)")
            }
            if !name.allSatisfy({ ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "-" }) {
                out.append("\(name): lowercase letters, digits and hyphens only")
            }
            if (counts[name] ?? 0) > 1 { out.append("\(name): listed \(counts[name] ?? 0) times") }
            if name.hasSuffix(dark) {
                if counts[base] == nil { out.append("\(name): no light screen called \(base)") }
            } else if counts[name + dark] == nil {
                out.append("\(name): no \(name + dark)")
            }
        }
        return out
    }
}
