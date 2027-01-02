import SwiftUI
import UIKit
import LoreCore

// Asking a partner bar for a table from Lore, and the bar's answer (universe/reservations,
// docs/universe/reservations.md, section 12). Behind `LaunchFlags.reservationRequests`, off in every
// build. The bar's side is made up in this phase.
//
// Part 5: `ReservationRequestRow` (the row on a partner bar's page, H12), `ReservationPlanAskStrip` (the
// same ask on a plan that stops at a partner bar, drawn by `ReservationPlanStrip` where a table's card
// would be), `ReservationRequestSheet` (a time, a party size, an optional note, and what the bar will
// see), `ReservationRequestStatusView` (where it stands, with the asker's buttons) and, Debug only,
// `PartnerDeskView` (the bar's inbox) and `ReservationLiveDemo` (guest and bar on one store).
//
// The rules, the words and what a bar may see are LoreCore's (`ReservationRequestRules`,
// `ReservationCopy`, `PartnerDeskRow`). What is asked and answered goes through `Reservations`
// (ReservationsModel.swift). The bar gets a first name, the time, how many and a note, and the request
// page says so before anything is sent. Nothing here reaches the network.

// MARK: - What the row is given

/// What a page hands its request row through the environment. The defaults are the app's: the launch
/// flags (all off) and the shared model. Screenshots and tests pass their own, which is how the row is
/// drawn on the real place page without the flag being on.
struct ReservationRequestSetting {
    var flags: ReservationFlags = .launch
    /// The shared one unless a test or a screenshot passes its own.
    var model: Reservations? = nil
    /// What is drawn before the first read.
    var partner: ReservablePartner? = nil
    var sight: ReservationRequestSight? = nil
    /// Screenshots only (Debug builds): the page scrolls until the row shows.
    var revealsRow = false
}

private struct ReservationRequestSettingKey: EnvironmentKey {
    static let defaultValue = ReservationRequestSetting()
}

extension EnvironmentValues {
    var reservationRequestSetting: ReservationRequestSetting {
        get { self[ReservationRequestSettingKey.self] }
        set { self[ReservationRequestSettingKey.self] = newValue }
    }
}

// MARK: - What a sheet opens on

/// Where the request page starts.
struct ReservationRequestStart: Equatable {
    var partner: ReservablePartner
    var startsAt: Date
    var partySize: Int = 2
    var note: String = ""
    /// The plan the table is for. Its evening is then the plan's, and only the time is asked.
    var planId: String? = nil
}

/// The two pages a request has: asking, and where it stands.
enum ReservationRequestFlow: Identifiable, Equatable {
    case asking(ReservationRequestStart)
    case standing(ReservationRequestSight)

    var id: String {
        switch self {
        case .asking(let start): return "asking." + start.partner.id
        case .standing(let sight): return "standing." + sight.request.id
        }
    }
}

// MARK: - A partner bar's page: the row

/// "Request a table", under a partner bar's own links on its page (H12). It draws nothing unless the
/// bar takes requests, and with the flag off it draws nothing, reads nothing and never makes the
/// shared model. Once you have asked, the row says where your ask stands.
struct ReservationRequestRow: View {
    let venueId: String
    let name: String
    @Environment(\.reservationRequestSetting) private var setting

    var body: some View {
        if setting.flags.requests {
            ReservationRequestRowBody(venueId: venueId, name: name, model: setting.model ?? .shared,
                                      partner: setting.partner, sight: setting.sight)
            #if DEBUG
                .background { if setting.revealsRow { ReservationShotReveal() } }
            #endif
        }
    }
}

private struct ReservationRequestRowBody: View {
    let venueId: String
    let name: String
    @ObservedObject var model: Reservations
    @State private var partner: ReservablePartner?
    @State private var sight: ReservationRequestSight?
    @State private var flow: ReservationRequestFlow?

    init(venueId: String, name: String, model: Reservations, partner: ReservablePartner?, sight: ReservationRequestSight?) {
        self.venueId = venueId
        self.name = name
        self.model = model
        _partner = State(initialValue: partner)
        _sight = State(initialValue: sight)
    }

    /// Where your ask stands, when there is one with something to say.
    private var standing: String? { sight?.line }

    var body: some View {
        Group {
            if partner != nil || standing != nil {
                VStack(spacing: 0) {
                    Rectangle().fill(Facelift.Colors.line).frame(height: 1).padding(.horizontal, 16).accessibilityHidden(true)
                    Button(action: open) {
                        HStack(spacing: Theme.spaceSM) {
                            // One width, as the page's other rows, so the titles line up.
                            Image(systemName: "calendar.badge.clock").foregroundColor(Theme.accent).frame(minWidth: 24)
                                .accessibilityHidden(true)
                            Text(standing ?? ReservationCopy.requestTable)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: Theme.spaceSM)
                            Image(systemName: "chevron.right")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary).accessibilityHidden(true)
                        }
                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 16).padding(.vertical, Theme.spaceMD)
                        .frame(minHeight: Theme.minTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(standing ?? ReservationCopy.requestTable)
                    .accessibilityIdentifier("reservation.request.row")
                }
            }
        }
        // Read as it shows, and again whenever a store says something changed: the bar's answer reaches
        // the row as it is given.
        .task(id: model.changes) {
            model.listen()
            await read()
        }
        .sheet(item: $flow, onDismiss: { Task { await read() } }) { opened in
            ReservationRequestFlowSheet(flow: opened, model: model, onClose: { flow = nil })
        }
    }

    private func open() {
        FaceliftHaptics.play(.open)
        if let sight, standing != nil {
            flow = .standing(sight)
        } else if let partner {
            flow = .asking(ReservationRequestStart(
                partner: partner,
                startsAt: ReservationRequestRules.suggested(now: model.now, at: partner, calendar: model.calendar)))
        }
    }

    @MainActor private func read() async {
        let bar = await model.partner(venueId: venueId)
        if bar != partner { partner = bar }
        let fresh = await model.venueAsk(venueId: venueId)
        if fresh != sight { sight = fresh }
    }
}

// MARK: - A plan's page: the ask, before there is a table

/// On a plan that stops at a partner bar and has no reservation yet: "Request a table" for the plan's
/// owner, and once something has been asked, where it stands, for everyone on the plan. Only the asker
/// gets the buttons. `ReservationPlanStrip` draws it where the table's card would be; the plan's page is
/// always dark.
struct ReservationPlanAskStrip: View {
    let plan: PlanInvite
    let calendar: Calendar
    @ObservedObject var model: Reservations
    @State private var ask: ReservationPlanAsk?
    @State private var flow: ReservationRequestFlow?

    init(plan: PlanInvite, calendar: Calendar, model: Reservations, known: ReservationPlanAsk? = nil) {
        self.plan = plan
        self.calendar = calendar
        self.model = model
        _ask = State(initialValue: known)
    }

    var body: some View {
        Group {
            switch ask {
            case .standing(let sight):
                if let card = sight.card {
                    ReservationPlanCard(card: card) {
                        FaceliftHaptics.play(.open)
                        flow = .standing(sight)
                    }
                    .padding(.top, 14)
                }
            case .open(let partner, let startsAt):
                ReservationPlanAskRow(venue: partner.name) {
                    FaceliftHaptics.play(.open)
                    flow = .asking(ReservationRequestStart(partner: partner, startsAt: startsAt, planId: plan.id))
                }
                .padding(.top, 14)
            case nil:
                EmptyView()
            }
        }
        .task(id: model.changes) {
            model.listen()
            await read()
        }
        .sheet(item: $flow, onDismiss: { Task { await read() } }) { opened in
            ReservationRequestFlowSheet(flow: opened, model: model, onClose: { flow = nil })
        }
    }

    @MainActor private func read() async {
        let fresh = await model.planAsk(on: plan, calendar: calendar)
        if fresh != ask { ask = fresh }
    }
}

/// "Request a table" on the plan's page, which is always dark: the bar's name, and the way in.
struct ReservationPlanAskRow: View {
    let venue: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "calendar.badge.clock").font(.system(size: 17, weight: .semibold))
                    .foregroundColor(WeekDark.text)
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.12), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ReservationCopy.requestTable).scaledFont(size: 17, weight: .semibold).foregroundColor(WeekDark.text)
                    Text(venue).scaledFont(size: 13.5).foregroundColor(WeekDark.body)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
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
        .accessibilityLabel("\(ReservationCopy.requestTable), \(venue)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("reservation.request.plan")
    }
}

// MARK: - The request page

/// Asking a bar for a table: a time inside the bar's hours (or one of its set times that evening), a
/// party size, an optional note, and, before anything is sent, one strictly true line about what the bar
/// will see. What can't be asked is said as a plain fact about the bar, with no red.
struct ReservationRequestSheet: View {
    let partner: ReservablePartner
    /// The plan the table is for. Its evening is the plan's, and only the time is asked.
    var planId: String? = nil
    let now: Date
    let calendar: Calendar
    /// The bar's set times on an evening (a crawl's stop there). Nil leaves the ones it was handed.
    var loadSlots: ((Date) async -> [ReservableSlot])? = nil
    /// Sends it. Answers a line to show when it couldn't go, or nil when it went.
    let submit: (Reservations.Ask) async -> String?
    let onClose: () -> Void

    private enum Picking: String, Identifiable {
        case day, time
        var id: String { rawValue }
    }

    /// The evening, as the start of its day. A time past midnight is still that evening's.
    @State private var evening: Date
    /// The time of day, as a minute of the day.
    @State private var minute: Int
    @State private var party: Int
    @State private var name: String
    @State private var note: String
    @State private var slots: [ReservableSlot]
    @State private var slot: ReservableSlot?
    @State private var picking: Picking?
    @State private var working = false
    @State private var problem: String?
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    init(partner: ReservablePartner, startsAt: Date, partySize: Int = 2, firstName: String = "", note: String = "",
         slots: [ReservableSlot] = [], slot: ReservableSlot? = nil, planId: String? = nil, now: Date, calendar: Calendar,
         loadSlots: ((Date) async -> [ReservableSlot])? = nil, submit: @escaping (Reservations.Ask) async -> String?,
         onClose: @escaping () -> Void) {
        self.partner = partner
        self.planId = planId
        self.now = now
        self.calendar = calendar
        self.loadSlots = loadSlots
        self.submit = submit
        self.onClose = onClose
        let at = slot?.startsAt ?? startsAt
        let clock = calendar.dateComponents([.hour, .minute], from: at)
        _evening = State(initialValue: ReservationRequestRules.evening(of: at, at: partner, calendar: calendar))
        _minute = State(initialValue: (clock.hour ?? 20) * 60 + (clock.minute ?? 0))
        _party = State(initialValue: min(max(1, partySize), slot?.largestParty ?? partner.largestParty))
        _name = State(initialValue: firstName)
        _note = State(initialValue: note)
        _slots = State(initialValue: slots)
        _slot = State(initialValue: slot)
    }

    /// The time asked for: the set time's, or the chosen time on the chosen evening.
    private var start: Date {
        slot?.startsAt ?? ReservationRequestRules.time(onEvening: evening, hour: minute / 60, minute: minute % 60, at: partner,
                                                       calendar: calendar)
    }
    private var largest: Int { min(ReservationRules.maxParty, slot?.largestParty ?? partner.largestParty) }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedNote: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// What is wrong with the ask as it stands. A missing name is not said: the field asks for it.
    private var trouble: ReservationRequestProblem? {
        ReservationRequestRules.asking(time: start, partySize: party, now: now, partner: partner, slot: slot, calendar: calendar)
    }
    private var line: String? {
        if let trouble { return ReservationCopy.line(for: trouble, partner: partner) ?? ReservationCopy.askFailed }
        return problem
    }
    private var canSubmit: Bool { trouble == nil && !trimmedName.isEmpty && !working }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LNSheetHeader(kicker: ReservationCopy.requestKicker, title: partner.name)
                Text(ReservationCopy.takes(partner)).scaledFont(size: 15).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                fields.padding(.top, 16)
                if let line {
                    Text(line).scaledFont(size: 14, weight: .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12).padding(.horizontal, 16)
                        .background(LN.fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .padding(.top, 14)
                        .accessibilityIdentifier("reservation.request.line")
                }
                // Said before anything is sent, and strictly true: a note, when there is one, is named.
                Text(ReservationCopy.venueSees(partner.name, withNote: !trimmedNote.isEmpty))
                    .scaledFont(size: 14).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6).padding(.top, 16)
                    .accessibilityIdentifier("reservation.request.sees")
                WeekType.row(typeSize, spacing: 10) {
                    WeekPill(title: ReservationCopy.notNow, height: 54, horizontal: 20, action: onClose)
                    LNButton(title: ReservationCopy.ask(venue: partner.name), disabled: !canSubmit, glow: false, action: send)
                        .accessibilityIdentifier("reservation.request.submit")
                }
                .padding(.top, 16)
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .disabled(working)
        .sheet(item: $picking) { which in picker(which) }
        .task(id: evening) {
            guard let loadSlots else { return }
            let found = await loadSlots(evening)
            if found != slots { slots = found }
            if let chosen = slot, !found.contains(chosen) { slot = nil }
        }
    }

    // MARK: When, how many, who and a note

    private var fields: some View {
        VStack(alignment: .leading, spacing: 0) {
            field(ReservationCopy.whenLabel) {
                WeekType.row(typeSize, spacing: 10) {
                    if planId == nil {
                        pill(ReservationCopy.day(evening, calendar: calendar), label: ReservationCopy.label(.day),
                             id: "reservation.request.day") { picking = .day }
                    } else {
                        // The plan's evening: said, not asked.
                        Text(ReservationCopy.day(evening, calendar: calendar)).scaledFont(size: 15.5, weight: .semibold)
                            .foregroundColor(LN.text).frame(minHeight: 44)
                    }
                    pill(ReservationCopy.time(start, calendar: calendar), label: ReservationCopy.label(.time),
                         id: "reservation.request.time") { picking = .time }
                }
            }
            if !slots.isEmpty {
                divider
                field(ReservationCopy.slotsLabel) {
                    ForEach(slots) { one in chip(one) }
                }
            }
            divider
            field(ReservationCopy.label(.partySize)) {
                HStack(spacing: 12) {
                    step("minus", "One fewer", enabled: party > 1) { party = max(1, party - 1) }
                    Text(ReservationCopy.table(for: party)).scaledFont(size: 15.5, weight: .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                    step("plus", "One more", enabled: party < largest) { party = min(largest, party + 1) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ReservationCopy.table(for: party))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: party = min(largest, party + 1)
                    case .decrement: party = max(1, party - 1)
                    @unknown default: break
                    }
                }
            }
            divider
            field(ReservationCopy.firstNameLabel) {
                TextField(ReservationCopy.firstNamePlaceholder, text: $name)
                    .scaledFont(size: 15.5, weight: .semibold)
                    .foregroundColor(LN.text)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($typing)
                    .frame(minHeight: 44)
                    .onChange(of: name) { _, new in
                        if new.count > ReservationRequestRules.maxFirstName {
                            name = String(new.prefix(ReservationRequestRules.maxFirstName))
                        }
                    }
                    .accessibilityLabel(ReservationCopy.firstNamePlaceholder)
                    .accessibilityIdentifier("reservation.request.name")
            }
            divider
            field(ReservationCopy.noteLabel) {
                TextField(ReservationCopy.notePlaceholder(partner.name), text: $note, axis: .vertical)
                    .scaledFont(size: 15)
                    .foregroundColor(LN.text)
                    .lineLimit(1...4)
                    .focused($typing)
                    .frame(minHeight: 44)
                    .onChange(of: note) { _, new in
                        if new.count > ReservationRules.maxNotes { note = String(new.prefix(ReservationRules.maxNotes)) }
                    }
                    .accessibilityLabel(ReservationCopy.notePlaceholder(partner.name))
                    .accessibilityIdentifier("reservation.request.note")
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

    /// One of the bar's set times that evening: "West Village crawl, stop 2", "9:30 PM to 10:15 PM".
    /// Chosen, the ask is for that time. Tapped again, it is for a time of your own.
    private func chip(_ one: ReservableSlot) -> some View {
        let chosen = slot?.id == one.id
        return Button {
            FaceliftHaptics.selection()
            if chosen {
                slot = nil
            } else {
                slot = one
                party = min(party, one.largestParty ?? partner.largestParty)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle").font(.system(size: 18, weight: .semibold))
                    .foregroundColor(chosen ? LN.pink : LN.text2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(one.label).scaledFont(size: 15, weight: .semibold).foregroundColor(LN.text)
                    Text(ReservationCopy.span(one, calendar: calendar)).font(WeekType.mono(12)).foregroundColor(LN.text2)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(chosen ? LN.pinkWash : LN.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.98))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(one.label), \(ReservationCopy.span(one, calendar: calendar))")
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("reservation.request.slot")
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
            let today = calendar.startOfDay(for: now)
            ReservationWhenSheet(asks: .day, value: max(evening, today),
                                 range: today...today.addingTimeInterval(ReservationRequestRules.maxAhead), calendar: calendar) { picked in
                evening = calendar.startOfDay(for: picked)
                slot = nil
                picking = nil
            }
        case .time:
            ReservationWhenSheet(asks: .time, value: start, range: nil, calendar: calendar) { picked in
                let clock = calendar.dateComponents([.hour, .minute], from: picked)
                minute = (clock.hour ?? 20) * 60 + (clock.minute ?? 0)
                // A time of your own is not the set time.
                slot = nil
                picking = nil
            }
        }
    }

    private func send() {
        guard canSubmit else { return }
        working = true
        problem = nil
        typing = false
        FaceliftHaptics.answer()
        let ask = Reservations.Ask(partner: partner, startsAt: start, partySize: party, firstName: trimmedName,
                                   note: trimmedNote.isEmpty ? nil : trimmedNote, slot: slot, planId: planId)
        Task { @MainActor in
            let failed = await submit(ask)
            working = false
            if let failed {
                FaceliftHaptics.error()
                problem = failed
                UIAccessibility.post(notification: .announcement, argument: failed)
            }
        }
    }
}

// MARK: - Where it stands

/// What a button on the status page asks for.
enum ReservationRequestIntent: Equatable {
    case accept, turnDown, takeBack, askAgain, cancel
}

/// Where a request stands: "Asked Juniper Room for 10:30 PM", then "Confirmed for 10:30 PM", or "Juniper
/// Room can do 10:45 PM instead" with "That works" and "No thanks", or "Juniper Room can't do 10:30 PM"
/// with "Ask for another time". Everyone on the plan reads the line. Only the person who asked gets the
/// buttons, the bar's deadline and their own note. It never says who else is coming.
struct ReservationRequestStatusView: View {
    let sight: ReservationRequestSight
    var problem: String? = nil
    var working = false
    let calendar: Calendar
    let act: (ReservationRequestIntent) -> Void

    var body: some View {
        ScrollView {
            ReservationRequestStatusContent(sight: sight, problem: problem, working: working, calendar: calendar, act: act)
                .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
    }
}

/// The status page's own content, without the page around it: the Debug demo stacks it above the
/// bar's desk.
struct ReservationRequestStatusContent: View {
    let sight: ReservationRequestSight
    var problem: String? = nil
    var working = false
    let calendar: Calendar
    let act: (ReservationRequestIntent) -> Void

    @State private var asksToCancel = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var request: ReservationRequest { sight.request }
    private var venue: String { sight.partner.name }
    /// The time the page is about: the table that stands, else the time asked for.
    private var shownTime: Date { ReservationRequestRules.standingTable(request)?.startsAt ?? request.requestedFor }
    private var shownParty: Int { ReservationRequestRules.standingTable(request)?.partySize ?? request.partySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LNSheetHeader(kicker: sight.isAsker ? ReservationCopy.requestStatusKicker : ReservationCopy.requestKicker,
                          title: venue)
            if let line = sight.line {
                Text(line).scaledFont(size: 19, weight: .semibold).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                    .accessibilityIdentifier("reservation.request.standing")
            }
            if sight.isAsker {
                ForEach([ReservationCopy.requestKeeps(request, venue: venue, calendar: calendar),
                         ReservationCopy.requestAnswerBy(request, venue: venue, calendar: calendar)].compactMap { $0 },
                        id: \.self) { more in
                    Text(more).scaledFont(size: 15).foregroundColor(LN.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6).padding(.top, 8)
                }
            }
            if let said = request.venueNote {
                venueNote(said).padding(.top, 14)
            }
            summary.padding(.top, 14)
            if sight.isAsker {
                Text(ReservationCopy.venueSees(venue, withNote: request.note != nil))
                    .scaledFont(size: 14).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6).padding(.top, 14)
            }
            if let problem {
                Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12).padding(.horizontal, 16)
                    .background(LN.fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.top, 14)
            }
            if sight.isAsker { buttons.padding(.top, 18) }
        }
        .disabled(working)
        .confirmationDialog(ReservationCopy.cancelTitle, isPresented: $asksToCancel, titleVisibility: .visible) {
            Button(ReservationCopy.cancelIt, role: .destructive) { act(.cancel) }
            Button(ReservationCopy.keep, role: .cancel) {}
        } message: {
            Text(ReservationCopy.cancelMessage(.lore, venue: venue))
        }
    }

    /// What the bar wrote back, under its own name.
    private func venueNote(_ said: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ReservationCopy.venueNoteLabel(venue)).font(WeekType.mono(11.5)).foregroundColor(LN.text2)
            Text(said).scaledFont(size: 15.5).foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(LN.fill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// When and for how many. The asker's own note is theirs to read back: it was written for the bar,
    /// and nobody else on the plan is shown it.
    private var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            field(ReservationCopy.whenLabel) {
                Text(ReservationCopy.when(shownTime, calendar: calendar)).scaledFont(size: 17, weight: .semibold)
                    .foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(LN.line).frame(height: 1)
            field(ReservationCopy.label(.partySize)) {
                Text(ReservationCopy.table(for: shownParty)).scaledFont(size: 17, weight: .semibold)
                    .foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
            }
            if sight.isAsker, let note = request.note {
                Rectangle().fill(LN.line).frame(height: 1)
                field(ReservationCopy.noteLabel) {
                    Text(note).scaledFont(size: 15).foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(LN.bg, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(WeekType.mono(11.5)).foregroundColor(LN.text2)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }

    // MARK: The asker's buttons

    @ViewBuilder private var buttons: some View {
        switch request.status {
        case .alternateOffered:
            WeekType.row(typeSize, spacing: 10) {
                WeekPill(title: ReservationCopy.noThanks, height: 54, horizontal: 20) { act(.turnDown) }
                    .accessibilityIdentifier("reservation.request.turnDown")
                LNButton(title: ReservationCopy.thatWorks, glow: false) { act(.accept) }
                    .accessibilityIdentifier("reservation.request.accept")
            }
        case .requested:
            quiet(ReservationCopy.takeBack, id: "reservation.request.takeBack") { act(.takeBack) }
        case .cantDo, .cancelledByVenue, .expired, .withdrawn:
            LNButton(title: ReservationCopy.askAnother, glow: false) { act(.askAgain) }
                .accessibilityIdentifier("reservation.request.askAgain")
        case .confirmed:
            quiet(ReservationCopy.cancelIt, id: "reservation.request.cancel") { asksToCancel = true }
        }
    }

    private func quiet(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).scaledFont(size: 15.5).foregroundColor(LN.text2)
                .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(WeekPressStyle(scale: 0.98))
        .accessibilityIdentifier(id)
    }
}

// MARK: - The two pages, wired to what is kept

/// A request's pages as a sheet: asking, then where it stands. It does what the buttons ask through
/// `Reservations`, and reads the request again whenever a store says something changed, so the bar's
/// answer shows while the page is open.
struct ReservationRequestFlowSheet: View {
    @State private var flow: ReservationRequestFlow
    @ObservedObject var model: Reservations
    let onClose: () -> Void

    @State private var problem: String?
    @State private var working = false

    init(flow: ReservationRequestFlow, model: Reservations, onClose: @escaping () -> Void) {
        _flow = State(initialValue: flow)
        self.model = model
        self.onClose = onClose
    }

    var body: some View {
        Group {
            switch flow {
            case .asking(let start):
                ReservationRequestSheet(partner: start.partner, startsAt: start.startsAt, partySize: start.partySize,
                                        firstName: model.myFirstName ?? "", note: start.note, planId: start.planId,
                                        now: model.now, calendar: model.calendar,
                                        loadSlots: { evening in await model.slots(at: start.partner, on: evening) },
                                        submit: { ask in await send(ask) }, onClose: onClose)
            case .standing(let sight):
                ReservationRequestStatusView(sight: sight, problem: problem, working: working, calendar: model.calendar) { intent in
                    act(intent, on: sight)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
        .task(id: model.changes) {
            model.listen()
            guard case .standing(let sight) = flow,
                  let fresh = await model.sight(of: sight.request, partner: sight.partner), fresh != sight else { return }
            flow = .standing(fresh)
        }
    }

    /// The request page's answer: nil when it went, or the line to show.
    @MainActor private func send(_ ask: Reservations.Ask) async -> String? {
        switch await model.ask(ask) {
        case .success(let sent):
            problem = nil
            if let sight = await model.sight(of: sent, partner: ask.partner) { flow = .standing(sight) } else { onClose() }
            return nil
        case .failure(let why):
            return ReservationCopy.line(for: why, partner: ask.partner) ?? ReservationCopy.askFailed
        }
    }

    private func act(_ intent: ReservationRequestIntent, on sight: ReservationRequestSight) {
        problem = nil
        let request = sight.request
        if intent == .askAgain {
            FaceliftHaptics.play(.open)
            // A new ask, starting from the last one. The evening has to be one that can still be asked for.
            let again = request.requestedFor.addingTimeInterval(-ReservationRequestRules.lead) > model.now
                ? request.requestedFor
                : ReservationRequestRules.suggested(now: model.now, at: sight.partner, calendar: model.calendar)
            flow = .asking(ReservationRequestStart(partner: sight.partner, startsAt: again, partySize: request.partySize,
                                                   note: request.note ?? "", planId: request.planId))
            return
        }
        let action: ReservationRequestAction
        switch intent {
        case .accept: action = .acceptOffer
        case .turnDown: action = .turnDownOffer
        case .takeBack, .cancel: action = .withdraw
        case .askAgain: return
        }
        working = true
        FaceliftHaptics.answer()
        Task { @MainActor in
            let result = await model.answer(action, on: request)
            working = false
            switch result {
            case .success(let kept):
                // Taken back, there is nothing left to show.
                if kept.status == .withdrawn { return onClose() }
                if let fresh = await model.sight(of: kept, partner: sight.partner) { flow = .standing(fresh) }
            case .failure:
                FaceliftHaptics.error()
                problem = ReservationCopy.answerFailed
                UIAccessibility.post(notification: .announcement, argument: ReservationCopy.answerFailed)
            }
        }
    }
}

// MARK: - The bar's side, and screenshots (Debug only)

#if DEBUG
/// The bar's inbox for one made-up partner: what a bar gets about each request (`PartnerDeskRow`: a
/// first name, a party size, a time, a note, a set time's label, a status) and its three answers.
/// Debug only, reachable only as a screenshot screen, on made-up data. It acts on the same store the
/// guest's pages read, which is what makes a status live.
struct PartnerDeskView: View {
    let partner: ReservablePartner
    let store: any ReservationRequestStore
    var now: () -> Date = Date.init
    let calendar: Calendar

    @State private var rows: [PartnerDeskRow]
    /// The row whose other times are showing.
    @State private var offering: String?

    init(partner: ReservablePartner, store: any ReservationRequestStore, now: @escaping () -> Date = Date.init,
         calendar: Calendar, known: [PartnerDeskRow] = [], offering: String? = nil) {
        self.partner = partner
        self.store = store
        self.now = now
        self.calendar = calendar
        _rows = State(initialValue: known)
        _offering = State(initialValue: offering)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(partner.name.lowercased()).font(WeekType.mono(12)).foregroundColor(LN.text2)
            Text(ReservationCopy.deskTitle).font(WeekType.serif(28)).tracking(-0.5).foregroundColor(LN.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .accessibilityAddTraits(.isHeader)
            Text(ReservationCopy.deskSees).scaledFont(size: 14).foregroundColor(LN.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            if rows.isEmpty {
                Text(ReservationCopy.deskEmpty).scaledFont(size: 15.5, weight: .semibold).foregroundColor(LN.text)
                    .padding(.top, 18)
            }
            ForEach(rows) { row in
                card(row).padding(.top, 12)
            }
            Text(ReservationCopy.deskMock).font(WeekType.mono(11.5)).foregroundColor(LN.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            await read()
            for await _ in store.changes() { await read() }
        }
    }

    private func card(_ row: PartnerDeskRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.firstName).scaledFont(size: 17, weight: .semibold).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(ReservationCopy.deskStatus(row.status)).font(WeekType.mono(11.5, medium: true)).foregroundColor(LN.text)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(LN.fill, in: Capsule())
            }
            Text(ReservationCopy.table(for: row.partySize) + " \u{00B7} " + ReservationCopy.when(row.time, calendar: calendar))
                .scaledFont(size: 15).foregroundColor(LN.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            if let label = row.slotLabel {
                Text(label).font(WeekType.mono(12)).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
            if let note = row.note {
                Text(note).scaledFont(size: 14.5).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
            answers(row)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LN.bg, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desk.row")
    }

    @ViewBuilder private func answers(_ row: PartnerDeskRow) -> some View {
        switch row.status {
        case .requested, .alternateOffered:
            FlowingPills {
                if row.status == .requested {
                    WeekPill(title: ReservationCopy.deskConfirm, fill: LN.text, ink: LN.bg) { send(.confirm, on: row) }
                        .accessibilityIdentifier("desk.confirm")
                }
                WeekPill(title: ReservationCopy.deskOffer, fill: LN.fill, ink: LN.text) {
                    offering = offering == row.id ? nil : row.id
                }
                .accessibilityIdentifier("desk.offer")
                WeekPill(title: ReservationCopy.deskCantDo, fill: LN.fill, ink: LN.text) { send(.cantDo(note: nil), on: row) }
                    .accessibilityIdentifier("desk.cantDo")
            }
            .padding(.top, 12)
            if offering == row.id {
                // Another time: a quarter of an hour, half an hour, or three quarters later.
                FlowingPills {
                    ForEach([15, 30, 45], id: \.self) { later in
                        let time = row.time.addingTimeInterval(TimeInterval(later * 60))
                        WeekPill(title: ReservationCopy.time(time, calendar: calendar), fill: LN.pinkWash, ink: LN.text) {
                            send(.offer(time: time, note: nil), on: row)
                        }
                        .accessibilityIdentifier("desk.offer.\(later)")
                    }
                }
                .padding(.top, 8)
            }
        case .confirmed:
            WeekPill(title: ReservationCopy.deskCancel, fill: LN.fill, ink: LN.text) { send(.cancel(note: nil), on: row) }
                .padding(.top, 12)
                .accessibilityIdentifier("desk.cancel")
        case .cantDo, .withdrawn, .cancelledByVenue, .expired:
            EmptyView()
        }
    }

    private func send(_ action: ReservationRequestAction, on row: PartnerDeskRow) {
        FaceliftHaptics.answer()
        offering = nil
        Task { @MainActor in
            // An answer that can't follow where the request stands (the guest moved first) is just not taken.
            _ = try? await store.send(action, on: row.id, draft: nil, by: .venue, at: now())
            await read()
        }
    }

    @MainActor private func read() async {
        let fresh = await store.desk(partnerId: partner.id)
        if fresh != rows { rows = fresh }
    }
}

/// Pills side by side when every title fits whole, else one under the other (always at the largest
/// text sizes): a title is never cut short.
private struct FlowingPills<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) { content() }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { content() }
                VStack(alignment: .leading, spacing: 8) { content() }
            }
        }
    }
}

/// Screenshots only: scrolls the page the row is on until the row shows. A bar's page is long, and its
/// links sit below the first screenful.
private struct ReservationShotReveal: UIViewRepresentable {
    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ view: Marker, context: Context) {}

    final class Marker: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            guard window != nil else { return }
            // Again as the page settles: its photos and its map arrive after the row does.
            for delay in [0.1, 0.6, 1.5, 2.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.reveal() }
            }
        }

        private func reveal() {
            var above = superview
            while let view = above, !(view is UIScrollView) { above = view.superview }
            guard window != nil, let scroll = above as? UIScrollView else { return }
            let row = convert(bounds, to: scroll)
            let top = -scroll.adjustedContentInset.top
            let end = max(top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            let y = min(max(row.midY - scroll.bounds.height * 0.6, top), end)
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
        }
    }
}

/// The demo of "live": the guest's status page above the bar's desk, on one store. A tap on the desk
/// changes the guest's page, and "That works" on the guest's page changes the desk.
struct ReservationLiveDemo: View {
    @StateObject private var model: Reservations
    private let store: InMemoryReservationRequestStore
    @State private var sight: ReservationRequestSight?
    @State private var problem: String?

    @MainActor
    init(request: ReservationRequest = ReservationSeed.request(.requested)) {
        let store = ReservationSeed.requestStore([request])
        self.store = store
        _model = StateObject(wrappedValue: ReservationRequestShots.model(requests: store))
        _sight = State(initialValue: ReservationRequestShots.sight(request))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let sight {
                    ReservationRequestStatusContent(sight: sight, problem: problem, calendar: ReservationSeed.calendar) { intent in
                        answer(intent, on: sight)
                    }
                    .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
                }
                Rectangle().fill(LN.line).frame(height: 1).padding(.horizontal, LN.edge)
                PartnerDeskView(partner: ReservationSeed.juniperRoom, store: store, now: { ReservationSeed.now },
                                calendar: ReservationSeed.calendar,
                                known: sight.map { [PartnerDeskRow($0.request)] } ?? [])
                    .padding(.horizontal, LN.edge).padding(.top, 18).padding(.bottom, 24)
            }
        }
        .background(LN.card)
        .task(id: model.changes) {
            model.listen()
            guard let fresh = await model.planAsk(on: ReservationRequestShots.juniperPlan, calendar: ReservationSeed.calendar),
                  case .standing(let now) = fresh else { return }
            if now != sight { sight = now }
        }
    }

    private func answer(_ intent: ReservationRequestIntent, on sight: ReservationRequestSight) {
        let action: ReservationRequestAction
        switch intent {
        case .accept: action = .acceptOffer
        case .turnDown: action = .turnDownOffer
        case .takeBack, .cancel: action = .withdraw
        case .askAgain: return
        }
        Task { @MainActor in
            guard case .success(let kept) = await model.answer(action, on: sight.request) else {
                problem = ReservationCopy.answerFailed
                return
            }
            problem = nil
            self.sight = await model.sight(of: kept, partner: sight.partner, calendar: ReservationSeed.calendar)
        }
    }
}

/// The real place page of an invented partner bar, with the row drawn as it would be with the flag on,
/// and scrolled to where the row is.
private struct ReservationPlaceRowShot: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        PlaceShotScreen(name: scheme == .dark ? "place-venue-dark" : "place-venue")
            .environment(\.reservationRequestSetting,
                         ReservationRequestSetting(flags: .allOn, model: ReservationRequestShots.placeModel(),
                                                   partner: ReservationRequestShots.placePartner, revealsRow: true))
    }
}

/// Part 5's screenshot screens. Every name starts with `reservation-` and is listed with its `-dark`
/// twin (`ReservationScaffoldAppTests` checks). Made-up data (`ReservationSeed`): New York, January
/// 2027, invented bars, no session, no network. Nothing is sent anywhere.
enum ReservationRequestShots {
    static let plain = ["reservation-request", "reservation-request-slot", "reservation-request-sent",
                        "reservation-request-confirmed", "reservation-request-offer", "reservation-request-cant",
                        "reservation-request-expired", "reservation-desk", "reservation-live", "reservation-place-row",
                        "reservation-plan-ask", "reservation-plan-asked"]
    static let names: [String] = plain + plain.map { $0 + ReservationShotNames.dark }

    private static let calendar = ReservationSeed.calendar
    private static let now = ReservationSeed.now
    private static let you = ReservationSeed.you

    /// The seed as you see it, with a request store of its own: the invented bars, the crawl's set time,
    /// and whatever requests are handed in.
    @MainActor static func model(requests: InMemoryReservationRequestStore = ReservationSeed.requestStore(),
                                 reservations: [Reservation] = []) -> Reservations {
        Reservations(store: InMemoryReservationStore(reservations: reservations, members: ReservationSeed.members(),
                                                     now: { ReservationSeed.now }),
                     requests: requests, slots: SeedSlotSource(), reminders: FakeReservationReminderScheduler(),
                     wishes: ReservationReminderWishes(defaults: UserDefaults(suiteName: "ReservationRequestShots") ?? .standard),
                     flags: .allOn, me: { ReservationSeed.you }, myName: { ReservationSeed.yourName },
                     now: { ReservationSeed.now }, calendar: calendar, mine: reservations)
    }

    /// The seed request as you, who asked, see it.
    static func sight(_ request: ReservationRequest, viewer: String = ReservationSeed.you) -> ReservationRequestSight {
        ReservationRequestSight(request: request, partner: ReservationSeed.juniperRoom, viewer: viewer, calendar: calendar)
    }

    /// The invented bar of the place screens (`PlaceShots.juniper`), as a partner that takes requests.
    static let placePartner = ReservablePartner(id: PlaceShots.juniper.id, name: PlaceShots.juniper.name, area: "West Village",
                                                latitude: PlaceShots.juniper.latitude, longitude: PlaceShots.juniper.longitude,
                                                takesRequests: true, opensAt: 17 * 60, closesAt: 26 * 60, largestParty: 10)

    @MainActor static func placeModel() -> Reservations {
        model(requests: InMemoryReservationRequestStore(partners: [placePartner], calendar: calendar))
    }

    /// Yours: the night that stops at Juniper Room. Jo and Leo are in.
    static let juniperPlan: PlanInvite = {
        let start = ReservationSeed.at(14, 21)
        let friends = [ReservationSeed.jo, ReservationSeed.leo].map {
            SBFriend(id: $0, username: $0.lowercased(), displayName: $0, avatarUrl: nil)
        }
        return PlanInvite(id: ReservationSeed.planJuniper, token: String(repeating: "0b", count: 16), title: "Thursday, West Village",
                          startsAt: start,
                          stops: [InviteStop(name: "Bar Pisellino", at: start, area: "West Village", latitude: 40.7331,
                                             longitude: -74.0030, category: .drinks),
                                  ReservationSeed.juniperStop],
                          look: .midnight, isMine: true, stars: 3, people: friends)
    }()

    /// The plan's own page, with the strip drawn as it would be with the flags on, and no table yet.
    @MainActor private static func planPage(_ requests: [ReservationRequest], known: ReservationPlanAsk) -> some View {
        PlanInviteView(invite: juniperPlan, token: juniperPlan.token, onClose: {}, now: { ReservationSeed.now }, calendar: calendar)
            .environment(\.reservationPlanSetting,
                         ReservationPlanSetting(flags: .allOn, model: model(requests: ReservationSeed.requestStore(requests)),
                                                plans: ReservationPlanShots.offlinePlans(), knownAsk: known))
    }

    @MainActor private static func asking(slot: ReservableSlot? = nil) -> some View {
        ReservationRequestSheet(partner: ReservationSeed.juniperRoom,
                                startsAt: slot?.startsAt ?? ReservationSeed.at(14, 22, 30),
                                partySize: slot == nil ? 6 : 8, firstName: ReservationSeed.yourName,
                                note: slot == nil ? "A birthday, nothing fancy." : "",
                                slots: slot.map { [$0] } ?? [], slot: slot,
                                planId: slot == nil ? ReservationSeed.planJuniper : nil, now: now, calendar: calendar,
                                submit: { _ in nil }, onClose: {})
            .background(LN.card)
    }

    @MainActor private static func standing(_ status: ReservationRequestStatus) -> some View {
        ReservationRequestStatusView(sight: sight(ReservationSeed.request(status)), calendar: calendar, act: { _ in })
            .background(LN.card)
    }

    /// The bar's inbox with one of each thing a bar can be looking at: a new ask, a set time's, an offer
    /// it made, and a table it confirmed.
    static let deskRequests: [ReservationRequest] = {
        var offered = ReservationSeed.request(.alternateOffered)
        var confirmed = ReservationSeed.request(.confirmed)
        var slot = ReservationSeed.slotRequest()
        // Each its own request, from its own made-up guest.
        offered = ReservationRequest(id: "seed-request-ava", partnerId: offered.partnerId, requestedBy: ReservationSeed.ava,
                                     firstName: ReservationSeed.ava, partySize: 4, requestedFor: ReservationSeed.at(15, 21),
                                     offered: ReservationSeed.at(15, 21, 30), status: .alternateOffered, history: offered.history,
                                     revision: offered.revision, expiresAt: offered.expiresAt)
        confirmed = ReservationRequest(id: "seed-request-leo", partnerId: confirmed.partnerId, requestedBy: ReservationSeed.leo,
                                       firstName: ReservationSeed.leo, partySize: 2, requestedFor: ReservationSeed.at(13, 19, 30),
                                       status: .confirmed, history: confirmed.history, revision: confirmed.revision,
                                       expiresAt: confirmed.expiresAt, confirmedFor: ReservationSeed.at(13, 19, 30), confirmedParty: 2)
        slot = ReservationRequest(id: slot.id, partnerId: slot.partnerId, slotId: slot.slotId, requestedBy: ReservationSeed.sam,
                                  firstName: ReservationSeed.sam, partySize: slot.partySize, requestedFor: slot.requestedFor,
                                  history: slot.history, expiresAt: slot.expiresAt)
        return [ReservationSeed.request(.requested), slot, offered, confirmed]
    }()

    /// What the desk draws before its first read: what the store then says too.
    static var deskRows: [PartnerDeskRow] {
        let order = ["seed-request-leo", "seed-request-juniper", "seed-request-ava", "seed-request-slot"]
        return order.compactMap { id in deskRequests.first { $0.id == id } }.map { request in
            PartnerDeskRow(request, slotLabel: request.slotId == nil ? nil : ReservationSeed.crawlSlot.label)
        }
    }

    /// The screen called `name`, without its `-dark`: `ReservationShot` sets the appearance.
    @MainActor @ViewBuilder static func screen(_ name: String) -> some View {
        switch name {
        case "reservation-request": asking()
        case "reservation-request-slot": asking(slot: ReservationSeed.crawlSlot)
        case "reservation-request-sent": standing(.requested)
        case "reservation-request-confirmed": standing(.confirmed)
        case "reservation-request-offer": standing(.alternateOffered)
        case "reservation-request-cant": standing(.cantDo)
        case "reservation-request-expired": standing(.expired)
        case "reservation-desk":
            ScrollView {
                PartnerDeskView(partner: ReservationSeed.juniperRoom, store: ReservationSeed.requestStore(deskRequests),
                                now: { ReservationSeed.now }, calendar: calendar, known: deskRows)
                    .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 24)
            }
            .background(LN.card)
        case "reservation-live": ReservationLiveDemo()
        case "reservation-place-row": ReservationPlaceRowShot()
        case "reservation-plan-ask":
            planPage([], known: .open(partner: ReservationSeed.juniperRoom, startsAt: ReservationSeed.at(14, 22, 30)))
        case "reservation-plan-asked":
            planPage([ReservationSeed.request(.requested)], known: .standing(sight(ReservationSeed.request(.requested))))
        default: EmptyView()
        }
    }
}
#endif
