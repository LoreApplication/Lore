import SwiftUI
import LoreCore

// The reservation screenshot screens (universe/reservations, docs/universe/reservations.md,
// section 18). Debug only, made-up data (`ReservationSeed`), no session, no network. They are shot by
// name (`SCREENS='reservation-review-dark …' scripts/ci-screenshots.sh`), and join the default tour only
// when a flag is about to turn on.
//
// Registered in the project once (Part 1). Each part lists and draws its own screens in its own views
// file, so parts built side by side never meet in this one. Part 6 adds the tour here.

#if DEBUG
/// `reservation-…` screens, each with a `-dark` twin. The harness draws one by name
/// (`ScreenshotHarness` in LoreApp.swift).
struct ReservationShot: View {
    static let screens: [String] = ReservationImportShots.names + ReservationPlanShots.names + ReservationRequestShots.names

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
        }
    }
}
#endif
