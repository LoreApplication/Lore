import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the words for the night itself. Where the crawl is,
// "I'm here", "Time to move" and "Running late". docs/universe/bar-crawls.md, sections 3 and 5.7, Part 4.
//
// The rules these follow (section 3):
//   G2  The status is the crawl's, never a person's: "Stop 2 of 4". Who's here is first names,
//       "and others" past three, never a count. It's a tap, and the page says so before the first one.
//   G3  "Time to move" is the host's word, and reads as where the crawl is heading, never a hurry.
//   G4  Nobody is marked late. The only words about it are the person's own, as they chose them:
//       "Sam will meet you at Employees Only", "Sam is on the way".
public enum CrawlLiveCopy {

    // MARK: Where the crawl is

    /// "Stop 2 of 4": bars, never people.
    public static func stop(_ number: Int, of count: Int) -> String { "Stop \(number) of \(count)" }
    public static func heading(_ number: Int, of count: Int) -> String { "Heading to stop \(number) of \(count)" }
    public static func starts(_ time: String) -> String { "Starts at \(time)" }
    /// Before it starts, under the first bar's name: "The first of 4 bars."
    public static func firstOf(_ count: Int) -> String { "The first of \(CrawlCopy.bars(count))." }
    public static let lastStop = "The last stop."

    /// "next Employees Only, 10:30 PM · 6 min walk". An estimated walk says "about".
    public static func next(_ name: String, time: String, walk: CrawlLeg?) -> String {
        "next \(name), \(time)" + (walk.map { " \u{00B7} " + CrawlCopy.walk($0) } ?? "")
    }

    /// While walking: "6 min walk · 10:30 PM", the walk and the time the plan has for the stop.
    public static func walking(time: String, walk: CrawlLeg?) -> String {
        (walk.map { CrawlCopy.walk($0) + " \u{00B7} " } ?? "") + time
    }

    /// For VoiceOver: "Next, Employees Only at 10:30 PM, about a 6 minute walk".
    public static func nextSpoken(_ name: String, time: String, walk: CrawlLeg?) -> String {
        "Next, \(name) at \(time)" + (walk.map { ", " + CrawlCopy.walkSpoken($0) } ?? "")
    }

    /// For VoiceOver, while walking: "About a 6 minute walk, planned for 10:30 PM".
    public static func walkingSpoken(time: String, walk: CrawlLeg?) -> String {
        guard let walk else { return "Planned for \(time)" }
        let spoken = CrawlCopy.walkSpoken(walk)
        return spoken.prefix(1).uppercased() + spoken.dropFirst() + ", planned for \(time)"
    }

    /// Over the tab bar: "Stop 2 of 4 · Dante".
    public static func pill(_ moment: CrawlMoment, name: String) -> String? {
        guard let number = moment.stopNumber else { return nil }
        switch moment.place {
        case .at: return stop(number, of: moment.stopCount) + " \u{00B7} " + name
        case .walking: return "Walking to \(name)"
        case .before, .over: return nil
        }
    }
    public static let pillHint = "Opens the crawl"

    // MARK: Who's here

    private static func names(_ people: [CrawlPerson]) -> String {
        let names = people.map(\.firstName)
        return names.count > 3 ? names.prefix(2).joined(separator: ", ") + " and others" : sharedNightNameList(names)
    }

    /// "Sam, Ava and Jo are here". First names, "and others" past three: never a number.
    public static func whosHere(_ people: [CrawlPerson], me: String?) -> String? {
        let isMe = { (p: CrawlPerson) in p.id.lowercased() == me?.lowercased() }
        var names = people.filter { !isMe($0) }.map(\.firstName)
        if people.contains(where: isMe) { names.insert("You", at: 0) }
        switch names.count {
        case 0: return nil
        case 1: return names[0] == "You" ? youreHere : "\(names[0]) is here"
        case 2, 3: return sharedNightNameList(names) + " are here"
        default: return names.prefix(2).joined(separator: ", ") + " and others are here"
        }
    }

    // MARK: "I'm here"

    public static let imHere = "I'm here"
    public static let youreHere = "You're here"
    public static let youWereHere = "You were here"
    /// For VoiceOver, where one button says which bar: "I'm here, at Dante".
    public static func imHereAt(_ name: String) -> String { "I'm here, at \(name)" }
    public static let now = "now"
    public static let onTheWay = "on the way"

    /// Who'll see, under the button, before the first tap (G2).
    public static func whoSeesHere(_ plan: CrawlPlan) -> String {
        let who = plan.host.venue != nil ? "Friends who are going" : "People going"
        return "\(who) see that you're here, while the crawl is on. It's a tap: Lore doesn't read where your phone is."
    }

    // MARK: "Running late"

    public static let runningLate = "Running late"
    public static let onMyWay = "On my way"
    public static func meetYouAt(_ name: String) -> String { "Meet you at \(name)" }
    public static let lateHint = "Tells the people going, in your own words"

    /// What the others read: "Sam will meet you at Employees Only."
    public static func willMeetYou(_ people: [CrawlPerson], at name: String) -> String {
        "\(names(people)) will meet you at \(name)."
    }
    /// "Sam is on the way."
    public static func areOnTheWay(_ people: [CrawlPerson]) -> String {
        "\(names(people)) \(people.count == 1 ? "is" : "are") on the way."
    }
    /// What the person who said it reads back.
    public static func youllMeetThem(at name: String) -> String { "You'll meet them at \(name)." }
    public static let youreOnYourWay = "You're on your way."

    // MARK: The host

    public static let hostKicker = "you're hosting"
    public static let startCrawl = "Start the crawl"
    public static let wereHere = "We're here"
    public static func wereAt(_ name: String) -> String { "We're at \(name)" }
    public static let timeToMove = "Time to move"
    public static let thatsTheNight = "That's the night"
    /// When the button lights: the host's own prompt, and nobody else's.
    public static func aboutTime(_ name: String) -> String { "It's about time to head to \(name)." }
    public static let moveSent = "You said it's time to move."
    public static let moveHint = "Shows on the crawl for everyone going, once for this walk"

    // MARK: "Time to move", as everyone going reads it

    /// "Heading to Employees Only. 6 min walk." An estimated walk says "About".
    public static func moveBanner(_ note: CrawlMoveNote) -> String {
        guard let walk = note.walk else { return "Heading to \(note.stopName)." }
        let minutes = "\(walk.walkMinutes) min walk."
        return "Heading to \(note.stopName). " + (walk.source == .estimate ? "About " + minutes : minutes)
    }
    public static let bannerHint = "Hides this"

    // MARK: Around it

    public static let kicker = "tonight"
    public static let wholeCrawl = "The whole crawl"
    public static let nightOver = "That's the night."
    public static let failed = "Couldn't save that. Try again."
}

// MARK: - The night, as text

/// What the night's part of a crawl's page says for one viewer: the card, the route with the
/// stop the crawl is at, the one button, "Running late", and the host's own controls. Pure, so
/// every state is tested without a view (`CrawlLiveCopyTests`).
///
/// It's made from a `CrawlSnapshot`, so it can only say what that viewer may see
/// (`CrawlVisibility`): on a bar's crawl, "who's here" is only the friends they follow.
public struct CrawlLiveContent: Equatable, Sendable {

    public struct Card: Equatable, Sendable {
        /// "Stop 2 of 4", "Heading to stop 3 of 4", "Starts at 8 PM".
        public let kicker: String
        /// The bar: "Dante".
        public let title: String
        /// "next Employees Only, 10:30 PM · 6 min walk", "The last stop."
        public let line: String?
        /// "Sam, Ava and Jo are here".
        public let here: String?
        /// "Sam will meet you at Employees Only.": each in the words of whoever said it.
        public let late: [String]
        /// The whole card for VoiceOver.
        public let spoken: String
    }

    /// One bar on the night's list.
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: String
        public let number: Int
        public let name: String
        /// The stop the crawl is at, or is walking to.
        public let isLit: Bool
        /// Behind the crawl.
        public let isDone: Bool
        /// "now", "on the way", or the time the plan has for a bar still ahead.
        public let detail: String?
        /// "You're here", "You were here": the viewer's own taps, and nobody else's.
        public let mine: String?
        /// This is the bar "I'm here" is for.
        public let canCheckIn: Bool
        public let spoken: String
    }

    public struct Choice: Equatable, Identifiable, Sendable {
        /// "Meet you at Employees Only", "On my way".
        public let title: String
        public let meetsAtStopId: String?
        /// It's what they've said already.
        public let isPicked: Bool
        public var id: String { meetsAtStopId ?? "on-my-way" }
    }

    public struct Late: Equatable, Sendable {
        /// "Running late".
        public let title: String
        public let choices: [Choice]
    }

    public struct Host: Equatable, Sendable {
        /// "Start the crawl".
        public var start: String?
        /// "Time to move".
        public var move: String?
        /// It's about time: the button is the bright one.
        public var moveIsLit = false
        /// "It's about time to head to Employees Only."
        public var moveLine: String?
        /// "You said it's time to move.": it's been used for this walk.
        public var moveSent: String?
        /// "We're here", "We're at Employees Only".
        public var arrive: String?
        public var arriveIndex: Int?
        /// "That's the night".
        public var finish: String?

        public init(start: String? = nil, move: String? = nil, moveIsLit: Bool = false, moveLine: String? = nil,
                    moveSent: String? = nil, arrive: String? = nil, arriveIndex: Int? = nil, finish: String? = nil) {
            self.start = start
            self.move = move
            self.moveIsLit = moveIsLit
            self.moveLine = moveLine
            self.moveSent = moveSent
            self.arrive = arrive
            self.arriveIndex = arriveIndex
            self.finish = finish
        }

        public var isEmpty: Bool { start == nil && move == nil && arrive == nil && finish == nil }
    }

    public var moment: CrawlMoment
    public var card: Card?
    public var rows: [Row] = []
    /// The bar "I'm here" would be for. Nil once they've tapped it there, and when there's nowhere to.
    public var checkInStopId: String?
    /// "I'm here", and for VoiceOver "I'm here, at Dante".
    public var checkIn: String?
    public var checkInSpoken: String?
    /// Under the button, before their first tap on this crawl.
    public var whoSees: String?
    public var late: Late?
    public var host: Host?
    /// "Stop 2 of 4 · Dante", for the pill over the tab bar.
    public var pill: String?

    public var isEmpty: Bool { card == nil }

    /// - Parameters:
    ///   - live: the live flag. Off: there's no night to show.
    public init(_ snapshot: CrawlSnapshot, now: Date, live: Bool, calendar: Calendar? = nil) {
        let plan = snapshot.plan
        let stops = plan.stops
        moment = CrawlMoment(place: .over, stopCount: stops.count)
        let meId = snapshot.mine?.person.id
        let amGoing = snapshot.mine?.status == .going
        // The night is for the people going (and whoever hosts), and nobody else.
        guard live, amGoing || snapshot.isHost, !plan.isCancelled, !stops.isEmpty else { return }
        // Nothing handed out once it has started means it's over: by the tap, or by the clock.
        guard snapshot.live != nil || now < plan.startsAt else { return }
        let state = snapshot.live ?? CrawlLiveEngine.untouched(plan)
        let calendar = calendar ?? plan.calendar
        moment = CrawlLiveEngine.moment(state, plan: plan, now: now)
        func time(_ i: Int) -> String { PlanTime.label(stops[i].arrivesAt, calendar) }
        func leg(to i: Int) -> CrawlLeg? {
            i > 0 ? plan.legs.first { $0.fromStopId == stops[i - 1].id && $0.toStopId == stops[i].id } : nil
        }
        func person(_ id: String) -> CrawlPerson? { snapshot.people.first { $0.id.lowercased() == id.lowercased() } }
        func isMe(_ id: String) -> Bool { id.lowercased() == meId?.lowercased() }
        func iAmAt(_ i: Int) -> Bool { state.checkIns.contains { isMe($0.personId) && $0.stopId == stops[i].id } }

        switch moment.place {
        case .over:
            return

        case .before:
            // From an hour before: when it starts and where. Earlier, the page itself says when.
            guard now >= plan.startsAt.addingTimeInterval(-CrawlLiveEngine.opensBefore) else { return }
            let kicker = CrawlLiveCopy.starts(time(0)), line = CrawlLiveCopy.firstOf(stops.count)
            card = Card(kicker: kicker, title: stops[0].place.name, line: line, here: nil, late: [],
                        spoken: [kicker, stops[0].place.name, line].joined(separator: ". "))
            // No pill, no list and no button yet: there's nowhere to be until it starts.
            if snapshot.isHost, CrawlLiveEngine.canStart(state, plan: plan, now: now) {
                host = Host(start: CrawlLiveCopy.startCrawl)
            }
            return

        case .at, .walking:
            break
        }
        guard let here = moment.stopIndex, let number = moment.stopNumber else { return }
        let name = stops[here].place.name
        let walking = moment.place == .walking

        // The card.
        let kicker = walking ? CrawlLiveCopy.heading(number, of: stops.count) : CrawlLiveCopy.stop(number, of: stops.count)
        let line: String, lineSpoken: String
        if walking {
            line = CrawlLiveCopy.walking(time: time(here), walk: leg(to: here))
            lineSpoken = CrawlLiveCopy.walkingSpoken(time: time(here), walk: leg(to: here))
        } else if let next = moment.nextIndex {
            line = CrawlLiveCopy.next(stops[next].place.name, time: time(next), walk: leg(to: next))
            lineSpoken = CrawlLiveCopy.nextSpoken(stops[next].place.name, time: time(next), walk: leg(to: next))
        } else {
            line = CrawlLiveCopy.lastStop
            lineSpoken = String(line.dropLast())
        }
        // Who tapped "I'm here" at this bar, in the order they did, as far as this viewer may see.
        let hereNow = state.checkIns.filter { $0.stopId == stops[here].id }.sorted { $0.at < $1.at }
            .compactMap { person($0.personId) }
        let whosHere = CrawlLiveCopy.whosHere(hereNow, me: meId)
        let lateLines = Self.lateLines(state.late, stops: stops, here: here, me: meId, person: person)
        let said = ([kicker, name, lineSpoken] + [whosHere].compactMap { $0 }).joined(separator: ". ") + "."
        card = Card(kicker: kicker, title: name, line: line, here: whosHere, late: lateLines,
                    spoken: ([said] + lateLines).joined(separator: " "))
        pill = CrawlLiveCopy.pill(moment, name: name)

        // The one button: where this person would tap "I'm here". The bar they said they'd catch
        // up at, when the crawl hasn't left it behind; else the bar the crawl is at or walking to.
        if amGoing {
            let mine = state.late.first { isMe($0.personId) }
            let meet = mine?.meetsAtStopId.flatMap { id in stops.firstIndex { $0.id == id } }
            let target = [meet, here].compactMap { $0 }.first { moment.checkInIndexes.contains($0) && !iAmAt($0) }
            if let target {
                checkInStopId = stops[target].id
                checkIn = CrawlLiveCopy.imHere
                checkInSpoken = CrawlLiveCopy.imHereAt(stops[target].place.name)
                if !state.checkIns.contains(where: { isMe($0.personId) }) { whoSees = CrawlLiveCopy.whoSeesHere(plan) }
            }
            // "Running late": for someone who isn't where the crawl is. Their own tap, one of two.
            if !iAmAt(here) {
                var choices: [Choice] = []
                if let meetIndex = moment.meetIndex {
                    let id = stops[meetIndex].id
                    choices.append(Choice(title: CrawlLiveCopy.meetYouAt(stops[meetIndex].place.name), meetsAtStopId: id,
                                          isPicked: mine?.meetsAtStopId == id))
                }
                if !walking {
                    choices.append(Choice(title: CrawlLiveCopy.onMyWay, meetsAtStopId: nil,
                                          isPicked: mine != nil && mine?.meetsAtStopId == nil))
                }
                if !choices.isEmpty { late = Late(title: CrawlLiveCopy.runningLate, choices: choices) }
            }
        }

        // The route, with the stop the crawl is at lit.
        rows = stops.enumerated().map { i, stop in
            let lit = i == here
            let detail: String? = lit ? (walking ? CrawlLiveCopy.onTheWay : CrawlLiveCopy.now) : i > here ? time(i) : nil
            let mine: String? = iAmAt(i) ? (i >= here ? CrawlLiveCopy.youreHere : CrawlLiveCopy.youWereHere) : nil
            let spoken = (["Stop \(i + 1)", stop.place.name] + [detail, mine].compactMap { $0 }).joined(separator: ", ") + "."
            return Row(id: stop.id, number: i + 1, name: stop.place.name, isLit: lit, isDone: i < here, detail: detail,
                       mine: mine, canCheckIn: stop.id == checkInStopId, spoken: spoken)
        }

        // The host's own controls.
        if snapshot.isHost {
            var controls = Host()
            if walking {
                controls.arrive = CrawlLiveCopy.wereHere
                controls.arriveIndex = here
                if state.moves.contains(where: { $0.toStopId == stops[here].id }) { controls.moveSent = CrawlLiveCopy.moveSent }
            } else if let next = moment.nextIndex {
                if CrawlLiveEngine.canMove(state, plan: plan, moment: moment) {
                    controls.move = CrawlLiveCopy.timeToMove
                    controls.moveIsLit = CrawlLiveEngine.suggestsMove(state, plan: plan, now: now)
                    if controls.moveIsLit { controls.moveLine = CrawlLiveCopy.aboutTime(stops[next].place.name) }
                }
                // For a host who walked on without saying so.
                controls.arrive = CrawlLiveCopy.wereAt(stops[next].place.name)
                controls.arriveIndex = next
            } else {
                controls.finish = CrawlLiveCopy.thatsTheNight
            }
            host = controls
        }
    }

    /// "Running late", as each person said it. Someone who said they'd catch up at a bar the
    /// crawl has since left reads as on the way: nothing here is worked out about anyone.
    private static func lateLines(_ notes: [CrawlLateNote], stops: [CrawlStop], here: Int, me: String?,
                                  person: (String) -> CrawlPerson?) -> [String] {
        var lines: [String] = []
        var meeting: [(stop: Int, people: [CrawlPerson])] = []
        var coming: [CrawlPerson] = []
        for note in notes.sorted(by: { $0.at < $1.at }) {
            let meet = note.meetsAtStopId.flatMap { id in stops.firstIndex { $0.id == id } }.flatMap { $0 >= here ? $0 : nil }
            if note.personId.lowercased() == me?.lowercased() {
                lines.append(meet.map { CrawlLiveCopy.youllMeetThem(at: stops[$0].place.name) } ?? CrawlLiveCopy.youreOnYourWay)
                continue
            }
            guard let who = person(note.personId) else { continue }
            if let meet {
                if let at = meeting.firstIndex(where: { $0.stop == meet }) { meeting[at].people.append(who) } else { meeting.append((meet, [who])) }
            } else {
                coming.append(who)
            }
        }
        for group in meeting.sorted(by: { $0.stop < $1.stop }) {
            lines.append(CrawlLiveCopy.willMeetYou(group.people, at: stops[group.stop].place.name))
        }
        if !coming.isEmpty { lines.append(CrawlLiveCopy.areOnTheWay(coming)) }
        return lines
    }
}
