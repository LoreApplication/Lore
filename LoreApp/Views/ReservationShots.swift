import SwiftUI
import LoreCore

// The reservation screenshot screens (universe/reservations, docs/universe/reservations.md,
// section 18). Debug only, made-up data (`ReservationSeed`), no session, no network. They are shot by
// name (`SCREENS='reservation-review-dark …' scripts/ci-screenshots.sh`), and join the default tour only
// when a flag is about to turn on.
//
// Registered in the project once (Part 1). Each part lists and draws its own screens in its own views
// file, so parts built side by side never meet in this one. Part 6 adds the tour here: one table's
// journey as six screens, each the real screen a person would be on, under a line that says which step it is.

#if DEBUG
/// `reservation-…` screens, each with a `-dark` twin. The harness draws one by name
/// (`ScreenshotHarness` in LoreApp.swift).
struct ReservationShot: View {
    static let screens: [String] = ReservationImportShots.names + ReservationPlanShots.names + ReservationRequestShots.names
        + ReservationTourShots.names

    let name: String

    var body: some View {
        content
            .environment(\.colorScheme, name.hasSuffix("-dark") ? .dark : .light)
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }

    /// The name without its `-dark`, which is what each part's `screen(_:)` is asked for.
    private var plainName: String { name.hasSuffix("-dark") ? String(name.dropLast(5)) : name }

    @MainActor @ViewBuilder private var content: some View {
        if ReservationImportShots.names.contains(name) {
            ReservationImportShots.screen(plainName)
        } else if ReservationPlanShots.names.contains(name) {
            ReservationPlanShots.screen(plainName)
        } else if ReservationRequestShots.names.contains(name) {
            ReservationRequestShots.screen(plainName)
        } else if ReservationTourShots.names.contains(name) {
            ReservationTourShots.screen(plainName)
        }
    }
}

/// Part 6's tour: `reservation-tour-1` to `-6`, each with its `-dark` twin. One table from start to
/// finish, on the seed's made-up data: a Resy confirmation for Carbone is pasted, read and kept; it is
/// on the plan for everyone, with its number for the booker alone; the time moves and a friend's page
/// says so once; the booker's one reminder follows it; and the other way to a table, a partner bar asked
/// through Lore, answers. Every step is the feature's real screen. Only the line above it is the tour's.
enum ReservationTourShots {
    /// What each step is, in the order a person meets them. The line is drawn above the step's screen.
    static let steps = [
        "1. Paste a confirmation, or share it to Lore.",
        "2. Lore reads it. Check it and keep it.",
        "3. It is on the plan. The number stays with whoever booked.",
        "4. The table moves. A friend's page says so once.",
        "5. One reminder, when it is asked for.",
        "6. A partner bar, asked through Lore, answers.",
    ]
    static let plain = steps.indices.map { "\(ReservationShotNames.prefix)tour-\($0 + 1)" }
    static let names: [String] = plain + plain.map { $0 + ReservationShotNames.dark }

    private static let calendar = ReservationSeed.calendar
    private static let now = ReservationSeed.now

    /// The seed's Carbone table after Resy's "updated" mail was shared: 8:30 PM instead of 8.
    static let moved: Reservation = {
        var table = ReservationSeed.resy()
        table.startsAt = ReservationSeed.at(14, 20, 30)
        table.revision = 2
        table.lastChange = ReservationChange(kind: .time, from: ReservationSeed.at(14, 20), to: ReservationSeed.at(14, 20, 30),
                                             at: ReservationSeed.at(11, 18), revision: 2)
        table.updatedAt = ReservationSeed.at(11, 18)
        return table
    }()

    /// That table as `viewer` sees it, having seen it up to `seen`: for a friend, without what only the
    /// booker may have.
    static func sight(viewer: String, seen: Int) -> ReservationSight {
        ReservationSight(reservation: ReservationStoreRules.asSeen(moved, by: viewer), seenRevision: seen, viewer: viewer,
                         now: now, calendar: calendar)
    }

    /// The booker's plan as Sam, who is in, has it after the move.
    static let friendsPlan: PlanInvite = {
        let start = ReservationSeed.at(14, 20, 30)
        let ava = SBFriend(id: ReservationSeed.ava, username: ReservationSeed.ava.lowercased(), displayName: ReservationSeed.ava,
                           avatarUrl: nil)
        return PlanInvite(id: ReservationSeed.planCarbone, title: ReservationSeed.planCarboneTitle, startsAt: start,
                          stops: [InviteStop(name: "Carbone", at: start, area: "Greenwich Village", category: .dinner)], look: .dusk,
                          ownerName: ReservationSeed.yourName, isIn: true, stars: 3, people: [ava])
    }()

    /// Sam's phone: the moved table on a store of its own, which Sam has seen as it was first kept.
    @MainActor static func friendsModel() -> Reservations {
        Reservations(store: InMemoryReservationStore(reservations: [moved], members: ReservationSeed.members(),
                                                     seen: [moved.id: [ReservationSeed.sam: 1]], now: { ReservationSeed.now }),
                     reminders: FakeReservationReminderScheduler(),
                     wishes: ReservationReminderWishes(defaults: UserDefaults(suiteName: "ReservationTourShots") ?? .standard),
                     flags: .allOn, me: { ReservationSeed.sam }, myName: { ReservationSeed.sam },
                     now: { ReservationSeed.now }, calendar: calendar, mine: [])
    }

    /// The step's line above the step's own screen.
    @MainActor private static func step<Content: View>(_ number: Int, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Text(steps[number - 1]).font(WeekType.mono(12, medium: true)).foregroundColor(LN.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, LN.edge).padding(.vertical, 10)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("reservation.tour.step")
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(LN.card)
    }

    /// The screen called `name`, without its `-dark`: `ReservationShot` sets the appearance.
    @MainActor @ViewBuilder static func screen(_ name: String) -> some View {
        switch name {
        case plain[0]: step(1) { ReservationImportShots.screen("reservation-paste") }
        case plain[1]: step(2) { ReservationImportShots.screen("reservation-review") }
        case plain[2]: step(3) { ReservationPlanShots.screen("reservation-plan-booker") }
        case plain[3]:
            step(4) {
                PlanInviteView(invite: friendsPlan, token: nil, onClose: {}, now: { ReservationSeed.now }, calendar: calendar)
                    .environment(\.reservationPlanSetting,
                                 ReservationPlanSetting(flags: .allOn, model: friendsModel(), plans: ReservationPlanShots.offlinePlans(),
                                                        known: sight(viewer: ReservationSeed.sam, seen: 1)))
            }
        case plain[4]:
            step(5) {
                ReservationDetailSheet(sight: sight(viewer: ReservationSeed.you, seen: 2), reminder: .set(ReservationSeed.at(14, 18, 30)),
                                       now: now, calendar: calendar, act: { _ in })
                    .background(LN.card)
            }
        case plain[5]: step(6) { ReservationLiveDemo(request: ReservationSeed.request(.alternateOffered)) }
        default: EmptyView()
        }
    }
}
#endif
