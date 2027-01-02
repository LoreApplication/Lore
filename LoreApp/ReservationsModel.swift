import Foundation
import LoreCore

// Reservations in the app (universe/reservations, docs/universe/reservations.md). Not for 1.1: every
// entry point is behind a `LaunchFlags.reservation…` switch, and all four are off in every build.
//
// A stub, registered in the project once (Part 1) so later parts never edit project.pbxproj.
// Part 3 fills it: `Reservations` (the @MainActor model, in the style of `WeekPlans`),
// `LocalReservationStore` (the signed-in person's own reservations, on the phone only, with the
// confirmation details in the Keychain), `ReservationImportRouter` and `FlowState.fill(from: Reservation)`.
// Part 5 adds the request calls.
//
// Nothing in this feature reaches the server or the network in this phase. Part 6 adds the test
// that keeps it so.
