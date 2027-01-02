import SwiftUI
import LoreCore

// Asking a partner bar for a table from Lore, and the bar's answer (universe/reservations,
// docs/universe/reservations.md, section 12). Behind `LaunchFlags.reservationRequests`, off in every
// build. The bar's side is made up in this phase.
//
// A stub, registered in the project once (Part 1) so later parts never edit project.pbxproj.
// Part 5 fills it: `ReservationRequestRow`, `ReservationRequestSheet`, `ReservationRequestStatusView`
// and the Debug-only `PartnerDeskView`.

#if DEBUG
/// Part 5's screenshot screens. Every name starts with `reservation-` and is listed with its `-dark`
/// twin (`ReservationScaffoldAppTests` checks): "reservation-request", "reservation-request-dark".
enum ReservationRequestShots {
    static let names: [String] = []

    /// The screen called `name`, without its `-dark`: `ReservationShot` sets the appearance.
    @MainActor @ViewBuilder static func screen(_ name: String) -> some View {
        EmptyView()
    }
}
#endif
