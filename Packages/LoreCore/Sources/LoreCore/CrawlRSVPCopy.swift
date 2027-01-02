import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the words for joining. The cap, the waitlist, 21 and
// over, asking to join, and the host's list. docs/universe/bar-crawls.md, sections 3 and 5.6, Part 3.
//
// The rules these follow (section 3):
//   G1  Room is a fact about the night, said once ("Room for 12"). Never how many are left. Your
//       place in line is words ("You're next"), never a number. Nothing a guest reads counts people.
//   G5  Each person is told, before they join, who'll see: people going, and the bars a number.
//   G8  A no is silent: someone the host said no to reads "Asked to join", as before.
// The one number that isn't the cap is the headcount whoever speaks for a host bar is shown: it's
// the number the bar gets, and only they read it.
public enum CrawlRSVPCopy {

    // MARK: The one button

    public static let imIn = PlanInviteCopy.imIn
    public static let askToJoin = "Ask to join"
    public static let joinWaitlist = "Join the waitlist"

    // MARK: Where you stand

    public static let youreIn = PlanInviteCopy.youreIn
    public static let onWaitlist = "You're on the waitlist"
    public static let youreNext = "You're next"
    public static let asked = "Asked to join"
    /// Said once, the next time the crawl is read after a spot opened for you.
    public static let movedUp = "A spot opened. You're in."
    public static let cantMakeIt = PlanInviteCopy.cantMakeIt

    // MARK: The line under it

    public static let waitlistLine = "If a spot opens, you're in."

    /// While the host hasn't answered: "You're in once Jo says yes."
    public static func askedLine(_ host: CrawlHost) -> String {
        if let person = host.person, !person.name.isEmpty { return "You're in once \(person.firstName) says yes." }
        return "You're in once the host says yes."
    }

    /// "Room for 12": the cap, as a fact about the night.
    public static func room(_ cap: Int) -> String { "Room for \(cap)" }

    /// Who'll see, under the button, before the first tap (G5).
    public static func whoSees(_ plan: CrawlPlan) -> String {
        let bars = "The bars on the route see how many are coming, never who."
        if plan.host.venue != nil { return "Friends who are going see that you're in. " + bars }
        if CrawlRSVPEngine.access(of: plan) == .approval {
            return "The host sees that you asked, and people going see that you're in. " + bars
        }
        return "People going see that you're in. " + bars
    }

    // MARK: When there's nothing to tap

    public static let underWay = "This crawl is under way."
    public static let notOpen = "This crawl isn't open to join any more."
    public static let failed = PlanInviteCopy.joinFailed

    /// What's said out loud, and as the page's one line, for what came back. Nil when the page
    /// itself now says it, or there's nothing to say.
    public static func line(for outcome: CrawlRSVPOutcome) -> String? {
        switch outcome {
        case .going: return youreIn
        case .waitlisted(let isNext): return isNext ? youreNext : onWaitlist
        case .asked: return asked
        case .closed: return underWay
        case .notOpen: return notOpen
        case .needs21, .unchanged, .done: return nil
        }
    }

    // MARK: 21 and over

    public static let over21Title = "This crawl is 21 and over."
    public static let over21Confirm = "I'm 21 or older"
    public static let notNow = "Not now"

    // MARK: The host's list

    public static let whosComing = "Who's coming"
    public static let rosterKicker = "your crawl"
    public static let going = "Going"
    public static let waitlist = "Waitlist"
    public static let askedGroup = "Asked"
    public static let yes = "Yes"
    public static let notThisTime = "Not this time"
    public static let takeOff = "Take off"
    public static let nobodyYet = "Nobody else yet."
    public static let takeOffFine = PlanInviteCopy.removeFine
    public static let changeFailed = "Couldn't change that. Try again."
    /// On the host's own page, when someone is waiting for an answer. No number.
    public static let someoneAsked = "Someone's asked to join."

    public static func yesLabel(_ name: String) -> String { "Yes to \(name)" }
    public static func notThisTimeLabel(_ name: String) -> String { "Not this time, \(name)" }
    public static func takeOffLabel(_ name: String) -> String { "Take \(name) off the crawl" }

    /// On a bar's crawl, for whoever speaks for the bar: the number the bar gets.
    public static func headcount(_ count: Int) -> String { count == 1 ? "1 is coming" : "\(count) are coming" }
    /// And why that's all: the host-visibility rule (`CrawlVisibility.organizerOfABarsCrawlSees`), in words.
    public static let barRosterLine = "On a bar's crawl, who's coming stays private. You see the friends you follow, and the number the bar sees."

    // MARK: Room

    public static let roomKicker = "your crawl"
    public static let roomTitle = "Room for"
    public static let noLimit = "No limit"
    public static let noLimitOnRoom = "No limit on room"
    public static let roomFloor = "It can't go under who's already going."
    public static let roomLine = "The host counts. When it's full, people join a waitlist, and move up by themselves when a spot opens."
    public static let roomDone = "Done"
    public static let roomMore = "More room"
    public static let roomLess = "Less room"
    public static let roomHint = "Changes how much room there is"
}

// MARK: - The join bar, as text

/// What the join bar says for one viewer: the one button, or where they stand, and the line under
/// it. Pure, so every state is tested without a view (`CrawlRSVPCopyTests`).
public struct CrawlJoinContent: Equatable, Sendable {
    /// What the one button does.
    public enum Tap: Equatable, Sendable {
        /// `CrawlRSVPAction.ask`: the crawl's own rules decide what comes of it.
        case ask
        /// `CrawlRSVPAction.joinPlainly`: the RSVP flag is off.
        case joinPlainly
    }

    /// "Room for 12". Nil with no cap, and with the RSVP flag off.
    public var room: String?
    /// "I'm in", "Ask to join", "Join the waitlist". Nil once you're on it, or when there's nothing to tap.
    public var button: String?
    public var tap: Tap?
    /// The button waits for "I'm 21 or older" first.
    public var needs21 = false
    /// Where you stand, drawn where the button was: "You're in", "You're next", "Asked to join".
    public var answer: String?
    /// Under either: "If a spot opens, you're in."
    public var line: String?
    /// "Can't make it".
    public var leave: String?
    /// Who'll see, before the first tap.
    public var whoSees: String?
    /// Instead of all of it: "This crawl is under way."
    public var quiet: String?

    public var isEmpty: Bool { room == nil && button == nil && answer == nil && quiet == nil }

    /// - Parameters:
    ///   - rsvp: the RSVP flag. Off: a crawl is joined like any night people can join.
    ///   - signedIn: someone's phone. Nobody signed in sees the room, and nothing to tap.
    ///   - movedUp: a spot opened for them since this phone last read the crawl, and it hasn't said so yet.
    public init(_ snapshot: CrawlSnapshot, now: Date, rsvp: Bool, signedIn: Bool = true, ageBandLowerBound: Int? = nil,
                movedUp: Bool = false) {
        let plan = snapshot.plan
        // The host has their own row (`CrawlHostJoinContent`). A crawl that's over or off says so itself.
        guard !snapshot.isHost, !plan.isCancelled, !plan.isOver(now: now) else { return }
        let status = snapshot.mine?.status

        guard rsvp else {
            guard signedIn else { return }
            switch status {
            case .going:
                answer = CrawlRSVPCopy.youreIn
                leave = CrawlRSVPCopy.cantMakeIt
            case .takenOff:
                quiet = CrawlRSVPCopy.notOpen
            default:
                button = CrawlRSVPCopy.imIn
                tap = .joinPlainly
                whoSees = CrawlRSVPCopy.whoSees(plan)
            }
            return
        }

        room = plan.spotCap.map(CrawlRSVPCopy.room)
        guard signedIn else { return }
        let started = !CrawlRSVPEngine.isListOpen(plan, now: now)
        switch status {
        case .going:
            answer = movedUp ? CrawlRSVPCopy.movedUp : CrawlRSVPCopy.youreIn
            leave = CrawlRSVPCopy.cantMakeIt
        case .takenOff:
            quiet = CrawlRSVPCopy.notOpen
        case .waitlisted where !started:
            answer = snapshot.isNext ? CrawlRSVPCopy.youreNext : CrawlRSVPCopy.onWaitlist
            line = CrawlRSVPCopy.waitlistLine
            leave = CrawlRSVPCopy.cantMakeIt
        // Someone the host said no to reads as asked: `CrawlVisibility` never hands out the no.
        case .asked where !started, .turnedDown where !started:
            answer = CrawlRSVPCopy.asked
            line = CrawlRSVPCopy.askedLine(plan.host)
            leave = CrawlRSVPCopy.cantMakeIt
        case .left where !started, .none where !started:
            if CrawlRSVPEngine.access(of: plan) == .approval {
                button = CrawlRSVPCopy.askToJoin
            } else if snapshot.isFull {
                button = CrawlRSVPCopy.joinWaitlist
                line = CrawlRSVPCopy.waitlistLine
            } else {
                button = CrawlRSVPCopy.imIn
            }
            tap = .ask
            needs21 = Crawl21Gate.needsTap(plan: plan, mine: snapshot.mine, ageBandLowerBound: ageBandLowerBound)
            whoSees = CrawlRSVPCopy.whoSees(plan)
        default:
            // The list closed when the crawl started: it closes for them like any other.
            quiet = CrawlRSVPCopy.underWay
        }
    }
}

// MARK: - The host's own row, and their list

/// What the host's page says about who's coming: the way into the list and the room.
public struct CrawlHostJoinContent: Equatable, Sendable {
    /// "Who's coming". Nil when this isn't the host, or the crawl is over or off.
    public var roster: String?
    /// "Room for 12", "No limit on room".
    public var room: String?
    /// The room can still be changed: until the crawl starts.
    public var canSetRoom = false
    /// "Someone's asked to join."
    public var asked: String?

    public var isEmpty: Bool { roster == nil }

    public init(_ snapshot: CrawlSnapshot, now: Date, rsvp: Bool) {
        let plan = snapshot.plan
        guard rsvp, snapshot.isHost, !plan.isCancelled, !plan.isOver(now: now) else { return }
        roster = CrawlRSVPCopy.whosComing
        room = plan.spotCap.map(CrawlRSVPCopy.room) ?? CrawlRSVPCopy.noLimitOnRoom
        canSetRoom = CrawlRSVPEngine.isListOpen(plan, now: now)
        if canSetRoom, !snapshot.asked.isEmpty { asked = CrawlRSVPCopy.someoneAsked }
    }
}

/// The host's list, as rows: Asked (they're waiting on the host), Going, Waitlist. Names and
/// faces, and no totals in the headers.
///
/// On a bar's crawl, whoever set it up gets what the bar gets: the friends they follow by name,
/// and a headcount. Never who asked, never who's waiting. That reading is
/// `CrawlVisibility.organizerOfABarsCrawlSees`; this only puts into words what the snapshot holds.
public struct CrawlRosterContent: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable { case asked, going, waitlist }

    public struct Row: Equatable, Identifiable, Sendable {
        public let person: CrawlPerson
        /// "Yes" and "Not this time".
        public let canAnswer: Bool
        public let canTakeOff: Bool
        public var id: String { person.id }
    }

    public struct Group: Equatable, Identifiable, Sendable {
        public let kind: Kind
        public let title: String
        public let rows: [Row]
        public var id: String { kind.rawValue }
    }

    public let title: String
    public let groups: [Group]
    /// "12 are coming": the number the bar gets. Only on a bar's crawl.
    public let headcount: String?
    /// Why a bar's organizer sees no more than that.
    public let privacy: String?
    /// Going is only the host: "Nobody else yet."
    public let empty: String?
    /// "Taking someone off is quiet. The link won't let them back on."
    public let fine: String?

    public init(_ snapshot: CrawlSnapshot, now: Date) {
        let plan = snapshot.plan
        let open = !plan.isCancelled && !plan.isOver(now: now)
        let listOpen = CrawlRSVPEngine.isListOpen(plan, now: now)
        func isOrganizer(_ person: CrawlPerson) -> Bool { person.id.lowercased() == plan.organizerId.lowercased() }
        func rows(_ people: [CrawlPerson], answer: Bool = false) -> [Row] {
            people.map { Row(person: $0, canAnswer: answer && listOpen, canTakeOff: open && !isOrganizer($0)) }
        }

        var out: [Group] = []
        if !snapshot.asked.isEmpty {
            out.append(Group(kind: .asked, title: CrawlRSVPCopy.askedGroup, rows: rows(snapshot.asked.map(\.person), answer: true)))
        }
        out.append(Group(kind: .going, title: CrawlRSVPCopy.going, rows: rows(snapshot.people)))
        if !snapshot.waitlist.isEmpty {
            out.append(Group(kind: .waitlist, title: CrawlRSVPCopy.waitlist, rows: rows(snapshot.waitlist.map(\.person))))
        }

        let asTheBar = CrawlVisibility.organizerSees(plan) == .asTheBar
        title = CrawlRSVPCopy.whosComing
        groups = out
        headcount = plan.host.venue != nil ? snapshot.headcount.map(CrawlRSVPCopy.headcount) : nil
        privacy = asTheBar ? CrawlRSVPCopy.barRosterLine : nil
        let others = out.flatMap(\.rows).contains { $0.canTakeOff }
        empty = !others && snapshot.goingCount <= 1 ? CrawlRSVPCopy.nobodyYet : nil
        fine = others ? CrawlRSVPCopy.takeOffFine : nil
    }
}
