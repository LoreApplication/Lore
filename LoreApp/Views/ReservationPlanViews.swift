import SwiftUI
import LoreCore

// A reservation on a plan's page, for everyone on the plan: its card, its details, changing and
// cancelling it, and the reminder's switch (universe/reservations, docs/universe/reservations.md,
// section 13). Behind `LaunchFlags.reservationOnPlans` and `.reservationReminders`, off in every build.
//
// A stub, registered in the project once (Part 1) so later parts never edit project.pbxproj.
// Part 4 fills it: `ReservationPlanStrip`, `ReservationDetailSheet`, `ReservationChangeSheet` and
// `ReservationReminderRow`.

#if DEBUG
/// Part 4's screenshot screens. Every name starts with `reservation-` and is listed with its `-dark`
/// twin (`ReservationScaffoldAppTests` checks): "reservation-plan-booker", "reservation-plan-booker-dark".
enum ReservationPlanShots {
    static let names: [String] = []

    /// The screen called `name`, without its `-dark`: `ReservationShot` sets the appearance.
    @MainActor @ViewBuilder static func screen(_ name: String) -> some View {
        EmptyView()
    }
}
#endif
