import SwiftUI
import MapKit
import LoreCore

// "Try this night" on an open night (Noah, Dec 23): one button that makes the night a plan of yours,
// in the same draft night Explore's own plans open. From there: Send the plan, or the route in Apple
// Maps. Explore's open night and a friend's full night page both use it.

/// The button: the main one on the screen.
struct TryNightButton: View {
    let action: () -> Void

    var body: some View {
        WeekCTA(title: TryThisNight.title) {
            FaceliftHaptics.answer(adds: true)
            action()
        }
        .accessibilityHint("Makes a plan with its stops")
        .accessibilityIdentifier("night.try")
    }
}

extension WeekDraft {
    /// A plan for tonight (before 5 AM, still the night before).
    static func tonight(_ plan: NightPlan, favorites: [String: String] = [:], photos: [String: String],
                        now: Date, calendar: Calendar = .current) -> WeekDraft {
        let day = WeekRhythm.lensDay(now, calendar: calendar)
        let hour = NightPlan.startHour(weekday: calendar.component(.weekday, from: day))
        return WeekDraft(plan: plan, favorites: favorites, weekday: WeekRhythm.weekdayName(at: now, calendar: calendar),
                         dateLabel: WeekRhythm.format("EEE, MMM d", day, calendar),
                         hour: hour, photos: photos,
                         startsAt: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day))
    }

    /// A night being tried: its plan for tonight, kept as your draft night too unless you've one
    /// already. The plan opens either way.
    @MainActor
    static func trying(_ plan: NightPlan, now: Date = Date(), calendar: Calendar = .current,
                       store: LogDraftStore = .shared) -> WeekDraft {
        var draft = WeekDraft.tonight(plan, photos: WeekNightIndex.shared.placePhotos, now: now, calendar: calendar)
        // A plan people can join has a day of its own, and fills your log in the morning after
        // (`PlanMorning`): no draft for tonight.
        if WeekPlans.shared.canMake {
            draft.isKept = false
            return draft
        }
        draft.isKept = WeekDraftWriter.save(draft, date: WeekRhythm.dayString(now, calendar: calendar), store: store)
        return draft
    }
}

extension FeedPost {
    /// This night's stops as a plan. Nil with none to go to.
    var plan: NightPlan? {
        NightPlan.copy(of: stops.map { stop in
            (place: WeekPlace(name: stop.name, area: stop.area, latitude: stop.latitude, longitude: stop.longitude),
             isPrivate: PrivatePlace.isPrivate(subtype: stop.subtype))
        })
    }
}

extension LinkedNight {
    /// This night's stops as a plan. Nil with none to go to.
    var plan: NightPlan? {
        NightPlan.copy(of: stops.map { stop in
            (place: WeekPlace(name: stop.name, area: stop.area, latitude: stop.latitude, longitude: stop.longitude),
             isPrivate: stop.isPrivatePlace)
        })
    }
}

/// The plan over a friend's night page, with Send the plan's sheets.
struct TryNightChrome: ViewModifier {
    @Binding var draft: WeekDraft?
    @State private var message: WeekMessage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.modifier(WeekExploreChrome(draft: $draft, toast: nil, message: $message, openPlan: .constant(nil),
                                           onBack: close, backLabel: "Back to the night"))
    }

    private func close() {
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion)) { draft = nil }
        // Sending it made it a plan: it joins Your plans on Explore.
        Task { @MainActor in await WeekPlans.shared.refresh() }
    }
}

// MARK: - Apple Maps

/// The plan's route in Apple Maps. Only with a stop whose spot is known.
struct PlanMapsButton: View {
    let plan: NightPlan

    var body: some View {
        if plan.stops.contains(where: { $0.coordinate != nil }) {
            Button { PlanMaps.open(plan) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "map").accessibilityHidden(true)
                    Text("Open in Apple Maps")
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .scaledFont(size: 14, weight: .semibold)
                .foregroundColor(Facelift.Colors.text)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Facelift.Colors.fill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .buttonStyle(WeekPressStyle(scale: 0.97))
            .accessibilityIdentifier("plan.maps")
        }
    }
}

@MainActor
enum PlanMaps {
    static func open(_ plan: NightPlan) {
        let placed = plan.stops.filter { $0.coordinate != nil }
        let spots = placed.compactMap(\.coordinate)
        if #available(iOS 18.4, *), let url = AppleMapsLink.directions(through: spots) {
            UIApplication.shared.open(url)
            return
        }
        // One stop, or an iOS whose Maps can't take a route of many: each stop as a named pin.
        let items: [MKMapItem] = placed.compactMap { stop in
            guard let at = stop.coordinate else { return nil }
            let item = MKMapItem(placemark: MKPlacemark(coordinate: ExploreMapView.cl(at)))
            item.name = stop.name
            return item
        }
        MKMapItem.openMaps(with: items, launchOptions: nil)
    }
}
