import SwiftUI
import LoreCore

// Sharing or pasting a reservation, and the page that shows what Lore read (universe/reservations,
// docs/universe/reservations.md, section 11). Behind `LaunchFlags.reservationImport`, off in every build.
//
// A stub, registered in the project once (Part 1) so later parts never edit project.pbxproj.
// Part 3 fills it: `ReservationRows`, `ReservationPasteSheet`, `ReservationReviewSheet` and
// `View.reservationImportSheet(isBusy:)`.

#if DEBUG
/// Part 3's screenshot screens. Every name starts with `reservation-` and is listed with its `-dark`
/// twin (`ReservationScaffoldAppTests` checks): "reservation-review", "reservation-review-dark".
enum ReservationImportShots {
    static let names: [String] = []

    /// The screen called `name`, without its `-dark`: `ReservationShot` sets the appearance.
    @MainActor @ViewBuilder static func screen(_ name: String) -> some View {
        EmptyView()
    }
}
#endif
