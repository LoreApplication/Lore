import Foundation

// A shared reservation becomes a planned night (docs/universe/reservations.md, section 11): what the
// review page holds, how a reservation maps onto the plan maker's `PlanDraft`, how it is tied to the
// plan it became, what a later "updated" or "cancelled" mail does, and the morning after. Pure logic:
// the app draws it (ReservationImportViews.swift) and keeps it (ReservationsModel.swift).

// MARK: - The review page's answers

/// What the review page shows and the person can change: the venue's name, the day, the time, how
/// many, and the notes. It starts as what the connector read.
public struct ReservationEdits: Equatable, Sendable {
    public var venueName: String
    /// Year, month and day.
    public var day: DateComponents?
    /// Hour and minute.
    public var time: DateComponents?
    public var partySize: Int?
    public var notes: String

    public init(venueName: String = "", day: DateComponents? = nil, time: DateComponents? = nil, partySize: Int? = nil,
                notes: String = "") {
        self.venueName = venueName
        self.day = day
        self.time = time
        self.partySize = partySize
        self.notes = notes
    }

    public init(_ parsed: ParsedReservation) {
        self.init(venueName: parsed.venue?.name ?? "", day: parsed.day, time: parsed.time, partySize: parsed.partySize,
                  notes: parsed.notes ?? "")
    }

    public enum Problem: Equatable, Sendable {
        /// Still to ask for.
        case missing(Set<ParsedReservation.Field>)
        /// More than a day ago: nothing to look forward to, and nothing to keep.
        case past
        /// More than a year ahead.
        case tooFar
    }

    /// `parsed` with these answers in place of what was read. The address and the link's slug stay.
    public func applied(to parsed: ParsedReservation) -> ParsedReservation {
        var out = parsed
        let name = String(venueName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(ReservationRules.maxVenueName))
        if name.isEmpty {
            out.venue = nil
        } else {
            var venue = parsed.venue ?? ReservationVenue(name: name)
            venue.name = name
            out.venue = venue
        }
        out.day = day
        out.time = time
        out.partySize = partySize.flatMap { ReservationRules.isValidParty($0) ? $0 : nil }
        out.notes = ReservationRules.notes(notes)
        return out
    }

    /// What is still to ask for.
    public var missing: Set<ParsedReservation.Field> { applied(to: ParsedReservation(provider: .lore)).missing }

    /// When the table is, once the day and the time are both there.
    public func startsAt(calendar: Calendar) -> Date? {
        applied(to: ParsedReservation(provider: .lore)).startsAt(calendar: ReservationPlan.gregorian(calendar))
    }

    /// Why it can't be kept yet, or nil when it can.
    public func problem(now: Date, calendar: Calendar) -> Problem? {
        let missing = self.missing
        guard missing.isEmpty else { return .missing(missing) }
        // A day that doesn't exist (February 30) is a day to ask for again.
        guard let start = startsAt(calendar: calendar) else { return .missing([.day]) }
        let away = start.timeIntervalSince(now)
        if away < ReservationRules.earliestStart { return .past }
        if away > ReservationRules.latestStart { return .tooFar }
        return nil
    }

    /// The reservation to keep, or nil while something is missing or it can't be kept.
    public func reservation(from parsed: ParsedReservation, id: String, bookedBy: String, bookedByName: String? = nil,
                            now: Date, calendar: Calendar) -> Reservation? {
        guard problem(now: now, calendar: calendar) == nil else { return nil }
        let read = applied(to: parsed)
        guard let venue = read.venue, let start = startsAt(calendar: calendar), let partySize = read.partySize else { return nil }
        var confirmation = parsed.confirmation
        confirmation.manageURL = ReservationRules.manageURL(confirmation.manageURL, for: parsed.provider)
        let kept = Reservation(id: id, provider: parsed.provider, venue: venue, startsAt: start, partySize: partySize,
                               confirmation: confirmation, notes: read.notes, bookedBy: bookedBy, bookedByName: bookedByName,
                               updatedAt: now)
        return ReservationRules.isValid(kept, now: now) ? kept : nil
    }

    /// Noon on the day, for a label and for the picker to open on. Nil while the day is missing.
    public func dayDate(calendar: Calendar) -> Date? {
        guard let year = day?.year, let month = day?.month, let dayOfMonth = day?.day else { return nil }
        return ReservationPlan.gregorian(calendar).date(from: DateComponents(year: year, month: month, day: dayOfMonth, hour: 12))
    }

    /// The time, on the reservation's day (on `now`'s when the day is missing), for a label and for
    /// the picker to open on. Nil while the time is missing.
    public func timeDate(now: Date, calendar: Calendar) -> Date? {
        guard let hour = time?.hour else { return nil }
        let gregorian = ReservationPlan.gregorian(calendar)
        return gregorian.date(bySettingHour: hour, minute: time?.minute ?? 0, second: 0,
                              of: dayDate(calendar: calendar) ?? now)
    }

    /// The day picked on a calendar.
    public mutating func setDay(_ date: Date, calendar: Calendar) {
        day = ReservationPlan.gregorian(calendar).dateComponents([.year, .month, .day], from: date)
    }

    /// The time picked on a clock.
    public mutating func setTime(_ date: Date, calendar: Calendar) {
        time = ReservationPlan.gregorian(calendar).dateComponents([.hour, .minute], from: date)
    }
}

// MARK: - A reservation as a plan

public enum ReservationPlan {
    /// A confirmation's day is a Gregorian one, whatever calendar the phone is set to.
    static func gregorian(_ calendar: Calendar) -> Calendar {
        var out = Calendar(identifier: .gregorian)
        out.timeZone = calendar.timeZone
        return out
    }

    /// What the review page can offer for a table at a place and a time.
    public enum Offer: Equatable {
        /// Only "Keep it": plans can't be made here, or the table has started.
        case keepOnly
        /// "Plan this night".
        case plan
        /// An open plan of yours is on that evening: "Add to …" instead.
        case addTo(SentPlan)
        /// Too far ahead for a plan. It can become one from `from`.
        case later(from: Date)
    }

    /// The stop a reservation is on a plan: the venue, at the reservation's time.
    public static func stop(for reservation: Reservation) -> InviteStop {
        InviteStop(name: reservation.venue.name, at: reservation.startsAt, area: reservation.venue.area,
                   latitude: reservation.venue.latitude, longitude: reservation.venue.longitude,
                   category: reservation.venue.category)
    }

    /// The plan maker opened on a reservation: one stop, the venue, at the reservation's time. It has
    /// no name yet, so it reads "Thursday at Carbone" until the person gives it one.
    public static func draft(for reservation: Reservation) -> PlanDraft {
        var draft = PlanDraft(startsAt: reservation.startsAt)
        draft.add(stop(for: reservation))
        return draft
    }

    /// True when a table at `startsAt` can be a plan now: still ahead, and no more than
    /// `PlanDraft.daysAhead` days out.
    public static func canPlan(startsAt: Date, now: Date) -> Bool {
        startsAt > now && startsAt.timeIntervalSince(now) <= Double(PlanDraft.daysAhead) * 86_400
    }

    /// The first whole day a table that is too far ahead can become a plan.
    public static func plannableFrom(startsAt: Date, calendar: Calendar) -> Date {
        let inRange = startsAt.addingTimeInterval(-Double(PlanDraft.daysAhead) * 86_400)
        let day = calendar.startOfDay(for: inRange)
        return calendar.date(byAdding: .day, value: 1, to: day) ?? inRange
    }

    /// The open plan of `ownerId`'s on the same evening as a table at `venue`, with room for one more
    /// stop (or with the venue on it already). The evening changes at 5 AM, as everywhere in the
    /// week's rhythm. Two that evening: the one people said yes to.
    public static func eveningPlan(venue: String, startsAt: Date, ownerId: String?, in plans: [SentPlan], now: Date,
                                   calendar: Calendar) -> SentPlan? {
        guard let me = ownerId?.lowercased() else { return nil }
        let evening = WeekRhythm.dayString(startsAt, calendar: calendar)
        let that = plans.filter { plan in
            guard plan.ownerId.lowercased() == me, plan.isActive(at: now), let start = plan.startsAt,
                  now < start.addingTimeInterval(ReservationRules.overAfter),
                  WeekRhythm.dayString(start, calendar: calendar) == evening else { return false }
            return plan.places.count < PlanDraft.maxStops || plan.places.contains { PlaceGuess.sameName($0.name, venue) }
        }
        return that.max { ($0.joiners.count, $0.places.count) < ($1.joiners.count, $1.places.count) }
    }

    public static func eveningPlan(for reservation: Reservation, in plans: [SentPlan], now: Date, calendar: Calendar) -> SentPlan? {
        eveningPlan(venue: reservation.venue.name, startsAt: reservation.startsAt, ownerId: reservation.bookedBy, in: plans,
                    now: now, calendar: calendar)
    }

    /// What the review page offers. `canMake` is whether the server has nights people can join
    /// (`WeekPlans.canMake` in the app).
    public static func offer(venue: String, startsAt: Date, ownerId: String?, plans: [SentPlan], canMake: Bool, now: Date,
                             calendar: Calendar) -> Offer {
        guard canMake, startsAt > now else { return .keepOnly }
        guard canPlan(startsAt: startsAt, now: now) else { return .later(from: plannableFrom(startsAt: startsAt, calendar: calendar)) }
        if let plan = eveningPlan(venue: venue, startsAt: startsAt, ownerId: ownerId, in: plans, now: now, calendar: calendar) {
            return .addTo(plan)
        }
        return .plan
    }

    /// One of your plans with the reservation's stop on it, at the reservation's time: the draft to
    /// save over the plan. Its other stops stay, in the order of their times. Nil when the plan is
    /// full, or the time can't be placed on that night.
    public static func adding(_ reservation: Reservation, to invite: PlanInvite, now: Date, calendar: Calendar) -> PlanDraft? {
        var draft = PlanDraft(changing: invite, now: now)
        let stop = Self.stop(for: reservation)
        let id: String
        if let there = draft.stops.first(where: { PlaceGuess.sameName($0.place.name, stop.name) }) {
            // The venue is a stop already: it takes the reservation's time.
            id = there.id
        } else {
            guard !draft.isFull else { return nil }
            draft.add(stop)
            guard let added = draft.stops.last else { return nil }
            id = added.id
        }
        draft.setTime(id, to: reservation.startsAt, calendar: calendar)
        guard let placed = draft.stops.first(where: { $0.id == id }),
              abs(placed.at.timeIntervalSince(reservation.startsAt)) < 60 else { return nil }
        return draft
    }

    /// The plan a reservation became. The plan maker reports nothing when a plan is saved, so the plan
    /// is recognised instead, the way `SentPlan.link(in:…)` recognises one: it is the booker's, and it
    /// has the venue as a stop at the reservation's time, to the second. The plan that starts there
    /// (the venue is its first stop) comes before one that has it later in the night.
    public static func planId(for reservation: Reservation, in plans: [SentPlan]) -> String? {
        func isIt(_ place: InviteStop, at fallback: Date?) -> Bool {
            guard let at = place.at ?? fallback, abs(at.timeIntervalSince(reservation.startsAt)) < 1 else { return false }
            return PlaceGuess.sameName(place.name, reservation.venue.name)
        }
        let mine = plans.filter { $0.ownerId.lowercased() == reservation.bookedBy.lowercased() }
        if let starts = mine.first(where: { plan in plan.places.first.map { isIt($0, at: plan.startsAt) } ?? false }) {
            return starts.id
        }
        return mine.first { plan in plan.places.dropFirst().contains { isIt($0, at: nil) } }?.id
    }
}

// MARK: - A change or a cancellation shared later

public enum ReservationMerge {
    /// What a shared or pasted mail does to what is already kept.
    public enum Step: Equatable, Sendable {
        /// Nothing like it is kept: review it as a new one.
        case new
        /// A kept reservation moved, or is for a different number now. Nil is "as it was".
        case change(Reservation, startsAt: Date?, partySize: Int?)
        /// A kept reservation was cancelled.
        case cancel(Reservation)
        /// It is kept already, exactly so.
        case already(Reservation)
        /// A cancellation of something that was never kept: there is nothing to do.
        case nothingToCancel
    }

    /// The kept reservation `parsed` is about: one `me` booked that is still booked, on the same site,
    /// with the same confirmation number, else at the same venue (`PlaceGuess.sameName`) on the same
    /// day. An "updated" mail gives the new day, so when that finds nothing it is the one reservation
    /// ahead at that venue, if there is only one.
    public static func target(for parsed: ParsedReservation, in kept: [Reservation], bookedBy me: String, now: Date,
                              calendar: Calendar) -> Reservation? {
        let mine = kept.filter {
            $0.provider == parsed.provider && $0.status.isBooked && ReservationStoreRules.isBooker(me, of: $0)
        }.sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }

        if let number = key(parsed.confirmation.number),
           let same = mine.first(where: { key($0.confirmation.number) == number }) {
            return same
        }
        guard let name = parsed.venue?.name else { return nil }
        let there = mine.filter { PlaceGuess.sameName($0.venue.name, name) }
        let gregorian = ReservationPlan.gregorian(calendar)
        if let year = parsed.day?.year, let month = parsed.day?.month, let day = parsed.day?.day {
            let thatDay = there.filter {
                let parts = gregorian.dateComponents([.year, .month, .day], from: $0.startsAt)
                return parts.year == year && parts.month == month && parts.day == day
            }
            let start = parsed.startsAt(calendar: gregorian)
            if let same = thatDay.first(where: { $0.startsAt == start }) ?? thatDay.first { return same }
        }
        let ahead = there.filter { !$0.isOver(now: now) }
        return parsed.kind == .changed && ahead.count == 1 ? ahead.first : nil
    }

    /// What to do with `parsed`, given what is kept.
    public static func step(for parsed: ParsedReservation, in kept: [Reservation], bookedBy me: String, now: Date,
                            calendar: Calendar) -> Step {
        guard let target = target(for: parsed, in: kept, bookedBy: me, now: now, calendar: calendar) else {
            return parsed.kind == .cancelled ? .nothingToCancel : .new
        }
        if parsed.kind == .cancelled { return .cancel(target) }
        // A reminder sent after a change on the site says the new time too.
        let start = parsed.startsAt(calendar: ReservationPlan.gregorian(calendar))
        let moved = start.flatMap { abs($0.timeIntervalSince(target.startsAt)) >= 60 ? $0 : nil }
        let resized = parsed.partySize.flatMap { $0 != target.partySize && ReservationRules.isValidParty($0) ? $0 : nil }
        guard moved != nil || resized != nil else { return .already(target) }
        return .change(target, startsAt: moved, partySize: resized)
    }

    /// A confirmation number for comparing: trimmed, without case, nil when empty.
    private static func key(_ number: String?) -> String? {
        guard let number = number?.trimmingCharacters(in: .whitespacesAndNewlines), !number.isEmpty else { return nil }
        return number.lowercased()
    }
}

// MARK: - The morning after

public enum ReservationMorning {
    /// A saved night, as far as a reservation needs to know it.
    public struct Night: Equatable, Sendable {
        public var id: String
        /// "yyyy-MM-dd".
        public var date: String
        public var stopNames: [String]

        public init(id: String, date: String, stopNames: [String]) {
            self.id = id
            self.date = date
            self.stopNames = stopNames
        }
    }

    /// The reservation you booked for the evening dated `nightDate`, once that evening is over: with no
    /// plan for it, your log opens filled in from it. `PlanMorning`'s rules: yours, that evening, over,
    /// and still booked (never a cancelled one, never one that is a night already). Two that evening:
    /// the earlier table.
    public static func reservation(for nightDate: String, in reservations: [Reservation], ownerId: String?, now: Date,
                                   calendar: Calendar) -> Reservation? {
        let night = String(nightDate.prefix(10))
        guard let me = ownerId, night < WeekRhythm.dayString(now, calendar: calendar) else { return nil }
        return reservations
            .filter { $0.status.isBooked && ReservationStoreRules.isBooker(me, of: $0)
                && WeekRhythm.dayString($0.startsAt, calendar: calendar) == night }
            .min { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }

    /// The saved night a reservation became: the one on its evening with a stop at its venue. Its id,
    /// or nil when that night hasn't been logged.
    public static func loggedNight(for reservation: Reservation, in nights: [Night], calendar: Calendar) -> String? {
        let evening = WeekRhythm.dayString(reservation.startsAt, calendar: calendar)
        return nights
            .filter { String($0.date.prefix(10)) == evening
                && $0.stopNames.contains { PlaceGuess.sameName($0, reservation.venue.name) } }
            .map(\.id).min()
    }
}
