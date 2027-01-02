import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): one made-up world for tests, screenshots and a walk
// through on a simulator. docs/universe/bar-crawls.md, section 5.5.
//
// The crawls have fixed dates in January 2027, in New York. The clock the caller passes in decides
// how far along the world is: before Saturday the 16th it reads as "next Saturday"; at 9:40 that
// evening the first crawl is at stop 2 of 4; the next morning it's over, with its photos and takes.
// The same clock always gives the same world.
//
// People are the repo's own demo cast, with ids in the demo range. Plain stops reuse the places the
// repo's demos already name, at rough spots. Host and partner bars are invented, since a "Hosted by"
// or "Partner" mark on a real bar would claim a deal that doesn't exist.
public enum CrawlSeed {

    // MARK: The clock

    public static let timeZoneId = "America/New_York"
    public static var timeZone: TimeZone { TimeZone(identifier: timeZoneId) ?? .gmt }
    public static var calendar: Calendar { storedDayCalendar(timeZone: timeZone) }

    /// A time in New York. January 2027 unless it says otherwise.
    public static func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 1, year: Int = 2027) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    /// The clocks the three states are for.
    public enum Moment: CaseIterable, Sendable {
        /// Saturday Jan 9, 3 PM: the first crawl is "next Saturday".
        case weekBefore
        /// Saturday Jan 16, 9:40 PM: the first crawl is at Dante, stop 2 of 4.
        case atStopTwo
        /// Sunday Jan 17, 10:30 AM: the morning after.
        case morningAfter

        public var date: Date {
            switch self {
            case .weekBefore: return CrawlSeed.at(9, 15)
            case .atStopTwo: return CrawlSeed.at(16, 21, 40)
            case .morningAfter: return CrawlSeed.at(17, 10, 30)
            }
        }
    }

    // MARK: People

    private static func id(_ kind: String, _ n: Int) -> String {
        let hex = String(n, radix: 16)
        return "0de00000-0000-4000-8000-\(kind)" + String(repeating: "0", count: 8 - hex.count) + hex
    }

    private static func person(_ n: Int, _ name: String, _ username: String) -> CrawlPerson {
        let personId = id("c0a1", n)
        return CrawlPerson(id: personId, userId: personId, name: name, username: username)
    }

    public static let noah = person(1, "Noah", "noah")
    public static let sam = person(2, "Sam Okafor", "samokafor")
    public static let ava = person(3, "Ava", "ava")
    public static let jo = person(4, "Jo", "jo")
    public static let leo = person(5, "Leo", "leo")
    public static let maya = person(6, "Maya", "maya")
    public static let jordan = person(7, "Jordan Lee", "jordanlee")
    public static let nia = person(8, "Nia Brooks", "niabrooks")
    public static let theo = person(9, "Theo", "theo")
    public static let dev = person(10, "Dev", "dev")
    public static let jess = person(11, "Jess Rivera", "jessrivera")
    public static let dana = person(12, "Dana Cruz", "danacruz")
    public static let morgan = person(13, "Morgan Vale", "morganvale")
    public static let ben = person(14, "Ben", "ben")

    public static let people = [noah, sam, ava, jo, leo, maya, jordan, nia, theo, dev, jess, dana, morgan, ben]

    /// Whose phone the walk through is on.
    public static let me = noah

    // MARK: Bars

    private static func venue(_ n: Int, _ name: String, _ latitude: Double, _ longitude: Double) -> CrawlVenue {
        CrawlVenue(id: id("c0a2", n), name: name, area: "West Village", latitude: latitude, longitude: longitude)
    }

    // Invented, all five.
    public static let juniperRoom = venue(1, "Juniper Room", 40.7338, -74.0021)
    public static let theLantern = venue(2, "The Lantern", 40.7316, -74.0009)
    public static let halfMoonSocial = venue(3, "Half Moon Social", 40.7301, -74.0041)
    public static let velvetAnchor = venue(4, "Velvet Anchor", 40.7322, -74.0066)
    public static let nightHeron = venue(5, "Night Heron", 40.7349, -74.0052)

    public static let venues = [juniperRoom, theLantern, halfMoonSocial, velvetAnchor, nightHeron]

    private static func place(_ name: String, _ area: String, _ latitude: Double, _ longitude: Double,
                              _ category: Category = .drinks) -> CrawlPlace {
        CrawlPlace(name: name, area: area, latitude: latitude, longitude: longitude, category: category)
    }

    // The demos' own places, at rough spots.
    public static let barPisellino = place("Bar Pisellino", "West Village", 40.7330, -74.0034)
    public static let dante = place("Dante", "West Village", 40.7352, -74.0060)
    public static let employeesOnly = place("Employees Only", "West Village", 40.7325, -74.0075)
    public static let smalls = place("Smalls", "West Village", 40.7346, -74.0027, .activity)
    public static let viaCarota = place("Via Carota", "West Village", 40.7331, -74.0036, .dinner)
    static let joesPub = place("Joe's Pub", "East Village", 40.7290, -73.9917, .activity)
    static let veselka = place("Veselka", "East Village", 40.7290, -73.9871, .dinner)
    static let deathAndCo = place("Death & Co", "East Village", 40.7260, -73.9846)
    static let amorYAmargo = place("Amor y Amargo", "East Village", 40.7262, -73.9840)
    static let pleaseDontTell = place("Please Don't Tell", "East Village", 40.7271, -73.9838)
    static let lucien = place("Lucien", "East Village", 40.7233, -73.9882, .dinner)
    static let doubleChickenPlease = place("Double Chicken Please", "Lower East Side", 40.7197, -73.9903)
    static let attaboy = place("Attaboy", "Lower East Side", 40.7190, -73.9913)

    // MARK: Crawl ids and link codes

    public static let westVillageId = id("c0a3", 1)
    public static let juniperId = id("c0a3", 2)
    public static let birthdayId = id("c0a3", 3)
    public static let eightStopId = id("c0a3", 4)

    /// `crawl.html?t=0a0a…`: the link the plan's hand test opens.
    public static let westVillageToken = String(repeating: "0a", count: 16)
    public static let juniperToken = String(repeating: "0b", count: 16)
    public static let birthdayToken = String(repeating: "0c", count: 16)
    public static let eightStopToken = String(repeating: "0d", count: 16)
    /// The partner bars' own link codes on Juniper Room's crawl.
    public static let lanternSlotToken = String(repeating: "1a", count: 16)
    public static let halfMoonSlotToken = String(repeating: "1b", count: 16)

    // MARK: The crawls

    private static func stops(_ rows: [(CrawlPlace, Date, CrawlPartnerSlot?)]) -> [CrawlStop] {
        rows.enumerated().map { i, row in CrawlStop(id: "s\(i + 1)", place: row.0, arrivesAt: row.1, partner: row.2) }
    }

    private static func plan(id: String, token: String, name: String, look: PlanLook, host: CrawlHost, organizer: CrawlPerson,
                             stops: [CrawlStop], access: CrawlAccess = .link, spotCap: Int? = nil, createdAt: Date) -> CrawlPlan {
        CrawlPlan(id: id, token: token, name: name, startsAt: stops.first?.arrivesAt ?? createdAt, timeZoneId: timeZoneId,
                  look: look, host: host, organizerId: organizer.id, stops: stops,
                  legs: (try? GridWalkEstimator.legs(between: stops)) ?? [], access: access, spotCap: spotCap,
                  asks21: true, createdAt: createdAt)
    }

    /// West Village Winter Crawl: Sat Jan 16 2027, 8 PM. Noah hosts. Whoever has the link, no cap.
    /// The plain case; the one with a night (stop 2 of 4) and a morning after.
    public static let westVillage = plan(
        id: westVillageId, token: westVillageToken, name: "West Village Winter Crawl", look: .midnight,
        host: .person(noah), organizer: noah,
        stops: stops([(barPisellino, at(16, 20), nil), (dante, at(16, 21, 15), nil),
                      (employeesOnly, at(16, 22, 30), nil), (smalls, at(16, 23, 45), nil)]),
        createdAt: at(8, 18))

    /// Juniper Room's Thursday Crawl: Thu Jan 21 2027, 7 PM. A bar hosts; Noah speaks for it. Room
    /// for 12: 12 going, 2 waiting. The Lantern has confirmed; Half Moon Social has only been asked.
    public static let juniper = plan(
        id: juniperId, token: juniperToken, name: "Juniper Room's Thursday Crawl", look: .ember,
        host: .bar(juniperRoom), organizer: noah,
        stops: stops([
            (juniperRoom.place, at(21, 19), nil),
            (theLantern.place, at(21, 20, 10),
             CrawlPartnerSlot(venue: theLantern, token: lanternSlotToken, status: .confirmed, confirmedAt: at(12, 16, 5))),
            (halfMoonSocial.place, at(21, 21, 20),
             CrawlPartnerSlot(venue: halfMoonSocial, token: halfMoonSlotToken, status: .asked)),
            (velvetAnchor.place, at(21, 22, 30), nil),
            (nightHeron.place, at(21, 23, 40), nil),
        ]),
        spotCap: 12, createdAt: at(10, 12))

    /// Jo's Birthday Crawl: Fri Jan 29 2027, 8:30 PM. Ask to join. Room for 8: 5 going, 2 asked.
    public static let birthday = plan(
        id: birthdayId, token: birthdayToken, name: "Jo's Birthday Crawl", look: .dusk,
        host: .person(jo), organizer: jo,
        stops: stops([(viaCarota, at(29, 20, 30), nil), (dante, at(29, 21, 45), nil), (smalls, at(29, 23), nil)]),
        access: .approval, spotCap: 8, createdAt: at(11, 9, 30))

    /// The limit: eight bars, Sat Feb 6 2027, 6 PM, each time a usual stay and the walk after the one before.
    public static let eightStop: CrawlPlan = {
        let places = [joesPub, veselka, pleaseDontTell, deathAndCo, amorYAmargo, lucien, doubleChickenPlease, attaboy]
        let start = at(6, 18, month: 2)
        let untimed = stops(places.map { ($0, start, nil) })
        let times = CrawlSchedule.times(start: start, legs: (try? GridWalkEstimator.legs(between: untimed)) ?? [])
        return plan(id: eightStopId, token: eightStopToken, name: "East Village, All Eight", look: .dawn,
                    host: .person(noah), organizer: noah,
                    stops: stops(zip(places, times).map { ($0, $1, nil) }), createdAt: at(12, 20))
    }()

    /// A draft with two bars: one short of a crawl, for `problems()`.
    public static var twoStopDraft: CrawlDraft {
        var draft = CrawlDraft(startsAt: at(12, 20, month: 2), host: .person(noah), timeZoneId: timeZoneId)
        draft.add(barPisellino)
        draft.add(dante)
        return draft
    }

    // MARK: Who's coming

    private static func roster(_ going: [CrawlPerson], waiting: [CrawlPerson] = [], asked: [CrawlPerson] = [],
                               from first: Date) -> CrawlRoster {
        let all = going.map { ($0, CrawlRSVPStatus.going) } + waiting.map { ($0, .waitlisted) } + asked.map { ($0, .asked) }
        return CrawlRoster(rsvps: all.enumerated().map { i, row in
            // Each said they're 21 or older as they asked, forty minutes apart.
            CrawlRSVP(person: row.0, status: row.1, order: i + 1,
                      confirmed21At: first.addingTimeInterval(Double(i) * 40 * 60), moveNotes: row.1 == .going && i % 2 == 0)
        })
    }

    static let rosters: [String: CrawlRoster] = [
        westVillageId: roster([noah, sam, ava, jo, leo, maya], from: westVillage.createdAt),
        juniperId: roster([noah, sam, ava, jo, leo, maya, jordan, nia, theo, dev, jess, dana], waiting: [morgan, ben],
                          from: juniper.createdAt),
        birthdayId: roster([jo, noah, ava, leo, maya], asked: [theo, dev], from: birthday.createdAt),
        eightStopId: roster([noah, sam], from: eightStop.createdAt),
    ]

    static let follows: [String: Set<String>] = [
        noah.id: [sam.id, ava.id, jo.id, leo.id, maya.id],
        sam.id: [noah.id, ava.id],
        ava.id: [noah.id, sam.id, jo.id],
        jo.id: [noah.id, ava.id, leo.id, maya.id],
        leo.id: [noah.id, jo.id],
        maya.id: [noah.id, jo.id],
        jordan.id: [nia.id],
        nia.id: [jordan.id],
        theo.id: [jo.id, dev.id],
        dev.id: [jo.id, theo.id],
        morgan.id: [noah.id],
    ]

    // MARK: The first crawl's night

    private enum Beat {
        case start
        case move(to: Int)
        case arrive(Int)
        case here(CrawlPerson, Int)
        case late(CrawlPerson, meetsAt: Int?)
        case done
    }

    /// Saturday night, tap by tap. The 17th is after midnight.
    private static let night: [(at: Date, beat: Beat)] = [
        (at(16, 20, 0), .start),
        (at(16, 20, 1), .here(noah, 0)), (at(16, 20, 4), .here(sam, 0)), (at(16, 20, 6), .here(ava, 0)),
        (at(16, 20, 12), .here(jo, 0)), (at(16, 20, 20), .here(leo, 0)),
        // The one "Time to move".
        (at(16, 21, 5), .move(to: 1)),
        (at(16, 21, 13), .arrive(1)),
        (at(16, 21, 14), .here(noah, 1)), (at(16, 21, 16), .here(ava, 1)), (at(16, 21, 17), .here(jo, 1)),
        (at(16, 21, 25), .here(leo, 1)),
        // The one "Running late": Sam stays behind at Dante, and will catch up at Employees Only.
        (at(16, 21, 30), .late(sam, meetsAt: 2)),
        (at(16, 22, 28), .arrive(2)),
        (at(16, 22, 29), .here(noah, 2)), (at(16, 22, 31), .here(ava, 2)), (at(16, 22, 33), .here(jo, 2)),
        (at(16, 22, 34), .here(sam, 2)),
        (at(16, 23, 44), .arrive(3)),
        (at(16, 23, 46), .here(noah, 3)), (at(16, 23, 47), .here(sam, 3)), (at(16, 23, 50), .here(ava, 3)),
        (at(17, 1, 10), .done),
    ]

    /// Where the first crawl is at `now`: the night replayed as far as the clock has got. (Maya
    /// is going and never taps: the morning after, her log opens on the plan's own times.)
    static func live(now: Date) -> CrawlLiveState {
        let stops = westVillage.stops
        var state = CrawlLiveState(phase: .notStarted, since: westVillage.createdAt)
        for (time, beat) in night where time <= now {
            switch beat {
            case .start:
                state.phase = .at(stopIndex: 0)
                state.since = time
            case .move(let to):
                state.phase = .walking(toStopIndex: to)
                state.since = time
                state.moves.append(CrawlMove(toStopId: stops[to].id, sentBy: noah.id, at: time))
            case .arrive(let index):
                state.phase = .at(stopIndex: index)
                state.since = time
            case .here(let person, let index):
                state.checkIns.append(CrawlCheckIn(personId: person.id, stopId: stops[index].id, at: time))
                // Checking in anywhere clears "running late", without comment.
                state.late.removeAll { $0.personId == person.id }
            case .late(let person, let meetsAt):
                state.late.removeAll { $0.personId == person.id }
                state.late.append(CrawlLateNote(personId: person.id, meetsAtStopId: meetsAt.map { stops[$0].id }, at: time))
            case .done:
                state.phase = .over
                state.since = time
            }
        }
        return state
    }

    /// Six photos from the night: asset names, no files.
    private static let roll: [CrawlPhoto] = [
        CrawlPhoto(id: id("c0a4", 1), personId: noah.id, stopId: "s1", takenAt: at(16, 20, 15), ref: "crawl-seed-pisellino"),
        CrawlPhoto(id: id("c0a4", 2), personId: ava.id, stopId: "s1", takenAt: at(16, 20, 30), ref: "crawl-seed-spritz"),
        CrawlPhoto(id: id("c0a4", 3), personId: jo.id, stopId: "s2", takenAt: at(16, 21, 35), ref: "crawl-seed-dante"),
        CrawlPhoto(id: id("c0a4", 4), personId: noah.id, stopId: "s3", takenAt: at(16, 22, 50), ref: "crawl-seed-neon"),
        CrawlPhoto(id: id("c0a4", 5), personId: sam.id, stopId: "s4", takenAt: at(16, 23, 55), ref: "crawl-seed-jazz"),
        CrawlPhoto(id: id("c0a4", 6), personId: ava.id, stopId: nil, takenAt: at(17, 0, 20), ref: "crawl-seed-street"),
    ]

    /// Four takes, given over Sunday morning.
    private static let morningTakes: [(at: Date, take: CrawlTake)] = [
        (at(17, 9, 10), CrawlTake(personId: noah.id, gut: .loved, favoriteStopId: "s2")),
        (at(17, 9, 40), CrawlTake(personId: sam.id, gut: .loved, favoriteStopId: "s4")),
        (at(17, 9, 55), CrawlTake(personId: ava.id, gut: .fine, favoriteStopId: "s2")),
        (at(17, 10, 5), CrawlTake(personId: jo.id, gut: .meh, favoriteStopId: nil)),
    ]

    // MARK: The world

    /// The made-up world as it stands at `now`.
    public static func world(now: Date) -> CrawlWorld {
        CrawlWorld(plans: [westVillage, juniper, birthday, eightStop],
                   rosters: rosters,
                   live: [westVillageId: live(now: now)],
                   photos: [westVillageId: roll.filter { $0.takenAt <= now }],
                   takes: [westVillageId: morningTakes.filter { $0.at <= now }.map(\.take)],
                   people: people,
                   follows: follows,
                   venues: venues,
                   // Noah speaks for Juniper Room.
                   managers: [juniperRoom.id: [noah.id]])
    }

    public static func world(at moment: Moment) -> CrawlWorld { world(now: moment.date) }
}
