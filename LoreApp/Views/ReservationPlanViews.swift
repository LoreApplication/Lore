import SwiftUI
import UIKit
import LoreCore

// A reservation on a plan's page, for everyone on the plan: its card, its details, changing and
// cancelling it, and the reminder's switch (universe/reservations, docs/universe/reservations.md,
// section 13). Behind `LaunchFlags.reservationOnPlans` and `.reservationReminders`, off in every build.
//
// Part 4: `ReservationPlanStrip` (the one view `PlanInviteView` holds, between the time line and
// "Who's in"), `ReservationDetailSheet`, `ReservationChangeSheet` and `ReservationReminderRow`. The
// card's words, what follows a change and the reminder's rules are LoreCore's (`ReservationGroup`,
// `ReservationReminderRules`, `ReservationCopy`); what is kept is `Reservations`
// (ReservationsModel.swift). Friends on a reservation never see the confirmation number or the manage
// link: the store never hands them over, and these views draw them for the booker alone. Nothing here
// reaches the network.
//
// Part 5: while a plan has no table yet, the strip draws the ask instead (`ReservationPlanAskStrip`,
// ReservationRequestViews.swift, behind `LaunchFlags.reservationRequests`): "Request a table" for the
// owner of a plan that stops at a partner bar, then where the request stands, for everyone on the plan.
// And the details page gives the booker "That works" and "No thanks" when the bar offers another time
// for a table that already stands.

// MARK: - What the strip is given

/// What a plan's page hands its reservation strip through the environment. The defaults are the app's:
/// the launch flags (all off) and the shared model. Screenshots and tests pass their own, which is how
/// the strip is drawn inside `PlanInviteView` without the flag being on.
struct ReservationPlanSetting {
    var flags: ReservationFlags = .launch
    /// The shared ones unless a test or a screenshot passes its own.
    var model: Reservations? = nil
    var plans: WeekPlans? = nil
    /// What is drawn before the first read.
    var known: ReservationSight? = nil
    /// The same, for a plan with no table yet: the ask (Part 5).
    var knownAsk: ReservationPlanAsk? = nil
}

private struct ReservationPlanSettingKey: EnvironmentKey {
    static let defaultValue = ReservationPlanSetting()
}

extension EnvironmentValues {
    var reservationPlanSetting: ReservationPlanSetting {
        get { self[ReservationPlanSettingKey.self] }
        set { self[ReservationPlanSettingKey.self] = newValue }
    }
}

extension ReservationSight: Identifiable {
    var id: String { reservation.id }
}

// MARK: - The plan's page: the strip

/// The plan's reservation, for everyone on the plan: where, when, for how many, and who booked. It
/// draws the card, or nothing at all when the plan has no reservation. With the flag off it draws
/// nothing, reads nothing and never makes the shared model. With requests on (their own flag), a plan
/// with no table yet gets the ask in the same place.
struct ReservationPlanStrip: View {
    let plan: PlanInvite
    var now: () -> Date = Date.init
    var calendar: Calendar = .current
    /// The plan was saved again because its first stop followed the table: the page shows it.
    var onPlanChanged: (PlanInvite) -> Void = { _ in }
    @Environment(\.reservationPlanSetting) private var setting

    var body: some View {
        if setting.flags.onPlans || setting.flags.requests {
            ReservationPlanStripBody(plan: plan, now: now, calendar: calendar, onPlanChanged: onPlanChanged,
                                     model: setting.model ?? .shared, plans: setting.plans ?? .shared, known: setting.known,
                                     asks: setting.flags.requests, knownAsk: setting.knownAsk)
        }
    }
}

private struct ReservationPlanStripBody: View {
    let plan: PlanInvite
    let now: () -> Date
    let calendar: Calendar
    let onPlanChanged: (PlanInvite) -> Void
    @ObservedObject var model: Reservations
    @ObservedObject var plans: WeekPlans
    /// Requests are on: a plan with no table yet shows the ask.
    let asks: Bool
    let knownAsk: ReservationPlanAsk?
    @State private var sight: ReservationSight?
    @State private var open: ReservationSight?
    /// The plan has been asked for its table at least once, so "no table" is known and not just not read yet.
    @State private var hasRead: Bool

    init(plan: PlanInvite, now: @escaping () -> Date, calendar: Calendar, onPlanChanged: @escaping (PlanInvite) -> Void,
         model: Reservations, plans: WeekPlans, known: ReservationSight?, asks: Bool = false, knownAsk: ReservationPlanAsk? = nil) {
        self.plan = plan
        self.now = now
        self.calendar = calendar
        self.onPlanChanged = onPlanChanged
        self.model = model
        self.plans = plans
        self.asks = asks
        self.knownAsk = knownAsk
        _sight = State(initialValue: known)
        _hasRead = State(initialValue: known != nil || knownAsk != nil)
    }

    var body: some View {
        Group {
            if let sight {
                ReservationPlanCard(card: sight.card) {
                    FaceliftHaptics.play(.open)
                    open = sight
                }
                .padding(.top, 14)
            } else if asks, hasRead {
                // No table yet: the ask, when there is one to make or to read.
                ReservationPlanAskStrip(plan: plan, calendar: calendar, model: model, known: knownAsk)
            }
        }
        // Read as it shows, and again whenever the store says something changed: the booker's change
        // reaches everyone else's page.
        .task(id: model.changes) {
            model.listen()
            await read()
        }
        .sheet(item: $open, onDismiss: { Task { await read() } }) { shown in
            ReservationDetailHost(sight: shown, plan: plan, model: model, plans: plans, now: now, calendar: calendar,
                                  onPlanChanged: onPlanChanged, onClose: { open = nil })
        }
    }

    @MainActor private func read() async {
        let fresh = await model.sight(onPlan: plan.id, calendar: calendar)
        if fresh != sight { sight = fresh }
        if !hasRead { hasRead = true }
    }
}

/// The card on the plan's page, which is always dark: when, the table, what changed, and who booked.
/// It never says who is in, who has seen it, or how the party size sits beside either.
struct ReservationPlanCard: View {
    let card: ReservationCard
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(card.when).font(WeekType.mono(12)).foregroundColor(WeekDark.kicker)
                    Text(card.title).scaledFont(size: 17, weight: .semibold).foregroundColor(WeekDark.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 3)
                    if let line = card.statusLine {
                        Text(line).scaledFont(size: 14.5, weight: .semibold).foregroundColor(.white)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .padding(.top, 8)
                    }
                    Text(card.bookedLine).scaledFont(size: 13.5).foregroundColor(WeekDark.body)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, card.statusLine == nil ? 4 : 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                    .foregroundColor(WeekDark.kicker)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(minHeight: 44)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.985))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.spoken)
        .accessibilityHint(ReservationCopy.cardHint)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("reservation.card")
    }
}

// MARK: - The details

/// What a button on the details page asks for.
enum ReservationDetailIntent: Equatable {
    case maps, manage, send, change, cancel, takeOff
    case reminder(Bool)
    /// The bar offered another time for a table asked for through Lore: "That works" or "No thanks".
    case offer(accept: Bool)
}

/// The details, opened from the card: the card's words, the address with "Open in Apple Maps", the
/// notes, and the reminder's switch for whoever is looking. For the booker alone: the confirmation
/// number, "Manage on Resy", "Send the details", "Change it" and "Cancel it".
struct ReservationDetailSheet: View {
    let sight: ReservationSight
    /// Where this person's reminder stands. Nil draws no row (reminders are off, or there is nothing to set).
    var reminder: ReservationReminderRules.Standing? = nil
    var problem: String? = nil
    let now: Date
    let calendar: Calendar
    let act: (ReservationDetailIntent) -> Void

    @State private var asksToCancel: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    /// - Parameter asksToCancel: opens on the cancel question (a screenshot).
    init(sight: ReservationSight, reminder: ReservationReminderRules.Standing? = nil, problem: String? = nil, now: Date,
         calendar: Calendar, asksToCancel: Bool = false, act: @escaping (ReservationDetailIntent) -> Void) {
        self.sight = sight
        self.reminder = reminder
        self.problem = problem
        self.now = now
        self.calendar = calendar
        self.act = act
        _asksToCancel = State(initialValue: asksToCancel)
    }

    private var reservation: Reservation { sight.reservation }
    private var card: ReservationCard { sight.card }
    /// The manage link is the booker's alone. The store never hands it to anyone else, and this is the
    /// second lock: it is drawn only where the card says this person can change the table.
    private var manageURL: URL? {
        guard card.canChange else { return nil }
        return ReservationRules.manageURL(reservation.confirmation.manageURL, for: reservation.provider)
    }
    private var hasPlace: Bool {
        reservation.venue.address != nil || (reservation.venue.latitude != nil && reservation.venue.longitude != nil)
    }
    /// The booker of a Lore table, with the bar's other time in hand.
    private var answersOffer: Bool { card.canChange && sight.request?.status == .alternateOffered }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LNSheetHeader(kicker: ReservationCopy.detailKicker, title: reservation.venue.name)
                Text(card.bookedLine).scaledFont(size: 15).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                if let line = card.statusLine {
                    Text(line).scaledFont(size: 17, weight: .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6).padding(.top, 10)
                }
                if answersOffer {
                    // The bar's other time, for the person who asked. The table stays as it is either way
                    // until one of these is tapped.
                    WeekType.row(typeSize, spacing: 10) {
                        WeekPill(title: ReservationCopy.noThanks, height: 54, horizontal: 20) { act(.offer(accept: false)) }
                            .accessibilityIdentifier("reservation.offer.turnDown")
                        LNButton(title: ReservationCopy.thatWorks, glow: false) { act(.offer(accept: true)) }
                            .accessibilityIdentifier("reservation.offer.accept")
                    }
                    .padding(.top, 12)
                }
                summary.padding(.top, 16)
                if let reminder {
                    ReservationReminderRow(standing: reminder, now: now, calendar: calendar) { act(.reminder($0)) }
                        .padding(.top, 12)
                }
                if card.showsConfirmation, let number = reservation.confirmation.number, !number.isEmpty {
                    confirmation(number).padding(.top, 12)
                }
                if let problem {
                    Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12).padding(.horizontal, 16)
                        .background(LN.fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .padding(.top, 14)
                }
                buttons.padding(.top, 18)
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .confirmationDialog(ReservationCopy.cancelTitle, isPresented: $asksToCancel, titleVisibility: .visible) {
            Button(ReservationCopy.cancelIt, role: .destructive) { act(.cancel) }
            Button(ReservationCopy.keep, role: .cancel) {}
        } message: {
            Text(ReservationCopy.cancelMessage(reservation.provider, venue: reservation.venue.name))
        }
    }

    // MARK: Where, when, for how many

    private var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            field(ReservationCopy.whenLabel) {
                Text(ReservationCopy.when(reservation.startsAt, calendar: calendar)).scaledFont(size: 17, weight: .semibold)
                    .foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
            }
            divider
            field(ReservationCopy.label(.partySize)) {
                Text(ReservationCopy.table(for: reservation.partySize)).scaledFont(size: 17, weight: .semibold)
                    .foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
                if let facts = ReservationCopy.facts(reservation.confirmation) {
                    Text(facts).scaledFont(size: 14).foregroundColor(LN.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if hasPlace {
                divider
                field(ReservationCopy.label(.venue)) {
                    if let address = reservation.venue.address {
                        Text(address).scaledFont(size: 15).foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    link(ReservationCopy.openInMaps, symbol: "map", id: "reservation.maps") { act(.maps) }
                }
            }
            if let notes = reservation.notes {
                divider
                field(ReservationCopy.notesLabel) {
                    Text(notes).scaledFont(size: 15).foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(LN.bg, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    /// The booker's alone: the number, who sees it, and the site's own page for the booking.
    private func confirmation(_ number: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            field(ReservationCopy.confirmationLabel) {
                Text(number).font(WeekType.mono(15, medium: true, .body)).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text(ReservationCopy.onlyYou).scaledFont(size: 13).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                if manageURL != nil {
                    link(ReservationCopy.manage(on: reservation.provider), symbol: "arrow.up.right", id: "reservation.manage") {
                        act(.manage)
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(LN.bg, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
    }

    private var divider: some View { Rectangle().fill(LN.line).frame(height: 1) }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(WeekType.mono(11.5)).foregroundColor(LN.text2)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }

    /// A quiet link inside a field: "Open in Apple Maps", "Manage on Resy".
    private func link(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).accessibilityHidden(true)
                Text(title).scaledFont(size: 14.5, weight: .semibold).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundColor(LN.text)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(Capsule().fill(LN.fill))
            .contentShape(Capsule())
        }
        .buttonStyle(WeekPressStyle(scale: 0.96))
        .accessibilityIdentifier(id)
    }

    // MARK: The booker's buttons

    @ViewBuilder private var buttons: some View {
        if card.canChange {
            VStack(spacing: 6) {
                WeekType.row(typeSize, spacing: 10) {
                    WeekPill(title: ReservationCopy.change, height: 54, horizontal: 20) { act(.change) }
                        .accessibilityIdentifier("reservation.change")
                    LNButton(title: ReservationCopy.sendDetails, glow: false) { act(.send) }
                        .accessibilityIdentifier("reservation.send")
                }
                Button { asksToCancel = true } label: {
                    Text(ReservationCopy.cancelIt).scaledFont(size: 15.5).foregroundColor(LN.text2)
                        .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(WeekPressStyle(scale: 0.98))
                .accessibilityIdentifier("reservation.cancel")
            }
        } else if sight.isBooker, reservation.status.isCancelled {
            WeekPill(title: ReservationCopy.takeOff, height: 54) { act(.takeOff) }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("reservation.takeOff")
        }
    }
}

// MARK: - The reminder's switch

/// "Remind me 2 hours before": one switch, on one reservation, for the person looking, on this phone.
/// Off until they turn it on. The line under it tells the truth: "Set for 6 PM" only when a reminder is
/// set for then, and otherwise why there is none.
struct ReservationReminderRow: View {
    let standing: ReservationReminderRules.Standing
    let now: Date
    let calendar: Calendar
    let onChange: (Bool) -> Void

    /// On while the person's ask stands: set, or asked for on a day that already has its one notification.
    private var isOn: Bool {
        switch standing {
        case .set, .notThatDay: return true
        case .off, .tooClose, .notAllowed: return false
        }
    }

    private var line: String? { ReservationReminderRules.line(for: standing, now: now, calendar: calendar) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { isOn }, set: { onChange($0) })) {
                Text(ReservationCopy.remindMe).scaledFont(size: 15.5, weight: .semibold).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tint(Theme.accent)
            .disabled(standing == .tooClose)
            .accessibilityIdentifier("reservation.reminder")
            if let line {
                Text(line).scaledFont(size: 13.5).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reservation.reminder.line")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LN.bg, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
    }
}

// MARK: - Changing it

/// For the booker. Lore can't change a booking made on one of the four sites, and says so in one line:
/// change it there, then tell Lore the new time and party size. A table asked for through Lore is a new
/// ask to the bar, and stays as it is until the bar answers.
struct ReservationChangeSheet: View {
    let reservation: Reservation
    let now: Date
    let calendar: Calendar
    /// "Open Resy".
    var onOpenSite: () -> Void = {}
    /// The new time and party size, each nil when it is as it was. Answers a line to show when it
    /// couldn't be done, or nil when it was.
    let submit: (_ startsAt: Date?, _ partySize: Int?) async -> String?
    let onClose: () -> Void

    private enum Picking: String, Identifiable {
        case day, time
        var id: String { rawValue }
    }

    @State private var start: Date
    @State private var party: Int
    @State private var picking: Picking?
    @State private var working = false
    @State private var problem: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    init(reservation: Reservation, now: Date, calendar: Calendar, onOpenSite: @escaping () -> Void = {},
         submit: @escaping (_ startsAt: Date?, _ partySize: Int?) async -> String?, onClose: @escaping () -> Void) {
        self.reservation = reservation
        self.now = now
        self.calendar = calendar
        self.onOpenSite = onOpenSite
        self.submit = submit
        self.onClose = onClose
        _start = State(initialValue: reservation.startsAt)
        _party = State(initialValue: reservation.partySize)
    }

    private var isLore: Bool { reservation.provider == .lore }
    private var moved: Bool { start != reservation.startsAt }
    private var resized: Bool { party != reservation.partySize }
    /// A new time has to be one a table can be at: the same window the store keeps.
    private var tooLate: Bool { moved && start <= now }
    private var tooFar: Bool { moved && !ReservationRules.isValidStart(start, now: now) && start > now }
    private var line: String? {
        if tooLate { return ReservationCopy.line(for: .past) }
        if tooFar { return ReservationCopy.line(for: .tooFar) }
        return problem
    }
    private var canSubmit: Bool { (moved || resized) && !tooLate && !tooFar && !working }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LNSheetHeader(kicker: ReservationCopy.changeKicker, title: reservation.venue.name)
                Text(isLore ? ReservationCopy.changeAsksVenue(reservation.venue.name) : ReservationCopy.changeFirst(on: reservation.provider))
                    .scaledFont(size: 15).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                if !isLore {
                    WeekPill(title: ReservationCopy.open(reservation.provider), height: 48, horizontal: 20, action: onOpenSite)
                        .padding(.top, 12)
                        .accessibilityIdentifier("reservation.openSite")
                }
                fields.padding(.top, 16)
                if let line {
                    Text(line).scaledFont(size: 14, weight: .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12).padding(.horizontal, 16)
                        .background(LN.fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .padding(.top, 14)
                }
                WeekType.row(typeSize, spacing: 10) {
                    WeekPill(title: ReservationCopy.notNow, height: 54, horizontal: 20, action: onClose)
                    LNButton(title: isLore ? ReservationCopy.ask(venue: reservation.venue.name) : ReservationCopy.update,
                             disabled: !canSubmit, glow: false, action: send)
                        .accessibilityIdentifier("reservation.change.submit")
                }
                .padding(.top, 18)
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .disabled(working)
        .sheet(item: $picking) { which in picker(which) }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 0) {
            field(ReservationCopy.newTime) {
                WeekType.row(typeSize, spacing: 10) {
                    pill(ReservationCopy.day(start, calendar: calendar), label: ReservationCopy.label(.day), id: "reservation.change.day") {
                        picking = .day
                    }
                    pill(ReservationCopy.time(start, calendar: calendar), label: ReservationCopy.label(.time), id: "reservation.change.time") {
                        picking = .time
                    }
                }
            }
            Rectangle().fill(LN.line).frame(height: 1)
            field(ReservationCopy.label(.partySize)) {
                HStack(spacing: 12) {
                    step("minus", "One fewer", enabled: party > 1) { party = max(1, party - 1) }
                    Text(ReservationCopy.table(for: party)).scaledFont(size: 15.5, weight: .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                    step("plus", "One more", enabled: party < ReservationRules.maxParty) {
                        party = min(ReservationRules.maxParty, party + 1)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ReservationCopy.table(for: party))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: party = min(ReservationRules.maxParty, party + 1)
                    case .decrement: party = max(1, party - 1)
                    @unknown default: break
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(LN.bg, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(WeekType.mono(11.5)).foregroundColor(LN.text2)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }

    private func pill(_ value: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(value).scaledFont(size: 15.5, weight: .semibold).foregroundColor(LN.text)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(Capsule().fill(LN.fill))
                .contentShape(Capsule())
        }
        .buttonStyle(WeekPressStyle(scale: 0.96))
        .accessibilityLabel("\(label), \(value)")
        .accessibilityIdentifier(id)
    }

    private func step(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            FaceliftHaptics.selection()
            action()
        } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundColor(LN.text)
                .frame(width: 44, height: 44).background(Circle().fill(LN.fill))
                .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(WeekPressStyle(scale: 0.92))
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    @ViewBuilder private func picker(_ which: Picking) -> some View {
        switch which {
        case .day:
            ReservationWhenSheet(asks: .day, value: start, range: now...now.addingTimeInterval(ReservationRules.latestStart),
                                 calendar: calendar) { picked in
                start = Self.moving(start, toDayOf: picked, calendar: calendar)
                picking = nil
            }
        case .time:
            ReservationWhenSheet(asks: .time, value: start, range: nil, calendar: calendar) { picked in
                start = Self.moving(start, toTimeOf: picked, calendar: calendar)
                picking = nil
            }
        }
    }

    /// `date`'s time of day, on `day`'s day.
    static func moving(_ date: Date, toDayOf day: Date, calendar: Calendar) -> Date {
        let clock = calendar.dateComponents([.hour, .minute], from: date)
        return calendar.date(bySettingHour: clock.hour ?? 20, minute: clock.minute ?? 0, second: 0, of: day) ?? date
    }

    /// `date`'s day, at `clock`'s time of day.
    static func moving(_ date: Date, toTimeOf clock: Date, calendar: Calendar) -> Date {
        let time = calendar.dateComponents([.hour, .minute], from: clock)
        return calendar.date(bySettingHour: time.hour ?? 20, minute: time.minute ?? 0, second: 0, of: date) ?? date
    }

    private func send() {
        guard canSubmit else { return }
        working = true
        problem = nil
        FaceliftHaptics.answer()
        let startsAt = moved ? start : nil, partySize = resized ? party : nil
        Task { @MainActor in
            let failed = await submit(startsAt, partySize)
            working = false
            if let failed {
                FaceliftHaptics.error()
                problem = failed
                UIAccessibility.post(notification: .announcement, argument: failed)
            }
        }
    }
}

// MARK: - The details, wired to what is kept

/// The text "Send the details" hands the share sheet.
private struct ReservationShareText: Identifiable {
    let id = UUID()
    let text: String
}

/// The details page as the plan's page opens it: it marks the revision seen, reads the reminder's
/// standing, and does what the buttons ask through `Reservations`.
private struct ReservationDetailHost: View {
    @State var sight: ReservationSight
    let plan: PlanInvite
    @ObservedObject var model: Reservations
    @ObservedObject var plans: WeekPlans
    let now: () -> Date
    let calendar: Calendar
    let onPlanChanged: (PlanInvite) -> Void
    let onClose: () -> Void

    @State private var reminder: ReservationReminderRules.Standing?
    @State private var problem: String?
    @State private var changing = false
    @State private var sharing: ReservationShareText?

    private var reservation: Reservation { sight.reservation }

    var body: some View {
        ReservationDetailSheet(sight: sight, reminder: reminder, problem: problem, now: now(), calendar: calendar, act: act)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(34)
            .presentationBackground(LN.card)
            .task {
                reminder = await model.reminderStanding(for: reservation)
                // Opening it is seeing it: the change has been said, and the card goes back to the time.
                await model.markSeen(reservation)
            }
            .sheet(isPresented: $changing) {
                ReservationChangeSheet(reservation: reservation, now: now(), calendar: calendar,
                                       onOpenSite: { ReservationPlanLinks.openSite(for: reservation) },
                                       submit: change, onClose: { changing = false })
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(34)
                    .presentationBackground(LN.card)
            }
            .sheet(item: $sharing) { text in ShareSheet(items: [text.text]) }
    }

    private func act(_ intent: ReservationDetailIntent) {
        problem = nil
        switch intent {
        case .maps:
            ReservationPlanLinks.openInMaps(reservation.venue)
        case .manage:
            ReservationPlanLinks.openManage(reservation)
        case .send:
            FaceliftHaptics.play(.open)
            sharing = ReservationShareText(text: ReservationGroup.shareText(reservation, link: plan.link, calendar: calendar))
        case .change:
            FaceliftHaptics.play(.open)
            changing = true
        case .cancel:
            Task { @MainActor in
                guard await model.cancel(reservation) != nil else { return fail(ReservationCopy.cancelFailed) }
                await reread()
                reminder = await model.reminderStanding(for: reservation)
            }
        case .takeOff:
            Task { @MainActor in
                if await model.takeOff(reservation) { onClose() } else { fail(ReservationCopy.changeFailed) }
            }
        case .offer(let accept):
            guard let request = sight.request else { return }
            FaceliftHaptics.answer()
            Task { @MainActor in
                guard case .success = await model.answer(accept ? .acceptOffer : .turnDownOffer, on: request) else {
                    return fail(ReservationCopy.answerFailed)
                }
                await reread()
                reminder = await model.reminderStanding(for: reservation)
            }
        case .reminder(let on):
            FaceliftHaptics.selection()
            Task { @MainActor in
                let standing = await model.setReminder(on, for: reservation)
                reminder = standing
                if let line = standing.flatMap({ ReservationReminderRules.line(for: $0, now: now(), calendar: calendar) }) {
                    UIAccessibility.post(notification: .announcement, argument: line)
                }
            }
        }
    }

    /// The change sheet's answer: nil when it was done, or the line to show.
    @MainActor private func change(startsAt: Date?, partySize: Int?) async -> String? {
        if reservation.provider == .lore {
            guard await model.askToChange(reservation, startsAt: startsAt, partySize: partySize) else { return ReservationCopy.askFailed }
        } else {
            guard let outcome = await model.change(reservation, startsAt: startsAt, partySize: partySize, plan: plan, plans: plans)
            else { return ReservationCopy.changeFailed }
            if let saved = outcome.savedPlan { onPlanChanged(saved) }
            if outcome.planNotMoved { problem = ReservationCopy.planNotMoved }
        }
        await reread()
        reminder = await model.reminderStanding(for: reservation)
        changing = false
        return nil
    }

    /// The reservation as it stands now. What this person did is nothing new to them.
    @MainActor private func reread() async {
        guard let fresh = await model.sight(onPlan: plan.id, calendar: calendar), fresh.reservation.id == reservation.id else { return }
        sight = fresh
    }

    private func fail(_ line: String) {
        FaceliftHaptics.error()
        problem = line
        UIAccessibility.post(notification: .announcement, argument: line)
    }
}

/// Where the details page's links go. Lore opens them in Maps or the browser and reads nothing back.
enum ReservationPlanLinks {
    /// The venue in Apple Maps: its name at its spot, or a search for its name and address.
    static func mapsURL(for venue: ReservationVenue) -> URL? {
        AppleMapsLink.url(for: PlaceRef(name: venue.name, latitude: venue.latitude, longitude: venue.longitude,
                                        area: venue.address ?? venue.area))
    }

    /// The site's own page for the booking, for the booker: the manage link when it is one of the
    /// site's own, else the site's front page. Nil for a table asked for through Lore.
    static func siteURL(for reservation: Reservation) -> URL? {
        if let manage = ReservationRules.manageURL(reservation.confirmation.manageURL, for: reservation.provider) { return manage }
        return reservation.provider.linkHosts.first.flatMap { URL(string: "https://" + $0) }
    }

    static func openInMaps(_ venue: ReservationVenue) {
        if let url = mapsURL(for: venue) { UIApplication.shared.open(url) }
    }

    /// "Manage on Resy": only ever the manage link itself, checked again against the site's own hosts.
    static func openManage(_ reservation: Reservation) {
        if let url = ReservationRules.manageURL(reservation.confirmation.manageURL, for: reservation.provider) {
            UIApplication.shared.open(url)
        }
    }

    /// "Open Resy", from the change page.
    static func openSite(for reservation: Reservation) {
        if let url = siteURL(for: reservation) { UIApplication.shared.open(url) }
    }
}

// MARK: - Screenshots

#if DEBUG
/// Part 4's screenshot screens. Every name starts with `reservation-` and is listed with its `-dark`
/// twin (`ReservationScaffoldAppTests` checks). Made-up data (`ReservationSeed`): New York, January
/// 2027, no session, no network, and nothing is kept or scheduled. The plan screens draw the real
/// `PlanInviteView` with the strip given `.allOn` through the environment.
enum ReservationPlanShots {
    static let plain = ["reservation-plan-booker", "reservation-plan-member", "reservation-plan-moved",
                        "reservation-plan-cancelled", "reservation-detail-booker", "reservation-detail-member",
                        "reservation-change", "reservation-change-lore", "reservation-cancel-ask",
                        "reservation-reminder-on", "reservation-reminder-off-today"]
    static let names: [String] = plain + plain.map { $0 + ReservationShotNames.dark }

    private static let calendar = ReservationSeed.calendar
    private static let now = ReservationSeed.now
    private static let you = ReservationSeed.you
    private static let link = String(repeating: "0a", count: 16)

    private static func friend(_ name: String) -> SBFriend {
        SBFriend(id: name, username: name.lowercased(), displayName: name, avatarUrl: nil)
    }

    /// The seed's reservations as you see them, on a store of their own, with a scheduler that only records.
    @MainActor static func model() -> Reservations {
        Reservations(store: ReservationSeed.store(), reminders: FakeReservationReminderScheduler(),
                     wishes: ReservationReminderWishes(defaults: UserDefaults(suiteName: "ReservationPlanShots") ?? .standard),
                     flags: .allOn, me: { ReservationSeed.you }, myName: { ReservationSeed.yourName },
                     now: { ReservationSeed.now }, calendar: calendar,
                     mine: ReservationSeed.reservations())
    }

    /// The seed reservation on a plan as you see it, before anything is read: what the seed's store
    /// then says too (`ReservationPlanAppTests` checks), so the page doesn't change under the picture.
    static func sight(_ reservation: Reservation, request: ReservationRequest? = nil) -> ReservationSight {
        let seen = ReservationSeed.seen()[reservation.id]?[you] ?? 0
        return ReservationSight(reservation: ReservationStoreRules.asSeen(reservation, by: you), request: request,
                                seenRevision: seen, viewer: you, now: now, calendar: calendar)
    }

    /// The seed's plans as their pages would have them.
    static func invite(_ planId: String) -> PlanInvite {
        switch planId {
        case ReservationSeed.planDante, ReservationSeed.planDanteMoved:
            let start = planId == ReservationSeed.planDante ? ReservationSeed.at(16, 21, 15) : ReservationSeed.at(16, 21, 45)
            return PlanInvite(id: planId, title: "Saturday at Dante", startsAt: start,
                              stops: [InviteStop(name: "Dante", at: start, area: "Greenwich Village", category: .drinks)], look: .midnight,
                              ownerName: ReservationSeed.noah, isIn: true, stars: 3, people: [friend(ReservationSeed.jo)])
        case ReservationSeed.planPisellino:
            let start = ReservationSeed.at(13, 18, 30)
            return PlanInvite(id: planId, title: "Wednesday at Bar Pisellino", startsAt: start,
                              stops: [InviteStop(name: "Bar Pisellino", at: start, area: "West Village", category: .drinks)], look: .ember,
                              ownerName: ReservationSeed.sam, isIn: true, stars: 3, people: [friend(ReservationSeed.leo)])
        default:
            let start = ReservationSeed.at(14, 20)
            return PlanInvite(id: ReservationSeed.planCarbone, token: link, title: ReservationSeed.planCarboneTitle, startsAt: start,
                              stops: [InviteStop(name: "Carbone", at: start, area: "Greenwich Village", category: .dinner)], look: .dusk,
                              isMine: true, stars: 3, people: [friend(ReservationSeed.sam), friend(ReservationSeed.ava)])
        }
    }

    /// Plans that never ask a server anything.
    @MainActor static func offlinePlans() -> WeekPlans {
        WeekPlans(source: WeekPlansSource(sent: { [] }, joined: { [] }, remove: { _, _ in }, leave: { _ in }, cancel: { _ in }))
    }

    /// The plan's own page, with the strip drawn as it would be with the flag on.
    @MainActor private static func page(_ planId: String, _ reservation: Reservation) -> some View {
        PlanInviteView(invite: invite(planId), token: planId == ReservationSeed.planCarbone ? link : nil, onClose: {},
                       now: { ReservationSeed.now }, calendar: calendar)
            .environment(\.reservationPlanSetting,
                         ReservationPlanSetting(flags: .allOn, model: model(), plans: offlinePlans(), known: sight(reservation)))
    }

    @MainActor private static func detail(_ reservation: Reservation, reminder: ReservationReminderRules.Standing? = .off,
                                          asksToCancel: Bool = false) -> some View {
        ReservationDetailSheet(sight: sight(reservation), reminder: reminder, now: now, calendar: calendar,
                               asksToCancel: asksToCancel, act: { _ in })
            .background(LN.card)
    }

    @MainActor private static func change(_ reservation: Reservation) -> some View {
        ReservationChangeSheet(reservation: reservation, now: now, calendar: calendar, submit: { _, _ in nil }, onClose: {})
            .background(LN.card)
    }

    /// The screen called `name`, without its `-dark`: `ReservationShot` sets the appearance.
    @MainActor @ViewBuilder static func screen(_ name: String) -> some View {
        switch name {
        case "reservation-plan-booker": page(ReservationSeed.planCarbone, ReservationSeed.resy())
        case "reservation-plan-member": page(ReservationSeed.planDante, ReservationSeed.sevenRooms)
        case "reservation-plan-moved": page(ReservationSeed.planDanteMoved, ReservationSeed.sevenRoomsMoved)
        case "reservation-plan-cancelled": page(ReservationSeed.planPisellino, ReservationSeed.cancelled)
        case "reservation-detail-booker": detail(ReservationSeed.resy())
        case "reservation-detail-member": detail(ReservationSeed.sevenRoomsMoved)
        case "reservation-change": change(ReservationSeed.resy())
        case "reservation-change-lore": change(ReservationSeed.lore())
        case "reservation-cancel-ask": detail(ReservationSeed.resy(), asksToCancel: true)
        case "reservation-reminder-on": detail(ReservationSeed.sevenRooms, reminder: .set(ReservationSeed.at(16, 19, 15)))
        case "reservation-reminder-off-today": detail(ReservationSeed.tock(), reminder: .notThatDay)
        default: EmptyView()
        }
    }
}
#endif
