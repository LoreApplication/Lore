import Foundation
import LoreCore

// One local reminder for a reservation (universe/reservations, docs/universe/reservations.md,
// section 13). Behind `LaunchFlags.reservationReminders`, which is off in every build and needs Ben and
// Noah's call on the one-push-a-day rule first (decision D1).
//
// A stub, registered in the project once (Part 1) so later parts never edit project.pbxproj.
// Part 4 fills it: `ReservationReminderScheduler` (the `UNUserNotificationCenter` implementation of
// LoreCore's `ReservationReminderScheduling`), its notification category with "Turn off this reminder",
// and `cancelAll()` for log out. Until then nothing here schedules anything.
