import SwiftUI
import LoreCore

// Sharing or pasting a reservation, and the page that shows what Lore read (universe/reservations,
// docs/universe/reservations.md, section 11). Behind `LaunchFlags.reservationImport`, off in every build.
//
// Part 3: `ReservationRows` ("Add a reservation" and the kept ones, under "Plan a night" in Your plans),
// `ReservationPasteSheet`, `ReservationReviewSheet`, and `View.reservationImportSheet(isBusy:)`, which
// shows the review page for a `lore://reservation` link once the screen is free. The rules and every
// word are LoreCore's (`ReservationShareLink`, `ReservationPlan`, `ReservationMerge`, `ReservationCopy`);
// what is kept is `Reservations` (ReservationsModel.swift). Nothing here reaches the network.

// MARK: - Your plans: the rows

/// "Add a reservation", and a row for each reservation that is kept and not on a plan yet. It sits
/// inside Your plans' own stack of rows. With the flag off it draws nothing and touches nothing.
struct ReservationRows: View {
    var flags: ReservationFlags = .launch
    /// The shared ones unless a test or a screenshot passes its own.
    var model: Reservations? = nil
    var plans: WeekPlans? = nil

    var body: some View {
        if flags.importing {
            ReservationRowsList(model: model ?? .shared, plans: plans ?? .shared)
        }
    }
}

private struct ReservationRowsList: View {
    @ObservedObject var model: Reservations
    @ObservedObject var plans: WeekPlans
    @State private var request: ReservationImportRequest?

    /// A reservation whose plan is gone waits as a row again, once the plans have been read.
    private var waiting: [Reservation] {
        model.waiting(livePlanIds: plans.forWidget == nil ? nil : Set(plans.sent.map(\.id)))
    }

    var body: some View {
        VStack(spacing: 10) {
            ReservationAddRow {
                FaceliftHaptics.play(.open)
                request = ReservationImportRequest(start: .paste)
            }
            ForEach(waiting) { reservation in
                ReservationKeptRow(reservation: reservation, calendar: model.calendar) {
                    FaceliftHaptics.play(.open)
                    request = ReservationImportRequest(start: .kept(reservation))
                }
            }
        }
        .sheet(item: $request) { asked in
            ReservationImportSheet(request: asked, model: model, plans: plans, onClose: { request = nil })
        }
        .task { await model.refresh() }
    }
}

/// "Add a reservation", styled as `PlanMakeRow`.
struct ReservationAddRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Facelift.Colors.fill)
                    .frame(width: 52, height: 52)
                    .overlay(Image(systemName: "calendar.badge.plus").font(.system(size: 19, weight: .semibold))
                        .foregroundColor(Facelift.Colors.text))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ReservationCopy.add).font(WeekType.serif(21)).tracking(-0.015 * 21).foregroundColor(Facelift.Colors.text)
                    Text(ReservationCopy.addLine).scaledFont(size: 13).foregroundColor(Facelift.Colors.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .weekCard(26)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.985))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reservation.add")
    }
}

/// A kept reservation, styled as `WeekPlanRow`: when, where, and the table.
struct ReservationKeptRow: View {
    let reservation: Reservation
    let calendar: Calendar
    let action: () -> Void

    private var when: String { ReservationCopy.rowWhen(reservation.startsAt, calendar: calendar) }
    private var line: String { ReservationCopy.rowLine(reservation) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(when).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
                    Text(reservation.venue.name).font(WeekType.serif(21)).tracking(-0.015 * 21).foregroundColor(Facelift.Colors.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                    Text(line).scaledFont(size: 13).foregroundColor(Facelift.Colors.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Facelift.Colors.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .weekCard(26)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.985))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([reservation.venue.name, when, line].joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - The sheet, from a paste to a plan

/// The plan maker, opened on a kept reservation.
private struct ReservationPlanning: Identifiable {
    let id = UUID()
    let draft: PlanDraft
}

/// One sheet for the whole of it: the paste page, the review page, and a kept reservation's page.
/// "Plan this night" opens the plan maker that is there today, over it.
struct ReservationImportSheet: View {
    let request: ReservationImportRequest
    @ObservedObject var model: Reservations
    @ObservedObject var plans: WeekPlans
    let onClose: () -> Void

    private enum Page {
        case paste(text: String, provider: ReservationProvider?, unread: Bool)
        case review(ParsedReservation)
        case kept(Reservation)
    }

    @State private var page: Page
    /// Goes up with each page, so a new page starts with its own answers.
    @State private var turn = 0
    @State private var problem: String?
    @State private var planning: ReservationPlanning?

    init(request: ReservationImportRequest, model: Reservations, plans: WeekPlans, onClose: @escaping () -> Void) {
        self.request = request
        self.model = model
        self.plans = plans
        self.onClose = onClose
        switch request.start {
        case .paste: _page = State(initialValue: .paste(text: "", provider: nil, unread: false))
        case .shared(.parsed(let parsed)): _page = State(initialValue: .review(parsed))
        case .shared(.unread(let provider, let text)): _page = State(initialValue: .paste(text: text, provider: provider, unread: true))
        case .kept(let reservation): _page = State(initialValue: .kept(reservation))
        }
    }

    var body: some View {
        content
            .id(turn)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(34)
            .presentationBackground(LN.card)
            .fullScreenCover(item: $planning) { night in
                PlanMakerView(draft: night.draft, onClose: {
                    planning = nil
                    onClose()
                })
            }
            // What is kept already decides whether a shared mail is new, a change or a cancellation.
            .task { await model.refresh() }
    }

    private var context: ReservationReviewContext {
        ReservationReviewContext(plans: plans.sent, canMake: plans.canMake, me: model.myId, now: model.now,
                                 calendar: model.calendar)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .paste(let text, let provider, let unread):
            ReservationPasteSheet(text: text, provider: provider, unread: unread, now: model.now, calendar: model.calendar,
                                  onRead: { show(.review($0)) },
                                  onType: { show(.review(ParsedReservation(provider: $0))) })
        case .review(let parsed):
            ReservationReviewSheet(mode: mode(for: parsed), context: context, problem: problem, act: act)
        case .kept(let reservation):
            ReservationReviewSheet(mode: .kept(reservation), context: context, problem: problem, act: act)
        }
    }

    private func mode(for parsed: ParsedReservation) -> ReservationReviewMode {
        switch model.step(for: parsed) {
        case .new: return .new(parsed)
        case .change(let kept, let startsAt, let partySize): return .change(kept, startsAt: startsAt, partySize: partySize)
        case .cancel(let kept): return .cancel(kept)
        case .already(let kept): return .already(kept)
        case .nothingToCancel: return .nothingToCancel(parsed)
        }
    }

    private func show(_ next: Page) {
        problem = nil
        page = next
        turn += 1
    }

    private func fail(_ line: String) {
        FaceliftHaptics.error()
        problem = line
        UIAccessibility.post(notification: .announcement, argument: line)
    }

    private func act(_ intent: ReservationReviewIntent, _ edits: ReservationEdits) async {
        problem = nil
        switch intent {
        case .close:
            onClose()
        case .apply:
            guard case .review(let parsed) = page else { return }
            if await model.apply(model.step(for: parsed), plans: plans) { onClose() } else { fail(ReservationCopy.changeFailed) }
        case .remove:
            guard case .kept(let reservation) = page else { return }
            if await model.remove(reservation) { onClose() } else { fail(ReservationCopy.changeFailed) }
        case .keep, .plan, .addTo:
            guard let kept = await keptOne(edits) else { return fail(ReservationCopy.keepFailed) }
            switch intent {
            case .plan:
                planning = ReservationPlanning(draft: ReservationPlan.draft(for: kept))
            case .addTo(let plan):
                if await model.add(kept, to: plan, plans: plans) { onClose() } else { fail(ReservationCopy.addFailed) }
            default:
                onClose()
            }
        }
    }

    /// The reservation the page is about, kept now if it wasn't yet. Once it is kept the page is its
    /// own, so a second tap can't keep it twice.
    private func keptOne(_ edits: ReservationEdits) async -> Reservation? {
        switch page {
        case .kept(let reservation):
            return reservation
        case .review(let parsed):
            guard let kept = await model.keep(parsed, edits: edits) else { return nil }
            show(.kept(kept))
            return kept
        case .paste:
            return nil
        }
    }
}

// MARK: - The paste page

/// "Add a reservation": a text box and the system's Paste button, which reads the pasteboard only on
/// that tap and never brings up the paste prompt. What is pasted is read on the phone.
struct ReservationPasteSheet: View {
    @State var text: String
    /// The site it looks like, when Lore recognised it and couldn't read it.
    @State var provider: ReservationProvider?
    /// It came from the share sheet, already unread.
    var unread = false
    let now: Date
    let calendar: Calendar
    let onRead: (ParsedReservation) -> Void
    let onType: (ReservationProvider) -> Void

    @State private var line: String?
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var shownLine: String? { line ?? (unread ? ReservationCopy.notRead(from: provider) : nil) }
    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LNSheetHeader(kicker: ReservationCopy.pasteKicker, title: ReservationCopy.pasteTitle)
                Text(ReservationCopy.pasteLine).scaledFont(size: 15).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                box.padding(.top, 16)
                PasteButton(payloadType: String.self) { strings in
                    guard let pasted = strings.first else { return }
                    DispatchQueue.main.async {
                        text = String(pasted.prefix(200_000))
                        read()
                    }
                }
                .buttonBorderShape(.capsule)
                .tint(LN.text)
                .padding(.top, 12)
                if let shownLine {
                    Text(shownLine).scaledFont(size: 14, weight: .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12).padding(.horizontal, 16)
                        .background(LN.fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .padding(.top, 14)
                }
                WeekType.row(typeSize, spacing: 10) {
                    if let provider, shownLine != nil {
                        WeekPill(title: ReservationCopy.typeItIn, height: 54, horizontal: 20) { onType(provider) }
                            .accessibilityIdentifier("reservation.type")
                    }
                    LNButton(title: ReservationCopy.read, disabled: isEmpty, glow: false, action: read)
                        .accessibilityIdentifier("reservation.read")
                }
                .padding(.top, 18)
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var box: some View {
        TextEditor(text: $text)
            .scaledFont(size: 15)
            .foregroundColor(LN.text)
            .scrollContentBackground(.hidden)
            .focused($typing)
            .frame(minHeight: 190, maxHeight: 280)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(LN.bg, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(ReservationCopy.pastePlaceholder).scaledFont(size: 15).foregroundColor(LN.text2)
                        .padding(.horizontal, 17).padding(.vertical, 18)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(ReservationCopy.pastePlaceholder)
            .accessibilityIdentifier("reservation.text")
    }

    private func read() {
        typing = false
        switch ReservationShareLink.read(ReservationSource(text: text, receivedAt: now), calendar: calendar) {
        case .parsed(let parsed):
            FaceliftHaptics.answer()
            onRead(parsed)
        case .unread(let site, _):
            provider = site
            say(ReservationCopy.notRead(from: site))
        case nil:
            provider = nil
            say(ReservationCopy.notRead(from: nil))
        }
    }

    private func say(_ words: String) {
        line = words
        UIAccessibility.post(notification: .announcement, argument: words)
    }
}

// MARK: - The review page

/// What the review page is showing.
enum ReservationReviewMode: Equatable {
    /// What was read, there to change, keep and plan.
    case new(ParsedReservation)
    /// One that is kept already, opened from its row.
    case kept(Reservation)
    /// A shared "updated" mail for one that is kept. Nil is "as it was".
    case change(Reservation, startsAt: Date?, partySize: Int?)
    /// A shared "cancelled" mail for one that is kept.
    case cancel(Reservation)
    /// Shared again, and nothing is different.
    case already(Reservation)
    /// A cancellation of something that was never kept.
    case nothingToCancel(ParsedReservation)
}

/// What a button on the review page asks for.
enum ReservationReviewIntent {
    case keep, plan, addTo(SentPlan), apply, remove, close
}

/// What the page knows besides the reservation: your open plans, and the clock.
struct ReservationReviewContext {
    var plans: [SentPlan] = []
    /// The server has nights people can join (`WeekPlans.canMake`). Without it, only "Keep it".
    var canMake = false
    var me: String?
    var now: Date
    var calendar: Calendar
}

/// What Lore read: the venue, the day and the time, the table, the site and the notes. Each line can
/// be changed. Anything missing is asked for plainly, with no red anywhere. Then "Plan this night"
/// (or "Add to …" when a plan of yours is on that evening) and "Keep it".
struct ReservationReviewSheet: View {
    let mode: ReservationReviewMode
    let context: ReservationReviewContext
    var problem: String? = nil
    let act: (ReservationReviewIntent, ReservationEdits) async -> Void

    private enum Picking: String, Identifiable {
        case day, time
        var id: String { rawValue }
    }

    @State private var edits: ReservationEdits
    @State private var picking: Picking?
    @State private var working = false
    @State private var asksToTakeOff = false
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    init(mode: ReservationReviewMode, context: ReservationReviewContext, problem: String? = nil,
         act: @escaping (ReservationReviewIntent, ReservationEdits) async -> Void) {
        self.mode = mode
        self.context = context
        self.problem = problem
        self.act = act
        if case .new(let parsed) = mode {
            _edits = State(initialValue: ReservationEdits(parsed))
        } else {
            _edits = State(initialValue: ReservationEdits())
        }
    }

    private var calendar: Calendar { context.calendar }

    /// The kept reservation the page is about, when it is about one.
    private var kept: Reservation? {
        switch mode {
        case .kept(let r), .cancel(let r), .already(let r): return r
        case .change(let r, _, _): return r
        case .new, .nothingToCancel: return nil
        }
    }

    private var parsed: ParsedReservation? {
        switch mode {
        case .new(let p), .nothingToCancel(let p): return p
        default: return nil
        }
    }

    private var provider: ReservationProvider { kept?.provider ?? parsed?.provider ?? .lore }

    private var title: String {
        let name = (kept?.venue.name ?? (isNew ? edits.venueName : parsed?.venue?.name) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? ReservationCopy.reviewTitle : name
    }

    private var isNew: Bool { if case .new = mode { return true } else { return false } }

    /// The line over the details when a shared mail is about one that is kept.
    private var headline: String? {
        switch mode {
        case .new, .kept: return nil
        case .change(let r, let startsAt, let partySize):
            return ReservationCopy.changeAsk(venue: r.venue.name, from: r.startsAt, to: startsAt, partySize: partySize, calendar: calendar)
        case .cancel(let r): return ReservationCopy.cancelAsk(onPlan: r.planId != nil)
        case .already: return ReservationCopy.already
        case .nothingToCancel: return ReservationCopy.nothingToCancel
        }
    }

    private var keepProblem: ReservationEdits.Problem? { edits.problem(now: context.now, calendar: calendar) }

    /// What can be done with the table: a plan, a stop on a plan that is there, or only keeping it.
    private var offer: ReservationPlan.Offer {
        if let kept {
            return ReservationPlan.offer(venue: kept.venue.name, startsAt: kept.startsAt, ownerId: context.me, plans: context.plans,
                                         canMake: context.canMake, now: context.now, calendar: calendar)
        }
        // Until the day and the time are both there, the page shows what it will offer.
        guard let start = edits.startsAt(calendar: calendar) else { return context.canMake ? .plan : .keepOnly }
        return ReservationPlan.offer(venue: edits.venueName, startsAt: start, ownerId: context.me, plans: context.plans,
                                     canMake: context.canMake, now: context.now, calendar: calendar)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LNSheetHeader(kicker: ReservationCopy.reviewKicker(provider), title: title)
                if let headline {
                    Text(headline).scaledFont(size: 17, weight: .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6).padding(.bottom, 14)
                }
                if isNew { fields } else if let kept { summary(kept) }
                if let line = ReservationCopy.line(for: isNew ? keepProblem : nil) ?? problem {
                    Text(line).scaledFont(size: 14, weight: .semibold).foregroundColor(LN.text)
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
        .scrollDismissesKeyboard(.interactively)
        .disabled(working)
        .sheet(item: $picking) { which in picker(which) }
        .confirmationDialog(ReservationCopy.takeOffTitle, isPresented: $asksToTakeOff, titleVisibility: .visible) {
            Button(ReservationCopy.takeOff, role: .destructive) { run(.remove) }
            Button(ReservationCopy.keep, role: .cancel) {}
        } message: {
            Text(ReservationCopy.takeOffLine(provider))
        }
    }

    // MARK: What was read, there to change

    private var fields: some View {
        VStack(alignment: .leading, spacing: 0) {
            field(ReservationCopy.label(.venue)) {
                TextField(ReservationCopy.ask(.venue), text: $edits.venueName, axis: .vertical)
                    .scaledFont(size: 18, weight: .semibold)
                    .foregroundColor(LN.text)
                    .lineLimit(1...3)
                    .focused($typing)
                    .submitLabel(.done)
                    .onChange(of: edits.venueName) { _, new in
                        // A line break is Done.
                        guard new.contains(where: \.isNewline) else { return }
                        edits.venueName = new.filter { !$0.isNewline }
                        typing = false
                    }
                    .accessibilityLabel(ReservationCopy.ask(.venue))
                    .accessibilityIdentifier("reservation.venue")
                if parsed?.confidence == .guess, !edits.venueName.isEmpty, edits.venueName == parsed?.venue?.name {
                    Text(ReservationCopy.checkName).scaledFont(size: 13).foregroundColor(LN.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            divider
            WeekType.row(typeSize, spacing: 12) {
                field(ReservationCopy.label(.day)) {
                    answer(edits.dayDate(calendar: calendar).map { ReservationCopy.day($0, calendar: calendar) }, asks: .day) {
                        picking = .day
                    }
                }
                field(ReservationCopy.label(.time)) {
                    answer(edits.timeDate(now: context.now, calendar: calendar).map { ReservationCopy.time($0, calendar: calendar) },
                           asks: .time) { picking = .time }
                }
            }
            divider
            field(ReservationCopy.label(.partySize)) { party }
            if let facts = facts(parsed?.confirmation) {
                Text(facts).scaledFont(size: 14).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
            }
            divider
            field(ReservationCopy.notesLabel) {
                TextField(ReservationCopy.notesPlaceholder, text: $edits.notes, axis: .vertical)
                    .scaledFont(size: 15)
                    .foregroundColor(LN.text)
                    .lineLimit(1...5)
                    .focused($typing)
                    .onChange(of: edits.notes) { _, new in
                        if new.count > ReservationRules.maxNotes { edits.notes = String(new.prefix(ReservationRules.maxNotes)) }
                    }
                    .accessibilityLabel(ReservationCopy.notesPlaceholder)
            }
            confirmation(parsed?.confirmation.number)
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

    /// A day or a time: what was read, or the question, as a pill that opens its picker. A question is
    /// outlined and an answer is filled, and neither is an error.
    private func answer(_ value: String?, asks field: ParsedReservation.Field, action: @escaping () -> Void) -> some View {
        Button {
            typing = false
            action()
        } label: {
            Text(value ?? ReservationCopy.ask(field)).scaledFont(size: 15.5, weight: value == nil ? .regular : .semibold)
                .foregroundColor(LN.text)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background { if value != nil { Capsule().fill(LN.fill) } }
                .overlay { if value == nil { Capsule().strokeBorder(LN.text2.opacity(0.5), lineWidth: 1) } }
                .contentShape(Capsule())
        }
        .buttonStyle(WeekPressStyle(scale: 0.96))
        .accessibilityLabel(value.map { "\(ReservationCopy.label(field)), \($0)" } ?? ReservationCopy.ask(field))
        .accessibilityIdentifier("reservation.\(field.rawValue)")
    }

    /// "Table for 4", with one fewer and one more. Asked for when it wasn't read.
    @ViewBuilder private var party: some View {
        if let size = edits.partySize {
            HStack(spacing: 12) {
                step("minus", "One fewer", enabled: size > 1) { edits.partySize = max(1, size - 1) }
                Text(ReservationCopy.table(for: size)).scaledFont(size: 15.5, weight: .semibold).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                step("plus", "One more", enabled: size < ReservationRules.maxParty) {
                    edits.partySize = min(ReservationRules.maxParty, size + 1)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ReservationCopy.table(for: size))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: edits.partySize = min(ReservationRules.maxParty, size + 1)
                case .decrement: edits.partySize = max(1, size - 1)
                @unknown default: break
                }
            }
        } else {
            answer(nil, asks: .partySize) { edits.partySize = 2 }
        }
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

    /// "Dining Room · Prepaid": facts about the table, from the confirmation.
    private func facts(_ confirmation: ReservationConfirmation?) -> String? {
        let parts = [confirmation?.experience, confirmation?.isPrepaid == true ? ReservationCopy.prepaid : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    /// The confirmation number, and who sees it: the booker, on this phone.
    @ViewBuilder private func confirmation(_ number: String?) -> some View {
        if let number, !number.isEmpty {
            divider
            field(ReservationCopy.confirmationLabel) {
                Text(number).font(WeekType.mono(15, medium: true, .body)).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text(ReservationCopy.onlyYou).scaledFont(size: 13).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: One that is kept

    private func summary(_ reservation: Reservation) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            field(ReservationCopy.whenLabel) {
                Text(ReservationCopy.when(reservation.startsAt, calendar: calendar)).scaledFont(size: 17, weight: .semibold)
                    .foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
            }
            divider
            field(ReservationCopy.label(.partySize)) {
                Text(ReservationCopy.rowLine(reservation)).scaledFont(size: 17, weight: .semibold)
                    .foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
                if let facts = facts(reservation.confirmation) {
                    Text(facts).scaledFont(size: 14).foregroundColor(LN.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let address = reservation.venue.address {
                divider
                field(ReservationCopy.label(.venue)) {
                    Text(address).scaledFont(size: 15).foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let notes = reservation.notes {
                divider
                field(ReservationCopy.notesLabel) {
                    Text(notes).scaledFont(size: 15).foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
                }
            }
            confirmation(reservation.confirmation.number)
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(LN.bg, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    // MARK: The buttons

    @ViewBuilder private var buttons: some View {
        switch mode {
        case .new:
            let blocked = keepProblem != nil
            switch offer {
            case .plan:
                pair(ReservationCopy.keep, .keep, then: ReservationCopy.planThisNight, .plan, id: "reservation.plan", blocked: blocked)
            case .addTo(let plan):
                pair(ReservationCopy.keep, .keep, then: ReservationCopy.addTo(plan.title), .addTo(plan), id: "reservation.addTo",
                     blocked: blocked)
            case .later(let from):
                fine(ReservationCopy.planLater(from: from, calendar: calendar)).padding(.bottom, 12)
                main(ReservationCopy.keep, .keep, id: "reservation.keep", blocked: blocked)
            case .keepOnly:
                main(ReservationCopy.keep, .keep, id: "reservation.keep", blocked: blocked)
            }
            fine(ReservationCopy.keepFine).padding(.top, 12)
        case .kept:
            switch offer {
            case .plan:
                main(ReservationCopy.planThisNight, .plan, id: "reservation.plan")
            case .addTo(let plan):
                main(ReservationCopy.addTo(plan.title), .addTo(plan), id: "reservation.addTo")
            case .later(let from):
                fine(ReservationCopy.planLater(from: from, calendar: calendar))
            case .keepOnly:
                EmptyView()
            }
            WeekPill(title: ReservationCopy.takeOff, height: 54) { asksToTakeOff = true }
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
        case .change:
            pair(ReservationCopy.notNow, .close, then: ReservationCopy.update, .apply, id: "reservation.update")
        case .cancel:
            pair(ReservationCopy.notNow, .close, then: ReservationCopy.takeOff, .apply, id: "reservation.takeOff")
        case .already, .nothingToCancel:
            main(ReservationCopy.done, .close, id: "reservation.done")
        }
    }

    private func main(_ title: String, _ intent: ReservationReviewIntent, id: String, blocked: Bool = false) -> some View {
        LNButton(title: title, disabled: blocked || working, glow: false) { run(intent) }
            .accessibilityIdentifier(id)
    }

    /// The quiet choice beside the main one. They stack at accessibility text sizes.
    private func pair(_ quiet: String, _ quietIntent: ReservationReviewIntent, then title: String, _ intent: ReservationReviewIntent,
                      id: String, blocked: Bool = false) -> some View {
        WeekType.row(typeSize, spacing: 10) {
            WeekPill(title: quiet, height: 54, horizontal: 20) { run(quietIntent) }
                .disabled(blocked && isNew)
                .opacity(blocked && isNew ? 0.45 : 1)
            main(title, intent, id: id, blocked: blocked)
        }
    }

    private func fine(_ words: String) -> some View {
        Text(words).font(WeekType.mono(11.5)).foregroundColor(LN.text2)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private func run(_ intent: ReservationReviewIntent) {
        guard !working else { return }
        typing = false
        working = true
        FaceliftHaptics.answer()
        let edits = self.edits
        Task { @MainActor in
            await act(intent, edits)
            working = false
        }
    }

    // MARK: The pickers

    @ViewBuilder private func picker(_ which: Picking) -> some View {
        switch which {
        case .day:
            ReservationWhenSheet(asks: .day, value: edits.dayDate(calendar: calendar) ?? context.now,
                                 range: context.now.addingTimeInterval(ReservationRules.earliestStart)...context.now.addingTimeInterval(ReservationRules.latestStart),
                                 calendar: calendar) { picked in
                edits.setDay(picked, calendar: calendar)
                picking = nil
            }
        case .time:
            ReservationWhenSheet(asks: .time, value: edits.timeDate(now: context.now, calendar: calendar) ?? usualTime,
                                 range: nil, calendar: calendar) { picked in
                edits.setTime(picked, calendar: calendar)
                picking = nil
            }
        }
    }

    /// 8 PM on the reservation's day: where the clock opens when the time wasn't read.
    private var usualTime: Date {
        calendar.date(bySettingHour: 20, minute: 0, second: 0, of: edits.dayDate(calendar: calendar) ?? context.now) ?? context.now
    }
}

/// The day, on a calendar, or the time, on a wheel. Nothing changes until Done.
struct ReservationWhenSheet: View {
    let asks: ParsedReservation.Field
    @State var value: Date
    let range: ClosedRange<Date>?
    let calendar: Calendar
    let onDone: (Date) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                LNSheetHeader(kicker: ReservationCopy.label(asks), title: ReservationCopy.ask(asks))
                if asks == .day, let range {
                    DatePicker(ReservationCopy.ask(asks), selection: $value, in: range, displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden()
                } else {
                    DatePicker(ReservationCopy.ask(asks), selection: $value, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel).labelsHidden()
                        .frame(maxWidth: .infinity)
                }
                LNButton(title: ReservationCopy.done, disabled: false, glow: false) { onDone(value) }
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .presentationDetents(asks == .day ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }
}

// MARK: - RootView: a reservation shared into Lore

/// RootView: shows the review page for a `lore://reservation` link (`ReservationImportRouter`). SwiftUI
/// can't present it over another sheet, so it waits, as a shared place does, until nothing else is on
/// screen. It also keeps your reservations read and tied to the plans they became. With the flag off
/// it hands its content back untouched, and nothing is read or watched.
struct ReservationImportSheetModifier: ViewModifier {
    var flags: ReservationFlags = .launch
    let isBusy: () -> Bool

    func body(content: Content) -> some View {
        if flags.importing {
            content.modifier(ReservationImportHost(isBusy: isBusy))
        } else {
            content
        }
    }
}

private struct ReservationImportHost: ViewModifier {
    @ObservedObject private var router = ReservationImportRouter.shared
    @ObservedObject private var model = Reservations.shared
    @ObservedObject private var plans = WeekPlans.shared
    let isBusy: () -> Bool
    @State private var shown: ReservationImportRequest?

    func body(content: Content) -> some View {
        content
            .task(id: router.request?.id) { await showWaiting() }
            // Yours, for the rows, for a shared change or cancellation, and for the morning after.
            .task(id: model.myId) {
                await model.refresh()
                await model.bind(toSentPlans: plans.sent)
            }
            // The plan maker reports nothing when a plan is saved: the plan a reservation became is
            // recognised when the list of plans changes.
            .onChange(of: plans.sent) { _, sent in
                Task { await model.bind(toSentPlans: sent) }
            }
            .sheet(item: $shown) { asked in
                ReservationImportSheet(request: asked, model: model, plans: plans, onClose: { shown = nil })
            }
    }

    @MainActor
    private func showWaiting() async {
        guard router.request != nil else { return }
        repeat {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
        } while shown == nil && (isBusy() || UIApplication.shared.applicationState != .active)
        // Last: taking it restarts (cancels) this task.
        shown = router.take()
    }
}

extension View {
    /// The review page for a reservation shared into Lore (`lore://reservation`).
    func reservationImportSheet(isBusy: @escaping () -> Bool, flags: ReservationFlags = .launch) -> some View {
        modifier(ReservationImportSheetModifier(flags: flags, isBusy: isBusy))
    }
}

// MARK: - Screenshots

#if DEBUG
/// Part 3's screenshot screens. Every name starts with `reservation-` and is listed with its `-dark`
/// twin (`ReservationScaffoldAppTests` checks). Made-up data (`ReservationSeed`): New York, January
/// 2027, no session, no network, and nothing is kept.
enum ReservationImportShots {
    static let plain = ["reservation-row", "reservation-paste", "reservation-review", "reservation-review-missing",
                        "reservation-review-add-to-plan", "reservation-review-change", "reservation-unread"]
    static let names: [String] = plain + plain.map { $0 + ReservationShotNames.dark }

    private static let calendar = ReservationSeed.calendar
    private static let now = ReservationSeed.now

    /// A pasted Resy confirmation, as the paste page would hold it.
    static let pasted = """
    Your reservation at Carbone is confirmed

    Carbone
    Thursday, January 14, 2027
    8:00 PM
    Party of 4
    Dining Room

    Confirmation #: RESY-7H2K9Q
    """

    /// What a newsletter with a Resy link in it starts with: recognised, and no table in it.
    static let unreadText = """
    Five tables worth the wait this January

    Carbone is still the hardest table in town. Reservations open on Resy 30 days out at 10:00 AM.
    """

    /// A plan of yours on the same evening as the seed's Carbone table.
    static let eveningPlan = SentPlan(id: "seed-plan-downtown", ownerId: ReservationSeed.you, title: "Thursday, downtown",
                                      startsAt: ReservationSeed.at(14, 21, 30), expiresAt: ReservationSeed.at(15, 21, 30),
                                      stops: ["Dante"], joiners: [],
                                      places: [InviteStop(name: "Dante", at: ReservationSeed.at(14, 21, 30), category: .drinks)])

    /// Plans that never ask a server anything.
    @MainActor static func offlinePlans() -> WeekPlans {
        WeekPlans(source: WeekPlansSource(sent: { [] }, joined: { [] }, remove: { _, _ in }, leave: { _ in }, cancel: { _ in }))
    }

    /// The seed's reservations as yours, on a store of their own.
    @MainActor static func model() -> Reservations {
        Reservations(store: ReservationSeed.store(), flags: .allOn, me: { ReservationSeed.you },
                     myName: { ReservationSeed.yourName }, now: { ReservationSeed.now }, calendar: calendar,
                     mine: ReservationSeed.reservations().filter { $0.bookedBy == ReservationSeed.you })
    }

    private static func context(plans: [SentPlan] = []) -> ReservationReviewContext {
        ReservationReviewContext(plans: plans, canMake: true, me: ReservationSeed.you, now: now, calendar: calendar)
    }

    @MainActor private static func review(_ mode: ReservationReviewMode, plans: [SentPlan] = []) -> some View {
        ReservationReviewSheet(mode: mode, context: context(plans: plans), act: { _, _ in }).background(LN.card)
    }

    /// The screen called `name`, without its `-dark`: `ReservationShot` sets the appearance.
    @MainActor @ViewBuilder static func screen(_ name: String) -> some View {
        switch name {
        case "reservation-row":
            ScrollView {
                VStack(spacing: 0) {
                    WeekPlansSection(sent: [SentPlan(id: ReservationSeed.planCarbone, ownerId: ReservationSeed.you,
                                                     title: ReservationSeed.planCarboneTitle, startsAt: ReservationSeed.at(14, 20),
                                                     expiresAt: ReservationSeed.at(15, 20), stops: ["Carbone"],
                                                     joiners: [ReservationSeed.sam, ReservationSeed.ava].map { name in
                                                         PlanJoiner(userId: name, friend: SBFriend(id: name, username: name.lowercased(),
                                                                                                   displayName: name, avatarUrl: nil))
                                                     })],
                                     joined: [], canMake: true, onOpen: { _ in })
                    ReservationRows(flags: .allOn, model: model(), plans: offlinePlans())
                        .padding(.horizontal, 16).padding(.top, 2)
                }
            }
            .background(Facelift.Colors.background)
        case "reservation-paste":
            ReservationPasteSheet(text: pasted, provider: nil, now: now, calendar: calendar, onRead: { _ in }, onType: { _ in })
                .background(LN.card)
        case "reservation-unread":
            ReservationPasteSheet(text: unreadText, provider: .resy, unread: true, now: now, calendar: calendar,
                                  onRead: { _ in }, onType: { _ in })
                .background(LN.card)
        case "reservation-review":
            review(.new(ReservationSeed.parsedResy))
        case "reservation-review-missing":
            review(.new(ReservationSeed.parsedBareLink))
        case "reservation-review-add-to-plan":
            review(.new(ReservationSeed.parsedResy), plans: [eveningPlan])
        case "reservation-review-change":
            review(.change(ReservationSeed.resy(), startsAt: ReservationSeed.at(14, 20, 30), partySize: nil))
        default:
            EmptyView()
        }
    }
}
#endif
